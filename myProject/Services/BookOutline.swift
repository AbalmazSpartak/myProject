import Foundation
import NaturalLanguage

/// Текст книги для её страницы: главы, их длина, язык. Считается один раз, в фоне (JSON книги бывает на мегабайты).
/// Место чтения — глава, фраза, сколько осталось — берётся отсюда сразу, по номеру абзаца: вернулись из читалки —
/// страница показывает новое место без нового разбора
nonisolated struct BookOutline: Sendable {
    let chapters: [BookChapter]
    let numbering: ChapterNumbering
    /// Язык, определённый по тексту («en», «ru»…)
    let language: String
    /// С какого абзаца книги начинается каждая глава
    let starts: [Int]
    /// Длина каждой главы в знаках — для ленты глав и времени слушания
    let chapterLengths: [Int]
    /// Сколько слов и знаков до каждого абзаца; последнее число — вся книга
    private let wordsBefore: [Int]
    private let charactersBefore: [Int]

    init(_ chapters: [BookChapter]) {
        self.chapters = chapters
        numbering = ChapterNumbering(chapters: chapters)
        language = BookLanguage.detect(chapters)
        var starts: [Int] = [], words = [0], characters = [0]
        for chapter in chapters {
            starts.append(words.count - 1)
            for paragraph in chapter.paragraphs {
                let size = Self.size(of: paragraph)
                words.append(words[words.count - 1] + size.words)
                characters.append(characters[characters.count - 1] + size.characters)
            }
        }
        self.starts = starts
        chapterLengths = chapters.indices.map { characters[starts[$0] + chapters[$0].paragraphs.count] - characters[starts[$0]] }
        wordsBefore = words
        charactersBefore = characters
    }

    /// Разбор сохранённого текста книги — в фоне
    static func load(_ data: Data) async -> BookOutline {
        await Task.detached(priority: .userInitiated) {
            BookOutline((try? JSONDecoder().decode([BookChapter].self, from: data)) ?? [])
        }.value
    }

    var paragraphCount: Int { wordsBefore.count - 1 }
    var words: Int { wordsBefore[paragraphCount] }
    var characters: Int { charactersBefore[paragraphCount] }

    // MARK: - Главы

    /// Абзацы главы — номера от начала книги
    func paragraphs(of chapter: Int) -> Range<Int> {
        starts[chapter]..<(starts[chapter] + chapters[chapter].paragraphs.count)
    }

    func words(in chapter: Int) -> Int {
        let range = paragraphs(of: chapter)
        return wordsBefore[range.upperBound] - wordsBefore[range.lowerBound]
    }

    func characters(in chapter: Int) -> Int { chapterLengths[chapter] }

    /// Сколько знаков книги стоит до абзаца (номер от начала книги)
    func characters(before paragraph: Int) -> Int { charactersBefore[min(max(paragraph, 0), paragraphCount)] }

    /// Место для доли главы (ползунок плеера): абзац и символ в нём
    func spot(in chapter: Int, fraction: Double) -> PlayerSpot {
        let range = paragraphs(of: chapter)
        guard !range.isEmpty else { return PlayerSpot(paragraph: 0) }
        let target = charactersBefore[range.lowerBound] + Int(min(max(fraction, 0), 1) * Double(characters(in: chapter)))
        // Последний абзац, который начинается не позже этого места
        var low = range.lowerBound, high = range.upperBound - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if charactersBefore[middle] <= target { low = middle } else { high = middle - 1 }
        }
        return PlayerSpot(paragraph: low - range.lowerBound, offset: target - charactersBefore[low])
    }

    /// Название без номера: «The Flight»; у главы с одним номером — «Глава 4»
    func name(of chapter: Int) -> String {
        numbering.name(for: chapter, title: chapters[chapter].title)
    }

    /// У главы есть своё название, а не только номер
    func hasOwnName(_ chapter: Int) -> Bool {
        ChapterNumbering.cleanTitle(chapters[chapter].title) != nil
    }

    /// «Глава 4 из 17»; у титула и содержания — nil
    func numberText(of chapter: Int) -> String? {
        guard numbering.numbers.indices.contains(chapter), let number = numbering.numbers[chapter] else { return nil }
        return String(localized: "Глава \(number) из \(numbering.count)")
    }

    // MARK: - Место чтения

    /// Где остановились: глава, какая её доля прочитана и сколько слов осталось
    struct Place: Equatable, Sendable {
        let chapter: Int
        /// Доля главы, 0…1 — по длине текста
        let fraction: Double
        let chapterWordsLeft: Int
        let wordsLeft: Int
    }

    func place(at position: Int) -> Place? {
        guard paragraphCount > 0, let chapter = starts.lastIndex(where: { $0 <= max(position, 0) }) else { return nil }
        let range = paragraphs(of: chapter)
        let current = min(max(position, 0), paragraphCount)
        let length = characters(in: chapter)
        return Place(chapter: chapter,
                     fraction: length > 0 ? Double(charactersBefore[current] - charactersBefore[range.lowerBound]) / Double(length) : 0,
                     chapterWordsLeft: wordsBefore[range.upperBound] - wordsBefore[current],
                     wordsLeft: words - wordsBefore[current])
    }

    /// Фраза, на которой остановились: текст с этого абзаца. Заголовок главы, картинки и «* * *» пропускаются;
    /// короткие реплики («Yes.») дополняются следующими, чтобы место можно было узнать
    func phrase(at position: Int) -> String? {
        guard let place = place(at: position) else { return nil }
        let range = paragraphs(of: place.chapter)
        guard position < range.upperBound else { return nil }
        var lines: [String] = [], length = 0
        for index in max(position, range.lowerBound)..<range.upperBound {
            let text = chapters[place.chapter].paragraphs[index - range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            guard isProse(text, at: index - range.lowerBound, in: place.chapter) else { continue }
            let isStart = !(0..<index - range.lowerBound).contains { isProse(chapters[place.chapter].paragraphs[$0], at: $0, in: place.chapter) }
            lines.append(Self.tidyStart(String(text.prefix(Self.phraseLimit)), isChapterStart: isStart))
            length += text.count
            if length >= Self.phraseMinimum { break }
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// С чего начинается книга: первая фраза первой главы — без титула, содержания и номера главы
    func opening() -> String? {
        let first = numbering.numbers.firstIndex { $0 != nil } ?? 0
        guard chapters.indices.contains(first) else { return nil }
        var result = ""
        for (index, paragraph) in chapters[first].paragraphs.enumerated() {
            let text = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
            // Титул без отдельной главы: «Peter Pan», «by J. M. Barrie» — строки без точки в конце
            guard isProse(text, at: index, in: first), text.count > 60 || Self.endsSentence(text) else { continue }
            for sentence in Self.sentences(of: Self.tidyStart(String(text.prefix(Self.openingLimit * 4)), isChapterStart: result.isEmpty)) {
                result += (result.isEmpty ? "" : " ") + sentence
                // «“TOM!”» — слишком коротко, берём и дальше
                if result.count >= Self.openingMinimum { break }
            }
            if result.count >= Self.openingMinimum { break }
        }
        return result.isEmpty ? nil : result
    }

    /// Начало главы обычным письмом: буквица, стоящая отдельно («W HEN Jane» → «When Jane»), и первое слово заглавными
    /// («ALL children» → «All children»). Возглас («“TOM!”») и заглавные подряд («MR. BENNET») — как в книге
    static func tidyStart(_ text: String, isChapterStart: Bool = false) -> String {
        var text = text, isJoined = false
        if let match = text.prefixMatch(of: /(\P{L}*)(\p{Lu}) (\p{Lu}+)(?!\p{L})/), joins(String(match.2), String(match.3)) {
            text = String(match.1 + match.2 + match.3) + text[match.range.upperBound...]
            isJoined = true
        }
        guard isJoined || isChapterStart, let match = text.prefixMatch(of: /(\P{L}*)(\p{Lu}{2,})(?=\s+(\p{L}+))/),
              !ChapterTitleCase.isRomanNumeral(String(match.2)),
              match.3.count < 2 || match.3.contains(where: \.isLowercase) else { return text }
        return String(match.1) + match.2.prefix(1) + match.2.dropFirst().lowercased() + text[match.range.upperBound...]
    }

    /// Буквица это или слово из одной буквы: «A LL children» — «All», а «A MAN» и «I AM» — два слова
    private static func joins(_ letter: String, _ rest: String) -> Bool {
        let wholes = ["A": ["LL", "S", "T", "N", "ND", "FTER", "LTHOUGH", "BOUT", "MONG", "LWAYS", "NOTHER", "GAIN", "LONG", "BOVE"],
                      "I": ["T", "N", "F", "S", "TS", "NTO", "NDEED"], "O": ["N", "F", "NE", "NCE", "UR", "VER", "UT", "R", "H", "NLY"]]
        return wholes[letter]?.contains(rest) ?? true
    }

    private static let phraseLimit = 400
    private static let phraseMinimum = 90
    private static let openingLimit = 300
    private static let openingMinimum = 24

    /// Связный текст, а не заголовок, картинка или разделитель
    private func isProse(_ text: String, at index: Int, in chapter: Int) -> Bool {
        guard text.contains(where: \.isLetter), !BookFigure.isFigure(text), !text.hasPrefix("[Illustration") else { return false }
        // Заголовок стоит только в начале главы: «CHAPTER IV.», «THE FLIGHT», «Chapter 4 THE FLIGHT»
        guard index < 4, text.count < 100 else { return true }
        if BookParser.isHeading(text) && text.count < 50 || ParallelText.chapterNumber(text) != nil { return false }
        let key = Self.letters(text), title = Self.letters(chapters[chapter].title)
        if !key.isEmpty, title.hasSuffix(key) || key.hasSuffix(title) && !title.isEmpty { return false }
        // Прочие строки заглавными без точки в конце — подзаголовок
        return text.contains(where: \.isLowercase) || Self.endsSentence(text)
    }

    private static func endsSentence(_ text: String) -> Bool {
        text.last.map { ".!?…:”»\"’".contains($0) } ?? false
    }

    private static func letters(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func sentences(of text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex)
            .map { text[$0].trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    // MARK: - Счёт

    /// Слова (куски между пробелами) и знаки абзаца — одним проходом: в толстой книге миллионы знаков
    private static func size(of text: String) -> (words: Int, characters: Int) {
        var words = 0, characters = 0, inWord = false
        for unit in text.utf16 {
            characters += 1
            let isSpace: Bool = switch unit {
            case 0x20, 0x09...0x0D, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000: true
            default: false
            }
            if isSpace {
                inWord = false
            } else if !inWord {
                inWord = true
                words += 1
            }
        }
        return (words, characters)
    }
}

/// Время чтения и слушания: одни и те же правила на странице книги и в плеере
nonisolated enum BookTime {
    /// Средняя скорость чтения про себя, слов в минуту
    static let wordsPerMinute = 220.0
    /// Сколько знаков в секунду произносит голос на скорости 1×
    static let charactersPerSecond = 14.0

    /// Сколько минут читать глазами
    static func reading(words: Int) -> Double { Double(words) / wordsPerMinute }

    /// Сколько минут слушать на этой скорости
    static func listening(characters: Int, speed: Double) -> Double {
        Double(characters) / (charactersPerSecond * max(speed, 0.1)) / 60
    }

    /// «2 ч 43 мин», «8 мин»; меньше минуты — «1 мин»
    static func text(minutes: Double) -> String {
        let total = Int(minutes.rounded())
        let hours = total / 60, rest = total % 60
        if hours == 0 { return String(localized: "\(max(rest, 1)) мин") }
        return rest == 0 ? String(localized: "\(hours) ч") : String(localized: "\(hours) ч \(rest) мин")
    }

    /// «сегодня, 22:40», «вчера, 22:40», «12 декабря», «12 декабря 2025»
    static func date(_ date: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        var time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar)
        time.timeZone = calendar.timeZone
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days == 0 { return String(localized: "сегодня, \(date.formatted(time))") }
        if days == 1 { return String(localized: "вчера, \(date.formatted(time))") }
        var day = Date.FormatStyle(locale: locale, calendar: calendar).day().month(.wide)
        day.timeZone = calendar.timeZone
        return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? day : day.year())
    }

    /// Дата издания, как она записана в книге: «2008-06-25» → «25 июня 2008 г.»; «1865», «June 1911» — как есть
    static func published(_ text: String, locale: Locale = .current) -> String {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard text.count == 10, parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2],
              (1...12).contains(month), (1...31).contains(day), let zone = TimeZone(identifier: "UTC") else { return text }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return text }
        var style = Date.FormatStyle(locale: locale, calendar: calendar).day().month(.wide).year()
        style.timeZone = zone
        return date.formatted(style)
    }
}

