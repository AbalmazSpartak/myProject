import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Палец на тексте читалки: начало, движение и конец — как у DragGesture(minimumDistance: 0), но жестом UIKit,
/// который никому не мешает. На iOS 27.3 жест SwiftUI с нулевым сдвигом обрывал системную прокрутку и листание
/// страниц: жест прокрутки сразу сдавался (проверено на iPhone 2026-12-23, журнал касаний)
struct ReaderPress: UIGestureRecognizerRepresentable {
    /// Как у DragGesture.Value: точки — в координатах вида, к которому жест прикреплён
    struct Value {
        var startLocation: CGPoint
        var location: CGPoint
        var translation: CGSize
    }

    var isEnabled = true
    var onChanged: (Value) -> Void
    var onEnded: (Value) -> Void
    /// Касание отняла система (второй палец, звонок, страница ушла с экрана) — нажатия не было, только сбросить
    var onCancelled: () -> Void = {}

    final class Coordinator {
        var start: CGPoint = .zero
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> Recognizer { Recognizer() }

    func updateUIGestureRecognizer(_ recognizer: Recognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: Recognizer, context: Context) {
        switch recognizer.state {
        case .began:
            let location = context.converter.localLocation
            context.coordinator.start = location
            onChanged(value(location, start: location))
        case .changed:
            onChanged(value(context.converter.localLocation, start: context.coordinator.start))
        case .ended:
            onEnded(value(context.converter.localLocation, start: context.coordinator.start))
        case .cancelled, .failed:
            onCancelled()
        default:
            break
        }
    }

    private func value(_ location: CGPoint, start: CGPoint) -> Value {
        Value(startLocation: start, location: location, translation: CGSize(width: location.x - start.x, height: location.y - start.y))
    }

    /// Следит за одним пальцем и никого не останавливает: прокрутка, листание и нажатия идут, как без него
    final class Recognizer: UIGestureRecognizer {
        init() {
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
        }

        override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesBegan(touches, with: event)
            switch state {
            case .possible: state = numberOfTouches == 1 ? .began : .failed
            case .began, .changed: state = .cancelled
            default: break
            }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesMoved(touches, with: event)
            if state == .began || state == .changed { state = .changed }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesEnded(touches, with: event)
            if state == .began || state == .changed { state = .ended } else if state == .possible { state = .failed }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesCancelled(touches, with: event)
            if state == .began || state == .changed { state = .cancelled } else if state == .possible { state = .failed }
        }
    }
}
