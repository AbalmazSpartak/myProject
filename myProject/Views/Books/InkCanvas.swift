import SwiftUI
import PencilKit

// MARK: - Инструменты

/// Чем рисуют: перо, маркер (широкий, полупрозрачный), ластик (стирает линию целиком)
/// или «Выделить» — выбрать нарисованное, чтобы растянуть, сжать, передвинуть или удалить
enum InkTool: String, CaseIterable, Identifiable {
    case pen, marker, eraser, select
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .pen: "pencil.tip"
        case .marker: "highlighter"
        case .eraser: "eraser"
        case .select: "lasso"
        }
    }

    var name: String {
        switch self {
        case .pen: "Перо"
        case .marker: "Маркер"
        case .eraser: "Ластик"
        case .select: "Выделить"
        }
    }

    /// Рисует линии — у него есть цвет и толщина
    var draws: Bool { self == .pen || self == .marker }
}

/// Цвет пера: чернила (в тёмной теме — светлые) и цвета маркеров заметок
enum InkColor: String, CaseIterable, Identifiable {
    case ink, yellow, green, blue, pink, purple
    var id: String { rawValue }

    private var note: NoteColor? { NoteColor(rawValue: rawValue) }

    var color: Color { note?.color ?? Color(red: 0.12, green: 0.14, blue: 0.13) }

    /// Для PencilKit: тёмные чернила он сам осветляет в тёмной теме
    var uiColor: UIColor { UIColor(color) }

    var name: String { note?.name ?? "Чернила" }
}

/// Толщина линии
enum InkWidth: Int, CaseIterable, Identifiable {
    case thin, medium, thick
    var id: Int { rawValue }

    func points(for tool: InkTool) -> CGFloat {
        switch (tool, self) {
        case (.marker, .thin): 10
        case (.marker, .medium): 18
        case (.marker, .thick): 28
        case (_, .thin): 2
        case (_, .medium): 4
        case (_, .thick): 8
        }
    }

    var name: String {
        switch self {
        case .thin: "Тонкая линия"
        case .medium: "Средняя линия"
        case .thick: "Толстая линия"
        }
    }

    var next: InkWidth { InkWidth(rawValue: (rawValue + 1) % InkWidth.allCases.count) ?? .thin }
}

/// Режим рисования и выбранный инструмент; «Отменить» и «Повторить» — по изменениям открытого листа.
/// Один на читалку (рисование на страницах) и свой у листа рукописной заметки
@Observable
final class InkController {
    private static let toolKey = "ink_tool"
    private static let colorKey = "ink_color"
    private static let widthKey = "ink_width"

    /// Идёт рисование на страницах: листание свайпом и нажатия по тексту выключены
    var isDrawing = false
    var tool: InkTool { didSet { save(); applyTool() } }
    var color: InkColor { didSet { save(); applyTool() } }
    var width: InkWidth { didSet { save(); applyTool() } }
    private(set) var canUndo = false
    private(set) var canRedo = false

    @ObservationIgnored private weak var canvas: PKCanvasView?
    @ObservationIgnored private weak var session: InkCanvasView.Coordinator?
    @ObservationIgnored private var history: [PKDrawing] = []
    @ObservationIgnored private var future: [PKDrawing] = []

    init() {
        let defaults = UserDefaults.standard
        // «Выделить» не запоминаем: открыв рисование, сразу рисуют, а не выбирают
        let stored = defaults.string(forKey: Self.toolKey).flatMap(InkTool.init(rawValue:)) ?? .pen
        tool = stored == .select ? .pen : stored
        color = defaults.string(forKey: Self.colorKey).flatMap(InkColor.init(rawValue:)) ?? .ink
        width = InkWidth(rawValue: defaults.integer(forKey: Self.widthKey)) ?? .thin
    }

    var pkTool: PKTool {
        switch tool {
        case .eraser: PKEraserTool(.vector)
        case .marker: PKInkingTool(.marker, color: color.uiColor, width: width.points(for: .marker))
        // У «Выделить» лист не рисует — инструмент любой
        case .pen, .select: PKInkingTool(.pen, color: color.uiColor, width: width.points(for: .pen))
        }
    }

