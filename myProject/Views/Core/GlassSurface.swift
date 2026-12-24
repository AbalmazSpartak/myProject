import SwiftUI

/// Уровни «Стекла» (AppDesign.glass) — по спецификации дизайнера, design/stream-glass/README.md («Три уровня»).
/// iOS 26+: системное стекло Apple (Liquid Glass, `glassEffect`) — преломление, блик, подстройка под фон, отклик на касание;
/// в читалке оно подкрашено цветом страницы. iOS 18–25: системный материал и поверх свой слой тона с непрозрачностью
/// из таблицы дизайнера; «Уменьшить прозрачность» — плотный цвет без размытия, формы, края и тени те же
nonisolated enum GlassLevel: CaseIterable {
    /// Капсулы: шапка читалки, «Скан», автопрокрутка, верх быстрого чтения
    case thin
    /// Панели: низ читалки, нижняя панель вкладок, мини-плеер, выделение, пульты плеера и быстрого чтения
    case regular
    /// Листы и меню
    case thick

    /// iOS 26+: насколько стекло Apple подкрашено цветом страницы книги — текст под шапкой и панелями не мешает
    var liquidTint: Double {
        switch self {
        case .thin: 0.35
        case .regular: 0.5
        case .thick: 0.65
        }
    }

    /// iOS 26+: стекло Apple для положения ползунка «Прозрачность стекла» — прозрачный ли вариант (`Glass.clear`) и доля тона.
    /// Плотнее середины тона всё больше; прозрачнее — сначала тон уходит (вне читалки, hasPage == false, его и в середине нет),
    /// последние деления — `Glass.clear`. Под ним буквы и обложки почти не размыты, поэтому тона там больше половины:
    /// иначе строки книги спорят со значками, а надписи пропадают над чёрной или белой обложкой
    func liquid(density: Double, hasPage: Bool) -> (isClear: Bool, tint: Double) {
        let value = GlassDensity.snapped(density)
        let base = hasPage ? liquidTint : 0
        let limit = GlassDensity.clearLimit
        if value >= GlassDensity.standard {
            return (false, GlassDensity.amount(value, clearest: 0, standard: base, densest: 0.95))
        }
        if value > limit {
            return (false, base * (value - limit) / (GlassDensity.standard - limit))
        }
        let clearest = hasPage ? (self == .thick ? 0.7 : 0.6) : 0.55
        return (true, clearest + 0.2 * value)
    }

    /// iOS 18–25: непрозрачность тона с учётом ползунка
    func toneOpacity(dark: Bool, density: Double) -> Double {
        let clearest = switch self {
        case .thin: 0.4
        case .regular: 0.48
        case .thick: 0.6
        }
        return GlassDensity.amount(density, clearest: clearest, standard: toneOpacity(dark: dark), densest: 0.97)
    }

    /// Непрозрачность тона поверх материала (iOS 18–25)
    func toneOpacity(dark: Bool) -> Double {
        switch self {
        case .thin: dark ? 0.64 : 0.62
        case .regular: 0.76
        case .thick: 0.86
        }
    }

    /// Плотный цвет вместо стекла, когда тон берётся из темы системы
    func solid(dark: Bool) -> Color {
        switch self {
        case .thin, .regular: dark ? Self.color(0x252528) : Self.color(0xF4F4F6)
        case .thick: dark ? Self.color(0x1C1C1F) : .white
        }
    }

    /// Насколько плотная замена темнее (светлеет на тёмной) страницы книги: сепия #FAF3E5 → #ECE1C9 у панелей
    var solidShift: Double {
        self == .thick ? 0.02 : 0.06
    }

    /// Тени: большая мягкая и короткая плотная (CSS box-shadow макета; радиус SwiftUI — половина размытия CSS)
    func shadows(dark: Bool) -> [GlassShadow] {
        switch (self, dark) {
        case (.thin, false): [GlassShadow(radius: 7, y: 4, opacity: 0.10), GlassShadow(radius: 1, y: 1, opacity: 0.06)]
        case (.thin, true): [GlassShadow(radius: 7, y: 4, opacity: 0.40)]
        case (.regular, false): [GlassShadow(radius: 16, y: 12, opacity: 0.12), GlassShadow(radius: 3, y: 2, opacity: 0.06)]
        case (.regular, true): [GlassShadow(radius: 16, y: 12, opacity: 0.45), GlassShadow(radius: 3, y: 2, opacity: 0.30)]
        case (.thick, false): [GlassShadow(radius: 25, y: 18, opacity: 0.18), GlassShadow(radius: 4, y: 2, opacity: 0.06)]
        case (.thick, true): [GlassShadow(radius: 25, y: 18, opacity: 0.55)]
        }
    }

    /// Тон стекла из темы системы
    static func tone(dark: Bool) -> Color {
        dark ? color(0x1E1E21) : color(0xFAFAFC)
    }

    private static func color(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

nonisolated struct GlassShadow {
    let radius: CGFloat
    let y: CGFloat
    let opacity: Double
}

/// Тон стекла от страницы книги: его ставит читалка в «Стекле» (BookReaderView), и все стеклянные панели внутри —
/// выделение, перевод, автопрокрутка — берут цвет страницы сами. В листах с темой приложения — nil (тон из темы)
nonisolated struct GlassPageTone: Equatable {
    let color: Color
    /// Тёмная ли страница; nil — как тема приложения
    let isDark: Bool?
}

private struct GlassPageToneKey: EnvironmentKey {
    static let defaultValue: GlassPageTone? = nil
}

extension EnvironmentValues {
    var glassPageTone: GlassPageTone? {
        get { self[GlassPageToneKey.self] }
        set { self[GlassPageToneKey.self] = newValue }
    }
}

/// Стеклянная подложка. iOS 26+ — стекло Apple; раньше — материал, тон, блик сверху, светлый край изнутри,
/// тёмный волосок снаружи и тени
struct GlassSurface<S: InsettableShape>: ViewModifier {
    let level: GlassLevel
    let shape: S
    /// Цвет страницы книги (в читалке): тон стекла берётся из него; nil — из темы системы
    var tint: Color?
    /// Тёмная ли страница под стеклом; nil — по теме системы. Материал выбирается по странице: сепия при тёмной системе — светлое стекло
    var tintIsDark: Bool?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.glassPageTone) private var pageTone
    @AppStorage(GlassDensity.storageKey) private var density = GlassDensity.standard

    /// «Уменьшить прозрачность» и «Увеличить контраст» в iOS важнее ползунка
    private var systemWantsSolid: Bool { reduceTransparency || contrast == .increased }

    /// Тон: заданный, иначе от страницы книги (если стекло в читалке), иначе из темы
    private var toneColor: Color? { tint ?? pageTone?.color }

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            // «Уменьшить прозрачность» и «Увеличить контраст» стекло Apple учитывает само
            content.glassEffect(liquidGlass, in: shape)
        } else {
            legacy(content: content)
        }
    }

    /// Стекло Apple: в читалке — с оттенком страницы; капсулы с кнопками откликаются на касание
    @available(iOS 26.0, *)
    private var liquidGlass: Glass {
        let density = systemWantsSolid ? GlassDensity.standard : density
        let (isClear, amount) = level.liquid(density: density, hasPage: toneColor != nil)
        var glass = isClear ? Glass.clear : Glass.regular
        if amount > 0 { glass = glass.tint((toneColor ?? GlassLevel.tone(dark: scheme == .dark)).opacity(amount)) }
        if level == .thin { glass = glass.interactive() }
        return glass
    }

    private func legacy(content: Content) -> some View {
        let dark = tintIsDark ?? pageTone?.isDark ?? (scheme == .dark)
        return content.background {
            base(dark: dark)
                .compositingGroup()
                .modifier(GlassShadows(shadows: level.shadows(dark: dark)))
                .overlay { edge(dark: dark) }
        }
    }

    @ViewBuilder
    private func base(dark: Bool) -> some View {
        // «Уменьшить прозрачность» и «Увеличить контраст» — плотный фон: над тёмной обложкой серый текст на стекле бледнеет
        if systemWantsSolid {
            shape.fill(solidColor(dark: dark))
        } else {
            ZStack {
                shape.fill(.ultraThinMaterial)
                    .environment(\.colorScheme, dark ? .dark : .light)
                shape.fill((toneColor ?? GlassLevel.tone(dark: dark)).opacity(level.toneOpacity(dark: dark, density: density)))
                // Блик: сверху светлее, к середине сходит на нет
                shape.fill(LinearGradient(stops: [
                    .init(color: .white.opacity(dark ? 0.06 : 0.28), location: 0),
                    .init(color: .white.opacity(0), location: 0.55)
                ], startPoint: .top, endPoint: .bottom))
            }
        }
    }

    private func solidColor(dark: Bool) -> Color {
        guard let toneColor else { return level.solid(dark: dark) }
        return toneColor.mix(with: dark ? .white : .black, by: level.solidShift)
    }

    private func edge(dark: Bool) -> some View {
        ZStack {
            // Светлый край изнутри, ярче сверху
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.16 : 0.85), .white.opacity(dark ? 0.09 : 0.45)],
                                              startPoint: .top, endPoint: .center),
                               lineWidth: 0.5)
            // Тёмный волосок снаружи: светлый край на светлой странице сам не виден
            shape.stroke(Color.black.opacity(dark ? 0.55 : 0.08), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
    }
}

