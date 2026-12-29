import SwiftUI

/// Оформление читалки: тема, размер и шрифт, интервал, свои цвета. Общее для всех книг
enum ReaderTheme: String, CaseIterable, Identifiable {
    case app, paper, sepia, gray, night, nightCustom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .app: return String(localized: "Как в приложении")
        case .paper: return String(localized: "Бумага")
        case .sepia: return String(localized: "Сепия")
        case .gray: return String(localized: "Серая")
        case .night: return String(localized: "Ночь")
        case .nightCustom: return String(localized: "Своя")
        }
    }

    /// Готовые цвета; у «Как в приложении» — цвета приложения, у «Своей» — по ползункам
    var colors: (background: Color, text: Color)? {
        switch self {
        case .app, .nightCustom: return nil
        case .paper: return (Self.rgb(0xFFFFFF), Self.rgb(0x111111))
        case .sepia: return (Self.rgb(0xF4ECD8), Self.rgb(0x5B4636))
        case .gray: return (Self.rgb(0x4A4A4C), Self.rgb(0xE3E3E3))
        case .night: return (Self.rgb(0x000000), Self.rgb(0xB8B8B8))
        }
    }

    /// Тёмный фон — светлый статус-бар
    var isDark: Bool? {
        switch self {
        case .gray, .night: return true
        case .paper, .sepia: return false
        case .app, .nightCustom: return nil
        }
    }

    private static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// «Своя»: три ползунка вместо колеса цветов — яркость фона, тёплость оттенка и яркость текста.
/// Оттенок (от холодного через белый и янтарный к красному) умножается на яркость, поэтому фон и текст одного тона.
/// Светлый фон бледнеет к белому, чтобы получалась бумага, а не оранжевый
struct NightPalette: Equatable {
    /// Фон: 0 — чёрный, 0.3 — тёмно-серый, 0.95 — светлая бумага
    var brightness = 0.06
    /// 0 — холодный, 0.25 — нейтральный, 0.7 — янтарный, 1 — красный
    var warmth = 0.6
    /// Текст: 0.05 — почти чёрный (для светлого фона), 0.3 — тусклый, 0.95 — почти белый
    var text = 0.72

    static let standard = NightPalette()
    static let brightnessRange = 0.0...1.0
    static let textRange = 0.05...0.95

    /// Заготовки: берёшь за основу и подправляешь ползунками
    static let presets: [(title: String, palette: NightPalette)] = [
        (String(localized: "Тёплая ночь"), NightPalette(brightness: 0.06, warmth: 0.65, text: 0.72)),
        (String(localized: "Холодная ночь"), NightPalette(brightness: 0.08, warmth: 0.0, text: 0.75)),
        (String(localized: "Красная ночь"), NightPalette(brightness: 0.03, warmth: 1.0, text: 0.85)),
        (String(localized: "Тёплый день"), NightPalette(brightness: 0.95, warmth: 0.6, text: 0.15)),
        (String(localized: "Холодный день"), NightPalette(brightness: 0.95, warmth: 0.05, text: 0.15)),
    ]

    private static let stops: [(at: Double, rgb: (Double, Double, Double))] = [
        (0, (0.82, 0.90, 1.0)), (0.25, (1, 1, 1)), (0.7, (1, 0.74, 0.45)), (1, (1, 0.40, 0.25)),
    ]

