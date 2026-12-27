import SwiftUI
import UIKit

// MARK: - Быстрое чтение (RSVP): слова по одному посередине экрана, одна буква — точка фокуса для глаза

/// Настройки быстрого чтения (кнопка ⚙ на его экране); все — в резервной копии
enum RSVPSettings {
    static let wpmKey = "rsvp_wpm"
    static let punctuationKey = "rsvp_punctuation_ms"
    static let startDelayKey = "rsvp_start_delay"
    static let wordsKey = "rsvp_words_per_flash"
    static let fontKey = "rsvp_font_step"
    static let hyphensKey = "rsvp_split_hyphens"
    static let rampKey = "rsvp_ramp"
    static let longWordsKey = "rsvp_long_words"
    static let focusKey = "rsvp_focus_color"
    static let contextKey = "rsvp_context_shown"
    static let allKeys = [wpmKey, punctuationKey, startDelayKey, wordsKey, fontKey, hyphensKey, rampKey, longWordsKey, focusKey, contextKey]

    static let defaultWPM = 300
    static let wpmRange = 100...1000
    static let wpmStep = 25
    static let speeds = Array(stride(from: 100, through: 1000, by: 50))
    static let defaultPunctuation = 100
    static let punctuationDelays = [0, 50, 100, 150, 200, 300, 500]
    static let defaultStartDelay = 1
    static let startDelays = [0, 1, 2, 3, 5]
    static let wordCounts = [1, 2, 3]
    static let defaultFont = 5
    static let fontSteps = 1...10
    /// Цвет буквы фокуса: тёмно-синий, красный, синий, зелёный, оранжевый, фиолетовый
    static let focusColors: [Color] = [
        Color(red: 0.04, green: 0.38, blue: 0.78), Color(red: 0.94, green: 0.27, blue: 0.27),
        Color(red: 0.23, green: 0.51, blue: 0.96), Color(red: 0.13, green: 0.77, blue: 0.37),
        Color(red: 0.98, green: 0.45, blue: 0.09), Color(red: 0.66, green: 0.33, blue: 0.97),
    ]

    private static func int(_ key: String, _ fallback: Int) -> Int { UserDefaults.standard.object(forKey: key) as? Int ?? fallback }
    static var wpm: Int { min(max(int(wpmKey, defaultWPM), wpmRange.lowerBound), wpmRange.upperBound) }
    static var punctuationDelay: Int { int(punctuationKey, defaultPunctuation) }
    static var startDelay: Int { int(startDelayKey, defaultStartDelay) }
    static var wordsPerFlash: Int { min(max(int(wordsKey, 1), 1), 3) }
    static var splitsHyphens: Bool { UserDefaults.standard.bool(forKey: hyphensKey) }
    static var ramps: Bool { UserDefaults.standard.bool(forKey: rampKey) }
    static var longWordsSlower: Bool { UserDefaults.standard.bool(forKey: longWordsKey) }

    static func focusColor(_ index: Int) -> Color { focusColors[min(max(index, 0), focusColors.count - 1)] }
    /// Размер слова: ступень 1…10 → 30…84 точки
    static func wordSize(_ step: Int) -> CGFloat { 24 + CGFloat(min(max(step, fontSteps.lowerBound), fontSteps.upperBound)) * 6 }
}

/// Слово главы: абзац и место в нём (UTF-16, как NSRange)
struct RSVPWord {
    let paragraph: Int
    let range: NSRange
    let text: String
}

/// Абзац главы со словами: какие слова главы в нём — для «Контекста»
struct RSVPParagraph: Hashable {
    let paragraph: Int
    var words: Range<Int>
}

enum RSVPText {
    private static let token = try! NSRegularExpression(pattern: "\\S+")
    private static let hyphenPart = try! NSRegularExpression(pattern: "[^-‐–—]+[-‐–—]*|[-‐–—]+")
    private static let dashes = "-‐–—"

    /// Слова абзацев по порядку; «Разделить дефисы» — «well-known» показывается двумя словами: «well-», «known»
    static func words(_ paragraphs: [String], splitHyphens: Bool, skip: (String) -> Bool) -> [RSVPWord] {
        var result: [RSVPWord] = []
        for (index, paragraph) in paragraphs.enumerated() where !skip(paragraph) {
            let text = paragraph as NSString
            for match in token.matches(in: paragraph, range: NSRange(location: 0, length: text.length)) {
                let word = text.substring(with: match.range)
                let inner = word.dropFirst().dropLast()
                guard splitHyphens, inner.contains(where: { dashes.contains($0) }) else {
                    result.append(RSVPWord(paragraph: index, range: match.range, text: word))
                    continue
                }
                for part in hyphenPart.matches(in: word, range: NSRange(location: 0, length: (word as NSString).length)) {
                    let range = NSRange(location: match.range.location + part.range.location, length: part.range.length)
                    result.append(RSVPWord(paragraph: index, range: range, text: text.substring(with: range)))
                }
            }
        }
        return result
    }