    private func save() {
        let defaults = UserDefaults.standard
        defaults.set(tool.rawValue, forKey: Self.toolKey)
        defaults.set(color.rawValue, forKey: Self.colorKey)
        defaults.set(width.rawValue, forKey: Self.widthKey)
    }

    private func applyTool() {
        canvas?.tool = pkTool
        session?.toolChanged(tool)
    }

    /// Открытый лист для рисования: другой лист (страницу перелистнули) — история правок начинается заново
    func attach(_ canvas: PKCanvasView, session: InkCanvasView.Coordinator) {
        canvas.tool = pkTool
        session.toolChanged(tool)
        guard canvas !== self.canvas else { return }
        self.canvas = canvas
        self.session = session
        history = [canvas.drawing]
        future = []
        updateFlags()
    }

    /// Рисунок на листе изменился (штрих, ластик, растянули или передвинули выделенное)
    func record(_ drawing: PKDrawing) {
        history.append(drawing)
        if history.count > 100 { history.removeFirst() }
        future = []
        updateFlags()
    }

    func undo() {
        guard history.count > 1, let current = history.popLast(), let previous = history.last else { return }
        future.append(current)
        session?.apply(previous)
        updateFlags()
    }

    func redo() {
        guard let next = future.popLast() else { return }
        history.append(next)
        session?.apply(next)
        updateFlags()
    }

    /// Сохранить нарисованное сразу, не дожидаясь паузы
    func flush() {
        session?.flush()
    }

    private func updateFlags() {
        canUndo = history.count > 1
        canRedo = !future.isEmpty
    }
}

// MARK: - Лист для рисования

/// Прозрачный лист PencilKit: поверх страницы книги или в рукописной заметке.
/// Пока лист не редактируют, он только показывает `drawing`. Во время рисования главный — сам лист:
/// внешний `drawing` его не перебивает, пока не сменился `key` (другая страница или раскладка)
struct InkCanvasView: UIViewRepresentable {
    let drawing: PKDrawing
    let key: String
    let isEditing: Bool
    let controller: InkController
    /// Нарисованное — сохранить; зовётся через полсекунды после последнего штриха и при уходе со страницы
    let onCommit: (PKDrawing) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> InkHostView {
        let host = InkHostView()
        let canvas = host.canvas
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .anyInput
        canvas.isScrollEnabled = false
        canvas.showsVerticalScrollIndicator = false
        canvas.showsHorizontalScrollIndicator = false
        canvas.minimumZoomScale = 1
        canvas.maximumZoomScale = 1
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.delegate = context.coordinator
        host.selection.session = context.coordinator
        context.coordinator.host = host
        context.coordinator.set(drawing, on: canvas)
        context.coordinator.key = key
        return host
    }

    func updateUIView(_ host: InkHostView, context: Context) {
        let coordinator = context.coordinator
        let canvas = host.canvas
        coordinator.parent = self
        host.isUserInteractionEnabled = isEditing
        if !isEditing || coordinator.key != key {
            // Не редактируют (или сменилась страница) — показываем сохранённое
            if coordinator.key != key || canvas.drawing.strokes.count != drawing.strokes.count
                || canvas.drawing.bounds != drawing.bounds {
                coordinator.set(drawing, on: canvas)
                host.selection.clear()
            }
            coordinator.key = key
        }
        if isEditing {
            controller.attach(canvas, session: coordinator)
        } else {
            host.selection.isActive = false
        }
    }

