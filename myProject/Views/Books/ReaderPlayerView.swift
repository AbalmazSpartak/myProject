import SwiftUI

/// Таймер сна для чтения вслух: через время или в конце главы
enum SleepTimer: Hashable {
    case off
    case minutes(Int)
    case chapterEnd

    static let options: [SleepTimer] = [.off, .minutes(15), .minutes(30), .minutes(45), .minutes(60), .chapterEnd]

    var title: String {
        switch self {
        case .off: return String(localized: "Выключен")
        case .minutes(let minutes): return String(localized: "Через \(minutes) мин")
        case .chapterEnd: return String(localized: "В конце главы")
        }
    }
}

/// Экран слушания: обложка, глава, полоса прогресса со временем, пауза, шаг по предложениям, таймер сна, скорость, повтор предложения.
/// Лежит поверх читалки, чтение идёт тем же голосом; «Текст» убирает экран, и книга читается глазами
struct ReaderPlayerView: View {
    let book: Book
    let chapterTitle: String
    /// «Глава 2 из 12 · название» — номера считаются без титула и содержания; у них только название
    let chapterLabel: String
    /// Номер раздела в списке с единицы — для кнопок «предыдущая/следующая»
    let chapterNumber: Int
    let chapterCount: Int
    let paragraphs: [String]
    let speech: ReaderSpeech
    @Binding var speed: Double
    let sleep: SleepTimer
    let sleepEndsAt: Date?
    let onSleep: (SleepTimer) -> Void
    let onToggle: () -> Void
    /// Номер абзаца в главе, с которого читать
    let onSeek: (Int) -> Void
    /// -1 — предыдущая глава, 1 — следующая
    let onChapter: (Int) -> Void
    let onChapters: () -> Void
    /// «Вниз»: читалка решает — к странице книги (вошли послушать) или к тексту
    let onClose: () -> Void
    /// «Текст»: показать текст книги
    let onText: () -> Void
    /// Язык книги — для списка голосов
    var language: String = BookLanguage.english
    /// Меню «Голос»: другой нейроголос или живая запись LibriVox
    var onNeuralVoice: (String) -> Void = { _ in }
    var onLiveVoice: (LibriVox.Audiobook) -> Void = { _ in }

    /// Сколько знаков в секунду на скорости 1×: время считается по тексту, поэтому приблизительное
    private static let charsPerSecond = 14.0

    /// Сколько знаков в главе до начала каждого абзаца
    @State private var starts: [Int] = []
    @State private var total = 0
    /// Пока двигают ползунок — его значение, а не место чтения
    @State private var dragFraction: Double?

    private var coverWidth: CGFloat { PadLayout.isPad ? 220 : 170 }

    private var spoken: Int {
        guard let paragraph = speech.paragraph, starts.indices.contains(paragraph) else { return 0 }
        return starts[paragraph] + (speech.word?.location ?? 0)
    }

    private var fraction: Double {
        dragFraction ?? (total > 0 ? min(Double(spoken) / Double(total), 1) : 0)
    }

