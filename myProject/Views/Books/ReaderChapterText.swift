import SwiftUI

/// Текст главы. Отдельно от читалки и сравнивается по содержимому: при прокрутке перерисовывается только он,
/// а шапка, шторки и вся читалка — нет
struct ReaderChapterText<Navigation: View>: View, Equatable {
    /// Система координат текста главы (внутри прокрутки): в ней — начало каждого абзаца
    private static var contentSpace: String { "readerChapterContent" }
    let chapterID: Int
    let paragraphs: [AttributedString]
    let font: Font
    let textColor: Color
    let lineSpacing: CGFloat
    let startParagraph: Int
    let speech: ReaderSpeech
    let mark: ReaderMark
    /// Перевод под абзацами; пусто — не показывать
    let translations: [String?]
    let translationFont: Font
    let onShiftTranslation: (Int, Int) -> Void
    let bookmarked: Set<Int>
    /// true — читают дальше вниз (шапку спрятать), false — вернулись вверх (показать)
    let onScrollDirection: (Bool) -> Void
    let onVisible: (Int) -> Void
    let onTap: (URL) -> Void
    /// Выделение долгим нажатием, как на страницах: тексты абзацев, шрифт для раскладки и всё для панели выделения
    let plainParagraphs: [String]
    let uiFont: UIFont
    /// Красная строка, межбуквенный интервал, выравнивание (Настройки → Макет)
    var paragraphStyle = ReaderParagraphStyle.standard
    let bookTitle: String
    let language: String
    let passage: (Int, NSRange) -> BookPassage?
    let onSelectionStart: () -> Void
    /// Выделение снято — читалка возвращает нижнюю панель
    var onSelectionEnd: () -> Void = {}
    let onNote: (String, Int, NSRange) -> Void
    /// «Нарисовать» из панели выделения
    var onSketch: ((String, Int, NSRange) -> Void)?
    /// Маркер из меню выделения: текст, абзац главы, место, цвет и вид; корзина — убрать; поиск выделенного по книге
    var onHighlight: (String, Int, NSRange, NoteColor, NoteStyle) -> Void = { _, _, _, _, _ in }
    var onRemoveHighlight: (Int, NSRange) -> Void = { _, _ in }
    var onSearch: (String) -> Void = { _ in }
    /// Заметки в абзацах главы: абзац → места и цвета маркера
    var noted: [Int: [NoteMark]] = [:]
    /// Мини-плеер и нижняя строка лежат поверх списка: конец главы с кнопками не должен оказаться под ними
    var bottomInset: CGFloat = 0
    /// Высота мини-плеера (0 — его нет): панель выделения встаёт на место нижней строки, над плеером
    var panelInset: CGFloat = 0
    /// Картинки книги (схемы со сканов): абзац-картинка во всю ширину текста, нажатие — открыть крупно
    var figures: ReaderFigures = .none
    var background: Color = .clear
    var onFigure: (Int) -> Void = { _ in }
    /// Автопрокрутка: текст плавно едет вверх; дошли до конца главы — onAutoScrollEnd
    var autoScroll: ReaderAutoScroll?
    var onAutoScrollEnd: () -> Void = {}
    @ViewBuilder let navigation: () -> Navigation

    /// Куда на экране поставить абзац. Только по высоте: по ширине — середина к середине (абзац во всю ширину текста).
    /// С x: 0 прокрутка ставила к краю экрана левый край абзаца, и весь текст уезжал влево на поле страницы
    private static func anchor(y: CGFloat) -> UnitPoint { UnitPoint(x: 0.5, y: y) }

