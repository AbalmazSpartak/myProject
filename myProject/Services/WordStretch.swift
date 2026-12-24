import AVFoundation

/// Медленное слово без хрипа. Kokoro на скорости ниже обычной растягивает конец слова в скрип голоса
/// (на 0,75× у «No.» ~0,2 с неровного низкого тона против ~0,1 с на 1×) — это слышно как хрип.
/// Поэтому слово делается на обычной скорости, а замедляется уже готовый звук — без смены высоты голоса
nonisolated enum WordStretch {
    /// Скорость, которую просим у модели для одиночного слова: не ниже обычной
    static func modelSpeed(for speed: Float) -> Float { max(speed, 1) }

    /// Без тишины в начале: Kokoro на нейроядре молчит 0,3–0,4 с перед первым звуком — кнопка «Озвучить» казалась медленной.
    /// Тихое начало слова (выдох, «h», «w») не срезается: перед первым слышным звуком остаётся 60 мс
    static func withoutLeadingSilence(_ samples: [Float], sampleRate: Double = 24_000) -> [Float] {
        guard let first = samples.firstIndex(where: { abs($0) > 0.004 }) else { return samples }
        return Array(samples[max(0, first - Int(sampleRate * 0.06))...])
    }

    /// Замедлить звук в `1 / rate` раз, высота голоса та же (AVAudioUnitTimePitch, расчёт без звука).
    /// nil — не получилось; тогда слово делается на нужной скорости самой моделью, как раньше
    static func slowedDown(_ samples: [Float], rate: Float, sampleRate: Double = 24_000) -> [Float]? {
        guard rate >= 0.25, rate < 1, !samples.isEmpty,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = input.floatChannelData?[0] else { return nil }
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        input.frameLength = AVAudioFrameCount(samples.count)

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let timePitch = AVAudioUnitTimePitch()
        timePitch.rate = rate
        // Больше перекрытие кусочков — глаже склейки, меньше металлического призвука при сильном замедлении (по умолчанию 8)
        timePitch.overlap = 32
        engine.attach(player)
        engine.attach(timePitch)
        engine.connect(player, to: timePitch, format: format)
        engine.connect(timePitch, to: engine.mainMixerNode, format: format)
        let chunk: AVAudioFrameCount = 4_096
        do {
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: chunk)
            try engine.start()
        } catch {
            return nil
        }
        defer { engine.stop() }
        player.scheduleBuffer(input)
        player.play()

        // Длина после замедления + запас на задержку обработки; хвост — тишина, которую модель и так оставляет
        let expected = Int(Double(samples.count) / Double(rate))
        let total = expected + Int(sampleRate * 0.1)
        guard let output = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: chunk) else { return nil }
        var result: [Float] = []
        result.reserveCapacity(total)
        while result.count < total {
            let frames = min(chunk, AVAudioFrameCount(total - result.count))
            guard (try? engine.renderOffline(frames, to: output)) == .success,
                  let data = output.floatChannelData?[0] else { return nil }
            result.append(contentsOf: UnsafeBufferPointer(start: data, count: Int(output.frameLength)))
        }
        return result
    }
}
