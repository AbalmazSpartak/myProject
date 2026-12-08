import SwiftUI
import UIKit

/// Свайп «назад» от левого края. Разделы прячут системную полосу навигации ради своих шапок,
/// а SwiftUI вместе с полосой отключает и этот жест — включаем его обратно
enum SwipeBack {
    /// Сколько открытых экранов запретили жест (например, Тетрис: там палец ведёт фигуру)
    fileprivate static var disabledCount = 0
}

extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1 && SwipeBack.disabledCount == 0
    }
}

extension View {
    /// Запрещает свайп «назад», пока экран открыт: выйти можно только кнопкой
    func swipeBackDisabled() -> some View {
        onAppear { SwipeBack.disabledCount += 1 }
            .onDisappear { SwipeBack.disabledCount -= 1 }
    }

    /// Запрещает свайп «назад», пока условие верно и экран открыт (у экрана свой свайп от края)
    func swipeBackDisabled(when condition: Bool) -> some View {
        modifier(ConditionalSwipeBack(condition: condition))
    }
}

/// Сообщает, что экран начали закрывать свайпом от левого края (onBegin), и что свайп отменили — палец вернули (onCancel)
struct BackSwipeWatcher: UIViewRepresentable {
    var onBegin: () -> Void
    var onCancel: () -> Void

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        return probe
    }

    func updateUIView(_ uiView: Probe, context: Context) {
        uiView.onBegin = onBegin
        uiView.onCancel = onCancel
    }

    final class Probe: UIView {
        var onBegin: () -> Void = {}
        var onCancel: () -> Void = {}
        private weak var gesture: UIGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            gesture?.removeTarget(self, action: #selector(changed))
            gesture = nil
            guard window != nil else { return }
            // Экран встраивается в стек навигации чуть позже — жест ищем на следующем шаге
            Task { @MainActor [weak self] in self?.connect() }
        }

        private var navigation: UINavigationController? {
            var responder: UIResponder? = self
            while let current = responder, !(current is UIViewController) { responder = current.next }
            return (responder as? UIViewController)?.navigationController
        }

        private func connect() {
            guard window != nil, gesture == nil, let back = navigation?.interactivePopGestureRecognizer else { return }
            back.addTarget(self, action: #selector(changed))
            gesture = back
        }

        @objc private func changed(_ recognizer: UIGestureRecognizer) {
            guard recognizer.state == .began, let navigation,
                  // Закрывают именно этот экран, а не открытый поверх него
                  let top = navigation.topViewController?.view, isDescendant(of: top) else { return }
            onBegin()
            navigation.transitionCoordinator?.notifyWhenInteractionChanges { [weak self] context in
                if context.isCancelled { self?.onCancel() }
            }
        }
    }
}

private struct ConditionalSwipeBack: ViewModifier {
    let condition: Bool
    @State private var isVisible = false
    @State private var isCounted = false

    func body(content: Content) -> some View {
        content
            .onAppear { isVisible = true; sync() }
            .onDisappear { isVisible = false; sync() }
            .onChange(of: condition) { _, _ in sync() }
    }

    private func sync() {
        let wanted = isVisible && condition
        guard wanted != isCounted else { return }
        isCounted = wanted
        SwipeBack.disabledCount += wanted ? 1 : -1
    }
}
