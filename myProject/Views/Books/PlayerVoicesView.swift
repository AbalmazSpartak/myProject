import SwiftUI
import AVFoundation

/// Окно «Главы» из плеера (Stream): переключатель «Главы | Озвучка»
enum ReaderContentsTab: Hashable {
    case chapters, voices
}

/// Плеер → «Главы» → «Озвучка» (только Stream, просьба пользователя 2026-12-16):
/// голос по умолчанию для книги — Kokoro или скачанный «Живой голос»; голоса Kokoro с фильтром
/// «Все / Женский / Мужской» и «Прослушать»; записи «Живого голоса» LibriVox для этой книги
struct PlayerVoicesView: View {
    let book: Book
    let language: String
    /// Выбран голос Kokoro (номер из NeuralVoice.voices): книга дальше читается им
    let onKokoro: (Int) -> Void
    /// Голос по умолчанию — нейросетевой: живой голос сам больше не включается
    let onPreferNeural: () -> Void
    /// Запись LibriVox: окно закрывается, книга слушается этой записью
    let onLive: (LibriVox.Audiobook) -> Void
    /// Перед «Прослушать» — книга на паузу, чтобы голоса не звучали вместе
    let onPreview: () -> Void

    private enum Gender: CaseIterable {
        case all, female, male

        var title: String {
            switch self {
            case .all: String(localized: "Все")
            case .female: String(localized: "Женский")
            case .male: String(localized: "Мужской")
            }
        }

        func allows(_ voice: NeuralVoice.Voice) -> Bool {
            switch self {
            case .all: true
            case .female: voice.female
            case .male: !voice.female
            }
        }
    }

    private enum LiveState {
        case searching, found([LibriVox.Audiobook]), failed
    }

    @State private var gender = Gender.all
    @State private var live = LiveState.searching
    @State private var prefersLive = false
    @State private var preview = VoicePreview()

    private var neural: NeuralVoice { NeuralVoice.shared }
    private var isEnglish: Bool { NeuralVoice.languageCode(language) == "en" }
    /// Kokoro на нейроядре — все 28 голосов; на процессоре — 11 (0–10)
    private var voices: [NeuralVoice.Voice] {
        if KokoroML.shared.isReady { return NeuralVoice.voices }
        return neural.phase == .ready ? NeuralVoice.cpuVoices : []
    }
    /// Голос Kokoro, которым сейчас читаются английские книги
    private var currentKokoro: Int? {
        let choice = neural.bookChoice(language)
        guard choice.hasPrefix("kokoro:") else { return nil }
        return Int(choice.dropFirst(7))
    }
    /// Запись этой книги на телефоне и сколько её глав скачано
    private var savedLive: (audiobook: LibriVox.Audiobook, downloaded: Int)? {
        guard let saved = LiveAudioStore.audiobook(book: book.id) else { return nil }
        let count = LiveAudioStore.downloadedCount(book: book.id, audiobook: saved)
        return count > 0 ? (saved, count) : nil
    }

    var body: some View {
        List {
            defaultSection
            kokoroSection
            liveSection
        }
        .brandListBackground()
        .task {
            prefersLive = LiveAudioStore.prefersLive(book: book.id)
            await loadLive()
        }
        .onDisappear { preview.stop() }
    }

    // MARK: - Голос по умолчанию

    private var defaultSection: some View {
        Section {
            Button {
                prefersLive = false
                onPreferNeural()
            } label: {
                row(neural.bookVoiceTitle(language), subtitle: String(localized: "нейросетевой голос"), isOn: !prefersLive)
            }
            .lxRowPlate()
            if let saved = savedLive {
                Button { onLive(saved.audiobook) } label: {
                    row(String(localized: "Живой голос · \(liveTitle(saved.audiobook))"),
                        subtitle: String(localized: "скачано глав: \(saved.downloaded) из \(saved.audiobook.sections.count)"),
                        isOn: prefersLive)
                }
                .lxRowPlate()
            }
        } header: {
            Text("Голос по умолчанию")
        } footer: {
            Text("Им книга читается по ▶ — и в следующий раз тоже. Скачанный «Живой голос» тоже можно выбрать.")
        }
    }

