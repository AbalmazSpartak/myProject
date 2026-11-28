import Foundation
import PDFKit
import Vision
#if canImport(UIKit)
import UIKit
#endif

/// PDF → книга для читалки: текст по страницам собирается в абзацы, главы — из оглавления PDF (с вложенными пунктами),
/// а без него — по строкам «Глава …» или частями, как у .txt. Сканы без текстового слоя распознаются через Vision (OCR)
nonisolated enum PDFBook {
    enum Failure: Error {
        case locked, noText
    }

    /// Ход распознавания скана: сколько страниц готово и сколько всего (для строки прогресса)
    typealias Progress = @Sendable (_ page: Int, _ total: Int) -> Void

    static func parse(_ url: URL, progress: Progress? = nil) throws -> ParsedBook {
        let isAccessing = url.startAccessingSecurityScopedResource()
        defer { if isAccessing { url.stopAccessingSecurityScopedResource() } }
        guard let document = PDFDocument(url: url) else { throw BookParser.ParseError.unreadable }
        if document.isLocked { throw Failure.locked }

        let fileName = url.deletingPathExtension().lastPathComponent
        let title = (document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)
            .flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } ?? fileName
        let author = (document.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String) ?? ""

        var pageTexts = (0..<document.pageCount).map { document.page(at: $0)?.string ?? "" }
        // Скан без текстового слоя: страницы — картинки, текст распознаёт Vision на устройстве
        let isScan = !pageTexts.contains(where: { $0.contains(where: \.isLetter) })
        if isScan { pageTexts = recognizedPages(document, progress: progress) }
        guard pageTexts.contains(where: { $0.contains(where: \.isLetter) }) else { throw Failure.noText }
        // Колонтитул («Автор: «Название»» вверху каждой страницы) иначе вклеивается в середину фраз
        pageTexts = withoutRunningLines(pageTexts.map(lines)).map { $0.joined(separator: "\n") }

        let outline = document.outlineRoot.map { outlineItems($0, document: document) } ?? []
        var chapters = outlineChapters(outline, pageTexts: pageTexts)
        // Оглавления нет или оно кривое (вся книга — одна-две «главы»), а в тексте есть строки «Глава …» — делим по ним
        let all = paragraphs(from: pageTexts)
        let headings = all.filter(BookParser.isHeading).count
        if chapters.count < 2 || (headings >= 3 && headings > chapters.count * 2) {
            chapters = try BookParser.parseText(Data(all.joined(separator: "\n\n").utf8), title: title).chapters
        }
        chapters = BookCleanup.clean(chapters, title: title, author: author)
        guard !chapters.isEmpty else { throw Failure.noText }

        #if canImport(UIKit)
        let cover = document.page(at: 0)?.thumbnail(of: CGSize(width: 360, height: 520), for: .mediaBox).jpegData(compressionQuality: 0.8)
        #else
        let cover: Data? = nil
        #endif
        return ParsedBook(title: title, author: author, cover: cover, chapters: chapters, format: isScan ? "PDF (скан)" : "PDF")
    }

    /// Распознавание текста (OCR) у скана: каждая страница рисуется в картинку, Vision читает строки
    private static func recognizedPages(_ document: PDFDocument, progress: Progress?) -> [String] {
        let total = document.pageCount
        progress?(0, total)
        return (0..<total).map { index in
            let text = autoreleasepool { document.page(at: index).map(recognizedText) ?? "" }
            progress?(index + 1, total)
            return text
        }
    }

    private static func recognizedText(on page: PDFPage) -> String {
        let box = page.bounds(for: .mediaBox)
        guard box.width > 0, box.height > 0 else { return "" }
        // Длинная сторона ~2400 пикселей: мельче Vision хуже читает, крупнее — дольше без пользы
        let scale = 2400 / max(box.width, box.height)
        let width = Int(box.width * scale), height = Int(box.height * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return "" }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: context)
        guard let image = context.makeImage() else { return "" }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let wanted = ["en-US", "ru-RU"]
        if let supported = try? request.supportedRecognitionLanguages() {
            request.recognitionLanguages = wanted.filter(supported.contains)
        }
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return "" }
        let lines = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
        return lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// Пункт оглавления PDF: название, страница (с нуля) и вложенные пункты
    struct OutlineItem {
        var title: String
        var page: Int
        var children: [OutlineItem] = []
    }

    private static func outlineItems(_ node: PDFOutline, document: PDFDocument) -> [OutlineItem] {
        (0..<node.numberOfChildren).compactMap { index in
            guard let child = node.child(at: index), let page = child.destination?.page else { return nil }
            let title = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return OutlineItem(title: title, page: document.index(for: page), children: outlineItems(child, document: document))
        }
    }

    /// Начало главы: страница и строка на ней (строка с названием главы; nil — с начала страницы)
    struct ChapterStart: Equatable {
        var title: String
        var page: Int
        var line: Int?
    }

    /// Пункты оглавления → начала глав. Пункт с несколькими вложенными (папка «Скотный двор» → «Глава I…X») раскрывается:
    /// главы — вложенные пункты. Глава начинается со строки своего названия, если она есть на странице, — тогда
    /// конец прошлой главы на той же странице остаётся в прошлой. Несколько пунктов на одном месте — берётся самый вложенный
    static func chapterStarts(_ items: [OutlineItem], pageLines: [[String]]) -> [ChapterStart] {
        func flatten(_ items: [OutlineItem], depth: Int) -> [OutlineItem] {
            items.flatMap { item in
                item.children.count >= 2 && depth < 4 ? [item] + flatten(item.children, depth: depth + 1) : [item]
            }
        }
        let starts = flatten(items, depth: 0).compactMap { item -> ChapterStart? in
            guard pageLines.indices.contains(item.page) else { return nil }
            let line = titleKey(item.title).isEmpty ? nil : pageLines[item.page].firstIndex { titleKey($0) == titleKey(item.title) }
            return ChapterStart(title: item.title, page: item.page, line: line)
        }
        // Порядок по месту в книге; на одном месте (страница + строка) остаётся последний — самый вложенный пункт
        let sorted = starts.enumerated().sorted { a, b in
            (a.element.page, a.element.line ?? -1, a.offset) < (b.element.page, b.element.line ?? -1, b.offset)
        }.map(\.element)
        return sorted.enumerated().compactMap { index, start in
            guard index + 1 < sorted.count else { return start }
            let next = sorted[index + 1]
            return next.page == start.page && next.line == start.line ? nil : start
        }
    }

    /// Главы по оглавлению PDF: от места одной главы до места следующей
    static func outlineChapters(_ items: [OutlineItem], pageTexts: [String]) -> [BookChapter] {
        let pageLines = pageTexts.map(lines)
        let starts = chapterStarts(items, pageLines: pageLines)
        guard starts.count >= 2 else { return [] }
        var chapters: [BookChapter] = []
        var names: Set<String>?
        for (number, start) in starts.enumerated() {
            let next = number + 1 < starts.count ? starts[number + 1] : nil
            var pages: [String] = []
            for page in start.page...min(next?.page ?? pageLines.count - 1, pageLines.count - 1) {
                var lines = pageLines[page]
                if page == next?.page { lines = Array(lines.prefix(next?.line ?? 0)) }
                if page == start.page, let line = start.line { lines = Array(lines.dropFirst(line + 1)) }
                pages.append(lines.joined(separator: "\n"))
            }
            var body = paragraphs(from: pages)
            // Строки с названием не нашлось — первый абзац-повтор названия убираем
            if start.line == nil, body.first.map({ dropsAsTitle($0, title: start.title) }) == true { body.removeFirst() }
            guard body.contains(where: { $0.contains(where: \.isLetter) }) else { continue }
            var title = start.title.isEmpty ? "Глава \(chapters.count + 1)" : start.title
            if let first = body.first, BookParser.subtitle(first) != nil,
               let subtitle = BookParser.subtitle(first, names: names ?? { names = BookParser.properNames(paragraphs(from: pageTexts)); return names! }()) {
                title += ". " + subtitle
                body.removeFirst()
            }
            chapters.append(BookChapter(title: title, paragraphs: body))
        }
        return chapters
    }

    private static func lines(_ page: String) -> [String] {
        page.components(separatedBy: .newlines)
    }

    /// Колонтитулы: строка, которая стоит первой (или последней) хотя бы на трети страниц, убирается со всех.
    /// Номер страницы в ней не мешает: «12 Скотный двор» и «13 Скотный двор» — одна строка
    static func withoutRunningLines(_ pages: [[String]]) -> [[String]] {
        guard pages.count >= 4 else { return pages }
        func key(_ line: String) -> String { line.lowercased().filter(\.isLetter) }
        func trimmed(_ lines: [String]) -> [String] {
            let first = lines.firstIndex { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? lines.count
            let last = lines.lastIndex { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? -1
            return first <= last ? Array(lines[first...last]) : []
        }
        var result = pages.map(trimmed)
        let needed = max(3, pages.count / 3)
        for edge in [true, false] {
            let keys = result.compactMap { edge ? $0.first : $0.last }.map(key).filter { $0.count >= 3 }
            let counts = Dictionary(keys.map { ($0, 1) }, uniquingKeysWith: +)
            let running = Set(counts.filter { $0.value >= needed }.keys)
            guard !running.isEmpty else { continue }
            result = result.map { lines in
                guard let line = edge ? lines.first : lines.last, line.count <= 120, running.contains(key(line)) else { return lines }
                return edge ? Array(lines.dropFirst()) : Array(lines.dropLast())
            }
        }
        return result
    }

    private static func titleKey(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Строки страниц → абзацы: перенос по слогам склеивается, строки одного абзаца — в одну, номера страниц отбрасываются.
    /// Абзац кончается там, где строка закончила предложение и короче обычной
    static func paragraphs(from pageTexts: [String]) -> [String] {
        let rawLines = pageTexts.flatMap { $0.components(separatedBy: .newlines) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
        // Обычная длина строки считается без «колонок одной строкой», иначе короткие строки примут за заголовки
        let lengths = rawLines.map(\.count).filter { $0 > 0 && $0 <= longLine }.sorted()
        let usual = lengths.isEmpty ? 80 : lengths[min(lengths.count - 1, Int(Double(lengths.count) * 0.9))]
        let lines = rawLines.flatMap(splitLongLine)
        var result: [String] = []
        var current = ""
        func flush() {
            let text = current.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            if !text.isEmpty { result.append(text) }
            current = ""
        }
        for line in lines {
            if line.isEmpty { flush(); continue }
            // Номер страницы одной строкой
            if line.count <= 4, line.allSatisfy(\.isNumber) { continue }
            // Короткая строка «Глава VII» / «Chapter 3» — всегда отдельный абзац, даже если прошлая строка не кончила абзац
            if BookParser.isHeading(line), line.count < Int(Double(usual) * 0.5), !endsSentence(line) || line.count < 15 {
                flush()
                current = line
                flush()
                continue
            }
            if current.hasSuffix("-"), !current.hasSuffix(" -") {
                current.removeLast()
                current += line
            } else {
                current += current.isEmpty ? line : " " + line
            }
            // Короткая строка без точки в начале абзаца — заголовок («Chapter One»): отдельным абзацем
            if current == line, line.count < Int(Double(usual) * 0.5), !endsSentence(line), !line.hasSuffix(",") { flush(); continue }
            if endsSentence(line), line.count < Int(Double(usual) * 0.8) { flush() }
        }
        flush()
        return result
    }

    private static let longLine = 600

    private static func dropsAsTitle(_ paragraph: String, title: String) -> Bool {
        let a = titleKey(paragraph)
        return !a.isEmpty && a == titleKey(title)
    }

    /// Колонки некоторых PDF приходят одной очень длинной строкой без переводов строки:
    /// режем её по предложениям на куски примерно по 450 знаков, между кусками — граница абзаца
    private static func splitLongLine(_ line: String) -> [String] {
        guard line.count > longLine else { return [line] }
        let sentences = line.replacingOccurrences(of: "(?<=[.!?…])\\s+(?=[\"“A-ZА-ЯЁ])", with: "\n", options: .regularExpression)
            .components(separatedBy: "\n")
        var chunks: [String] = []
        var current = ""
        for sentence in sentences {
            if !current.isEmpty, current.count + sentence.count > 450 {
                chunks.append(current)
                current = ""
            }
            current += current.isEmpty ? sentence : " " + sentence
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks.flatMap { [$0, ""] }
    }

    private static func endsSentence(_ line: String) -> Bool {
        guard let last = line.last else { return false }
        return ".!?…”\"’)".contains(last)
    }
}
