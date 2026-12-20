import Foundation

/// Глава книги для читалки: заголовок и абзацы простым текстом
nonisolated struct BookChapter: Codable, Hashable, Sendable {
    var title: String
    var paragraphs: [String]

    init(title: String, paragraphs: [String]) {
        self.title = title
        self.paragraphs = paragraphs
    }

    /// При чтении из сохранённой книги убирает лишний пробел перед окончанием: «it 'll» → «it'll» (в старых изданиях так набрано)
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
        paragraphs = try container.decode([String].self, forKey: .paragraphs).map(Self.closingContractionGap)
    }

    private static let contractionGap = try! NSRegularExpression(pattern: #"(?<=\p{L}) (?=['’](?:ll|ve|re|d)\b)"#)

    private static func closingContractionGap(_ text: String) -> String {
        guard text.contains(" '") || text.contains(" ’") else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return contractionGap.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }
}

/// Книга после разбора файла: всё, что нужно библиотеке и читалке
nonisolated struct ParsedBook: Sendable {
    var title: String
    var author: String
    var cover: Data?
    var chapters: [BookChapter]
    /// Формат файла для страницы книги: «EPUB», «FB2», «PDF», «TXT», «CBZ» (комикс)…; пусто — неизвестен
    var format = ""
    /// Основной шрифт текста из CSS книги (EPUB); nil — книга шрифт не задаёт, читаем шрифтом из «Оформления»
    var font: BookFont?
    /// Комикс (CBZ) или скан PDF «как фото»: временная копия архива или PDF со страницами; Book.make переносит её в ComicStore
    var comicArchive: URL?
    /// Картинки в тексте (схемы и таблицы со скана PDF): временная папка с файлами BookFigureStore; Book.make переносит её к книге
    var figures: URL?
    /// Подзаголовок, серия, издатель, темы, описание — из самого файла (EPUB, FB2, MOBI, ComicInfo.xml)
    var metadata = BookMetadata()
}

