import SwiftUI

/// Профиль → «Оформление» в Stream: тема, стиль, цвета и шрифты на одном экране, выбранное видно сразу.
/// Тема и прозрачность стекла меняются на месте; стиль, цвета и чёрный фон перестраивают приложение —
/// после этого экран открывается снова на той же части
struct LookSettingsView: View {
    enum Part: String {
        case theme, design, colors, fonts
    }

    private enum Inner: Hashable, Identifiable {
        case colors, fonts
        var id: Self { self }
    }

    @AppStorage("app_theme") private var theme = "system"
    @AppStorage(AppPalette.blackKey) private var isBlack = false
    @AppStorage(AppDesign.storageKey) private var design = AppDesign.classic.rawValue
    @AppStorage(StylePalette.classicKey) private var classicPalette = ""
    @AppStorage(StylePalette.sketchKey) private var sketchPalette = ""
    @AppStorage(AppPalette.accentKey) private var ownAccent = ""
    @AppStorage(AppPalette.buttonKey) private var ownButton = ""
    @AppStorage(AppPalette.backgroundKey) private var ownBackground = ""
    @State private var part = SettingsReturn.lookPart
    @State private var inner: Inner?
    @State private var showsBookLook = false

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        SettingsPage(title: String(localized: "Оформление"), startsAt: part?.rawValue) {
            themePart.id(Part.theme.rawValue)
            designPart.id(Part.design.rawValue)
            colorsPart.id(Part.colors.rawValue)
            fontsPart.id(Part.fonts.rawValue)
        }
        .navigationDestination(item: $inner) { inner in
            switch inner {
            case .colors: OwnColorsView()
            case .fonts: AppFontsView()
            }
        }
        .sheet(isPresented: $showsBookLook) {
            ReaderAppearanceSheet()
                .presentationDetents([.medium, .large])
                .appThemedColorScheme()
        }
        .onAppear(perform: reopen)
    }

    /// Перестройку вызвал один из внутренних экранов — открыть снова и его
    private func reopen() {
        SettingsReturn.lookPart = nil
        let target: Inner? = if SettingsReturn.opensFonts { .fonts } else if SettingsReturn.opensColors { .colors } else { nil }
        SettingsReturn.opensFonts = false
        SettingsReturn.opensColors = false
        guard let target else { return }
        var now = Transaction()
        now.disablesAnimations = true
        withTransaction(now) { inner = target }
    }

    // MARK: - Тема

    private var themePart: some View {
        VStack(spacing: 12) {
            SettingsSegments(options: [("system", String(localized: "Как в системе")), ("light", String(localized: "Светлая")),
                                       ("dark", String(localized: "Тёмная"))], selection: $theme)
            SettingsGroup {
                SettingsToggle(label: SettingsLabel(title: String(localized: "Чёрный фон ночью"),
                                                    // Переключатель работает всегда, но виден только в тёмной теме
                                                    detail: theme == "light" ? String(localized: "появится, когда включите тёмную тему") : nil),
                               isOn: Binding(get: { isBlack }, set: { isOn in SettingsReturn.rebuild(.theme) { isBlack = isOn } }))
            }
        }
    }

    // MARK: - Стиль

    private var designPart: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsTitle(text: String(localized: "Стиль"))
            BookPanel(radius: SettingsStyle.radius) {
                VStack(spacing: 0) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(AppDesign.allCases) { designButton($0) }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                    if AppDesign.isGlass {
                        LXDivider().padding(.horizontal, SettingsStyle.inset)
                        GlassDensityControl()
                            .padding(.horizontal, SettingsStyle.inset)
                            .padding(.vertical, 6)
                    }
                }
            }
        }
    }

    private func designButton(_ item: AppDesign) -> some View {
        let isOn = item == (AppDesign(rawValue: design) ?? .classic)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            guard !isOn else { return }
            Haptics.tap()
            SettingsReturn.rebuild(.design) { design = item.rawValue }
        } label: {
            VStack(spacing: 8) {
                DesignPicture(design: item)
                    .frame(height: 88)
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(isOn ? SettingsStyle.accent : Color.brandBorder, lineWidth: isOn ? 2.5 : 1) }
                Text(item.title)
                    .scaledFont(size: 15, weight: isOn ? .semibold : .medium)
                    .foregroundStyle(Color.brandDark)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .settingsButtonPlain()
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: - Цвета

    /// Набор цветов кружком: дневной фон, ночной фон и главный цвет
    private struct Scheme: Identifiable {
        let id: String
        let title: String
        let day: UInt32
        let night: UInt32
        let main: UInt32
    }

    private var shownPalette: String { AppDesign.isSketch ? sketchPalette : classicPalette }
    private var hasOwnColors: Bool { !ownAccent.isEmpty || !ownButton.isEmpty || !ownBackground.isEmpty }

    /// Наборы включённого стиля: у «Скетча» они свои
    private var schemes: [Scheme] {
        let isSketch = AppDesign.isSketch
        let paper = AppPalette.Background.paper.bg
        let usual = Scheme(id: "", title: String(localized: "Обычные"), day: paper.0, night: paper.1,
                           main: isSketch ? 0xEBBF47 : AppPalette.Accent.teal.tint.0)
        return [usual] + (isSketch ? StylePalette.sketch : StylePalette.classic).map {
            Scheme(id: $0.id, title: $0.shortTitle, day: $0.bg.0, night: $0.bg.1, main: $0.main?.0 ?? $0.accent.0)
        }
    }

    private var colorsPart: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsTitle(text: String(localized: "Цвета"))
            BookPanel(radius: SettingsStyle.radius) {
                VStack(spacing: 0) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: typeSize >= .xxxLarge ? 2 : 4), spacing: 14) {
                        ForEach(schemes) { schemeButton($0) }
                    }
                    .padding(.horizontal, 10)
                    .padding(.top, 14)
                    .padding(.bottom, 10)
                    LXDivider().padding(.horizontal, SettingsStyle.inset)
                    SettingsLink(label: SettingsLabel(title: String(localized: "Свои цвета"), value: hasOwnColors ? String(localized: "включены") : nil)) {
                        inner = .colors
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: SettingsStyle.radius, style: .continuous))
            }
        }
    }

    private func schemeButton(_ item: Scheme) -> some View {
        let isOn = item.id == shownPalette
        return Button {
            guard !isOn else { return }
            Haptics.tap()
            SettingsReturn.rebuild(.colors) {
                if AppDesign.isSketch { sketchPalette = item.id } else { classicPalette = item.id }
            }
        } label: {
            VStack(spacing: 7) {
                HStack(spacing: 0) {
                    Color(hex: item.day)
                    Color(hex: item.night)
                    Color(hex: item.main)
                }
                .frame(width: 46, height: 46)
                .clipShape(Circle())
                .overlay { Circle().strokeBorder(Color.gray.opacity(0.35), lineWidth: 1) }
                .padding(5)
                .overlay { if isOn { Circle().strokeBorder(SettingsStyle.accent, lineWidth: 2.5) } }
                Text(item.title)
                    .scaledFont(size: 14, weight: isOn ? .semibold : .regular)
                    .foregroundStyle(Color.brandDark)
                    .multilineTextAlignment(.center)
                    .lineLimit(2, reservesSpace: false)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .settingsButtonPlain()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: - Шрифты

    private var fontsPart: some View {
        SettingsGroup(title: String(localized: "Шрифты")) {
            SettingsLink(label: SettingsLabel(title: String(localized: "В приложении"),
                                              value: DevFontSet.current(sketch: AppDesign.isSketch)?.title ?? String(localized: "Обычные"))) {
                inner = .fonts
            }
            // Та же шторка, что в читалке: настройки общие для всех книг
            SettingsLink(label: SettingsLabel(title: String(localized: "Внутри книг"), detail: String(localized: "шрифт, размер, фон страницы"))) {
                showsBookLook = true
            }
        }
    }
}

extension SettingsReturn {
    /// Перестроить приложение: после смены стиля, цветов или шрифтов «Оформление» откроется снова на той же части
    static func rebuild(_ part: LookSettingsView.Part, _ change: () -> Void) {
        isPending = true
        opensAppearance = true
        lookPart = part
        change()
        // Вкладки и сегменты «Скетча» красятся через UIKit — перечитать цвета и шрифт
        SketchChrome.apply(AppDesign.isSketch)
    }
}

extension StylePalette {
    /// «Чернила и туман» — без номера набора («К1 · …»)
    var shortTitle: String { title.components(separatedBy: " · ").last ?? title }
}

// MARK: - Прозрачность стекла

/// «Прозрачнее — Плотнее»: меняется сразу везде. Взялись за ползунок — под ним появляется образец: страница книги под стеклом
private struct GlassDensityControl: View {
    @AppStorage(GlassDensity.storageKey) private var density = GlassDensity.standard
    @State private var showsSample = false

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize

    private var value: Double { GlassDensity.snapped(density) }

    var body: some View {
        VStack(spacing: 6) {
            // Крупный текст: подписи над ползунком, иначе ему не остаётся места
            if typeSize >= .xxLarge {
                HStack {
                    edge(String(localized: "Прозрачнее"))
                    Spacer(minLength: 8)
                    edge(String(localized: "Плотнее"))
                }
                slider
            } else {
                HStack(spacing: 12) {
                    edge(String(localized: "Прозрачнее"))
                    slider
                    edge(String(localized: "Плотнее"))
                }
            }
            if showsSample { GlassSample().padding(.bottom, 8) }
            if value != GlassDensity.standard {
                Button("Вернуть обычную") { withAnimation { density = GlassDensity.standard } }
                    .scaledFont(size: 14, weight: .medium)
                    .foregroundStyle(SettingsStyle.accent)
                    .frame(minHeight: 44)
                    .settingsButtonPlain()
            }
            if reduceTransparency || contrast == .increased {
                Text("В настройках iPhone включено «Уменьшить прозрачность» или «Увеличить контраст»: пока это так, ползунок не действует.")
                    .scaledFont(size: 14)
                    .foregroundStyle(Color.brandMuted)
                    .padding(.bottom, 8)
            }
        }
    }

    private var slider: some View {
        Slider(value: Binding(get: { value }, set: { density = GlassDensity.snapped($0) }), in: 0...1, step: GlassDensity.step) {
            Text("Прозрачность стекла")
        } onEditingChanged: { isEditing in
            if isEditing, !showsSample { withAnimation(.easeOut(duration: 0.2)) { showsSample = true } }
        }
        .tint(SettingsStyle.accent)
        .frame(minHeight: 44)
        .accessibilityValue(GlassDensityRow.spoken(value))
    }

    private func edge(_ text: String) -> some View {
        Text(text).scaledFont(size: 14).foregroundStyle(Color.brandMuted).fixedSize().accessibilityHidden(true)
    }
}

// MARK: - Картинки стилей

/// Как выглядит стиль: карточка книги и кнопка, у «Стекла» — страница книги под стеклянной панелью
private struct DesignPicture: View {
    let design: AppDesign
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        Canvas { context, size in
            // Фон — на всю плитку, рисунок — по центру
            let side = min(size.width / 110, size.height / 98)
            var drawing = context
            func fill(_ color: UInt32) { context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: color))) }
            func place() {
                drawing.translateBy(x: (size.width - 110 * side) / 2, y: (size.height - 98 * side) / 2)
                drawing.scaleBy(x: side, y: side)
            }
            switch design {
            case .classic:
                fill(0xFAF7F0)
                place()
                Self.classic(drawing)
            case .sketch:
                fill(0xF8F5EC)
                place()
                Self.sketch(drawing)
            case .glass:
                let tones: [UInt32] = isDark ? [0x1C3F3A, 0x0C1514, 0x3A2A20] : [0xD5E8E2, 0xFAF7F0, 0xF0DCC4]
                context.fill(Path(CGRect(origin: .zero, size: size)),
                             with: .linearGradient(Gradient(stops: [.init(color: Color(hex: tones[0]), location: 0),
                                                                    .init(color: Color(hex: tones[1]), location: 0.55),
                                                                    .init(color: Color(hex: tones[2]), location: 1)]),
                                                   startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
                place()
                Self.glass(drawing, isDark: isDark)
            }
        }
        .accessibilityHidden(true)
    }

    private static func bar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, radius: CGFloat? = nil) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: radius ?? height / 2, style: .continuous)
    }

    private static func classic(_ context: GraphicsContext) {
        let green = Color(hex: 0x1F6F63)
        let card = bar(12, 14, 86, 42, radius: 9)
        context.fill(card, with: .color(.white))
        context.stroke(card, with: .color(Color(hex: 0xE6E0D2)), lineWidth: 1)
        context.fill(bar(21, 23, 17, 24, radius: 2.5), with: .color(green))
        context.fill(bar(45, 26, 42, 5), with: .color(Color(hex: 0x1F2421)))
        context.fill(bar(45, 36, 29, 4), with: .color(Color(hex: 0xB9BDB6)))
        context.fill(bar(12, 66, 86, 19), with: .color(green))
        context.fill(bar(40, 73.5, 30, 4), with: .color(.white))
    }

    private static func sketch(_ context: GraphicsContext) {
        let ink = GraphicsContext.Shading.color(Color(hex: 0x2B2B2B))
        /// Прямоугольник «от руки»: заливка, контур и смещённая цветная тень
        func box(_ rect: CGRect, _ color: UInt32, shadow: UInt32? = nil, seed: UInt64) {
            if let shadow { context.fill(Path(rect.offsetBy(dx: 3.5, dy: 4)), with: .color(Color(hex: shadow))) }
            let path = RoughRoundedRect(radius: 3, seed: seed, jitter: 0.8).path(in: rect)
            context.fill(path, with: .color(Color(hex: color)))
            context.stroke(path, with: ink, lineWidth: 1.7)
        }
        func line(from start: CGPoint, to end: CGPoint) {
            var path = Path()
            path.move(to: start)
            path.addQuadCurve(to: end, control: CGPoint(x: (start.x + end.x) / 2, y: start.y - 1.2))
            context.stroke(path, with: ink, style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
        }
        box(CGRect(x: 13.5, y: 15, width: 83.5, height: 41), 0xFFFFFF, shadow: 0xBFD6EE, seed: 3)
        box(CGRect(x: 22, y: 24, width: 15.5, height: 23), 0xF3C7A6, seed: 11)
        line(from: CGPoint(x: 45, y: 28.5), to: CGPoint(x: 86, y: 28))
        line(from: CGPoint(x: 45, y: 38.5), to: CGPoint(x: 72, y: 38))
        box(CGRect(x: 13.5, y: 66, width: 83.5, height: 18.5), 0xEBBF47, shadow: 0xC9A93A, seed: 7)
        line(from: CGPoint(x: 39, y: 75.3), to: CGPoint(x: 71, y: 75.3))
    }

    private static func glass(_ context: GraphicsContext, isDark: Bool) {
        let text = Color(hex: isDark ? 0xE9E6DD : 0x1F2421)
        for (index, width) in [84, 76, 82, 60, 80].enumerated() {
            context.fill(bar(12, 13 + CGFloat(index) * 10, CGFloat(width), 4), with: .color(text.opacity(0.61)))
        }
        let panel = bar(9, 61, 92, 27)
        context.fill(panel, with: .color(.white.opacity(isDark ? 0.17 : 0.66)))
        context.stroke(panel, with: .color(isDark ? .white.opacity(0.38) : text.opacity(0.16)), lineWidth: 1)
        for (index, x) in [29, 55, 81].enumerated() {
            let dot = Path(ellipseIn: CGRect(x: CGFloat(x) - 4.2, y: 70.3, width: 8.4, height: 8.4))
            context.fill(dot, with: .color(index == 1 ? Color(hex: isDark ? 0x6FC2B3 : 0x1F6F63) : text))
        }
    }
}
