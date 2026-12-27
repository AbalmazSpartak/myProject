import SwiftUI

/// «Озвучка» на странице книги: нейроголос и «Живой голос» — что уже есть и по одной кнопке. Голоса, главы и удаление — в окне
struct BookAudioSection: View {
    let audio: BookAudio
    /// Открыть окно «Озвучка»
    let onOpen: () -> Void
    /// Слушать «Живой голос»
    let onLive: () -> Void
    /// Нейроголос для языка книги не скачан — открыть его загрузку
    let onVoice: () -> Void

    @State private var recorder = AudiobookRecorder.shared
    @State private var downloader = LiveAudioDownloader.shared

    var body: some View {
        BookSection(title: String(localized: "Озвучка")) {
            BookPanel {
                VStack(spacing: 0) {
                    if !audio.book.isTextPending {
                        neuralRow
                        LXDivider()
                    }
                    if audio.isSearching || audio.live != nil {
                        liveRow
                        LXDivider()
                    }
                    Button(action: onOpen) {
                        HStack {
                            Text("Голоса, главы, удаление")
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").scaledFont(size: 13, weight: .semibold)
                        }
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(AppDesign.isSketch ? Color.brandDark : Color.brandTint)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Нейроголос

    private var neuralRow: some View {
        let job = recorder.isRecording(audio.book.id) ? recorder.job : nil
        let title = audio.voice.map { String(localized: "Нейроголос \(NeuralVoice.name(of: $0))") } ?? String(localized: "Нейроголос")
        return BookAudioRow(icon: "waveform", title: title, subtitle: neuralText(job), isWarning: job == nil && failure != nil,
                            progress: job?.fraction, onOpen: onOpen) {
            if job != nil {
                BookPillButton(title: String(localized: "Остановить")) { recorder.cancel() }
            } else if audio.outline != nil {
                switch audio.voiceStatus {
                case .on:
                    if !audio.isComplete { BookPillButton(title: String(localized: "Записать"), isEnabled: recorder.job == nil) { audio.record() } }
                case .off:
                    BookPillButton(title: String(localized: "Включить")) { audio.turnVoiceOn() }
                case .missing:
                    BookPillButton(title: String(localized: "Скачать"), action: onVoice)
                case .unavailable:
                    EmptyView()
                }
            }
        }
    }

    private var failure: String? {
        recorder.failure.flatMap { $0.bookID == audio.book.id ? $0.text : nil }
    }

    private func neuralText(_ job: AudiobookRecorder.Job?) -> String {
        if let job { return BookAudioText.recording(job, outline: audio.outline) + String(localized: ". Не закрывайте приложение") }
        guard audio.outline != nil else { return String(localized: "Разбираю книгу…") }
        guard audio.voice != nil else { return audio.voiceNote }
        if let failure { return failure }
        let size = BookAudioText.size(audio.neuralSize)
        if audio.isComplete { return String(localized: "Записана вся книга · \(size)") }
        if !audio.recorded.isEmpty { return "\(audio.recordedText) · \(size)" }
        return audio.started.isEmpty ? String(localized: "пока без записи") : String(localized: "запись начата")
    }

    // MARK: - «Живой голос»

    private var liveRow: some View {
        let job = downloader.job.flatMap { $0.book == audio.book.id ? $0 : nil }
        let total = audio.live?.sections.count ?? 0
        return BookAudioRow(icon: "person.wave.2", title: String(localized: "Живой голос"), subtitle: liveText(job),
                            isWarning: job == nil && liveFailure != nil, progress: job?.fraction, onOpen: onOpen) {
            if audio.live == nil {
                ProgressView()
            } else if job != nil {
                BookPillButton(title: String(localized: "Остановить")) { downloader.cancel() }
            } else if audio.saved != nil, audio.downloaded >= total {
                BookPillButton(title: String(localized: "Слушать"), action: onLive)
            } else {
                BookPillButton(title: String(localized: "Скачать"), isEnabled: downloader.job == nil) { audio.downloadLive() }
            }
        }
    }

    private var liveFailure: String? {
        audio.liveError ?? downloader.failure.flatMap { $0.book == audio.book.id ? $0.text : nil }
    }

    private func liveText(_ job: LiveAudioDownloader.Job?) -> String {
        guard let live = audio.live else { return String(localized: "Ищу запись в LibriVox…") }
        if let job { return String(localized: "Скачиваю: \(BookCounts.chapters(job.done, of: job.total)). Не закрывайте приложение") }
        if let liveFailure { return liveFailure }
        guard audio.saved != nil, audio.downloaded > 0 else { return "\(live.readerName), \(LibriVox.durationText(live.seconds))" }
        if audio.downloaded >= live.sections.count { return String(localized: "\(live.readerName) · скачано, \(BookAudioText.size(audio.liveSize))") }
        return String(localized: "\(live.readerName) · скачано \(BookCounts.chapters(audio.downloaded, of: live.sections.count))")
    }
}

/// Нейроголос для языка книги ещё не скачан: сразу его загрузка, а не путь по настройкам.
/// Английская книга — Kokoro и Piper, другая — голоса её языка
struct BookVoiceDownload: View {
    let language: String?

    var body: some View {
        let code = NeuralVoice.languageCode(language ?? BookLanguage.english)
        Group {
            if code != BookLanguage.english, let voices = NeuralVoice.PiperVoice.languages.first(where: { $0.code == code }) {
                BookLanguageVoiceView(code: voices.code, title: voices.title)
            } else {
                NeuralVoiceSettingsView()
            }
        }
        .onAppear { NeuralVoice.shared.forgetSystemFallback(code) }
    }
}

/// Подписи записи и загрузки — одни и те же на странице и в окне
enum BookAudioText {
    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// «Записываю главу 4 · 62% · осталось ≈ 12 мин»
    static func recording(_ job: AudiobookRecorder.Job, outline: BookOutline?) -> String {
        let number = outline.flatMap { $0.numbering.numbers.indices.contains(job.chapter) ? $0.numbering.numbers[job.chapter] : nil }
        let head = number.map { String(localized: "Записываю главу \($0)") } ?? String(localized: "Записываю")
        return "\(head) · \(Int(job.fraction * 100))%" + (job.remainingText.map { String(localized: " · осталось \($0.replacing(" ", with: "\u{A0}"))") } ?? "")
    }
}

/// Строка «Озвучки»: значок, название, что с записью, справа — кнопка. Нажатие на саму строку — окно с подробностями
private struct BookAudioRow<Trailing: View>: View {
    let icon: String
    let title: String
    let subtitle: String
    var isWarning = false
    /// Идёт запись или загрузка — полоса под текстом
    var progress: Double?
    let onOpen: () -> Void
    @ViewBuilder var trailing: Trailing

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Крупный текст: кнопка под текстом, а не сбоку
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    Image(systemName: icon)
                        .scaledFont(size: 21)
                        .foregroundStyle(Color.brandMuted)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .scaledFont(size: 16, weight: .semibold)
                            .foregroundStyle(Color.brandDark)
                        Text(subtitle)
                            .scaledFont(size: 14)
                            .foregroundStyle(isWarning ? Color.statusLearning : Color.brandMuted)
                        if let progress {
                            BookProgressBar(value: progress).padding(.top, 8)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            trailing
        }
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .padding(.vertical, 13)
        .frame(minHeight: 72)
    }
}

/// Кнопка-капсула в карточках страницы книги: «Записать», «Скачать», «Остановить»
struct BookPillButton: View {
    let title: String
    var systemImage: String?
    var isEnabled = true
    /// Во всю ширину — в окне «Озвучка»
    var isWide = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage).scaledFont(size: 14, weight: .semibold) }
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .scaledFont(size: 15, weight: .semibold)
            .foregroundStyle(!isEnabled ? Color.brandMuted : AppDesign.isSketch ? Color.brandDark : Color.brandOnSoft)
            .padding(.horizontal, 14)
            .frame(maxWidth: isWide ? .infinity : nil, minHeight: 44)
            .background(!isEnabled ? Color.brandFill : AppDesign.isSketch ? NewStyle.pastels[1] : Color.brandAccent, in: Capsule())
            .sketchFrame(AppDesign.isSketch, radius: 22, offset: 2)
            .contentShape(Capsule())
        }
        .buttonStyle(.sheet)
        .disabled(!isEnabled)
        .fixedSize(horizontal: !isWide, vertical: false)
    }
}