    private var tint: (r: Double, g: Double, b: Double) {
        let w = min(max(warmth, 0), 1)
        let stops = Self.stops
        let upper = stops.firstIndex { $0.at >= w } ?? stops.count - 1
        let lower = max(upper - 1, 0)
        let span = stops[upper].at - stops[lower].at
        let t = span > 0 ? (w - stops[lower].at) / span : 0
        let a = stops[lower].rgb, b = stops[upper].rgb
        return (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
    }

    /// Цвет оттенка при яркости level; у светлого фона оттенок бледнеет к белому
    private func rgb(_ level: Double, isBackground: Bool) -> (r: Double, g: Double, b: Double) {
        let tint = tint
        let fade = isBackground ? min(max((level - 0.3) / 0.5, 0), 1) * 0.85 : 0
        func mix(_ channel: Double) -> Double { (channel + (1 - channel) * fade) * level }
        return (mix(tint.r), mix(tint.g), mix(tint.b))
    }

    var backgroundColor: Color {
        let c = rgb(brightness, isBackground: true)
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    var textColor: Color {
        let c = rgb(text, isBackground: false)
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    /// Контраст текста и фона (WCAG): ниже 3 читать уже тяжело
    var contrast: Double {
        func luminance(_ level: Double, isBackground: Bool) -> Double {
            let c = rgb(level, isBackground: isBackground)
            func channel(_ value: Double) -> Double {
                value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
        }
        let a = luminance(text, isBackground: false), b = luminance(brightness, isBackground: true)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

enum ReaderFont: String, CaseIterable, Identifiable {
    case serif, sans, georgia

    var id: String { rawValue }

    /// Что выбирают: категория. Georgia осталась только для старых настроек (ReaderSettings.migrateGeorgia)
    static let categories: [ReaderFont] = [.serif, .sans]

    var title: String {
        switch self {
        case .serif: return String(localized: "С засечками")
        case .sans: return String(localized: "Без засечек")
        case .georgia: return "Georgia"
        }
    }

    func font(size: CGFloat) -> Font {
        switch self {
        case .serif: return .system(size: size, design: .serif)
        case .sans: return .system(size: size)
        case .georgia: return .custom("Georgia", size: size)
        }
    }
}

enum ReaderSpacing: String, CaseIterable, Identifiable {
    case tight, normal, loose

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tight: return String(localized: "Плотно")
        case .normal: return String(localized: "Обычно")
        case .loose: return String(localized: "Свободно")
        }
    }
}

/// Как идёт текст: по страницам (листать) или одной лентой (прокручивать)
enum ReaderLayout: String, CaseIterable, Identifiable {
    case pages, scroll

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pages: return String(localized: "Страницы")
        case .scroll: return String(localized: "Прокрутка")
        }
    }

    /// Значок кнопки режима в шапке читалки
    var icon: String {
        switch self {
        case .pages: return "book.pages"
        case .scroll: return "scroll"
        }
    }
}

/// Анимация листания страниц
enum ReaderPageTurn: String, CaseIterable, Identifiable {
    case slide, curl, instant

    var id: String { rawValue }

    var title: String {
        switch self {
        case .slide: return String(localized: "Сдвиг")
        case .curl: return String(localized: "Загиб страницы")
        case .instant: return String(localized: "Без анимации")
        }
    }
}

/// Ключи настроек и разбор своих цветов (хранятся строкой «r,g,b»)
enum ReaderSettings {
    static let themeKey = "reader_theme"
    static let fontSizeKey = "reader_font_size"
    static let fontKey = "reader_font"
    static let spacingKey = "reader_spacing"
    /// true — всегда шрифт из «Вида»; false — у книги со своим шрифтом (EPUB) текст идёт им
    static let overridesBookFontKey = "reader_overrides_book_font"
    /// Настройки → Шрифт: шрифт каждой категории (пусто — системный), насыщенность (300…700), моноширинный шрифт
    static let serifFamilyKey = "reader_serif_family"
    static let sansFamilyKey = "reader_sans_family"
    static let fontWeightKey = "reader_font_weight"
    nonisolated static let monoFamilyKey = "reader_mono_family"

    /// Раньше Georgia была третьим вариантом рядом с «С засечками» и «Без засечек» — теперь это шрифт категории «С засечками»
    static func migrateGeorgia(_ defaults: UserDefaults = .standard) {
        guard defaults.string(forKey: fontKey) == ReaderFont.georgia.rawValue else { return }
        defaults.set(ReaderFont.serif.rawValue, forKey: fontKey)
        defaults.set("Georgia", forKey: serifFamilyKey)
    }
    /// Переносы слов по слогам; выключено — слово переносится на следующую строку целиком
    nonisolated static let hyphenationKey = "reader_hyphenation"
    nonisolated static var hyphenationFactor: Float { UserDefaults.standard.bool(forKey: hyphenationKey) ? 1 : 0 }
    static let layoutKey = "reader_layout"
    static let pageTurnKey = "reader_page_turn"
    /// Подсветка правил чтения: "off" — выключена; иначе включена (раньше были режимы "tricky" и "all")
    /// Перевод под абзацами (книга с добавленным переводом, режим прокрутки)
    static let parallelKey = "reader_parallel"
    static let phonicsKey = "reader_phonics"
    /// Статусы слов в тексте: слова из словаря окрашены — «учу» и «выучено»
    static let wordStatusKey = "reader_word_status"
    /// Какие правила подсвечивать — галочки; пусто — как было в режиме («Все правила» → все, иначе «Сложное»)
    static let phonicsRulesKey = "reader_phonics_rules"

    static func phonicsOptions(mode: String, rules: String) -> Set<PhonicsOption> {
        PhonicsOption.options(from: rules) ?? (mode == "all" ? Set(PhonicsOption.allCases) : PhonicsOption.tricky)
    }
    static let nightBrightnessKey = "reader_night_brightness"
    static let nightWarmthKey = "reader_night_warmth"
    static let nightTextKey = "reader_night_text"

    static let defaultFontSize = 19.0
    static let fontSizeRange = 14.0...34.0

    static func color(from raw: String, fallback: Color) -> Color {
        let parts = raw.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 3 else { return fallback }
        return Color(red: parts[0], green: parts[1], blue: parts[2])
    }

    static func raw(from color: Color) -> String {
        let resolved = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b].map { String(format: "%.4f", Double($0)) }.joined(separator: ",")
    }
}

/// Текущее оформление: читается из настроек в читалке и в окне «Вид»
struct ReaderStyle: Equatable {
    let theme: ReaderTheme
    let fontSize: CGFloat
    let font: ReaderFont
    let spacing: ReaderSpacing
    var layout: ReaderLayout = .pages
    var pageTurn: ReaderPageTurn = .slide
    /// nil — подсветка выключена
    var phonics: Set<PhonicsOption>?
    var night = NightPalette.standard
    /// Статусы слов из словаря в тексте
    var showsStatus = false
    /// Шрифт самой книги (PostScript-имя), если он есть и не переопределён в «Виде»
    var bookFontName: String?
    var serifFamily = ""
    var sansFamily = ""
    var weight = ReaderFontCatalog.regularWeight
    var monoFamily = ReaderFontCatalog.defaultMono
    /// Настройки → Макет: интервал строк числом, красная строка (em), межбуквенный интервал, по ширине, поля и колонтитулы
    var lineHeight = ReaderSpacing.normal.lineHeight
    var indentEm = 0.0
    var letterSpacing = 0.0
    var justified = false
    var page = ReaderPageSetup()