    static func dismantleUIView(_ host: InkHostView, coordinator: Coordinator) {
        // Страница ушла — недосохранённое сохраняем (уже после обновления экрана)
        coordinator.flush(deferred: true)
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: InkCanvasView
        var key = ""
        weak var host: InkHostView?
        /// Рисунок ставит сам код — это не правка пользователя
        private var isApplying = false
        private var pending: PKDrawing?
        private var commitTask: Task<Void, Never>?

        init(_ parent: InkCanvasView) { self.parent = parent }

        var drawing: PKDrawing { host?.canvas.drawing ?? PKDrawing() }

        func set(_ drawing: PKDrawing, on canvas: PKCanvasView) {
            isApplying = true
            canvas.drawing = drawing
            isApplying = false
        }

        /// Пока тянут выделенное — рисунок на листе меняется, но это ещё не правка
        func preview(_ drawing: PKDrawing) {
            guard let canvas = host?.canvas else { return }
            set(drawing, on: canvas)
        }

        /// Выделенное растянули, передвинули или удалили — правка: в историю и на сохранение
        func edit(_ drawing: PKDrawing) {
            preview(drawing)
            parent.controller.record(drawing)
            schedule(drawing)
        }

        /// «Отменить» / «Повторить»: рисунок ставится на лист и сохраняется
        func apply(_ drawing: PKDrawing) {
            preview(drawing)
            host?.selection.clear()
            schedule(drawing)
        }

        /// «Выделить» — лист не рисует, пальцы забирает слой выделения
        func toolChanged(_ tool: InkTool) {
            guard let host else { return }
            host.canvas.drawingGestureRecognizer.isEnabled = tool != .select
            host.selection.isActive = tool == .select
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isApplying, parent.isEditing else { return }
            parent.controller.record(canvasView.drawing)
            schedule(canvasView.drawing)
        }

        private func schedule(_ drawing: PKDrawing) {
            pending = drawing
            commitTask?.cancel()
            commitTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                self?.flush()
            }
        }

        func flush(deferred: Bool = false) {
            commitTask?.cancel()
            guard let drawing = pending else { return }
            pending = nil
            let commit = parent.onCommit
            if deferred {
                Task { @MainActor in commit(drawing) }
            } else {
                commit(drawing)
            }
        }
    }
}

/// Лист PencilKit и над ним слой выделения
final class InkHostView: UIView {
    let canvas = PKCanvasView()
    let selection = InkSelectionView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        addSubview(canvas)
        addSubview(selection)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override func layoutSubviews() {
        super.layoutSubviews()
        canvas.frame = bounds
        selection.frame = bounds
    }
}

// MARK: - Выделение: растянуть, сжать, передвинуть, удалить