private struct GlassShadows: ViewModifier {
    let shadows: [GlassShadow]

    func body(content: Content) -> some View {
        shadows.reduce(AnyView(content)) { view, shadow in
            AnyView(view.shadow(color: .black.opacity(shadow.opacity), radius: shadow.radius, y: shadow.y))
        }
    }
}

extension View {
    /// Стеклянная подложка «Стекла». tint — цвет страницы книги в читалке (и tintIsDark — тёмная ли она);
    /// без tint тон берётся из темы системы: библиотека, вкладки, закладки, профиль
    func glassSurface<S: InsettableShape>(_ level: GlassLevel, in shape: S, tint: Color? = nil, tintIsDark: Bool? = nil) -> some View {
        modifier(GlassSurface(level: level, shape: shape, tint: tint, tintIsDark: tintIsDark))
    }

    /// В «Стекле» — стеклянная подложка, в остальных оформлениях — прежняя (classic), без изменений
    @ViewBuilder
    func glassOr<S: InsettableShape, Classic: View>(_ level: GlassLevel, in shape: S,
                                                   classic: (Self) -> Classic) -> some View {
        if AppDesign.isGlass {
            glassSurface(level, in: shape)
        } else {
            classic(self)
        }
    }

    /// Фон листа (sheet): в «Стекле» на iOS 26+ — системный стеклянный лист Apple (свой фон не ставим),
    /// до iOS 26 — плотное стекло во весь лист (страница за ним размыта); иначе — classic
    @ViewBuilder
    func glassSheetBackground<Classic: View>(_ classic: Classic) -> some View {
        if AppDesign.isGlass {
            if #available(iOS 26.0, *) {
                self
            } else {
                presentationBackground { GlassSheetFill() }
            }
        } else {
            background(classic.ignoresSafeArea())
        }
    }
}

/// До iOS 26 — плотное стекло во весь лист: материал и тон из темы (лист — в теме приложения), при «Уменьшить прозрачность» и «Увеличить контраст» — плотный цвет
private struct GlassSheetFill: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage(GlassDensity.storageKey) private var density = GlassDensity.standard

    var body: some View {
        let dark = scheme == .dark
        if reduceTransparency || contrast == .increased {
            GlassLevel.thick.solid(dark: dark)
        } else {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                GlassLevel.tone(dark: dark).opacity(GlassLevel.thick.toneOpacity(dark: dark, density: density))
            }
        }
    }
}

#Preview("Стекло: три уровня") {
    ZStack {
        LinearGradient(colors: [.orange, .indigo, .teal], startPoint: .topLeading, endPoint: .bottomTrailing)
            .ignoresSafeArea()
        VStack(spacing: 24) {
            Text(verbatim: "Скан 42%").padding(.horizontal, 16).frame(height: 44).glassSurface(.thin, in: Capsule())
            Text(verbatim: "Меню · Оформление · Настройки").padding(20).glassSurface(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            Text(verbatim: "Оглавление").frame(maxWidth: .infinity).padding(40).glassSurface(.thick, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
        }
        .padding()
    }
}