    /// Буква фокуса: в коротком слове — вторая, в длинном — ближе к середине; кавычки и знаки вокруг не считаются.
    /// Несколько слов за показ — середина всей строки
    static func focusIndex(_ text: String, single: Bool) -> Int {
        let chars = Array(text)
        guard !chars.isEmpty else { return 0 }
        guard single else {
            let middle = chars.count / 2
            return chars[middle] == " " ? max(middle - 1, 0) : middle
        }
        guard let first = chars.firstIndex(where: { $0.isLetter || $0.isNumber }),
              let last = chars.lastIndex(where: { $0.isLetter || $0.isNumber }) else { return (chars.count - 1) / 2 }
        let length = last - first + 1
        let shift = length <= 1 ? 0 : length <= 5 ? 1 : length <= 9 ? 2 : length <= 13 ? 3 : 4
        return first + shift
    }
}

/// Где остановились в быстром чтении — у каждой книги своё, отдельно от места в читалке
enum RSVPPlace {
    private static func key(_ book: UUID) -> String { "rsvp_place_\(book.uuidString)" }

    static func load(_ book: UUID) -> (chapter: Int, paragraph: Int, location: Int)? {
        guard let parts = UserDefaults.standard.string(forKey: key(book))?.split(separator: "|").compactMap({ Int($0) }),
              parts.count == 3 else { return nil }
        return (parts[0], parts[1], parts[2])
    }

    static func save(_ book: UUID, chapter: Int, paragraph: Int, location: Int) {
        UserDefaults.standard.set("\(chapter)|\(paragraph)|\(location)", forKey: key(book))
    }
}

/// Ход быстрого чтения: слова главы, какое на экране, идёт ли показ. С голосом слова идут за ним
@Observable
final class RSVPReader: Identifiable {
    struct BookInfo {
        let id: UUID
        let title: String
        let author: String
        let cover: Data?
    }

    let chapters: [BookChapter]
    let book: BookInfo
    private let numbering: ChapterNumbering
    private let figures: ReaderFigures
    private(set) var chapterIndex = 0
    private(set) var words: [RSVPWord] = []
    /// Абзацы главы со словами и какие слова в каждом — для «Контекста»
    private(set) var paragraphs: [RSVPParagraph] = []
    private(set) var index = 0
    private(set) var isPlaying = false
    /// Задержка старта: сколько секунд осталось до первого слова
    private(set) var countdown: Int?
    private(set) var isVoiceOn = false
    /// Свой голос: голос читалки на это время молчит
    let voice = ReaderSpeech()
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Сколько слов показано с запуска — для «Разгона»
    @ObservationIgnored private var flashes = 0
    /// Место сдвинули, пока голос стоял, — продолжать с нового места, а не с прежнего
    @ObservationIgnored private var voiceMoved = true

    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    init(chapters: [BookChapter], numbering: ChapterNumbering, book: BookInfo, figures: ReaderFigures, language: String?,
         chapter: Int, paragraph: Int, location: Int) {
        self.chapters = chapters
        self.numbering = numbering
        self.book = book
        self.figures = figures
        voice.language = language
        voice.onChapterEnd = { [weak self] in self?.voiceChapterEnded() }
        load(chapter: min(max(chapter, 0), max(chapters.count - 1, 0)))
        index = wordIndex(paragraph: paragraph, location: location)
    }

    var chapterTitle: String { title(of: chapterIndex) }

    func title(of chapter: Int) -> String {
        let title = chapters[safe: chapter]?.title ?? ""
        let row = numbering.listTitle(for: chapter, title: title)
        return row.isEmpty ? numbering.name(for: chapter, title: title) : row
    }

    /// Слова на экране: подряд и из одного абзаца
    var group: Range<Int> {
        guard words.indices.contains(index) else { return index..<index }
        let limit = min(index + RSVPSettings.wordsPerFlash, words.count)
        var end = index + 1
        while end < limit, words[end].paragraph == words[index].paragraph { end += 1 }
        return index..<end
    }

    var shownText: String { words[group].map(\.text).joined(separator: " ") }

    /// Сколько осталось до конца главы: по скорости показа, с голосом — по обычному темпу речи
    var remainingSeconds: Int {
        let left = Double(max(words.count - index, 0))
        let speed = UserDefaults.standard.object(forKey: ReaderSpeech.speedKey) as? Double ?? 1
        let wpm = isVoiceOn ? 160 * speed : Double(RSVPSettings.wpm)
        return Int(left * 60 / max(wpm, 1))
    }

    private func load(chapter: Int) {
        chapterIndex = chapter
        let texts = chapters[safe: chapter]?.paragraphs ?? []
        let figures = figures
        words = RSVPText.words(texts, splitHyphens: RSVPSettings.splitsHyphens) { figures.id(of: $0) != nil || SpokenText.isPageMark($0) }
        var ranges: [RSVPParagraph] = []
        for (number, word) in words.enumerated() {
            if let last = ranges.last, last.paragraph == word.paragraph {
                ranges[ranges.count - 1].words = last.words.lowerBound..<(number + 1)
            } else {
                ranges.append(RSVPParagraph(paragraph: word.paragraph, words: number..<(number + 1)))
            }
        }
        paragraphs = ranges
        index = 0
        if isVoiceOn { loadVoice() }
    }

    func wordIndex(paragraph: Int, location: Int) -> Int {
        words.firstIndex { $0.paragraph > paragraph || ($0.paragraph == paragraph && NSMaxRange($0.range) > location) }
            ?? max(words.count - 1, 0)
    }