    /// Расстояние между строками в точках
    var lineSpacing: CGFloat { fontSize * CGFloat(max(lineHeight - 1, 0)) }

    var paragraph: ReaderParagraphStyle {
        ReaderParagraphStyle(indent: fontSize * CGFloat(indentEm), kern: CGFloat(letterSpacing), justified: justified)
    }

    /// Чем набирать текст: шрифт книги или выбранный в настройках
    var typeface: ReaderTypeface {
        ReaderTypeface(choice: font, serifFamily: serifFamily, sansFamily: sansFamily, weight: weight,
                       monoFamily: monoFamily, bookFontName: bookFontName)
    }

    /// Снимок настроек. Читалка берёт его при открытии и после окна «Вид», а не на каждый кадр:
    /// чтение и разбор настроек для каждого абзаца делали прокрутку в 4 раза рывистее (замер Instruments)
    static func current(book: UUID? = nil) -> ReaderStyle {
        let defaults = UserDefaults.standard
        ReaderSettings.migrateGeorgia(defaults)
        ReaderSettings.migrateLineHeight(defaults)
        let bookFontName = defaults.bool(forKey: ReaderSettings.overridesBookFontKey) ? nil : book.flatMap(BookFontLoader.fontName(book:))
        return ReaderStyle(
            theme: defaults.string(forKey: ReaderSettings.themeKey).flatMap(ReaderTheme.init(rawValue:)) ?? .app,
            fontSize: defaults.object(forKey: ReaderSettings.fontSizeKey) as? Double ?? ReaderSettings.defaultFontSize,
            font: defaults.string(forKey: ReaderSettings.fontKey).flatMap(ReaderFont.init(rawValue:)) ?? .serif,
            spacing: defaults.string(forKey: ReaderSettings.spacingKey).flatMap(ReaderSpacing.init(rawValue:)) ?? .normal,
            layout: defaults.string(forKey: ReaderSettings.layoutKey).flatMap(ReaderLayout.init(rawValue:)) ?? .pages,
            pageTurn: defaults.string(forKey: ReaderSettings.pageTurnKey).flatMap(ReaderPageTurn.init(rawValue:)) ?? .slide,
            phonics: Self.phonics(defaults),
            night: NightPalette(brightness: defaults.object(forKey: ReaderSettings.nightBrightnessKey) as? Double ?? NightPalette.standard.brightness,
                                warmth: defaults.object(forKey: ReaderSettings.nightWarmthKey) as? Double ?? NightPalette.standard.warmth,
                                text: defaults.object(forKey: ReaderSettings.nightTextKey) as? Double ?? NightPalette.standard.text),
            showsStatus: defaults.bool(forKey: ReaderSettings.wordStatusKey) && !AppMode.isReaderOnly,
            bookFontName: bookFontName,
            serifFamily: defaults.string(forKey: ReaderSettings.serifFamilyKey) ?? "",
            sansFamily: defaults.string(forKey: ReaderSettings.sansFamilyKey) ?? "",
            weight: defaults.object(forKey: ReaderSettings.fontWeightKey) as? Int ?? ReaderFontCatalog.regularWeight,
            monoFamily: defaults.string(forKey: ReaderSettings.monoFamilyKey) ?? ReaderFontCatalog.defaultMono,
            lineHeight: defaults.object(forKey: ReaderSettings.lineHeightKey) as? Double ?? ReaderSpacing.normal.lineHeight,
            indentEm: defaults.double(forKey: ReaderSettings.paragraphIndentKey),
            letterSpacing: defaults.double(forKey: ReaderSettings.letterSpacingKey),
            justified: defaults.bool(forKey: ReaderSettings.justifyKey),
            page: ReaderPageSetup.current(defaults))
    }

