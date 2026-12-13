import SwiftUI

/// Домик с котом в правом нижнем углу Библиотеки и Читалки. Кот спит в домике; двойное нажатие на домик — выходит
/// и садится рядом, нажатие на кота — мурчит; через 20 с без касаний (или снова двойное нажатие) уходит обратно.
/// Без давления: не голодает, не грустит, ничего не считает. Позже кот станет лицом вопросов по книге
struct CatHouseView: View {
    /// Ширина всего рисунка (домик занимает правую половину): 112 в Библиотеке, 80 в Читалке
    var width: CGFloat = 112
    /// Меняется — кот радуется (дочитана глава); спящий только выглянет
    var celebrate = 0
    /// Спрятать (панель выделения слова, рисование): домик уезжает вниз и не мешает
    var isTucked = false

    @State private var pose = CatPose.sleep
    @State private var scene: Task<Void, Never>?
    /// Каждое касание откладывает уход кота домой
    @State private var touches = 0
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let enabledKey = "cat_house_enabled"
    private static let staysOut: Duration = .seconds(20)

    private var scale: CGFloat { width / CatArt.canvas.width }
    private var size: CGSize { CGSize(width: width, height: CatArt.canvas.height * scale) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            drawing
            hitArea(CatArt.houseRect)
                .onTapGesture(count: 2) { houseDoubleTapped() }
                .accessibilityElement()
                .accessibilityLabel(pose == .sleep ? "Кот спит в домике" : "Домик кота")
                .accessibilityHint(pose == .sleep ? "Дважды коснитесь, чтобы кот вышел" : "Дважды коснитесь, чтобы кот ушёл в домик")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { houseDoubleTapped() }
            if pose.isSitting {
                hitArea(CatArt.catRect)
                    .onTapGesture { catTapped() }
                    .accessibilityElement()
                    .accessibilityLabel("Кот")
                    .accessibilityHint("Погладить")
                    .accessibilityAddTraits(.isButton)
            }
        }
        .frame(width: size.width, height: size.height)
        .offset(y: isTucked ? size.height * 0.8 : 0)
        .opacity(isTucked ? 0 : 1)
        .allowsHitTesting(!isTucked)
        .animation(.easeInOut(duration: 0.25), value: isTucked)
        .onChange(of: celebrate) { _, _ in rejoice() }
        // Кот снаружи и его не трогают — через 20 с уходит домой сам
        .task(id: "\(pose.isSitting)-\(touches)") {
            guard pose.isSitting else { return }
            try? await Task.sleep(for: Self.staysOut)
            guard !Task.isCancelled, pose.isSitting else { return }
            play([(.back, 0.45), (.sleep, 0)])
        }
        .onDisappear { scene?.cancel() }
    }

    /// Рисунок: хвост и моргание живут, только пока кот сидит снаружи
    private var drawing: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !pose.isSitting || reduceMotion)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            let motion = CatArt.Motion(tailAngle: pose.isSitting && !reduceMotion ? sin(time * 2.4) * 7 : 0,
                                       eyesClosed: pose == .sit && time.truncatingRemainder(dividingBy: 4.2) < 0.14)
            let palette = CatArt.Palette.of(colorScheme)
            Canvas { context, canvasSize in
                CatArt.draw(&context, size: canvasSize, pose: pose, motion: motion, palette: palette)
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func hitArea(_ rect: CGRect) -> some View {
        Color.clear
            .frame(width: max(rect.width * scale, 44), height: max(rect.height * scale, 44))
            .contentShape(Rectangle())
            .offset(x: rect.minX * scale - max(0, 44 - rect.width * scale) / 2,
                    y: rect.minY * scale - max(0, 44 - rect.height * scale) / 2)
    }

    private func houseDoubleTapped() {
        Haptics.tap()
        touches += 1
        switch pose {
        case .sleep: play([(.peek, 0.35), (.exit, 0.35), (.sit, 0)])
        case .sit, .purr, .happy: play([(.back, 0.45), (.sleep, 0)])
        case .peek, .exit, .back: break
        }
    }

    private func catTapped() {
        guard pose.isSitting else { return }
        Haptics.tap()
        touches += 1
        play([(.purr, 1.6), (.sit, 0)])
    }

    private func rejoice() {
        switch pose {
        case .sleep: play([(.peek, 1.2), (.sleep, 0)])
        case .sit, .purr: play([(.happy, 1.6), (.sit, 0)])
        default: break
        }
    }

    /// Кадры по очереди: поза и сколько секунд её держать; новая сцена прерывает прежнюю
    private func play(_ frames: [(CatPose, Double)]) {
        scene?.cancel()
        scene = Task {
            for (next, seconds) in frames {
                pose = next
                guard seconds > 0 else { continue }
                try? await Task.sleep(for: .seconds(seconds))
                if Task.isCancelled { return }
            }
        }
    }
}
