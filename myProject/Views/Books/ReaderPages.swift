import SwiftUI
import UIKit
import PencilKit

/// Глава по страницам: листается свайпом или нажатием у края, со сдвигом.
/// С первой страницы назад — предыдущая глава, с последней вперёд — следующая
struct ReaderPagedText: View, Equatable {
    @AppStorage(ReaderSettings.hyphenationKey) var hyphenation = false
    let chapterID: Int
    let paragraphs: [AttributedString]
    let plainParagraphs: [String]
    let readerFont: ReaderTypeface
    let fontSize: CGFloat
    let textColor: Color
    let lineSpacing: CGFloat
    /// Красная строка, межбуквенный интервал, выравнивание (Настройки → Макет)
    var paragraphStyle = ReaderParagraphStyle.standard
    /// Поля и нижняя строка (Настройки → Макет)
    var pageSetup = ReaderPageSetup()
    /// Доля прочитанного от всей книги по абзацу главы — для номера страницы «Процент книги»
    var bookFraction: (Int) -> Double = { _ in 0 }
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
    /// Есть ли сейчас выделение (панель выделения на экране) — кот в домике в это время прячется
    var onSelectionChange: (Bool) -> Void = { _ in }
    /// «Заметка» из панели выделения: выделенный текст и абзац главы
    var onNote: (String, Int, NSRange) -> Void = { _, _, _ in }
    /// Маркер из меню выделения: текст, абзац главы, место, цвет и вид; корзина — убрать; поиск выделенного по книге
    var onHighlight: (String, Int, NSRange, NoteColor, NoteStyle) -> Void = { _, _, _, _, _ in }
    var onRemoveHighlight: (Int, NSRange) -> Void = { _, _ in }
    var onSearch: (String) -> Void = { _ in }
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
    /// «Нарисовать» из панели выделения: выделенный текст, абзац главы и место в нём
    var onSketch: (String, Int, NSRange) -> Void = { _, _, _ in }
    /// Нажали значок рукописной заметки на полях
    var onOpenSketch: (UUID) -> Void = { _ in }
    /// Готовые главы: свои страницы — туда, соседние главы — делятся заранее и видны на краях при листании
    var chapterCache: ReaderChapterCache?
    /// Глава пересобрана (статусы слов) — перерисовать страницы на месте
    var linkedVersion = 0
    /// Глава открыта листанием назад — с последней страницы
    var startsAtEnd = false
    /// Абзацы другой главы книги — делить соседние главы заранее
    var plainChapter: (Int) -> [String]? = { _ in nil }
    /// Картинки книги (схемы со сканов) и нажатие на картинку — открыть её крупно
    var figures: ReaderFigures = .none
    var onFigure: (Int) -> Void = { _ in }
    /// Автопрокрутка: шторка поверх страницы, страницы листаются сами
    var autoScroll: ReaderAutoScroll?

    /// Страницы могут прийти готовыми (из chapterCache) — тогда глава открывается сразу, без загрузки
    @State var pages: [[ReaderPaginator.Segment]] = []
    @State var page = 0
    /// Размер и шрифт, под которые поделены pages
    @State var paginatedKey = ""
    /// Нажатие на страницу: где и когда началось, сдвинулся ли палец (тогда это свайп), сработало ли долгое
    @State var press: (start: Date, location: CGPoint, moved: Bool, long: Bool)?
    @State var longPress: Task<Void, Never>?

    /// Выделение текста долгим нажатием: страница, выделенные символы и слово, с которого начали
    @State var selection: (page: Int, range: NSRange, anchor: NSRange)?
    @State var selectionLayout: ReaderPageLayout?
    /// «Перевести» в меню выделения открыло прежнюю панель внизу
    @State var selectionPanelOpen = false
    /// Выделяют под быстрое действие — меню выделения не показывать: оно мелькало бы, пока действие срабатывает.
    /// Действие не вышло — снова false, и меню появляется
    @State var isQuickSelection = false
    /// Что сейчас тянет палец: продолжение долгого нажатия или одна из «ручек»
    @State var dragMode: DragMode?
    /// Где палец, пока выделяют, — над ним лупа
    @State var fingerLocation: CGPoint?
    /// Страницу открыла сама читалка (разбивка на страницы), а не читатель — шапку не прятать
    @State var isSettingPage = false
    /// Ширина, под которую страницы разбиты в последний раз
    @State var paginatedWidth: CGFloat = 0
    /// Самая большая высота картинки на странице — та же, что при делении на страницы
    @State var figureMaxHeight: CGFloat = 0
    /// Раскладки страниц с рисунками — чтобы не считать TextKit заново при каждой перерисовке
    @State var inkLayouts = InkLayoutCache()
    @State var shownTops = ShownSegmentTops()
    /// Место, которое держится при пересчёте страниц (шрифт, размер, интервал): начало страницы, открытой читателем.
    /// Не обновляется самим пересчётом — иначе каждая смена шрифта сдвигала бы текст назад
    @State var keptPlace: ReaderPaginator.Segment?

