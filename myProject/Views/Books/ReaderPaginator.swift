import SwiftUI
import UIKit

/// Деление главы на страницы под экран и оформление: TextKit раскладывает текст по «листам» нужного размера.
/// Абзац может начаться на одной странице и закончиться на следующей — страница хранит куски абзацев
nonisolated enum ReaderPaginator {
    /// Кусок абзаца на странице: номер абзаца и символы (UTF-16, как NSRange)
    struct Segment: Hashable, Sendable {
        let paragraph: Int
        let range: NSRange
    }

    static let paragraphSpacing: CGFloat = 14

    /// Текст главы для деления на страницы: шрифт, абзацы (красная строка, выравнивание, интервалы), письма своим шрифтом
    private static func storage(_ paragraphs: [String], font: UIFont, lineSpacing: CGFloat,
                                paragraph: ReaderParagraphStyle, firstContinues: Bool,
                                figures: ReaderFigures, size: CGSize) -> NSTextStorage {
        let hyphenation = ReaderSettings.hyphenationFactor
        let style = paragraph.paragraphStyle(lineSpacing: lineSpacing, hyphenation: hyphenation, paragraphSpacing: paragraphSpacing)
        let storage = NSTextStorage(string: paragraphs.joined(separator: "\n"),
                                    attributes: [.font: font, .paragraphStyle: style, .languageIdentifier: "en"])
        ReaderBlock.applyFont(to: storage, paragraphs: paragraphs, base: font)
        paragraph.apply(to: storage, paragraphs: paragraphs, continues: firstContinues ? [true] : [],
                        lineSpacing: lineSpacing, hyphenation: hyphenation, paragraphSpacing: paragraphSpacing)
        figures.applyAttachments(to: storage, paragraphs: paragraphs, width: size.width,
                                 maxHeight: ReaderFigures.maxHeight(pageHeight: size.height), font: font)
        return storage
    }

    /// firstContinues — первый абзац начинается с середины абзаца книги (деление с места чтения): у него нет красной строки
    static func pages(paragraphs: [String], font: UIFont, lineSpacing: CGFloat, size: CGSize,
                      paragraph: ReaderParagraphStyle = .standard, firstContinues: Bool = false,
                      figures: ReaderFigures = .none) -> [[Segment]] {
        guard size.width > 50, size.height > 50, !paragraphs.isEmpty else { return [] }
        let storage = storage(paragraphs, font: font, lineSpacing: lineSpacing, paragraph: paragraph, firstContinues: firstContinues,
                              figures: figures, size: size)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)

        var starts: [Int] = []
        var lengths: [Int] = []
        var offset = 0
        for paragraph in paragraphs {
            let length = (paragraph as NSString).length
            starts.append(offset)
            lengths.append(length)
            offset += length + 1
        }

        var result: [[Segment]] = []
        while result.count < 10_000 {
            let container = NSTextContainer(size: size)
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            let glyphs = layout.glyphRange(for: container)
            guard glyphs.length > 0 else { break }
            let chars = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            let segments = PageSegments.pieces(starts: starts, lengths: lengths, chars: chars).map {
                Segment(paragraph: $0.paragraph, range: NSRange(location: $0.location, length: $0.length))
            }
            if !segments.isEmpty { result.append(segments) }
            if NSMaxRange(chars) >= storage.length { break }
        }
        return result
    }

    /// Те же страницы, но набранные с конца: последняя страница полная и кончается ровно на конце текста,
    /// а неполной выходит первая. Нужно при смене шрифта: текст до места чтения делится от места к началу главы,
    /// и короткой становится первая страница главы, а не страница прямо перед местом чтения
    static func pagesFromEnd(paragraphs: [String], font: UIFont, lineSpacing: CGFloat, size: CGSize,
                             paragraph: ReaderParagraphStyle = .standard, figures: ReaderFigures = .none) -> [[Segment]] {
        guard size.width > 50, size.height > 50, !paragraphs.isEmpty else { return [] }
        let storage = storage(paragraphs, font: font, lineSpacing: lineSpacing, paragraph: paragraph, firstContinues: false,
                              figures: figures, size: size)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        // Один высокий лист той же ширины: строки рвутся так же, как на страницах
        let container = NSTextContainer(size: CGSize(width: size.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        let allGlyphs = layout.glyphRange(for: container)
        guard allGlyphs.length > 0 else { return [] }

        // Строки: символы и высота (в высоту строки входит и отступ после абзаца — с запасом, как на листе)
        var lines: [(chars: NSRange, top: CGFloat, bottom: CGFloat)] = []
        layout.enumerateLineFragments(forGlyphRange: allGlyphs) { rect, _, _, glyphs, _ in
            let chars = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            lines.append((chars, rect.minY, rect.maxY))
        }
        guard !lines.isEmpty else { return [] }

        var starts: [Int] = []
        var lengths: [Int] = []
        var offset = 0
        for paragraph in paragraphs {
            let length = (paragraph as NSString).length
            starts.append(offset)
            lengths.append(length)
            offset += length + 1
        }

        // С последней строки назад: на страницу — сколько строк влезает по высоте, хотя бы одна
        var result: [[Segment]] = []
        var last = lines.count - 1
        while last >= 0, result.count < 10_000 {
            var first = last
            while first > 0, lines[last].bottom - lines[first - 1].top <= size.height { first -= 1 }
            let location = lines[first].chars.location
            let chars = NSRange(location: location, length: NSMaxRange(lines[last].chars) - location)
            let segments = PageSegments.pieces(starts: starts, lengths: lengths, chars: chars).map {
                Segment(paragraph: $0.paragraph, range: NSRange(location: $0.location, length: $0.length))
            }
            if !segments.isEmpty { result.append(segments) }
            last = first - 1
        }
        return result.reversed()
    }
}

/// Раскладка одной страницы для нажатий и выделения — та же TextKit, что при делении на страницы:
/// какой символ под пальцем, где слово, где края выделения. Символы — по тексту страницы, куски абзацев через «\n»
nonisolated final class ReaderPageLayout {
    let segments: [ReaderPaginator.Segment]
    let text: NSString
    /// С какого символа текста страницы начинается каждый кусок абзаца
    let offsets: [Int]
    private let storage: NSTextStorage
    private let manager = NSLayoutManager()
    private let container: NSTextContainer
    private let lineSpacing: CGFloat

    init(segments: [ReaderPaginator.Segment], paragraphs: [String], font: UIFont, lineSpacing: CGFloat, width: CGFloat,
         hyphenationFactor: Float = ReaderSettings.hyphenationFactor, paragraph: ReaderParagraphStyle = .standard,
         figures: ReaderFigures = .none, figureMaxHeight: CGFloat = 0) {
        self.segments = segments
        self.lineSpacing = lineSpacing
        let pieces = segments.map { (paragraphs[$0.paragraph] as NSString).substring(with: $0.range) }
        var offsets: [Int] = []
        var offset = 0
        for piece in pieces {
            offsets.append(offset)
            offset += (piece as NSString).length + 1
        }
        self.offsets = offsets
        let joined = pieces.joined(separator: "\n")
        text = joined as NSString
        let style = paragraph.paragraphStyle(lineSpacing: lineSpacing, hyphenation: hyphenationFactor,
                                             paragraphSpacing: ReaderPaginator.paragraphSpacing)
        storage = NSTextStorage(string: joined, attributes: [.font: font, .paragraphStyle: style, .languageIdentifier: "en"])
        let full = segments.map { paragraphs[$0.paragraph] }
        ReaderBlock.applyFont(to: storage, paragraphs: full, base: font)
        // Кусок, начатый на прошлой странице, — без красной строки, как его и делили на страницы
        paragraph.apply(to: storage, paragraphs: full, continues: segments.map { $0.range.location > 0 },
                        lineSpacing: lineSpacing, hyphenation: hyphenationFactor, paragraphSpacing: ReaderPaginator.paragraphSpacing)
        // Картинки — той же высоты, что при делении на страницы: нажатие на картинку находит её знак
        if figureMaxHeight > 0 {
            figures.applyAttachments(to: storage, paragraphs: pieces, width: width, maxHeight: figureMaxHeight, font: font)
        }
        storage.addLayoutManager(manager)
        container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
    }

    /// Где куски абзацев на самом деле стоят на экране (верх каждого куска). Раскладка всей страницы TextKit
    /// расходится с текстом SwiftUI на несколько точек к каждому следующему абзацу (заголовки глав, отступы) —
    /// выделение считает места от настоящего верха куска, а внутри куска строки совпадают
    var shownTops: [CGFloat]?

    private func segment(of character: Int) -> Int { offsets.lastIndex { $0 <= character } ?? 0 }

    private func layoutTop(_ segment: Int) -> CGFloat {
        guard text.length > 0, offsets.indices.contains(segment) else { return 0 }
        let glyph = manager.glyphIndexForCharacter(at: min(offsets[segment], text.length - 1))
        return manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
    }

    private func shift(_ segment: Int) -> CGFloat {
        guard let shownTops, shownTops.indices.contains(segment) else { return 0 }
        return shownTops[segment] - layoutTop(segment)
    }

    /// Место символа на экране — для ручек и меню выделения
    func shownRect(of index: Int) -> CGRect {
        rect(of: index).offsetBy(dx: 0, dy: shift(segment(of: index)))
    }

    /// Символ под точкой экрана: сначала кусок абзаца по настоящим верхам, потом символ в нём
    func shownIndex(at point: CGPoint, exact: Bool) -> Int? {
        guard let shownTops, shownTops.count == segments.count else { return index(at: point, exact: exact) }
        let number = shownTops.lastIndex { $0 <= point.y } ?? 0
        guard let found = index(at: CGPoint(x: point.x, y: point.y - shift(number)), exact: exact) else { return nil }
        if exact { return found }
        let lower = offsets[number], upper = max(lower, lower + segments[number].range.length - 1)
        return min(max(found, lower), upper)
    }

    /// Линии под текстом: по одной на строку — от первой до последней буквы, на высоте чуть ниже основания букв
    func underlines(of range: NSRange) -> [(from: CGFloat, to: CGFloat, y: CGFloat)] {
        let clipped = NSIntersectionRange(range, NSRange(location: 0, length: text.length))
        guard clipped.length > 0 else { return [] }
        let glyphs = manager.glyphRange(forCharacterRange: clipped, actualCharacterRange: nil)
        var result: [(from: CGFloat, to: CGFloat, y: CGFloat)] = []
        manager.enumerateLineFragments(forGlyphRange: glyphs) { [manager, container] line, _, _, lineGlyphs, _ in
            var part = NSIntersectionRange(lineGlyphs, glyphs)
            // Пробел и перенос строки в конце — не под линию
            while part.length > 0 {
                let index = manager.characterIndexForGlyph(at: NSMaxRange(part) - 1)
                guard index < self.text.length, let scalar = UnicodeScalar(self.text.character(at: index)),
                      CharacterSet.whitespacesAndNewlines.contains(scalar) else { break }
                part.length -= 1
            }
            guard part.length > 0 else { return }
            let box = manager.boundingRect(forGlyphRange: part, in: container)
            let baseline = line.minY + manager.location(forGlyphAt: part.location).y
            result.append((box.minX, box.maxX, baseline))
        }
        return result
    }

    /// Символы абзаца главы → куски текста страницы (абзац может идти на странице несколькими кусками)
    func pageRanges(paragraph: Int, range: NSRange) -> [NSRange] {
        segments.enumerated().compactMap { number, segment in
            guard segment.paragraph == paragraph else { return nil }
            let part = NSIntersectionRange(range, segment.range)
            guard part.length > 0 else { return nil }
            return NSRange(location: offsets[number] + part.location - segment.range.location, length: part.length)
        }
    }

    /// Символ под точкой: exact — только если палец на самом символе (нажатие), иначе ближайший (протягивание)
    func index(at point: CGPoint, exact: Bool) -> Int? {
        guard text.length > 0 else { return nil }
        let glyph = manager.glyphIndex(for: point, in: container, fractionOfDistanceThroughGlyph: nil)
        if exact {
            let rect = manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
            guard rect.insetBy(dx: -6, dy: -max(lineSpacing, 6)).contains(point) else { return nil }
        }
        return min(manager.characterIndexForGlyph(at: glyph), text.length - 1)
    }

    /// Английское слово, в котором стоит символ
    nonisolated(unsafe) private static let wordRegex = try? NSRegularExpression(pattern: "[A-Za-z]+(?:['’-][A-Za-z]+)*")

    func word(at index: Int) -> NSRange? {
        guard let regex = Self.wordRegex else { return nil }
        return regex.matches(in: text as String, range: NSRange(location: 0, length: text.length))
            .first { NSLocationInRange(index, $0.range) }?.range
    }

    /// Где на странице символ — для «ручек» выделения
    func rect(of index: Int) -> CGRect {
        let glyphs = manager.glyphRange(forCharacterRange: NSRange(location: index, length: 1), actualCharacterRange: nil)
        return manager.boundingRect(forGlyphRange: glyphs, in: container)
    }

    /// Часть выделения в куске абзаца — в символах куска; nil — кусок не выделен
    func local(_ range: NSRange, segment index: Int) -> NSRange? {
        let length = segments[index].range.length
        let from = max(range.location, offsets[index]), to = min(NSMaxRange(range), offsets[index] + length)
        return to > from ? NSRange(location: from - offsets[index], length: to - from) : nil
    }

    /// Символ страницы → абзац главы и место в нём
    func paragraphPosition(of range: NSRange) -> (paragraph: Int, range: NSRange)? {
        guard let index = offsets.lastIndex(where: { $0 <= range.location }) else { return nil }
        let segment = segments[index]
        return (segment.paragraph, NSRange(location: range.location - offsets[index] + segment.range.location, length: range.length))
    }

    /// Выделенное в первом задетом абзаце: абзац главы и место в нём — по нему ищется перевод книги
    func firstParagraphPart(of range: NSRange) -> (paragraph: Int, range: NSRange)? {
        for index in segments.indices {
            guard let part = local(range, segment: index) else { continue }
            let segment = segments[index]
            return (segment.paragraph, NSRange(location: part.location + segment.range.location, length: part.length))
        }
        return nil
    }

    /// Выделенный текст: абзацы — через пробел, для перевода и озвучки
    func string(_ range: NSRange) -> String {
        text.substring(with: range).replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: HTMLText.lineBreak, with: " ")
    }
}

