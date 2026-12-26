#if DEBUG
import AVFoundation

/// Проверка кнопки «Озвучить» в переводчике: выделения разной длины — в файлы, в конце две фразы вслух. Запуск с -debug_word_voice YES.
/// `system` — голос iOS, которым слова говорились без модели на процессоре; `kokoro` — что отдаёт сам Kokoro на нейроядре.
/// Файлы — Caches/word-voice, итог — в debug.log
enum DebugWordVoice {
    private static let phrases = [
        "rabbit", "Now", "white rabbit", "ran close by", "a White Rabbit with pink eyes",
        "suddenly a White Rabbit with pink eyes ran close by her",
        "There was nothing so very remarkable in that; nor did Alice think it so very much out of the way to hear the Rabbit",
        "who", "who lived in a house",
    ]

    /// Только остановка: длинная фраза вслух, через 2 с — стоп. Запуск с -debug_word_stop YES
    static func checkStop() async {
        _ = try? await KokoroML.shared.synthesize("Hello.", voice: "af_heart", speed: 1)
        let voice = NeuralVoice.shared
        TextToSpeechManager.shared.speak(phrases[6])
        try? await Task.sleep(for: .seconds(3))
        DeviceLog.write("Остановка: до — звучит \(voice.isSounding)")
        TextToSpeechManager.shared.stop()
        try? await Task.sleep(for: .milliseconds(200))
        DeviceLog.write("Остановка: через 0,2 с — звучит \(voice.isSounding)")
        try? await Task.sleep(for: .seconds(6))
        DeviceLog.write("Остановка: через 6 с — звучит \(voice.isSounding), звук отпущен \(voice.isReleased)")
        DeviceLog.write("Голос слов: конец")
    }

    static func run() async {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("word-voice")
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let accent = UserDefaults.standard.string(forKey: SpeechSettings.accentKey) ?? SpeechSettings.defaultAccent
        let system = SpeechSettings.resolveVoice(accent: accent, identifier: UserDefaults.standard.string(forKey: SpeechSettings.voiceKey) ?? "")
        DeviceLog.write("Голос слов: системный — \(system?.identifier ?? "нет"), качество \(system?.quality.rawValue ?? 0)")
        for (number, phrase) in phrases.enumerated() {
            await writeSystem(phrase, voice: system, to: folder.appendingPathComponent("\(number)-system.caf"))
            var samples: [Float] = []
            let parts = NeuralVoice.split(phrase)
            for (index, part) in parts.enumerated() {
                guard let made = try? await KokoroML.shared.synthesize(NeuralVoice.speechInput(part), voice: "af_heart", speed: 1) else {
                    DeviceLog.write("Голос слов: ошибка, «\(part)»")
                    continue
                }
                let trimmed = index == 0 ? WordStretch.withoutLeadingSilence(made.audio.samples) : made.audio.samples
                samples += index == parts.count - 1 ? NeuralVoice.polished(trimmed) : trimmed
            }
            write(samples, to: folder.appendingPathComponent("\(number)-kokoro.caf"))
            DeviceLog.write("Голос слов: \(number), кусков \(parts.count), «\(phrase)»")
        }
        // Сама кнопка: модель выгружена (как после 10 минут тишины) — и сразу ещё раз, уже из памяти. Звучит вслух
        for text in ["white rabbit", "pink eyes"] {
            if text == "white rabbit" { await KokoroML.shared.unload() }
            TextToSpeechManager.shared.speak(text)
            try? await Task.sleep(for: .seconds(8))
        }
        DeviceLog.write("Голос слов: конец")
    }

    private static func write(_ samples: [Float], to url: URL) {
        guard !samples.isEmpty, let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let file = try? AVAudioFile(forWriting: url, settings: format.settings) else { return }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        try? file.write(from: buffer)
    }

    private static func writeSystem(_ text: String, voice: AVSpeechSynthesisVoice?, to url: URL) async {
        let synthesizer = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = Float(SpeechSettings.defaultRate)
        let writer = SystemWriter(url: url)
        synthesizer.write(utterance) { buffer in writer.add(buffer) }
        for _ in 0..<100 where !writer.isDone { try? await Task.sleep(for: .milliseconds(100)) }
        withExtendedLifetime(synthesizer) {}
    }
}

/// Куски звука от системного голоса приходят не на главном потоке
private nonisolated final class SystemWriter: @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var done = false

    init(url: URL) { self.url = url }

    var isDone: Bool { lock.withLock { done } }

    func add(_ buffer: AVAudioBuffer) {
        lock.withLock {
            guard let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 else {
                done = true
                file = nil
                return
            }
            if file == nil {
                file = try? AVAudioFile(forWriting: url, settings: buffer.format.settings, commonFormat: buffer.format.commonFormat,
                                        interleaved: buffer.format.isInterleaved)
            }
            try? file?.write(from: buffer)
        }
    }
}
#endif