/// Куски ленты глав: ширина — по длине главы, но не тоньше minimum, чтобы короткая глава не пропала.
/// Титул или эпиграф в пару строк (тоньше hidden) своего куска не получает: его ширина 0
nonisolated enum ChapterStripLayout {
    static let gap = 2.0
    static let minimum = 2.0
    static let hidden = 1.0
    /// Глав больше — сплошная полоса: куски стали бы тоньше промежутков
    static let limit = 40

    static func isSolid(_ count: Int) -> Bool { count > limit }

    /// Начало и ширина каждого куска
    static func segments(lengths: [Int], width: Double) -> [(start: Double, width: Double)] {
        guard !lengths.isEmpty, width > 0 else { return [] }
        let solid = isSolid(lengths.count)
        let gap = solid ? 0 : Self.gap, minimum = solid ? 0 : Self.minimum
        let total = lengths.reduce(0) { $0 + max($1, 0) }
        guard total > 0 else {
            let equal = max(width - gap * Double(lengths.count - 1), 0) / Double(lengths.count)
            return lengths.indices.map { (Double($0) * (equal + gap), equal) }
        }
        let isHidden = lengths.map { !solid && Double(max($0, 0)) / Double(total) * width < hidden }
        let available = max(width - gap * Double(isHidden.count { !$0 } - 1), 0)
        // Короткие главы получают наименьшую ширину, остальные делят оставшееся место по длине
        let isThin = lengths.map { Double(max($0, 0)) / Double(total) * available < minimum }
        let rest = zip(lengths, isThin).reduce(0) { $1.1 ? $0 : $0 + $1.0 }
        let space = max(available - minimum * Double(lengths.indices.count { isThin[$0] && !isHidden[$0] }), 0)
        var start = 0.0
        return lengths.indices.map { index in
            if isHidden[index] { return (start, 0) }
            let size = isThin[index] ? minimum : Double(lengths[index]) / Double(max(rest, 1)) * space
            defer { start += size + gap }
            return (start, size)
        }
    }
}

