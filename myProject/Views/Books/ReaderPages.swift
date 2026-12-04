import SwiftUI
import UIKit
import PencilKit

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

/// Глава по страницам: листается свайпом или нажатием у края, со сдвигом.
/// С первой страницы назад — предыдущая глава, с последней вперёд — следующая
struct ReaderPagedText: View, Equatable {
    @AppStorage(ReaderSettings.hyphenationKey) private var hyphenation = false
    let chapterID: Int
    let paragraphs: [AttributedString]
    let plainParagraphs: [String]
    let readerFont: ReaderFont
    let fontSize: CGFloat
    let textColor: Color
    let lineSpacing: CGFloat
    let startParagraph: Int
    let hasPrevious: Bool
    let hasNext: Bool
    /// Загиб страницы вместо сдвига
    let curl: Bool
    /// false — страница меняется мгновенно, и нажатием у края, и свайпом
    let animated: Bool
    let background: Color
    let speech: ReaderSpeech
    let mark: ReaderMark
    /// Для «В словарь» в панели выделения
    let bookTitle: String
    /// Язык книги: перевод и «В словарь» — только в английской
    let language: String
    let onVisible: (Int) -> Void
    /// Абзацы открытой страницы — для «Перевод страницы»
    let onPageParagraphs: (ClosedRange<Int>) -> Void
    /// Перевод книги для выделенного: абзац и место в нём
    let passage: (Int, NSRange) -> BookPassage?
    /// Абзацы главы с закладкой — на их странице ленточка в углу
    let bookmarked: Set<Int>
    /// Нажатие в середине страницы мимо слов — показать или скрыть шапку
    let onBackgroundTap: () -> Void
    /// Страницу перелистнули — шапка прячется, тексту больше места
    let onPageTurn: () -> Void
    let onTap: (URL) -> Void
    /// Слово выделено — читалка прячет шапку и нижнюю панель, иначе панель действий оказывается под ними
    var onSelectionStart: () -> Void = {}
    /// «Заметка» из панели выделения: выделенный текст и абзац главы
    var onNote: (String, Int, NSRange) -> Void = { _, _, _ in }
    /// Места заметок в абзацах главы: абзац → символы; на странице подсвечиваются
    var noted: [Int: [NoteMark]] = [:]
    let onPrevious: () -> Void
    let onNext: () -> Void
    /// Нижний слой читалки (мини-плеер озвучки) перекрывает страницу: панель выделения встаёт над ним
    var bottomInset: CGFloat = 0
    /// Рисунки поверх текста главы (абзацы — номера в главе) и рукописные заметки главы
    var ink: [InkStroke] = []
    var sketches: [BookSketch] = []
    /// Режим рисования: свайп не листает, нажатия по тексту выключены, внизу — цвета и стрелки листания
    var isDrawing = false
    var inkController: InkController?
    /// Нарисованное на странице: номер главы, куски абзацев страницы и все штрихи, что теперь на ней
    var onInkChange: (Int, [ReaderPaginator.Segment], [InkStroke]) -> Void = { _, _, _ in }
    /// «От руки» из панели выделения: выделенный текст, абзац главы и место в нём
    var onSketch: (String, Int, NSRange) -> Void = { _, _, _ in }
    /// Нажали значок рукописной заметки на полях
    var onOpenSketch: (UUID) -> Void = { _ in }

    @State private var pages: [[ReaderPaginator.Segment]] = []
    @State private var page = 0
    /// Нажатие на страницу: где и когда началось, сдвинулся ли палец (тогда это свайп), сработало ли долгое
    @State private var press: (start: Date, location: CGPoint, moved: Bool, long: Bool)?
    @State private var longPress: Task<Void, Never>?

    /// Выделение текста долгим нажатием: страница, выделенные символы и слово, с которого начали
    @State private var selection: (page: Int, range: NSRange, anchor: NSRange)?
    @State private var selectionLayout: ReaderPageLayout?
    /// Что сейчас тянет палец: продолжение долгого нажатия или одна из «ручек»
    @State private var dragMode: DragMode?
    /// Где палец, пока выделяют, — над ним лупа
    @State private var fingerLocation: CGPoint?
    /// Страницу открыла сама читалка (разбивка на страницы), а не читатель — шапку не прятать
    @State private var isSettingPage = false
    /// Ширина, под которую страницы разбиты в последний раз
    @State private var paginatedWidth: CGFloat = 0
    /// Раскладки страниц с рисунками — чтобы не считать TextKit заново при каждой перерисовке
    @State private var inkLayouts = InkLayoutCache()

    private enum DragMode { case extend, start, end }

    /// Доля ширины у каждого края, где нажатие листает
    private static let edgeZone: CGFloat = 0.25

