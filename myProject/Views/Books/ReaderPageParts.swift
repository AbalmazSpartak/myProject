import SwiftUI
import UIKit
import PencilKit

/// Кусок абзаца на странице; читаемый вслух — с фоном, произносимое слово — жёлтым
struct ReaderPageSegment: View {
    let segment: ReaderPaginator.Segment
    let text: AttributedString
    let font: Font
    let textColor: Color
    let lineSpacing: CGFloat
    let hyphenation: Bool
    /// Красная строка, межбуквенный интервал, выравнивание (Настройки → Макет)
    var paragraphStyle = ReaderParagraphStyle.standard
    let uiFont: UIFont
    let speech: ReaderSpeech
    let mark: ReaderMark
    /// Выделенное долгим нажатием — в символах этого куска
    let selected: NSRange?
    /// Места заметок в этом абзаце: подсвечиваются
    var noted: [NoteMark] = []
    /// Страница соседней главы на краю при листании: чтение вслух и поиск — в открытой главе, их не подсвечиваем
    var isPreview = false
    /// Картинки книги и место под картинку (ширина текста, самая большая высота) — как при делении на страницы
    var figures: ReaderFigures = .none
    var figureBox: CGSize = .zero
    var background: Color = .clear

    var body: some View {
        if let id = figures.id(of: text) {
            ReaderFigureView(url: figures.url(id), info: figures.info[id],
                             size: figures.size(id, width: figureBox.width, maxHeight: figureBox.height),
                             background: background, textColor: textColor)
        } else {
            textBody
        }
    }

    @ViewBuilder
    private var textBody: some View {
        let isReading = !isPreview && speech.paragraph == segment.paragraph
        let sliced = slice(highlighting: isReading, marked: !isPreview && mark.paragraph == segment.paragraph ? mark.range : nil)
        Group {
            // Переносы, красную строку и выравнивание по ширине текст SwiftUI не умеет — тогда UILabel с той же раскладкой
            if hyphenation || !paragraphStyle.isStandard {
                ReaderTextLabel(text: sliced, font: shownUIFont, color: UIColor(textColor),
                                style: paragraphStyle.paragraphStyle(lineSpacing: lineSpacing, hyphenation: hyphenation ? 1 : 0,
                                                                     paragraphSpacing: 0, firstLine: segment.range.location == 0,
                                                                     block: isBlock),
                                kern: paragraphStyle.kern)
            } else {
                Text(sliced)
                    .font(isBlock ? Font(shownUIFont as CTFont) : font)
                    .foregroundColor(textColor)
                    .lineSpacing(lineSpacing)
            }
        }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topLeading) { wavyMarks }
            .background {
                if isReading {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(textColor.opacity(0.06))
                        .padding(-6)
                }
            }
    }

    /// Машинописный абзац (письмо, адрес) — своим шрифтом, как и при делении на страницы
    private var isBlock: Bool { ReaderBlock.isBlock(String(text.characters)) }
    private var shownUIFont: UIFont { isBlock ? ReaderBlock.font(base: uiFont) : uiFont }

    /// Волнистый маркер: раскладка TextKit только этого куска — по всей странице она расходится с текстом
    /// (заголовки глав, отступы абзацев), а внутри куска строки совпадают
    @ViewBuilder
    private var wavyMarks: some View {
        let marks = noted.filter { $0.style == .wavy && NSIntersectionRange($0.range, segment.range).length > 0 }
        if !marks.isEmpty {
            GeometryReader { proxy in
                let layout = ReaderPageLayout(segments: [ReaderPaginator.Segment(paragraph: 0, range: segment.range)],
                                              paragraphs: [String(text.characters)], font: uiFont, lineSpacing: lineSpacing,
                                              width: proxy.size.width, hyphenationFactor: hyphenation ? 1 : 0,
                                              paragraph: paragraphStyle)
                let lines = marks.flatMap { mark in
                    layout.pageRanges(paragraph: 0, range: mark.range).flatMap { range in
                        layout.underlines(of: range).map { ($0.from, $0.to, $0.y, mark.lineColor) }
                    }
                }
                WavyUnderlines(lines: lines, font: shownUIFont)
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
                place.apply(to: &result[noteRange])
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
        if !isPreview, !mark.pageQuery.isEmpty {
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

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// Раскладки страниц для рисунков: класс, а не словарь в @State — заполняется во время отрисовки
final class InkLayoutCache {
    var layouts: [Int: ReaderPageLayout] = [:]
}

/// Настоящий верх каждого куска абзаца на странице (страница → кусок → y) — для выделения.
/// Обычный объект: замер не перерисовывает страницу
final class ShownSegmentTops {
    var pages: [Int: [Int: CGFloat]] = [:]

    func tops(page: Int, count: Int) -> [CGFloat]? {
        guard let measured = pages[page] else { return nil }
        let list = (0..<count).compactMap { measured[$0] }
        return list.count == count ? list : nil
    }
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
    /// Страницу сменила сама читалка (поиск, чтение вслух) — без анимации листания
    var jumps = false
    /// Метка разбивки главы на страницы: сменилась (новый шрифт, размер, интервал) — номер страницы
    /// меняется вместе с ней, и это не листание: новая страница ставится сразу
    var layoutKey = ""
    let content: (Int) -> AnyView

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let controller = UIPageViewController(transitionStyle: curl ? .pageCurl : .scroll, navigationOrientation: .horizontal)
        if curl { controller.isDoubleSided = false }
        controller.dataSource = context.coordinator
        controller.delegate = context.coordinator
        controller.view.backgroundColor = background
        controller.setViewControllers([context.coordinator.host(page)], direction: .forward, animated: false)
        context.coordinator.layoutKey = layoutKey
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
        let relaid = context.coordinator.layoutKey != layoutKey
        context.coordinator.layoutKey = layoutKey
        guard let current = controller.viewControllers?.first as? PageHost else { return }
        if current.index == page {
            current.rootView = content(page)
            current.view.backgroundColor = background
        } else if !context.coordinator.isTurning {
            controller.setViewControllers([context.coordinator.host(page)],
                                          direction: page > current.index ? .forward : .reverse, animated: animated && !jumps && !relaid)
        }
    }

    final class PageHost: UIHostingController<AnyView> {
        var index = 0
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: PageCurlView
        /// Палец ведёт страницу — номер меняет сам UIPageViewController
        var isTurning = false
        /// Разбивка, под которую стоит открытая страница
        var layoutKey = ""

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

/// Текст с переносами по слогам, красной строкой или по ширине: SwiftUI Text их не делает, поэтому — UILabel
/// с той же раскладкой, что при делении на страницы
struct ReaderTextLabel: UIViewRepresentable {
    let text: AttributedString
    let font: UIFont
    let color: UIColor
    let style: NSParagraphStyle
    var kern: CGFloat = 0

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
        // Цвета и линии SwiftUI-текста (подсветка слова при озвучке, выделение, правила чтения) при переводе
        // в NSAttributedString теряются — переносим их по кускам сами
        let result = NSMutableAttributedString(string: String(text.characters),
                                               attributes: [.font: font, .paragraphStyle: style, .languageIdentifier: "en",
                                                            .foregroundColor: color])
        if kern != 0 { result.addAttribute(.kern, value: kern, range: NSRange(location: 0, length: result.length)) }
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
            // Курсив (разговорные формы); полужирный в подсветке больше не используется, но поддержан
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
