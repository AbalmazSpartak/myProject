import Foundation

/// Номера глав для показа: в начале книги бывают титул, содержание, предисловие — это не «Глава 1».
/// Считаем только разделы, названные главами («CHAPTER I», «Глава 3», «IV.»); если таких нет, нумеруем все по порядку.
/// Названия из одних заглавных букв показываем обычными (ChapterTitleCase)
nonisolated struct ChapterNumbering: Sendable {
    /// Номер с единицы для каждого раздела; nil — не глава (титул, содержание)
    let numbers: [Int?]
    /// Сколько всего глав
    let count: Int
    /// Имена в русских названиях из заглавных букв (ChapterTitleCase.names); nil — таких названий нет или имена неизвестны
    let names: Set<String>?

    /// По главам книги. Если есть русские названия из заглавных букв, ищет в тексте имена — на толстой книге до секунды, зовите в фоне
    init(chapters: [BookChapter]) {
        let titles = chapters.map(\.title)
        self.init(titles: titles, names: ChapterTitleCase.names(in: titles, paragraphs: chapters.lazy.flatMap(\.paragraphs)))
    }

    init(titles: [String], names: Set<String>? = nil) {
        self.names = names
        let recognized = titles.map { ParallelText.chapterNumber($0) != nil }
        guard recognized.contains(true) else {
            numbers = titles.indices.map { $0 + 1 }
            count = titles.count
            return
        }
        var next = 0
        numbers = recognized.map { isChapter in
            guard isChapter else { return nil }
            next += 1
            return next
        }
        count = next
    }

    /// «Chapter», «Stave» или «Глава» с номером в начале названия. Номер бывает из двух слов: «Chapter Twenty-One», «Глава двадцать первая»
    private static let numberPrefix = try? NSRegularExpression(
        pattern: #"^(?:chapter|stave|глава)\s+(?:the\s+)?(?:(?:двадцать|тридцать|сорок|пятьдесят|шестьдесят|семьдесят|восемьдесят|девяносто)\s+"#
            + #"|(?:twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)[\s\-]+(?=(?:one|two|three|four|five|six|seven|eight|nine|first|second|third|fourth|fifth|sixth|seventh|eighth|ninth)\b))?"#
            + #"[\p{L}\d]+\s*[.:—–\-]*\s*"#,
        options: .caseInsensitive)

    /// Номер без слова: «IV. The Flight», «4) Полёт», «IV». Годы («1941») — это название
    private static let bareNumberPrefix = try? NSRegularExpression(
        pattern: #"^(?:(?=[ivxlc])c{0,3}(?:xc|xl|l?x{0,3})(?:ix|iv|v?i{0,3})|\d{1,3})\s*(?:[.)]\s+(?=\S)|\.?$)"#, options: .caseInsensitive)

    /// Название без слова «Chapter»/«Stave»/«Глава» и номера: «CHAPTER I. Down the Rabbit-Hole» → «Down the Rabbit-Hole».
    /// Остался один номер без названия — nil
    static func cleanTitle(_ title: String, names: Set<String>? = nil) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let whole = NSRange(trimmed.startIndex..., in: trimmed)
        guard let match = numberPrefix?.firstMatch(in: trimmed, range: whole) ?? bareNumberPrefix?.firstMatch(in: trimmed, range: whole),
              let range = Range(match.range, in: trimmed) else {
            return trimmed.isEmpty ? nil : ChapterTitleCase.readable(trimmed, names: names)
        }
        let rest = String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? nil : ChapterTitleCase.readable(rest, names: names)
    }

    /// Название раздела без номера: «The Flight»; у главы с одним номером — «Глава 4»; у раздела без названия — «Раздел 2»
    func name(for index: Int, title: String) -> String {
        if let clean = Self.cleanTitle(title, names: names) { return clean }
        guard numbers.indices.contains(index), let number = numbers[index] else {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? String(localized: "Раздел \(index + 1)") : ChapterTitleCase.readable(trimmed, names: names)
        }
        return String(localized: "Глава \(number)")
    }

    /// Строка списка глав: «1. Down the Rabbit-Hole»; у титула и содержания — только название
    func listTitle(for index: Int, title: String) -> String {
        guard numbers.indices.contains(index), let number = numbers[index] else { return ChapterTitleCase.readable(title, names: names) }
        guard let clean = Self.cleanTitle(title, names: names) else { return String(localized: "Глава \(number)") }
        return "\(number). \(clean)"
    }

    /// «Глава 2 из 12 · The Pool of Tears»; у титула и содержания — только название
    func label(for index: Int, title: String) -> String {
        guard numbers.indices.contains(index), let number = numbers[index] else { return ChapterTitleCase.readable(title, names: names) }
        let head = String(localized: "Глава \(number) из \(count)")
        return Self.cleanTitle(title, names: names).map { "\(head) · \($0)" } ?? head
    }

    /// Шапка читалки: «Глава 2 · The Pool of Tears»; у титула и содержания — только название
    func headerTitle(for index: Int, title: String) -> String {
        guard numbers.indices.contains(index), let number = numbers[index] else { return ChapterTitleCase.readable(title, names: names) }
        return Self.cleanTitle(title, names: names).map { String(localized: "Глава \(number) · \($0)") } ?? String(localized: "Глава \(number)")
    }
}
