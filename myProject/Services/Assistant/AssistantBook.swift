import Foundation

/// Что помощник предлагает записать в книгу. Само ничего не сохраняется — только после «Добавить» читателя
nonisolated struct AssistantProposal: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case note, bookmark }
    enum State: String, Codable, Sendable { case waiting, added, declined }

    var id = UUID()
    let kind: Kind
    /// Номер абзаца от начала книги
    let paragraph: Int
    /// Выделенные слова и где они стоят в абзаце; у закладки пусто
    var quote = ""
    var location: Int?
    var length: Int?
    /// Текст заметки или закладки
    let text: String
    /// «Глава 5, начало» — чтобы на карточке было видно, где встанет закладка
    var place: String?
    var state = State.waiting
}

/// Книга глазами помощника: инструменты для поиска и чтения её текста. Дальше места, где остановился читатель,
/// текста для него нет — так он не раскроет, что будет (если читатель сам не разрешил). Границ две: герои и события ищутся
/// строго до этого места (`stopped`), а остаток открытой страницы (`limit`) можно прочитать, если спросили о ней самой.
/// Для ИИ место в книге — «глава:абзац», оба с единицы; в приложении — номер абзаца от начала книги, с нуля
nonisolated struct AssistantBook: Sendable {
    struct Section: Sendable {
        let title: String
        let paragraphs: [String]
    }

    struct Mark: Sendable {
        let paragraph: Int
        /// Выделенный текст; у закладки пусто
        var quote = ""
        var note = ""
    }

    let title: String
    let author: String
    let language: String
    let sections: [Section]
    /// С какого абзаца книги начинается каждая глава
    let starts: [Int]
    let position: Int
    let allowsSpoilers: Bool
    /// Абзац, на котором читатель остановился: о героях и событиях — только до него
    let stopped: Int
    /// Последний абзац, который помощнику можно видеть: конец страницы, открытой сейчас
    let limit: Int
    let marks: [Mark]
    /// Сколько знаков книги отдаём за один раз: домашней модели — меньше, у неё короткая память
    let portion: Int
    /// Имена из книги и где они встречаются; считаются долго, поэтому только когда спросят
    let names: @Sendable () -> [(name: String, positions: [Int])]

    /// Чуть дальше места чтения: страница, которую читают сейчас, видна целиком
    static let pageAhead = 2000

    /// reached — докуда читатель дочитал: где остановился сейчас или дальше, если он вернулся перечитать
    init(title: String, author: String, language: String, sections: [Section], position: Int, reached: Int, allowsSpoilers: Bool,
         marks: [Mark] = [], portion: Int = 16_000, names: @escaping @Sendable () -> [(name: String, positions: [Int])] = { [] }) {
        self.title = title
        self.author = author
        self.language = language
        self.sections = sections
        self.allowsSpoilers = allowsSpoilers
        self.marks = marks
        self.portion = portion
        self.names = names
        var starts: [Int] = [], count = 0
        for section in sections {
            starts.append(count)
            count += section.paragraphs.count
        }
        self.starts = starts
        self.position = min(max(position, 0), max(count - 1, 0))
        guard !allowsSpoilers else {
            stopped = count - 1
            limit = count - 1
            return
        }
        let reached = min(max(position, reached, 0), max(count - 1, 0))
        guard let section = starts.lastIndex(where: { $0 <= reached }) else {
            stopped = -1
            limit = -1
            return
        }
        stopped = reached
        // И страница после этого места, но не из следующей главы
        var last = reached, length = 0
        while last + 1 < starts[section] + sections[section].paragraphs.count, length < Self.pageAhead {
            length += sections[section].paragraphs[last - starts[section]].utf16.count
            if length < Self.pageAhead { last += 1 }
        }
        limit = last
    }

    var paragraphCount: Int { (starts.last ?? 0) + (sections.last?.paragraphs.count ?? 0) }

    // MARK: - Места

    /// Глава и абзац в ней с нуля
    func spot(_ paragraph: Int) -> (section: Int, index: Int)? {
        guard paragraph >= 0, paragraph < paragraphCount, let section = starts.lastIndex(where: { $0 <= paragraph }) else { return nil }
        return (section, paragraph - starts[section])
    }

    /// «3:14» для ИИ
    func reference(_ paragraph: Int) -> String {
        spot(paragraph).map { "\($0.section + 1):\($0.index + 1)" } ?? "?"
    }

    /// Место из ответа ИИ; nil — такого нет или читатель до него не дошёл
    func paragraph(section: Int, index: Int) -> Int? {
        guard sections.indices.contains(section - 1), sections[section - 1].paragraphs.indices.contains(index - 1) else { return nil }
        let paragraph = starts[section - 1] + index - 1
        return paragraph <= limit ? paragraph : nil
    }

    private func text(_ paragraph: Int) -> String {
        guard let spot = spot(paragraph) else { return "" }
        return Self.clean(sections[spot.section].paragraphs[spot.index])
    }

    /// Без знаков, которых не видно, и картинок
    static func clean(_ text: String) -> String {
        if BookFigure.isFigure(text) { return "[picture]" }
        return text.contains("\u{AD}") ? text.replacingOccurrences(of: "\u{AD}", with: "") : text
    }

    // MARK: - Что помощник знает без инструментов

    /// Сведения перед вопросом: книга, место, страница перед глазами. Отправляются, когда изменились
    var facts: [(key: String, text: String)] {
        guard let place = spot(position) else { return [("book", "The book has no text.")] }
        var facts = [(key: "book", text: "Book: \(quoted(title))\(author.isEmpty ? "" : " by \(author)"). Language of the text: \(language). Sections: \(sections.count).")]
        let section = sections[place.section]
        var placeText = "The reader is now at [\(place.section + 1):\(place.index + 1)]: section \(place.section + 1), \(quoted(section.title)), paragraph \(place.index + 1) of \(section.paragraphs.count)."
        if place.section > 0 { placeText += " The section before it is \(place.section), \(quoted(sections[place.section - 1].title))." }
        facts.append(("place", placeText))
        facts.append(("limit", allowsSpoilers
            ? "The reader allowed you to use and reveal the whole book, including what happens later."
            : "The reader stopped at [\(reference(stopped))]. Everything you say about characters and events must come from before this place."
                + (limit > stopped ? " The rest of the page on the screen, up to [\(reference(limit))], may not be read yet: use it only when the reader asks about this page itself." : "")
                + " Everything after [\(reference(limit))] is closed: the tools don't show it, and you must not reveal it."))
        facts.append(("page", "The text the reader sees now:\n" + page))
        return facts
    }

    private func quoted(_ text: String) -> String { "“\(text)”" }

    /// Абзацы перед глазами: немного до места и страница после
    private var page: String {
        guard let place = spot(position) else { return "" }
        let start = starts[place.section], end = start + sections[place.section].paragraphs.count
        var first = position, before = 0
        while first > start, before < 500 {
            before += text(first - 1).count
            first -= 1
        }
        var lines: [String] = [], length = 0
        for paragraph in first..<end where paragraph <= limit {
            let text = text(paragraph)
            lines.append("[\(reference(paragraph))] \(text.count > 3000 ? String(text.prefix(3000)) + "…" : text)")
            if paragraph >= position { length += text.count }
            if length > 1500 { break }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Инструменты

    static let tools: [AssistantTool] = [
        AssistantTool(name: "search_book",
                      about: "Find words, a name or a phrase in the book. Returns matching paragraphs with their places, in book order. Search in the language of the book. Searches only up to the place where the reader stopped. Use it to find who somebody is, where something was mentioned, or an exact quote.",
                      fields: ["query": ["type": "string", "description": "A few words or a short phrase as it may appear in the text"]], required: ["query"]),
        AssistantTool(name: "read_passage",
                      about: "Read the text of a section. Returns paragraphs with their places. A long section comes in portions: the answer says from which paragraph to continue. To read several portions or sections, call it several times at once.",
                      fields: ["section": ["type": "integer", "description": "Section number"],
                               "from_paragraph": ["type": "integer", "description": "First paragraph to read, 1 by default"],
                               "to_paragraph": ["type": "integer", "description": "Last paragraph to read, the end of the section by default"],
                               "for_translation": ["type": "boolean", "description": "true if you are going to translate all of this text for the reader"]],
                      required: ["section"]),
        AssistantTool(name: "table_of_contents",
                      about: "List the sections of the book with their numbers, titles and number of paragraphs. Use it to find the number of a chapter the reader names.",
                      fields: [:]),
        AssistantTool(name: "find_names",
                      about: "List the names of people and places that appear in the book, the most frequent first, with the first and the last place, up to the place where the reader stopped. Use it for questions like “who is who”.",
                      fields: [:]),
        AssistantTool(name: "list_marks",
                      about: "List the reader's notes, highlights and bookmarks in this book.", fields: [:]),
        AssistantTool(name: "add_note",
                      about: "Offer the reader to save a note on a quote from the book. Shows a card with a button; nothing is saved until the reader taps it. Use only when the reader asks to save or note something.",
                      fields: ["section": ["type": "integer"], "paragraph": ["type": "integer", "description": "Paragraph the quote is in"],
                               "quote": ["type": "string", "description": "The words to highlight, copied exactly from this one paragraph"],
                               "note": ["type": "string", "description": "Text of the note, short, in the reader's language. Empty to only highlight"]],
                      required: ["section", "paragraph", "quote", "note"]),
        AssistantTool(name: "add_bookmark",
                      about: "Offer the reader to put a bookmark. Shows a card with a button; nothing is saved until the reader taps it. Use only when the reader asks for a bookmark.",
                      fields: ["section": ["type": "integer"], "paragraph": ["type": "integer"],
                               "note": ["type": "string", "description": "What the bookmark is about, a few words in the reader's language"]],
                      required: ["section", "paragraph", "note"]),
    ]

    /// Что получилось: текст для ИИ, предложение читателю, сколько текста будут переводить
    struct Outcome: Equatable, Sendable {
        let text: String
        var isError = false
        var proposal: AssistantProposal?
        var translatedBytes = 0
    }

    func run(_ call: AssistantCall) -> Outcome {
        guard let input = call.input else { return Outcome(text: "Error: the input is not valid JSON. Call the tool again.", isError: true) }
        return switch call.name {
        case "search_book": search(input["query"]?.string ?? "")
        case "read_passage": read(input)
        case "table_of_contents": Outcome(text: contents)
        case "find_names": Outcome(text: namesList)
        case "list_marks": Outcome(text: marksList)
        case "add_note": note(input)
        case "add_bookmark": bookmark(input)
        default: Outcome(text: "Error: there is no tool named \(call.name).", isError: true)
        }
    }

    private static let closed = "Error: the reader has not read this part yet, so it is closed. Don't guess what is in it."

    /// Место из входа инструмента
    private func place(_ input: JSONValue, _ field: String) -> Result<Int, ToolError> {
        guard let section = input["section"]?.int, sections.indices.contains(section - 1) else {
            return .failure(ToolError(text: "Error: there is no such section. The book has \(sections.count) sections."))
        }
        let count = sections[section - 1].paragraphs.count
        let index = input[field]?.int ?? 1
        guard (1...max(count, 1)).contains(index), count > 0 else {
            return .failure(ToolError(text: "Error: section \(section) has \(count) paragraphs."))
        }
        return paragraph(section: section, index: index).map(Result.success) ?? .failure(ToolError(text: Self.closed))
    }

    private struct ToolError: Error { let text: String }

    // MARK: Чтение

    private func read(_ input: JSONValue) -> Outcome {
        let first: Int
        switch place(input, "from_paragraph") {
        case .success(let paragraph): first = paragraph
        case .failure(let error): return Outcome(text: error.text, isError: true)
        }
        guard let spot = spot(first) else { return Outcome(text: Self.closed, isError: true) }
        let end = starts[spot.section] + sections[spot.section].paragraphs.count
        let count = sections[spot.section].paragraphs.count
        let wanted = starts[spot.section] + max(min(input["to_paragraph"]?.int ?? count, count), spot.index + 1)
        var lines: [String] = [], length = 0, next = first
        while next < wanted, next <= limit {
            let text = text(next)
            // Абзац длиннее порции — целиком: разрезать его негде
            if length > 0, length + text.count > portion { break }
            lines.append("[\(reference(next))] \(text)")
            length += text.count
            next += 1
        }
        let result = lines.joined(separator: "\n")
        let ending = if next > limit, next < end {
            "(The reader has read up to here. The rest of the section is closed.)"
        } else if next < wanted {
            "(To be continued: read section \(spot.section + 1) from paragraph \(next - starts[spot.section] + 1).)"
        } else if next == end {
            "(End of section \(spot.section + 1).)"
        } else {
            ""
        }
        return Outcome(text: "Section \(spot.section + 1), \(quoted(sections[spot.section].title))\n\(result)\n\(ending)",
                       translatedBytes: input["for_translation"]?.bool == true ? result.utf8.count : 0)
    }

    private var contents: String {
        guard limit >= 0, let last = spot(limit)?.section else { return "The book has no text." }
        let shown = last + 1
        // Очень длинное содержание: начало и главы рядом с местом чтения
        let most = 200
        let lines = (0..<shown).filter { shown <= most || $0 < most / 2 || $0 >= shown - most / 2 }
            .map { "\($0 + 1). \(sections[$0].title) — \(sections[$0].paragraphs.count) paragraphs" }
        let rest = sections.count - shown
        return lines.joined(separator: "\n") + (shown > most ? "\n(Sections in the middle are skipped.)" : "")
            + (rest > 0 ? "\n(\(rest) more sections ahead; the reader has not reached them, their titles are closed.)" : "")
    }

    private var namesList: String {
        let seen = names().compactMap { name -> (name: String, count: Int, first: Int, last: Int)? in
            let positions = name.positions.prefix { $0 <= stopped }
            guard let first = positions.first, let last = positions.last else { return nil }
            return (name.name, positions.count, first, last)
        }
        .sorted { $0.count == $1.count ? $0.first < $1.first : $0.count > $1.count }
        .prefix(50)
        guard !seen.isEmpty else { return "No names found automatically. Use search_book or read_passage." }
        return "Capitalized words found automatically; some may be places or not names at all. Use search_book to learn who they are.\n"
            + seen.map { "\($0.name) — \($0.count) times, first [\(reference($0.first))], last [\(reference($0.last))]" }.joined(separator: "\n")
    }

    private var marksList: String {
        guard !marks.isEmpty else { return "The reader has no notes or bookmarks in this book." }
        let lines = marks.prefix(100).map { mark in
            let text = mark.quote.isEmpty ? "Bookmark" : "Highlight \(quoted(Self.clean(String(mark.quote.prefix(300)))))"
            return "[\(reference(mark.paragraph))] \(text)\(mark.note.isEmpty ? "" : ". Note: \(mark.note.prefix(500))")"
        }
        return lines.joined(separator: "\n") + (marks.count > 100 ? "\n(\(marks.count - 100) more are not shown.)" : "")
    }

    // MARK: Поиск

    private static let resultLimit = 20

    private func search(_ query: String) -> Outcome {
        let phrase = Self.folded(query).trimmingCharacters(in: .whitespacesAndNewlines)
        let stems = Self.stems(phrase)
        guard !stems.isEmpty else { return Outcome(text: "Error: the query is empty.", isError: true) }
        // Слово с этими первыми буквами: «Бингли» найдёт и «Бинглей», «carriage» — «carriages»
        let patterns = stems.compactMap { try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: $0)) }
        var found: [(paragraph: Int, score: Int, at: Int)] = []
        var paragraph = 0
        for section in sections {
            for text in section.paragraphs {
                defer { paragraph += 1 }
                if paragraph > stopped { break }
                let text = Self.folded(Self.clean(text))
                let whole = NSRange(location: 0, length: text.utf16.count)
                let matches = patterns.compactMap { $0.firstMatch(in: text, range: whole)?.range.location }
                guard !matches.isEmpty else { continue }
                if stems.count > 1, let range = text.range(of: phrase) {
                    found.append((paragraph, stems.count + 1, text.utf16.distance(from: text.startIndex, to: range.lowerBound)))
                } else {
                    found.append((paragraph, matches.count, matches.min() ?? 0))
                }
            }
        }
        // Нашлась вся фраза — остальное не нужно; нет абзаца со всеми словами — берём, где их больше всего
        guard let best = found.map(\.score).max(), best * 2 >= stems.count else {
            return Outcome(text: "Nothing found in the part the reader has read. Try other words, another form of the word, or the language of the book (\(language)).")
        }
        let good = found.filter { $0.score == best }
        // Первые места отвечают на «кто это», последние — на «где мы его видели»
        let shown = good.count <= Self.resultLimit ? good : good.prefix(8) + good.suffix(Self.resultLimit - 8)
        let lines = shown.map { "[\(reference($0.paragraph))] \(snippet(text($0.paragraph), at: $0.at))" }
        let head = good.count > shown.count ? "Found \(good.count) paragraphs. Here are the first 8 and the last \(Self.resultLimit - 8):" : "Found \(good.count):"
        let partly = best < stems.count ? " (only some of the words)" : ""
        return Outcome(text: head + partly + "\n" + lines.joined(separator: "\n"))
    }

    /// Кусок абзаца вокруг найденного
    private func snippet(_ text: String, at place: Int) -> String {
        let ns = text as NSString
        guard ns.length > 420 else { return text }
        let start = max(0, min(place - 140, ns.length - 380))
        let range = ns.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: min(380, ns.length - start)))
        return (start > 0 ? "…" : "") + ns.substring(with: range) + (NSMaxRange(range) < ns.length ? "…" : "")
    }

    /// Начала слов без окончаний. Короткие слова («и», «the») ищем, только если других нет
    static func stems(_ text: String) -> [String] {
        let words = text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let long = words.filter { $0.count > 3 }
        var seen = Set<String>()
        return (long.isEmpty ? words : long).prefix(8).map { word in
            word.count >= 6 ? String(word.dropLast(2)) : word.count >= 5 ? String(word.dropLast()) : word
        }
        .filter { seen.insert($0).inserted }
    }

    /// Для сравнения: без заглавных, «ё» и разных кавычек. Длина та же, что у исходного, — по ней находим место в абзаце
    static func folded(_ text: String) -> String {
        let units = text.utf16.map { unit -> UInt16 in
            switch unit {
            case 0x2018, 0x2019, 0x02BC, 0x0060, 0x00B4: 0x27
            case 0x201C, 0x201D, 0x201E, 0x00AB, 0x00BB: 0x22
            case 0x00A0, 0x202F, 0x2009: 0x20
            case 0x2013, 0x2014, 0x2011, 0x2212: 0x2D
            case 0x0451, 0x0401: 0x0435
            case 0x41...0x5A, 0x0410...0x042F: unit + 32
            // Прочие буквы с одной маленькой той же длины: É → é
            case 0xC0...0x24F:
                Unicode.Scalar(unit).map { $0.properties.lowercaseMapping.utf16 }.flatMap { $0.count == 1 ? $0.first : nil } ?? unit
            default: unit
            }
        }
        return String(decoding: units, as: UTF16.self)
    }

    /// Где стоят эти слова в абзаце — знаки абзаца, как у заметок читателя. Кавычки и переносы могут отличаться
    static func range(of quote: String, in paragraph: String) -> NSRange? {
        var kept: [UInt16] = [], places: [Int] = []
        for (index, unit) in folded(paragraph).utf16.enumerated() where unit != 0xAD {
            kept.append(unit)
            places.append(index)
        }
        let quote = folded(clean(quote)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !quote.isEmpty else { return nil }
        let found = (String(decoding: kept, as: UTF16.self) as NSString).range(of: quote, options: .literal)
        guard found.location != NSNotFound, found.length > 0 else { return nil }
        let first = places[found.location], last = places[NSMaxRange(found) - 1]
        return NSRange(location: first, length: last - first + 1)
    }

    // MARK: Заметки и закладки

    private static let shown = "The reader now sees a card with this and the buttons “Add” and “No”. It is NOT saved yet: don't say that it is."

    private func note(_ input: JSONValue) -> Outcome {
        let start: Int
        switch place(input, "paragraph") {
        case .success(let paragraph): start = paragraph
        case .failure(let error): return Outcome(text: error.text, isError: true)
        }
        let quote = input["quote"]?.string ?? ""
        // ИИ ошибается номером на абзац-другой — ищем и рядом
        for paragraph in [0, 1, -1, 2, -2, 3, -3].map({ start + $0 }) where paragraph <= limit {
            guard let spot = spot(paragraph), let range = Self.range(of: quote, in: sections[spot.section].paragraphs[spot.index]) else { continue }
            let text = (sections[spot.section].paragraphs[spot.index] as NSString).substring(with: range)
            return Outcome(text: Self.shown, proposal: AssistantProposal(
                kind: .note, paragraph: paragraph, quote: text, location: range.location, length: range.length,
                text: (input["note"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        return Outcome(text: "Error: these words are not in this paragraph. Copy the quote exactly from one paragraph; read the passage again if needed.", isError: true)
    }

    private func bookmark(_ input: JSONValue) -> Outcome {
        switch place(input, "paragraph") {
        case .success(let paragraph):
            Outcome(text: Self.shown, proposal: AssistantProposal(
                kind: .bookmark, paragraph: paragraph, text: (input["note"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))
        case .failure(let error):
            Outcome(text: error.text, isError: true)
        }
    }
}

// MARK: - Места в ответе

/// Ответ помощника для показа: места «[[3:14]]» убраны из текста и стали кнопками под ним
nonisolated enum AssistantAnswer {
    /// Одно место, несколько или от и до: «[[3:14]]», «[3:14, 4:2]», «[[3:14-16]]»
    private static let mark = try! NSRegularExpression(pattern: #"[ \t]*\[{1,2}\s*\d{1,5}:\d{1,6}(?:\s*[-–—,;]\s*(?:\d{1,5}:)?\d{1,6})*\s*\]{1,2}"#)
    private static let pair = try! NSRegularExpression(pattern: #"(\d{1,5}):(\d{1,6})"#)
    /// Место, которое ещё не дописано: «[[3:1»
    private static let unfinished = try! NSRegularExpression(pattern: #"[ \t]*\[{1,2}[\d:\s–—,;-]*\]?$"#)

    static func text(_ raw: String, isWriting: Bool = false) -> String {
        var text = replace(mark, in: raw)
        if isWriting { text = replace(unfinished, in: text) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Места по порядку, без повторов
    static func places(_ raw: String) -> [(section: Int, index: Int)] {
        let ns = raw as NSString
        var seen = Set<String>()
        return mark.matches(in: raw, range: NSRange(location: 0, length: ns.length)).flatMap { match in
            pair.matches(in: raw, range: match.range).compactMap { pair in
                guard let section = Int(ns.substring(with: pair.range(at: 1))), let index = Int(ns.substring(with: pair.range(at: 2))),
                      seen.insert("\(section):\(index)").inserted else { return nil }
                return (section, index)
            }
        }
    }

    private static func replace(_ regex: NSRegularExpression, in text: String) -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: text.utf16.count), withTemplate: "")
    }
}