    var body: some View {
        ZStack(alignment: .top) {
            background
            ScrollView {
                VStack(spacing: 22) {
                    topBar
                    cover
                    titleBlock
                    progress
                    controls
                    preparingNote
                    tools
                    chaptersButton
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
                .frame(maxWidth: PadLayout.columnWidth)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color.brandBackground.ignoresSafeArea())
        // Плеер на своём фоне, не на странице: тон стекла — от темы
        .environment(\.glassPageTone, nil)
        .task(id: chapterTitle) { prepare() }
    }

    // MARK: - Верх

    /// Размытая обложка сверху, плавно уходит в фон
    private var background: some View {
        Group {
            if AppDesign.isSketch {
                // «Скетч» плоский: без размытой обложки
                Color.clear
            } else if let data = book.coverData, let image = CoverCache.image(data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 30)
                    .opacity(0.5)
            } else {
                Color.brandTint.opacity(0.3)
            }
        }
        // «Стекло»: размытая обложка выше, чтобы панели лежали на ней
        .frame(height: AppDesign.isGlass ? 560 : 300)
        .clipped()
        .mask(LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom))
        .frame(maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
    }

    private var topBar: some View {
        HStack {
            Button(action: onClose) {
                Image(systemName: "chevron.down")
                    .scaledFont(size: 20, weight: .semibold)
                    .foregroundColor(.brandDark)
                    .frame(width: 40, height: 40, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Скрыть плеер")
            // Название книги — в верхней строке, как у плеера живого голоса
            Text(book.title)
                .scaledFont(size: 17, weight: .semibold)
                .foregroundColor(.brandDark)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private var cover: some View {
        if AppDesign.isSketch {
            NewCover(book: book, shadow: NewStyle.peach, offset: 6)
                .frame(width: coverWidth)
                .padding(.trailing, 6)
        } else {
            classicCover
        }
    }

    private var classicCover: some View {
        Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .frame(width: coverWidth)
            .overlay { BookCover(data: book.coverData, title: book.title) }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 12, x: 0, y: 6)
    }

    /// Крупно — глава («Marley’s ghost»), ниже — «автор · Глава 1 из 5»: так же, как у плеера живого голоса
    private var titleBlock: some View {
        VStack(spacing: 4) {
            Text(headline)
                .scaledFont(size: 22, weight: .semibold, design: .serif)
                .foregroundColor(.brandDark)
                .multilineTextAlignment(.center)
                .lineLimit(3)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .scaledFont(size: 14)
                    .foregroundColor(Color.brandMuted)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            BookVoiceMenu(book: book, language: language, current: .neural(NeuralVoice.shared.bookChoice(language)),
                          onNeural: onNeuralVoice, onLive: onLiveVoice)
                .padding(.top, 4)
        }
    }

    /// «Глава 1 из 5» из подписи главы; у вступления и содержания — пусто
    private var position: String {
        let place = chapterLabel.components(separatedBy: " · ").first ?? ""
        // «Глава 1 из 5» / «Chapter 1 of 5» — слово, номер, слово, число
        return place.range(of: #"^\S+ \d+ \S+ \d+$"#, options: .regularExpression) != nil ? place : ""
    }

    /// Своё название главы без «Глава 3»/«STAVE ONE.»; nil — у главы только номер
    private var chapterName: String? {
        let title = chapterTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        return ChapterNumbering.cleanTitle(title)
    }

    /// Крупно: название главы; только номер — «Глава 1 из 10»; ничего — название книги
    private var headline: String {
        chapterName ?? (position.isEmpty ? (chapterTitle.isEmpty ? book.title : chapterTitle) : position)
    }

    /// «Charles Dickens · Глава 1 из 5»; номер уже крупно или его нет — только автор
    private var subtitle: String {
        let author = book.author.trimmingCharacters(in: .whitespacesAndNewlines)
        return [author, chapterName == nil ? "" : position].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: - Прогресс и кнопки

    private var progress: some View {
        VStack(spacing: 2) {
            Slider(value: Binding(get: { fraction }, set: { dragFraction = $0 }), in: 0...1) { editing in
                if !editing, let value = dragFraction {
                    dragFraction = nil
                    seek(to: value)
                }
            }
            .tint(AppDesign.isSketch ? Color.brandDark : Color.brandTint)
            HStack {
                Text(clock(fraction * seconds))
                Spacer()
                Text(clock(seconds))
            }
            .scaledFont(size: 13)
            .foregroundColor(Color.brandMuted)
            .monospacedDigit()
        }
    }

    private var seconds: Double {
        Double(total) / (Self.charsPerSecond * speed)
    }

    private func clock(_ value: Double) -> String {
        let whole = Int(value.rounded())
        return whole >= 3600
            ? String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60)
            : String(format: "%d:%02d", whole / 60, whole % 60)
    }

    private func seek(to value: Double) {
        let target = Int(value * Double(total))
        let paragraph = starts.lastIndex { $0 <= target } ?? 0
        onSeek(paragraph)
    }

    private var controls: some View {
        HStack(spacing: 18) {
            control("backward.end.fill", label: String(localized: "Предыдущая глава")) { onChapter(-1) }
                .disabled(chapterNumber <= 1)
            control("backward.fill", label: String(localized: "Предложение назад")) { speech.previousSentence() }
            Button(action: onToggle) {
                ZStack {
                    if isVoiceLoading {
                        // Голос грузится — кнопка серая и не нажимается, пока он не готов
                        Circle().fill(Color.brandMuted.opacity(0.3))
                            .overlay { if AppDesign.isSketch { Circle().stroke(Color.brandMuted, style: NewStyle.stroke) } }
                    } else if AppDesign.isSketch {
                        Circle().fill(NewStyle.yellow)
                            .overlay(Circle().stroke(NewStyle.outline, style: NewStyle.stroke))
                            .background(Circle().fill(NewStyle.yellowShadow).offset(x: 3, y: 3))
                    } else {
                        Circle().fill(Color.brandButton)
                    }
                    if isVoiceLoading {
                        ProgressView().tint(Color.brandDark)
                    } else {
                        Image(systemName: speech.isPlaying ? "pause.fill" : "play.fill")
                            .scaledFont(size: 28)
                            .foregroundColor(AppDesign.isSketch ? NewStyle.onYellow : .brandOnTint)
                    }
                }
                .frame(width: 68, height: 68)
            }
            .disabled(isVoiceLoading)
            .animation(.easeInOut(duration: 0.2), value: isVoiceLoading)
            .accessibilityLabel(isVoiceLoading ? "Голос загружается" : speech.isPlaying ? "Пауза" : "Читать вслух")
            control("forward.fill", label: String(localized: "Предложение вперёд")) { speech.nextSentence() }
            control("forward.end.fill", label: String(localized: "Следующая глава")) { onChapter(1) }
                .disabled(chapterNumber >= chapterCount)
        }
        .buttonStyle(.plain)
    }

    /// Голос ещё не готов: Kokoro грузится в память (до ~25 с после установки новой версии), заранее готовятся
    /// первые фразы (плеер открыт) или готовится первая фраза после ▶️
    private var isVoiceLoading: Bool {
        if speech.isPreparing || speech.isWarming { return true }
        guard case .kokoroML = NeuralVoice.shared.bookVoice(language: language)?.engine else { return false }
        let kokoro = KokoroML.shared
        return kokoro.isBusy && !kokoro.isLoaded
    }

    /// Голос готовит первую фразу (после установки или запуска приложения это может занять время) — видно, что не зависло.
    /// Место занято всегда: подпись не двигает кнопки
    private var preparingNote: some View {
        Text("Готовлю голос — в первый раз это дольше…")
            .scaledFont(size: 13)
            .foregroundColor(Color.brandMuted)
            .opacity(isVoiceLoading ? 1 : 0)
            .animation(.easeInOut(duration: 0.2), value: isVoiceLoading)
            .padding(.top, -10)
            .accessibilityHidden(!isVoiceLoading)
    }

    private func control(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .scaledFont(size: 20)
                .foregroundColor(.brandDark)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    // MARK: - Таймер, скорость, текст

    private var tools: some View {
        HStack(spacing: 0) {
            LXMenu {
                LXMenuPicker(title: String(localized: "Таймер сна"), selection: Binding(get: { sleep }, set: { onSleep($0) }), options: SleepTimer.options) { Text($0.title) }
            } label: {
                tool("moon.zzz", sleepTitle)
            }
            LXMenu {
                LXMenuPicker(title: String(localized: "Скорость"), selection: $speed, options: ReaderSpeech.speeds) { Text(speedTitle($0)) }
            } label: {
                tool("speedometer", speedTitle(speed))
            }
            // Повтор предложения: текущее звучит по кругу, пока не выключат
            Button { speech.setRepeatsSentence(!speech.repeatsSentence) } label: {
                tool("repeat.1", String(localized: "Повтор"), isOn: speech.repeatsSentence)
            }
            .accessibilityLabel("Повтор предложения")
            .accessibilityValue(speech.repeatsSentence ? "включён" : "выключен")
            Button(action: onText) {
                tool("text.book.closed", String(localized: "Текст"))
            }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .glassOr(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous)) {
            $0.background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.cardBackground))
                .sketchFrame(AppDesign.isSketch, radius: 14, shadow: NewStyle.blue, offset: 3)
        }
    }

    /// isOn — режим включён (повтор): мягкая подложка цвета акцента
    private func tool(_ icon: String, _ title: String, isOn: Bool = false) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .scaledFont(size: 20)
            Text(title)
                .scaledFont(size: 13)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundColor(isOn ? .brandOnSoft : .brandDark)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background {
            if isOn { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.brandAccent) }
        }
        .contentShape(Rectangle())
    }

    private var sleepTitle: String {
        switch sleep {
        case .off: return String(localized: "Таймер сна")
        case .chapterEnd: return String(localized: "До конца главы")
        case .minutes: return sleepEndsAt.map { Self.remaining(until: $0) } ?? String(localized: "Таймер сна")
        }
    }

    private static func remaining(until date: Date) -> String {
        String(localized: "Ещё \(max(Int((date.timeIntervalSinceNow / 60).rounded(.up)), 1)) мин")
    }

    private func speedTitle(_ value: Double) -> String {
        value == 1 ? "1×" : "\(value.formatted(.number.locale(AppLanguage.displayLocale)))×"
    }

    private var chaptersButton: some View {
        Button(action: onChapters) {
            VStack(spacing: 2) {
                Image(systemName: "chevron.up")
                Text("Главы")
                    .scaledFont(size: 13)
            }
            .foregroundColor(.brandDark)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Данные

    private func prepare() {
        var sum = 0
        starts = paragraphs.map { paragraph in
            defer { sum += paragraph.count }
            return sum
        }
        total = sum
    }
}
