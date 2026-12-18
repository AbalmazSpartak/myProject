import Foundation

/// Сведения о книге сверх названия и автора: подзаголовок, серия, издание, темы, описание.
/// Берутся из файла при добавлении (EPUB, FB2, MOBI, комиксы), из интернета (Open Library) или вписываются вручную
/// в окне «Изменить книгу». В базе — отдельными полями Book (с версии схемы 3), `Book.metadata` собирает их вместе
nonisolated struct BookMetadata: Codable, Hashable, Sendable {
    var subtitle = ""
    var series = ""
    /// Номер в серии: 1, 2, 2.5…; nil — без номера
    var seriesIndex: Double?
    /// Сколько книг в серии; nil — неизвестно
    var seriesTotal: Int?
    var publisher = ""
    /// Дата издания, как в источнике: «1865», «2008-06-27»
    var published = ""
    var isbn = ""
    /// Номер книги в источнике: адрес на Gutenberg, номер из EPUB…
    var identifier = ""
    /// Темы и жанры из источника («Fantasy fiction», «Сказки»); свои метки человека — теги книги
    var subjects: [String] = []
    /// Описание (аннотация) — абзацы через пустую строку
    var summary = ""

    init(subtitle: String = "", series: String = "", seriesIndex: Double? = nil, seriesTotal: Int? = nil,
         publisher: String = "", published: String = "", isbn: String = "", identifier: String = "",
         subjects: [String] = [], summary: String = "") {
        self.subtitle = subtitle
        self.series = series
        self.seriesIndex = seriesIndex
        self.seriesTotal = seriesTotal
        self.publisher = publisher
        self.published = published
        self.isbn = isbn
        self.identifier = identifier
        self.subjects = subjects
        self.summary = summary
    }

    /// Из резервной копии: поля, которых в ней нет (копия старой или новой версии), остаются пустыми
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        series = try container.decodeIfPresent(String.self, forKey: .series) ?? ""
        seriesIndex = try container.decodeIfPresent(Double.self, forKey: .seriesIndex)
        seriesTotal = try container.decodeIfPresent(Int.self, forKey: .seriesTotal)
        publisher = try container.decodeIfPresent(String.self, forKey: .publisher) ?? ""
        published = try container.decodeIfPresent(String.self, forKey: .published) ?? ""
        isbn = try container.decodeIfPresent(String.self, forKey: .isbn) ?? ""
        identifier = try container.decodeIfPresent(String.self, forKey: .identifier) ?? ""
        subjects = try container.decodeIfPresent([String].self, forKey: .subjects) ?? []
        summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? ""
    }

    /// Поле, которое заполняет поиск в интернете. Закрытое замком в окне «Изменить книгу» поиск не трогает
    enum Field: String, CaseIterable, Sendable {
        case cover, title, subtitle, author, publisher, published, isbn, subjects, summary
    }

    /// Убрать лишние пробелы и пустые темы: так пишется в базу
    var cleaned: BookMetadata {
        var copy = self
        copy.subtitle = Self.line(subtitle)
        copy.series = Self.line(series)
        copy.publisher = Self.line(publisher)
        copy.published = Self.date(published)
        copy.isbn = Self.line(isbn)
        copy.identifier = Self.line(identifier)
        copy.subjects = Self.subjects(subjects)
        copy.summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = seriesIndex, index < 0 || !index.isFinite { copy.seriesIndex = nil }
        if let total = seriesTotal, total <= 0 { copy.seriesTotal = nil }
        return copy
    }

    /// Дополнить пустые поля значениями из другого источника (данные файла + каталога)
    func filling(from other: BookMetadata) -> BookMetadata {
        var copy = self
        if copy.subtitle.isEmpty { copy.subtitle = other.subtitle }
        if copy.series.isEmpty {
            copy.series = other.series
            copy.seriesIndex = other.seriesIndex
            copy.seriesTotal = other.seriesTotal
        }
        if copy.publisher.isEmpty { copy.publisher = other.publisher }
        if copy.published.isEmpty { copy.published = other.published }
        if copy.isbn.isEmpty { copy.isbn = other.isbn }
        if copy.identifier.isEmpty { copy.identifier = other.identifier }
        if copy.subjects.isEmpty { copy.subjects = other.subjects }
        if copy.summary.isEmpty { copy.summary = other.summary }
        return copy
    }

    // MARK: - Разбор значений

    /// Одна строка без переносов и двойных пробелов
    static func line(_ text: String) -> String {
        text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /// Темы без пустых и повторов (без учёта регистра), в исходном порядке
    static func subjects(_ list: [String]) -> [String] {
        var seen = Set<String>()
        return list.map(line).filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// Темы из строки через запятую или точку с запятой («Fantasy, Adventure»)
    static func subjects(from text: String) -> [String] {
        subjects(text.components(separatedBy: CharacterSet(charactersIn: ",;")))
    }

    /// Номер в серии из текста: «2», «2.5», «2,5», «#3»; не число — nil
    static func number(from text: String) -> Double? {
        let digits = text.trimmingCharacters(in: CharacterSet(charactersIn: " #№\t")).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(digits), value.isFinite, value >= 0 else { return nil }
        return value
    }

    /// Номер для показа: 2 → «2», 2.5 → «2.5»
    static func numberText(_ value: Double?) -> String {
        guard let value else { return "" }
        return value.rounded() == value && abs(value) < 1e9 ? String(Int(value)) : String(value)
    }

    /// ISBN из записи вида «urn:isbn:978-0-14-143951-8» или «ISBN 0141439513»: только цифры и X; не ISBN — nil
    static func isbn(from text: String) -> String? {
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["urn:isbn:", "isbn:", "isbn"] where raw.lowercased().hasPrefix(prefix) {
            raw = String(raw.dropFirst(prefix.count))
        }
        let digits = raw.uppercased().filter { $0.isNumber || $0 == "X" }
        // Только сам номер: «ISBN» в начале, дефисы и пробелы между цифрами; другие буквы — уже не ISBN
        guard raw.allSatisfy({ $0.isNumber || "-– Xx".contains($0) }) else { return nil }
        return isValidISBN(digits) ? digits : nil
    }

    /// Контрольная цифра сходится: случайное число из 10 или 13 цифр за ISBN не примем
    static func isValidISBN(_ digits: String) -> Bool {
        let values = digits.map { $0 == "X" ? 10 : $0.wholeNumberValue ?? -1 }
        guard !values.contains(-1) else { return false }
        switch values.count {
        case 10:
            // X — только последней
            guard !values.dropLast().contains(10) else { return false }
            return values.enumerated().reduce(0) { $0 + (10 - $1.offset) * $1.element } % 11 == 0
        case 13:
            guard !values.contains(10) else { return false }
            return values.enumerated().reduce(0) { $0 + ($1.offset.isMultiple(of: 2) ? 1 : 3) * $1.element } % 10 == 0
        default:
            return false
        }
    }

    /// Дата издания для показа: «2008-06-27T00:00:00+00:00» → «2008-06-27»; «0101-01-01» (так Calibre пишет «нет даты») — пусто
    static func date(_ text: String) -> String {
        var value = line(text)
        if value.range(of: "^\\d{4}-\\d{2}-\\d{2}T", options: .regularExpression) != nil { value = String(value.prefix(10)) }
        if value.range(of: "^0\\d{3}(-|$)", options: .regularExpression) != nil { return "" }
        return value
    }

    /// Описание из HTML (EPUB, MOBI, Open Library): абзацы через пустую строку, без тегов
    static func summary(fromHTML source: String) -> String {
        // В .opf разметку описания часто пишут сущностями: «&lt;p&gt;…»
        let html = source.contains("&lt;") ? HTMLText.decoded(source) : source
        let text = html.contains("<") ? HTMLText.paragraphs(html).joined(separator: "\n\n") : HTMLText.decoded(html)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
