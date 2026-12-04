#if TTS
import Accelerate
import Foundation

/// LexiStream: последний шаг Kokoro (Tail: conv_post + обратное STFT) своими силами на процессоре, через vDSP/vForce.
///
/// Core ML-модель Tail работает на видеоядре, а его iOS не даёт приложению при заблокированном экране
/// («Error in building plan»); на процессоре та же модель в Core ML падала в libBNNS. Здесь — та же математика,
/// что в KokoroTail_v2.mlmodelc (model.mil), и те же веса из его weights/weight.bin:
///   x = conv1d(x_pre [128, T], W [22, 128, 7], bias [22], pad 3/3)
///   magnitude = exp(x[0..<11]), phase = sin(x[11..<22])
///   waveform = convT(magnitude·cos(phase), Kr [11, 1, 20], stride 5) − convT(magnitude·sin(phase), Ki, stride 5)
///   audio = waveform[10 ..< count − 10]  →  (T − 1) · 5 отсчётов
/// Ни BNNS, ни Core ML: только vDSP_mmul (матрицы) и vForce (exp/sin/cos).
final class KokoroAneV3NativeTail: @unchecked Sendable {
    static let inChannels = 128
    static let outChannels = 22
    static let kernel = 7
    static let bins = 11
    static let nfft = 20
    static let hop = 5
    static let trim = 10

    /// Свёртка по сдвигам: kernelMatrices[k] — [128 × 22] (вход × выход) для сдвига k
    private let kernelMatrices: [[Float]]
    private let bias: [Float]
    /// Обратное STFT одним умножением: [20 × 22], столбцы 0..<11 — Kr, 11..<22 — −Ki
    private let synthesis: [Float]

    init(modelDirectory: URL) throws {
        let mil = try String(contentsOf: modelDirectory.appendingPathComponent("model.mil"), encoding: .utf8)
        let blob = try Data(contentsOf: modelDirectory.appendingPathComponent("weights/weight.bin"))
        let bias = try Self.constant("conv_post_bias", shape: [22], mil: mil, blob: blob)
        let real = try Self.constant("stft_deconv_real_weight", shape: [11, 1, 20], mil: mil, blob: blob)
        let imag = try Self.constant("stft_deconv_imag_weight", shape: [11, 1, 20], mil: mil, blob: blob)
        let weight = try Self.constant("weight_1", shape: [22, 128, 7], mil: mil, blob: blob)
        // Устройство модели, на которое рассчитан этот код: отступы свёртки, шаг и обрезка краёв
        for marker in ["x_pre", "([3, 3])", "([5])", "([0, 0, 10])", "([1, 1, -10])"] where !mil.contains(marker) {
            throw KokoroAneV3Error.invalidInput("Native tail: unexpected Tail model (\(marker))")
        }
        guard (bias + real + imag + weight).allSatisfy(\.isFinite) else {
            throw KokoroAneV3Error.invalidInput("Native tail: non-finite weights")
        }
        self.bias = bias
        kernelMatrices = (0..<Self.kernel).map { k in
            var matrix = [Float](repeating: 0, count: Self.inChannels * Self.outChannels)
            for o in 0..<Self.outChannels {
                for i in 0..<Self.inChannels {
                    matrix[i * Self.outChannels + o] = weight[(o * Self.inChannels + i) * Self.kernel + k]
                }
            }
            return matrix
        }
        var synthesis = [Float](repeating: 0, count: Self.nfft * Self.outChannels)
        for j in 0..<Self.nfft {
            for c in 0..<Self.bins {
                synthesis[j * Self.outChannels + c] = real[c * Self.nfft + j]
                synthesis[j * Self.outChannels + Self.bins + c] = -imag[c * Self.nfft + j]
            }
        }
        self.synthesis = synthesis
    }