    private static let horizontalPadding: CGFloat = PadLayout.isPad ? 40 : 28
    private static let topPadding: CGFloat = 16
    private static let footerHeight: CGFloat = 34

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.chapterID == rhs.chapterID && lhs.paragraphs.count == rhs.paragraphs.count && lhs.readerFont == rhs.readerFont
            && lhs.fontSize == rhs.fontSize && lhs.textColor == rhs.textColor && lhs.lineSpacing == rhs.lineSpacing
            && lhs.curl == rhs.curl && lhs.animated == rhs.animated && lhs.background == rhs.background && lhs.bookTitle == rhs.bookTitle
            && lhs.bottomInset == rhs.bottomInset && lhs.language == rhs.language && lhs.bookmarked == rhs.bookmarked && lhs.noted == rhs.noted
            && lhs.isDrawing == rhs.isDrawing && lhs.ink == rhs.ink && lhs.sketches == rhs.sketches
    }

    var body: some View {
        GeometryReader { proxy in
            let textSize = CGSize(width: proxy.size.width - Self.horizontalPadding * 2,
                                  height: proxy.size.height - Self.topPadding - Self.footerHeight)
            ZStack(alignment: .bottom) {
                if pages.isEmpty {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // Сдвиг и загиб — системный UIPageViewController: только у него листание надёжно выключается,
                    // пока выделяют текст (у TabView .scrollDisabled страницу не держал — проверено на iPhone)
                    PageCurlView(page: $page, range: (hasPrevious ? -1 : 0)...(hasNext ? pages.count : pages.count - 1),
                                 curl: curl, animated: animated, background: UIColor(background), isLocked: selection != nil || isDrawing) { index in
                        AnyView(pageContent(index, width: proxy.size.width, textWidth: textSize.width))
                    }
                    .id("\(curl)-\(animated)")
                    if isDrawing, let inkController {
                        drawingFooter(inkController)
                    } else {
                        Text("\(min(max(page, 0), pages.count - 1) + 1) из \(pages.count)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(textColor.opacity(0.5))
                            .frame(height: Self.footerHeight)
                            .allowsHitTesting(false)
                    }
                    // Палец отпустили — панель с выделенным: перевод, озвучка, копирование, в словарь
                    if let selection, press == nil, let layout = selectionLayout {
                        let selected = selection.range
                        ReaderLookupPanel(layout: layout, selected: selected, plainParagraphs: plainParagraphs, bookTitle: bookTitle,
                                          language: language, passage: passage,
                                          onOpenCard: {
                                              openWord(selected)
                                              clearSelection()
                                          },
                                          onNote: onNote,
                                          onSketch: onSketch,
                                          onClose: { clearSelection() })
                            .padding(.horizontal, 12)
                            .padding(.bottom, 8 + bottomInset)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .task(id: "\(Int(textSize.width))x\(Int(textSize.height))-\(readerFont.rawValue)-\(fontSize)-\(lineSpacing)-\(hyphenation)") {
                await paginate(textSize)
            }
        }
        .tint(textColor)
        .environment(\.openURL, OpenURLAction { url in
            // Ссылки на слова — читалке; остальные (Google Переводчик из панели выделения) — системе
            guard url.scheme == BookReaderView.wordScheme else { return .systemAction }
            onTap(url)
            return .handled
        })
        .onChange(of: page) { _, page in
            clearSelection()
            if page == -1 { onPrevious(); return }
            if page == pages.count, hasNext { onNext(); return }
            // Место — первый абзац, который НАЧИНАЕТСЯ на странице: книга открывается на странице, где абзац начинается,
            // а хвост прошлого абзаца сверху вёл на страницу назад. Абзац во всю страницу — его и запоминаем
            if let segments = pages[safe: page], let first = segments.first {
                onVisible(segments.first { $0.range.location == 0 }?.paragraph ?? first.paragraph)
            }
            reportPageParagraphs()
            if isSettingPage { isSettingPage = false } else { onPageTurn() }
        }
        // Чтение вслух листает само: читаемое слово ушло на следующую страницу — перелистываем
        .onChange(of: speech.paragraph) { _, _ in followSpeech() }
        .onChange(of: speech.word) { _, _ in followSpeech() }
        // Найденное поиском в этой же главе — листаем на его страницу
        .onChange(of: mark.jump) { _, _ in
            guard let target = markedPage(), target != page else { return }
            clearSelection()
            page = target
        }
    }

    private func reportPageParagraphs() {
        guard let segments = pages[safe: page], let first = segments.first?.paragraph, let last = segments.last?.paragraph else { return }
        onPageParagraphs(first...last)
    }

    /// Страница с найденным словом: абзац и место слова в нём
    private func markedPage() -> Int? {
        guard let paragraph = mark.paragraph else { return nil }
        let location = mark.range?.location ?? 0
        return pages.firstIndex { segments in
            segments.contains { $0.paragraph == paragraph && location >= $0.range.location && location < NSMaxRange($0.range) }
        }
    }

    /// Страница целиком: -1 и pages.count — переходы в соседние главы
    @ViewBuilder
    private func pageContent(_ index: Int, width: CGFloat, textWidth: CGFloat) -> some View {
        if index == -1 {
            edgePage("‹ Предыдущая глава")
        } else if index == pages.count {
            edgePage("Следующая глава ›")
        } else if let segments = pages[safe: index] {
            pageBody(segments, page: index)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(background)
                .overlay(alignment: .topTrailing) {
                    // Закладка — ленточкой в углу, как в бумажной книге
                    if segments.contains(where: { bookmarked.contains($0.paragraph) }) {
                        BookmarkRibbon()
                            .padding(.trailing, 14)
                            .allowsHitTesting(false)
                    }
                }
                .overlay(alignment: .topLeading) {
                    sketchMarks(segments, page: index, width: width, textWidth: textWidth)
                }
                .overlay {
                    inkLayer(segments, page: index, textWidth: textWidth)
                }
                .overlay(alignment: .topLeading) {
                    if let fingerLocation, selection?.page == index {
                        GeometryReader { proxy in
                            lens(segments, page: index, at: fingerLocation, pageSize: proxy.size)
                        }
                        .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                // Вместе со свайпом, а не вместо: сдвиг пальца — листание свайпом
                // Пока рисуют — нажатия и свайпы забирает лист для рисования
                .simultaneousGesture(pressGesture(page: index, width: width, textWidth: textWidth), including: isDrawing ? .subviews : .all)
        }
    }

    // MARK: - Рисунки

    /// Где на странице начинается текст — от этого угла считаются места символов
    private static let textOrigin = CGPoint(x: horizontalPadding, y: topPadding)

    /// Штрихи, которые держатся за символы этой страницы
    private func pageStrokes(_ segments: [ReaderPaginator.Segment]) -> [InkStroke] {
        guard !ink.isEmpty else { return [] }
        return ink.filter { stroke in
            segments.contains { $0.paragraph == stroke.paragraph && stroke.location >= $0.range.location && stroke.location < NSMaxRange($0.range) }
        }
    }

    private func pageSketches(_ segments: [ReaderPaginator.Segment]) -> [BookSketch] {
        guard !sketches.isEmpty else { return [] }
        return sketches.filter { sketch in
            segments.contains { $0.paragraph == sketch.paragraph && sketch.location >= $0.range.location && sketch.location < NSMaxRange($0.range) }
        }
    }

    private func inkLayout(page index: Int, textWidth: CGFloat) -> ReaderPageLayout? {
        if let cached = inkLayouts.layouts[index] { return cached }
        guard let layout = layout(page: index, textWidth: textWidth) else { return nil }
        inkLayouts.layouts[index] = layout
        return layout
    }

    /// Лист для рисования поверх страницы: показывает рисунки, а в режиме рисования на открытой странице — принимает штрихи
    @ViewBuilder
    private func inkLayer(_ segments: [ReaderPaginator.Segment], page index: Int, textWidth: CGFloat) -> some View {
        let strokes = pageStrokes(segments)
        let isEditing = isDrawing && index == page
        if let inkController, isEditing || !strokes.isEmpty, let layout = inkLayout(page: index, textWidth: textWidth) {
            let chapter = chapterID
            InkCanvasView(drawing: InkPlacement.pageDrawing(strokes, layout: layout, origin: Self.textOrigin, fontSize: fontSize),
                          key: "\(index)-\(pages.count)-\(Int(textWidth))-\(fontSize)-\(lineSpacing)",
                          isEditing: isEditing,
                          controller: inkController) { drawing in
                let placed = InkPlacement.strokes(from: drawing, layout: layout, origin: Self.textOrigin, fontSize: fontSize)
                onInkChange(chapter, segments, placed)
            }
            .allowsHitTesting(isEditing)
        }
    }

    private static let sketchMarkSize: CGFloat = 22

    /// Где на странице значки рукописных заметок: на правом поле, у строки, к которой привязан лист
    private func sketchPlaces(_ segments: [ReaderPaginator.Segment], page index: Int, width: CGFloat, textWidth: CGFloat) -> [(id: UUID, center: CGPoint)] {
        let list = pageSketches(segments)
        guard !list.isEmpty, let layout = inkLayout(page: index, textWidth: textWidth) else { return [] }
        return list.compactMap { sketch in
            guard let character = layout.pageIndex(paragraph: sketch.paragraph, location: sketch.location) else { return nil }
            let rect = layout.rect(of: character)
            return (sketch.id, CGPoint(x: width - Self.horizontalPadding / 2, y: Self.topPadding + rect.midY))
        }
    }

    @ViewBuilder
    private func sketchMarks(_ segments: [ReaderPaginator.Segment], page index: Int, width: CGFloat, textWidth: CGFloat) -> some View {
        let places = sketchPlaces(segments, page: index, width: width, textWidth: textWidth)
        if !places.isEmpty {
            ZStack(alignment: .topLeading) {
                ForEach(places, id: \.id) { place in
                    Image(systemName: "scribble")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.brandOnSoft)
                        .frame(width: Self.sketchMarkSize, height: Self.sketchMarkSize)
                        .background(Circle().fill(Color.brandAccent))
                        .offset(x: place.center.x - Self.sketchMarkSize / 2, y: place.center.y - Self.sketchMarkSize / 2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }

    /// Нажатие пришлось на значок рукописной заметки
    private func sketchHit(at location: CGPoint, page index: Int, width: CGFloat, textWidth: CGFloat) -> UUID? {
        guard let segments = pages[safe: index] else { return nil }
        return sketchPlaces(segments, page: index, width: width, textWidth: textWidth)
            .first { hypot($0.center.x - location.x, $0.center.y - location.y) < 24 }?.id
    }

    /// Низ страницы в режиме рисования: листание стрелками (свайп рисует) и цвета пера
    private func drawingFooter(_ controller: InkController) -> some View {
        HStack(spacing: 0) {
            drawingArrow("chevron.left", label: "Предыдущая страница") { turnWhileDrawing(-1) }
            Spacer(minLength: 0)
            InkColorRow(controller: controller, textColor: textColor)
            Spacer(minLength: 0)
            drawingArrow("chevron.right", label: "Следующая страница") { turnWhileDrawing(1) }
        }
        .padding(.horizontal, 10)
        .frame(height: Self.footerHeight)
    }

    private func drawingArrow(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(textColor)
                .frame(width: 44, height: Self.footerHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func turnWhileDrawing(_ step: Int) {
        inkController?.flush()
        turn(step)
    }

    /// Текст страницы с выделением и «ручками», с полями — и на странице, и в лупе
    private func pageBody(_ segments: [ReaderPaginator.Segment], page index: Int) -> some View {
        pageView(segments, page: index)
            .overlay(alignment: .topLeading) { handles(page: index) }
            .padding(.horizontal, Self.horizontalPadding)
            .padding(.top, Self.topPadding)
    }

    private static let lensSize = CGSize(width: 130, height: 44)
    private static let lensScale: CGFloat = 1.5

    /// Лупа, как в iOS: увеличенный кусок страницы под пальцем — над пальцем, у верхнего края — под ним
    private func lens(_ segments: [ReaderPaginator.Segment], page index: Int, at point: CGPoint, pageSize: CGSize) -> some View {
        let size = Self.lensSize, scale = Self.lensScale
        let lift: CGFloat = 62
        let centerY = point.y - lift < size.height / 2 + 4 ? point.y + lift : point.y - lift
        let centerX = min(max(point.x, size.width / 2 + 4), pageSize.width - size.width / 2 - 4)
        return pageBody(segments, page: index)
            .frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
            .background(background)
            .scaleEffect(scale, anchor: .topLeading)
            .offset(x: size.width / 2 - point.x * scale, y: size.height / 2 - point.y * scale)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(textColor.opacity(0.15), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
            .offset(x: centerX - size.width / 2, y: centerY - size.height / 2)
    }

    private func pageView(_ segments: [ReaderPaginator.Segment], page index: Int) -> some View {
        VStack(alignment: .leading, spacing: ReaderPaginator.paragraphSpacing) {
            ForEach(Array(segments.enumerated()), id: \.element) { number, segment in
                ReaderPageSegment(segment: segment, text: paragraphs[segment.paragraph], font: readerFont.font(size: fontSize),
                                  textColor: textColor, lineSpacing: lineSpacing, hyphenation: hyphenation,
                                  uiFont: readerFont.uiFont(size: fontSize), speech: speech, mark: mark,
                                  selected: selectedPart(page: index, segment: number),
                                  noted: noted[segment.paragraph] ?? [])
            }
        }
    }

    private func selectedPart(page index: Int, segment: Int) -> NSRange? {
        guard let selection, selection.page == index, let layout = selectionLayout else { return nil }
        return layout.local(selection.range, segment: segment)
    }

    /// «Ручки» выделения, как в iOS: у начала — точка сверху, у конца — снизу; за них тянут края
    @ViewBuilder
    private func handles(page index: Int) -> some View {
        if let selection, selection.page == index, let layout = selectionLayout {
            let first = layout.rect(of: selection.range.location)
            let last = layout.rect(of: NSMaxRange(selection.range) - 1)
            ZStack(alignment: .topLeading) {
                handle(height: first.height, dotOnTop: true)
                    .offset(x: first.minX - 5, y: first.minY - 10)
                handle(height: last.height, dotOnTop: false)
                    .offset(x: last.maxX - 5, y: last.minY)
            }
            .allowsHitTesting(false)
        }
    }

    private func handle(height: CGFloat, dotOnTop: Bool) -> some View {
        VStack(spacing: 0) {
            if dotOnTop { Circle().frame(width: 10, height: 10) }
            Rectangle().frame(width: 2, height: height)
            if !dotOnTop { Circle().frame(width: 10, height: 10) }
        }
        .frame(width: 10)
        .foregroundColor(.accentColor)
    }

    private func edgePage(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 17, weight: .semibold))
            .foregroundColor(textColor.opacity(0.6))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(background)
    }

    // MARK: - Нажатия: края листают, слово в середине — перевод, долгое нажатие — перевод где угодно

    private func pressGesture(page index: Int, width: CGFloat, textWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if press == nil {
                    press = (Date(), value.startLocation, false, false)
                    if let selection, selection.page == index, let layout = selectionLayout {
                        // Палец у края выделения — тянем этот край
                        let point = textPoint(value.startLocation)
                        let first = layout.rect(of: selection.range.location)
                        let last = layout.rect(of: NSMaxRange(selection.range) - 1)
                        if hypot(point.x - first.minX, point.y - first.midY) < 34 { dragMode = .start }
                        else if hypot(point.x - last.maxX, point.y - last.midY) < 34 { dragMode = .end }
                    } else {
                        longPress?.cancel()
                        longPress = Task {
                            try? await Task.sleep(for: .milliseconds(450))
                            guard !Task.isCancelled, let current = press, !current.moved else { return }
                            press?.long = true
                            beginSelection(at: current.location, page: index, textWidth: textWidth)
                        }
                    }
                }
                if hypot(value.translation.width, value.translation.height) > 10 { press?.moved = true }
                if dragMode != nil {
                    fingerLocation = value.location
                    moveSelection(to: value.location)
                }
            }
            .onEnded { value in
                longPress?.cancel()
                defer {
                    press = nil
                    dragMode = nil
                    fingerLocation = nil
                }
                guard let current = press else { return }
                if current.long {
                    // Долгое нажатие без протягивания — слово остаётся выделенным, под ним панель с действиями
                    return
                }
                guard dragMode == nil else { return }
                if current.moved {
                    // Без анимации свайп листает сам: системный сдвиг выключен
                    let dx = value.translation.width
                    if !animated, selection == nil, abs(dx) > 40, abs(dx) > abs(value.translation.height) {
                        turn(dx < 0 ? 1 : -1)
                    }
                    return
                }
                // Нажатие мимо выделения — снять его
                if selection != nil {
                    clearSelection()
                    return
                }
                // Значок рукописной заметки на полях — открыть её, а не листать
                if let sketch = sketchHit(at: value.location, page: index, width: width, textWidth: textWidth) {
                    onOpenSketch(sketch)
                    return
                }
                let x = value.location.x
                if x < width * Self.edgeZone {
                    turn(-1)
                } else if x > width * (1 - Self.edgeZone) {
                    turn(1)
                } else if !translate(at: value.location, page: index, textWidth: textWidth) {
                    onBackgroundTap()
                }
            }
    }

    private func textPoint(_ location: CGPoint) -> CGPoint {
        CGPoint(x: location.x - Self.horizontalPadding, y: location.y - Self.topPadding)
    }

    private func layout(page index: Int, textWidth: CGFloat) -> ReaderPageLayout? {
        guard let segments = pages[safe: index] else { return nil }
        return ReaderPageLayout(segments: segments, paragraphs: plainParagraphs, font: readerFont.uiFont(size: fontSize),
                                lineSpacing: lineSpacing, width: textWidth)
    }

    /// Долгое нажатие на слово — оно выделено, дальше палец тянет выделение
    private func beginSelection(at location: CGPoint, page index: Int, textWidth: CGFloat) {
        guard let layout = layout(page: index, textWidth: textWidth),
              let character = layout.index(at: textPoint(location), exact: true),
              let word = layout.word(at: character) else { return }
        Haptics.tap()
        onSelectionStart()
        selectionLayout = layout
        selection = (index, word, word)
        dragMode = .extend
        fingerLocation = location
    }

    /// Протягивание: выделение до слова под пальцем — от слова, с которого начали, или от неподвижного края
    private func moveSelection(to location: CGPoint) {
        guard var current = selection, let layout = selectionLayout, let mode = dragMode,
              let character = layout.index(at: textPoint(location), exact: false) else { return }
        let word = layout.word(at: character) ?? NSRange(location: character, length: 1)
        switch mode {
        case .extend:
            current.range = NSUnionRange(current.anchor, word)
        case .start:
            let end = NSMaxRange(current.range)
            guard word.location < end else { return }
            current.range = NSRange(location: word.location, length: end - word.location)
        case .end:
            let end = NSMaxRange(word)
            guard end > current.range.location else { return }
            current.range = NSRange(location: current.range.location, length: end - current.range.location)
        }
        if !NSEqualRanges(current.range, selection?.range ?? NSRange()) { selection = current }
    }

    private func clearSelection() {
        guard selection != nil else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            selection = nil
            selectionLayout = nil
        }
    }

    /// Слово страницы → та же ссылка, что у слов в прокрутке: читалка покажет карточку слова
    private func openWord(_ range: NSRange) {
        guard let position = selectionLayout?.paragraphPosition(of: range),
              // ?card=1 — кнопка «Карточка» в панели выделения: карточка открывается и при выключенном «Переводе по нажатию»
              let url = URL(string: "wlword://w/\(position.paragraph)/\(position.range.location)/\(position.range.length)?card=1") else { return }
        onTap(url)
    }

    private func turn(_ step: Int) {
        let target = page + step
        guard target >= (hasPrevious ? -1 : 0), target <= (hasNext ? pages.count : pages.count - 1) else { return }
        if animated {
            withAnimation(.easeInOut(duration: 0.3)) { page = target }
        } else {
            page = target
        }
    }

    /// Нажатие на слово в середине страницы — карточка слова
    /// false — под пальцем нет слова
    @discardableResult
    private func translate(at location: CGPoint, page index: Int, textWidth: CGFloat) -> Bool {
        guard let layout = layout(page: index, textWidth: textWidth),
              let character = layout.index(at: textPoint(location), exact: true),
              let word = layout.word(at: character),
              let position = layout.paragraphPosition(of: word),
              let url = URL(string: "wlword://w/\(position.paragraph)/\(position.range.location)/\(position.range.length)") else { return false }
        onTap(url)
        return true
    }

    /// Страницы — в фоне; запас в полстроки снизу: SwiftUI и TextKit могут разойтись на пиксель-другой
    private func paginate(_ size: CGSize) async {
        // Открыта панель выделения, а ширина та же — это клавиатура (вписывают перевод) сжала экран по высоте:
        // страницы не пересчитываем, иначе страница сменится и выделение со своей панелью пропадут
        if selection != nil, !pages.isEmpty, abs(size.width - paginatedWidth) < 1 { return }
        let plain = plainParagraphs, font = readerFont, fontSize = fontSize, lineSpacing = lineSpacing
        let height = size.height - fontSize * 0.6
        let result = await Task.detached(priority: .userInitiated) {
            ReaderPaginator.pages(paragraphs: plain, font: font.uiFont(size: fontSize), lineSpacing: lineSpacing,
                                  size: CGSize(width: size.width, height: height))
        }.value
        // Размер уже сменился (поворот экрана) — этот расчёт устарел, его страницы не подставлять
        guard !result.isEmpty, !Task.isCancelled else { return }
        // Место чтения — начало открытой страницы: абзац и символ в нём, чтобы после поворота экрана остаться на том же тексте
        let keepSegment = pages.isEmpty ? nil : pages[safe: page]?.first
        let keep = keepSegment?.paragraph ?? startParagraph
        let opening = pages.isEmpty
        isSettingPage = true
        paginatedWidth = size.width
        inkLayouts.layouts.removeAll()
        pages = result
        defer { reportPageParagraphs() }
        // Глава открыта поиском — сразу страница с найденным словом, а не начало абзаца
        if opening, mark.paragraph == startParagraph, let target = markedPage() {
            page = target
        } else {
            page = result.firstIndex { segments in
                segments.contains { segment in
                    guard segment.paragraph == keep else { return false }
                    guard let keepSegment else { return true }
                    return keepSegment.range.location >= segment.range.location && keepSegment.range.location < NSMaxRange(segment.range)
                }
            } ?? result.firstIndex { $0.contains { $0.paragraph == keep } } ?? 0
        }
    }

    private func followSpeech() {
        guard speech.isPlaying || speech.isFollowingRecording, let paragraph = speech.paragraph else { return }
        let location = speech.word?.location ?? 0
        guard let target = pages.firstIndex(where: { segments in
            segments.contains { $0.paragraph == paragraph && location >= $0.range.location && location < NSMaxRange($0.range) }
        }), target != page else { return }
        if animated {
            withAnimation(.easeInOut(duration: 0.3)) { page = target }
        } else {
            page = target
        }
    }
}

/// Кусок абзаца на странице; читаемый вслух — с фоном, произносимое слово — жёлтым
private struct ReaderPageSegment: View {
    let segment: ReaderPaginator.Segment
    let text: AttributedString
    let font: Font
    let textColor: Color
    let lineSpacing: CGFloat
    let hyphenation: Bool
    let uiFont: UIFont
    let speech: ReaderSpeech
    let mark: ReaderMark
    /// Выделенное долгим нажатием — в символах этого куска
    let selected: NSRange?
    /// Места заметок в этом абзаце: подсвечиваются
    var noted: [NoteMark] = []

    var body: some View {
        let isReading = speech.paragraph == segment.paragraph
        let sliced = slice(highlighting: isReading, marked: mark.paragraph == segment.paragraph ? mark.range : nil)
        Group {
            if hyphenation {
                HyphenatedLabel(text: sliced, font: uiFont, color: UIColor(textColor), lineSpacing: lineSpacing)
            } else {
                Text(sliced)
                    .font(font)
                    .foregroundColor(textColor)
                    .lineSpacing(lineSpacing)
            }
        }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isReading {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(textColor.opacity(0.06))
                        .padding(-6)
                }
            }
    }

    private func slice(highlighting: Bool, marked: NSRange?) -> AttributedString {
        guard let range = Range(segment.range, in: text) else { return text }
        var result = AttributedString(text[range])
        // Нажатия на страницах разбирает сама страница — ссылки у слов не нужны
        result.link = nil
        for place in noted {
            let visible = NSIntersectionRange(place.range, segment.range)
            guard visible.length > 0 else { continue }
            let local = NSRange(location: visible.location - segment.range.location, length: visible.length)
            if let noteRange = Range(local, in: result) {
                result[noteRange].backgroundColor = place.color
            }
        }
        if let selected, let selectedRange = Range(selected, in: result) {
            result[selectedRange].backgroundColor = Color.accentColor.opacity(0.28)
        }
        // Предложение, перенесённое на другую страницу, — подсвечиваем его часть на этой странице
        if highlighting, let word = speech.word, let visible = word.intersection(segment.range), visible.length > 0 {
            let local = NSRange(location: visible.location - segment.range.location, length: visible.length)
            if let wordRange = Range(local, in: result) {
                result[wordRange].backgroundColor = Color.yellow.opacity(0.45)
            }
        }
        if !mark.pageQuery.isEmpty {
            for found in BookSearch.ranges(of: mark.pageQuery, in: String(text.characters)) {
                let visible = NSIntersectionRange(found, segment.range)
                guard visible.length > 0 else { continue }
                let local = NSRange(location: visible.location - segment.range.location, length: visible.length)
                if let foundRange = Range(local, in: result) { result[foundRange].backgroundColor = ReaderMark.color }
            }
        }
        if let marked {
            let local = NSRange(location: marked.location - segment.range.location, length: marked.length)
            if local.location >= 0, NSMaxRange(local) <= segment.range.length, let markRange = Range(local, in: result) {
                result[markRange].backgroundColor = ReaderMark.color
            }
        }
        return result
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// Раскладки страниц для рисунков: класс, а не словарь в @State — заполняется во время отрисовки
final class InkLayoutCache {
    var layouts: [Int: ReaderPageLayout] = [:]
}

/// Листание страниц системным UIPageViewController: сдвигом или с загибом, как в бумажной книге.
/// Страницы — SwiftUI-виды; номер страницы общий для свайпа, нажатий у края и чтения вслух
struct PageCurlView: UIViewControllerRepresentable {
    @Binding var page: Int
    let range: ClosedRange<Int>
    /// true — загиб страницы, false — сдвиг
    let curl: Bool
    /// false — без анимации: свайп не тянет страницу, смена мгновенная
    var animated = true
    let background: UIColor
    /// Идёт выделение текста — страница не листается
    var isLocked = false
    let content: (Int) -> AnyView

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let controller = UIPageViewController(transitionStyle: curl ? .pageCurl : .scroll, navigationOrientation: .horizontal)
        if curl { controller.isDoubleSided = false }
        controller.dataSource = context.coordinator
        controller.delegate = context.coordinator
        controller.view.backgroundColor = background
        controller.setViewControllers([context.coordinator.host(page)], direction: .forward, animated: false)
        // Нажатия у края разбирает сама страница — системные отключаем, иначе страница перелистнётся дважды
        controller.gestureRecognizers.filter { $0 is UITapGestureRecognizer }.forEach { $0.isEnabled = false }
        return controller
    }

    func updateUIViewController(_ controller: UIPageViewController, context: Context) {
        context.coordinator.parent = self
        controller.view.backgroundColor = background
        // Выделяют текст — листание стоит: у загиба — его жесты, у сдвига — прокрутка внутри
        controller.gestureRecognizers.filter { !($0 is UITapGestureRecognizer) }.forEach { $0.isEnabled = !isLocked }
        controller.view.subviews.compactMap { $0 as? UIScrollView }.forEach { $0.isScrollEnabled = !isLocked }
        guard let current = controller.viewControllers?.first as? PageHost else { return }
        if current.index == page {
            current.rootView = content(page)
            current.view.backgroundColor = background
        } else if !context.coordinator.isTurning {
            controller.setViewControllers([context.coordinator.host(page)],
                                          direction: page > current.index ? .forward : .reverse, animated: animated)
        }
    }

    final class PageHost: UIHostingController<AnyView> {
        var index = 0
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: PageCurlView
        /// Палец ведёт страницу — номер меняет сам UIPageViewController
        var isTurning = false

        init(_ parent: PageCurlView) { self.parent = parent }

        func host(_ index: Int) -> PageHost {
            let host = PageHost(rootView: parent.content(index))
            host.index = index
            host.view.backgroundColor = parent.background
            return host
        }

        func pageViewController(_ controller: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
            guard !parent.isLocked, parent.animated, let index = (viewController as? PageHost)?.index, parent.range.contains(index - 1) else { return nil }
            return host(index - 1)
        }

        func pageViewController(_ controller: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
            guard !parent.isLocked, parent.animated, let index = (viewController as? PageHost)?.index, parent.range.contains(index + 1) else { return nil }
            return host(index + 1)
        }

        func pageViewController(_ controller: UIPageViewController, willTransitionTo pendingViewControllers: [UIViewController]) {
            isTurning = true
        }

        func pageViewController(_ controller: UIPageViewController, didFinishAnimating finished: Bool,
                                previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            isTurning = false
            if completed, let index = (controller.viewControllers?.first as? PageHost)?.index {
                parent.page = index
            }
        }
    }
}

/// Текст с переносами по слогам: SwiftUI Text их не делает, поэтому — UILabel с той же раскладкой, что при делении на страницы
private struct HyphenatedLabel: UIViewRepresentable {
    let text: AttributedString
    let font: UIFont
    let color: UIColor
    let lineSpacing: CGFloat

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.isUserInteractionEnabled = false
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.hyphenationFactor = 1
        // Цвета и линии SwiftUI-текста (подсветка слова при озвучке, выделение, правила чтения) при переводе
        // в NSAttributedString теряются — переносим их по кускам сами
        let result = NSMutableAttributedString(string: String(text.characters),
                                               attributes: [.font: font, .paragraphStyle: style, .languageIdentifier: "en",
                                                            .foregroundColor: color])
        for run in text.runs {
            let range = NSRange(run.range, in: text)
            if let value = run.foregroundColor { result.addAttribute(.foregroundColor, value: UIColor(value), range: range) }
            if let value = run.backgroundColor { result.addAttribute(.backgroundColor, value: UIColor(value), range: range) }
            // Линии правил чтения несёт метка PhonicsLine (из Text.LineStyle узор и цвет не прочитать)
            if let mark = run[PhonicsLineKey.self] {
                let patterns: [NSUnderlineStyle] = [.single, .single.union(.patternDash), .single.union(.patternDot), .single.union(.patternDashDot)]
                let key: NSAttributedString.Key = mark.strike ? .strikethroughStyle : .underlineStyle
                let colorKey: NSAttributedString.Key = mark.strike ? .strikethroughColor : .underlineColor
                result.addAttribute(key, value: (mark.strike ? NSUnderlineStyle.single : patterns[min(mark.pattern, 3)]).rawValue, range: range)
                result.addAttribute(colorKey, value: UIColor(Color(hex: mark.color)), range: range)
            } else if run.underlineStyle != nil {
                result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            }
            // Полужирный (исключения) и курсив (разговорные формы)
            if let intent = run.inlinePresentationIntent {
                var traits: UIFontDescriptor.SymbolicTraits = []
                if intent.contains(.stronglyEmphasized) { traits.insert(.traitBold) }
                if intent.contains(.emphasized) { traits.insert(.traitItalic) }
                if let descriptor = font.fontDescriptor.withSymbolicTraits(traits) {
                    result.addAttribute(.font, value: UIFont(descriptor: descriptor, size: font.pointSize), range: range)
                }
            }
        }
        label.attributedText = result
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UILabel, context: Context) -> CGSize? {
        let width = proposal.width ?? 320
        uiView.preferredMaxLayoutWidth = width
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(size.height))
    }
}

private extension NSAttributedString.Key {
    nonisolated static let languageIdentifier = NSAttributedString.Key("NSLanguage")
}

/// «Ручка» выделения в прокрутке: у начала — точка сверху, у конца — снизу
struct ReaderSelectionHandle: View {
    let height: CGFloat
    let dotOnTop: Bool

    var body: some View {
        VStack(spacing: 0) {
            if dotOnTop { Circle().frame(width: 10, height: 10) }
            Rectangle().frame(width: 2, height: height)
            if !dotOnTop { Circle().frame(width: 10, height: 10) }
        }
        .frame(width: 10)
        .foregroundColor(.accentColor)
    }
}
