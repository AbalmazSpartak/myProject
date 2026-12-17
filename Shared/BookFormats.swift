import Foundation

// HTML и Markdown одним файлом: главы — по заголовкам, текст — как у EPUB и TXT

nonisolated extension BookParser {
    /// HTML одним файлом (книги Project Gutenberg, lib.ru, сохранённые страницы): главы — по <h1>–<h3>, название — <title>
    static func parseHTML(_ data: Data, fallbackTitle: String) throws -> ParsedBook {
        let html = htmlString(data)
        guard html.contains("<") else { throw ParseError.unreadable }
        var title = EPUBDocument.firstMatch("<title[^>]*>([\\s\\S]*?)</title>", in: html)
            .map { HTMLText.plain($0).replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) } ?? ""
        var author = EPUBDocument.allMatches("<meta\\b[^>]*name\\s*=\\s*[\"'](?:author|dc\\.creator)[\"'][^>]*>", in: html).first
            .flatMap { EPUBDocument.attribute("content", in: $0) }
            .map { HTMLText.decoded($0).trimmingCharacters(in: .whitespaces) } ?? ""
        // «The Project Gutenberg eBook of Alice's Adventures in Wonderland, by Lewis Carroll» → название и автор
        if let range = title.range(of: "^The Project Gutenberg e?Book of ", options: [.regularExpression, .caseInsensitive]) {
            title.removeSubrange(range)
            if let by = title.range(of: ", by ", options: [.caseInsensitive, .backwards]) {
                if author.isEmpty { author = String(title[by.upperBound...]) }
                title = String(title[..<by.lowerBound])
            }
        }
        if title.isEmpty { title = fallbackTitle }
        let chapters = splitByHeadings(htmlChapters(HTMLText.sections(html), untitledFirst: "Вступление"))
        guard !chapters.isEmpty else { throw ParseError.empty }
        return ParsedBook(title: title, author: author, cover: nil, chapters: chapters, format: "HTML")
    }

    /// Текст HTML в его кодировке: UTF-8, а если в <meta charset> указана старая (windows-1251, KOI8-R у lib.ru) — она
    static func htmlString(_ data: Data) -> String {
        let head = String(decoding: data.prefix(4096), as: UTF8.self).lowercased()
        if let charset = EPUBDocument.firstMatch("charset\\s*=\\s*[\"']?([\\w-]+)", in: head) {
            let encoding: String.Encoding? = switch charset {
            case "windows-1251", "cp1251": .windowsCP1251
            case "windows-1252", "cp1252": .windowsCP1252
            case "iso-8859-1", "latin1": .isoLatin1
            case "koi8-r", "koi8-u": String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.KOI8_R.rawValue)))
            default: nil
            }
            if let encoding, let text = String(data: data, encoding: encoding) { return text }
        }
        return String(data: data, encoding: .utf8) ?? singleByteText(data) ?? String(decoding: data, as: UTF8.self)
    }

    /// Markdown: главы — по заголовкам «#»/«##» (уровень, который повторяется), разметка (**, _, ссылки, картинки) убирается.
    /// Название — из шапки YAML (title:) или единственного «# …» над главами «## …», иначе имя файла
    static func parseMarkdown(_ data: Data, fallbackTitle: String) throws -> ParsedBook {
        guard let text = String(data: data, encoding: .utf8) ?? singleByteText(data) else { throw ParseError.unreadable }
        var document = MarkdownText.blocks(text)
        var title = document.title ?? ""
        let author = document.author ?? ""
        let levels = document.blocks.compactMap(\.headingLevel)
        let counts = Dictionary(levels.map { ($0, 1) }, uniquingKeysWith: +)
        // Глава — самый крупный заголовок, который встречается хотя бы дважды; единственный крупнее — название книги
        let chapterLevel = (1...6).first { (counts[$0] ?? 0) >= 2 }
        if let chapterLevel, title.isEmpty,
           let top = document.blocks.firstIndex(where: { ($0.headingLevel ?? 7) < chapterLevel }),
           counts[document.blocks[top].headingLevel ?? 0] == 1 {
            title = document.blocks[top].text
            document.blocks.remove(at: top)
        }
        if title.isEmpty { title = fallbackTitle }

        var chapters: [BookChapter] = []
        var current = BookChapter(title: "", paragraphs: [])
        for block in document.blocks {
            if let chapterLevel, block.headingLevel == chapterLevel {
                if !current.paragraphs.isEmpty || !current.title.isEmpty { chapters.append(current) }
                current = BookChapter(title: block.text, paragraphs: [])
            } else if chapterLevel == nil, current.paragraphs.count >= partSize {
                chapters.append(current)
                current = BookChapter(title: "", paragraphs: [block.text])
            } else {
                current.paragraphs.append(block.text)
            }
        }
        chapters.append(current)
        chapters = chapters.filter { !$0.paragraphs.isEmpty }
        for index in chapters.indices where chapters[index].title.isEmpty {
            chapters[index].title = chapterLevel == nil ? "Часть \(index + 1)" : "Вступление"
        }
        guard !chapters.isEmpty else { throw ParseError.empty }
        return ParsedBook(title: title, author: author, cover: nil, chapters: chapters, format: "MD")
    }
}