    enum DragMode { case extend, start, end }

    /// Доля ширины у каждого края, где нажатие листает
    static let edgeZone: CGFloat = 0.25

    /// Поля страницы: текст — от left/top, нижняя строка — в поле снизу
    var leftPadding: CGFloat { pageSetup.left }
    var rightPadding: CGFloat { pageSetup.right }
    var topPadding: CGFloat { pageSetup.top }
    var footerHeight: CGFloat { pageSetup.bottom }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.chapterID == rhs.chapterID && lhs.paragraphs.count == rhs.paragraphs.count && lhs.readerFont == rhs.readerFont
            && lhs.fontSize == rhs.fontSize && lhs.textColor == rhs.textColor && lhs.lineSpacing == rhs.lineSpacing
            && lhs.curl == rhs.curl && lhs.animated == rhs.animated && lhs.background == rhs.background && lhs.bookTitle == rhs.bookTitle
            && lhs.bottomInset == rhs.bottomInset && lhs.language == rhs.language && lhs.bookmarked == rhs.bookmarked && lhs.noted == rhs.noted
            && lhs.isDrawing == rhs.isDrawing && lhs.ink == rhs.ink && lhs.sketches == rhs.sketches
            && lhs.linkedVersion == rhs.linkedVersion && lhs.paragraphStyle == rhs.paragraphStyle && lhs.pageSetup == rhs.pageSetup
            && lhs.figures == rhs.figures
    }

    /// Страница, где начинается абзац
    static func startPage(in pages: [[ReaderPaginator.Segment]], paragraph: Int) -> Int {
        pages.firstIndex { $0.contains { $0.paragraph == paragraph } } ?? 0
    }

    /// Размер и шрифт, под которые делят страницы: сменились — делить заново
    func pageKey(_ size: CGSize) -> String {
        "\(Int(size.width))x\(Int(size.height))-\(readerFont.id)-\(fontSize)-\(lineSpacing)-\(hyphenation)-\(paragraphStyle.id)"
    }

    var body: some View {
        GeometryReader { proxy in
            let textSize = CGSize(width: proxy.size.width - leftPadding - rightPadding,
                                  height: proxy.size.height - topPadding - footerHeight)
            ZStack(alignment: .bottom) {
                if pages.isEmpty {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // Сдвиг и загиб — системный UIPageViewController: только у него листание надёжно выключается,
                    // пока выделяют текст (у TabView .scrollDisabled страницу не держал — проверено на iPhone)
                    PageCurlView(page: $page, range: (hasPrevious ? -1 : 0)...(hasNext ? pages.count : pages.count - 1),
                                 curl: curl, animated: animated, background: UIColor(background), isLocked: selection != nil || isDrawing,
                                 jumps: isSettingPage, layoutKey: paginatedKey) { index in
                        AnyView(pageContent(index, width: proxy.size.width, textWidth: textSize.width))
                    }
                    .id("\(curl)-\(animated)")
                    if let autoScroll {
                        autoScrollCurtain(autoScroll, width: proxy.size.width, textWidth: textSize.width, height: proxy.size.height)
                    }
                    if isDrawing, let inkController {
                        drawingPanel(inkController)
                    } else {
                        footer
                            .frame(height: footerHeight)
                            .allowsHitTesting(false)
                    }
                    // Палец отпустили — меню у выделенного; «Перевести» — панель внизу: перевод, озвучка, копирование, в словарь
                    if let selection, press == nil, let layout = selectionLayout, !selectionPanelOpen, !isQuickSelection {
                        selectionMenu(layout: layout, selected: selection.range, height: proxy.size.height)
                    }
                    if let selection, press == nil, let layout = selectionLayout, selectionPanelOpen {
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
            .task(id: pageKey(textSize)) {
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
            autoScroll?.restartPage()
            if page == -1 { onPrevious(); return }
            if page == pages.count, hasNext { onNext(); return }
            // Место — первый абзац, который НАЧИНАЕТСЯ на странице: книга открывается на странице, где абзац начинается,
            // а хвост прошлого абзаца сверху вёл на страницу назад. Абзац во всю страницу — его и запоминаем
            if let segments = pages[safe: page], let first = segments.first {
                onVisible(segments.first { $0.range.location == 0 }?.paragraph ?? first.paragraph)
            }
            reportPageParagraphs()
            if isSettingPage { isSettingPage = false } else {
                // Читатель перелистнул сам — при следующем пересчёте держим начало новой страницы
                keptPlace = nil
                onPageTurn()
            }
        }
        // Автопрокрутка: страница «прочитана» — следующая. Глава только открылась или поделилась — счёт с начала страницы
        .task(id: autoScrollKey) { await runAutoScroll() }
        .onChange(of: pages.isEmpty) { _, empty in if !empty { autoScroll?.restartPage() } }
        .onAppear { autoScroll?.restartPage() }
        .onChange(of: selection == nil) { _, none in
            onSelectionChange(!none)
            if none { selectionPanelOpen = false }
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

    func reportPageParagraphs() {
        guard let segments = pages[safe: page], let first = segments.first?.paragraph, let last = segments.last?.paragraph else { return }
        onPageParagraphs(first...last)
        inkController?.pageText = String(localized: "стр. \(page + 1) из \(pages.count)")
    }

    /// Страница с найденным словом: абзац и место слова в нём
    func markedPage() -> Int? {
        guard let paragraph = mark.paragraph else { return nil }
        let location = mark.range?.location ?? 0
        return pages.firstIndex { segments in
            segments.contains { $0.paragraph == paragraph && location >= $0.range.location && location < NSMaxRange($0.range) }
        }
    }

    /// Страница целиком: -1 и pages.count — переходы в соседние главы
    @ViewBuilder
    func pageContent(_ index: Int, width: CGFloat, textWidth: CGFloat) -> some View {
        // Края — соседние главы: их настоящая страница, если уже готова, иначе — надпись
        if index == -1 {
            if let preview = neighborPage(chapterID - 1, last: true) {
                previewPage(preview.segments, paragraphs: preview.paragraphs)
            } else {
                edgePage(String(localized: "‹ Предыдущая глава"))
            }
        } else if index == pages.count {
            if let preview = neighborPage(chapterID + 1, last: false) {
                previewPage(preview.segments, paragraphs: preview.paragraphs)
            } else {
                edgePage(String(localized: "Следующая глава ›"))
            }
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
                .gesture(pressGesture(page: index, width: width, textWidth: textWidth))
        }
    }


    /// Нижняя строка: номер страницы (или процент книги, или сколько осталось в главе), время, заряд
    @ViewBuilder
    private var footer: some View {
        if pageSetup.hasFooter, !pages.isEmpty {
            let first = pages[safe: page]?.first?.paragraph ?? 0
            ReaderPageFooter(setup: pageSetup, page: page, pageCount: pages.count, bookFraction: bookFraction(first), color: textColor)
                .padding(.leading, leftPadding)
                .padding(.trailing, rightPadding)
        }
    }

    /// Меню под выделенным, а если внизу не помещается — над ним
    private func selectionMenu(layout: ReaderPageLayout, selected: NSRange, height: CGFloat) -> some View {
        let first = layout.shownRect(of: selected.location)
        let last = layout.shownRect(of: NSMaxRange(selected) - 1)
        let below = topPadding + last.maxY + 18
        let above = topPadding + first.minY - 18 - ReaderSelectionMenu.height
        let top = below + ReaderSelectionMenu.height <= height - bottomInset - 8 ? below : max(8, above)
        return ReaderSelectionMenu(layout: layout, selected: selected, noted: noted, language: language,
                                   onHighlight: onHighlight, onRemoveHighlight: onRemoveHighlight,
                                   onNote: onNote, onSketch: onSketch, onSearch: onSearch,
                                   onTranslate: { withAnimation(.easeOut(duration: 0.2)) { selectionPanelOpen = true } },
                                   onClose: { clearSelection() })
            .padding(.horizontal, 12)
            .padding(.top, top)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .transition(.opacity)
    }
}