/// Слой поверх листа для инструмента «Выделить». Нажатие на линию выделяет её, петля пальцем — всё внутри.
/// Вокруг выделенного — пунктирная рамка: уголки растягивают и сжимают (пропорционально), середина двигает,
/// два пальца тоже меняют размер; кнопка «Удалить» над рамкой
final class InkSelectionView: UIView {
    weak var session: InkCanvasView.Coordinator?
    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            isUserInteractionEnabled = isActive
            if !isActive { clear() }
        }
    }

    private enum Mode {
        case lasso
        case move(start: CGPoint)
        case resize(anchor: CGPoint, startDistance: CGFloat, minScale: CGFloat)
    }

    /// Номера выделенных штрихов в рисунке листа (порядок штрихов при растягивании не меняется)
    private var selected: Set<Int> = []
    private var mode: Mode?
    private var lasso: [CGPoint] = []
    /// Рисунок до начала жеста и то, как его сейчас сдвинули или растянули
    private var base: PKDrawing?
    private var shift = CGAffineTransform.identity
    private var pinchCenter = CGPoint.zero
    private var pinchMinScale: CGFloat = 0.1

    private let lassoLayer = CAShapeLayer()
    private let frameLayer = CAShapeLayer()
    private let handlesLayer = CAShapeLayer()
    private let deleteButton = UIButton(type: .system)

    private static let handleRadius: CGFloat = 7
    private static let handleTouch: CGFloat = 32
    private static let framePadding: CGFloat = 8
    private static let maxScale: CGFloat = 8

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        let accent = UIColor(Color.brandTint)
        lassoLayer.fillColor = accent.withAlphaComponent(0.08).cgColor
        lassoLayer.strokeColor = accent.cgColor
        lassoLayer.lineWidth = 1.5
        lassoLayer.lineDashPattern = [5, 4]
        frameLayer.fillColor = UIColor.clear.cgColor
        frameLayer.strokeColor = accent.cgColor
        frameLayer.lineWidth = 1.5
        frameLayer.lineDashPattern = [6, 4]
        handlesLayer.fillColor = UIColor.white.cgColor
        handlesLayer.strokeColor = accent.cgColor
        handlesLayer.lineWidth = 2
        [lassoLayer, frameLayer, handlesLayer].forEach { layer.addSublayer($0) }

        var config = UIButton.Configuration.filled()
        config.title = "Удалить"
        config.image = UIImage(systemName: "trash")
        config.imagePadding = 4
        config.cornerStyle = .capsule
        config.baseBackgroundColor = .systemRed
        config.baseForegroundColor = .white
        config.buttonSize = .small
        deleteButton.configuration = config
        deleteButton.isHidden = true
        deleteButton.addAction(UIAction { [weak self] _ in self?.deleteSelected() }, for: .touchUpInside)
        addSubview(deleteButton)

        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:))))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func clear() {
        selected = []
        mode = nil
        base = nil
        lasso = []
        lassoLayer.path = nil
        updateFrame(nil)
    }

    // MARK: Жесты

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        guard let drawing = session?.drawing else { return }
        let point = gesture.location(in: self)
        if let frame = selectionFrame(in: drawing), frame.contains(point) { return }
        if let index = Self.stroke(at: point, in: drawing) {
            selected = [index]
            Haptics.tap()
        } else {
            selected = []
        }
        updateFrame(selectionFrame(in: drawing))
    }

    @objc private func panned(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began:
            begin(at: point)
        case .changed:
            switch mode {
            case .lasso:
                lasso.append(point)
                lassoLayer.path = lassoPath()?.cgPath
            case .move(let start):
                preview(CGAffineTransform(translationX: point.x - start.x, y: point.y - start.y))
            case .resize(let anchor, let startDistance, let minScale):
                let scale = min(max(hypot(point.x - anchor.x, point.y - anchor.y) / max(startDistance, 1), minScale), Self.maxScale)
                preview(Self.scaling(scale, around: anchor))
            case nil:
                break
            }
        case .ended:
            if case .lasso = mode { finishLasso() } else { finishTransform() }
        case .cancelled, .failed:
            if let base { session?.preview(base) }
            mode = nil
            base = nil
            lasso = []
            lassoLayer.path = nil
            if let drawing = session?.drawing { updateFrame(selectionFrame(in: drawing)) }
        default:
            break
        }
    }

    @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
        guard !selected.isEmpty else { return }
        switch gesture.state {
        case .began:
            guard let drawing = session?.drawing, let frame = selectionFrame(in: drawing) else { return }
            base = drawing
            pinchCenter = CGPoint(x: frame.midX, y: frame.midY)
            pinchMinScale = 12 / max(frame.width, frame.height, 12)
            mode = nil
        case .changed:
            guard base != nil else { return }
            preview(Self.scaling(min(max(gesture.scale, pinchMinScale), Self.maxScale), around: pinchCenter))
        case .ended:
            finishTransform()
        case .cancelled, .failed:
            if let base { session?.preview(base) }
            base = nil
        default:
            break
        }
    }

    /// Начало протягивания: уголок рамки — растягивать, внутри рамки — двигать, мимо — петля нового выделения
    private func begin(at point: CGPoint) {
        guard let drawing = session?.drawing else { return }
        shift = .identity
        if let frame = selectionFrame(in: drawing) {
            let corners = Self.corners(of: frame)
            if let index = corners.indices.min(by: { hypot(corners[$0].x - point.x, corners[$0].y - point.y) < hypot(corners[$1].x - point.x, corners[$1].y - point.y) }),
               hypot(corners[index].x - point.x, corners[index].y - point.y) < Self.handleTouch {
                let anchor = corners[(index + 2) % 4]
                base = drawing
                mode = .resize(anchor: anchor, startDistance: hypot(corners[index].x - anchor.x, corners[index].y - anchor.y),
                               minScale: 12 / max(frame.width, frame.height, 12))
                return
            }
            if frame.insetBy(dx: -10, dy: -10).contains(point) {
                base = drawing
                mode = .move(start: point)
                return
            }
        }
        selected = []
        updateFrame(nil)
        lasso = [point]
        mode = .lasso
    }

    private func preview(_ transform: CGAffineTransform) {
        guard let base else { return }
        shift = transform
        let moved = transformed(base, by: transform)
        session?.preview(moved)
        updateFrame(selectionFrame(in: moved))
    }

    private func finishTransform() {
        let start = base, applied = shift
        mode = nil
        base = nil
        shift = .identity
        guard let start, !applied.isIdentity else {
            if let drawing = session?.drawing { updateFrame(selectionFrame(in: drawing)) }
            return
        }
        let result = transformed(start, by: applied)
        session?.edit(result)
        updateFrame(selectionFrame(in: result))
    }

    /// Петля замкнута: выделены линии, которые в основном внутри неё. Совсем маленькая петля — как нажатие
    private func finishLasso() {
        defer {
            mode = nil
            lasso = []
            lassoLayer.path = nil
        }
        guard let drawing = session?.drawing else { return }
        guard let path = lassoPath(), path.bounds.width > 12 || path.bounds.height > 12 else {
            if let point = lasso.first, let index = Self.stroke(at: point, in: drawing) { selected = [index] }
            updateFrame(selectionFrame(in: drawing))
            return
        }
        selected = Set(drawing.strokes.indices.filter { index in
            let points = Self.samples(of: drawing.strokes[index])
            guard !points.isEmpty else { return false }
            let inside = points.filter { path.contains($0) }.count
            return inside * 2 >= points.count
        })
        if !selected.isEmpty { Haptics.tap() }
        updateFrame(selectionFrame(in: drawing))
    }

    private func deleteSelected() {
        guard let drawing = session?.drawing, !selected.isEmpty else { return }
        let kept = drawing.strokes.enumerated().filter { !selected.contains($0.offset) }.map(\.element)
        selected = []
        session?.edit(PKDrawing(strokes: kept))
        updateFrame(nil)
        Haptics.tap()
    }

    // MARK: Рамка

    private func selectionFrame(in drawing: PKDrawing) -> CGRect? {
        let strokes = selected.compactMap { drawing.strokes.indices.contains($0) ? drawing.strokes[$0] : nil }
        guard let first = strokes.first else { return nil }
        let bounds = strokes.dropFirst().reduce(first.renderBounds) { $0.union($1.renderBounds) }
        return bounds.insetBy(dx: -Self.framePadding, dy: -Self.framePadding)
    }

    private func updateFrame(_ frame: CGRect?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let frame else {
            frameLayer.path = nil
            handlesLayer.path = nil
            deleteButton.isHidden = true
            return
        }
        frameLayer.path = UIBezierPath(rect: frame).cgPath
        let handles = UIBezierPath()
        for corner in Self.corners(of: frame) {
            handles.append(UIBezierPath(arcCenter: corner, radius: Self.handleRadius, startAngle: 0, endAngle: .pi * 2, clockwise: true))
        }
        handlesLayer.path = handles.cgPath
        // «Удалить» — над рамкой, а у верхнего края — под ней; пока тянут, не мешает
        let size = deleteButton.intrinsicContentSize
        let y = frame.minY - size.height - 14 > 0 ? frame.minY - size.height - 14 : frame.maxY + 14
        let x = min(max(frame.midX - size.width / 2, 4), max(bounds.width - size.width - 4, 4))
        deleteButton.frame = CGRect(x: x, y: y, width: size.width, height: size.height)
        deleteButton.isHidden = base != nil
    }

    private func lassoPath() -> UIBezierPath? {
        guard let first = lasso.first, lasso.count > 2 else { return nil }
        let path = UIBezierPath()
        path.move(to: first)
        lasso.dropFirst().forEach { path.addLine(to: $0) }
        path.close()
        return path
    }

    // MARK: Расчёты

    private func transformed(_ drawing: PKDrawing, by transform: CGAffineTransform) -> PKDrawing {
        PKDrawing(strokes: drawing.strokes.enumerated().map { index, stroke in
            guard selected.contains(index) else { return stroke }
            var moved = stroke
            moved.transform = stroke.transform.concatenating(transform)
            return moved
        })
    }

    private static func scaling(_ scale: CGFloat, around point: CGPoint) -> CGAffineTransform {
        CGAffineTransform(translationX: -point.x, y: -point.y)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: point.x, y: point.y))
    }

    /// Уголки по кругу: левый верхний, правый верхний, правый нижний, левый нижний — напротив друг друга через 2
    private static func corners(of frame: CGRect) -> [CGPoint] {
        [CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY),
         CGPoint(x: frame.maxX, y: frame.maxY), CGPoint(x: frame.minX, y: frame.maxY)]
    }

    /// Точки линии на листе (с учётом того, как её уже растягивали и двигали)
    private static func samples(of stroke: PKStroke) -> [CGPoint] {
        stroke.path.interpolatedPoints(by: .distance(4)).map { $0.location.applying(stroke.transform) }
    }

    /// Линия под пальцем: ближайшая, не дальше 14 точек от края линии
    private static func stroke(at point: CGPoint, in drawing: PKDrawing) -> Int? {
        var best: (index: Int, distance: CGFloat)?
        for (index, stroke) in drawing.strokes.enumerated() {
            guard stroke.renderBounds.insetBy(dx: -16, dy: -16).contains(point) else { continue }
            for sample in stroke.path.interpolatedPoints(by: .distance(3)) {
                let location = sample.location.applying(stroke.transform)
                let distance = hypot(location.x - point.x, location.y - point.y) - sample.size.width / 2
                if distance < 14, distance < best?.distance ?? .infinity { best = (index, distance) }
            }
        }
        return best?.index
    }
}

