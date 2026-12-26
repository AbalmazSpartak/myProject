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

/// Цвета пера и маркера: чёрный («чернила», как обычная ручка) и те же 5, что у маркеров текстовых заметок
enum InkColor: String, CaseIterable, Identifiable {
    case ink, yellow, green, blue, pink, purple
    var id: String { rawValue }

    private var note: NoteColor? { NoteColor(rawValue: rawValue) }

    /// Кружок на панели и цвет маркера. Чёрный в тёмной теме — светлый: так его показывает PencilKit
    var color: Color {
        if let note { return note.color }
        let pen = penColor, dark = darkColor
        return Color(UIColor { $0.userInterfaceStyle == .dark ? dark : pen })
    }

    var name: String { note?.name ?? "Чёрный" }

    /// Перо на светлой бумаге — темнее, иначе жёлтая и зелёная линии почти не видны.
    /// В тёмной теме PencilKit сам делает их светлее
    private var penColor: UIColor {
        let hex: UInt32 = switch self {
        case .ink: 0x1F2421
        case .yellow: 0xB08600
        case .green: 0x3B8F37
        case .blue: 0x2A73BF
        case .pink: 0xC94C86
        case .purple: 0x7353C9
        }
        return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    /// Каким цвет выглядит в тёмной теме
    private var darkColor: UIColor {
        guard let note else { return UIColor(red: 0.914, green: 0.902, blue: 0.867, alpha: 1) }
        return UIColor(note.color)
    }

    /// Для PencilKit — всегда цвет светлой темы: в тёмной он пересчитывает его сам
    func uiColor(for tool: InkTool) -> UIColor {
        if tool == .marker, let note { return UIColor(note.color) }
        return penColor
    }

    /// Линия пера вне листа (список заметок): днём — тёмный оттенок, ночью — светлый, как его показывает PencilKit
    var penSwatch: Color {
        let pen = penColor, dark = darkColor
        return Color(UIColor { $0.userInterfaceStyle == .dark ? dark : pen })
    }

    /// Цвет штриха из рисунка → ближайший из шести; незнакомый цвет — nil
    static func nearest(to color: UIColor) -> InkColor? {
        func parts(_ color: UIColor) -> (CGFloat, CGFloat, CGFloat) {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            return (r, g, b)
        }
        let target = parts(color)
        var best: (item: InkColor, distance: CGFloat)?
        for item in allCases {
            for candidate in [item.penColor] + (item.note.map { [UIColor($0.color)] } ?? []) {
                let c = parts(candidate)
                let distance = pow(c.0 - target.0, 2) + pow(c.1 - target.1, 2) + pow(c.2 - target.2, 2)
                if distance < best?.distance ?? .infinity { best = (item, distance) }
            }
        }
        guard let best, best.distance < 0.12 else { return nil }
        return best.item
    }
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
        case (_, .thick): 7
        }
    }

    var name: String {
        switch self {
        case .thin: "Тонкая линия"
        case .medium: "Средняя линия"
        case .thick: "Толстая линия"
        }
    }

    /// Высота полоски на кнопке толщины
    func bar(for tool: InkTool) -> CGFloat {
        tool == .marker ? [6, 10, 14][rawValue] : [2, 4, 7][rawValue]
    }
}

/// Сглаживание дрожания: насколько выравнивать линию пера и маркера, когда палец отпустили
enum InkSmoothing: Int, CaseIterable, Identifiable {
    case off, light, medium, strong
    var id: Int { rawValue }

    var name: String {
        switch self {
        case .off: String(localized: "Без сглаживания")
        case .light: String(localized: "Слабое")
        case .medium: String(localized: "Среднее")
        case .strong: String(localized: "Сильное")
        }
    }

    /// Окно усреднения (в точках линии) и сколько раз пройти
    var radius: Int { [0, 2, 4, 7][rawValue] }
    var passes: Int { [0, 1, 2, 3][rawValue] }
}

/// Режим рисования и выбранный инструмент; «Отменить» и «Повторить» — по изменениям открытого листа.
/// Один на читалку (рисование на страницах) и свой у листа рукописной заметки
@Observable
final class InkController {
    private static let toolKey = "ink_tool"
    private static let penColorKey = "ink_pen_color"
    private static let markerColorKey = "ink_marker_color"
    private static let penWidthKey = "ink_pen_width"
    private static let markerWidthKey = "ink_marker_width"
    private static let smoothingKey = "ink_smoothing"

    /// Идёт рисование на страницах: листание свайпом и нажатия по тексту выключены
    var isDrawing = false
    /// Подсказка первого включения — над панелью, стрелки ‹ › подсвечены
    var isShowingHint = false
    /// «стр. 2 из 14» — в шапке режима рисования
    var pageText = ""
    var tool: InkTool { didSet { save(); applyTool() } }
    /// У пера и маркера свой цвет и своя толщина
    var penColor: InkColor { didSet { save(); applyTool() } }
    var markerColor: InkColor { didSet { save(); applyTool() } }
    var penWidth: InkWidth { didSet { save(); applyTool() } }
    var markerWidth: InkWidth { didSet { save(); applyTool() } }
    /// Одно на перо и маркер
    var smoothing: InkSmoothing { didSet { save() } }
    private(set) var canUndo = false
    private(set) var canRedo = false
    /// Выделенное инструментом «Выделить»: есть ли оно, общий цвет и общая толщина (разные — nil)
    private(set) var hasSelection = false
    private(set) var selectionColor: InkColor?
    private(set) var selectionWidth: InkWidth?

    @ObservationIgnored private weak var canvas: PKCanvasView?
    @ObservationIgnored private weak var session: InkCanvasView.Coordinator?
    @ObservationIgnored private var history: [PKDrawing] = []
    @ObservationIgnored private var future: [PKDrawing] = []

    init() {
        let defaults = UserDefaults.standard
        // «Выделить» не запоминаем: открыв рисование, сразу рисуют, а не выбирают
        let stored = defaults.string(forKey: Self.toolKey).flatMap(InkTool.init(rawValue:)) ?? .pen
        tool = stored == .select ? .pen : stored
        penColor = defaults.string(forKey: Self.penColorKey).flatMap(InkColor.init(rawValue:)) ?? .blue
        markerColor = defaults.string(forKey: Self.markerColorKey).flatMap(InkColor.init(rawValue:)) ?? .yellow
        penWidth = (defaults.object(forKey: Self.penWidthKey) as? Int).flatMap(InkWidth.init(rawValue:)) ?? .medium
        markerWidth = (defaults.object(forKey: Self.markerWidthKey) as? Int).flatMap(InkWidth.init(rawValue:)) ?? .medium
        smoothing = (defaults.object(forKey: Self.smoothingKey) as? Int).flatMap(InkSmoothing.init(rawValue:)) ?? .off
    }

    /// Цвет и толщина выбранного инструмента (у ластика и выделения — как у пера)
    var color: InkColor {
        get { tool == .marker ? markerColor : penColor }
        set { if tool == .marker { markerColor = newValue } else { penColor = newValue } }
    }

    var width: InkWidth {
        get { tool == .marker ? markerWidth : penWidth }
        set { if tool == .marker { markerWidth = newValue } else { penWidth = newValue } }
    }

    static let hintShownKey = "ink_hint_shown"

