import SwiftUI
import AVFoundation

/// Окно «Голос» плеера: кто читает книгу — диктор или нейроголос, проба каждого голоса
struct PlayerVoiceSheet: View {
    let book: Book
    let language: String
    let isLive: Bool
    let onNeural: (String) -> Void
    let onLive: (LibriVox.Audiobook) -> Void
    let onDownload: () -> Void
    let onPreview: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: String(localized: "Голос"))
            PlayerVoicesView(book: book, language: language, isLive: isLive, onNeural: onNeural, onLive: onLive, onDownload: onDownload, onPreview: onPreview)
        }
        .background(Color.brandBackground.ignoresSafeArea())
        .presentationDragIndicator(.visible)
    }
}

/// Голоса книги: живой голос (записи LibriVox) и нейроголоса. То же окно открывает «Сменить» на странице книги
struct PlayerVoicesView: View {
    let book: Book
    let language: String
    /// Книгу сейчас читает диктор
    let isLive: Bool
    /// Нейроголос: «kokoro:1», «piper:…» или «system» (голос iPhone). Книга дальше читается им
    let onNeural: (String) -> Void
    /// Запись LibriVox: книга слушается ею
    let onLive: (LibriVox.Audiobook) -> Void
    /// Нейроголос ещё не скачан — открыть загрузку
    let onDownload: () -> Void
    /// Перед пробой — книга на паузу, чтобы голоса не звучали вместе
    let onPreview: () -> Void

    private enum Gender: CaseIterable, Identifiable {
        case all, female, male
        var id: Self { self }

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
    @State private var showsOtherReaders = false
    @State private var preview = VoicePreview()

