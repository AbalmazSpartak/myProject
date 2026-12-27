import AVFoundation
import Observation

/// Проба голоса: нейроголос и голос iPhone говорят короткую фразу с той скоростью, что выбрана для книг,
/// у диктора — несколько секунд его записи. Своим проигрывателем: книга и её настройки не трогаются
@MainActor
@Observable
final class VoicePreview {
    enum Sample: Equatable {
        /// Номер из NeuralVoice.voices
        case kokoro(Int)
        case piper(NeuralVoice.PiperVoice)
        /// Голос iPhone, которым читаются книги на этом языке
        case system(String)
        case live(LibriVox.Audiobook)
    }

    /// Что готовится или звучит
    private(set) var active: Sample?
    /// Уже звучит, а не готовится
    private(set) var isPlaying = false

    private var task: Task<Void, Never>?
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    /// Медленнее 1× растягивается готовый звук, как в книге (ReaderSpeech.preparePlayer): сама модель говорит в обычном темпе
    private let stretch = AVAudioUnitTimePitch()
    private var rate: Double?
    private let recording = AVPlayer()
    private let system = AVSpeechSynthesizer()
    private let systemEnd = SpeechEnd()
    /// Номер последнего запуска: окончание старой фразы не сбрасывает новую
    private var run = 0

    /// Диктор: после вступления LibriVox, сколько секунд играть
    private static let recordingStart = AudioPlaceMatch.introSeconds + 15
    private static let recordingSeconds = 12.0

    /// book — книга, чью запись пробуют: скачанная глава играет с телефона
    func play(_ sample: Sample, book: UUID? = nil) {
        stop()
        run += 1
        active = sample
        let current = run
        switch sample {
        case .kokoro(let id): playNeural(Self.kokoro(id), text: NeuralVoice.previewText(BookLanguage.english), run: current)
        case .piper(let voice): playNeural(Self.piper(voice), text: NeuralVoice.previewText(voice.language), run: current)
        case .system(let language): playSystem(language, run: current)
        case .live(let audiobook): playRecording(audiobook, book: book, run: current)
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        run += 1
        active = nil
        isPlaying = false
        if rate != nil { node.stop() }
        if system.isSpeaking { system.stopSpeaking(at: .immediate) }
        recording.pause()
        recording.replaceCurrentItem(with: nil)
    }

    // MARK: - Нейроголос

    private func playNeural(_ voice: NeuralVoice.BookVoice?, text: String, run current: Int) {
        guard let voice else {
            stop()
            return
        }
        let speed = BookSpeed.current
        task = Task {
            let result = try? await NeuralVoice.shared.bookAudio(text, voice: voice, speed: Float(max(speed, 1)))
            guard !Task.isCancelled, current == run else { return }
            guard let audio = result?.audio, start(audio, slowdown: min(speed, 1), run: current) else {
                stop()
                return
            }
            isPlaying = true
        }
    }

    /// Kokoro на нейроядре — если скачан; иначе Kokoro на процессоре (у голосов только нейроядра — похожий)
    private static func kokoro(_ id: Int) -> NeuralVoice.BookVoice? {
        if KokoroML.shared.isReady {
            return NeuralVoice.BookVoice(engine: .kokoroML(NeuralVoice.kokoroName(id)), speaker: 0)
        }
        guard NeuralVoice.shared.phase == .ready else { return nil }
        return NeuralVoice.BookVoice(engine: .sherpa(.kokoro(NeuralVoice.modelFolder)), speaker: NeuralVoice.cpuSpeaker(id))
    }

    private static func piper(_ voice: NeuralVoice.PiperVoice) -> NeuralVoice.BookVoice? {
        guard NeuralVoice.installedPiper(language: voice.language) == voice else { return nil }
        return NeuralVoice.shared.piperBookVoice(language: voice.language)
    }

    private func start(_ audio: NeuralVoiceEngine.Audio, slowdown: Double, run current: Int) -> Bool {
        let sampleRate = Double(audio.sampleRate)
        guard !audio.samples.isEmpty, let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(audio.samples.count)),
              let channel = buffer.floatChannelData?[0] else { return false }
        if rate != sampleRate {
            engine.stop()
            if rate == nil {
                engine.attach(node)
                engine.attach(stretch)
            } else {
                engine.disconnectNodeOutput(node)
                engine.disconnectNodeOutput(stretch)
            }
            engine.connect(node, to: stretch, format: format)
            engine.connect(stretch, to: engine.mainMixerNode, format: format)
            rate = sampleRate
        }
        stretch.rate = Float(slowdown)
        stretch.bypass = slowdown == 1
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            if !engine.isRunning { try engine.start() }
        } catch {
            return false
        }
        buffer.frameLength = buffer.frameCapacity
        audio.samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: audio.samples.count) }
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.run == current else { return }
                self.stop()
            }
        }
        node.play()
        return true
    }

    // MARK: - Голос iPhone

    /// Тем же голосом и с той же скоростью, что и книга (ReaderSpeech.currentRate)
    private func playSystem(_ language: String, run current: Int) {
        let code = NeuralVoice.languageCode(language)
        let utterance = AVSpeechUtterance(string: NeuralVoice.previewText(code))
        utterance.voice = code == BookLanguage.english
            ? SpeechSettings.resolveVoice(accent: UserDefaults.standard.string(forKey: SpeechSettings.accentKey) ?? SpeechSettings.defaultAccent,
                                          identifier: UserDefaults.standard.string(forKey: SpeechSettings.voiceKey) ?? "")
            : SpeechSettings.bestVoice(language: code)
        utterance.rate = SpeechSettings.systemRate(speed: BookSpeed.current)
        systemEnd.onEnd = { [weak self] in
            guard let self, self.run == current else { return }
            self.stop()
        }
        system.delegate = systemEnd
        try? AVAudioSession.sharedInstance().setActive(true)
        system.speak(utterance)
        isPlaying = true
    }

    /// Фраза договорена
    @MainActor
    private final class SpeechEnd: NSObject, AVSpeechSynthesizerDelegate {
        var onEnd: (() -> Void)?

        nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
            Task { @MainActor in onEnd?() }
        }
    }

    // MARK: - Диктор

    /// Середина первой главы, где чтец уже читает книгу: скачанная — с телефона, иначе из интернета
    private func playRecording(_ audiobook: LibriVox.Audiobook, book: UUID?, run current: Int) {
        guard let section = audiobook.sections.first(where: { Double($0.seconds) > Self.recordingStart + Self.recordingSeconds }) ?? audiobook.sections.first else {
            stop()
            return
        }
        var url = section.url
        if let book, LiveAudioStore.audiobook(book: book)?.id == audiobook.id, LiveAudioStore.isDownloaded(book: book, section: section.number) {
            url = LiveAudioStore.file(book: book, section: section.number)
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        let item = LiveAudioPlayer.item(url)
        recording.replaceCurrentItem(with: item)
        let start = min(Self.recordingStart, max(Double(section.seconds) - Self.recordingSeconds, 0))
        recording.seek(to: CMTime(seconds: start, preferredTimescale: 600))
        recording.play()
        task = Task {
            // Ждём, пока запись загрузится; не загрузилась за 15 секунд — нет связи
            let began = Date()
            while !Task.isCancelled, current == run, recording.timeControlStatus != .playing {
                if item.status == .failed || Date().timeIntervalSince(began) > 15 {
                    stop()
                    return
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
            guard !Task.isCancelled, current == run else { return }
            isPlaying = true
            try? await Task.sleep(for: .seconds(Self.recordingSeconds))
            if !Task.isCancelled, current == run { stop() }
        }
    }
}