/// EPUB: ZIP с главами в XHTML; порядок глав, название, автор и обложка — в файле .opf
nonisolated struct EPUBDocument {
    let archive: ZipArchive
    /// Пути глав в порядке книги (spine); без оглавления — все XHTML по имени
    let chapterPaths: [String]
    let title: String?
    let author: String?
    /// Уникальный номер книги из .opf (<dc:identifier>, на который указывает unique-identifier) — ключ к шрифтам, «зашифрованным» по стандарту EPUB
    let uniqueIdentifier: String?
    /// Подзаголовок, серия, издатель, дата, ISBN, темы и описание из <metadata> файла .opf
    let metadata: BookMetadata
    private let coverPath: String?

    init?(data: Data) {
        guard let archive = ZipArchive(data: data) else { return nil }
        self.archive = archive
        let fallback = archive.entries.map(\.name)
            .filter { ["xhtml", "html", "htm"].contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }

        guard let container = archive.contents(of: "META-INF/container.xml").map({ String(decoding: $0, as: UTF8.self) }),
              let opfPath = Self.attribute("full-path", in: container),
              let opf = archive.contents(of: opfPath).map({ String(decoding: $0, as: UTF8.self) }) else {
            chapterPaths = fallback
            title = nil
            author = nil
            uniqueIdentifier = nil
            metadata = BookMetadata()
            coverPath = nil
            return
        }
        let base = (opfPath as NSString).deletingLastPathComponent
        var manifest: [String: String] = [:]
        var cover: String?
        for tag in Self.allMatches("<item\\b[^>]*>", in: opf) {
            guard let id = Self.attribute("id", in: tag), let href = Self.attribute("href", in: tag) else { continue }
            let decoded = href.removingPercentEncoding ?? href
            let path = base.isEmpty ? decoded : (base as NSString).appendingPathComponent(decoded)
            manifest[id] = path
            if Self.attribute("properties", in: tag)?.contains("cover-image") == true { cover = path }
        }
        // Обложка в EPUB 2 — <meta name="cover" content="id">
        if cover == nil,
           let meta = Self.allMatches("<meta\\b[^>]*name\\s*=\\s*[\"']cover[\"'][^>]*>", in: opf).first,
           let id = Self.attribute("content", in: meta) {
            cover = manifest[id]
        }
        let spine = Self.allMatches("<itemref\\b[^>]*>", in: opf)
            .compactMap { Self.attribute("idref", in: $0) }
            .compactMap { manifest[$0] }
        chapterPaths = spine.isEmpty ? fallback : spine
        title = Self.element("dc:title", in: opf)
        author = Self.element("dc:creator", in: opf)
        uniqueIdentifier = Self.allMatches("<package\\b[^>]*>", in: opf).first
            .flatMap { Self.firstMatch("<package\\b[^>]*\\bunique-identifier\\s*=\\s*[\"']([^\"']+)[\"']", in: $0) }
            .flatMap { id in
                Self.allMatches("<dc:identifier\\b[^>]*>[\\s\\S]*?</dc:identifier>", in: opf)
                    .first { Self.attribute("id", in: $0) == id }
            }
            .flatMap { Self.firstMatch(">([\\s\\S]*?)</dc:identifier>", in: $0) }
            .map { HTMLText.decoded($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        metadata = Self.metadata(in: opf, uniqueIdentifier: uniqueIdentifier)
        coverPath = cover
    }

    /// Сведения о книге из .opf: Dublin Core (dc:publisher, dc:date, dc:subject, dc:description, dc:identifier),
    /// серия Calibre (<meta name="calibre:series">) или EPUB 3 (belongs-to-collection), подзаголовок EPUB 3 (title-type)
    static func metadata(in opf: String, uniqueIdentifier: String?) -> BookMetadata {
        let xml = firstMatch("<(?:opf:)?metadata\\b[^>]*>([\\s\\S]*?)</(?:opf:)?metadata>", in: opf) ?? opf
        var result = BookMetadata()
        result.publisher = element("dc:publisher", in: xml) ?? ""
        // Дата издания — с пометкой «publication», иначе первая (бывают ещё «modification», «creation»)
        let dates = allMatches("<dc:date\\b[^>]*>[\\s\\S]*?</dc:date>", in: xml)
        let publication = dates.first { $0.range(of: "event\\s*=\\s*[\"']publication", options: [.regularExpression, .caseInsensitive]) != nil }
        result.published = (publication ?? dates.first).flatMap { element("dc:date", in: $0) } ?? ""
        result.subjects = elements("dc:subject", in: xml)
        result.summary = firstMatch("<dc:description\\b[^>]*>([\\s\\S]*?)</dc:description>", in: xml)
            .map(BookMetadata.summary(fromHTML:)) ?? ""
        // ISBN — среди <dc:identifier>; номер книги — тот, на который указывает unique-identifier (без UUID: человеку он ничего не скажет)
        let identifiers = elements("dc:identifier", in: xml)
        result.isbn = identifiers.lazy.compactMap(BookMetadata.isbn(from:)).first ?? ""
        result.identifier = [uniqueIdentifier].compactMap { $0 }.first { value in
            BookMetadata.isbn(from: value) == nil && !isUUID(value)
        } ?? identifiers.first { BookMetadata.isbn(from: $0) == nil && !isUUID($0) } ?? ""
        // Серия: Calibre пишет <meta name="calibre:series" content="…">, EPUB 3 — <meta property="belongs-to-collection">
        let metas = allMatches("<meta\\b[^>]*>", in: xml)
        func calibre(_ name: String) -> String? {
            metas.first { attribute("name", in: $0) == name }.flatMap { quoted("content", in: $0) }.map(HTMLText.decoded)
        }
        if let series = calibre("calibre:series") {
            result.series = series
            result.seriesIndex = calibre("calibre:series_index").flatMap(BookMetadata.number(from:))
        } else if let collection = allMatches("<meta\\b[^>]*>[^<]*</meta>", in: xml)
                    .first(where: { attribute("property", in: $0) == "belongs-to-collection" }),
                  let name = firstMatch(">([^<]*)</meta>", in: collection) {
            result.series = HTMLText.decoded(name)
            if let id = attribute("id", in: collection) {
                result.seriesIndex = refinement("group-position", of: id, in: xml).flatMap(BookMetadata.number(from:))
            }
        }
        // Подзаголовок EPUB 3: второй <dc:title id="…"> с <meta refines="#…" property="title-type">subtitle</meta>
        for tag in allMatches("<dc:title\\b[^>]*>[\\s\\S]*?</dc:title>", in: xml) {
            guard let id = attribute("id", in: tag), refinement("title-type", of: id, in: xml)?.lowercased() == "subtitle",
                  let text = element("dc:title", in: tag) else { continue }
            result.subtitle = text
            break
        }
        return result.cleaned
    }

    /// Все значения элемента без тегов, по порядку
    private static func elements(_ name: String, in xml: String) -> [String] {
        allMatches("<\(name)\\b[^>]*>[\\s\\S]*?</\(name)>", in: xml).compactMap { element(name, in: $0) }
    }

    /// EPUB 3: значение <meta refines="#id" property="…">…</meta>
    private static func refinement(_ property: String, of id: String, in xml: String) -> String? {
        allMatches("<meta\\b[^>]*>[^<]*</meta>", in: xml)
            .first { attribute("property", in: $0) == property && attribute("refines", in: $0) == "#" + id }
            .flatMap { firstMatch(">([^<]*)</meta>", in: $0) }
            .map { HTMLText.decoded($0).trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// Значение атрибута целиком: в «Ender's Game» внутри двойных кавычек апостроф — не конец значения
    private static func quoted(_ name: String, in tag: String) -> String? {
        firstMatch("\\b\(name)\\s*=\\s*\"([^\"]*)\"", in: tag) ?? firstMatch("\\b\(name)\\s*=\\s*'([^']*)'", in: tag)
    }

    private static func isUUID(_ text: String) -> Bool {
        text.range(of: "^(urn:uuid:)?[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    var cover: Data? { coverPath.flatMap { archive.contents(of: $0) } }

    func html(at path: String) -> String? {
        archive.contents(of: path).map { String(decoding: $0, as: UTF8.self) }
    }

    // MARK: - Разбор XML регулярками: для .opf этого хватает

    static func attribute(_ name: String, in tag: String) -> String? {
        firstMatch("\\b\(name)\\s*=\\s*[\"']([^\"']+)[\"']", in: tag)
    }

    private static func element(_ name: String, in xml: String) -> String? {
        firstMatch("<\(name)\\b[^>]*>([\\s\\S]*?)</\(name)>", in: xml)
            .map { HTMLText.plain($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    static func allMatches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }
}

/// HTML → текст: без тегов, стилей и скриптов, с расшифровкой частых сущностей
nonisolated enum HTMLText {
    static func plain(_ html: String) -> String {
        decoded(html
            .replacingOccurrences(of: "<(script|style|head)[^>]*>[\\s\\S]*?</\\1>", with: " ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression))
    }

    /// Абзацы: конец абзаца, заголовка, пункта списка или <br> — граница; переносы строк внутри абзаца — пробелы
    static func paragraphs(_ html: String) -> [String] {
        let cleaned = html
            .replacingOccurrences(of: "<(script|style|head)[^>]*>[\\s\\S]*?</\\1>", with: " ", options: [.regularExpression, .caseInsensitive])
        // Машинописные блоки (письма, адреса, таблички) — отдельно: их пробелы и переносы строк не склеиваются
        var blocks: [String] = []
        let withBlocks = preformattedBlocks(in: cleaned, into: &blocks)
        let marked = withBlocks
            .replacingOccurrences(of: "</(p|div|h[1-6]|li|blockquote|tr|pre)>|<br\\s*/?>", with: "\u{1}", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        return decoded(marked)
            .components(separatedBy: "\u{1}")
            .map { $0.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .map { paragraph in
                guard paragraph.hasPrefix("\u{2}"), paragraph.hasSuffix("\u{2}"),
                      let index = Int(paragraph.dropFirst().dropLast()), blocks.indices.contains(index) else { return paragraph }
                return blocks[index]
            }
            .filter { !$0.isEmpty }
    }

    /// Строки внутри машинописного абзаца — через этот знак (а не «\n»: «\n» разделяет абзацы главы)
    static let lineBreak = "\u{2028}"

    /// <pre> и <div class="pgmonospaced"> (так Gutenberg пишет письма и адреса) — в метки «\u{2}номер\u{2}»,
    /// сами блоки — в blocks: строки через lineBreak, пробелы как в книге
    private static func preformattedBlocks(in html: String, into blocks: inout [String]) -> String {
        let pattern = "<pre\\b[^>]*>([\\s\\S]*?)</pre>|<div\\b[^>]*class\\s*=\\s*[\"'][^\"']*\\bpgmonospaced\\b[^\"']*[\"'][^>]*>([\\s\\S]*?)</div>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return html }
        let source = html as NSString
        let result = NSMutableString(string: html)
        for match in regex.matches(in: html, range: NSRange(location: 0, length: source.length)).reversed() {
            let isPre = match.range(at: 1).location != NSNotFound
            let inner = source.substring(with: match.range(at: isPre ? 1 : 2))
            let text = blockText(inner, keepsNewlines: isPre)
            guard !text.isEmpty else { continue }
            blocks.append(text)
            result.replaceCharacters(in: match.range, with: "\u{1}\u{2}\(blocks.count - 1)\u{2}\u{1}")
        }
        return result as String
    }

    private static func blockText(_ inner: String, keepsNewlines: Bool) -> String {
        var text = inner.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\t", with: "    ")
        if keepsNewlines {
            text = text.replacingOccurrences(of: "\n", with: lineBreak)
        } else {
            // В <div> перенос строки в файле — не перенос на экране: перед <br> его нет, между словами — пробел
            text = text.replacingOccurrences(of: "[ ]*\n\\s*(?=<br)", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\n", with: " ")
        }
        text = text.replacingOccurrences(of: "<br\\s*/?>", with: lineBreak, options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        var lines = decoded(text).components(separatedBy: lineBreak)
            .map { line in String(line.reversed().drop { $0 == " " }.reversed()) }
        while lines.first?.isEmpty == true { lines.removeFirst() }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: lineBreak)
    }

    static func decoded(_ text: String) -> String {
        text.replacingOccurrences(of: "&nbsp;|&#160;", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&#39;|&apos;|&rsquo;|&lsquo;|&#8217;|&#8216;|&#x2019;", with: "'", options: .regularExpression)
            .replacingOccurrences(of: "&quot;|&ldquo;|&rdquo;|&#8220;|&#8221;", with: "\"", options: .regularExpression)
            .replacingOccurrences(of: "&mdash;|&#8212;", with: "—", options: .regularExpression)
            .replacingOccurrences(of: "&ndash;|&#8211;", with: "–", options: .regularExpression)
            .replacingOccurrences(of: "&hellip;|&#8230;", with: "…", options: .regularExpression)
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}

/// Служебный текст вокруг книги: шапка и лицензия Project Gutenberg, страница «Об этом электронном издании» Викитеки,
/// заглушка и реклама ознакомительного фрагмента (Литрес), повтор автора и названия в начале, номера страниц.
/// Читать и учить его незачем, а при сопоставлении с переводом он сбивает длину текста
nonisolated enum BookCleanup {
    private static let serviceTitles: Set<String> = ["об этом электронном издании", "about this digital edition"]

    static func isGutenbergStart(_ paragraph: String) -> Bool {
        paragraph.range(of: "^\\*{3}\\s*START OF (THE|THIS) PROJECT GUTENBERG", options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func isGutenbergEnd(_ paragraph: String) -> Bool {
        paragraph.range(of: "^(\\*{3}\\s*)?END OF (THE |THIS )?PROJECT GUTENBERG", options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func clean(_ chapters: [BookChapter], title: String = "", author: String = "") -> [BookChapter] {
        var result = chapters.filter { !serviceTitles.contains($0.title.trimmingCharacters(in: .whitespaces).lowercased()) }
        // До «*** START OF …» — шапка Gutenberg, после «*** END OF …» — лицензия
        if let chapter = result.firstIndex(where: { $0.paragraphs.contains(where: isGutenbergStart) }),
           let paragraph = result[chapter].paragraphs.firstIndex(where: isGutenbergStart) {
            result.removeFirst(chapter)
            result[0].paragraphs.removeFirst(paragraph + 1)
        }
        if let chapter = result.lastIndex(where: { $0.paragraphs.contains(where: isGutenbergEnd) }),
           let paragraph = result[chapter].paragraphs.firstIndex(where: isGutenbergEnd) {
            result.removeLast(result.count - chapter - 1)
            result[chapter].paragraphs.removeLast(result[chapter].paragraphs.count - paragraph)
        }
        result = strippedPreview(result)
        result = strippedFrontTitle(result, title: title, author: author)
        result = numbered(result)
        result = regroupedByHeadings(result)
        return result.filter { $0.paragraphs.contains(where: { $0.contains(where: \.isLetter) }) }
    }

    // MARK: Главы по строкам-заголовкам

    private static let englishNumbers: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
        "eighteen": 18, "nineteen": 19, "twenty": 20,
        "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9,
        "tenth": 10, "eleventh": 11, "twelfth": 12, "thirteenth": 13, "fourteenth": 14, "fifteenth": 15, "sixteenth": 16,
        "seventeenth": 17, "eighteenth": 18, "nineteenth": 19, "twentieth": 20,
    ]

    /// Номер из строки-заголовка со словом: «STAVE ONE.», «Chapter the First», «CHAPTER IV», «Глава 3».
    /// Голый номер («IV.») не считается: в тексте такие строки бывают и не заголовками
    static func headingNumber(_ text: String) -> Int? {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.count < 60,
              let regex = try? NSRegularExpression(pattern: "^(?:chapter|stave|глава)\\s+(?:the\\s+)?([\\p{L}\\d]+)\\b",
                                                   options: .caseInsensitive),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else { return nil }
        let token = line[range].lowercased()
        if let number = Int(token) { return number }
        if let number = englishNumbers[token] { return number }
        let values: [Character: Int] = ["i": 1, "v": 5, "x": 10, "l": 50, "c": 100]
        let digits = token.compactMap { values[$0] }
        guard digits.count == token.count, !digits.isEmpty else { return nil }
        var total = 0
        for (index, value) in digits.enumerated() {
            total += index + 1 < digits.count && value < digits[index + 1] ? -value : value
        }
        return total > 0 ? total : nil
    }

    /// EPUB Gutenberg бывает разрезан на файлы по размеру, а не по главам («A Christmas Carol»: в одном файле титул и Stave I,
    /// в другом Stave II и III…). Если строки «STAVE ONE.» / «CHAPTER I.» стоят не в начале глав, границы глав переносятся на них.
    /// Абзацы не добавляются и не убираются — сквозные номера абзацев (место чтения, закладки, заметки) остаются прежними
    static func regroupedByHeadings(_ chapters: [BookChapter]) -> [BookChapter] {
        let flat = chapters.flatMap(\.paragraphs)
        // Ряды заголовков с номерами 1, 2, 3… подряд; оглавление («STAVE I … STAVE V» строка за строкой) — тоже ряд,
        // но главы в нём по 1–2 строки: берём ряд, где между заголовками больше всего текста
        var runs: [[Int]] = []
        var numbers: [Int] = []
        for (index, paragraph) in flat.enumerated() {
            guard let number = headingNumber(paragraph) else { continue }
            if number == 1 {
                runs.append([index]); numbers.append(1)
            } else if let last = numbers.last, number == last + 1 {
                runs[runs.count - 1].append(index); numbers[numbers.count - 1] = number
            }
        }
        func smallestGap(_ run: [Int]) -> Int {
            zip(run, run.dropFirst()).map { $1 - $0 }.min() ?? 0
        }
        guard let run = runs.filter({ $0.count >= 2 && smallestGap($0) >= 5 }).max(by: { smallestGap($0) < smallestGap($1) }) else {
            return chapters
        }
        // Главы уже начинаются с этих строк — менять нечего
        var starts: [Int] = []
        var offset = 0
        for chapter in chapters { starts.append(offset); offset += chapter.paragraphs.count }
        let misplaced = run.contains { heading in !starts.contains { heading >= $0 && heading - $0 <= 2 } }
        guard misplaced else { return chapters }

        var names: Set<String>?
        var result: [BookChapter] = []
        if let first = run.first, first > 0 {
            let title = chapters.first?.title ?? ""
            let front = title.isEmpty || title.localizedCaseInsensitiveContains("project gutenberg") ? "Вступление" : title
            result.append(BookChapter(title: front, paragraphs: Array(flat[..<first])))
        }
        for (number, start) in run.enumerated() {
            let end = number + 1 < run.count ? run[number + 1] : flat.count
            let paragraphs = Array(flat[start..<end])
            var title = flat[start].trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
            if paragraphs.count > 1 {
                let next = paragraphs[1].trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
                if let subtitle = splitSubtitle(next, names: names ?? { names = BookParser.properNames(flat); return names! }()) {
                    title += ". " + subtitle
                }
            }
            result.append(BookChapter(title: title, paragraphs: paragraphs))
        }
        return result
    }

    private static func splitSubtitle(_ text: String, names: Set<String>) -> String? {
        BookParser.subtitle(text, names: names)
    }

    // MARK: Ознакомительный фрагмент

    private static func isPreviewEnd(_ paragraph: String) -> Bool {
        paragraph.count < 80 && paragraph.range(of: "конец ознакомительного фрагмента", options: .caseInsensitive) != nil
    }

    /// Короткая строка без точки в конце — имя автора, «Глава», номер: так выглядит оглавление-заглушка
    private static func isStubLine(_ paragraph: String) -> Bool {
        let text = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= 40, let last = text.unicodeScalars.last else { return false }
        return !CharacterSet(charactersIn: ".!?…»\"”)").contains(last)
    }

    /// «Конец ознакомительного фрагмента»: в начале книги — убрать его и заглушку перед ним (автор, «Глава», «-1-»…);
    /// в конце — убрать его и всё после (реклама и оплата на Литрес)
    private static func strippedPreview(_ chapters: [BookChapter]) -> [BookChapter] {
        var result = chapters
        func firstMarker() -> (chapter: Int, paragraph: Int)? {
            for chapter in result.indices {
                if let paragraph = result[chapter].paragraphs.firstIndex(where: isPreviewEnd) { return (chapter, paragraph) }
            }
            return nil
        }
        while let (chapter, paragraph) = firstMarker() {
            let after = result[chapter].paragraphs.count - paragraph - 1
                + result[(chapter + 1)...].reduce(0) { $0 + $1.paragraphs.count }
            if after <= 8 {
                result[chapter].paragraphs.removeSubrange(paragraph...)
                result.removeSubrange((chapter + 1)...)
            } else {
                var from = paragraph
                while from > 0, isStubLine(result[chapter].paragraphs[from - 1]) { from -= 1 }
                result[chapter].paragraphs.removeSubrange(from...paragraph)
            }
        }
        return result
    }

    // MARK: Начало книги

    private static func normalized(_ text: String) -> String {
        text.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    /// В первых абзацах автор и название повторяются, как на титульном листе, и стоит подпись «Annotation»
    private static func strippedFrontTitle(_ chapters: [BookChapter], title: String, author: String) -> [BookChapter] {
        guard !chapters.isEmpty else { return chapters }
        let known = Set([title, author, "annotation"].map(normalized).filter { !$0.isEmpty })
        var result = chapters
        let head = min(12, result[0].paragraphs.count)
        let kept = result[0].paragraphs.prefix(head).filter { !known.contains(normalized($0)) }
        result[0].paragraphs.replaceSubrange(0..<head, with: kept)
        return result
    }

    // MARK: Номера глав и страниц

    /// «-2-», «— 12 —»: номер между тире
    private static func dashedNumber(_ paragraph: String) -> Int? {
        let text = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.range(of: "^[-–—−]\\s*\\d{1,4}\\s*[-–—−]$", options: .regularExpression) != nil else { return nil }
        return Int(text.filter(\.isNumber))
    }

    private static func isChapterWord(_ paragraph: String) -> Bool {
        paragraph.trimmingCharacters(in: .whitespacesAndNewlines).range(of: "^(глава|chapter|часть|part)$", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// «Глава» и «-1-» отдельными строками — одна строка «Глава 1»; дальше «-2-», «-3-» по порядку, не чаще чем через 20 абзацев, —
    /// номера глав. Остальные номера между тире — номера страниц, их убираем
    private static func numbered(_ chapters: [BookChapter]) -> [BookChapter] {
        var word: String?
        var lastNumber = 0
        var sinceMarker = Int.max
        return chapters.map { chapter in
            var result = chapter
            var paragraphs: [String] = []
            var index = 0
            let source = chapter.paragraphs
            while index < source.count {
                let text = source[index].trimmingCharacters(in: .whitespacesAndNewlines)
                if isChapterWord(text), index + 1 < source.count, let number = dashedNumber(source[index + 1]) {
                    paragraphs.append("\(text) \(number)")
                    word = text
                    lastNumber = number
                    sinceMarker = 0
                    index += 2
                } else if let number = dashedNumber(text) {
                    if number == lastNumber + 1, sinceMarker >= 20 {
                        paragraphs.append(word.map { "\($0) \(number)" } ?? text)
                        lastNumber = number
                        sinceMarker = 0
                    }
                    index += 1
                } else {
                    paragraphs.append(source[index])
                    sinceMarker = sinceMarker == Int.max ? Int.max : sinceMarker + 1
                    index += 1
                }
            }
            result.paragraphs = paragraphs
            return result
        }
    }
}

/// Книга внутри ZIP: FB2, EPUB, MOBI/AZW3, PDF, HTML, MD или TXT — первая по этому порядку (FB2 в архиве — самый частый случай)
nonisolated enum BookArchive {
    static let bookExtensions = ["fb2", "epub", "azw3", "mobi", "azw", "pdf", "html", "htm", "xhtml", "md", "markdown", "txt", "text"]

    struct Found {
        let name: String
        let fileExtension: String
        let data: Data
    }

    static func book(in data: Data) throws -> Found {
        guard let archive = ZipArchive(data: data) else { throw BookParser.ParseError.brokenArchive }
        // Служебные файлы macOS (__MACOSX/, ._имя) — не книги, хоть и с теми же расширениями
        let files = archive.entries.filter { entry in
            let base = (entry.name as NSString).lastPathComponent
            return !entry.isDirectory && !entry.name.hasPrefix("__MACOSX/") && !base.hasPrefix("._") && !base.hasPrefix(".")
        }
        let books = bookExtensions.flatMap { ext in files.filter { ($0.name as NSString).pathExtension.lowercased() == ext } }
        guard let entry = books.first else {
            var kinds: [String] = []
            for file in files {
                let ext = (file.name as NSString).pathExtension.lowercased()
                if !ext.isEmpty, !kinds.contains("." + ext) { kinds.append("." + ext) }
            }
            throw BookParser.ParseError.noBookInArchive(kinds: kinds)
        }
        if entry.isEncrypted { throw BookParser.ParseError.lockedArchive }
        if entry.uncompressedSize > ZipArchive.maxEntrySize { throw BookParser.ParseError.archivedBookTooLarge }
        guard let contents = archive.contents(of: entry) else {
            // Сжатие не deflate (например, Deflate64 из Windows) — распаковать не умеем; иначе архив испорчен
            throw entry.method == 0 || entry.method == 8 ? BookParser.ParseError.brokenArchive : BookParser.ParseError.lockedArchive
        }
        return Found(name: entry.name, fileExtension: (entry.name as NSString).pathExtension.lowercased(), data: contents)
    }

    /// Запасное название книги: имя архива без «.fb2» в конце («Книга.fb2.zip» → «Книга»)
    static func title(zipName: String, found: Found) -> String {
        let suffix = "." + found.fileExtension
        return zipName.lowercased().hasSuffix(suffix) ? String(zipName.dropLast(suffix.count)) : zipName
    }
}

/// Книга из файла: .epub — по главам книги, .fb2 (и .fb2.zip) — по разделам, .txt — по строкам «Chapter …» или частями
nonisolated enum BookParser {
    enum ParseError: Error {
        case unreadable, empty
        /// ZIP не читается: повреждён, скачан не до конца или это вовсе не архив
        case brokenArchive
        /// В архиве нет файла, который читалка открывает; kinds — расширения того, что там есть (пусто — архив пустой)
        case noBookInArchive(kinds: [String])
        /// Книга в архиве есть, но зашифрована паролем или сжата способом, которого нет в ZipArchive
        case lockedArchive
        /// Книга в архиве больше ZipArchive.maxEntrySize — целиком в память не распаковываем
        case archivedBookTooLarge
        /// В архиве PDF: его разбирает PDFBook (в приложении), а не BookParser
        case pdfInArchive
        /// Комикс (CBZ) без картинок-страниц
        case emptyComic
    }

    /// Абзацев в части, если в тексте нет глав
    static let partSize = 150

    static func parse(_ url: URL) throws -> ParsedBook {
        let isAccessing = url.startAccessingSecurityScopedResource()
        defer { if isAccessing { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        return try parse(data, fileExtension: url.pathExtension, fileName: url.deletingPathExtension().lastPathComponent)
    }

    /// fileName — имя файла без расширения: из него название, если в книге своего нет
    static func parse(_ data: Data, fileExtension: String, fileName: String) throws -> ParsedBook {
        var book: ParsedBook
        switch fileExtension.lowercased() {
        case "epub":
            book = try parseEPUB(data, fallbackTitle: fileName)
        case "fb2":
            book = try parseFB2(data, fallbackTitle: fileName)
        case "html", "htm", "xhtml":
            book = try parseHTML(data, fallbackTitle: fileName)
        case "md", "markdown":
            book = try parseMarkdown(data, fallbackTitle: fileName)
        case "mobi", "azw", "azw3", "prc":
            book = try MOBIBook.parse(data, fallbackTitle: fileName)
        case "zip":
            // Книги на русском чаще всего — .fb2.zip, но бывают и EPUB или TXT в архиве
            let found = try BookArchive.book(in: data)
            guard found.fileExtension != "pdf" else { throw ParseError.pdfInArchive }
            return try parse(found.data, fileExtension: found.fileExtension, fileName: BookArchive.title(zipName: fileName, found: found))
        default:
            book = try parseText(data, title: fileName)
        }
        book.chapters = BookCleanup.clean(book.chapters, title: book.title, author: book.author)
        guard !book.chapters.isEmpty else { throw ParseError.empty }
        return book
    }

    static func parseEPUB(_ data: Data, fallbackTitle: String) throws -> ParsedBook {
        guard let epub = EPUBDocument(data: data) else { throw ParseError.unreadable }
        let chapters = htmlChapters(epub.chapterPaths.compactMap { epub.html(at: $0) })
        let cleaned = BookCleanup.clean(splitByHeadings(chapters), title: epub.title ?? fallbackTitle, author: epub.author ?? "")
        guard !cleaned.isEmpty else { throw ParseError.empty }
        return ParsedBook(title: epub.title ?? fallbackTitle, author: epub.author ?? "", cover: epub.cover, chapters: cleaned, format: "EPUB",
                          font: EPUBFonts.mainFont(in: epub), metadata: epub.metadata)
    }

    /// Главы из HTML-файлов по порядку (EPUB, HTML, MOBI): заголовок — первый <h1>–<h3> файла.
    /// untitledFirst — имя для первой главы без заголовка (текст до первой главы в HTML одним файлом)
    static func htmlChapters(_ files: [String], untitledFirst: String? = nil) -> [BookChapter] {
        var chapters: [BookChapter] = []
        for html in files {
            let paragraphs = HTMLText.paragraphs(html)
            // Глава без английских слов (обложка, пустая страница) не нужна
            guard paragraphs.contains(where: { $0.contains(where: \.isLetter) }) else { continue }
            let heading = EPUBDocument.firstMatch("<h[1-3][^>]*>([\\s\\S]*?)</h[1-3]>", in: html)
                .map { HTMLText.plain($0).replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            let fallback = chapters.isEmpty ? untitledFirst : nil
            let title = (heading?.isEmpty == false ? heading : nil) ?? fallback ?? "Глава \(chapters.count + 1)"
            chapters.append(BookChapter(title: title, paragraphs: paragraphs))
        }
        return chapters
    }

    /// FB2 — XML: разделы <section> с заголовком и абзацами <p>, стихи — строками <v>; обложка — картинкой в <binary>.
    /// Кодировку (часто windows-1251) XMLParser берёт из заголовка файла
    static func parseFB2(_ data: Data, fallbackTitle: String) throws -> ParsedBook {
        let reader = FB2Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse() || !reader.chapters.isEmpty else { throw ParseError.unreadable }
        let chapters = splitByHeadings(reader.chapters.map { BookChapter(title: $0.title, paragraphs: $0.paragraphs) })
            .enumerated().map { index, chapter in
                BookChapter(title: chapter.title.isEmpty ? "Глава \(index + 1)" : chapter.title, paragraphs: chapter.paragraphs)
            }
        guard !chapters.isEmpty else { throw ParseError.empty }
        let cover = reader.coverID.flatMap { reader.binaries[$0] }.flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
        return ParsedBook(title: reader.title.isEmpty ? fallbackTitle : reader.title, author: reader.author, cover: cover, chapters: chapters, format: "FB2",
                          metadata: reader.metadata)
    }

    /// Абзацы — через пустую строку; строки внутри абзаца (жёсткие переносы, как в книгах Gutenberg) склеиваем
    static func parseText(_ data: Data, title: String) throws -> ParsedBook {
        guard let text = String(data: data, encoding: .utf8) ?? singleByteText(data) else {
            throw ParseError.unreadable
        }
        let paragraphs = text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
            .map { $0.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        // Есть строки «Chapter …» — делим по ним, нет — частями по partSize абзацев
        let usesHeadings = paragraphs.contains(where: isHeading)
        var names: Set<String>?
        var chapters: [BookChapter] = []
        var current = BookChapter(title: "", paragraphs: [])
        for paragraph in paragraphs {
            let heading = usesHeadings && isHeading(paragraph)
            if heading || (!usesHeadings && current.paragraphs.count >= partSize) {
                if !current.paragraphs.isEmpty { chapters.append(current) }
                current = BookChapter(title: heading ? paragraph : "", paragraphs: heading ? [] : [paragraph])
            } else if usesHeadings, !current.title.isEmpty, current.paragraphs.isEmpty,
                      let subtitle = subtitle(paragraph, names: names ?? { names = properNames(paragraphs); return names! }()) {
                // «Глава вторая» + «ВЕЛИКОЛЕПНЫЙ МАЛЯР» → «Глава вторая. Великолепный маляр»
                current.title += ". " + subtitle
            } else {
                current.paragraphs.append(paragraph)
            }
        }
        if !current.paragraphs.isEmpty { chapters.append(current) }
        for index in chapters.indices where chapters[index].title.isEmpty {
            chapters[index].title = usesHeadings ? "Вступление" : "Часть \(index + 1)"
        }
        return ParsedBook(title: title, author: "", cover: nil, chapters: chapters, format: "TXT")
    }

    /// Глава, внутри которой несколько строк «Глава …» / «Chapter …» (FB2 одним разделом, где главы — подзаголовки;
    /// EPUB одним файлом), делится по ним. Одна такая строка — обычная глава, не трогаем
    static func splitByHeadings(_ chapters: [BookChapter]) -> [BookChapter] {
        var names: Set<String>?
        return chapters.flatMap { chapter -> [BookChapter] in
            guard chapter.paragraphs.filter(isHeading).count >= 2 else { return [chapter] }
            var result: [BookChapter] = []
            // Текст до первой «Главы» без своего названия — «Вступление», а не «Глава 1»: иначе номера глав сдвинутся
            var current = BookChapter(title: chapter.title.isEmpty ? "Вступление" : chapter.title, paragraphs: [])
            var titledByHeading = false
            for paragraph in chapter.paragraphs {
                if isHeading(paragraph) {
                    if !current.paragraphs.isEmpty { result.append(current) }
                    current = BookChapter(title: paragraph, paragraphs: [])
                    titledByHeading = true
                } else if current.paragraphs.isEmpty, titledByHeading,
                          let subtitle = subtitle(paragraph, names: names ?? { names = properNames(chapters.flatMap(\.paragraphs)); return names! }()) {
                    current.title += ". " + subtitle
                } else {
                    current.paragraphs.append(paragraph)
                }
            }
            if !current.paragraphs.isEmpty { result.append(current) }
            return result
        }
    }

    static func isHeading(_ paragraph: String) -> Bool {
        paragraph.count < 80
            && paragraph.range(of: "^(chapter|book|part|section|глава|часть)\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Подзаголовок главы — короткая строка заглавными буквами сразу после «Глава …»: «ВЕЛИКОЛЕПНЫЙ МАЛЯР» → «Великолепный маляр».
    /// nil — обычный абзац (строчные буквы, длинный, кончается точкой) или римский номер («IV»)
    /// `names` — слова, которые в книге всегда с большой буквы («бекки», «джо»): в подзаголовке они тоже с большой.
    /// С большой и начало каждого предложения, в том числе после кавычки: «“выходите! нашлись!”» → «“Выходите! Нашлись!”»
    static func subtitle(_ paragraph: String, names: Set<String> = []) -> String? {
        let text = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
        let letters = text.filter(\.isLetter)
        guard text.count <= 60, letters.count >= 4, letters.allSatisfy(\.isUppercase), !isHeading(text),
              !letters.allSatisfy({ "IVXLCDM".contains($0) }), let last = text.last, !".!?…,;:".contains(last) else { return nil }
        var result = "", word = "", sentenceStart = true
        func emit() {
            guard !word.isEmpty else { return }
            result += sentenceStart || names.contains(word) ? word.prefix(1).uppercased() + word.dropFirst() : word
            sentenceStart = false
            word = ""
        }
        for character in text.lowercased() {
            if character.isLetter {
                word.append(character)
            } else {
                emit()
                if ".!?…".contains(character) { sentenceStart = true }
                result.append(character)
            }
        }
        emit()
        return result
    }

    /// Имена по тексту книги: слово встречается с большой буквы хотя бы дважды и ни разу — со строчной.
    /// Слова целиком заглавными («ВЕЛИКОЛЕПНЫЙ») не считаются
    static func properNames(_ paragraphs: [String]) -> Set<String> {
        var capitalized: [String: Int] = [:]
        var lowercase: Set<String> = []
        for paragraph in paragraphs {
            for word in paragraph.split(whereSeparator: { !$0.isLetter }) where word.count >= 2 {
                guard let first = word.first else { continue }
                let key = word.lowercased()
                if first.isLowercase {
                    lowercase.insert(key)
                } else if !word.allSatisfy(\.isUppercase) {
                    capitalized[key, default: 0] += 1
                }
            }
        }
        return Set(capitalized.filter { $0.value >= 2 && !lowercase.contains($0.key) }.keys)
    }

    /// Не UTF-8: русский текст обычно в windows-1251, английский — в windows-1252. Обе кодировки читают любые байты,
    /// поэтому смотрим, в какой получилось больше кириллицы
    static func singleByteText(_ data: Data) -> String? {
        guard let cyrillic = String(data: data, encoding: .windowsCP1251) else { return String(data: data, encoding: .windowsCP1252) }
        let letters = cyrillic.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        let russian = letters.filter { (0x0400...0x04FF).contains($0.value) }.count
        return russian * 2 > letters.count ? cyrillic : (String(data: data, encoding: .windowsCP1252) ?? cyrillic)
    }
}

/// Разбор FB2: разделы с текстом — главы; заметки (<body name="notes">) и описание — не текст книги
nonisolated private final class FB2Reader: NSObject, XMLParserDelegate {
    struct Chapter {
        var title = ""
        var paragraphs: [String] = []
    }

    var chapters: [Chapter] = []
    var title = ""
    var author = ""
    var coverID: String?
    var binaries: [String: String] = [:]
    /// Из <description>: аннотация, серия (<sequence>), жанры, ключевые слова, издатель, год, ISBN
    var metadata: BookMetadata {
        var result = BookMetadata()
        result.summary = annotation.joined(separator: "\n\n")
        let series = titleSequence ?? publishSequence
        result.series = series?.name ?? ""
        result.seriesIndex = series.flatMap { BookMetadata.number(from: $0.number) }
        result.publisher = publisher
        result.published = year.isEmpty ? writtenDate : year
        result.isbn = BookMetadata.isbn(from: isbn) ?? BookMetadata.line(isbn)
        result.subjects = genres.compactMap { FB2Genres.names[$0.lowercased()] } + keywords.flatMap(BookMetadata.subjects(from:))
        return result.cleaned
    }

    private var annotation: [String] = []
    private var titleSequence: (name: String, number: String)?
    private var publishSequence: (name: String, number: String)?
    private var genres: [String] = []
    private var keywords: [String] = []
    private var publisher = "", year = "", isbn = "", writtenDate = ""

    private var path: [String] = []
    private var text = ""
    private var current: Chapter?
    private var inNotes = false
    private var firstName = "", lastName = ""
    private var binaryID: String?

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        let tag = name.lowercased()
        path.append(tag)
        switch tag {
        case "body":
            inNotes = attributes["name"] != nil
        case "section" where !inNotes:
            // Раздел внутри раздела — своя глава; текст до него остаётся в предыдущей
            finishChapter()
            current = Chapter()
        case "image" where path.contains("coverpage"):
            let href = attributes["l:href"] ?? attributes["xlink:href"] ?? attributes["href"] ?? ""
            coverID = href.hasPrefix("#") ? String(href.dropFirst()) : href
        case "binary":
            binaryID = attributes["id"]
        case "sequence" where path.contains("description"):
            // Серия: в <title-info> — авторская, в <publish-info> — серия издательства (берём, если авторской нет)
            guard let name = attributes["name"]?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { break }
            let sequence = (name: name, number: attributes["number"] ?? "")
            if path.contains("title-info") {
                if titleSequence == nil { titleSequence = sequence }
            } else if path.contains("publish-info"), publishSequence == nil {
                publishSequence = sequence
            }
        case "date" where path.contains("title-info"):
            // <date value="1865-01-01">1865</date>: год — из текста, иначе из value
            writtenDate = attributes["value"].map { String($0.prefix(4)) } ?? ""
        default:
            break
        }
        if Self.textTags.contains(tag) { text = "" }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let tag = name.lowercased()
        defer { path.removeLast() }
        let value = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        let inDescription = path.contains("description")
        switch tag {
        case "book-title" where inDescription && path.contains("title-info"):
            title = value
        case "first-name" where inDescription && path.contains("title-info") && path.contains("author"):
            firstName = value
        case "last-name" where inDescription && path.contains("title-info") && path.contains("author"):
            lastName = value
        case "author" where inDescription && path.contains("title-info") && author.isEmpty:
            author = [firstName, lastName].filter { !$0.isEmpty }.joined(separator: " ")
        case "binary":
            if let binaryID { binaries[binaryID] = text }
            binaryID = nil
        case "genre" where inDescription && path.contains("title-info"):
            if !value.isEmpty { genres.append(value) }
        case "keywords" where inDescription && path.contains("title-info"):
            if !value.isEmpty { keywords.append(value) }
        case "date" where inDescription && path.contains("title-info"):
            if !value.isEmpty { writtenDate = value }
        case "publisher" where inDescription && path.contains("publish-info"):
            publisher = value
        case "year" where inDescription && path.contains("publish-info"):
            year = value
        case "isbn" where inDescription && path.contains("publish-info"):
            isbn = value
        case "p", "v", "subtitle", "text-author":
            // Аннотация книги — в описании; остальной текст описания (история документа) книге не нужен
            if inDescription {
                if path.contains("annotation"), path.contains("title-info"), !value.isEmpty { annotation.append(value) }
                break
            }
            guard !inNotes, !value.isEmpty else { break }
            if current == nil { current = Chapter() }
            // Абзацы заголовка раздела — его название
            if path.contains("title") {
                let title = current?.title ?? ""
                current?.title = title.isEmpty ? value : title + ". " + value
            } else {
                current?.paragraphs.append(value)
            }
        case "section" where !inNotes:
            finishChapter()
        case "body":
            finishChapter()
            inNotes = false
        default:
            break
        }
        // <emphasis>, <strong> внутри абзаца — текст копится дальше до конца абзаца
        if Self.textTags.contains(tag) { text = "" }
    }

    private static let textTags: Set<String> = ["p", "v", "subtitle", "text-author", "book-title", "first-name", "last-name", "binary",
                                                "genre", "keywords", "date", "publisher", "year", "isbn"]

    private func finishChapter() {
        if let current, !current.paragraphs.isEmpty { chapters.append(current) }
        current = nil
    }
}

/// Жанры FB2 (коды из <genre>) — названиями; редкие коды не показываем
nonisolated enum FB2Genres {
    static let names: [String: String] = [
        "sf": "Фантастика", "sf_history": "Альтернативная история", "sf_action": "Боевая фантастика",
        "sf_epic": "Эпическая фантастика", "sf_heroic": "Героическая фантастика", "sf_detective": "Детективная фантастика",
        "sf_cyberpunk": "Киберпанк", "sf_space": "Космическая фантастика", "sf_social": "Социальная фантастика",
        "sf_horror": "Ужасы и мистика", "sf_humor": "Юмористическая фантастика", "sf_fantasy": "Фэнтези",
        "detective": "Детектив", "det_classic": "Классический детектив", "det_police": "Полицейский детектив",
        "det_action": "Боевик", "det_irony": "Иронический детектив", "det_history": "Исторический детектив",
        "det_espionage": "Шпионский детектив", "det_crime": "Криминальный детектив", "det_political": "Политический детектив",
        "det_maniac": "Маньяки", "det_hard": "Крутой детектив", "thriller": "Триллер",
        "prose_classic": "Классическая проза", "prose_history": "Историческая проза", "prose_contemporary": "Современная проза",
        "prose_counter": "Контркультура", "prose_rus_classic": "Русская классическая проза", "prose_su_classics": "Советская классическая проза",
        "love_contemporary": "Современные любовные романы", "love_history": "Исторические любовные романы",
        "love_detective": "Остросюжетные любовные романы", "love_short": "Короткие любовные романы",
        "adventure": "Приключения", "adv_western": "Вестерн", "adv_history": "Исторические приключения",
        "adv_indian": "Приключения про индейцев", "adv_maritime": "Морские приключения", "adv_geo": "Путешествия и география",
        "adv_animal": "Природа и животные",
        "children": "Детское", "child_tale": "Сказки", "child_verse": "Детские стихи", "child_prose": "Детская проза",
        "child_sf": "Детская фантастика", "child_det": "Детские остросюжетные", "child_adv": "Детские приключения",
        "child_education": "Детская образовательная литература",
        "poetry": "Поэзия", "dramaturgy": "Драматургия",
        "antique": "Старинная литература", "antique_ant": "Античная литература", "antique_european": "Европейская старинная литература",
        "antique_russian": "Древнерусская литература", "antique_east": "Древневосточная литература", "antique_myths": "Мифы, легенды, эпос",
        "science": "Научная литература", "sci_history": "История", "sci_psychology": "Психология", "sci_culture": "Культурология",
        "sci_religion": "Религиоведение", "sci_philosophy": "Философия", "sci_politics": "Политика", "sci_business": "Деловая литература",
        "sci_juris": "Юриспруденция", "sci_linguistic": "Языкознание", "sci_medicine": "Медицина", "sci_phys": "Физика",
        "sci_math": "Математика", "sci_chem": "Химия", "sci_biology": "Биология", "sci_tech": "Технические науки",
        "computers": "Компьютеры", "comp_programming": "Программирование",
        "reference": "Справочная литература", "ref_encyc": "Энциклопедии", "ref_dict": "Словари", "ref_guide": "Руководства",
        "nonfiction": "Документальная литература", "nonf_biography": "Биографии и мемуары", "nonf_publicism": "Публицистика",
        "nonf_criticism": "Критика",
        "religion": "Религия", "religion_esoterics": "Эзотерика", "religion_self": "Самосовершенствование",
        "humor": "Юмор", "humor_anecdote": "Анекдоты", "humor_prose": "Юмористическая проза", "humor_verse": "Юмористические стихи",
        "home": "Дом и семья", "home_cooking": "Кулинария", "home_pets": "Домашние животные", "home_health": "Здоровье",
        "home_garden": "Сад и огород", "home_sport": "Спорт",
    ]
}