    private var neural: NeuralVoice { NeuralVoice.shared }
    private var isEnglish: Bool { NeuralVoice.languageCode(language) == "en" }
    /// Kokoro на нейроядре — все 28 голосов; на процессоре — 11 (0–10)
    private var voices: [NeuralVoice.Voice] {
        guard isEnglish else { return [] }
        if KokoroML.shared.isReady { return NeuralVoice.voices }
        return neural.phase == .ready ? NeuralVoice.cpuVoices : []
    }
    /// Чем книга читается (или будет читаться после диктора)
    private var choice: String { neural.bookChoice(language) }
    private var tint: Color { AppDesign.isSketch ? .brandDark : .brandTint }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                liveSection
                // Текст книги не скачан — читать нейроголосу нечего
                if !book.isTextPending { neuralSection }
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 32)
            .frame(maxWidth: PadLayout.columnWidth)
            .frame(maxWidth: .infinity)
        }
        .task { await loadLive() }
        .onDisappear { preview.stop() }
    }

    private func section<Content: View>(_ title: String, note: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .scaledFont(size: 14, weight: .medium)
                .foregroundStyle(Color.brandMuted)
                .accessibilityAddTraits(.isHeader)
            content()
            if let note {
                Text(note).scaledFont(size: 13).foregroundStyle(Color.brandMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Живой голос

    private var liveSection: some View {
        section(String(localized: "Живой голос: книгу читает человек"), note: isLive ? String(localized: "Чтец — волонтёр LibriVox, запись — общественное достояние. Скачанные главы играют без интернета, остальные — онлайн.") : nil) {
            BookPanel(radius: 20) {
                VStack(spacing: 0) {
                    switch live {
                    case .searching:
                        HStack(spacing: 10) {
                            ProgressView()
                            message(String(localized: "Ищу записи LibriVox…"))
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 56)
                    case .found(let recordings) where recordings.isEmpty:
                        message(book.gutenbergID == nil ? String(localized: "Живой голос есть только у книг из каталога.") : String(localized: "Для этой книги записи нет."))
                            .padding(.horizontal, 16)
                            .frame(minHeight: 56)
                    case .found(let recordings):
                        liveRows(recordings)
                    case .failed:
                        linkRow(String(localized: "LibriVox не ответил. Попробовать снова"), icon: "arrow.clockwise") { Task { await loadLive() } }
                    }
                }
            }
        }
    }

    /// Нынешний чтец (или первый найденный), остальные — под «Другой чтец»
    @ViewBuilder
    private func liveRows(_ recordings: [LibriVox.Audiobook]) -> some View {
        let shown = showsOtherReaders ? recordings : Array(recordings.prefix(1))
        ForEach(shown) { audiobook in
            if audiobook.id != shown.first?.id { LXDivider() }
            row(audiobook.readerName, detail: liveDetail(audiobook), isOn: isLive && LiveAudioStore.audiobook(book: book.id)?.id == audiobook.id,
                sample: .live(audiobook)) { onLive(audiobook) }
        }
        if !showsOtherReaders, recordings.count > 1 {
            LXDivider()
            linkRow(String(localized: "Другой чтец · записей: \(recordings.count - 1)"), icon: "chevron.down") {
                withAnimation(.easeInOut(duration: 0.2)) { showsOtherReaders = true }
            }
        }
    }

    private func liveDetail(_ audiobook: LibriVox.Audiobook) -> String {
        let duration = String(localized: "запись LibriVox · \(LibriVox.durationText(audiobook.seconds))")
        guard LiveAudioStore.audiobook(book: book.id)?.id == audiobook.id else { return duration }
        let count = LiveAudioStore.downloadedCount(book: book.id, audiobook: audiobook)
        if count == 0 { return duration }
        return "\(LibriVox.durationText(audiobook.seconds)) · " + (count >= audiobook.sections.count
            ? String(localized: "скачана целиком") : String(localized: "скачано \(BookCounts.chapters(count, of: audiobook.sections.count))"))
    }

    /// Все записи книги: выбранная — первой, дальше найденные (сначала те, где читает один человек)
    private func loadLive() async {
        let saved = LiveAudioStore.audiobook(book: book.id)
        func merged(_ found: [LibriVox.Audiobook]) -> [LibriVox.Audiobook] {
            guard let saved else { return found }
            return [saved] + found.filter { $0.id != saved.id }
        }
        live = saved.map { .found([$0]) } ?? .searching
        guard let found = await LiveAudioLookup.recordings(for: book) else {
            // Выбранная запись есть — её и оставляем, без «не ответил»
            if saved == nil { live = .failed }
            return
        }
        live = .found(merged(found))
    }

    // MARK: - Нейроголоса

    private var neuralSection: some View {
        section(String(localized: "Нейроголоса"), note: neuralNote) {
            if !voices.isEmpty { genders }
            BookPanel(radius: 20) {
                LazyVStack(spacing: 0) {
                    let shown = voices.filter(gender.allows)
                    ForEach(shown) { voice in
                        if voice.id != shown.first?.id { LXDivider() }
                        row(voice.name, detail: voice.spokenDetail, isOn: !isLive && choice == "kokoro:\(voice.id)", sample: .kokoro(voice.id)) {
                            onNeural("kokoro:\(voice.id)")
                        }
                    }
                    if voices.isEmpty { otherVoices }
                }
            }
        }
    }

    private var genders: some View {
        HStack(spacing: 8) {
            ForEach(Gender.allCases) { item in
                LXChip(title: title(item), isOn: gender == item) { gender = item }
            }
            Spacer(minLength: 0)
        }
    }

    private func title(_ gender: Gender) -> String {
        switch gender {
        case .all: String(localized: "Все \(voices.count)")
        case .female: String(localized: "Женские")
        case .male: String(localized: "Мужские")
        }
    }

    /// Kokoro не скачан или книга не английская: голос Piper этого языка, голос iPhone и загрузка
    @ViewBuilder
    private var otherVoices: some View {
        let status = neural.bookVoiceStatus(language)
        let code = NeuralVoice.languageCode(language)
        if let piper = NeuralVoice.installedPiper(language: code) {
            row("Piper", detail: piper.title, isOn: !isLive && status == .on) { onNeural("piper:\(piper.rawValue)") }
            LXDivider()
        }
        row(String(localized: "Голос iPhone"), detail: String(localized: "проще, работает сразу"), isOn: !isLive && status != .on) { onNeural("system") }
        if status == .missing {
            LXDivider()
            linkRow(String(localized: "Скачать нейроголос"), icon: "arrow.down.circle", action: onDownload)
        }
    }

    private var neuralNote: String? {
        if voices.isEmpty {
            return neural.bookVoiceStatus(language) == .unavailable ? String(localized: "Для языка этой книги нейроголоса пока нет.") : nil
        }
        // На iOS 26.4+ нейроядро у Kokoro не включаем — туда и не зовём
        guard KokoroML.isSupported, !KokoroML.shared.isReady else { return nil }
        return String(localized: "Ещё \(NeuralVoice.voices.count - NeuralVoice.cpuVoiceCount) голосов и чистый звук, без звона — скачайте «Голос Kokoro»: Настройки → «Озвучка» → «Нейросетевой голос».")
    }

    // MARK: - Строки

    /// Голос: нажатие выбирает его, кружок справа — послушать
    private func row(_ title: String, detail: String, isOn: Bool, sample: VoicePreview.Sample? = nil, onSelect: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Button {
                preview.stop()
                onSelect()
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .scaledFont(size: 16, weight: .semibold)
                            .foregroundStyle(Color.brandDark)
                            .lineLimit(2)
                        Text(detail)
                            .scaledFont(size: 14)
                            .foregroundStyle(Color.brandMuted)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    if isOn {
                        Image(systemName: "checkmark").scaledFont(size: 16, weight: .semibold).foregroundStyle(tint)
                    }
                }
                .padding(.vertical, 9)
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.sheet)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
            if let sample { sampleButton(sample, title: title) }
        }
        .padding(.leading, 16)
        .padding(.trailing, sample == nil ? 16 : 8)
    }

    private func sampleButton(_ sample: VoicePreview.Sample, title: String) -> some View {
        let isActive = preview.active == sample
        return Button {
            if isActive {
                preview.stop()
            } else {
                onPreview()
                preview.play(sample, book: book.id)
            }
        } label: {
            Group {
                if isActive, !preview.isPlaying {
                    ProgressView()
                } else {
                    Image(systemName: isActive ? "stop.fill" : "play.fill").scaledFont(size: 13).foregroundStyle(tint)
                }
            }
            .frame(width: 36, height: 36)
            .background(Circle().fill(Color.brandFill))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.sheet)
        .accessibilityLabel(isActive ? String(localized: "Остановить") : String(localized: "Прослушать \(title)"))
    }

    private func linkRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(title).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: icon).scaledFont(size: 14, weight: .semibold)
            }
            .scaledFont(size: 16, weight: .semibold)
            .foregroundStyle(tint)
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.sheet)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .scaledFont(size: 15)
            .foregroundStyle(Color.brandMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