// MARK: - Штрихи ↔ страница

/// Перевод штрихов между страницей и книгой: на странице — точки листа, в книге — символ и сдвиг от него
enum InkPlacement {
    /// Разобранные штрихи — по id: страница перерисовывается часто, а штрих не меняется
    @MainActor private static var decoded: [UUID: PKDrawing] = [:]

    private static func drawing(_ stroke: InkStroke) -> PKDrawing? {
        if let cached = decoded[stroke.id] { return cached }
        guard let drawing = try? PKDrawing(data: stroke.drawing) else { return nil }
        if decoded.count > 3000 { decoded.removeAll() }
        decoded[stroke.id] = drawing
        return drawing
    }

    /// Штрихи этой страницы (абзацы — номера в главе) — одним рисунком в точках страницы.
    /// `origin` — где на странице начинается текст (поля)
    static func pageDrawing(_ strokes: [InkStroke], layout: ReaderPageLayout, origin: CGPoint, fontSize: CGFloat) -> PKDrawing {
        var result: [PKStroke] = []
        for stroke in strokes {
            guard let index = layout.pageIndex(paragraph: stroke.paragraph, location: stroke.location),
                  let drawing = drawing(stroke) else { continue }
            let rect = layout.rect(of: index)
            let scale = stroke.fontSize > 0 ? fontSize / stroke.fontSize : 1
            let transform = CGAffineTransform(scaleX: scale, y: scale)
                .concatenating(CGAffineTransform(translationX: origin.x + rect.minX, y: origin.y + rect.minY))
            result.append(contentsOf: drawing.transformed(using: transform).strokes)
        }
        return PKDrawing(strokes: result)
    }

