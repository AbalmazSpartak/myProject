import SwiftUI
import UIKit

/// Автопрокрутка: на страницах сверху вниз ползёт линия — над ней уже следующая страница, под ней то, что дочитывают;
/// в прокрутке текст плавно едет вверх. Скорость — в процентах: 100% — около 200 слов в минуту (20 знаков в секунду)
@Observable
final class ReaderAutoScroll {
    static let speedKey = "reader_autoscroll_speed"
    static let speeds = 10...300
    static let step = 10

    private(set) var isOn = false
    private(set) var isPaused = false
    private(set) var speed: Int
    /// Сколько знаков открытой страницы прочитано до последнего запуска и когда запустили (nil — стоит)
    private(set) var readBefore: Double = 0
    private(set) var startedAt: Date?

    init() {
        let saved = UserDefaults.standard.integer(forKey: Self.speedKey)
        speed = Self.speeds.contains(saved) ? saved : 100
    }

    var isRunning: Bool { isOn && !isPaused }
    var charactersPerSecond: Double { 20 * Double(speed) / 100 }

    /// Знаков открытой страницы прочитано к этому мигу
    func read(at date: Date) -> Double {
        readBefore + (startedAt.map { max(0, date.timeIntervalSince($0)) } ?? 0) * charactersPerSecond
    }

    func start() {
        isOn = true
        isPaused = false
        restartPage()
    }

    func stop() {
        isOn = false
        isPaused = false
        readBefore = 0
        startedAt = nil
    }

    func setPaused(_ paused: Bool) {
        guard isOn, paused != isPaused else { return }
        readBefore = read(at: .now)
        isPaused = paused
        startedAt = paused ? nil : .now
    }

    func togglePause() { setPaused(!isPaused) }

    /// Прочитанное на странице остаётся прочитанным: дальше линия идёт с новой скоростью с того же места
    func changeSpeed(by step: Int) {
        let new = min(max(speed + step, Self.speeds.lowerBound), Self.speeds.upperBound)
        guard new != speed else { return }
        readBefore = read(at: .now)
        if startedAt != nil { startedAt = .now }
        speed = new
        UserDefaults.standard.set(new, forKey: Self.speedKey)
    }

    /// Новая страница (или глава в прокрутке) — счёт с начала
    func restartPage() {
        readBefore = 0
        startedAt = isRunning ? .now : nil
    }
}

/// Капсула внизу, пока идёт автопрокрутка: «− 100% +», пауза, выключить
struct ReaderAutoScrollBar: View {
    let autoScroll: ReaderAutoScroll
    let color: Color

    var body: some View {
        HStack(spacing: 0) {
            button("minus") { autoScroll.changeSpeed(by: -ReaderAutoScroll.step) }
                .disabled(autoScroll.speed <= ReaderAutoScroll.speeds.lowerBound)
                .accessibilityLabel("Медленнее")
            Text(verbatim: "\(autoScroll.speed)%")
                .scaledFont(size: 19, weight: .medium)
                .monospacedDigit()
                .frame(minWidth: 64)
                .accessibilityLabel("Скорость автопрокрутки")
                .accessibilityValue(Text(verbatim: "\(autoScroll.speed)%"))
            button("plus") { autoScroll.changeSpeed(by: ReaderAutoScroll.step) }
                .disabled(autoScroll.speed >= ReaderAutoScroll.speeds.upperBound)
                .accessibilityLabel("Быстрее")
            separator
            button(autoScroll.isPaused ? "play.fill" : "pause.fill") { autoScroll.togglePause() }
                .accessibilityLabel(autoScroll.isPaused ? "Дальше" : "Пауза")
            separator
            button("xmark") { autoScroll.stop() }
                .accessibilityLabel("Выключить автопрокрутку")
        }
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .frame(height: 54)
        // «Стекло» — тонкая стеклянная капсула с тоном страницы
        .glassOr(.thin, in: Capsule()) {
            $0.background(Capsule().fill(.regularMaterial))
                .overlay(Capsule().stroke(color.opacity(0.15), lineWidth: 1))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        }
    }

