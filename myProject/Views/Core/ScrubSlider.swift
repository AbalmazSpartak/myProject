import SwiftUI
import UIKit

/// Ползунок места в книге: пока палец ведёт — onMove, отпустили — onEnd.
/// Не Slider из SwiftUI: на iOS 27 тот иногда не сообщает, что палец подняли (проверено 2026-12-27 — касание закончилось,
/// а onEditingChanged(false) не пришёл). Место тогда не менялось, а время в плеере замирало
struct ScrubSlider: UIViewRepresentable {
    /// Доля 0…1
    let value: Double
    let tint: Color
    /// Взялись за ползунок
    var onBegin: () -> Void = {}
    let onMove: (Double) -> Void
    /// Отпустили на новом месте — или место сменил VoiceOver; nil — взялись и отпустили, не сдвинув
    let onEnd: (Double?) -> Void

    func makeUIView(context: Context) -> UISlider {
        let slider = UISlider()
        slider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let coordinator = context.coordinator
        slider.addAction(UIAction { _ in coordinator.began() }, for: .touchDown)
        slider.addAction(UIAction { action in (action.sender as? UISlider).map(coordinator.moved) }, for: .valueChanged)
        slider.addAction(UIAction { action in (action.sender as? UISlider).map(coordinator.ended) },
                         for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return slider
    }

    func updateUIView(_ slider: UISlider, context: Context) {
        context.coordinator.parent = self
        slider.minimumTrackTintColor = UIColor(tint)
        slider.isEnabled = context.environment.isEnabled
        // Под пальцем место задаёт палец
        if !context.coordinator.isTouching { slider.value = Float(value) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISlider, context: Context) -> CGSize? {
        CGSize(width: proposal.replacingUnspecifiedDimensions(by: CGSize(width: 200, height: 0)).width, height: uiView.intrinsicContentSize.height)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator {
        var parent: ScrubSlider
        private(set) var isTouching = false
        private var hasMoved = false

        init(_ parent: ScrubSlider) { self.parent = parent }

        func began() {
            isTouching = true
            hasMoved = false
            parent.onBegin()
        }

        func moved(_ slider: UISlider) {
            hasMoved = true
            // Без касания ползунок двигает VoiceOver — это сразу новое место
            if isTouching { parent.onMove(Double(slider.value)) } else { parent.onEnd(Double(slider.value)) }
        }

        func ended(_ slider: UISlider) {
            guard isTouching else { return }
            isTouching = false
            parent.onEnd(hasMoved ? Double(slider.value) : nil)
        }
    }
}
