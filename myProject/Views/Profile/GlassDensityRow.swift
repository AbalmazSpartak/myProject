import SwiftUI

/// Профиль → «Оформление» → «Стиль», только в «Стекле»: ползунок прозрачности и образец — страница книги со стеклом поверх.
/// Меняется сразу везде (GlassSurface читает ту же настройку), приложение не перестраивается
struct GlassDensityRow: View {
    @AppStorage(GlassDensity.storageKey) private var density = GlassDensity.standard
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private var value: Double { GlassDensity.snapped(density) }
    private var isStandard: Bool { value == GlassDensity.standard }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Прозрачность стекла").foregroundStyle(Color.brandDark)
                Spacer()
                if !isStandard {
                    Button("Вернуть обычную") { density = GlassDensity.standard }
                        .scaledFont(size: 14, weight: .medium)
                        .foregroundStyle(Color.brandTint)
                        .buttonStyle(.borderless)
                }
            }
            .frame(minHeight: 24)
            GlassSample()
            VStack(spacing: 2) {
                Slider(value: Binding(get: { value }, set: { density = GlassDensity.snapped($0) }), in: 0...1, step: GlassDensity.step) {
                    Text("Прозрачность стекла")
                }
                .accessibilityValue(Self.spoken(value))
                HStack {
                    Text("Прозрачнее")
                    Spacer()
                    Text("Плотнее")
                }
                .scaledFont(size: 12)
                .foregroundStyle(Color.brandMuted)
                .accessibilityHidden(true)
            }
            if reduceTransparency || contrast == .increased {
                Text("В настройках iPhone включено «Уменьшить прозрачность» или «Увеличить контраст»: пока это так, ползунок не действует.")
                    .scaledFont(size: 12)
                    .foregroundStyle(Color.brandMuted)
            }
        }
        .padding(.vertical, 6)
    }

    /// Для VoiceOver: насколько прозрачнее или плотнее обычного
    static func spoken(_ value: Double) -> String {
        if value == GlassDensity.standard { return String(localized: "Обычная") }
        let steps = Int((abs(value - GlassDensity.standard) / GlassDensity.step).rounded())
        return value < GlassDensity.standard ? String(localized: "Прозрачнее на \(steps)") : String(localized: "Плотнее на \(steps)")
    }
}

/// Образец: страница в цветах читалки, над ней — капсула шапки и нижняя панель, как при чтении
struct GlassSample: View {
    var body: some View {
        let style = ReaderStyle.current()
        let isDark = style.colorScheme.map { $0 == .dark }
        Text(verbatim: "“He is just what a young man ought to be,” said she, “sensible, good-humoured, lively; and I never saw such happy manners! so much ease, with such perfect good breeding!” “He is also handsome,” replied Elizabeth, “which a young man ought likewise to be if he possibly can. His character is thereby complete.”")
            .font(.system(size: 16, design: .serif))
            .lineSpacing(4)
            .foregroundStyle(style.text)
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: 170, alignment: .top)
            .background(style.background)
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 18) {
                    Image(systemName: "bolt")
                    Image(systemName: "doc.on.doc")
                    Image(systemName: "ellipsis.circle")
                }
                .padding(.horizontal, 16)
                .frame(height: 40)
                .glassSurface(.thin, in: Capsule(), tint: style.background, tintIsDark: isDark)
                .padding(8)
            }
            .overlay(alignment: .bottom) {
                HStack {
                    Image(systemName: "list.bullet").frame(maxWidth: .infinity)
                    Image(systemName: "sun.max").frame(maxWidth: .infinity)
                    Image(systemName: "gearshape").frame(maxWidth: .infinity)
                    Text(verbatim: "10%").font(.system(size: 13)).opacity(0.7).frame(maxWidth: .infinity)
                }
                .frame(height: 52)
                .glassSurface(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous), tint: style.background, tintIsDark: isDark)
                .padding(8)
            }
            .font(.system(size: 18))
            .foregroundStyle(style.text)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.brandBorder, lineWidth: 1))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
