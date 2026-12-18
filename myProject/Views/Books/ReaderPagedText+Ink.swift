import SwiftUI
import UIKit
import PencilKit

extension ReaderPagedText {
    // MARK: - Рисунки

    /// Где на странице начинается текст — от этого угла считаются места символов
    private var textOrigin: CGPoint { CGPoint(x: leftPadding, y: topPadding) }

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
    func inkLayer(_ segments: [ReaderPaginator.Segment], page index: Int, textWidth: CGFloat) -> some View {
        let strokes = pageStrokes(segments)
        let isEditing = isDrawing && index == page
        if let inkController, isEditing || !strokes.isEmpty, let layout = inkLayout(page: index, textWidth: textWidth) {
            let chapter = chapterID
            InkCanvasView(drawing: InkPlacement.pageDrawing(strokes, layout: layout, origin: textOrigin, fontSize: fontSize),
                          key: "\(index)-\(pages.count)-\(Int(textWidth))-\(fontSize)-\(lineSpacing)-\(paragraphStyle.id)-\(Int(leftPadding))-\(Int(topPadding))",
                          isEditing: isEditing,
                          controller: inkController,
                          onSwipe: { turnWhileDrawing($0) },
                          // Один рисунок выравнивается по колонке текста
                          alignInsets: UIEdgeInsets(top: topPadding, left: leftPadding,
                                                    bottom: footerHeight, right: rightPadding)) { drawing in
                let placed = InkPlacement.strokes(from: drawing, layout: layout, origin: textOrigin, fontSize: fontSize)
                onInkChange(chapter, segments, placed)
            }
            .allowsHitTesting(isEditing)
        }
    }

    private static let sketchMarkSize: CGFloat = 24

    /// Где на странице значки рукописных заметок: на правом поле, у строки, к которой привязан лист
    private func sketchPlaces(_ segments: [ReaderPaginator.Segment], page index: Int, width: CGFloat, textWidth: CGFloat) -> [(id: UUID, center: CGPoint)] {
        let list = pageSketches(segments)
        guard !list.isEmpty, let layout = inkLayout(page: index, textWidth: textWidth) else { return [] }
        return list.compactMap { sketch in
            guard let character = layout.pageIndex(paragraph: sketch.paragraph, location: sketch.location) else { return nil }
            let rect = layout.rect(of: character)
            return (sketch.id, CGPoint(x: width - 15, y: topPadding + rect.midY))
        }
    }

