import SwiftUI

/// Кнопки в окнах с прокруткой. Внутри листа iPhone засчитывает обычную кнопку и после прокрутки пальцем по ней:
/// листаешь главы — а одна из них открылась. Здесь кнопка срабатывает только от нажатия на месте
struct SheetButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SheetButtonBody(configuration: configuration)
    }

    private struct SheetButtonBody: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .onTapGesture { if isEnabled { configuration.trigger() } }
        }
    }
}

extension PrimitiveButtonStyle where Self == SheetButtonStyle {
    static var sheet: SheetButtonStyle { SheetButtonStyle() }
}