    // MARK: - Голоса Kokoro

    @ViewBuilder
    private var kokoroSection: some View {
        if !isEnglish {
            Section {
                Text("Голоса Kokoro читают только английские книги.")
                    .foregroundColor(Color.brandMuted)
                    .lxRowPlate()
            } header: {
                Text("Голоса Kokoro")
            }
        } else if voices.isEmpty {
            Section {
                Text("Голоса появятся, когда вы скачаете голос: Настройки → «Озвучка» → «Нейросетевой голос».")
                    .foregroundColor(Color.brandMuted)
                    .lxRowPlate()
            } header: {
                Text("Голоса Kokoro")
            }
        } else {
            Section {
                HStack(spacing: 8) {
                    ForEach(Gender.allCases, id: \.self) { item in
                        LXChip(title: item.title, isOn: gender == item) { gender = item }
                    }
                    Spacer(minLength: 0)
                }
                .lxRowPlate()
                ForEach(voices.filter(gender.allows)) { voice in
                    voiceRow(voice)
                }
            } header: {
                Text("Голоса Kokoro")
            } footer: {
                // На iOS 26.4+ нейроядро у Kokoro не включаем — туда и не зовём
                if KokoroML.isSupported, !KokoroML.shared.isReady {
                    Text("Ещё \(NeuralVoice.voices.count - NeuralVoice.cpuVoiceCount) голосов и чистый звук, без звона — скачайте «Голос Kokoro»: Настройки → «Озвучка» → «Нейросетевой голос».")
                }
            }
        }
    }

    private func voiceRow(_ voice: NeuralVoice.Voice) -> some View {
        HStack(spacing: 12) {
            Button {
                preview.stop()
                prefersLive = false
                onKokoro(voice.id)
            } label: {
                row(voice.name, subtitle: subtitle(voice), isOn: !prefersLive && currentKokoro == voice.id)
            }
            .buttonStyle(.plain)
            previewButton(voice)
        }
        .lxRowPlate()
    }