    private static func phonics(_ defaults: UserDefaults) -> Set<PhonicsOption>? {
        let mode = defaults.string(forKey: ReaderSettings.phonicsKey) ?? "off"
        guard mode != "off" else { return nil }
        return ReaderSettings.phonicsOptions(mode: mode, rules: defaults.string(forKey: ReaderSettings.phonicsRulesKey) ?? "")
    }

    /// Для перерисовки главы: меняется вместе с галочками и темой (цвета подсветки зависят от темы)
    var phonicsID: String {
        let status = showsStatus ? "|status|" + theme.rawValue : ""
        guard let phonics else { return "off" + status }
        return PhonicsOption.raw(phonics) + "|" + theme.rawValue + (theme == .nightCustom ? "|\(Int(night.brightness * 20))|\(Int(night.warmth * 4))" : "") + status
    }

    /// Набор цветов подсветки правил под тему; «Как в приложении» — по тому, тёмный ли сейчас экран; «Своя» — по яркости фона
    func phonicsPalette(isDark: Bool) -> PhonicsPalette {
        switch theme {
        case .paper: return .make(.paper)
        case .sepia: return .make(.sepia)
        case .gray: return .make(.gray)
        case .night: return .make(.night)
        case .app: return .make(isDark ? .night : .app)
        case .nightCustom:
            if night.brightness > 0.5 { return .make(night.warmth > 0.45 ? .sepia : .paper) }
            return .make(night.brightness > 0.15 ? .gray : .night)
        }
    }

    var background: Color {
        switch theme {
        case .app: return .brandBackground
        case .nightCustom: return night.backgroundColor
        default: return theme.colors!.background
        }
    }

    var text: Color {
        switch theme {
        case .app: return .brandDark
        case .nightCustom: return night.textColor
        default: return theme.colors!.text
        }
    }

    /// Для статус-бара: тема явно тёмная или светлая; у «Своей» — по яркости фона; nil — как в приложении
    var colorScheme: ColorScheme? {
        if let isDark = theme.isDark { return isDark ? .dark : .light }
        guard theme == .nightCustom else { return nil }
        return night.brightness < 0.5 ? .dark : .light
    }
}

/// Яркость экрана: ползунок во всю ширину, солнце слева и справа, число на бегунке.
/// Меняет яркость самого экрана, как в других читалках; после блокировки iOS возвращает свою
struct BrightnessSlider: View {
    @State private var value = Self.screen?.brightness ?? 0.5
    private let height: CGFloat = 56

    private static var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
    }

    var body: some View {
        GeometryReader { geo in
            let thumb = height - 6
            let travel = max(geo.size.width - thumb - 6, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.cardBackground)
                HStack {
                    Image(systemName: "sun.min").scaledFont(size: 17)
                    Spacer()
                    Image(systemName: "sun.max").scaledFont(size: 24, weight: .medium)
                }
                .foregroundColor(Color.brandDark)
                .padding(.horizontal, 20)
                Text("\(Int((value * 100).rounded()))")
                    .scaledFont(size: 15, weight: .medium)
                    .monospacedDigit()
                    .foregroundColor(Color.brandDark)
                    .frame(width: thumb, height: thumb)
                    .background(Circle().fill(Color.brandBackground).shadow(color: .black.opacity(0.18), radius: 4, y: 1))
                    .offset(x: 3 + travel * value)
            }
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                set((drag.location.x - 3 - thumb / 2) / travel)
            })
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Яркость экрана")
        .accessibilityValue("\(Int((value * 100).rounded()))%")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(value + 0.1)
            case .decrement: set(value - 0.1)
            @unknown default: break
            }
        }
    }

    private func set(_ new: CGFloat) {
        value = min(max(new, 0), 1)
        Self.screen?.brightness = value
    }
}