/// Машинописный абзац книги (письмо, адрес — <pre> и pgmonospaced в EPUB): строки через HTMLText.lineBreak,
/// пробелы как в книге. Показывается машинописным курсивом (шрифт — в Настройках → Шрифт) чуть мельче текста — так его рисуют браузеры
nonisolated enum ReaderBlock {
    static func isBlock(_ paragraph: String) -> Bool { paragraph.contains(HTMLText.lineBreak) }

    static func font(base: UIFont) -> UIFont {
        let size = (base.pointSize * 0.9).rounded()
        return ReaderFontCatalog.mono(size: size)
    }

    /// Шрифт машинописных абзацев в тексте, где абзацы идут через «\n» (страница, глава)
    static func applyFont(to storage: NSTextStorage, paragraphs: [String], base: UIFont) {
        guard paragraphs.contains(where: isBlock) else { return }
        let text = storage.string as NSString
        var location = 0
        for paragraph in paragraphs {
            let range = text.range(of: "\n", range: NSRange(location: location, length: text.length - location))
            let end = range.location == NSNotFound ? text.length : range.location
            if isBlock(paragraph) { storage.addAttribute(.font, value: font(base: base), range: NSRange(location: location, length: end - location)) }
            location = min(end + 1, text.length)
        }
    }
}

extension ReaderFont {
    /// Тот же шрифт, что в тексте читалки, — для расчёта страниц
    nonisolated func uiFont(size: CGFloat) -> UIFont {
        switch self {
        case .serif:
            let base = UIFont.systemFont(ofSize: size)
            return base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? base
        case .sans: return .systemFont(ofSize: size)
        case .georgia: return UIFont(name: "Georgia", size: size) ?? .systemFont(ofSize: size)
        }
    }
}

extension NSAttributedString.Key {
    nonisolated static let languageIdentifier = NSAttributedString.Key("NSLanguage")
}