    private func previewButton(_ voice: NeuralVoice.Voice) -> some View {
        Button {
            if preview.active == voice.id {
                preview.stop()
            } else {
                onPreview()
                preview.play(voice.id)
            }
        } label: {
            Group {
                if preview.preparing == voice.id {
                    ProgressView()
                } else {
                    Image(systemName: preview.playing == voice.id ? "stop.circle.fill" : "play.circle")
                        .scaledFont(size: 24)
                        .foregroundStyle(Color.brandTint)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preview.active == voice.id ? String(localized: "Остановить") : String(localized: "Прослушать \(voice.name)"))
    }

    private func subtitle(_ voice: NeuralVoice.Voice) -> String {
        let gender = voice.female ? String(localized: "женский") : String(localized: "мужской")
        let accent = voice.accentCode == "en-GB" ? String(localized: "британский") : String(localized: "американский")
        return "\(gender) · \(accent)"
    }

    // MARK: - Живой голос

    @ViewBuilder
    private var liveSection: some View {
        Section {
            switch live {
            case .searching:
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Ищу записи LibriVox…")
                        .foregroundColor(Color.brandMuted)
                }
                .lxRowPlate()
            case .found(let recordings) where recordings.isEmpty:
                Text(book.gutenbergID == nil ? "Живой голос есть только у книг из каталога." : "Для этой книги записи нет.")
                    .foregroundColor(Color.brandMuted)
                    .lxRowPlate()
            case .found(let recordings):
                ForEach(recordings) { audiobook in
                    Button { onLive(audiobook) } label: {
                        row(liveTitle(audiobook), subtitle: liveSubtitle(audiobook),
                            isOn: prefersLive && LiveAudioStore.audiobook(book: book.id)?.id == audiobook.id)
                    }
                    .lxRowPlate()
                }
            case .failed:
                Button { Task { await loadLive() } } label: {
                    Label("LibriVox не ответил. Попробовать снова", systemImage: "arrow.clockwise")
                }
                .lxRowPlate()
            }
        } header: {
            Text("Живой голос")
        } footer: {
            Text("Записи чтецов LibriVox. Скачанные главы слушаются без интернета.")
        }
    }

    private func liveTitle(_ audiobook: LibriVox.Audiobook) -> String {
        audiobook.readerText.isEmpty ? String(localized: "Запись LibriVox") : audiobook.readerText.capitalizedFirst
    }

    private func liveSubtitle(_ audiobook: LibriVox.Audiobook) -> String {
        let duration = LibriVox.durationText(audiobook.seconds)
        guard LiveAudioStore.audiobook(book: book.id)?.id == audiobook.id else { return duration }
        let count = LiveAudioStore.downloadedCount(book: book.id, audiobook: audiobook)
        return count > 0 ? String(localized: "\(duration) · скачано глав: \(count) из \(audiobook.sections.count)") : duration
    }

    private func loadLive() async {
        live = .searching
        guard let found = await LiveAudioLookup.recordings(for: book) else {
            live = .failed
            return
        }
        live = .found(found)
    }

    // MARK: - Строка

    private func row(_ title: String, subtitle: String, isOn: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundColor(.brandDark)
                    .lineLimit(2)
                Text(subtitle)
                    .scaledFont(size: 13)
                    .foregroundColor(Color.brandMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if isOn {
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.brandTint)
            }
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// «Прослушать» голос Kokoro: короткая фраза своим проигрывателем — книга и настройки «Озвучки» не трогаются
@MainActor
@Observable
final class VoicePreview {
    /// Фраза готовится
    private(set) var preparing: Int?
    /// Фраза звучит
    private(set) var playing: Int?
    var active: Int? { preparing ?? playing }

    private var task: Task<Void, Never>?
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var rate: Double?
    /// Номер последнего запуска: окончание старой фразы не сбрасывает новую
    private var run = 0

    private static let text = "Hello! This is how books will sound."

    func play(_ id: Int) {
        stop()
        guard let voice = Self.voice(id) else { return }
        run += 1
        let current = run
        preparing = id
        task = Task {
            let result = try? await NeuralVoice.shared.bookAudio(Self.text, voice: voice,
                                                                 speed: Float(SpeechSettings.bookNeuralSpeedFactor))
            guard !Task.isCancelled, current == run else { return }
            preparing = nil
            guard let audio = result?.audio, start(audio, run: current) else { return }
            playing = id
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        run += 1
        preparing = nil
        playing = nil
        if rate != nil { node.stop() }
    }

    /// Kokoro на нейроядре — если скачан; иначе Kokoro на процессоре (у голосов только нейроядра — похожий)
    private static func voice(_ id: Int) -> NeuralVoice.BookVoice? {
        if KokoroML.shared.isReady {
            return NeuralVoice.BookVoice(engine: .kokoroML(NeuralVoice.kokoroName(id)), speaker: 0)
        }
        guard NeuralVoice.shared.phase == .ready else { return nil }
        return NeuralVoice.BookVoice(engine: .sherpa(.kokoro(NeuralVoice.modelFolder)), speaker: NeuralVoice.cpuSpeaker(id))
    }

    private func start(_ audio: NeuralVoiceEngine.Audio, run current: Int) -> Bool {
        let sampleRate = Double(audio.sampleRate)
        guard !audio.samples.isEmpty, let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(audio.samples.count)),
              let channel = buffer.floatChannelData?[0] else { return false }
        if rate != sampleRate {
            engine.stop()
            if rate == nil { engine.attach(node) } else { engine.disconnectNodeOutput(node) }
            engine.connect(node, to: engine.mainMixerNode, format: format)
            rate = sampleRate
        }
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
                self.playing = nil
            }
        }
        node.play()
        return true
    }
}
