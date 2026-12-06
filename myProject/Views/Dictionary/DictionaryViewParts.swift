import SwiftUI

/// Раскрытая книга с закладкой — картинка пустого словаря (холст «Словарь»)
struct OpenBookIllustration: View {
    var body: some View {
        ZStack {
            Self.book.fill(Color.brandAccent)
            Self.book.stroke(Color.brandTint, style: Self.style)
            Self.spine.stroke(Color.brandTint, style: Self.style)
            Self.lines.stroke(Color.brandTint, style: Self.style)
            Self.bookmark.stroke(Color.statusLearning, style: Self.style)
        }
        .accessibilityLabel("Раскрытая книга")
    }

    private static let style = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)

    private static var book: Path {
        var p = Path()
        p.move(to: CGPoint(x: 80, y: 28))
        p.addCurve(to: CGPoint(x: 18, y: 20), control1: CGPoint(x: 64, y: 16), control2: CGPoint(x: 38, y: 14))
        p.addLine(to: CGPoint(x: 18, y: 94))
        p.addCurve(to: CGPoint(x: 80, y: 102), control1: CGPoint(x: 38, y: 88), control2: CGPoint(x: 64, y: 90))
        p.addCurve(to: CGPoint(x: 142, y: 94), control1: CGPoint(x: 96, y: 90), control2: CGPoint(x: 122, y: 88))
        p.addLine(to: CGPoint(x: 142, y: 20))
        p.addCurve(to: CGPoint(x: 80, y: 28), control1: CGPoint(x: 122, y: 14), control2: CGPoint(x: 96, y: 16))
        p.closeSubpath()
        return p
    }

    private static var spine: Path {
        var p = Path()
        p.move(to: CGPoint(x: 80, y: 28))
        p.addLine(to: CGPoint(x: 80, y: 102))
        return p
    }

    private static var lines: Path {
        var p = Path()
        for (start, end, c1, c2) in [
            (CGPoint(x: 34, y: 40), CGPoint(x: 66, y: 43), CGPoint(x: 44, y: 38), CGPoint(x: 56, y: 39)),
            (CGPoint(x: 34, y: 54), CGPoint(x: 66, y: 57), CGPoint(x: 44, y: 52), CGPoint(x: 56, y: 53)),
            (CGPoint(x: 94, y: 43), CGPoint(x: 126, y: 40), CGPoint(x: 104, y: 39), CGPoint(x: 116, y: 38)),
            (CGPoint(x: 94, y: 57), CGPoint(x: 126, y: 54), CGPoint(x: 104, y: 53), CGPoint(x: 116, y: 52))
        ] {
            p.move(to: start)
            p.addCurve(to: end, control1: c1, control2: c2)
        }
        return p
    }

    private static var bookmark: Path {
        var p = Path()
        p.move(to: CGPoint(x: 112, y: 14))
        p.addLine(to: CGPoint(x: 112, y: 36))
        p.addLine(to: CGPoint(x: 120, y: 30))
        p.addLine(to: CGPoint(x: 128, y: 36))
        p.addLine(to: CGPoint(x: 128, y: 16))
        return p
    }
}

extension View {
    /// Строка списка без системных отступов, линий и фона — вид как у прежнего списка
    func lxListRow() -> some View {
        listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

/// Смещение и высота содержимого списка — для подгрузки слов выше
struct ListScroll: Equatable {
    var offset: CGFloat
    var height: CGFloat
}

/// Высота списка перед подгрузкой слов выше (nil — подгрузки нет). Класс, а не @State-значение: прокрутка меняет его
/// каждый кадр, и экран от этого не должен перерисовываться
final class EarlierLoad {
    var heightBeforeLoad: CGFloat?
    weak var scrollView: UIScrollView?
}

/// Прокрутка UIKit под стандартным List: только через неё можно сдвинуть список на точное число точек
/// (ScrollPosition.scrollTo(y:) на List не действует — проверено на симуляторе)
struct EnclosingScrollView: UIViewRepresentable {
    let found: (UIScrollView) -> Void

    func makeUIView(context: Context) -> Finder {
        let view = Finder()
        view.found = found
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Finder, context: Context) { view.found = found }

    final class Finder: UIView {
        var found: ((UIScrollView) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            var view = superview
            while let current = view, !(current is UIScrollView) { view = current.superview }
            if let scrollView = view as? UIScrollView { found?(scrollView) }
        }
    }
}