    /// x_pre — [128 × T] подряд (канал за каналом), T ≥ 2. Возвращает (T − 1) · 5 отсчётов
    func audio(xPre: [Float], frames t: Int) throws -> [Float] {
        let c = Self.inChannels, o = Self.outChannels, k = Self.kernel, half = k / 2
        guard t >= 2, xPre.count == c * t else { throw KokoroAneV3Error.invalidInput("Native tail: bad x_pre") }

        // 1. Вход по времени: [T + 6 × 128], нули по краям (pad 3/3) — сдвиг свёртки становится сплошным блоком строк
        let padded = t + k - 1
        var timeMajor = [Float](repeating: 0, count: padded * c)
        xPre.withUnsafeBufferPointer { source in
            timeMajor.withUnsafeMutableBufferPointer { dest in
                // [128 × T] → [T × 128], начиная со строки 3
                vDSP_mtrans(source.baseAddress!, 1, dest.baseAddress! + half * c, 1, vDSP_Length(t), vDSP_Length(c))
            }
        }

        // 2. conv_post: y[T × 22] = Σ_k вход[k ..< k + T] · W_k, плюс смещение
        var y = [Float](repeating: 0, count: t * o)
        var term = [Float](repeating: 0, count: t * o)
        timeMajor.withUnsafeBufferPointer { input in
            for shift in 0..<k {
                kernelMatrices[shift].withUnsafeBufferPointer { w in
                    vDSP_mmul(input.baseAddress! + shift * c, 1, w.baseAddress!, 1, &term, 1,
                              vDSP_Length(t), vDSP_Length(o), vDSP_Length(c))
                }
                vDSP_vadd(y, 1, term, 1, &y, 1, vDSP_Length(t * o))
            }
        }
        // [T × 22] → [22 × T]: каналы подряд, чтобы exp/sin шли одним вызовом
        var x = [Float](repeating: 0, count: o * t)
        vDSP_mtrans(y, 1, &x, 1, vDSP_Length(o), vDSP_Length(t))
        y = []
        term = []
        for channel in 0..<o {
            var b = bias[channel]
            x.withUnsafeMutableBufferPointer { p in
                let row = p.baseAddress! + channel * t
                vDSP_vsadd(row, 1, &b, row, 1, vDSP_Length(t))
            }
        }

        // 3. Спектр: [re; im] = magnitude · (cos(phase), sin(phase)), magnitude = exp(первые 11), phase = sin(вторые 11)
        let n = Self.bins * t
        var count32 = Int32(n)
        var spectrum = [Float](repeating: 0, count: o * t)
        var magnitude = [Float](repeating: 0, count: n)
        var phase = [Float](repeating: 0, count: n)
        x.withUnsafeBufferPointer { p in
            vvexpf(&magnitude, p.baseAddress!, &count32)
            vvsinf(&phase, p.baseAddress! + n, &count32)
        }
        x = []
        spectrum.withUnsafeMutableBufferPointer { s in
            let re = s.baseAddress!, im = s.baseAddress! + n
            vvcosf(re, phase, &count32)
            vvsinf(im, phase, &count32)
            vDSP_vmul(re, 1, magnitude, 1, re, 1, vDSP_Length(n))
            vDSP_vmul(im, 1, magnitude, 1, im, 1, vDSP_Length(n))
        }

        // 4. Обратное STFT: кадры [20 × T] = synthesis [20 × 22] · спектр [22 × T], затем наложение со сдвигом 5
        var framesOut = [Float](repeating: 0, count: Self.nfft * t)
        vDSP_mmul(synthesis, 1, spectrum, 1, &framesOut, 1,
                  vDSP_Length(Self.nfft), vDSP_Length(t), vDSP_Length(o))
        let length = (t - 1) * Self.hop + Self.nfft
        var waveform = [Float](repeating: 0, count: length)
        waveform.withUnsafeMutableBufferPointer { w in
            framesOut.withUnsafeBufferPointer { f in
                for j in 0..<Self.nfft {
                    let out = w.baseAddress! + j
                    vDSP_vadd(out, vDSP_Stride(Self.hop), f.baseAddress! + j * t, 1, out, vDSP_Stride(Self.hop),
                              vDSP_Length(t))
                }
            }
        }
        return Array(waveform[Self.trim ..< length - Self.trim])
    }

    /// Константа модели из model.mil: форма и место в weight.bin (заголовок блока MIL — 64 байта, внутри — где данные)
    private static func constant(_ name: String, shape: [Int], mil: String, blob: Data) throws -> [Float] {
        let shapeText = "tensor<fp32, [" + shape.map(String.init).joined(separator: ", ") + "]> " + name + " = const()"
        guard let declaration = mil.range(of: shapeText),
            let lineEnd = mil[declaration.upperBound...].firstIndex(of: "\n"),
            let offsetMarker = mil[declaration.upperBound..<lineEnd].range(of: "offset = tensor<uint64, []>(")
        else { throw KokoroAneV3Error.invalidInput("Native tail: no \(name) \(shape) in model.mil") }
        let digits = mil[offsetMarker.upperBound..<lineEnd].prefix(while: \.isNumber)
        guard let header = Int(digits), header + 64 <= blob.count else {
            throw KokoroAneV3Error.invalidInput("Native tail: bad offset for \(name)")
        }
        let count = shape.reduce(1, *)
        return try blob.withUnsafeBytes { (raw: UnsafeRawBufferPointer) throws -> [Float] in
            let sentinel = raw.loadUnaligned(fromByteOffset: header, as: UInt32.self)
            let size = Int(raw.loadUnaligned(fromByteOffset: header + 8, as: UInt64.self))
            let start = Int(raw.loadUnaligned(fromByteOffset: header + 16, as: UInt64.self))
            guard sentinel == 0xDEAD_BEEF, size == count * 4, start >= 0, start + size <= raw.count else {
                throw KokoroAneV3Error.invalidInput("Native tail: bad blob for \(name)")
            }
            return (0..<count).map { raw.loadUnaligned(fromByteOffset: start + $0 * 4, as: Float.self) }
        }
    }
}
#endif
