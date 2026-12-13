import SwiftUI

// Палитра «журнал»: днём — тёплый кремовый фон, тёплый белый для карточек, шалфейный акцент;
// ночью — тёплый почти чёрный фон, карточки чуть светлее, кремовый текст, приглушённый шалфей
extension Color {
    nonisolated private static func rgb(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    nonisolated private static func themed(light: UIColor, dark: UIColor) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    /// Поверхность фона: цвет палитры (К1–К3) или выбранного фона; ночью при «Чёрном фоне» — свой чёрный оттенок
    nonisolated private static func surface(_ pair: AppPalette.Pair, black: UInt32, scheme own: AppPalette.Pair? = nil) -> Color {
        let colors = own ?? pair
        return themed(light: rgb(colors.0), dark: rgb(AppPalette.isBlack ? black : colors.1))
    }

    /// Пара «день, ночь»: из палитры, если выбрана, иначе прежняя
    nonisolated private static func paired(_ own: AppPalette.Pair?, _ fallback: AppPalette.Pair) -> Color {
        let colors = own ?? fallback
        return themed(light: rgb(colors.0), dark: rgb(colors.1))
    }

    /// Палитра включённого стиля (К1–К3 или Ш1–Ш3) или nil — цвета как раньше
    nonisolated private static var scheme: StylePalette? { StylePalette.current }
    // Ручной цвет из «Цветов приложения» — поправка поверх палитры: выбран — палитра его не перекрывает
    nonisolated private static var schemeAccent: StylePalette? { AppPalette.hasAccent ? nil : scheme }
    nonisolated private static var schemeButton: StylePalette? { AppPalette.hasButton || AppPalette.hasAccent ? nil : scheme }
    nonisolated private static var schemeSurface: StylePalette? { AppPalette.hasBackground ? nil : scheme }

    // LexiStream: палитра с холста агента-дизайнера — тёплая бумага и один тёмно-бирюзовый акцент.
    // Основной цвет, цвет кнопок и фон выбираются в Настройках (AppPalette); по умолчанию — как на холсте.

    /// Основной текст
    nonisolated static var brandDark: Color { paired(scheme?.text, (0x1F2421, 0xE9E6DD)) }

    /// Фон экранов
    nonisolated static var brandBackground: Color { surface(AppPalette.background.bg, black: 0x000000, scheme: schemeSurface?.bg) }

    /// Фон полей ввода и переключателей
    nonisolated static var brandInputBg: Color { surface(AppPalette.background.fill, black: 0x1E1E1E, scheme: schemeSurface?.fill) }

    /// Фон карточек
    nonisolated static var cardBackground: Color { surface(AppPalette.background.card, black: 0x141414, scheme: schemeSurface?.card) }

    /// Подложки: блоки групп, плашки иконок, полосы прогресса
    nonisolated static var brandFill: Color { surface(AppPalette.background.fill, black: 0x1E1E1E, scheme: schemeSurface?.fill) }

    /// Цвет элементов управления (переключатели, выбранная вкладка, иконки)
    nonisolated static var brandTint: Color { paired(schemeAccent?.accent, AppPalette.accent.tint) }

    /// Цвет кнопок: по умолчанию совпадает с основным
    nonisolated static var brandButton: Color { paired(schemeButton?.accent, AppPalette.button.tint) }

    /// Текст и значки на кнопках: днём белый, ночью тёмный — иначе на светлом цвете плохо читается
    nonisolated static var brandOnButton: Color { paired(schemeButton?.onAccent, (0xFFFFFF, 0x0E1A18)) }
    nonisolated static var brandOnTint: Color { brandOnButton }

    /// Шкала для статистики (песочный → тёмная бирюза): состояния слов и ответы, без красного и тревожных цветов
    nonisolated static let brandScale1 = themed(light: rgb(0xD8C7A0), dark: rgb(0x8F8159))
    nonisolated static let brandScale2 = themed(light: rgb(0xA9CFC5), dark: rgb(0x3F7A70))
    nonisolated static let brandScale3 = themed(light: rgb(0x4F9A8C), dark: rgb(0x5FAE9F))
    nonisolated static let brandScale4 = themed(light: rgb(0x1F6F63), dark: rgb(0xA6E0D3))

    /// Линии-разделители
    nonisolated static var brandBorder: Color { surface(AppPalette.background.border, black: 0x2A2A2A, scheme: schemeSurface?.line) }

    /// Приглушённый текст подписей
    nonisolated static var brandMuted: Color { paired(scheme?.text2, (0x5F6560, 0xA4A9A5)) }

    /// Мягкий акцентный фон: плашки, подсветка
    nonisolated static var brandAccent: Color { paired(schemeAccent?.soft, AppPalette.accent.soft) }

    /// Текст и значки на мягком акцентном фоне (выбранные чипы, плашки)
    nonisolated static var brandOnSoft: Color { paired(schemeAccent?.onSoft, AppPalette.accent.onSoft) }

    /// Состояния слова в словаре (холст «Словарь»): новое — синее, учу — янтарное, знаю — основной цвет; значки ещё и разной формы
    nonisolated static let statusNew = themed(light: rgb(0x2F5D8A), dark: rgb(0x8DB6E0))
    nonisolated static let statusLearning = themed(light: rgb(0x8A4F05), dark: rgb(0xE3A857))
    nonisolated static var statusKnown: Color { brandTint }
}

/// Палитры с холста — пара «день + ночь», заменяют цвета целиком: фон, карточки, линии, акцент, текст.
/// У «Классики» К1–К3, у «Скетча» Ш1–Ш3 (у них ещё главная заливка вместо жёлтой и цветные тени).
/// Выбор — Оформление → «Палитра», у каждого стиля свой; пусто — прежние цвета (тогда работают ручные
/// «Основной цвет», «Цвет кнопок», «Цвет фона»)
nonisolated struct StylePalette: Identifiable, Sendable {
    typealias Pair = AppPalette.Pair

    let id: String
    let title: String
    // (день, ночь)
    let bg: Pair, card: Pair, fill: Pair, line: Pair, accent: Pair
    let soft: Pair, onSoft: Pair, onAccent: Pair, text: Pair, text2: Pair
    /// Только «Скетч»: главная заливка (вместо жёлтой), текст на ней, её тень; голубая и персиковая тени карточек
    var main: Pair? = nil
    var onMain: Pair? = nil
    var mainShadow: Pair? = nil
    var shadow: Pair? = nil
    var shadow2: Pair? = nil

    /// Ключ «Классики» остался от «Ночных цветов» — выбор, сделанный тогда, сохраняется
    static let classicKey = "palette_night_scheme"
    static let sketchKey = "palette_sketch_scheme"

    static let classic: [StylePalette] = [
        StylePalette(id: "ink", title: String(localized: "К1 · Чернила и туман"),
                     bg: (0xF4F6F8, 0x141920), card: (0xFFFFFF, 0x1C232D), fill: (0xE4E9EF, 0x27303C), line: (0xDAE0E8, 0x333D4B), accent: (0x2C4E85, 0x8EB1E8),
                     soft: (0xDEE7F4, 0x1D2B42), onSoft: (0x213F70, 0xC2D5F4), onAccent: (0xFFFFFF, 0x0E1828), text: (0x1B2230, 0xE3E8EF), text2: (0x566173, 0x9DA8B8)),
        StylePalette(id: "clay", title: String(localized: "К2 · Глина и песок"),
                     bg: (0xF7F0E6, 0x1D1713), card: (0xFFFCF7, 0x28201B), fill: (0xEEE2D0, 0x352B24), line: (0xE6D9C6, 0x473A31), accent: (0xA2482C, 0xE39A7B),
                     soft: (0xF4DFD3, 0x3D2920), onSoft: (0x7B3519, 0xF2C8B5), onAccent: (0xFFFFFF, 0x231109), text: (0x2A201A, 0xEEE5DA), text2: (0x6B5D52, 0xB3A597)),
        StylePalette(id: "plum", title: String(localized: "К3 · Графит и слива"),
                     bg: (0xF4F4F3, 0x161617), card: (0xFFFFFF, 0x202022), fill: (0xE7E7E6, 0x2B2B2E), line: (0xDDDDDB, 0x3A3A3D), accent: (0x6A3E62, 0xD2A5CA),
                     soft: (0xEEE2EC, 0x392735), onSoft: (0x552F4E, 0xEBCEE4), onAccent: (0xFFFFFF, 0x231521), text: (0x1D1D1F, 0xE6E6E4), text2: (0x5D5E62, 0xA2A2A6)),
    ]

    static let sketch: [StylePalette] = [
        StylePalette(id: "apricot", title: String(localized: "Ш1 · Абрикос и какао"),
                     bg: (0xFBF4EA, 0x1E1814), card: (0xFFFDF8, 0x29211B), fill: (0xF2E6D6, 0x362B23), line: (0xEADCC9, 0x4A3C31), accent: (0x8E4220, 0xE79A70),
                     soft: (0xF7E2D3, 0x3F2A1F), onSoft: (0x773616, 0xF4C9B0), onAccent: (0xFFFFFF, 0x231208), text: (0x2A1F18, 0xF0E6DA), text2: (0x6C5B4F, 0xB5A596),
                     main: (0xF2A25C, 0xE8975A), onMain: (0x2A1F18, 0x1E140E), mainShadow: (0xA97140, 0x805332),
                     shadow: (0xB98A6E, 0x6E4F3D), shadow2: (0xF0CF7E, 0x7A6430)),
        StylePalette(id: "mint", title: String(localized: "Ш2 · Мята и черника"),
                     bg: (0xF3F7F6, 0x131A1C), card: (0xFFFFFF, 0x1B2427), fill: (0xE1EAE8, 0x253033), line: (0xD5DFDD, 0x324044), accent: (0x2F4A8C, 0x9DB3EE),
                     soft: (0xDFE6F4, 0x1E2A44), onSoft: (0x263E76, 0xC9D5F6), onAccent: (0xFFFFFF, 0x0F1830), text: (0x1A2228, 0xE2EAEA), text2: (0x55616A, 0x9AA9AC),
                     main: (0x8CD2B8, 0x6FC3A6), onMain: (0x1A2228, 0x0F1A16), mainShadow: (0x629381, 0x3D6B5B),
                     shadow: (0x8E9DE2, 0x3B4C8C), shadow2: (0xC6B7EA, 0x564779)),
        StylePalette(id: "lavender", title: String(localized: "Ш3 · Лаванда и графит"),
                     bg: (0xF5F5F4, 0x171719), card: (0xFFFFFF, 0x212125), fill: (0xE8E7EA, 0x2C2C31), line: (0xDEDDE1, 0x3B3B41), accent: (0x3B3A45, 0xD6D3E2),
                     soft: (0xE9E6F3, 0x2F2B40), onSoft: (0x3A3450, 0xDCD6F2), onAccent: (0xFFFFFF, 0x18181C), text: (0x1C1C20, 0xE7E6EA), text2: (0x5E5E66, 0xA3A2AB),
                     main: (0xC2B5EB, 0xB2A2E6), onMain: (0x1C1C20, 0x16141E), mainShadow: (0x887FA4, 0x62597F),
                     shadow: (0x9EA0A8, 0x50525C), shadow2: (0xE8BFC9, 0x6E4652)),
    ]

    /// Палитра включённого стиля или nil — цвета как раньше
    static var current: StylePalette? {
        let isSketch = AppDesign.isSketch
        guard let id = UserDefaults.standard.string(forKey: isSketch ? sketchKey : classicKey), !id.isEmpty else { return nil }
        return (isSketch ? sketch : classic).first { $0.id == id }
    }
}

/// Готовые цвета приложения: основной, кнопок и фон. Выбор — Настройки → «Цвета приложения»; тёмные варианты подобраны заранее
nonisolated enum AppPalette {
    static let accentKey = "palette_accent"
    static let buttonKey = "palette_button"
    static let backgroundKey = "palette_background"
    /// «Чёрный фон ночью» (для OLED-экранов): в тёмной теме фон чисто чёрный при любом выбранном фоне
    static let blackKey = "palette_black"

    typealias Pair = (UInt32, UInt32)

    nonisolated enum Accent: String, CaseIterable, Identifiable {
        case teal, indigo, plum, clay, forest, ocean
        var id: String { rawValue }
        var title: String {
            switch self {
            case .teal: String(localized: "Бирюзовый")
            case .indigo: String(localized: "Индиго")
            case .plum: String(localized: "Слива")
            case .clay: String(localized: "Глина")
            case .forest: String(localized: "Хвоя")
            case .ocean: String(localized: "Океан")
            }
        }
        /// (день, ночь)
        var tint: Pair {
            switch self {
            case .teal: (0x1F6F63, 0x6FC2B3)
            case .indigo: (0x3F4A9E, 0x9AA5F0)
            case .plum: (0x8A3F6B, 0xE0A1C6)
            case .clay: (0xA8553A, 0xF0A98E)
            case .forest: (0x3F6B2E, 0xA3D68E)
            case .ocean: (0x1F6A8A, 0x7CC4E6)
            }
        }
        var soft: Pair {
            switch self {
            case .teal: (0xDCEDE8, 0x1F3A36)
            case .indigo: (0xE3E6F7, 0x262B4D)
            case .plum: (0xF3E2EC, 0x4A2A3D)
            case .clay: (0xF6E3DA, 0x4D2E22)
            case .forest: (0xE4EFDC, 0x2B3E22)
            case .ocean: (0xDCEBF3, 0x1F3846)
            }
        }
        /// Текст на мягком фоне (день, ночь)
        var onSoft: Pair {
            switch self {
            case .teal: (0x14524A, 0xBFE6DE)
            case .indigo: (0x2A3375, 0xCDD3FA)
            case .plum: (0x6A2A50, 0xF2CBE0)
            case .clay: (0x7C3A25, 0xF6CDBD)
            case .forest: (0x2B4E1F, 0xCDEBBE)
            case .ocean: (0x14506A, 0xBEE3F5)
            }
        }
    }

    nonisolated enum Background: String, CaseIterable, Identifiable {
        case paper, white, mist, sand
        var id: String { rawValue }
        var title: String {
            switch self {
            case .paper: String(localized: "Бумага")
            case .white: String(localized: "Белый")
            case .mist: String(localized: "Туман")
            case .sand: String(localized: "Песок")
            }
        }
        var bg: Pair {
            switch self {
            case .paper: (0xFAF7F0, 0x1F1D18)
            case .white: (0xFFFFFF, 0x18191B)
            case .mist: (0xF3F6F8, 0x121A24)
            case .sand: (0xF1E9DA, 0x251B12)
            }
        }
        var card: Pair {
            switch self {
            case .paper: (0xFFFFFF, 0x2A2721)
            case .white: (0xF6F6F4, 0x232426)
            case .mist: (0xFFFFFF, 0x1B2531)
            case .sand: (0xFBF7EE, 0x30241A)
            }
        }
        var fill: Pair {
            switch self {
            case .paper: (0xEDE7D9, 0x34302A)
            case .white: (0xEFEFEC, 0x2D2E31)
            case .mist: (0xE4EAEF, 0x24303E)
            case .sand: (0xE6DCC8, 0x3B2E22)
            }
        }
        var border: Pair {
            switch self {
            case .paper: (0xE6E0D2, 0x454037)
            case .white: (0xE4E4E0, 0x3D3E42)
            case .mist: (0xDCE3E9, 0x334255)
            case .sand: (0xDDD1BB, 0x4D3C2D)
            }
        }
    }

    nonisolated private static func stored(_ key: String) -> String? { UserDefaults.standard.string(forKey: key) }

    nonisolated static var accent: Accent { stored(accentKey).flatMap(Accent.init(rawValue:)) ?? .teal }
    /// Кнопки: свой цвет или, пока не выбран, основной
    nonisolated static var button: Accent { stored(buttonKey).flatMap(Accent.init(rawValue:)) ?? accent }
    nonisolated static var isBlack: Bool { UserDefaults.standard.bool(forKey: blackKey) }
    nonisolated static var background: Background { stored(backgroundKey).flatMap(Background.init(rawValue:)) ?? .paper }

    /// Цвет выбран вручную (после «Вернуть по умолчанию» ключ хранит пустую строку — это «не выбран»)
    nonisolated private static func isChosen(_ key: String) -> Bool { !(stored(key) ?? "").isEmpty }
    nonisolated static var hasAccent: Bool { isChosen(accentKey) }
    nonisolated static var hasButton: Bool { isChosen(buttonKey) }
    nonisolated static var hasBackground: Bool { isChosen(backgroundKey) }
}

extension View {
    /// Списки и формы на кремовом фоне вместо системного серого
    func brandListBackground() -> some View {
        Group {
            if AppDesign.isSketch {
                // «Скетч»: шрифт PT Sans в стандартных строках, жёлтые переключатели, тонкие тёмные разделители
                scrollContentBackground(.hidden)
                    .background(Color.brandBackground)
                    .font(.custom("PTSans-Regular", size: 17, relativeTo: .body))
                    .toggleStyle(SwitchToggleStyle(tint: NewStyle.yellow))
                    .listRowSeparatorTint(NewStyle.outline.opacity(0.25))
                    .tint(NewStyle.outline)
            } else {
                scrollContentBackground(.hidden)
                    .background(Color.brandBackground)
            }
        }
    }
}

extension View {
    /// Строка списка: в «Скетче» — отдельная плашка с контуром «от руки» и цветной тенью, без разделителей; иначе цвет карточек
    @ViewBuilder
    func lxRowPlate() -> some View {
        if AppDesign.isSketch {
            listRowBackground(SketchRowPlate())
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
        } else {
            listRowBackground(Color.cardBackground)
        }
    }
}

private struct SketchRowPlate: View {
    var body: some View {
        ZStack {
            RoughRoundedRect(radius: 14, seed: 9).fill(NewStyle.blue).offset(x: 3, y: 3)
            RoughRoundedRect(radius: 14, seed: 5).fill(Color.cardBackground)
            RoughRoundedRect(radius: 14, seed: 5).stroke(NewStyle.outline, style: NewStyle.stroke)
        }
        .padding(.trailing, 4)
        .padding(.vertical, 5)
    }
}

/// Тема приложения из Настроек; при «Как в системе» — системная
enum AppTheme {
    @MainActor
    static var colorScheme: ColorScheme {
        switch UserDefaults.standard.string(forKey: "app_theme") {
        case "dark": return .dark
        case "light": return .light
        default: return UIScreen.main.traitCollection.userInterfaceStyle == .dark ? .dark : .light
        }
    }
}

struct AppThemeModifier: ViewModifier {
    @AppStorage("app_theme") private var appTheme: String = "system"
    @Environment(\.colorScheme) private var colorScheme

    // preferredColorScheme не обновляет уже открытые fullScreenCover/sheet
    // и не сбрасывается обратно на системную тему, поэтому стиль задаётся
    // всему окну — его сразу наследуют все экраны, включая модальные
    func body(content: Content) -> some View {
        content
            .onAppear(perform: applyThemeToWindows)
            .onChange(of: appTheme) { _, _ in applyThemeToWindows() }
            // Системная тема сменилась при «Как в системе» — подложки переключателей перерисовать
            .onChange(of: colorScheme) { _, _ in SketchChrome.refreshSegmented() }
    }

    private var resolvedStyle: UIUserInterfaceStyle {
        switch appTheme {
        case "light": return .light
        case "dark": return .dark
        default: return .unspecified
        }
    }

    private func applyThemeToWindows() {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        for window in windows {
            window.overrideUserInterfaceStyle = resolvedStyle
        }
        SketchChrome.refreshSegmented()
    }
}

extension View {
    func appThemedColorScheme() -> some View {
        modifier(AppThemeModifier())
    }
}
