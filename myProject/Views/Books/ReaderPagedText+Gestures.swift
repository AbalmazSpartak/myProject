import SwiftUI
import UIKit

extension ReaderPagedText {
    // MARK: - Нажатия: края листают, слово в середине — перевод, долгое нажатие — перевод где угодно

    /// Пока рисуют на странице, нажатия по тексту выключены — палец ведёт перо
    func pressGesture(page index: Int, width: CGFloat, textWidth: CGFloat) -> ReaderPress {
        ReaderPress(isEnabled: !isDrawing, onChanged: { value in
                if press == nil {
                    press = (Date(), value.startLocation, false, false)
                    if let selection, selection.page == index, let layout = selectionLayout {
                        // Палец у края выделения — тянем этот край
                        let point = textPoint(value.startLocation)
                        let first = layout.shownRect(of: selection.range.location)
                        let last = layout.shownRect(of: NSMaxRange(selection.range) - 1)
                        if hypot(point.x - first.minX, point.y - first.midY) < 34 { dragMode = .start }
                        else if hypot(point.x - last.maxX, point.y - last.midY) < 34 { dragMode = .end }
                    } else if autoScroll?.isOn != true {
                        // При автопрокрутке сверху видна уже следующая страница — выделять нечего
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
            }, onEnded: { value in
                longPress?.cancel()
                defer {
                    press = nil
                    dragMode = nil
                    fingerLocation = nil
                }
                guard let current = press else { return }
                if current.long {
                    // Долгое нажатие без протягивания — слово остаётся выделенным, под ним панель с действиями;
                    // выбрано быстрое действие (кнопка в шапке) — сразу оно, без панели
                    runQuickAction()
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
                let x = value.location.x
                // Автопрокрутка: края листают сами, середина — пауза. Слова не нажимаются: под пальцем может быть уже другая страница
                if let autoScroll, autoScroll.isOn {
                    if x < width * Self.edgeZone {
                        turn(-1)
                    } else if x > width * (1 - Self.edgeZone) {
                        turn(1)
                    } else {
                        autoScroll.togglePause()
                    }
                    return
                }
                // Значок рукописной заметки на полях — открыть её, а не листать
                if let sketch = sketchHit(at: value.location, page: index, width: width, textWidth: textWidth) {
                    onOpenSketch(sketch)
                    return
                }
                if x < width * Self.edgeZone {
                    turn(-1)
                } else if x > width * (1 - Self.edgeZone) {
                    turn(1)
                } else if let figure = figure(at: value.location, page: index, textWidth: textWidth) {
                    onFigure(figure)
                } else if !translate(at: value.location, page: index, textWidth: textWidth) {
                    onBackgroundTap()
                }
            }, onCancelled: {
                longPress?.cancel()
                isQuickSelection = false
                press = nil
                dragMode = nil
                fingerLocation = nil
            })
    }

    private func textPoint(_ location: CGPoint) -> CGPoint {
        CGPoint(x: location.x - leftPadding, y: location.y - topPadding)
    }

    func layout(page index: Int, textWidth: CGFloat) -> ReaderPageLayout? {
        guard let segments = pages[safe: index] else { return nil }
        let layout = ReaderPageLayout(segments: segments, paragraphs: plainParagraphs, font: readerFont.uiFont(size: fontSize),
                                      lineSpacing: lineSpacing, width: textWidth, paragraph: paragraphStyle,
                                      figures: figures, figureMaxHeight: figureMaxHeight)
        layout.shownTops = shownTops.tops(page: index, count: segments.count)
        return layout
    }

    /// Долгое нажатие на слово — оно выделено, дальше палец тянет выделение
    private func beginSelection(at location: CGPoint, page index: Int, textWidth: CGFloat) {
        guard let layout = layout(page: index, textWidth: textWidth),
              let character = layout.shownIndex(at: textPoint(location), exact: true),
              let word = layout.word(at: character) else { return }
        Haptics.tap()
        onSelectionStart()
        isQuickSelection = ReaderQuickAction.current != nil
        selectionLayout = layout
        selection = (index, word, word)
        dragMode = .extend
        fingerLocation = location
    }

    /// Протягивание: выделение до слова под пальцем — от слова, с которого начали, или от неподвижного края
    private func moveSelection(to location: CGPoint) {
        guard var current = selection, let layout = selectionLayout, let mode = dragMode,
              let character = layout.shownIndex(at: textPoint(location), exact: false) else { return }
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

    /// Быстрое действие для только что выделенного; не вышло (или не выбрано) — остаётся обычное меню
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

    func clearSelection() {
        guard selection != nil else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            selection = nil
            selectionLayout = nil
        }
    }

    /// Слово страницы → та же ссылка, что у слов в прокрутке: читалка покажет карточку слова
    func openWord(_ range: NSRange) {
        guard let position = selectionLayout?.paragraphPosition(of: range),
              // ?card=1 — кнопка «Карточка» в панели выделения: карточка открывается и при выключенном «Переводе по нажатию»
              let url = URL(string: "wlword://w/\(position.paragraph)/\(position.range.location)/\(position.range.length)?card=1") else { return }
        onTap(url)
    }

    func turn(_ step: Int) {
        let target = page + step
        guard target >= (hasPrevious ? -1 : 0), target <= (hasNext ? pages.count : pages.count - 1) else { return }
        if animated {
            withAnimation(.easeInOut(duration: 0.3)) { page = target }
        } else {
            page = target
        }
    }

    /// Картинка под пальцем — её номер
    private func figure(at location: CGPoint, page index: Int, textWidth: CGFloat) -> Int? {
        guard !figures.isEmpty, let layout = layout(page: index, textWidth: textWidth),
              let character = layout.shownIndex(at: textPoint(location), exact: true),
              let position = layout.paragraphPosition(of: NSRange(location: character, length: 1)),
              plainParagraphs.indices.contains(position.paragraph) else { return nil }
        return figures.id(of: plainParagraphs[position.paragraph])
    }

    /// Нажатие на слово в середине страницы — карточка слова
    /// false — под пальцем нет слова
    @discardableResult
    private func translate(at location: CGPoint, page index: Int, textWidth: CGFloat) -> Bool {
        guard let layout = layout(page: index, textWidth: textWidth),
              let character = layout.shownIndex(at: textPoint(location), exact: true),
              let word = layout.word(at: character),
              let position = layout.paragraphPosition(of: word),
              let url = URL(string: "wlword://w/\(position.paragraph)/\(position.range.location)/\(position.range.length)") else { return false }
        onTap(url)
        return true
    }

    /// Страницы — в фоне; запас в полстроки снизу: SwiftUI и TextKit могут разойтись на пиксель-другой
    func paginate(_ size: CGSize) async {
        // Открыта панель выделения, а ширина та же — это клавиатура (вписывают перевод) сжала экран по высоте:
        // страницы не пересчитываем, иначе страница сменится и выделение со своей панелью пропадут
        if selection != nil, !pages.isEmpty, abs(size.width - paginatedWidth) < 1 { return }
        figureMaxHeight = ReaderFigures.maxHeight(pageHeight: size.height - fontSize * 0.6)
        let key = pageKey(size)
        // Глава пришла уже поделённой (соседнюю делили заранее) — открыта сразу, считать нечего
        if !pages.isEmpty, paginatedKey == key {
            paginatedWidth = size.width
            if mark.paragraph == startParagraph, let target = markedPage(), target != page {
                isSettingPage = true
                page = target
            }
            reportPageParagraphs()
            await prepareNeighbors(size, key: key)
            return
        }
        if keptPlace == nil, !pages.isEmpty { keptPlace = pages[safe: page]?.first }
        let breakAt = pages.isEmpty ? nil : keptPlace
        let result = await pages(of: plainParagraphs, size: size, priority: .userInitiated, breakingAt: breakAt)
        // Размер уже сменился (поворот экрана) — этот расчёт устарел, его страницы не подставлять
        guard !result.isEmpty, !Task.isCancelled else { return }
        // Разбивку с разрывом на месте чтения (первая страница главы короче) не запоминаем: она только для этой главы,
        // пока она открыта; перешли в другую главу и вернулись — глава поделена обычным образом
        let isSplit = breakAt.map { $0.paragraph > 0 || $0.range.location > 0 } ?? false
        if !isSplit { chapterCache?.setPages(result, chapter: chapterID, key: key) }
        paginatedKey = key
        // Место чтения — начало открытой страницы: абзац и символ в нём, чтобы после поворота экрана остаться на том же тексте
        let keepSegment = keptPlace
        let keep = keepSegment?.paragraph ?? startParagraph
        let opening = pages.isEmpty
        paginatedWidth = size.width
        inkLayouts.layouts.removeAll()
        shownTops.pages.removeAll()
        pages = result
        // Глава открыта поиском — сразу страница с найденным словом, а не начало абзаца
        let target: Int
        if opening, mark.paragraph == startParagraph, let found = markedPage() {
            target = found
        } else if opening, startsAtEnd {
            // Листали назад из следующей главы — её последняя страница
            target = result.count - 1
        } else {
            target = result.firstIndex { segments in
                segments.contains { segment in
                    guard segment.paragraph == keep else { return false }
                    guard let keepSegment else { return true }
                    return keepSegment.range.location >= segment.range.location && keepSegment.range.location < NSMaxRange(segment.range)
                }
            } ?? result.firstIndex { $0.contains { $0.paragraph == keep } } ?? 0
        }
        // Флаг «страницу сменила читалка» — только если номер правда меняется: иначе он остался бы
        // и следующее листание прошло бы без анимации
        if target != page {
            isSettingPage = true
            page = target
        }
        reportPageParagraphs()
        await prepareNeighbors(size, key: key)
    }

    /// Деление на страницы — в фоне
    /// breakingAt — место, с которого должна начаться страница: при смене шрифта верхняя строка остаётся наверху
    /// (первая страница главы бывает короче обычной)
    private func pages(of paragraphs: [String], size: CGSize, priority: TaskPriority,
                       breakingAt place: ReaderPaginator.Segment? = nil) async -> [[ReaderPaginator.Segment]] {
        let font = readerFont, fontSize = fontSize, lineSpacing = lineSpacing, paragraph = paragraphStyle, figures = figures
        let pageSize = CGSize(width: size.width, height: size.height - fontSize * 0.6)
        return await Task.detached(priority: priority) {
            let uiFont = font.uiFont(size: fontSize)
            guard let place, paragraphs.indices.contains(place.paragraph),
                  place.paragraph > 0 || place.range.location > 0 else {
                return ReaderPaginator.pages(paragraphs: paragraphs, font: uiFont, lineSpacing: lineSpacing, size: pageSize,
                                             paragraph: paragraph, figures: figures)
            }
            let split = place.range.location
            let anchor = paragraphs[place.paragraph] as NSString
            guard split < anchor.length else {
                return ReaderPaginator.pages(paragraphs: paragraphs, font: uiFont, lineSpacing: lineSpacing, size: pageSize,
                                             paragraph: paragraph, figures: figures)
            }
            // До места: абзацы и начало абзаца с местом; после: остаток этого абзаца и дальше
            var before = Array(paragraphs[..<place.paragraph])
            if split > 0 { before.append(anchor.substring(to: split)) }
            let after = [anchor.substring(from: split)] + paragraphs[(place.paragraph + 1)...]
            // Текст до места делится с конца: неполной выходит первая страница главы, а не страница перед местом
            let head = before.isEmpty ? [] : ReaderPaginator.pagesFromEnd(paragraphs: before, font: uiFont, lineSpacing: lineSpacing,
                                                                                     size: pageSize, paragraph: paragraph, figures: figures)
            // Остаток абзаца с местом — без красной строки: его начало на странице раньше
            let tail = ReaderPaginator.pages(paragraphs: after, font: uiFont, lineSpacing: lineSpacing, size: pageSize,
                                             paragraph: paragraph, firstContinues: split > 0, figures: figures)
            // Куски остатка — снова в символах целого абзаца и в номерах абзацев главы
            let shifted = tail.map { page in
                page.map { segment in
                    segment.paragraph == 0
                        ? ReaderPaginator.Segment(paragraph: place.paragraph,
                                                  range: NSRange(location: segment.range.location + split, length: segment.range.length))
                        : ReaderPaginator.Segment(paragraph: segment.paragraph + place.paragraph, range: segment.range)
                }
            }
            return head + shifted
        }.value
    }

    /// Соседние главы делятся заранее, под этот же размер и шрифт: переход в них — сразу, а на краях видна их страница
    private func prepareNeighbors(_ size: CGSize, key: String) async {
        guard let chapterCache else { return }
        chapterCache.keep(around: chapterID)
        for neighbor in [chapterID + 1, chapterID - 1] {
            guard chapterCache.pages(neighbor, key: key) == nil, let plain = plainChapter(neighbor) else { continue }
            let result = await pages(of: plain, size: size, priority: .utility)
            guard !Task.isCancelled else { return }
            if !result.isEmpty { chapterCache.setPages(result, chapter: neighbor, key: key) }
        }
    }

    func followSpeech() {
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