    /// Включили рисование: в первый раз — подсказка над панелью
    func start() {
        isDrawing = true
        isShowingHint = !UserDefaults.standard.bool(forKey: Self.hintShownKey)
    }

    func dismissHint() {
        isShowingHint = false
        UserDefaults.standard.set(true, forKey: Self.hintShownKey)
    }

    /// Выделение изменилось — панель показывает его цвет и толщину
    func selectionChanged(_ strokes: [PKStroke]) {
        let colors = Set(strokes.map { InkColor.nearest(to: $0.ink.color) })
        let widths = Set(strokes.map(InkRestyle.width(of:)))
        let color = colors.count == 1 ? colors.first ?? nil : nil
        let width = widths.count == 1 ? widths.first : nil
        if hasSelection != !strokes.isEmpty { hasSelection = !strokes.isEmpty }
        if selectionColor != color { selectionColor = color }
        if selectionWidth != width { selectionWidth = width }
    }

    /// Перекрасить выделенное: перо остаётся пером, маркер — маркером
    func recolorSelection(_ color: InkColor) {
        session?.restyleSelection { InkRestyle.recolored($0, to: color) }
    }

    func rewidthSelection(_ width: InkWidth) {
        session?.restyleSelection { InkRestyle.resized($0, to: width) }
    }

    /// «Вставить»: скопированное — на открытый лист, сразу выделенным, чтобы его можно было перетащить
    func paste() {
        guard let copied = InkClipboard.shared.drawing, let session else { return }
        tool = .select
        session.paste(copied)
    }

    /// Сколько штрихов на листе было до новой линии — чтобы выпрямлять только что нарисованную
    var strokeCount: Int { history.last?.strokes.count ?? 0 }
    /// Рисунок листа до последней правки
    var currentDrawing: PKDrawing? { history.last }

    var pkTool: PKTool {
        switch tool {
        case .eraser: PKEraserTool(.vector)
        case .marker: PKInkingTool(.marker, color: markerColor.uiColor(for: .marker), width: markerWidth.points(for: .marker))
        // У «Выделить» лист не рисует — инструмент любой
        case .pen, .select: PKInkingTool(.pen, color: penColor.uiColor(for: .pen), width: penWidth.points(for: .pen))
        }
    }