    /// Видимые абзацы — в обычном объекте, а не в @State: их смена при прокрутке не перерисовывает главу
    @State private var visible = VisibleParagraphs()
    /// Откуда началось движение в одну сторону — шапка меняется, когда ушли от него на 40 точек
    @State private var scrollAnchor = ScrollAnchor()
    /// Выделенное долгим нажатием: абзац, символы и слово, с которого начали. Выделяется внутри одного абзаца
    @State private var selection: (paragraph: Int, range: NSRange, anchor: NSRange)?
    @State private var selectionLayout: ReaderPageLayout?
    /// «Перевести» в меню выделения открыло прежнюю панель внизу
    @State private var selectionPanelOpen = false
    /// Выделяют под быстрое действие — меню выделения не показывать: оно мелькало бы, пока действие срабатывает.
    /// Действие не вышло — снова false, и меню появляется
    @State private var isQuickSelection = false
    /// Что тянет палец: продолжение долгого нажатия или одна из «ручек»; пока тянет — прокрутка выключена
    @State private var dragMode: SelectionDrag?
    /// Ширина текста абзаца: по ней строится раскладка для нажатий
    @State private var textWidth: CGFloat = 0
    /// Нажатие: в обычном объекте — его смена при прокрутке не должна перерисовывать главу
    @State private var touch = TouchState()

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.chapterID == rhs.chapterID && lhs.paragraphs.count == rhs.paragraphs.count
            && lhs.font == rhs.font && lhs.textColor == rhs.textColor && lhs.lineSpacing == rhs.lineSpacing
            && lhs.translations.count == rhs.translations.count && lhs.bookmarked == rhs.bookmarked
            && lhs.bottomInset == rhs.bottomInset && lhs.panelInset == rhs.panelInset && lhs.noted == rhs.noted
            && lhs.paragraphStyle == rhs.paragraphStyle && lhs.figures == rhs.figures && lhs.background == rhs.background
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(paragraphs.indices, id: \.self) { index in
                        Group {
                            if let figure = figures.id(of: paragraphs[index]) {
                                figureRow(figure)
                            } else {
                                paragraphRow(index)
                            }
                        }
                        .id(index)
                        // Где абзац начинается в тексте главы: по этому место чтения — первый абзац, чьё начало на экране
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.contentSpace)).minY } action: {
                            visible.tops[index] = $0
                        }
                    }
                    navigation()
                        .padding(.top, 20)
                }
                .scrollTargetLayout()
                .padding(.horizontal, 22)
                .padding(.top, 18)
                .padding(.bottom, 18 + bottomInset)
                .coordinateSpace(.named(Self.contentSpace))
                .background {
                    if let autoScroll, autoScroll.isOn {
                        ReaderAutoScrollDriver(autoScroll: autoScroll, isRunning: autoScroll.isRunning,
                                               pointsPerCharacter: autoScrollPointsPerCharacter, onEnd: onAutoScrollEnd)
                    }
                }
            }
            .scrollDisabled(dragMode != nil)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 - 44 }
            .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.01) { ids in
                visible.ids = ids
            }
            // Верх видимой части текста и высота экрана — для выбора абзаца, с которого читают
            .onScrollGeometryChange(for: CGRect.self, of: {
                CGRect(x: 0, y: $0.contentOffset.y + $0.contentInsets.top, width: 0,
                       height: $0.containerSize.height - $0.contentInsets.top - $0.contentInsets.bottom)
            }) { _, area in
                visible.top = area.minY
                visible.height = area.height
            }
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { _, offset in
                // Пока есть выделение, внизу стоит его панель: нижняя строка не показывается и не прячется от прокрутки
                guard selection == nil else {
                    scrollAnchor.offset = offset
                    return
                }
                let moved = offset - scrollAnchor.offset
                if offset < 20 {
                    onScrollDirection(false)
                    scrollAnchor.offset = offset
                } else if moved > 40 {
                    onScrollDirection(true)
                    scrollAnchor.offset = offset
                } else if moved < -40 {
                    onScrollDirection(false)
                    scrollAnchor.offset = offset
                } else if (moved > 0) != scrollAnchor.goingDown {
                    // Повернули обратно — отсчёт с этого места
                    scrollAnchor.goingDown = moved > 0
                    scrollAnchor.offset = offset
                }
            }
            // Место чтения запоминаем, когда прокрутка остановилась, а не на каждом абзаце
            .onScrollPhaseChange { _, phase in
                guard phase == .idle, let top = visible.readingParagraph else { return }
                onVisible(top)
            }
            // Чтение вслух ведёт за собой: читаемый абзац — у верха экрана
            .onChange(of: speech.paragraph) { _, paragraph in
                guard let paragraph, speech.isPlaying || speech.isFollowingRecording else { return }
                withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo(paragraph, anchor: Self.anchor(y: 0.15)) }
            }
            // Найденное поиском в этой же главе — прокручиваем к нему
            .onChange(of: mark.jump) { _, _ in
                guard let paragraph = mark.paragraph else { return }
                withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo(paragraph, anchor: Self.anchor(y: 0.3)) }
            }
            .task {
                // Прокрутка к месту — после того как глава отрисовалась
                guard startParagraph > 0 else { return }
                try? await Task.sleep(for: .milliseconds(80))
                proxy.scrollTo(startParagraph, anchor: .top)
                // Абзацы выше ещё не были измерены — высоты оценочные, и первый переход промахивается; второй — по настоящим
                try? await Task.sleep(for: .milliseconds(300))
                proxy.scrollTo(startParagraph, anchor: .top)
            }
        }
        // Слова — ссылки: цвет обычного текста, нажатие открывает перевод
        .tint(textColor)
        .environment(\.openURL, OpenURLAction { url in
            // Ссылки на слова — читалке; остальные (Google Переводчик из панели выделения) — системе
            guard url.scheme == BookReaderView.wordScheme else { return .systemAction }
            onTap(url)
            return .handled
        })
        // Палец отпустили — панель с выделенным: перевод, озвучка, копирование, в словарь
        .overlay(alignment: .bottom) {
            if let selection, dragMode == nil, let layout = selectionLayout, selectionPanelOpen {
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
                    .padding(.bottom, 8 + panelInset)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    // MARK: - Выделение: долгое нажатие на слово, дальше палец или «ручки» тянут края; нажатие на слово — карточка

    private func pressGesture(paragraph index: Int) -> ReaderPress {
        ReaderPress(onChanged: { value in
                if !touch.isDown {
                    touch.isDown = true
                    touch.moved = false
                    touch.long = false
                    if let selection, selection.paragraph == index, let layout = selectionLayout {
                        // Палец у края выделения — тянем этот край
                        let point = value.startLocation
                        let first = layout.rect(of: selection.range.location)
                        let last = layout.rect(of: NSMaxRange(selection.range) - 1)
                        if hypot(point.x - first.minX, point.y - first.midY) < 34 { dragMode = .start }
                        else if hypot(point.x - last.maxX, point.y - last.midY) < 34 { dragMode = .end }
                    } else if autoScroll?.isOn != true {
                        touch.longPress?.cancel()
                        let location = value.startLocation
                        touch.longPress = Task {
                            try? await Task.sleep(for: .milliseconds(450))
                            guard !Task.isCancelled, touch.isDown, !touch.moved else { return }
                            touch.long = true
                            beginSelection(at: location, paragraph: index)
                        }
                    }
                }
                if !touch.moved, hypot(value.translation.width, value.translation.height) > 10 { touch.moved = true }
                if dragMode != nil { moveSelection(to: value.location) }
            }, onEnded: { value in
                touch.longPress?.cancel()
                let wasDragging = dragMode != nil
                let current = (moved: touch.moved, long: touch.long)
                touch.isDown = false
                dragMode = nil
                // Автопрокрутка: нажатие — пауза, слова не открываются
                if let autoScroll, autoScroll.isOn {
                    if !wasDragging, !current.moved { autoScroll.togglePause() }
                    return
                }
                // Долгое нажатие и протягивание края — выделение остаётся, под ним панель; свайп — это прокрутка.
                // Выбрано быстрое действие (кнопка в шапке) — после долгого нажатия сразу оно, без панели
                if current.long { runQuickAction() }
                guard !wasDragging, !current.long, !current.moved else { return }
                // Нажатие мимо выделения — снять его
                if selection != nil {
                    clearSelection()
                    return
                }
                tapWord(at: value.location, paragraph: index)
            }, onCancelled: {
                touch.longPress?.cancel()
                isQuickSelection = false
                touch.isDown = false
                dragMode = nil
            })
    }

    /// Обычный абзац: слова нажимаются, долгое нажатие выделяет, ленточка закладки справа
    private func paragraphRow(_ index: Int) -> some View {
        ReaderParagraph(index: index, text: paragraphs[index], font: paragraphFont(index), textColor: textColor,
                        lineSpacing: lineSpacing, paragraphStyle: paragraphStyle, uiFont: paragraphUIFont(index),
                        isBlock: isBlock(index), speech: speech, mark: mark,
                        translation: translations.indices.contains(index) ? translations[index] : nil,
                        translationFont: translationFont,
                        selected: selection?.paragraph == index ? selection?.range : nil,
                        noted: noted[index] ?? [],
                        onShiftTranslation: { onShiftTranslation(index, $0) })
            .overlay(alignment: .topLeading) { wavyMarks(paragraph: index) }
            .overlay(alignment: .topLeading) { handles(paragraph: index) }
            .overlay(alignment: .topLeading) { selectionMenu(paragraph: index) }
            // Абзац с меню — поверх следующих, иначе их текст лёг бы на меню
            .zIndex(selection?.paragraph == index ? 1 : 0)
            .contentShape(Rectangle())
            .gesture(pressGesture(paragraph: index))
            .overlay(alignment: .topTrailing) {
                if bookmarked.contains(index) {
                    BookmarkRibbon()
                        .offset(x: 18, y: -6)
                        .allowsHitTesting(false)
                }
            }
    }

    /// Абзац-картинка: во всю ширину текста (высокая — не выше полутора ширин), нажатие — открыть крупно.
    /// Размер — по своему месту в списке, а не по textWidth: та ширина приходит позже первой раскладки
    private func figureRow(_ figure: Int) -> some View {
        let aspect = min(max(figures.info[figure]?.aspect ?? 0.25, 0.04), 1.5)
        return Color.clear
            .aspectRatio(1 / aspect, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                GeometryReader { proxy in
                    ReaderFigureView(url: figures.url(figure), info: figures.info[figure],
                                     size: figures.size(figure, width: proxy.size.width, maxHeight: proxy.size.height),
                                     background: background, textColor: textColor)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { onFigure(figure) }
    }

    /// Машинописный абзац (письмо, адрес) — своим шрифтом, как на страницах
    private func paragraphFont(_ index: Int) -> Font {
        guard isBlock(index) else { return font }
        return Font(ReaderBlock.font(base: uiFont) as CTFont)
    }

    /// Высота текста на один знак: строка (с интервалом) делится на число знаков в ней — по средней ширине буквы шрифта
    private var autoScrollPointsPerCharacter: CGFloat {
        let sample = "the quick brown fox jumps over the lazy dog, "
        let letter = (sample as NSString).size(withAttributes: [.font: uiFont]).width / CGFloat(sample.count)
        let perLine = max(10, textWidth / max(letter, 1))
        return (uiFont.lineHeight + lineSpacing) / perLine
    }

    private func isBlock(_ index: Int) -> Bool {
        plainParagraphs.indices.contains(index) && ReaderBlock.isBlock(plainParagraphs[index])
    }

    private func paragraphUIFont(_ index: Int) -> UIFont { isBlock(index) ? ReaderBlock.font(base: uiFont) : uiFont }

    /// Раскладка абзаца — та же TextKit, что и на страницах; без переносов: в прокрутке их нет
    private func layout(paragraph index: Int) -> ReaderPageLayout? {
        guard plainParagraphs.indices.contains(index), textWidth > 50 else { return nil }
        let length = (plainParagraphs[index] as NSString).length
        return ReaderPageLayout(segments: [ReaderPaginator.Segment(paragraph: index, range: NSRange(location: 0, length: length))],
                                paragraphs: plainParagraphs, font: uiFont, lineSpacing: lineSpacing, width: textWidth,
                                hyphenationFactor: 0, paragraph: paragraphStyle)
    }

    private func beginSelection(at location: CGPoint, paragraph index: Int) {
        guard let layout = layout(paragraph: index),
              let character = layout.index(at: location, exact: true),
              let word = layout.word(at: character) else { return }
        Haptics.tap()
        onSelectionStart()
        isQuickSelection = ReaderQuickAction.current != nil
        selectionLayout = layout
        selection = (index, word, word)
        dragMode = .extend
    }

    private func moveSelection(to location: CGPoint) {
        guard var current = selection, let layout = selectionLayout, let mode = dragMode,
              let character = layout.index(at: location, exact: false) else { return }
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

    /// Волнистый маркер заметок абзаца — поверх текста, по местам строк из раскладки
    @ViewBuilder
    private func wavyMarks(paragraph index: Int) -> some View {
        let marks = (noted[index] ?? []).filter { $0.style == .wavy }
        if !marks.isEmpty, let layout = layout(paragraph: index) {
            let lines = marks.flatMap { mark in
                layout.underlines(of: mark.range).map { ($0.from, $0.to, $0.y, mark.lineColor) }
            }
            WavyUnderlines(lines: lines, font: uiFont)
        }
    }

    /// Меню под выделенным в абзаце — едет вместе с текстом при прокрутке
    @ViewBuilder
    private func selectionMenu(paragraph index: Int) -> some View {
        if let selection, selection.paragraph == index, dragMode == nil, !selectionPanelOpen, !isQuickSelection, let layout = selectionLayout {
            let last = layout.rect(of: NSMaxRange(selection.range) - 1)
            ReaderSelectionMenu(layout: layout, selected: selection.range, noted: noted, language: language,
                                onHighlight: onHighlight, onRemoveHighlight: onRemoveHighlight,
                                onNote: onNote, onSketch: onSketch, onSearch: onSearch,
                                onTranslate: { withAnimation(.easeOut(duration: 0.2)) { selectionPanelOpen = true } },
                                onClose: { clearSelection() })
                .frame(width: textWidth + 20)
                .offset(x: -10, y: last.maxY + 18)
                .transition(.opacity)
        }
    }

    private func runQuickAction() {
        guard let action = ReaderQuickAction.current, let selection, let layout = selectionLayout else {
            isQuickSelection = false
            return
        }
        let done = action.run(text: layout.string(selection.range), part: layout.firstParagraphPart(of: selection.range),
                              language: language, onHighlight: onHighlight, onSearch: onSearch, onSketch: onSketch,
                              onTranslate: { withAnimation(.easeOut(duration: 0.2)) { selectionPanelOpen = true } },
                              clear: { clearSelection() })
        if !done { isQuickSelection = false }
    }

    private func clearSelection() {
        guard selection != nil else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            selection = nil
            selectionLayout = nil
            selectionPanelOpen = false
        }
        onSelectionEnd()
    }

    /// Слово выделения → та же ссылка, что у нажатия: читалка покажет карточку слова
    private func openWord(_ range: NSRange) {
        guard let position = selectionLayout?.paragraphPosition(of: range),
              let url = URL(string: "wlword://w/\(position.paragraph)/\(position.range.location)/\(position.range.length)?card=1") else { return }
        onTap(url)
    }

    /// Нажатие на слово — карточка слова
    private func tapWord(at location: CGPoint, paragraph index: Int) {
        guard let layout = layout(paragraph: index),
              let character = layout.index(at: location, exact: true),
              let word = layout.word(at: character),
              let position = layout.paragraphPosition(of: word),
              let url = URL(string: "wlword://w/\(position.paragraph)/\(position.range.location)/\(position.range.length)") else { return }
        onTap(url)
    }

    /// «Ручки» выделения, как в iOS: у начала — точка сверху, у конца — снизу
    @ViewBuilder
    private func handles(paragraph index: Int) -> some View {
        if let selection, selection.paragraph == index, let layout = selectionLayout {
            let first = layout.rect(of: selection.range.location)
            let last = layout.rect(of: NSMaxRange(selection.range) - 1)
            ZStack(alignment: .topLeading) {
                ReaderSelectionHandle(height: first.height, dotOnTop: true)
                    .offset(x: first.minX - 5, y: first.minY - 10)
                ReaderSelectionHandle(height: last.height, dotOnTop: false)
                    .offset(x: last.maxX - 5, y: last.minY)
            }
            .allowsHitTesting(false)
        }
    }
}

/// Абзац. Читаемый вслух — с лёгким фоном, произносимое слово — ярче.
/// Слово читает только читаемый абзац: при смене слова перерисовывается он один
private struct ReaderParagraph: View {
    let index: Int
    let text: AttributedString
    let font: Font
    let textColor: Color
    let lineSpacing: CGFloat
    let paragraphStyle: ReaderParagraphStyle
    let uiFont: UIFont
    let isBlock: Bool
    let speech: ReaderSpeech
    let mark: ReaderMark
    /// Абзац перевода — под оригиналом, мельче и бледнее
    let translation: String?
    let translationFont: Font
    /// Выделенное долгим нажатием — в символах абзаца
    var selected: NSRange?
    /// Заметки в абзаце: места и цвета маркера
    var noted: [NoteMark] = []
    /// Перевод не тот — сдвинуть с этого абзаца до конца главы
    let onShiftTranslation: (Int) -> Void

    var body: some View {
        let isReading = speech.paragraph == index
        let isMarked = mark.paragraph == index
        VStack(alignment: .leading, spacing: 8) {
            original
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if isReading {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(textColor.opacity(0.06))
                            .padding(-8)
                    }
                }
            if let translation {
                Text(translation)
                    .font(translationFont)
                    .foregroundColor(textColor.opacity(0.55))
                    .lineSpacing(lineSpacing * 0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .lxContextMenu { ShiftTranslationMenu(onShift: onShiftTranslation) }
            }
        }
    }

    /// Красную строку и выравнивание по ширине текст SwiftUI не умеет — тогда UILabel с той же раскладкой, что для нажатий
    @ViewBuilder
    private var original: some View {
        if paragraphStyle.isStandard {
            Text(display)
                .font(font)
                .foregroundColor(textColor)
                .lineSpacing(lineSpacing)
        } else {
            ReaderTextLabel(text: display, font: uiFont, color: UIColor(textColor),
                            style: paragraphStyle.paragraphStyle(lineSpacing: lineSpacing, hyphenation: 0, paragraphSpacing: 0,
                                                                 block: isBlock),
                            kern: paragraphStyle.kern)
        }
    }

    /// Нажатия на слова разбирает сама читалка по раскладке — ссылки у слов не нужны (иначе долгое нажатие открывает меню ссылки)
    private var display: AttributedString {
        var result = highlighted
        result.link = nil
        if let selected, let range = Range(selected, in: result) {
            result[range].backgroundColor = Color.accentColor.opacity(0.28)
        }
        return result
    }

    private var highlighted: AttributedString {
        var result = text
        for place in noted {
            if let range = Range(place.range, in: result) { place.apply(to: &result[range]) }
        }
        if speech.paragraph == index, let word = speech.word, let range = Range(word, in: result) {
            result[range].backgroundColor = Color.yellow.opacity(0.45)
        }
        if !mark.pageQuery.isEmpty {
            for found in BookSearch.ranges(of: mark.pageQuery, in: String(text.characters)) {
                if let range = Range(found, in: result) { result[range].backgroundColor = ReaderMark.color }
            }
        }
        if mark.paragraph == index, let found = mark.range, let range = Range(found, in: result) {
            result[range].backgroundColor = ReaderMark.color
        }
        return result
    }
}

/// Что тянет выделение в прокрутке
private enum SelectionDrag { case extend, start, end }

/// Нажатие на абзац: палец на экране, сдвинулся ли (тогда это прокрутка), сработало ли долгое. Без наблюдения
private final class TouchState {
    var isDown = false
    var moved = false
    var long = false
    var longPress: Task<Void, Never>?
}

/// Какие абзацы сейчас на экране. Класс без наблюдения: запись не вызывает перерисовку
private final class VisibleParagraphs {
    var ids: [Int] = []
    /// Начало абзаца в тексте главы (по номеру) и верх видимой части текста с её высотой
    var tops: [Int: CGFloat] = [:]
    var top: CGFloat = 0
    var height: CGFloat = 0

    /// С какого абзаца читают: первый, чьё начало на экране. Сверху виден только хвост абзаца — он уже прочитан,
    /// иначе при открытии книга показывала его начало, на страницу выше. Хвост занимает больше трети экрана — остаёмся на нём, чтобы не проскочить текст
    var readingParagraph: Int? {
        let sorted = ids.sorted()
        guard let first = sorted.first else { return nil }
        guard let firstTop = tops[first], firstTop < top - 4 else { return first }
        guard sorted.count > 1, let nextTop = tops[sorted[1]] else { return first }
        return nextTop - top > height / 3 ? first : sorted[1]
    }
}

/// Прокрутка для шапки: где началось движение и в какую сторону. Без наблюдения — прокрутка не перерисовывает главу
private final class ScrollAnchor {
    var offset: CGFloat = 0
    var goingDown = true
}