    // MARK: Показ

    func toggle() { isPlaying ? pause() : play() }

    func play(countdown delay: Bool = true) {
        guard !isPlaying, !words.isEmpty else { return }
        // Дочитали главу (и книгу) до конца — ▶ начинает главу сначала
        if index >= words.count - 1, !isVoiceOn { index = 0 }
        isPlaying = true
        flashes = 0
        task?.cancel()
        task = Task { [weak self] in await self?.run(delay: delay) }
    }

    func pause() {
        task?.cancel()
        task = nil
        countdown = nil
        isPlaying = false
        if isVoiceOn { voice.pause() }
    }

    private func run(delay: Bool) async {
        if delay {
            var left = RSVPSettings.startDelay
            while left > 0 {
                countdown = left
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                left -= 1
            }
            countdown = nil
        }
        if isVoiceOn {
            if voiceMoved || voice.paragraph == nil { startVoice() } else { voice.resume() }
            return
        }
        while !Task.isCancelled, isPlaying {
            let shown = group
            try? await Task.sleep(for: .seconds(duration(of: shown)))
            guard !Task.isCancelled, isPlaying else { return }
            // Пока слово стояло, место сдвинули (кнопки, ползунок, «Контекст») — дальше с нового места
            guard index == shown.lowerBound else { continue }
            flashes += 1
            if shown.upperBound < words.count {
                index = shown.upperBound
            } else if !advanceChapter() {
                isPlaying = false
                return
            }
        }
    }

    /// Время показа: слово — по скорости; дольше после запятой, точки и конца абзаца, у длинных слов; «Разгон» — с половины скорости
    func duration(of shown: Range<Int>) -> Double {
        let base = 60 / Double(RSVPSettings.wpm)
        var seconds = base * Double(max(shown.count, 1))
        if RSVPSettings.longWordsSlower {
            for word in words[shown] {
                let letters = word.text.filter { $0.isLetter || $0.isNumber }.count
                if letters > 7 { seconds += base * min(Double(letters - 7) / 6, 1) * 0.8 }
            }
        }
        if let last = shown.last.flatMap({ words[safe: $0] }) {
            let pause = Double(RSVPSettings.punctuationDelay) / 1000
            let mark = last.text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'”’»)]*")).last
            var extra = 0.0
            if let mark, ".!?…".contains(mark) { extra = pause * 2 } else if let mark, ",;:—–".contains(mark) { extra = pause }
            if let next = words[safe: shown.upperBound], next.paragraph != last.paragraph { extra = max(extra, pause * 2.5) }
            seconds += extra
        }
        if RSVPSettings.ramps, flashes < 10 { seconds /= 0.5 + 0.05 * Double(flashes) }
        return seconds
    }

    /// Следующая глава, где есть слова; дальше нет — false
    private func advanceChapter() -> Bool {
        var next = chapterIndex + 1
        while chapters.indices.contains(next) {
            load(chapter: next)
            if !words.isEmpty { return true }
            next += 1
        }
        return false
    }

    func step(by count: Int) { seek(to: index + count) }

    func seek(to target: Int) {
        guard !words.isEmpty else { return }
        let new = min(max(target, 0), words.count - 1)
        guard new != index else { return }
        index = new
        guard isVoiceOn else { return }
        if isPlaying, countdown == nil { startVoice() } else { voiceMoved = true }
    }

    func select(chapter: Int) {
        guard chapters.indices.contains(chapter), chapter != chapterIndex else { return }
        let wasPlaying = isPlaying
        pause()
        load(chapter: chapter)
        if wasPlaying { play() }
    }

    /// «Разделить дефисы» переключили — слова главы заново, место то же
    func retokenize() {
        let place = words[safe: index]
        let wasPlaying = isPlaying
        pause()
        let current = index
        load(chapter: chapterIndex)
        index = place.map { wordIndex(paragraph: $0.paragraph, location: $0.range.location) } ?? min(current, max(words.count - 1, 0))
        if wasPlaying { play(countdown: false) }
    }

    // MARK: Голос

    func setVoice(_ on: Bool) {
        guard on != isVoiceOn else { return }
        let wasPlaying = isPlaying
        pause()
        isVoiceOn = on
        if on { loadVoice() } else { voice.stop() }
        if wasPlaying { play(countdown: false) }
    }

    private func loadVoice() {
        voice.stop()
        guard let chapter = chapters[safe: chapterIndex] else { return }
        voice.load(paragraphs: chapter.paragraphs, chapterTitle: numbering.name(for: chapterIndex, title: chapter.title), bookTitle: book.title, author: book.author,
                   cover: book.cover, bookID: book.id, chapter: chapterIndex)
        voiceMoved = true
    }

    private func startVoice() {
        guard let word = words[safe: index] else { return }
        voiceMoved = false
        voice.start(from: word.paragraph, offset: word.range.location)
    }

    /// Голос сказал следующее слово — оно на экране
    func followVoice() {
        guard isVoiceOn, let paragraph = voice.paragraph else { return }
        let found = wordIndex(paragraph: paragraph, location: voice.word?.location ?? 0)
        if found != index { index = found }
    }

