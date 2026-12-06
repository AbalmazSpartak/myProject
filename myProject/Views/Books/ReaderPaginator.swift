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

    static func pages(paragraphs: [String], font: UIFont, lineSpacing: CGFloat, size: CGSize) -> [[Segment]] {
        guard size.width > 50, size.height > 50, !paragraphs.isEmpty else { return [] }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.paragraphSpacing = paragraphSpacing
        style.hyphenationFactor = ReaderSettings.hyphenationFactor
        let storage = NSTextStorage(string: paragraphs.joined(separator: "\n"),
                                    attributes: [.font: font, .paragraphStyle: style, .languageIdentifier: "en"])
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
         hyphenationFactor: Float = ReaderSettings.hyphenationFactor) {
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
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.paragraphSpacing = ReaderPaginator.paragraphSpacing
        style.hyphenationFactor = hyphenationFactor
        storage = NSTextStorage(string: joined, attributes: [.font: font, .paragraphStyle: style, .languageIdentifier: "en"])
        storage.addLayoutManager(manager)
        container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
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