    private func button(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .scaledFont(size: 20, weight: .semibold)
                .frame(width: 50, height: 50)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var separator: some View {
        Rectangle().fill(color.opacity(0.2)).frame(width: 1, height: 26)
    }
}

/// Шторка автопрокрутки на странице: следующая страница открыта сверху до линии, линия с тенью ползёт вниз
struct ReaderAutoScrollCurtain<Next: View>: View {
    let autoScroll: ReaderAutoScroll
    /// Знаков на открытой странице: столько линия «читает» от верха до низа текста
    let characters: Double
    let top: CGFloat
    let bottom: CGFloat
    let lineColor: Color
    @ViewBuilder let next: () -> Next

    private func y(_ date: Date) -> CGFloat {
        top + (bottom - top) * CGFloat(min(1, autoScroll.read(at: date) / max(characters, 1)))
    }

    var body: some View {
        let paused = !autoScroll.isRunning
        // Следующая страница считается один раз: каждый кадр меняются только маска и линия
        next()
            .mask(alignment: .top) {
                TimelineView(.animation(paused: paused)) { context in
                    Rectangle().frame(height: y(context.date))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .overlay(alignment: .top) {
                TimelineView(.animation(paused: paused)) { context in
                    line.offset(y: y(context.date))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
    }

    private var line: some View {
        VStack(spacing: 0) {
            Rectangle().fill(lineColor.opacity(0.3)).frame(height: 1)
            LinearGradient(colors: [Color.black.opacity(0.14), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 12)
        }
    }
}

extension ReaderPagedText {
    /// Знаков на странице — по ним время страницы; картинка — как 300 знаков, пустая страница — не меньше 40
    func autoScrollCharacters(_ index: Int) -> Double {
        guard let segments = pages[safe: index] else { return 40 }
        let count = segments.reduce(0) { sum, segment in
            let isFigure = plainParagraphs.indices.contains(segment.paragraph) && figures.id(of: plainParagraphs[segment.paragraph]) != nil
            return sum + (isFigure ? 300 : segment.range.length)
        }
        return Double(max(count, 40))
    }

    /// Шторка поверх открытой страницы: от верха текста до конца последней строки (короткая страница в конце главы —
    /// линия идёт по тексту, а не по пустому месту под ним)
    @ViewBuilder
    func autoScrollCurtain(_ autoScroll: ReaderAutoScroll, width: CGFloat, textWidth: CGFloat, height: CGFloat) -> some View {
        if autoScroll.isOn, !isDrawing, pages.indices.contains(page), page + 1 < pages.count || hasNext {
            let textBottom = layout(page: page, textWidth: textWidth).map { layout in
                layout.text.length > 0 ? layout.shownRect(of: layout.text.length - 1).maxY : 0
            } ?? 0
            let bottom = min(height - footerHeight, topPadding + max(textBottom, fontSize))
            ReaderAutoScrollCurtain(autoScroll: autoScroll, characters: autoScrollCharacters(page),
                                    top: topPadding, bottom: bottom, lineColor: textColor) {
                pageContent(page + 1, width: width, textWidth: textWidth)
                    .background(background)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// Ключ ожидания конца страницы: пауза, скорость, страница, глава готова — ждать заново
    var autoScrollKey: String {
        guard let autoScroll, autoScroll.isRunning else { return "off" }
        return "\(page)-\(pages.count)-\(autoScroll.speed)-\(autoScroll.startedAt?.timeIntervalSince1970 ?? 0)"
    }

    /// Страница «прочитана» — следующая; последняя страница книги — автопрокрутка выключается
    func runAutoScroll() async {
        guard let autoScroll, autoScroll.isRunning, !isDrawing, pages.indices.contains(page) else { return }
        let left = max(0, autoScrollCharacters(page) - autoScroll.read(at: .now)) / autoScroll.charactersPerSecond
        try? await Task.sleep(for: .seconds(left))
        guard !Task.isCancelled, autoScroll.isRunning else { return }
        guard page + 1 < pages.count || hasNext else {
            autoScroll.stop()
            return
        }
        // Страницу сменила автопрокрутка — без анимации листания; при пересчёте страниц держим уже её начало
        keptPlace = nil
        isSettingPage = true
        page += 1
    }
}

/// Плавная автопрокрутка главы в режиме «Прокрутка»: двигает саму системную прокрутку каждый кадр.
/// Палец тянет текст — ждёт; глава кончилась — onEnd
struct ReaderAutoScrollDriver: UIViewRepresentable {
    let autoScroll: ReaderAutoScroll
    /// Идёт или пауза — приходит снаружи, чтобы вид обновлялся вместе с ней
    let isRunning: Bool
    /// Сколько точек высоты текста приходится на один знак — для скорости в знаках
    let pointsPerCharacter: CGFloat
    let onEnd: () -> Void

    func makeUIView(context: Context) -> DriverView {
        let view = DriverView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: DriverView, context: Context) {
        view.autoScroll = autoScroll
        view.pointsPerCharacter = pointsPerCharacter
        view.onEnd = onEnd
        view.update(running: isRunning)
    }

    static func dismantleUIView(_ view: DriverView, coordinator: ()) {
        view.update(running: false)
    }

    final class DriverView: UIView {
        var autoScroll: ReaderAutoScroll?
        var pointsPerCharacter: CGFloat = 1
        var onEnd: () -> Void = {}
        private var link: CADisplayLink?
        private var lastTime: CFTimeInterval?
        /// Точное место: системная прокрутка округляет сдвиг, а на малой скорости за кадр набегает доля точки
        private var offset: CGFloat?
        private var ended = false
        private weak var scrollView: UIScrollView?
        private var wantsRunning = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            var view = superview
            while let current = view, !(current is UIScrollView) { view = current.superview }
            scrollView = view as? UIScrollView
            update(running: wantsRunning)
        }

        func update(running: Bool) {
            wantsRunning = running
            if running, window != nil {
                guard link == nil else { return }
                let link = CADisplayLink(target: self, selector: #selector(step))
                link.add(to: .main, forMode: .common)
                self.link = link
                lastTime = nil
                offset = nil
            } else {
                link?.invalidate()
                link = nil
            }
        }

        @objc private func step(_ link: CADisplayLink) {
            guard let scrollView, let autoScroll, autoScroll.isRunning else { return }
            let delta = lastTime.map { link.timestamp - $0 } ?? 0
            lastTime = link.timestamp
            // Читатель тянет текст сам — ждём, дальше — с того места, где отпустил
            if scrollView.isTracking || scrollView.isDecelerating {
                offset = nil
                return
            }
            let maxY = scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - scrollView.bounds.height
            guard maxY > 0 else { return }
            var y = offset ?? scrollView.contentOffset.y
            // Прокрутку сдвинул кто-то ещё (переход к месту, пересчёт высот) — берём её место
            if abs(scrollView.contentOffset.y - y) > 2 { y = scrollView.contentOffset.y }
            y += CGFloat(delta * autoScroll.charactersPerSecond) * pointsPerCharacter
            if y >= maxY {
                scrollView.contentOffset.y = maxY
                if !ended {
                    ended = true
                    onEnd()
                }
                return
            }
            ended = false
            offset = y
            scrollView.contentOffset.y = y
        }
    }
}

/// Читалка с автопрокруткой: капсула внизу; пока идёт, экран не гаснет; ушли из приложения — пауза;
/// заговорил голос — прокрутка выключается (вместе они не идут)
struct ReaderAutoScrollHost: ViewModifier {
    let autoScroll: ReaderAutoScroll
    let color: Color
    /// Открыт плеер во весь экран — капсулы не видно
    let isHidden: Bool
    let bottom: CGFloat
    let isVoicePlaying: Bool
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if autoScroll.isOn, !isHidden {
                    ReaderAutoScrollBar(autoScroll: autoScroll, color: color)
                        .padding(.bottom, bottom)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: autoScroll.isOn)
            .onChange(of: autoScroll.isRunning) { _, running in UIApplication.shared.isIdleTimerDisabled = running }
            .onChange(of: scenePhase) { _, phase in if phase != .active { autoScroll.setPaused(true) } }
            .onChange(of: isVoicePlaying) { _, playing in if playing { autoScroll.stop() } }
    }
}