    private func save() {
        let defaults = UserDefaults.standard
        defaults.set(tool.rawValue, forKey: Self.toolKey)
        defaults.set(penColor.rawValue, forKey: Self.penColorKey)
        defaults.set(markerColor.rawValue, forKey: Self.markerColorKey)
        defaults.set(penWidth.rawValue, forKey: Self.penWidthKey)
        defaults.set(markerWidth.rawValue, forKey: Self.markerWidthKey)
        defaults.set(smoothing.rawValue, forKey: Self.smoothingKey)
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
    /// Свайп двумя пальцами: −1 — назад, 1 — вперёд (листание страниц, пока один палец рисует)
    var onSwipe: ((Int) -> Void)?
    /// Поля, по которым выравнивается один выделенный рисунок (на странице — колонка текста)
    var alignInsets = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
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
        host.onSwipe = isEditing ? onSwipe : nil
        host.selection.alignInsets = alignInsets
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

        func restyleSelection(_ change: (PKStroke) -> PKStroke) {
            host?.selection.restyle(change)
        }

        /// Выделение изменилось — панели об этом
        func selectionChanged(_ strokes: [PKStroke]) {
            parent.controller.selectionChanged(strokes)
        }

        /// Вставка: скопированное ставится серединой в середину листа (большое — уменьшается, чтобы влезло)
        func paste(_ copied: PKDrawing) {
            guard let host, !copied.strokes.isEmpty else { return }
            let size = copied.bounds.size, area = host.canvas.bounds
            let scale = min(1, area.width * 0.8 / max(size.width, 1), area.height * 0.6 / max(size.height, 1))
            let place = CGAffineTransform(translationX: -copied.bounds.midX, y: -copied.bounds.midY)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: area.midX, y: area.midY))
            let current = drawing
            let pasted = InkGroup.rekeyed(copied.strokes).map { stroke in
                var placed = stroke
                placed.transform = stroke.transform.concatenating(place)
                return placed
            }
            edit(PKDrawing(strokes: current.strokes + pasted))
            host.selection.select(Set(current.strokes.count..<(current.strokes.count + pasted.count)))
            Haptics.tap()
        }

        /// «Выделить» — лист не рисует, пальцы забирает слой выделения
        func toolChanged(_ tool: InkTool) {
            guard let host else { return }
            host.canvas.drawingGestureRecognizer.isEnabled = tool != .select
            host.selection.isActive = tool == .select
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isApplying, parent.isEditing else { return }
            var drawing = canvasView.drawing
            // Ластик не стирает закреплённое
            if parent.controller.tool == .eraser, let previous = parent.controller.currentDrawing,
               let restored = InkLock.protected(drawing, previous: previous) {
                drawing = restored
                set(drawing, on: canvasView)
                // Задели только закреплённое — ничего не стёрлось, правки нет
                if restored.strokes.count == previous.strokes.count { return }
            }
            // В конце линии палец задержали — линия становится прямой; иначе — сглаживается дрожание (если включено)
            let straighten = host?.takeStraighten() == true
            if parent.controller.tool.draws, drawing.strokes.count > parent.controller.strokeCount, let last = drawing.strokes.last {
                if straighten {
                    drawing.strokes[drawing.strokes.count - 1] = InkStraightener.straight(last)
                    set(drawing, on: canvasView)
                } else if parent.controller.smoothing != .off {
                    drawing.strokes[drawing.strokes.count - 1] = InkSmoother.smooth(last, level: parent.controller.smoothing)
                    set(drawing, on: canvasView)
                }
            }
            parent.controller.record(drawing)
            schedule(drawing)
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

/// Лист PencilKit и над ним слой выделения; свайп двумя пальцами листает
final class InkHostView: UIView, UIGestureRecognizerDelegate {
    let canvas = PKCanvasView()
    let selection = InkSelectionView()
    var onSwipe: ((Int) -> Void)?
    private let twoFingers = UIPanGestureRecognizer()
    /// Задержка пальца в конце линии: где палец стоит, ждём полсекунды
    private var holdPoint: CGPoint?
    private var holdTask: Task<Void, Never>?
    private var straightenNext = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        addSubview(canvas)
        addSubview(selection)
        twoFingers.minimumNumberOfTouches = 2
        twoFingers.maximumNumberOfTouches = 2
        twoFingers.delegate = self
        twoFingers.addTarget(self, action: #selector(swiped(_:)))
        addGestureRecognizer(twoFingers)
        canvas.drawingGestureRecognizer.addTarget(self, action: #selector(drawingMoved(_:)))
    }

    /// Линию закончили с задержкой пальца — выпрямить (спрашивают один раз на линию)
    func takeStraighten() -> Bool {
        defer { straightenNext = false }
        return straightenNext
    }

    /// Следим за пальцем, пока он рисует: стоит на месте полсекунды — линия станет прямой, когда его отпустят.
    /// Сдвинулся дальше — значит, это была пауза посреди рисунка, выпрямлять не нужно
    @objc private func drawingMoved(_ gesture: UIGestureRecognizer) {
        let point = gesture.location(in: canvas)
        switch gesture.state {
        case .began:
            straightenNext = false
            restartHold(at: point, start: point)
        case .changed:
            guard let holdPoint, hypot(point.x - holdPoint.x, point.y - holdPoint.y) > 6 else { return }
            straightenNext = false
            restartHold(at: point, start: strokeStart ?? point)
        default:
            holdTask?.cancel()
            holdPoint = nil
        }
    }

    private var strokeStart: CGPoint?

    private func restartHold(at point: CGPoint, start: CGPoint) {
        holdPoint = point
        strokeStart = start
        holdTask?.cancel()
        holdTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self, let start = self.strokeStart else { return }
            // Точку или совсем короткий штрих не выпрямляем
            guard hypot(point.x - start.x, point.y - start.y) > 20 else { return }
            self.straightenNext = true
            Haptics.tap()
        }
    }

    @objc private func swiped(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            // Первый палец мог начать линию — второй палец её отменяет
            canvas.drawingGestureRecognizer.isEnabled = false
            canvas.drawingGestureRecognizer.isEnabled = true
        case .ended:
            let move = gesture.translation(in: self)
            if abs(move.x) > 60, abs(move.x) > abs(move.y) * 1.5 { onSwipe?(move.x < 0 ? 1 : -1) }
        default:
            break
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === twoFingers else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        // Есть выделение — два пальца растягивают его, а не листают
        return onSwipe != nil && !selection.hasSelection
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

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
final class InkSelectionView: UIView, UIGestureRecognizerDelegate {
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
    var hasSelection: Bool { isActive && !selected.isEmpty }
    private var mode: Mode?
    private var lasso: [CGPoint] = []
    /// Рисунок до начала жеста и то, как его сейчас сдвинули или растянули
    private var base: PKDrawing?
    private var shift = CGAffineTransform.identity
    /// Два пальца: растягивают и поворачивают вокруг середины рамки одновременно
    private var pinchCenter = CGPoint.zero
    private var pinchMinScale: CGFloat = 0.1
    private var pinchScale: CGFloat = 1
    private var pinchAngle: CGFloat = 0
    private var activeTwoFinger = 0
    /// Поворот «прилип» к 0°, 90°, 180° или 270° — чтобы вибрировать один раз при прилипании
    private var isSnapped = true

    private let lassoLayer = CAShapeLayer()
    private let frameLayer = CAShapeLayer()
    private let handlesLayer = CAShapeLayer()
    private let deleteButton = UIButton(type: .system)
    private let rotateLeftButton = UIButton(type: .system)
    private let rotateRightButton = UIButton(type: .system)
    private let mirrorButton = UIButton(type: .system)
    private let copyButton = UIButton(type: .system)
    private let groupButton = UIButton(type: .system)
    private let orderButton = UIButton(type: .system)
    private let lockButton = UIButton(type: .system)
    var alignInsets = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
    /// Кнопки над рамкой: повернуть против и по часовой стрелке, удалить
    private let actions = UIStackView()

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
        config.image = UIImage(systemName: "trash")
        config.cornerStyle = .capsule
        config.baseBackgroundColor = .systemRed
        config.baseForegroundColor = .white
        config.buttonSize = .small
        deleteButton.configuration = config
        deleteButton.accessibilityLabel = "Удалить"
        deleteButton.addAction(UIAction { [weak self] _ in self?.deleteSelected() }, for: .touchUpInside)

        for (button, icon, label, angle) in [(rotateLeftButton, "rotate.left", "Повернуть против часовой стрелки", -CGFloat.pi / 2),
                                             (rotateRightButton, "rotate.right", "Повернуть по часовой стрелке", CGFloat.pi / 2)] {
            var rotate = UIButton.Configuration.filled()
            rotate.image = UIImage(systemName: icon)
            rotate.cornerStyle = .capsule
            rotate.baseBackgroundColor = accent
            rotate.baseForegroundColor = .white
            rotate.buttonSize = .small
            button.configuration = rotate
            button.accessibilityLabel = label
            button.addAction(UIAction { [weak self] _ in self?.rotateSelected(by: angle) }, for: .touchUpInside)
        }
        var mirror = UIButton.Configuration.filled()
        mirror.image = UIImage(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right")
        mirror.cornerStyle = .capsule
        mirror.baseBackgroundColor = accent
        mirror.baseForegroundColor = .white
        mirror.buttonSize = .small
        mirrorButton.configuration = mirror
        mirrorButton.accessibilityLabel = "Отразить зеркально"
        mirrorButton.addAction(UIAction { [weak self] _ in self?.mirrorSelected() }, for: .touchUpInside)

        var copy = mirror
        copy.image = UIImage(systemName: "plus.square.on.square")
        copyButton.configuration = copy
        copyButton.accessibilityLabel = "Копия"
        copyButton.accessibilityHint = "Копия встаёт рядом; скопированное можно вставить и на другой странице"
        copyButton.addAction(UIAction { [weak self] _ in self?.copySelected() }, for: .touchUpInside)

        actions.axis = .horizontal
        actions.spacing = 8
        groupButton.configuration = mirror
        groupButton.addAction(UIAction { [weak self] _ in self?.toggleGroup() }, for: .touchUpInside)

        var order = mirror
        order.image = UIImage(systemName: "square.3.layers.3d")
        orderButton.configuration = order
        orderButton.accessibilityLabel = "Расположить"
        orderButton.showsMenuAsPrimaryAction = true
        // «Расположить»: порядок «кто сверху» и выравнивание — одной кнопкой, иначе ряд не влезает в ширину iPhone
        let align: [(String, String, Edge)] = [("По левому краю", "align.horizontal.left", .left),
                                              ("По центру", "align.horizontal.center", .centerX),
                                              ("По правому краю", "align.horizontal.right", .right),
                                              ("По верху", "align.vertical.top", .top),
                                              ("По середине", "align.vertical.center", .centerY),
                                              ("По низу", "align.vertical.bottom", .bottom)]
        orderButton.menu = UIMenu(children: [
            UIMenu(title: "Порядок", options: .displayInline, children: [
                UIAction(title: "На передний план", image: UIImage(systemName: "arrow.up.to.line")) { [weak self] _ in self?.reorder(.front) },
                UIAction(title: "Вперёд", image: UIImage(systemName: "arrow.up")) { [weak self] _ in self?.reorder(.forward) },
                UIAction(title: "Назад", image: UIImage(systemName: "arrow.down")) { [weak self] _ in self?.reorder(.backward) },
                UIAction(title: "На задний план", image: UIImage(systemName: "arrow.down.to.line")) { [weak self] _ in self?.reorder(.back) }
            ]),
            UIMenu(title: "Выровнять", options: .displayInline, children: align.map { title, icon, edge in
                UIAction(title: title, image: UIImage(systemName: icon)) { [weak self] _ in self?.align(edge) }
            })
        ])

        lockButton.configuration = mirror
        lockButton.addAction(UIAction { [weak self] _ in self?.toggleLock() }, for: .touchUpInside)

        [rotateLeftButton, rotateRightButton, mirrorButton, copyButton, groupButton, orderButton, lockButton, deleteButton]
            .forEach(actions.addArrangedSubview)
        actions.isHidden = true
        addSubview(actions)

        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        let rotation = UIRotationGestureRecognizer(target: self, action: #selector(rotated(_:)))
        pinch.delegate = self
        rotation.delegate = self
        addGestureRecognizer(pinch)
        addGestureRecognizer(rotation)
    }

    /// Растягивать и поворачивать можно одним движением двух пальцев
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        let twoFinger: (UIGestureRecognizer) -> Bool = { $0 is UIPinchGestureRecognizer || $0 is UIRotationGestureRecognizer }
        return twoFinger(gestureRecognizer) && twoFinger(other)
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
            selected = InkGroup.expanded([index], in: drawing)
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
        twoFinger(gesture.state) { pinchScale = gesture.scale }
    }

    @objc private func rotated(_ gesture: UIRotationGestureRecognizer) {
        twoFinger(gesture.state) { pinchAngle = gesture.rotation }
    }

    /// Общий ход жестов двух пальцев: первый начавшийся запоминает рисунок, последний закончившийся — сохраняет
    private func twoFinger(_ state: UIGestureRecognizer.State, update: () -> Void) {
        guard !selected.isEmpty, !isLockedSelection || base != nil else { return }
        switch state {
        case .began:
            activeTwoFinger += 1
            if activeTwoFinger == 1 {
                guard let drawing = session?.drawing, let frame = selectionFrame(in: drawing) else { return }
                base = drawing
                pinchCenter = CGPoint(x: frame.midX, y: frame.midY)
                pinchMinScale = 12 / max(frame.width, frame.height, 12)
                pinchScale = 1
                pinchAngle = 0
                isSnapped = true
                mode = nil
            }
            update()
        case .changed:
            update()
            guard base != nil else { return }
            let scale = min(max(pinchScale, pinchMinScale), Self.maxScale)
            preview(Self.scaling(scale, around: pinchCenter, rotation: snapped(pinchAngle)))
        case .ended, .cancelled, .failed:
            activeTwoFinger = max(activeTwoFinger - 1, 0)
            guard activeTwoFinger == 0 else { return }
            if state == .ended {
                finishTransform()
            } else {
                if let base { session?.preview(base) }
                base = nil
            }
        default:
            break
        }
    }

    /// Поворот возле 0°, 90°, 180°, 270° (в пределах 5°) — ровно на них, с короткой вибрацией
    private func snapped(_ angle: CGFloat) -> CGFloat {
        let quarter = CGFloat.pi / 2
        let nearest = (angle / quarter).rounded() * quarter
        let snaps = abs(angle - nearest) < 5 * .pi / 180
        if snaps, !isSnapped { Haptics.tap() }
        isSnapped = snaps
        return snaps ? nearest : angle
    }

    /// Цвет или толщина выделенного — с панели
    func restyle(_ change: (PKStroke) -> PKStroke) {
        guard let drawing = session?.drawing, !selected.isEmpty else { return }
        let result = PKDrawing(strokes: drawing.strokes.enumerated().map { selected.contains($0.offset) ? change($0.element) : $0.element })
        session?.edit(result)
        updateFrame(selectionFrame(in: result))
    }

    /// Выделено только закреплённое — двигать и менять нельзя, можно только открепить
    private var isLockedSelection: Bool {
        guard let drawing = session?.drawing, !selected.isEmpty else { return false }
        return selected.allSatisfy { drawing.strokes.indices.contains($0) && InkLock.isLocked(drawing.strokes[$0]) }
    }

    /// «Закрепить» / «Открепить»
    private func toggleLock() {
        guard let drawing = session?.drawing, !selected.isEmpty else { return }
        let lock = !isLockedSelection
        let result = PKDrawing(strokes: drawing.strokes.enumerated().map { index, stroke in
            selected.contains(index) ? InkLock.set(stroke, locked: lock) : stroke
        })
        session?.edit(result)
        updateFrame(selectionFrame(in: result))
        Haptics.tap()
    }

    private enum Edge { case left, centerX, right, top, centerY, bottom }

    /// Выровнять: несколько рисунков (группа — один рисунок) — друг по другу, по краю общей рамки;
    /// один — по полям листа (на странице — по колонке текста)
    private func align(_ edge: Edge) {
        guard let drawing = session?.drawing else { return }
        var objects: [String: [Int]] = [:]
        for index in selected where drawing.strokes.indices.contains(index) {
            let stroke = drawing.strokes[index]
            let key = InkGroup.key(of: stroke).map { "g\($0.timeIntervalSinceReferenceDate)" } ?? "s\(index)"
            objects[key, default: []].append(index)
        }
        let bounds = objects.values.map { indices in
            indices.dropFirst().reduce(drawing.strokes[indices[0]].renderBounds) { $0.union(drawing.strokes[$1].renderBounds) }
        }
        guard !bounds.isEmpty else { return }
        let target = bounds.count > 1 ? bounds.dropFirst().reduce(bounds[0]) { $0.union($1) } : self.bounds.inset(by: alignInsets)
        var shifts: [Int: CGAffineTransform] = [:]
        for (indices, box) in zip(objects.values, bounds) {
            let dx: CGFloat, dy: CGFloat
            switch edge {
            case .left: (dx, dy) = (target.minX - box.minX, 0)
            case .centerX: (dx, dy) = (target.midX - box.midX, 0)
            case .right: (dx, dy) = (target.maxX - box.maxX, 0)
            case .top: (dx, dy) = (0, target.minY - box.minY)
            case .centerY: (dx, dy) = (0, target.midY - box.midY)
            case .bottom: (dx, dy) = (0, target.maxY - box.maxY)
            }
            for index in indices { shifts[index] = CGAffineTransform(translationX: dx, y: dy) }
        }
        let result = PKDrawing(strokes: drawing.strokes.enumerated().map { index, stroke in
            shifts[index].map { InkPlacement.moved(stroke, by: $0) } ?? stroke
        })
        session?.edit(result)
        updateFrame(selectionFrame(in: result))
        Haptics.tap()
    }

    private enum Order { case front, forward, backward, back }

    /// Порядок «кто сверху»: выделенное (группа — целиком) переезжает поверх или под другие линии, на шаг или до конца
    private func reorder(_ order: Order) {
        guard let drawing = session?.drawing else { return }
        let strokes = drawing.strokes
        let picked = selected.sorted().filter(strokes.indices.contains)
        guard let lowest = picked.first, let highest = picked.last else { return }
        let others = strokes.indices.filter { !selected.contains($0) }
        let below = switch order {
        case .front: others.count
        case .back: 0
        case .forward: min(others.count, others.filter { $0 < highest }.count + 1)
        case .backward: max(0, others.filter { $0 < lowest }.count - 1)
        }
        let result = others[..<below].map { strokes[$0] } + picked.map { strokes[$0] } + others[below...].map { strokes[$0] }
        selected = Set(below..<(below + picked.count))
        session?.edit(PKDrawing(strokes: result))
        updateFrame(selectionFrame(in: PKDrawing(strokes: result)))
        Haptics.tap()
    }

    /// Выделенное — одна группа целиком (тогда кнопка разгруппирует)
    private func selectionIsGroup(in drawing: PKDrawing) -> Bool {
        let keys = Set(selected.map { drawing.strokes.indices.contains($0) ? InkGroup.key(of: drawing.strokes[$0]) : nil })
        return selected.count > 1 && keys.count == 1 && keys.first != nil
    }

    /// «Сгруппировать» / «Разгруппировать»
    private func toggleGroup() {
        guard let drawing = session?.drawing, selected.count > 1 else { return }
        let ungroup = selectionIsGroup(in: drawing)
        let key = InkGroup.newKey()
        let now = Date()
        let result = PKDrawing(strokes: drawing.strokes.enumerated().map { index, stroke in
            guard selected.contains(index) else { return stroke }
            // Разгруппировать — каждой линии снова обычную дату создания
            return InkGroup.marked(stroke, with: ungroup ? now.addingTimeInterval(Double(index) / 1000) : key)
        })
        session?.edit(result)
        updateFrame(selectionFrame(in: result))
        Haptics.tap()
    }

    /// Выделить эти штрихи (вставка)
    func select(_ indices: Set<Int>) {
        selected = indices
        mode = nil
        base = nil
        if let drawing = session?.drawing { updateFrame(selectionFrame(in: drawing)) }
    }

    /// «Копия»: рядом встаёт такая же (чуть ниже и правее) и выделяется; её же запоминаем — вставить на другой странице
    private func copySelected() {
        guard let drawing = session?.drawing, !selected.isEmpty else { return }
        let originals = selected.sorted().compactMap { drawing.strokes.indices.contains($0) ? drawing.strokes[$0] : nil }
        InkClipboard.shared.store(originals)
        let offset = CGAffineTransform(translationX: 20, y: 20)
        let copies = InkGroup.rekeyed(originals).map { stroke in
            var copy = stroke
            copy.transform = stroke.transform.concatenating(offset)
            return copy
        }
        let result = PKDrawing(strokes: drawing.strokes + copies)
        selected = Set(drawing.strokes.count..<result.strokes.count)
        session?.edit(result)
        updateFrame(selectionFrame(in: result))
        Haptics.tap()
    }

    /// Отразить выделенное слева направо вокруг середины рамки (сверху вниз — отразить и повернуть на 180°)
    private func mirrorSelected() {
        guard let drawing = session?.drawing, let frame = selectionFrame(in: drawing) else { return }
        let flip = CGAffineTransform(translationX: -frame.midX, y: 0)
            .concatenating(CGAffineTransform(scaleX: -1, y: 1))
            .concatenating(CGAffineTransform(translationX: frame.midX, y: 0))
        let result = transformed(drawing, by: flip)
        session?.edit(result)
        updateFrame(selectionFrame(in: result))
        Haptics.tap()
    }

    /// Кнопки ↺ ↻: повернуть выделенное на четверть оборота вокруг середины рамки
    private func rotateSelected(by angle: CGFloat) {
        guard let drawing = session?.drawing, let frame = selectionFrame(in: drawing) else { return }
        let result = transformed(drawing, by: Self.scaling(1, around: CGPoint(x: frame.midX, y: frame.midY), rotation: angle))
        session?.edit(result)
        updateFrame(selectionFrame(in: result))
        Haptics.tap()
    }

    /// Начало протягивания: уголок рамки — растягивать, внутри рамки — двигать, мимо — петля нового выделения
    private func begin(at point: CGPoint) {
        guard let drawing = session?.drawing else { return }
        shift = .identity
        if !isLockedSelection, let frame = selectionFrame(in: drawing) {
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
            if let point = lasso.first, let index = Self.stroke(at: point, in: drawing) { selected = InkGroup.expanded([index], in: drawing) }
            updateFrame(selectionFrame(in: drawing))
            return
        }
        selected = Set(drawing.strokes.indices.filter { index in
            let points = Self.samples(of: drawing.strokes[index])
            guard !points.isEmpty else { return false }
            let inside = points.filter { path.contains($0) }.count
            return inside * 2 >= points.count
        })
        // Петля обходит закреплённое — чтобы не утащить его вместе с соседними линиями
        selected = InkGroup.expanded(selected, in: drawing).filter { !InkLock.isLocked(drawing.strokes[$0]) }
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
        let drawing = session?.drawing
        let locked = frame != nil && isLockedSelection
        // Закреплённое панель не перекрашивает
        session?.selectionChanged(frame == nil || locked ? [] : selected.sorted().compactMap { index in
            drawing.flatMap { $0.strokes.indices.contains(index) ? $0.strokes[index] : nil }
        })
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let frame else {
            frameLayer.path = nil
            handlesLayer.path = nil
            actions.isHidden = true
            return
        }
        frameLayer.path = UIBezierPath(rect: frame).cgPath
        frameLayer.strokeColor = (locked ? UIColor.systemGray : UIColor(Color.brandTint)).cgColor
        // Группа — одна кнопка: несколько линий — «Сгруппировать», целая группа — «Разгруппировать»
        if let drawing {
            let isGroup = selectionIsGroup(in: drawing)
            groupButton.isHidden = selected.count < 2 || locked
            groupButton.configuration?.image = UIImage(systemName: isGroup ? "rectangle.3.offgrid" : "rectangle.3.group")
            groupButton.accessibilityLabel = isGroup ? "Разгруппировать" : "Сгруппировать"
        }
        let handles = UIBezierPath()
        for corner in Self.corners(of: frame) {
            handles.append(UIBezierPath(arcCenter: corner, radius: Self.handleRadius, startAngle: 0, endAngle: .pi * 2, clockwise: true))
        }
        handlesLayer.path = locked ? nil : handles.cgPath
        // Закреплённое: из кнопок — только открытый замок
        for button in [rotateLeftButton, rotateRightButton, mirrorButton, copyButton, orderButton, deleteButton] { button.isHidden = locked }
        lockButton.configuration?.image = UIImage(systemName: locked ? "lock.open" : "lock")
        lockButton.accessibilityLabel = locked ? "Открепить" : "Закрепить"
        // ↺ ↻ «Удалить» — над рамкой, а у верхнего края — под ней; пока тянут, не мешают
        let size = actions.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let y = frame.minY - size.height - 14 > 0 ? frame.minY - size.height - 14 : frame.maxY + 14
        let x = min(max(frame.midX - size.width / 2, 4), max(bounds.width - size.width - 4, 4))
        actions.frame = CGRect(x: x, y: y, width: size.width, height: size.height)
        actions.isHidden = base != nil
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

    private static func scaling(_ scale: CGFloat, around point: CGPoint, rotation: CGFloat = 0) -> CGAffineTransform {
        CGAffineTransform(translationX: -point.x, y: -point.y)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(rotationAngle: rotation))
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

    static func moved(_ stroke: PKStroke, by transform: CGAffineTransform) -> PKStroke {
        var result = stroke
        result.transform = stroke.transform.concatenating(transform)
        return result
    }

    /// Как штрих выглядит: цвет (для списка заметок) и маркер ли это
    static func look(of stroke: InkStroke) -> (color: Color, isMarker: Bool) {
        guard let ink = drawing(stroke)?.strokes.first?.ink else { return (.brandDark, false) }
        let isMarker = ink.inkType == .marker
        guard let item = InkColor.nearest(to: ink.color) else { return (.brandDark, isMarker) }
        return (isMarker ? item.color : item.penSwatch, isMarker)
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
            // Сдвигаем каждую линию сама по себе: метки группы и закрепления остаются в ней как есть
            result.append(contentsOf: drawing.strokes.map { InkPlacement.moved($0, by: transform) })
        }
        return PKDrawing(strokes: result)
    }

    /// Нарисованное на странице → штрихи книги: каждый держится за символ, ближайший к его середине
    static func strokes(from drawing: PKDrawing, layout: ReaderPageLayout, origin: CGPoint, fontSize: CGFloat) -> [InkStroke] {
        // Группа держится за одно слово — у своей середины: при смене шрифта переезжает целиком, не расползаясь
        var groupBounds: [Date: CGRect] = [:]
        for stroke in drawing.strokes {
            guard let key = InkGroup.key(of: stroke) else { continue }
            groupBounds[key] = groupBounds[key].map { $0.union(stroke.renderBounds) } ?? stroke.renderBounds
        }
        return drawing.strokes.compactMap { stroke in
            let bounds = InkGroup.key(of: stroke).flatMap { groupBounds[$0] } ?? stroke.renderBounds
            let point = CGPoint(x: bounds.midX - origin.x, y: bounds.midY - origin.y)
            guard var index = layout.index(at: point, exact: false) else { return nil }
            // Между кусками абзацев — «\n»: берём последний символ куска перед ним
            if index > 0, layout.text.character(at: index) == 10 { index -= 1 }
            guard let position = layout.paragraphPosition(of: NSRange(location: index, length: 1)) else { return nil }
            let rect = layout.rect(of: index)
            let shift = CGAffineTransform(translationX: -(origin.x + rect.minX), y: -(origin.y + rect.minY))
            let local = PKDrawing(strokes: [moved(stroke, by: shift)])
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

// MARK: - Закрепление

/// Закреплённая линия: особое «зерно» случайности (на вид пера и маркера оно не влияет) — метка живёт в самой линии
enum InkLock {
    private static let seed: UInt32 = 0x10C4_ED00

    static func isLocked(_ stroke: PKStroke) -> Bool { stroke.randomSeed == seed }

    static func set(_ stroke: PKStroke, locked: Bool) -> PKStroke {
        var result = stroke
        result.randomSeed = locked ? seed : UInt32.random(in: 1..<seed)
        return result
    }

    /// Чем линию узнать после стирания: дата создания и место
    private static func identity(_ stroke: PKStroke) -> String {
        "\(stroke.path.creationDate.timeIntervalSinceReferenceDate)-\(stroke.renderBounds)"
    }

    /// Ластик задел закреплённое — возвращаем его, остальное стирается как обычно
    static func protected(_ drawing: PKDrawing, previous: PKDrawing) -> PKDrawing? {
        let lockedBefore = previous.strokes.filter(isLocked)
        guard !lockedBefore.isEmpty, drawing.strokes.filter(isLocked).count < lockedBefore.count,
              drawing.strokes.count <= previous.strokes.count else { return nil }
        let kept = Set(drawing.strokes.map(identity))
        return PKDrawing(strokes: previous.strokes.filter { isLocked($0) || kept.contains(identity($0)) })
    }
}

// MARK: - Группы

/// Группа линий: метка — дата создания линии в 2001 году (настоящие линии нарисованы сейчас).
/// Метка живёт внутри самой линии — переживает отмену, копирование, вставку и сохранение без отдельного списка групп
enum InkGroup {
    private static let limit: TimeInterval = 365 * 86_400

    static func key(of stroke: PKStroke) -> Date? {
        let seconds = stroke.path.creationDate.timeIntervalSinceReferenceDate
        return seconds > 0 && seconds < limit ? stroke.path.creationDate : nil
    }

    static func newKey() -> Date { Date(timeIntervalSinceReferenceDate: .random(in: 1..<limit)) }

    static func marked(_ stroke: PKStroke, with date: Date) -> PKStroke {
        var result = stroke
        result.path = PKStrokePath(controlPoints: Array(stroke.path), creationDate: date)
        return result
    }

    /// Копия группы — своя группа, отдельная от оригинала
    static func rekeyed(_ strokes: [PKStroke]) -> [PKStroke] {
        var keys: [Date: Date] = [:]
        return strokes.map { stroke in
            guard let key = key(of: stroke) else { return stroke }
            if keys[key] == nil { keys[key] = newKey() }
            return marked(stroke, with: keys[key] ?? newKey())
        }
    }

    /// Выделили часть группы — выделяется вся
    static func expanded(_ indices: Set<Int>, in drawing: PKDrawing) -> Set<Int> {
        let keys = Set(indices.compactMap { drawing.strokes.indices.contains($0) ? key(of: drawing.strokes[$0]) : nil })
        guard !keys.isEmpty else { return indices }
        return indices.union(drawing.strokes.indices.filter { index in key(of: drawing.strokes[index]).map(keys.contains) ?? false })
    }
}

// MARK: - Цвет и толщина готовых линий

enum InkRestyle {
    private static func tool(of stroke: PKStroke) -> InkTool { stroke.ink.inkType == .marker ? .marker : .pen }

    /// Толщина линии на листе: середина размеров точек с учётом того, как линию растягивали
    private static func lineWidth(of stroke: PKStroke) -> CGFloat {
        let sizes = stroke.path.map(\.size.width).sorted()
        guard !sizes.isEmpty else { return 0 }
        let t = stroke.transform
        return sizes[sizes.count / 2] * sqrt(t.a * t.a + t.b * t.b)
    }

    /// Какой из трёх толщин линия ближе
    static func width(of stroke: PKStroke) -> InkWidth {
        let current = lineWidth(of: stroke), tool = tool(of: stroke)
        return InkWidth.allCases.min { abs($0.points(for: tool) - current) < abs($1.points(for: tool) - current) } ?? .medium
    }

    static func recolored(_ stroke: PKStroke, to color: InkColor) -> PKStroke {
        var result = stroke
        result.ink = PKInk(stroke.ink.inkType, color: color.uiColor(for: tool(of: stroke)))
        return result
    }

    /// Новая толщина: все точки — в одно и то же число раз, нажим (где толще, где тоньше) сохраняется
    static func resized(_ stroke: PKStroke, to width: InkWidth) -> PKStroke {
        let current = lineWidth(of: stroke)
        guard current > 0 else { return stroke }
        let factor = width.points(for: tool(of: stroke)) / current
        let path = stroke.path
        let points = path.map { point in
            PKStrokePoint(location: point.location, timeOffset: point.timeOffset,
                          size: CGSize(width: point.size.width * factor, height: point.size.height * factor),
                          opacity: point.opacity, force: point.force, azimuth: point.azimuth, altitude: point.altitude)
        }
        var result = stroke
        result.path = PKStrokePath(controlPoints: points, creationDate: path.creationDate)
        return result
    }
}

// MARK: - Копирование

/// Скопированный рисунок — общий для всех страниц и листов рукописных заметок, пока приложение открыто
@Observable
final class InkClipboard {
    static let shared = InkClipboard()
    private(set) var drawing: PKDrawing?

    /// Штрихи — в точках листа, со всеми поворотами и растяжениями
    func store(_ strokes: [PKStroke]) {
        drawing = strokes.isEmpty ? nil : PKDrawing(strokes: strokes)
    }

    func clear() { drawing = nil }
}

// MARK: - Прямые линии

/// Линия, законченная задержкой пальца, — прямая от начала до конца; почти ровная (до 8°) — строго по горизонтали или вертикали
enum InkStraightener {
    static func straight(_ stroke: PKStroke) -> PKStroke {
        let path = stroke.path
        guard let first = path.first, let last = path.last else { return stroke }
        let start = first.location
        var end = last.location
        let dx = end.x - start.x, dy = end.y - start.y
        let angle = abs(atan2(dy, dx)) * 180 / .pi
        if angle < 8 || angle > 172 { end.y = start.y }
        if abs(angle - 90) < 8 { end.x = start.x }
        let length = hypot(end.x - start.x, end.y - start.y)
        let count = max(2, Int(length / 4))
        // Толщина и нажим — как в середине нарисованной линии
        let middle = path[path.count / 2]
        let duration = last.timeOffset - first.timeOffset
        let points = (0..<count).map { index -> PKStrokePoint in
            let t = CGFloat(index) / CGFloat(count - 1)
            return PKStrokePoint(location: CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t),
                                 timeOffset: first.timeOffset + duration * t, size: middle.size, opacity: middle.opacity,
                                 force: middle.force, azimuth: middle.azimuth, altitude: middle.altitude)
        }
        return PKStroke(ink: stroke.ink, path: PKStrokePath(controlPoints: points, creationDate: path.creationDate),
                        transform: stroke.transform, mask: stroke.mask)
    }
}

// MARK: - Сглаживание дрожания

/// Линия без дрожания: каждая точка — среднее соседних (у концов окно меньше, начало и конец остаются на месте).
/// Сильнее — окно шире и проходов больше: мелкая дрожь пропадает, изгибы становятся плавными
enum InkSmoother {
    static func smooth(_ stroke: PKStroke, level: InkSmoothing) -> PKStroke {
        let path = stroke.path
        let count = path.count
        guard level != .off, count > 4 else { return stroke }
        var locations = path.map(\.location)
        for _ in 0..<level.passes {
            let source = locations
            for index in 1..<(count - 1) {
                let radius = min(level.radius, index, count - 1 - index)
                var x: CGFloat = 0, y: CGFloat = 0
                for near in (index - radius)...(index + radius) {
                    x += source[near].x
                    y += source[near].y
                }
                let total = CGFloat(radius * 2 + 1)
                locations[index] = CGPoint(x: x / total, y: y / total)
            }
        }
        let points = path.enumerated().map { index, point in
            PKStrokePoint(location: locations[index], timeOffset: point.timeOffset, size: point.size, opacity: point.opacity,
                          force: point.force, azimuth: point.azimuth, altitude: point.altitude)
        }
        return PKStroke(ink: stroke.ink, path: PKStrokePath(controlPoints: points, creationDate: path.creationDate),
                        transform: stroke.transform, mask: stroke.mask)
    }
}

// MARK: - Панель инструментов (по холсту)

/// Цвета панелей рисования по холсту: белая карточка днём, графитовая ночью
private struct InkPalette {
    let dark: Bool
    var panel: Color { dark ? Color(red: 0.145, green: 0.161, blue: 0.153) : .white }
    var ink: Color { dark ? Color(red: 0.914, green: 0.902, blue: 0.867) : Color(red: 0.122, green: 0.141, blue: 0.129) }
    var muted: Color { dark ? Color(red: 0.643, green: 0.663, blue: 0.647) : Color(red: 0.373, green: 0.396, blue: 0.376) }
    var line: Color { ink.opacity(0.14) }
    var selected: Color { .brandScale2 }
    var accent: Color { .brandScale4 }
    var accentMid: Color { .brandScale3 }
    var shadow: Color { .black.opacity(dark ? 0.55 : 0.16) }
}

/// Плавающая панель внизу: перо, маркер, ластик, «Выделить», три толщины; ниже — цвета и (на страницах) стрелки ‹ ›.
/// Полоска сверху сворачивает панель до строки цветов — чтобы не закрывала нижние строки страницы
struct InkToolPanel: View {
    @Bindable var controller: InkController
    /// Листание стрелками; nil — стрелок нет (лист рукописной заметки)
    var onTurn: ((Int) -> Void)?
    /// Подсказка первого включения показывает, где листать
    var highlightsArrows = false
    @AppStorage("ink_panel_compact") private var isCompact = false
    @Environment(\.colorScheme) private var colorScheme

    private var palette: InkPalette { InkPalette(dark: colorScheme == .dark) }

    var body: some View {
        VStack(spacing: 2) {
            if onTurn != nil { grabber }
            if !isCompact || onTurn == nil { toolsRow }
            colorsRow
        }
        .padding(.horizontal, 8)
        .padding(.top, onTurn != nil ? 2 : 6)
        .padding(.bottom, 6)
        .frame(maxWidth: 358)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(palette.panel)
            .shadow(color: palette.shadow, radius: 16, y: 8))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(palette.ink.opacity(colorScheme == .dark ? 0.08 : 0), lineWidth: 1))
        .animation(.easeInOut(duration: 0.2), value: isCompact)
        // Что-то скопировано — над панелью справа «Вставить» (× — забыть скопированное)
        .overlay(alignment: .topTrailing) {
            if InkClipboard.shared.drawing != nil, !highlightsArrows {
                pasteButton.offset(y: -46)
            }
        }
    }

    private var pasteButton: some View {
        HStack(spacing: 0) {
            Button {
                Haptics.tap()
                controller.paste()
            } label: {
                Label("Вставить", systemImage: "doc.on.clipboard")
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.leading, 14)
                    .padding(.trailing, 6)
                    .frame(height: 36)
            }
            .buttonStyle(.plain)
            Button {
                InkClipboard.shared.clear()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.muted)
                    .frame(width: 32, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Забыть скопированное")
        }
        .foregroundStyle(palette.accent)
        .background(Capsule().fill(palette.panel).shadow(color: palette.shadow, radius: 8, y: 3))
    }

    private var grabber: some View {
        Button {
            Haptics.tap()
            isCompact.toggle()
        } label: {
            Capsule()
                .fill(palette.ink.opacity(0.3))
                .frame(width: 36, height: 5)
                .frame(maxWidth: .infinity, minHeight: 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isCompact ? "Показать инструменты" : "Свернуть панель")
    }

    private var toolsRow: some View {
        HStack(spacing: 3) {
            ForEach(InkTool.allCases) { tool in toolButton(tool) }
            Rectangle().fill(palette.line).frame(width: 1, height: 26).padding(.horizontal, 5)
            ForEach(InkWidth.allCases) { width in widthButton(width) }
            smoothingButton
        }
        .frame(height: 46)
    }

    private func toolButton(_ tool: InkTool) -> some View {
        let isOn = controller.tool == tool
        let bar: Color? = switch tool {
        case .pen: controller.penColor.color
        case .marker: controller.markerColor.color.opacity(0.73)
        default: nil
        }
        return Button {
            Haptics.tap()
            controller.tool = tool
        } label: {
            VStack(spacing: 3) {
                Image(systemName: tool.icon)
                    .font(.system(size: 19, weight: isOn ? .semibold : .regular))
                    .frame(height: 22)
                RoundedRectangle(cornerRadius: 2).fill(bar ?? .clear).frame(width: 16, height: 3)
            }
            .foregroundStyle(isOn ? palette.accent : palette.ink)
            .frame(width: 44, height: 44)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isOn ? palette.selected : .clear))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tool.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func widthButton(_ width: InkWidth) -> some View {
        // «Выделить»: толщина меняет выделенное
        let editsSelection = controller.tool == .select
        let draws = editsSelection ? controller.hasSelection : controller.tool.draws
        let isOn = editsSelection ? controller.hasSelection && controller.selectionWidth == width : draws && controller.width == width
        let tool = controller.tool == .marker ? InkTool.marker : .pen
        let fill = editsSelection ? (controller.selectionColor?.color ?? palette.ink) : controller.color.color
        return Button {
            Haptics.tap()
            if editsSelection { controller.rewidthSelection(width) } else { controller.width = width }
        } label: {
            RoundedRectangle(cornerRadius: 8)
                .fill(tool == .marker ? fill.opacity(0.73) : fill)
                .frame(width: 18, height: width.bar(for: tool))
                .frame(width: 38, height: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isOn ? palette.selected : .clear))
        }
        .buttonStyle(.plain)
        .disabled(!draws)
        .opacity(draws ? 1 : 0.3)
        .accessibilityLabel(width.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// Сглаживание дрожания: значок «волна» и точки уровня под ним (ни одной — выключено)
    private var smoothingButton: some View {
        let draws = controller.tool.draws
        let level = controller.smoothing
        return LXMenu {
            LXMenuPicker(title: String(localized: "Сглаживание линий"), selection: $controller.smoothing, options: InkSmoothing.allCases) { item in
                Text(item.name)
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: "scribble.variable")
                    .font(.system(size: 18, weight: level == .off ? .regular : .semibold))
                    .frame(height: 22)
                HStack(spacing: 2) {
                    ForEach(1..<4) { dot in
                        Circle().fill(dot <= level.rawValue ? palette.accent : palette.line).frame(width: 4, height: 4)
                    }
                }
            }
            .foregroundStyle(level == .off ? palette.ink : palette.accent)
            .frame(width: 40, height: 44)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(level == .off ? .clear : palette.selected))
        }
        .disabled(!draws)
        .opacity(draws ? 1 : 0.3)
        .accessibilityLabel("Сглаживание линий")
        .accessibilityValue(level.name)
    }

    private var colorsRow: some View {
        HStack(spacing: 0) {
            if let onTurn {
                arrow("chevron.left", label: "Предыдущая страница") { onTurn(-1) }
                Spacer(minLength: 0)
            }
            HStack(spacing: 2) {
                ForEach(InkColor.allCases) { item in colorButton(item) }
            }
            if let onTurn {
                Spacer(minLength: 0)
                arrow("chevron.right", label: "Следующая страница") { onTurn(1) }
            }
        }
        .frame(height: 40)
    }

    private func colorButton(_ item: InkColor) -> some View {
        // «Выделить»: цвет перекрашивает выделенное
        let editsSelection = controller.tool == .select
        let draws = editsSelection ? controller.hasSelection : controller.tool.draws
        let isOn = editsSelection ? controller.hasSelection && controller.selectionColor == item : draws && controller.color == item
        return Button {
            Haptics.tap()
            if editsSelection { controller.recolorSelection(item) } else { controller.color = item }
        } label: {
            Circle()
                .fill(item.color)
                .frame(width: 24, height: 24)
                .overlay(Circle().stroke(Color.black.opacity(0.1), lineWidth: 1))
                .overlay(Circle().stroke(isOn ? palette.ink : .clear, lineWidth: 2).padding(-4))
                .frame(width: 36, height: 40)
        }
        .buttonStyle(.plain)
        .disabled(!draws)
        .opacity(draws ? 1 : 0.3)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func arrow(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(palette.ink)
                .frame(width: 48, height: 40)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(highlightsArrows ? palette.selected : .clear))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(highlightsArrows ? palette.accentMid : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// «Отменить» и «Повторить»
struct InkUndoButtons: View {
    let controller: InkController
    let color: Color

    var body: some View {
        HStack(spacing: 2) {
            button("arrow.uturn.backward", "Отменить", enabled: controller.canUndo) { controller.undo() }
            button("arrow.uturn.forward", "Повторить", enabled: controller.canRedo) { controller.redo() }
        }
    }

    private func button(_ icon: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(color.opacity(enabled ? 1 : 0.32))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// Кнопка «Готово» — заливкой основного цвета
struct InkDoneButton: View {
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Text("Готово")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.brandOnButton)
                .padding(.horizontal, 18)
                .frame(height: 36)
                .background(Capsule().fill(Color.brandButton))
        }
        .buttonStyle(.plain)
    }
}

/// Шапка читалки в режиме рисования: «Рисование · стр. 2 из 14», отменить, повторить, «Готово»
struct InkDrawingHeader: View {
    let controller: InkController
    let textColor: Color
    let onDone: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Рисование")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(textColor)
                Text(controller.pageText)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(textColor.opacity(0.6))
            }
            Spacer(minLength: 8)
            InkUndoButtons(controller: controller, color: textColor)
            InkDoneButton(action: onDone)
                .padding(.leading, 6)
        }
        .padding(.leading, 18)
        .padding(.trailing, 10)
    }
}

/// Подсказка при первом включении рисования: картинка «слово обведено в мелком и крупном шрифте», как листать, «Понятно»
struct InkHintCard: View {
    let onDismiss: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var palette: InkPalette { InkPalette(dark: colorScheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                sample(size: 13)
                VStack(spacing: 1) {
                    Text("Аа").font(.system(size: 12, weight: .semibold))
                    Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(palette.muted)
                sample(size: 19)
            }
            .frame(maxWidth: .infinity, minHeight: 70)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.brandBackground))
            .accessibilityHidden(true)
            Text("Рисуйте прямо на странице")
                .font(.system(size: 17, weight: .semibold))
                .padding(.top, 14)
            Text("Рисунки держатся за слова: если сменить шрифт, они переедут вместе с текстом.")
                .font(.system(size: 15))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "hand.point.up.left").font(.system(size: 17))
                Text("Один палец рисует, поэтому свайп не листает. Листать — кнопками ‹ › на панели или свайпом двумя пальцами.")
                    .font(.system(size: 14))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(palette.muted)
            .padding(.top, 10)
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "line.diagonal").font(.system(size: 17)).frame(width: 20)
                Text("Задержите палец в конце линии — она станет прямой.")
                    .font(.system(size: 14))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(palette.muted)
            .padding(.top, 8)
            HStack {
                Spacer()
                Button {
                    Haptics.tap()
                    onDismiss()
                } label: {
                    Text("Понятно")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.brandOnButton)
                        .padding(.horizontal, 24)
                        .frame(height: 44)
                        .background(Capsule().fill(Color.brandButton))
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 16)
        }
        .foregroundStyle(palette.ink)
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 18)
        .frame(maxWidth: 358)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(palette.panel)
            .shadow(color: palette.shadow, radius: 18, y: 10))
    }

    /// «a chaise and four» с обведённым словом
    private func sample(size: CGFloat) -> some View {
        HStack(spacing: size * 0.3) {
            Text("a")
            Text("chaise")
                .overlay(Ellipse().stroke(Color(red: 0.165, green: 0.451, blue: 0.749), lineWidth: size > 15 ? 2 : 1.6).padding(-size * 0.3))
            Text("and four")
        }
        .font(.custom("Georgia", size: size))
        .foregroundStyle(palette.ink)
    }
}
