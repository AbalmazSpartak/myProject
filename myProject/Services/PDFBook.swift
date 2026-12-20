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

        let (title, author, cover) = details(document, url: url)

        var pageTexts = (0..<document.pageCount).map { document.page(at: $0)?.string ?? "" }
        // Скан без текстового слоя: страницы — картинки, текст распознаёт Vision на устройстве; схемы и таблицы — картинками
        let isScan = !pageTexts.contains(where: { $0.contains(where: \.isLetter) })
        var figures: URL?
        if isScan { (pageTexts, figures) = scannedPages(document, progress: progress) }
        let outline = document.outlineRoot.map { outlineItems($0, document: document) } ?? []
        let chapters = try bookChapters(pageTexts: pageTexts, outline: outline, pageCount: document.pageCount, title: title, author: author)
        return ParsedBook(title: title, author: author, cover: cover, chapters: chapters, format: isScan ? "PDF (скан)" : "PDF",
                          figures: figures)
    }

    /// Название (из PDF, а нет — имя файла), автор и обложка — первая страница
    static func details(_ document: PDFDocument, url: URL) -> (title: String, author: String, cover: Data?) {
        let fileName = url.deletingPathExtension().lastPathComponent
        let title = (document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)
            .flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } ?? fileName
        let author = (document.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String) ?? ""
        #if canImport(UIKit)
        let cover = document.page(at: 0)?.thumbnail(of: CGSize(width: 360, height: 520), for: .mediaBox).jpegData(compressionQuality: 0.8)
        #else
        let cover: Data? = nil
        #endif
        return (title, author, cover)
    }

    /// Текст страниц → главы: колонтитулы долой, главы — по оглавлению PDF, а без него (или с бесполезным) — по строкам «Глава …»
    static func bookChapters(pageTexts: [String], outline: [OutlineItem], pageCount: Int, title: String, author: String) throws -> [BookChapter] {
        guard pageTexts.contains(where: { $0.contains(where: \.isLetter) }) else { throw Failure.noText }
        // Колонтитул («Автор: «Название»» вверху каждой страницы) иначе вклеивается в середину фраз;
        // строки «Глава …» в оглавлении — не начала глав; крупное название под «ГЛАВА 3» — одной строкой
        let pageTexts = withoutRunningLines(pageTexts.map(lines)).map(withoutContentsHeadings).map(withJoinedTitles)
            .map { $0.joined(separator: "\n") }

        var chapters = outlineChapters(usefulOutline(outline, pageCount: pageCount), pageTexts: pageTexts)
        // Оглавления нет или оно кривое (вся книга — одна-две «главы»), а в тексте есть строки «Глава …» — делим по ним
        let all = paragraphs(from: pageTexts)
        let headings = all.filter(BookParser.isHeading).count
        if chapters.count < 2 || (headings >= 3 && headings > chapters.count * 2) {
            chapters = try BookParser.parseText(Data(all.joined(separator: "\n\n").utf8), title: title).chapters
        }
        chapters = withMarkedHeadings(chapters)
        // Знак оглавления снимается после чистки: иначе строки «Глава 1», «Глава 2»… из оглавления она примет за начала глав
        chapters = withSectionsInChapters(withoutRepeatedChapters(BookCleanup.clean(chapters, title: title, author: author)))
            .map(withTitleFromFirstParagraph).map(withoutContentsMarks)
        guard !chapters.isEmpty else { throw Failure.noText }
        return chapters
    }

    /// Невидимый знак перед «Глава …» в оглавлении: строка остаётся как была, но не начинает новую главу
    static let contentsMark = "\u{2060}"

    /// Страница оглавления — три и больше строк «Глава …» или много строк с номером страницы в конце («…… 23»)
    static func isContentsPage(_ lines: [String]) -> Bool {
        let headings = lines.filter { BookParser.isHeading($0.trimmingCharacters(in: .whitespaces)) }.count
        let numbered = lines.filter { $0.range(of: "\\S\\s*[.…·]*\\s+\\d{1,3}$", options: .regularExpression) != nil }.count
        return headings >= 3 || (numbered >= 6 && numbered * 5 >= lines.count * 2)
    }

    static func withoutContentsHeadings(_ lines: [String]) -> [String] {
        guard isContentsPage(lines) else { return lines }
        return lines.map { BookParser.isHeading($0.trimmingCharacters(in: .whitespaces)) ? contentsMark + $0 : $0 }
    }

    /// Невидимый знак перед «ПРИЛОЖЕНИЕ» / «Предметный указатель» вверху страницы: с такой строки начинается новая глава
    static let headingMark = "\u{2063}"

    /// Строка «ГЛАВА 3» / «Часть вторая» без названия; nil — не такая
    private static func isBareHeading(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces)
            .range(of: "^(глава|часть|chapter|part|book|книга)\\s+[\\p{L}\\d]+\\.?$", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// «ПРИЛОЖЕНИЕ», «Приложение 2», «Appendix B» — раздел в конце книги, название обычно ниже
    static func isAppendix(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces)
            .range(of: "^(приложение|appendix)(\\s+[\\p{L}\\d]{1,3})?\\.?$", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// «Предметный указатель», «Index»
    static func isIndexHeading(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces)
            .range(of: "^((предметный|алфавитный|именной)\\s+)?указатель$|^index$", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Крупное название главы на скане распознаётся по строке на слово («Почему / стоит ценить / СТОИМОСТЬ?»):
    /// короткие строки сразу после «ГЛАВА 1» до первой длинной — одно название, отдельным абзацем
    static func withJoinedTitles(_ lines: [String]) -> [String] {
        var lines = lines
        // Пустые строки (большой промежуток на странице) — не в счёт
        func filled() -> [Int] { lines.indices.filter { !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty } }
        // «Предметный» / «указатель» двумя строками — одна строка
        let first = filled()
        if let at = first.prefix(4).firstIndex(where: {
            lines[$0].trimmingCharacters(in: .whitespaces).range(of: "^(предметный|алфавитный|именной)$", options: [.regularExpression, .caseInsensitive]) != nil
        }), at + 1 < first.count, lines[first[at + 1]].trimmingCharacters(in: .whitespaces).lowercased() == "указатель" {
            let index = first[at], next = first[at + 1]
            lines[index] = lines[index].trimmingCharacters(in: .whitespaces) + " " + lines[next].trimmingCharacters(in: .whitespaces)
            lines.removeSubrange((index + 1)...next)
        }
        guard let heading = filled().prefix(4).first(where: { isBareHeading(lines[$0]) || isAppendix(lines[$0]) || isIndexHeading(lines[$0]) })
        else { return lines }
        let isIndex = isIndexHeading(lines[heading])
        if isIndex || isAppendix(lines[heading]) {
            lines[heading] = headingMark + lines[heading].trimmingCharacters(in: .whitespaces)
        }
        guard !isIndex else { return lines }
        var index = heading + 1, end = heading + 1, title: [String] = []
        while index < lines.count, title.count < 6, PDFFigures.figureLine(lines[index]) == nil {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            index += 1
            if line.isEmpty { continue }
            guard line.count <= 30, !line.hasSuffix(".") || line.count <= 3, !line.hasPrefix(contentsMark),
                  line.range(of: "^(оглавление|содержание)", options: [.regularExpression, .caseInsensitive]) == nil else { break }
            title.append(line)
            end = index
        }
        guard !title.isEmpty else { return lines }
        return Array(lines[...heading]) + ["", title.joined(separator: " "), ""] + Array(lines[end...])
    }

    /// Глава «ГЛАВА 1», а первый абзац — её название («Почему стоит ценить СТОИМОСТЬ?») → «Глава 1. Почему стоит ценить стоимость?»
    static func withTitleFromFirstParagraph(_ chapter: BookChapter) -> BookChapter {
        if isIndexHeading(chapter.title) { return BookChapter(title: sentenceCase(chapter.title), paragraphs: chapter.paragraphs) }
        guard isBareHeading(chapter.title) || isAppendix(chapter.title) else {
            return BookParser.isHeading(chapter.title) ? BookChapter(title: sentenceCase(chapter.title), paragraphs: chapter.paragraphs) : chapter
        }
        guard let first = chapter.paragraphs.first, !BookFigure.isFigure(first),
              first.count <= 90, first.contains(where: \.isLetter), !first.hasSuffix("."), chapter.paragraphs.count > 1 else {
            return BookChapter(title: sentenceCase(chapter.title), paragraphs: chapter.paragraphs)
        }
        let heading = sentenceCase(chapter.title.trimmingCharacters(in: CharacterSet(charactersIn: ". ")))
        return BookChapter(title: heading + ". " + sentenceCase(first), paragraphs: Array(chapter.paragraphs.dropFirst()))
    }

    /// Строка со знаком headingMark начинает новую главу (если она не первая в главе); знак headingMark — долой
    /// (contentsMark остаётся до конца разбора — его снимает withoutContentsMarks)
    static func withMarkedHeadings(_ chapters: [BookChapter]) -> [BookChapter] {
        func unmarked(_ text: String) -> String {
            text.replacingOccurrences(of: headingMark, with: "")
        }
        return chapters.flatMap { chapter -> [BookChapter] in
            // «ЧАСТЬ ПЕРВАЯ. Стоимость компании. Оглавление первой части. Глава 1» (заглавные строки после «Часть …» склеились
            // в название) — оглавление из названия обратно в текст
            var title = chapter.title, head: [String] = []
            if let cut = [title.range(of: "\\.\\s+(оглавление|содержание)", options: [.regularExpression, .caseInsensitive]),
                          title.range(of: "\\.\\s+" + contentsMark, options: .regularExpression)].compactMap({ $0 }).min(by: { $0.lowerBound < $1.lowerBound }) {
                head = title[title.index(after: cut.lowerBound)...].components(separatedBy: ". ")
                    .map { unmarked($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                title = String(title[..<cut.lowerBound])
            }
            var result = [BookChapter(title: unmarked(title).replacingOccurrences(of: contentsMark, with: ""), paragraphs: head)]
            for paragraph in chapter.paragraphs {
                if paragraph.hasPrefix(headingMark), !result[result.count - 1].paragraphs.isEmpty {
                    result.append(BookChapter(title: unmarked(paragraph), paragraphs: []))
                } else {
                    result[result.count - 1].paragraphs.append(unmarked(paragraph))
                }
            }
            return result.filter { !$0.paragraphs.isEmpty }
        }
    }

    static func withoutContentsMarks(_ chapter: BookChapter) -> BookChapter {
        func unmarked(_ text: String) -> String { text.replacingOccurrences(of: contentsMark, with: "") }
        return BookChapter(title: unmarked(chapter.title), paragraphs: chapter.paragraphs.map(unmarked))
    }

    /// «ЧАСТЬ 1: ОБЩАЯ ХАРАКТЕРИСТИКА» посреди главы (разделы большого примера) — не часть книги. Настоящая часть
    /// стоит перед главой: страница с названием (и оглавлением части), следом — «Глава …». У раздела — свой текст,
    /// и следом не глава. Такой раздел уходит в прошлую главу, его название — абзацем, как у других заголовков внутри главы.
    /// Книги без «Глав» (только «Часть первая», «Часть вторая») и части перед главами не трогает
    static func withSectionsInChapters(_ chapters: [BookChapter]) -> [BookChapter] {
        func starts(_ title: String, _ words: String) -> Bool {
            title.trimmingCharacters(in: .whitespaces).range(of: "^(" + words + ")\\b", options: [.regularExpression, .caseInsensitive]) != nil
        }
        var result: [BookChapter] = []
        for (index, chapter) in chapters.enumerated() {
            let nextIsChapter = index + 1 < chapters.count && starts(chapters[index + 1].title, "глава|chapter")
            // Страница части — название и оглавление части (короткие строки); обычного текста (длинных абзацев) почти нет
            let text = chapter.paragraphs.filter { $0.count >= 120 && !$0.hasPrefix(contentsMark) }.count
            let isPartTitle = text <= 5 && nextIsChapter
            if starts(chapter.title, "часть|part"), !isPartTitle, let last = result.last, starts(last.title, "глава|chapter") {
                result[result.count - 1].paragraphs += [chapter.title] + chapter.paragraphs
            } else {
                result.append(chapter)
            }
        }
        return result
    }

    /// «Глава 21» встречается дважды, и первая стоит не по порядку (до неё нет «Главы 20», после — нет «Главы 22»):
    /// это строка оглавления, которую не узнали, — она уходит в прошлую главу. Книги, где главы считаются заново
    /// в каждой части, не трогает: там у повторной главы соседи по порядку
    static func withoutRepeatedChapters(_ chapters: [BookChapter]) -> [BookChapter] {
        func number(_ title: String) -> Int? {
            guard let range = title.range(of: "^(глава|chapter)\\s+\\d{1,3}\\b", options: [.regularExpression, .caseInsensitive]) else { return nil }
            return Int(title[range].filter(\.isNumber))
        }
        let numbers = chapters.map { number($0.title) }
        var result: [BookChapter] = []
        for (index, chapter) in chapters.enumerated() {
            if let current = numbers[index], !result.isEmpty, numbers[(index + 1)...].contains(current),
               numbers[..<index].compactMap({ $0 }).last != current - 1, numbers[(index + 1)...].compactMap({ $0 }).first != current + 1 {
                result[result.count - 1].paragraphs += [chapter.title] + chapter.paragraphs
            } else {
                result.append(chapter)
            }
        }
        return result
    }

    /// ЗАГЛАВНЫЕ слова в названии — строчными (кроме сокращений из трёх букв вроде «США», «НДС»; предлоги «В», «НА», «ДЛЯ» —
    /// строчными), первая буква названия — заглавная
    static func sentenceCase(_ text: String) -> String {
        let small: Set<String> = ["для", "при", "без", "над", "под", "про", "что", "как", "или", "его", "the", "and", "for", "with"]
        let words = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        let lowered = words.map { word -> String in
            let letters = word.filter(\.isLetter)
            guard letters == letters.uppercased(), letters != letters.lowercased(),
                  letters.count != 3 || small.contains(letters.lowercased()),
                  !letters.allSatisfy({ "IVXLCDM".contains($0) }) else { return word }
            return word.lowercased()
        }
        var result = lowered.joined(separator: " ")
        if let first = result.firstIndex(where: \.isLetter) {
            result.replaceSubrange(first...first, with: String(result[first]).uppercased())
        }
        return result
    }

    /// Распознавание текста (OCR) у скана: каждая страница рисуется в картинку, Vision читает строки;
    /// схемы, графики и таблицы вырезаются картинками (PDFFigures) — папка с ними для ParsedBook.figures
    private static func scannedPages(_ document: PDFDocument, progress: Progress?) -> (texts: [String], figures: URL?) {
        let total = document.pageCount
        progress?(0, total)
        let writer = PDFFigureWriter()
        // Язык книги — по первым страницам с текстом: русская книга дальше распознаётся с русским первым
        var languages = scanLanguages, letters = (cyrillic: 0, latin: 0), decided = false
        let texts = (0..<total).map { index in
            let text = autoreleasepool { () -> String in
                guard let page = document.page(at: index), let scan = scanned(page, languages: languages) else { return "" }
                if !decided {
                    letters = scan.lines.reduce(into: letters) { counts, line in
                        let found = alphabets(line.text)
                        counts.cyrillic += found.cyrillic
                        counts.latin += found.latin
                    }
                    if letters.cyrillic + letters.latin >= 800 {
                        decided = true
                        if letters.cyrillic > letters.latin { languages = ["ru-RU", "en-US"] }
                    }
                }
                return scanText(image: scan.image, lines: scan.lines, writer: writer)
            }
            progress?(index + 1, total)
            return text
        }
        return (PDFDropCap.withSpacedDropCaps(texts), writer?.finish())
    }

    /// Языки распознавания сканов, пока язык книги не ясен: английский первым (в спорных местах — его буквы)
    static let scanLanguages = ["en-US", "ru-RU"]

    /// Сколько в строке букв кириллицы и латиницы
    static func alphabets(_ text: String) -> (cyrillic: Int, latin: Int) {
        text.unicodeScalars.reduce(into: (cyrillic: 0, latin: 0)) { counts, scalar in
            if (0x400...0x4FF).contains(scalar.value) { counts.cyrillic += 1 }
            else if ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) { counts.latin += 1 }
        }
    }

    /// Текст страницы скана: строки сверху вниз, а на месте схемы или таблицы — строка-картинка (если её удалось сохранить)
    static func scanText(image: CGImage, lines: [PDFFigures.Line], writer: PDFFigureWriter?) -> String {
        let lines = lines.map { PDFFigures.Line(text: fixedHeading($0.text), box: $0.box) }
        // Оглавление — пунктами, без картинок (ряды точек похожи на линейки таблицы)
        if isContentsLayout(lines) { return contentsText(lines) }
        guard let writer, let ink = PDFFigures.InkGrid(image: image) else {
            return PDFFigures.pageText(lines: lines, regions: [], ids: [])
        }
        let regions = PDFFigures.regions(lines: lines, ink: ink)
        let ids = regions.map { region in
            PDFFigures.crop(image, box: region.box).flatMap { writer.add($0.image, mono: $0.mono) }
        }
        return PDFFigures.pageText(lines: lines, regions: regions, ids: ids)
    }

    /// Частые ошибки распознавания в заголовке главы: «ТЛАВА 1» (Т вместо Г), «ІАВА 1» (ГЛ прочитано одной буквой),
    /// «ГЛАВА З» (буква З вместо тройки)
    static func fixedHeading(_ line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count <= 14,
              let match = trimmed.range(of: "^(?:[ГТT]\\s?[ЛL]|[ІIЛ1Г])\\s?[АA]\\s?[ВB]\\s?[АA]\\s+[0-9ЗOО]{1,3}$", options: .regularExpression),
              match == trimmed.startIndex..<trimmed.endIndex else { return line }
        let number = trimmed.split(separator: " ").last.map { String($0) } ?? ""
        let digits = number.replacingOccurrences(of: "З", with: "3").replacingOccurrences(of: "O", with: "0")
            .replacingOccurrences(of: "О", with: "0")
        return "ГЛАВА " + digits
    }

    /// Картинка страницы (длинная сторона ~2400 пикселей: мельче Vision хуже читает, крупнее — дольше без пользы) и её строки;
    /// languages — языки распознавания, первый важнее. Страница с буквицей распознаётся второй раз (см. PDFDropCap)
    static func scanned(_ page: PDFPage, languages: [String] = scanLanguages) -> (image: CGImage, lines: [PDFFigures.Line])? {
        let box = page.bounds(for: .mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let scale = 2400 / max(box.width, box.height)
        let width = Int(box.width * scale), height = Int(box.height * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: context)
        guard let image = context.makeImage() else { return nil }
        let lines = recognized(image, languages: languages)
        let fixed = PDFDropCap.fixed(image: image, lines: lines) { recognized($0, languages: languages) }
        return (image, fixed ?? lines)
    }

    /// Строки картинки (Vision, точно). Если с выбранным порядком языков распознать не вышло (ошибка Vision) —
    /// ещё раз с обычным порядком
    static func recognized(_ image: CGImage, languages: [String]) -> [PDFFigures.Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        if let supported = try? request.supportedRecognitionLanguages() {
            request.recognitionLanguages = languages.filter(supported.contains)
        }
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else {
            return languages == scanLanguages ? [] : recognized(image, languages: scanLanguages)
        }
        return (request.results ?? []).compactMap { observation -> PDFFigures.Line? in
            observation.topCandidates(1).first.map { PDFFigures.Line(text: $0.string, box: observation.boundingBox) }
        }
    }

    /// Закладки PDF, которые не оглавление: имена файлов страниц («002.bmp» — так их оставляют программы сканирования),
    /// голые номера и «Страница 5». И закладка на каждой странице с одинаковым видом («Scan 0001», «Scan 0002»…) — тоже не оглавление
    static func usefulOutline(_ items: [OutlineItem], pageCount: Int) -> [OutlineItem] {
        func isJunk(_ title: String) -> Bool {
            let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { return true }
            if text.range(of: "^[^/\\\\]{0,80}\\.(bmp|jpe?g|png|gif|tiff?|jp2|djvu?|pdf|webp)$", options: [.regularExpression, .caseInsensitive]) != nil { return true }
            return text.range(of: "^((стр|страница|page|p|pg|с)\\.?\\s*)?\\d{1,4}$", options: [.regularExpression, .caseInsensitive]) != nil
        }
        func cleaned(_ items: [OutlineItem]) -> [OutlineItem] {
            items.flatMap { item -> [OutlineItem] in
                var item = item
                item.children = cleaned(item.children)
                // Бесполезный пункт с полезными вложенными — вместо него вложенные
                return isJunk(item.title) ? item.children : [item]
            }
        }
        let result = cleaned(items)
        func flat(_ items: [OutlineItem]) -> [OutlineItem] { items.flatMap { [$0] + flat($0.children) } }
        let all = flat(result)
        guard all.count >= 10, all.count * 2 >= pageCount else { return result }
        let skeletons = all.map { $0.title.lowercased().filter { !$0.isNumber }.trimmingCharacters(in: .whitespacesAndNewlines) }
        let common = Dictionary(skeletons.map { ($0, 1) }, uniquingKeysWith: +).values.max() ?? 0
        return common * 5 >= all.count * 4 ? [] : result
    }

    /// Пункт оглавления PDF: название, страница (с нуля) и вложенные пункты
    struct OutlineItem {
        var title: String
        var page: Int
        var children: [OutlineItem] = []
    }

    static func outlineItems(_ node: PDFOutline, document: PDFDocument) -> [OutlineItem] {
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

    /// Колонтитулы: строка из двух первых (или двух последних) строк страницы, которая повторяется — хотя бы на трети страниц
    /// или почти на каждой второй странице подряд (заголовок главы на нечётных, части — на чётных), убирается со всех.
    /// Номер страницы в ней не мешает: «12 Скотный двор» и «13 Скотный двор» — одна строка; номер отдельной строкой — не повтор
    static func withoutRunningLines(_ pages: [[String]]) -> [[String]] {
        guard pages.count >= 4 else { return pages }
        func key(_ line: String) -> String {
            PDFFigures.figureLine(line) == nil ? line.lowercased().filter(\.isLetter) : ""
        }
        func trimmed(_ lines: [String]) -> [String] {
            let first = lines.firstIndex { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? lines.count
            let last = lines.lastIndex { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? -1
            return first <= last ? Array(lines[first...last]) : []
        }
        var result = pages.map(trimmed)
        let needed = max(3, pages.count / 3)
        for edge in [true, false] {
            // Строки у края: вторая — только на страницах подлиннее (на короткой она уже текст, а не колонтитул);
            // номер страницы одной строкой и картинка в счёт не идут
            func edgeIndices(_ lines: [String]) -> [Int] {
                let depth = lines.count >= 5 ? 2 : 1
                var picked: [Int] = [], counted = 0
                for index in edge ? Array(lines.indices) : Array(lines.indices.reversed()) where counted < depth {
                    picked.append(index)
                    let text = lines[index].trimmingCharacters(in: .whitespaces)
                    if PDFFigures.figureLine(text) != nil || (text.count <= 4 && text.allSatisfy(\.isNumber)) { continue }
                    counted += 1
                }
                return picked
            }
            func edgeLines(_ lines: [String]) -> [String] { edgeIndices(lines).map { lines[$0] } }
            var places: [String: [Int]] = [:]
            for (page, lines) in result.enumerated() {
                for found in Set(edgeLines(lines).filter { $0.count <= 120 }.map(key)) where found.count >= 3 {
                    places[found, default: []].append(page)
                }
            }
            let running = Set(places.filter { _, pages in
                guard pages.count >= 3, let first = pages.first, let last = pages.last else { return false }
                return pages.count >= needed || Double(pages.count) >= 0.4 * Double(last - first + 1)
            }.keys)
            guard !running.isEmpty else { continue }
            result = result.map { lines in
                let drop = Set(edgeIndices(lines).filter { lines[$0].count <= 120 && running.contains(key(lines[$0])) })
                return drop.isEmpty ? lines : trimmed(lines.indices.filter { !drop.contains($0) }.map { lines[$0] })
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
        // (картинки и сноски — одной строкой: их не считаем и не режем)
        func isWhole(_ line: String) -> Bool { PDFFigures.figureLine(line) != nil || line.hasPrefix(PDFFigures.footnoteMark) }
        let lengths = rawLines.filter { !isWhole($0) }.map(\.count).filter { $0 > 0 && $0 <= longLine }.sorted()
        let usual = lengths.isEmpty ? 80 : lengths[min(lengths.count - 1, Int(Double(lengths.count) * 0.9))]
        let lines = rawLines.flatMap { isWhole($0) ? [$0] : splitLongLine($0) }
        var result: [String] = []
        var current = ""
        // Картинки (схемы со скана), которые прервали абзац: встают после него, с подписями
        var waiting: [(marker: String, above: String, below: String)] = []
        // Сноски внизу страницы, прервавшие абзац: встают после него (и после картинок)
        var notes: [String] = []
        func clean(_ text: String) -> String {
            text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        }
        func flush() {
            let text = clean(current)
            if !text.isEmpty { result.append(text) }
            current = ""
            for figure in waiting {
                if !clean(figure.above).isEmpty { result.append(clean(figure.above)) }
                result.append(figure.marker)
                if !clean(figure.below).isEmpty { result.append(clean(figure.below)) }
            }
            waiting = []
            for note in notes where !clean(note).isEmpty { result.append(clean(note)) }
            notes = []
        }
        for var line in lines {
            if line.isEmpty { flush(); continue }
            if line.hasPrefix(PDFFigures.footnoteMark) {
                notes.append(String(line.dropFirst()))
                if current.isEmpty { flush() }
                continue
            }
            // Пункт оглавления — всегда с новой строки (и первый на странице не клеится к последнему на прошлой)
            if line.hasPrefix(contentsMark) { flush() }
            if let figure = PDFFigures.figureLine(line) {
                waiting.append(figure)
                if current.isEmpty { flush() }
                continue
            }
            // Номер страницы одной строкой; «2 - 1719» внизу страницы — номер листа типографии
            if line.count <= 4, line.allSatisfy(\.isNumber) { continue }
            // «• 57» — номер страницы, у которого точка над ним распозналась значком списка
            if line.count <= 8, line.range(of: "^[•·]\\s*\\d{1,4}$", options: .regularExpression) != nil { continue }
            if line.count <= 12, line.range(of: "^\\d{1,3}\\s*[-–—]\\s*\\d{3,5}$", options: .regularExpression) != nil { continue }
            // Пункт списка «• …» — всегда новый абзац; но после переноса («стои-» / «•мости») значок — мусор распознавания
            if let first = line.first, "•▪●■◦".contains(first) {
                if current.range(of: "\\p{L}-$", options: .regularExpression) != nil {
                    line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                } else {
                    flush()
                }
            }
            // Короткая строка «Глава VII» / «Chapter 3» — всегда отдельный абзац, даже если прошлая строка не кончила абзац
            if BookParser.isHeading(line) || line.hasPrefix(headingMark), line.count < Int(Double(usual) * 0.5),
               !endsSentence(line) || line.count < 15 {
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