    /// Нарисованное на странице → штрихи книги: каждый держится за символ, ближайший к его середине
    static func strokes(from drawing: PKDrawing, layout: ReaderPageLayout, origin: CGPoint, fontSize: CGFloat) -> [InkStroke] {
        drawing.strokes.compactMap { stroke in
            let bounds = stroke.renderBounds
            let point = CGPoint(x: bounds.midX - origin.x, y: bounds.midY - origin.y)
            guard var index = layout.index(at: point, exact: false) else { return nil }
            // Между кусками абзацев — «\n»: берём последний символ куска перед ним
            if index > 0, layout.text.character(at: index) == 10 { index -= 1 }
            guard let position = layout.paragraphPosition(of: NSRange(location: index, length: 1)) else { return nil }
            let rect = layout.rect(of: index)
            let shift = CGAffineTransform(translationX: -(origin.x + rect.minX), y: -(origin.y + rect.minY))
            let local = PKDrawing(strokes: [stroke]).transformed(using: shift)
            return InkStroke(paragraph: position.paragraph, location: position.range.location,
                             fontSize: Double(fontSize), drawing: local.dataRepresentation())
        }
    }
}

extension ReaderPageLayout {
    /// Символ абзаца главы → символ текста страницы; nil — этот символ не на странице
    func pageIndex(paragraph: Int, location: Int) -> Int? {
        for (number, segment) in segments.enumerated() where segment.paragraph == paragraph {
            if location >= segment.range.location, location < NSMaxRange(segment.range) {
                return offsets[number] + location - segment.range.location
            }
        }
        return nil
    }
}