nonisolated extension HTMLText {
    /// HTML одним файлом → куски-главы: делим перед заголовками того уровня, что повторяется
    /// (сначала ищем уровень с тремя и больше заголовками, потом — с двумя). Нет повторов — один кусок
    static func sections(_ html: String) -> [String] {
        let body = html.range(of: "<body\\b", options: [.regularExpression, .caseInsensitive]).map { String(html[$0.lowerBound...]) } ?? html
        let starts = (1...3).map { level -> [String.Index] in
            guard let regex = try? NSRegularExpression(pattern: "<h\(level)\\b", options: .caseInsensitive) else { return [] }
            return regex.matches(in: body, range: NSRange(body.startIndex..., in: body)).compactMap { Range($0.range, in: body)?.lowerBound }
        }
        guard let cuts = starts.first(where: { $0.count >= 3 }) ?? starts.first(where: { $0.count >= 2 }) else { return [body] }
        var pieces: [String] = []
        var from = body.startIndex
        for cut in cuts {
            pieces.append(String(body[from..<cut]))
            from = cut
        }
        pieces.append(String(body[from...]))
        return pieces
    }
}

/// Markdown → абзацы: заголовок, абзац, пункт списка, цитата — отдельные блоки; разметка внутри строки убирается
nonisolated enum MarkdownText {
    struct Block {
        var text: String
        /// Уровень заголовка «#» (1–6); nil — обычный абзац
        var headingLevel: Int?
    }

    struct Document {
        var title: String?
        var author: String?
        var blocks: [Block]
    }

    private static let heading = try! NSRegularExpression(pattern: "^ {0,3}(#{1,6})\\s+(.*?)\\s*#*\\s*$")
    private static let listItem = try! NSRegularExpression(pattern: "^\\s*(?:[-*+]|\\d{1,3}[.)])\\s+")
    private static let rule = try! NSRegularExpression(pattern: "^ {0,3}([-*_])(?:\\s*\\1){2,}\\s*$")

    static func blocks(_ source: String) -> Document {
        var lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var title: String?
        var author: String?
        // Шапка YAML: --- … --- в самом начале
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            for line in lines[1..<end] {
                let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 2 else { continue }
                let value = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                switch parts[0].lowercased() {
                case "title": title = value
                case "author": author = value
                default: break
                }
            }
            lines.removeSubrange(0...end)
        }

        var blocks: [Block] = []
        var paragraph: [String] = []
        var inCode = false
        func flush() {
            let text = inline(paragraph.joined(separator: " "))
            if text.contains(where: { $0.isLetter || $0.isNumber }) { blocks.append(Block(text: text)) }
            paragraph = []
        }
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flush()
                inCode.toggle()
                continue
            }
            if inCode {
                // Код — строка за строкой, без разбора разметки
                if !trimmed.isEmpty { blocks.append(Block(text: trimmed)) }
                continue
            }
            let range = NSRange(line.startIndex..., in: line)
            if trimmed.isEmpty || matches(rule, line) || trimmed.range(of: "^\\[[^\\]]+\\]:\\s", options: .regularExpression) != nil {
                flush()
            } else if let match = heading.firstMatch(in: line, range: range),
                      let marks = Range(match.range(at: 1), in: line), let text = Range(match.range(at: 2), in: line) {
                flush()
                let value = inline(String(line[text]))
                if !value.isEmpty { blocks.append(Block(text: value, headingLevel: line[marks].count)) }
            } else if let match = listItem.firstMatch(in: line, range: range), let marker = Range(match.range, in: line) {
                // Каждый пункт списка — свой абзац
                flush()
                paragraph = [String(line[marker.upperBound...])]
            } else if trimmed.hasPrefix(">") {
                let quote = trimmed.drop(while: { $0 == ">" || $0 == " " })
                if quote.isEmpty { flush() } else { paragraph.append(String(quote)) }
            } else {
                paragraph.append(trimmed)
            }
        }
        flush()
        return Document(title: title.map(inline), author: author.map(inline), blocks: blocks)
    }

    /// Разметка внутри строки: картинки — прочь, ссылки — их текст, **жирный**, _курсив_, `код`, ~~зачёркнутый~~ — просто текст
    static func inline(_ text: String) -> String {
        var result = text
        let rules: [(String, String)] = [
            ("!\\[[^\\]]*\\]\\([^)]*\\)", ""),
            ("\\[([^\\]]+)\\]\\([^)]*\\)", "$1"),
            ("\\[([^\\]]+)\\]\\[[^\\]]*\\]", "$1"),
            ("`([^`]+)`", "$1"),
            ("(\\*\\*|__)(.+?)\\1", "$2"),
            ("~~(.+?)~~", "$1"),
            ("(?<![\\p{L}\\d\\\\])([*_])(?=\\S)(.+?)(?<=\\S)\\1(?![\\p{L}\\d])", "$2"),
            ("<[^>]+>", ""),
            ("\\\\([\\\\`*_{}\\[\\]()#+\\-.!>])", "$1"),
        ]
        for (pattern, template) in rules {
            result = result.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return HTMLText.decoded(result).replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func matches(_ regex: NSRegularExpression, _ line: String) -> Bool {
        regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
    }
}
