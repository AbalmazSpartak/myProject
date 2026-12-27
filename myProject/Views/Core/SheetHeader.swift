import SwiftUI

/// Верх небольшого окна: крупное название, под ним пояснение, справа — «Закрыть»
struct SheetHeader<Note: View>: View {
    let title: String
    @ViewBuilder var note: Note

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .scaledFont(size: AppDesign.isSketch ? 28 : 24, weight: .semibold, design: AppDesign.isSketch ? .rounded : .serif)
                    .foregroundStyle(Color.brandDark)
                    .accessibilityAddTraits(.isHeader)
                note
                    .scaledFont(size: 13)
                    .foregroundStyle(Color.brandMuted)
            }
            Spacer(minLength: 8)
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .scaledFont(size: 13, weight: .bold)
                    .foregroundStyle(Color.brandMuted)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.brandFill))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.sheet)
            .padding(.top, -6)
            .padding(.trailing, -6)
            .accessibilityLabel("Закрыть")
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 10)
        // iPhone на боку: содержимое — колонкой, название — над ней
        .frame(maxWidth: PadLayout.columnWidth)
    }
}

extension SheetHeader where Note == EmptyView {
    init(title: String) { self.init(title: title) { EmptyView() } }
}

/// Окно по высоте содержимого: снизу экрана, а не во весь экран
private struct FittedSheet: ViewModifier {
    @State private var height: CGFloat = 320

    func body(content: Content) -> some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if $0 > 0 { height = $0 } }
            .frame(maxHeight: .infinity, alignment: .top)
            .presentationDetents([.height(height)])
    }
}

extension View {
    /// Лист ровно под своё содержимое
    func fittedSheet() -> some View { modifier(FittedSheet()) }
}