// MARK: - Панели инструментов

/// Инструменты в шапке читалки на время рисования: перо, маркер, ластик, толщина, отменить, повторить, «Готово»
struct InkToolsBar: View {
    @Bindable var controller: InkController
    let textColor: Color
    /// «Готово» — выйти из рисования; nil — кнопки нет (в рукописной заметке своя «Сохранить»)
    let onDone: (() -> Void)?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(InkTool.allCases) { tool in
                toolButton(tool)
            }
            widthButton
            Spacer(minLength: 4)
            iconButton("arrow.uturn.backward", "Отменить", enabled: controller.canUndo) { controller.undo() }
            iconButton("arrow.uturn.forward", "Повторить", enabled: controller.canRedo) { controller.redo() }
            if let onDone {
                Button {
                    Haptics.tap()
                    onDone()
                } label: {
                    Text("Готово")
                        .scaledFont(size: 15, weight: .semibold)
                        .foregroundStyle(Color.brandOnButton)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(Capsule().fill(Color.brandButton))
                }
                .buttonStyle(.plain)
                .padding(.leading, 4)
            }
        }
        .padding(.horizontal, 12)
    }

    private func toolButton(_ tool: InkTool) -> some View {
        let isOn = controller.tool == tool
        return Button {
            Haptics.tap()
            controller.tool = tool
        } label: {
            Image(systemName: tool.icon)
                .scaledFont(size: 18, weight: isOn ? .semibold : .regular)
                .foregroundStyle(isOn ? Color.brandOnSoft : textColor)
                .frame(width: 36, height: 34)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isOn ? Color.brandAccent : Color.clear))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tool.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// Толщина: нажатие — следующая из трёх; кружок показывает её
    private var widthButton: some View {
        Button {
            Haptics.tap()
            controller.width = controller.width.next
        } label: {
            Circle()
                .fill(controller.tool.draws ? textColor : textColor.opacity(0.3))
                .frame(width: [6, 10, 15][controller.width.rawValue], height: [6, 10, 15][controller.width.rawValue])
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .disabled(!controller.tool.draws)
        .accessibilityLabel(controller.width.name)
    }

    private func iconButton(_ icon: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .scaledFont(size: 17)
                .foregroundStyle(textColor.opacity(enabled ? 1 : 0.3))
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// Цвета пера в одну строку
struct InkColorRow: View {
    @Bindable var controller: InkController
    let textColor: Color
    var size: CGFloat = 22

    var body: some View {
        HStack(spacing: 10) {
            ForEach(InkColor.allCases) { item in
                let isOn = controller.color == item && controller.tool.draws
                Button {
                    Haptics.tap()
                    controller.color = item
                    // Цвет у ластика и выделения ни к чему — нажали цвет, значит, хотят рисовать
                    if !controller.tool.draws { controller.tool = .pen }
                } label: {
                    Circle()
                        .fill(item == .ink ? textColor : item.color)
                        .frame(width: size, height: size)
                        .padding(2)
                        .overlay(Circle().stroke(isOn ? textColor : Color.clear, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.name)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}