/// «17 глав», «1 пометка» — числа с существительными. Ключ «1 …» отдельно: по-английски единственное число только у единицы,
/// а по-русски — ещё у 21, 31…
nonisolated enum BookCounts {
    static func books(_ count: Int) -> String {
        if count == 1 { return String(localized: "1 книга") }
        return RussianPlural.form(count, one: String(localized: "\(count) книга"), few: String(localized: "\(count) книги"),
                                  many: String(localized: "\(count) книг"))
    }

    static func chapters(_ count: Int) -> String {
        if count == 1 { return String(localized: "1 глава") }
        return RussianPlural.form(count, one: String(localized: "\(count) глава"), few: String(localized: "\(count) главы"),
                                  many: String(localized: "\(count) глав"))
    }

    static func marks(_ count: Int) -> String {
        if count == 1 { return String(localized: "1 пометка") }
        return RussianPlural.form(count, one: String(localized: "\(count) пометка"), few: String(localized: "\(count) пометки"),
                                  many: String(localized: "\(count) пометок"))
    }

    /// «3 из 17 глав», «1 из 21 главы»
    static func chapters(_ count: Int, of total: Int) -> String {
        total % 10 == 1 && total % 100 != 11 ? String(localized: "\(count) из \(total) главы") : String(localized: "\(count) из \(total) глав")
    }
}

/// Темы книги из каталога библиотеки: «Pirates -- Fiction» → «Pirates», «Great Britain -- History» → «Great Britain, History»
nonisolated enum BookSubjects {
    private static let generic: Set<String> = ["fiction", "juvenile fiction", "juvenile literature"]

    static func tidy(_ subjects: [String]) -> [String] {
        var seen = Set<String>()
        return subjects.compactMap { subject in
            let parts = subject.components(separatedBy: " -- ").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !generic.contains($0.lowercased()) }
            let text = parts.isEmpty ? subject : parts.joined(separator: ", ")
            return seen.insert(text.lowercased()).inserted ? text : nil
        }
    }
}