    @ViewBuilder
    func sketchMarks(_ segments: [ReaderPaginator.Segment], page index: Int, width: CGFloat, textWidth: CGFloat) -> some View {
        let places = sketchPlaces(segments, page: index, width: width, textWidth: textWidth)
        if !places.isEmpty {
            ZStack(alignment: .topLeading) {
                ForEach(places, id: \.id) { place in
                    // Маленький квадратик на правом поле; нажимается шире — 44 точки
                    Image(systemName: "scribble")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.brandScale4)
                        .frame(width: Self.sketchMarkSize, height: Self.sketchMarkSize)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.brandScale2))
                        .offset(x: place.center.x - Self.sketchMarkSize / 2, y: place.center.y - Self.sketchMarkSize / 2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }

    /// Нажатие пришлось на значок рукописной заметки
    func sketchHit(at location: CGPoint, page index: Int, width: CGFloat, textWidth: CGFloat) -> UUID? {
        guard let segments = pages[safe: index] else { return nil }
        return sketchPlaces(segments, page: index, width: width, textWidth: textWidth)
            .first { abs($0.center.x - location.x) < 22 && abs($0.center.y - location.y) < 22 }?.id
    }

    /// Низ страницы в режиме рисования: плавающая панель инструментов, над ней — подсказка первого включения
    func drawingPanel(_ controller: InkController) -> some View {
        VStack(spacing: 10) {
            if controller.isShowingHint {
                InkHintCard { controller.dismissHint() }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            InkToolPanel(controller: controller, onTurn: { turnWhileDrawing($0) }, highlightsArrows: controller.isShowingHint)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
        .animation(.easeInOut(duration: 0.25), value: controller.isShowingHint)
    }

    private func turnWhileDrawing(_ step: Int) {
        inkController?.flush()
        turn(step)
    }

    /// Текст страницы с выделением и «ручками», с полями — и на странице, и в лупе
    func pageBody(_ segments: [ReaderPaginator.Segment], page index: Int) -> some View {
        pageView(segments, page: index)
            .overlay(alignment: .topLeading) { handles(page: index) }
            .padding(.leading, leftPadding)
            .padding(.trailing, rightPadding)
            .padding(.top, topPadding)
    }

    private static let lensSize = CGSize(width: 130, height: 44)
    private static let lensScale: CGFloat = 1.5

    /// Лупа, как в iOS: увеличенный кусок страницы под пальцем — над пальцем, у верхнего края — под ним
    func lens(_ segments: [ReaderPaginator.Segment], page index: Int, at point: CGPoint, pageSize: CGSize) -> some View {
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
                                  paragraphStyle: paragraphStyle,
                                  uiFont: readerFont.uiFont(size: fontSize), speech: speech, mark: mark,
                                  selected: selectedPart(page: index, segment: number),
                                  noted: noted[segment.paragraph] ?? [],
                                  figures: figures, figureBox: figureBox, background: background)
                    // Где кусок стоит на самом деле — по этому месту выделение ставит ручки и меню
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("page-\(index)")).minY } action: { top in
                        shownTops.pages[index, default: [:]][number] = top
                    }
            }
        }
        .coordinateSpace(.named("page-\(index)"))
    }

    /// Ширина текста и самая большая высота картинки — как при делении на страницы
    var figureBox: CGSize { CGSize(width: paginatedWidth, height: figureMaxHeight) }

    private func selectedPart(page index: Int, segment: Int) -> NSRange? {
        guard let selection, selection.page == index, let layout = selectionLayout else { return nil }
        return layout.local(selection.range, segment: segment)
    }

    /// «Ручки» выделения, как в iOS: у начала — точка сверху, у конца — снизу; за них тянут края
    @ViewBuilder
    private func handles(page index: Int) -> some View {
        if let selection, selection.page == index, let layout = selectionLayout {
            let first = layout.shownRect(of: selection.range.location)
            let last = layout.shownRect(of: NSMaxRange(selection.range) - 1)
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

    /// Первая (или последняя) страница соседней главы, если она уже собрана и поделена под этот же размер
    func neighborPage(_ chapter: Int, last: Bool) -> (segments: [ReaderPaginator.Segment], paragraphs: [AttributedString])? {
        guard let chapterCache, !paginatedKey.isEmpty, let paragraphs = chapterCache.linked(chapter),
              let pages = chapterCache.pages(chapter, key: paginatedKey),
              let segments = last ? pages.last : pages.first,
              segments.allSatisfy({ paragraphs.indices.contains($0.paragraph) }) else { return nil }
        return (segments, paragraphs)
    }

    /// Страница соседней главы на краю, пока её листают: та же вёрстка, что у её настоящей страницы,
    /// без подсветки чтения вслух и поиска — они относятся к открытой главе
    func previewPage(_ segments: [ReaderPaginator.Segment], paragraphs: [AttributedString]) -> some View {
        VStack(alignment: .leading, spacing: ReaderPaginator.paragraphSpacing) {
            ForEach(segments, id: \.self) { segment in
                ReaderPageSegment(segment: segment, text: paragraphs[segment.paragraph], font: readerFont.font(size: fontSize),
                                  textColor: textColor, lineSpacing: lineSpacing, hyphenation: hyphenation,
                                  paragraphStyle: paragraphStyle,
                                  uiFont: readerFont.uiFont(size: fontSize), speech: speech, mark: mark,
                                  selected: nil, isPreview: true,
                                  figures: figures, figureBox: figureBox, background: background)
            }
        }
        .padding(.leading, leftPadding)
        .padding(.trailing, rightPadding)
        .padding(.top, topPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(background)
    }

    func edgePage(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 17, weight: .semibold))
            .foregroundColor(textColor.opacity(0.6))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(background)
    }
}