    /// Голос встал или пошёл сам (экран блокировки, наушники) — кнопка ▶ вслед за ним
    func voicePlayingChanged(_ playing: Bool) {
        guard isVoiceOn else { return }
        if playing, !isPlaying {
            isPlaying = true
        } else if !playing, isPlaying, voice.paragraph != nil, countdown == nil {
            isPlaying = false
        }
    }

    private func voiceChapterEnded() {
        guard isVoiceOn else { return }
        if advanceChapter() { startVoice() } else { isPlaying = false }
    }

    /// Выход: тишина, место запоминается
    func close() {
        pause()
        voice.stop()
        if let word = words[safe: index] {
            RSVPPlace.save(book.id, chapter: chapterIndex, paragraph: word.paragraph, location: word.range.location)
        }
    }
}

// MARK: - Окно «Начать чтение RSVP»

enum RSVPStartChoice { case chapterStart, saved, page }

struct RSVPStartDialog: View {
    let hasSaved: Bool
    let accent: Color
    let onPick: (RSVPStartChoice) -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .onTapGesture(perform: onCancel)
            VStack(alignment: .leading, spacing: 14) {
                Text("Начать чтение RSVP")
                    .scaledFont(size: 26, weight: .bold)
                Text("Выберите, где начать чтение")
                    .scaledFont(size: 17)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 8)
                option("play.fill", title: "С начала главы", detail: "Начать чтение с начала главы", choice: .chapterStart)
                if hasSaved {
                    option("bookmark.fill", title: "Продолжить", detail: "Продолжить с того места, где вы остановились", choice: .saved)
                }
                option("mappin", title: "С текущей страницы", detail: "Начать с того места, где вы сейчас читаете", choice: .page)
                Button(action: onCancel) {
                    Text("Отмена")
                        .scaledFont(size: 19, weight: .medium)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.secondary.opacity(0.35), lineWidth: 1.5))
                .padding(.top, 8)
            }
            .padding(24)
            .glassOr(.thick, in: RoundedRectangle(cornerRadius: 28, style: .continuous)) {
                $0.background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color(.secondarySystemBackground)))
            }
            .padding(.horizontal, 20)
        }
        .transition(.opacity)
    }

    private func option(_ icon: String, title: LocalizedStringKey, detail: LocalizedStringKey, choice: RSVPStartChoice) -> some View {
        Button { onPick(choice) } label: {
            HStack(spacing: 16) {
                Image(systemName: icon)
                    .scaledFont(size: 20, weight: .semibold)
                    .foregroundStyle(accent)
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(accent.opacity(0.15)))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).scaledFont(size: 19, weight: .semibold)
                    Text(detail).scaledFont(size: 15).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(.tertiarySystemFill)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Экран быстрого чтения

struct ReaderRSVPView: View {
    let reader: RSVPReader
    let style: ReaderStyle
    let onClose: () -> Void
    @AppStorage(RSVPSettings.wpmKey) private var wpm = RSVPSettings.defaultWPM
    @AppStorage(RSVPSettings.punctuationKey) private var punctuation = RSVPSettings.defaultPunctuation
    @AppStorage(RSVPSettings.startDelayKey) private var startDelay = RSVPSettings.defaultStartDelay
    @AppStorage(RSVPSettings.wordsKey) private var wordsPerFlash = 1
    @AppStorage(RSVPSettings.fontKey) private var fontStep = RSVPSettings.defaultFont
    @AppStorage(RSVPSettings.hyphensKey) private var splitHyphens = false
    @AppStorage(RSVPSettings.rampKey) private var ramp = false
    @AppStorage(RSVPSettings.longWordsKey) private var longWords = false
    @AppStorage(RSVPSettings.focusKey) private var focusIndex = 0
    @AppStorage(RSVPSettings.contextKey) private var showsContext = true
    @State private var showsSettings = false
    /// Ползунок тянут — показ стоит, отпустили — идёт дальше, если шёл
    @State private var resumesAfterSlider = false
    @Environment(\.scenePhase) private var scenePhase

    private var text: Color { style.text }
    private var focus: Color { RSVPSettings.focusColor(focusIndex) }

    var body: some View {
        VStack(spacing: 12) {
            topBar
            if reader.isVoiceOn { followBadge }
            RSVPContextView(reader: reader, typeface: style.typeface, color: text, focus: focus,
                            isShown: $showsContext, height: showsSettings ? 120 : 190)
            wordArea
            progress
            controls
            if showsSettings { settings }
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .foregroundStyle(text)
        .background(style.background.ignoresSafeArea())
        .preferredColorScheme(style.colorScheme)
        // «Стекло»: панели берут тон страницы
        .environment(\.glassPageTone, AppDesign.isGlass ? GlassPageTone(color: style.background, isDark: style.colorScheme.map { $0 == .dark }) : nil)
        .animation(.easeInOut(duration: 0.2), value: showsSettings)
        .animation(.easeInOut(duration: 0.2), value: reader.isVoiceOn)
        .onChange(of: reader.voice.word) { _, _ in reader.followVoice() }
        .onChange(of: reader.voice.paragraph) { _, _ in reader.followVoice() }
        .onChange(of: reader.voice.isPlaying) { _, playing in reader.voicePlayingChanged(playing) }
        .onChange(of: reader.isPlaying) { _, playing in UIApplication.shared.isIdleTimerDisabled = playing }
        // Ушли из приложения — показ встаёт; голос читает дальше, как обычно
        .onChange(of: scenePhase) { _, phase in if phase != .active, !reader.isVoiceOn { reader.pause() } }
        .onChange(of: splitHyphens) { _, _ in reader.retokenize() }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            reader.close()
        }
    }

    // MARK: Шапка

    private var topBar: some View {
        HStack(spacing: 10) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .scaledFont(size: 22, weight: .semibold)
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Закрыть")
            LXMenu {
                LXMenuPicker(title: String(localized: "Глава"), selection: chapterBinding, options: Array(reader.chapters.indices)) { chapter in
                    Text(reader.title(of: chapter))
                }
            } label: {
                pill {
                    Text(reader.chapterTitle).lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down").scaledFont(size: 13, weight: .semibold).opacity(0.6)
                }
            }
            .accessibilityLabel("Глава")
            if reader.isVoiceOn {
                // С голосом скорость — его темп
                pill {
                    Image(systemName: "lock.fill").scaledFont(size: 14)
                    Text("Темп аудио").lineLimit(1)
                }
                .fixedSize()
                .opacity(0.8)
            } else {
                LXMenu {
                    LXMenuPicker(title: String(localized: "Скорость"), selection: $wpm, options: speedOptions) { value in
                        Text(verbatim: "\(value) WPM")
                    }
                } label: {
                    pill {
                        Text(verbatim: "\(wpm)").fontWeight(.semibold).monospacedDigit()
                        Text(verbatim: "WPM").opacity(0.55)
                        Image(systemName: "chevron.down").scaledFont(size: 13, weight: .semibold).opacity(0.6)
                    }
                    .fixedSize()
                }
                .accessibilityLabel("Скорость")
            }
        }
    }

    private var speedOptions: [Int] { Array(Set(RSVPSettings.speeds + [wpm])).sorted() }

    private var chapterBinding: Binding<Int> {
        Binding(get: { reader.chapterIndex }, set: { reader.select(chapter: $0) })
    }

    private func pill<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 6) { content() }
            .scaledFont(size: 17)
            .padding(.horizontal, 14)
            .frame(height: 44)
            .frame(maxWidth: .infinity)
            .glassOr(.thin, in: Capsule()) {
                $0.background(Capsule().fill(text.opacity(0.05)))
                    .overlay(Capsule().stroke(text.opacity(0.18), lineWidth: 1))
            }
            .contentShape(Capsule())
    }

    private var followBadge: some View {
        HStack(spacing: 8) {
            Image(systemName: "speaker.wave.2.fill")
            Text("Следует за аудио")
        }
        .scaledFont(size: 16, weight: .medium)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .glassOr(.thin, in: Capsule()) { $0.background(Capsule().fill(text.opacity(0.08))) }
        .transition(.opacity)
    }

    // MARK: Слово

    private var wordArea: some View {
        VStack(spacing: 10) {
            guideLine
            ZStack {
                RSVPWordView(text: reader.shownText, focus: RSVPText.focusIndex(reader.shownText, single: reader.group.count <= 1),
                             size: RSVPSettings.wordSize(fontStep), typeface: style.typeface, color: text, focusColor: focus)
                    .opacity(reader.countdown == nil ? 1 : 0.35)
                if let countdown = reader.countdown {
                    Text(verbatim: "\(countdown)")
                        .scaledFont(size: 22, weight: .bold)
                        .monospacedDigit()
                        .foregroundStyle(focus)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(focus.opacity(0.15)))
                        .offset(y: RSVPSettings.wordSize(fontStep) * 0.95)
                }
            }
            guideLine
        }
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { reader.toggle() }
    }

    private var guideLine: some View {
        Rectangle().fill(text.opacity(0.22)).frame(width: 1).frame(maxHeight: .infinity)
    }

    // MARK: Прогресс и кнопки

    private var progress: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Прогресс главы")
                .textCase(.uppercase)
                .scaledFont(size: 15, weight: .semibold)
                .opacity(0.6)
            Text("Слово \((min(reader.index + 1, reader.words.count)).formatted()) из \(reader.words.count.formatted()) · осталось \(remaining)")
                .scaledFont(size: 16)
                .monospacedDigit()
                .opacity(0.6)
            let last = Double(max(reader.words.count - 1, 1))
            ScrubSlider(value: Double(reader.index) / last, tint: focus, onBegin: {
                resumesAfterSlider = reader.isPlaying
                reader.pause()
            }, onMove: { reader.seek(to: Int(($0 * last).rounded())) }) { fraction in
                if let fraction { reader.seek(to: Int((fraction * last).rounded())) }
                if resumesAfterSlider { reader.play(countdown: false) }
                resumesAfterSlider = false
            }
            .disabled(reader.words.count < 2)
            .accessibilityLabel("Место в главе")
        }
    }

    private var remaining: String {
        Duration.seconds(reader.remainingSeconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
    }

    private var controls: some View {
        HStack(spacing: 0) {
            if AppScope.hasVoice {
                Button { reader.setVoice(!reader.isVoiceOn) } label: {
                    Image(systemName: reader.isVoiceOn ? "speaker.wave.2.fill" : "speaker.wave.2")
                        .scaledFont(size: 19, weight: .semibold)
                        .foregroundStyle(reader.isVoiceOn ? focus : text)
                        .frame(width: 46, height: 46)
                        .background(Circle().fill(reader.isVoiceOn ? focus.opacity(0.18) : .clear))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(reader.isVoiceOn ? "Выключить голос" : "Читать голосом")
            }
            control(label: "На 15 слов назад") { reader.step(by: -15) } content: {
                HStack(spacing: 2) {
                    fifteen
                    Image(systemName: "backward.end.fill")
                }
            }
            control(label: "Медленнее") { wpm = max(wpm - RSVPSettings.wpmStep, RSVPSettings.wpmRange.lowerBound) } content: {
                Image(systemName: "minus")
            }
            .disabled(reader.isVoiceOn || wpm <= RSVPSettings.wpmRange.lowerBound)
            control(label: "Слово назад") { reader.step(by: -max(reader.group.count, 1)) } content: {
                Image(systemName: "arrowtriangle.left.fill").scaledFont(size: 15)
            }
            Button { reader.toggle() } label: {
                Image(systemName: reader.isPlaying ? "pause.fill" : "play.fill")
                    .scaledFont(size: 28, weight: .bold)
                    .foregroundStyle(AppDesign.isGlass ? Color.brandOnTint : text)
                    .frame(width: 64, height: 64)
                    .background(Circle().fill(AppDesign.isGlass ? Color.brandButton : text.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .disabled(reader.words.isEmpty)
            .accessibilityLabel(reader.isPlaying ? "Пауза" : "Читать")
            control(label: "Слово вперёд") { reader.step(by: max(reader.group.count, 1)) } content: {
                Image(systemName: "arrowtriangle.right.fill").scaledFont(size: 15)
            }
            control(label: "Быстрее") { wpm = min(wpm + RSVPSettings.wpmStep, RSVPSettings.wpmRange.upperBound) } content: {
                Image(systemName: "plus")
            }
            .disabled(reader.isVoiceOn || wpm >= RSVPSettings.wpmRange.upperBound)
            control(label: "На 15 слов вперёд") { reader.step(by: 15) } content: {
                HStack(spacing: 2) {
                    Image(systemName: "forward.end.fill")
                    fifteen
                }
            }
            control(label: "Настройки") { showsSettings.toggle() } content: {
                Image(systemName: "gearshape.fill")
                    .foregroundStyle(showsSettings ? focus : text)
            }
        }
        .padding(.horizontal, AppDesign.isGlass ? 4 : 0)
        .padding(.vertical, AppDesign.isGlass ? 6 : 0)
        .glassOr(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous)) { $0 }
    }

    /// «15» у кнопок ±15 слов — одной строкой: в узкой ячейке цифры иначе встают столбиком
    private var fifteen: some View {
        Text(verbatim: "15").scaledFont(size: 16, weight: .semibold)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    private func control<Content: View>(label: LocalizedStringKey, action: @escaping () -> Void,
                                        @ViewBuilder content: () -> Content) -> some View {
        Button(action: action) {
            content()
                .scaledFont(size: 19, weight: .semibold)
                .frame(maxWidth: .infinity, minHeight: 46)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: Настройки (⚙)

    private var settings: some View {
        ScrollView {
            VStack(spacing: 12) {
                settingRow("Задержка на знаках препинания") {
                    menuBox(selection: $punctuation, options: RSVPSettings.punctuationDelays) { Text("\($0) мс") }
                }
                settingRow("Задержка старта") {
                    menuBox(selection: $startDelay, options: RSVPSettings.startDelays) { Text("\($0) с") }
                }
                settingRow("Слов за показ") {
                    menuBox(selection: $wordsPerFlash, options: RSVPSettings.wordCounts) { Text(verbatim: "\($0)") }
                }
                settingRow("Шрифт") {
                    HStack(spacing: 4) {
                        stepButton("minus", label: "Меньше") { fontStep = max(fontStep - 1, RSVPSettings.fontSteps.lowerBound) }
                            .disabled(fontStep <= RSVPSettings.fontSteps.lowerBound)
                        Text(verbatim: "\(fontStep)").monospacedDigit().frame(minWidth: 28)
                        stepButton("plus", label: "Больше") { fontStep = min(fontStep + 1, RSVPSettings.fontSteps.upperBound) }
                            .disabled(fontStep >= RSVPSettings.fontSteps.upperBound)
                    }
                }
                toggleRow("Разделить дефисы", isOn: $splitHyphens)
                toggleRow("Разгон", isOn: $ramp)
                toggleRow("Задержка на длинных словах", isOn: $longWords)
                settingRow("Фокус") {
                    HStack(spacing: 8) {
                        ForEach(RSVPSettings.focusColors.indices, id: \.self) { number in
                            Button { focusIndex = number } label: {
                                Circle()
                                    .fill(RSVPSettings.focusColors[number])
                                    .frame(width: 30, height: 30)
                                    .padding(3)
                                    .overlay(Circle().stroke(text, lineWidth: number == focusIndex ? 2.5 : 0))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .scaledFont(size: 16)
            .padding(.vertical, 6)
            .padding(.horizontal, AppDesign.isGlass ? 14 : 0)
        }
        .frame(maxHeight: 250)
        .scrollBounceBehavior(.basedOnSize)
        .glassOr(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous)) { $0 }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func settingRow<Control: View>(_ title: LocalizedStringKey, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(title).opacity(0.7)
            Spacer(minLength: 8)
            control()
        }
    }

    private func toggleRow(_ title: LocalizedStringKey, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { Text(title).opacity(0.7) }
            .tint(focus)
    }

    private func menuBox<Option: View>(selection: Binding<Int>, options: [Int], @ViewBuilder option: @escaping (Int) -> Option) -> some View {
        LXMenu {
            LXMenuPicker(title: "", selection: selection, options: options, option: option)
        } label: {
            HStack(spacing: 8) {
                option(selection.wrappedValue)
                Image(systemName: "chevron.up.chevron.down").scaledFont(size: 12, weight: .semibold).opacity(0.6)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .glassOr(.thin, in: Capsule()) {
                $0.background(RoundedRectangle(cornerRadius: 8).fill(text.opacity(0.06)))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(text.opacity(0.18), lineWidth: 1))
            }
        }
    }

    private func stepButton(_ icon: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Слово посередине: буква фокуса — ровно на средней линии экрана, слева и справа — остальное.
/// Длинное слово уменьшается, чтобы обе половины поместились
struct RSVPWordView: View {
    let text: String
    let focus: Int
    let size: CGFloat
    let typeface: ReaderTypeface
    let color: Color
    let focusColor: Color

    var body: some View {
        GeometryReader { proxy in
            let chars = Array(text)
            let split = min(max(focus, 0), chars.count)
            let left = String(chars[..<split])
            let mid = split < chars.count ? String(chars[split]) : ""
            let right = split + 1 < chars.count ? String(chars[(split + 1)...]) : ""
            let fitted = fittedSize(left: left, mid: mid, right: right, width: proxy.size.width)
            HStack(spacing: 0) {
                Text(left).frame(maxWidth: .infinity, alignment: .trailing)
                Text(mid).foregroundStyle(focusColor)
                Text(right).frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(typeface.font(size: fitted))
            .foregroundStyle(color)
            .lineLimit(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: size * 1.5)
        .accessibilityElement()
        .accessibilityLabel(Text(text))
    }

    private func fittedSize(left: String, mid: String, right: String, width: CGFloat) -> CGFloat {
        let font = typeface.uiFont(size: size)
        func measure(_ part: String) -> CGFloat { (part as NSString).size(withAttributes: [.font: font]).width }
        let half = max(measure(left), measure(right)) + measure(mid) / 2
        let available = width / 2 - 6
        return half > available ? max(size * available / half, 12) : size
    }
}

/// «Контекст»: текст главы вокруг слова, оно — цветом фокуса; строка со словом держится у верха панели.
/// Нажатие на слово — читать с него
struct RSVPContextView: View {
    let reader: RSVPReader
    let typeface: ReaderTypeface
    let color: Color
    let focus: Color
    @Binding var isShown: Bool
    let height: CGFloat
    @State private var position = ScrollPosition(idType: Int.self)
    @State private var metrics = Metrics()

    nonisolated private static let space = "rsvpContext"
    private static let fontSize: CGFloat = 18
    private static let lineSpacing: CGFloat = 4

    final class Metrics {
        var tops: [Int: CGFloat] = [:]
        var width: CGFloat = 0
        var lastTarget: CGFloat = -1
        var layout: (paragraph: Int, layout: ReaderPageLayout)?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { isShown.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "text.alignleft")
                    Text("Контекст").textCase(.uppercase)
                    Spacer()
                    Image(systemName: isShown ? "chevron.up" : "chevron.down")
                }
                .scaledFont(size: 15, weight: .semibold)
                .foregroundStyle(color.opacity(0.6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isShown {
                scroller
                    .frame(height: height)
                    .transition(.opacity)
            }
        }
        .padding(14)
        .glassOr(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous)) {
            $0.background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(color.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(color.opacity(0.15), lineWidth: 1))
        }
    }

    private var scroller: some View {
        let shown = reader.group
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(reader.paragraphs, id: \.paragraph) { item in
                    RSVPContextParagraph(text: reader.chapters[safe: reader.chapterIndex]?.paragraphs[safe: item.paragraph] ?? "",
                                         words: reader.words, range: item.words,
                                         highlight: shown.overlaps(item.words) ? shown : nil,
                                         font: typeface.font(size: Self.fontSize), lineSpacing: Self.lineSpacing,
                                         color: color, focus: focus)
                        .equatable()
                        .id(item.paragraph)
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).minY } action: {
                            metrics.tops[item.paragraph] = $0
                        }
                }
            }
            .scrollTargetLayout()
            .coordinateSpace(.named(Self.space))
        }
        .scrollPosition($position)
        .scrollIndicators(.hidden)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { metrics.width = $0 }
        .tint(color)
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "rsvp", let number = Int(url.host() ?? "") else { return .systemAction }
            reader.seek(to: number)
            return .handled
        })
        .onChange(of: reader.index) { _, _ in follow(animated: true) }
        .onChange(of: reader.chapterIndex) { _, _ in
            metrics.tops = [:]
            metrics.layout = nil
            metrics.lastTarget = -1
        }
        .task(id: reader.chapterIndex) {
            // Глава открылась — к слову, когда строки уже на месте
            try? await Task.sleep(for: .milliseconds(150))
            follow(animated: false)
        }
    }

    /// Строка со словом — второй строкой панели; прокрутка — только когда слово перешло на другую строку
    private func follow(animated: Bool) {
        guard let word = reader.words[safe: reader.index] else { return }
        guard let top = metrics.tops[word.paragraph] else {
            metrics.lastTarget = -1
            position.scrollTo(id: word.paragraph, anchor: .top)
            return
        }
        let font = typeface.uiFont(size: Self.fontSize)
        let lineHeight = font.lineHeight + Self.lineSpacing
        var y: CGFloat = 0
        if let layout = paragraphLayout(word.paragraph, font: font) {
            y = layout.rect(of: word.range.location).minY
        }
        let target = max(0, top + y - lineHeight)
        guard abs(target - metrics.lastTarget) > 1 else { return }
        metrics.lastTarget = target
        if animated {
            withAnimation(.easeInOut(duration: 0.25)) { position.scrollTo(y: target) }
        } else {
            position.scrollTo(y: target)
        }
    }

    private func paragraphLayout(_ paragraph: Int, font: UIFont) -> ReaderPageLayout? {
        if let cached = metrics.layout, cached.paragraph == paragraph { return cached.layout }
        guard let texts = reader.chapters[safe: reader.chapterIndex]?.paragraphs, texts.indices.contains(paragraph),
              metrics.width > 50 else { return nil }
        let length = (texts[paragraph] as NSString).length
        let layout = ReaderPageLayout(segments: [ReaderPaginator.Segment(paragraph: paragraph, range: NSRange(location: 0, length: length))],
                                      paragraphs: texts, font: font, lineSpacing: Self.lineSpacing, width: metrics.width,
                                      hyphenationFactor: 0, paragraph: .standard)
        metrics.layout = (paragraph, layout)
        return layout
    }
}

/// Абзац «Контекста»: слова — ссылки (нажатие — читать отсюда), показанные сейчас — цветом фокуса
private struct RSVPContextParagraph: View, Equatable {
    let text: String
    let words: [RSVPWord]
    let range: Range<Int>
    let highlight: Range<Int>?
    let font: Font
    let lineSpacing: CGFloat
    let color: Color
    let focus: Color

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.text == rhs.text && lhs.range == rhs.range && lhs.highlight == rhs.highlight
            && lhs.color == rhs.color && lhs.focus == rhs.focus && lhs.lineSpacing == rhs.lineSpacing
    }

    var body: some View {
        Text(attributed)
            .font(font)
            .lineSpacing(lineSpacing)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var attributed: AttributedString {
        var result = AttributedString(text)
        result.foregroundColor = color
        for number in range where words.indices.contains(number) {
            guard let local = Range(words[number].range, in: text), let piece = Range(local, in: result) else { continue }
            if highlight?.contains(number) == true {
                result[piece].foregroundColor = focus
            } else {
                result[piece].link = URL(string: "rsvp://\(number)")
            }
        }
        return result
    }
}

// MARK: - Читалка: окно выбора места и экран быстрого чтения

struct ReaderRSVPHost: ViewModifier {
    @Binding var isChoosing: Bool
    let book: Book
    let chapters: [BookChapter]
    let numbering: ChapterNumbering
    let chapterIndex: Int
    /// Абзац главы, с которого открыта страница
    let pageParagraph: Int
    let style: ReaderStyle
    let figures: ReaderFigures
    let language: String?
    /// Перед быстрым чтением — тишина в читалке
    let onOpen: () -> Void
    @State private var reader: RSVPReader?

    func body(content: Content) -> some View {
        content
            .overlay {
                if isChoosing {
                    RSVPStartDialog(hasSaved: RSVPPlace.load(book.id) != nil, accent: RSVPSettings.focusColor(UserDefaults.standard.integer(forKey: RSVPSettings.focusKey)),
                                    onPick: open, onCancel: { isChoosing = false })
                }
            }
            .animation(.easeInOut(duration: 0.2), value: isChoosing)
            .fullScreenCover(item: $reader) { reader in
                ReaderRSVPView(reader: reader, style: style, onClose: { self.reader = nil })
            }
    }

    private func open(_ choice: RSVPStartChoice) {
        isChoosing = false
        guard !chapters.isEmpty else { return }
        var place = (chapter: chapterIndex, paragraph: 0, location: 0)
        switch choice {
        case .chapterStart: break
        case .page: place.paragraph = pageParagraph
        case .saved: if let saved = RSVPPlace.load(book.id), chapters.indices.contains(saved.chapter) { place = saved }
        }
        onOpen()
        reader = RSVPReader(chapters: chapters, numbering: numbering, book: .init(id: book.id, title: book.title, author: book.author, cover: book.coverData),
                            figures: figures, language: language,
                            chapter: place.chapter, paragraph: place.paragraph, location: place.location)
    }
}
