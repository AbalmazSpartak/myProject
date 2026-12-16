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
    /// true — всегда шрифт из «Оформления»; false — у книги со своим шрифтом (EPUB) текст идёт им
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

/// Текущее оформление: читается из настроек в читалке и в шторке «Оформление»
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
    /// Шрифт самой книги (PostScript-имя), если он есть и не переопределён в «Оформлении»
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

    /// Снимок настроек. Читалка берёт его при открытии и после шторки «Оформление», а не на каждый кадр:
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

// MARK: - Шторка «Оформление»

struct ReaderAppearanceSheet: View {
    /// Любая правка оформления — читалка перестраивает страницу сразу
    var onChange: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ReaderSettings.themeKey) private var theme = ReaderTheme.app
    @AppStorage(ReaderSettings.fontSizeKey) private var fontSize = ReaderSettings.defaultFontSize
    @AppStorage(ReaderSettings.fontKey) private var font = ReaderFont.serif
    @AppStorage(ReaderSettings.spacingKey) private var spacing = ReaderSpacing.normal
    /// Интервал числом (Настройки → Макет); кнопки «Плотно / Обычно / Свободно» ставят его
    @AppStorage(ReaderSettings.lineHeightKey) private var lineHeight = ReaderSpacing.normal.lineHeight
    @AppStorage(ReaderSettings.hyphenationKey) private var hyphenation = false
    @AppStorage(ReaderSettings.overridesBookFontKey) private var overridesBookFont = false
    @AppStorage(AppMode.storageKey) private var mode = AppMode.learning
    @AppStorage(ReaderSettings.layoutKey) private var layout = ReaderLayout.pages
    @AppStorage(ReaderSettings.pageTurnKey) private var pageTurn = ReaderPageTurn.slide
    @AppStorage(AppMode.tapTranslationKey) private var tapTranslation = true
    @AppStorage(ReaderSettings.phonicsKey) private var phonicsMode = "off"
    @AppStorage(ReaderSettings.wordStatusKey) private var wordStatus = false
    @Environment(\.colorScheme) private var systemScheme
    @AppStorage(ReaderSettings.phonicsRulesKey) private var phonicsRules = ""
    @AppStorage(ReaderSettings.nightBrightnessKey) private var nightBrightness = NightPalette.standard.brightness
    @AppStorage(ReaderSettings.nightWarmthKey) private var nightWarmth = NightPalette.standard.warmth
    @AppStorage(ReaderSettings.nightTextKey) private var nightText = NightPalette.standard.text

    private var style: ReaderStyle {
        ReaderStyle(theme: theme, fontSize: fontSize, font: font, spacing: spacing,
                    night: night)
    }

    private var night: NightPalette {
        NightPalette(brightness: nightBrightness, warmth: nightWarmth, text: nightText)
    }

    /// Кнопка интервала под число; своё число из Настроек → Макет — ни одна не выбрана
    private var spacingChoice: Binding<ReaderSpacing?> {
        Binding(get: { ReaderSpacing.matching(lineHeight) }, set: { choice in
            guard let choice else { return }
            spacing = choice
            lineHeight = choice.lineHeight
        })
    }

    private var phonicsOn: Binding<Bool> {
        Binding(get: { phonicsMode != "off" }, set: { isOn in
            // Галочки запоминаются до смены режима — выключили, включили, и всё как было
            // (у старого режима «Все правила» своих галочек ещё нет — берём их из режима)
            if PhonicsOption.options(from: phonicsRules) == nil {
                phonicsRules = PhonicsOption.raw(ReaderSettings.phonicsOptions(mode: phonicsMode, rules: phonicsRules))
            }
            phonicsMode = isOn ? "on" : "off"
        })
    }

    private var phonicsSelection: Binding<Set<PhonicsOption>> {
        Binding(get: { ReaderSettings.phonicsOptions(mode: phonicsMode, rules: phonicsRules) },
                set: { phonicsRules = PhonicsOption.raw($0) })
    }

    /// Образец цвета слова из словаря: в «Скетче» — маркерная заливка, иначе цветной кружок
    @ViewBuilder
    private func statusSwatch(_ fill: UInt32, fallback: UInt32) -> some View {
        if AppDesign.isSketch {
            RoundedRectangle(cornerRadius: 4).fill(Color(hex: fill)).frame(width: 18, height: 12)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(NewStyle.outline, lineWidth: 1))
        } else {
            Image(systemName: "circle.fill").foregroundColor(Color(hex: fallback))
        }
    }

    /// Вкладки окна: значки внизу, над ними — настройки выбранной
    enum Tab: String, CaseIterable, Identifiable {
        case light, text, layout, words

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .light: "sun.max"
            case .text: "textformat.size"
            case .layout: "book.pages"
            case .words: "character.book.closed"
            }
        }

        var title: String {
            switch self {
            case .light: String(localized: "Яркость и цвет")
            case .text: String(localized: "Шрифт")
            case .layout: String(localized: "Листание")
            case .words: String(localized: "Слова")
            }
        }
    }

    @State private var tab = Tab.light
    /// Последний выбор под «Как в приложении» (с телефоном / светлая / тёмная) — кнопка возвращает его после «Своей»
    @AppStorage("reader_theme_basic") private var basicTheme = ReaderTheme.app

    /// Вкладка «Слова» — только если в ней что-то есть: карточка слова, правила чтения или статусы слов
    private var showsWords: Bool {
        AppScope.hasWordCard || mode == .learning || !AppMode.isReaderOnly
    }

    private var tabs: [Tab] { Tab.allCases.filter { $0 != .words || showsWords } }

    /// Всё, что меняет вид книги: читалка перестраивается сразу, не дожидаясь закрытия окна
    private var changeKey: String {
        [theme.rawValue, "\(fontSize)", font.rawValue, "\(overridesBookFont)", spacing.rawValue, "\(lineHeight)", "\(hyphenation)", layout.rawValue,
         pageTurn.rawValue, "\(tapTranslation)", phonicsMode, phonicsRules, "\(wordStatus)",
         "\(nightBrightness)", "\(nightWarmth)", "\(nightText)"].joined(separator: "|")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch tab {
                case .light: lightTab
                case .text: textTab
                case .layout: layoutTab
                case .words: wordsTab
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .padding(.bottom, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) { tabBar }
        // Фон окна — цвет темы книги: окно перекрашивается вместе со страницей
        .background(style.background.ignoresSafeArea())
        .presentationBackground(style.background)
        // Окно светлое или тёмное, как выбранная тема книги, и меняется сразу: схема окна, заданная при открытии
        // (preferredColorScheme читалки), к уже открытому окну не доходит
        .environment(\.colorScheme, style.colorScheme ?? AppTheme.colorScheme)
        .onAppear {
            ReaderSettings.migrateGeorgia()
            ReaderSettings.migrateLineHeight()
        }
        .onChange(of: changeKey) { _, _ in onChange() }
        .onChange(of: theme) { _, new in if [.app, .paper, .night].contains(new) { basicTheme = new } }
        .onChange(of: [nightBrightness, nightWarmth, nightText]) { _, _ in
            // Сепия или серая из старых версий: тронули настройки «Своей» — она и включается
            if theme != .nightCustom, isCustomTheme { theme = .nightCustom }
        }
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { item in
                Button { tab = item } label: {
                    Image(systemName: item.icon)
                        .scaledFont(size: 22, weight: tab == item ? .semibold : .regular)
                        .foregroundColor(tab == item ? Color.brandTint : Color.brandDark)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .scaledFont(size: 17, weight: .semibold)
                    .foregroundColor(Color.brandMuted)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Закрыть")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(style.background.ignoresSafeArea(edges: .bottom))
    }

    // MARK: - Вкладки

    /// «Как в приложении» (с телефоном / светлая / тёмная) или «Своя»; сепия и серая из старых версий — тоже «Своя»
    private var isCustomTheme: Bool { ![.app, .paper, .night].contains(theme) }

    @ViewBuilder
    private var lightTab: some View {
        BrightnessSlider()
        section(String(localized: "Цвет"))
        HStack(spacing: 10) {
            themeChip(String(localized: "Как в приложении"), preview: isCustomTheme ? basicTheme : theme, selected: !isCustomTheme) {
                if isCustomTheme { theme = basicTheme }
            }
            themeChip(String(localized: "Своя"), preview: theme == .nightCustom || !isCustomTheme ? .nightCustom : theme, selected: isCustomTheme) {
                theme = .nightCustom
            }
        }
        if isCustomTheme {
            nightSettings
        } else {
            ChoiceSegments(selection: $theme, options: [(.app, String(localized: "Как в приложении")),
                                                        (.paper, String(localized: "Светлая")),
                                                        (.night, String(localized: "Тёмная"))])
        }
    }

    @ViewBuilder
    private var textTab: some View {
        section(String(localized: "Размер шрифта"))
        HStack(spacing: 14) {
            stepButton("textformat.size.smaller", delta: -1)
            Slider(value: $fontSize, in: ReaderSettings.fontSizeRange, step: 1)
                .tint(.brandTint)
            stepButton("textformat.size.larger", delta: 1)
        }
        Text("\(Int(fontSize)) пт")
            .scaledFont(size: 13)
            .foregroundColor(Color.brandMuted)
            .frame(maxWidth: .infinity)

        section(String(localized: "Шрифт"))
        // Какой именно шрифт с засечками и без, насыщенность — в Настройках (шестерёнка внизу) → Шрифт
        ChoiceSegments(selection: $font, options: ReaderFont.categories.map { ($0, $0.title) })
        Toggle("Переопределить шрифт книги", isOn: $overridesBookFont)
            .scaledFont(size: 16, weight: .semibold)
            .tint(Color.brandTint)
        Text(overridesBookFont
             ? "Все книги — шрифтом, выбранным выше."
             : "Книга, в которую издатель вложил свой шрифт, идёт им. Остальные — шрифтом, выбранным выше.")
            .scaledFont(size: 13)
            .foregroundColor(Color.brandMuted)

        section(String(localized: "Интервал между строками"))
        ChoiceSegments(selection: spacingChoice, options: ReaderSpacing.allCases.map { (Optional($0), $0.title) })
        if ReaderSpacing.matching(lineHeight) == nil {
            Text("Свой интервал: \(lineHeight.formatted(.number.precision(.fractionLength(1)))) — задан в Настройках → Макет.")
                .scaledFont(size: 13)
                .foregroundColor(Color.brandMuted)
        }

        section(String(localized: "Перенос слов"))
        ChoiceSegments(selection: $hyphenation,
                       options: [(false, String(localized: "Слово целиком")), (true, String(localized: "По слогам"))])

        Button("Сбросить оформление") {
            theme = .app
            fontSize = ReaderSettings.defaultFontSize
            font = .serif
            overridesBookFont = false
            spacing = .normal
            lineHeight = ReaderSpacing.normal.lineHeight
            hyphenation = false
            layout = .pages
            pageTurn = .slide
        }
        .foregroundColor(.brandTint)
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }

    @ViewBuilder
    private var layoutTab: some View {
        section(String(localized: "Листание"))
        ChoiceSegments(selection: $layout) { $0.title }
        if layout == .pages {
            ChoiceSegments(selection: $pageTurn) { $0.title }
        }
    }

    @ViewBuilder
    private var wordsTab: some View {
        // Stream: карточки слова нет — нечего и включать (AppScope)
        if AppScope.hasWordCard {
            section(String(localized: "Слова"))
            Toggle("Перевод по нажатию", isOn: $tapTranslation)
                .scaledFont(size: 16, weight: .semibold)
                .tint(Color.brandTint)
            Text(tapTranslation
                 ? "Нажмите на слово в тексте — откроется карточка с переводом и кнопкой «В словарь»."
                 : "Выключено: нажатие на слово ничего не открывает. Слова можно выделить долгим нажатием.")
                .scaledFont(size: 13)
                .foregroundColor(Color.brandMuted)
        }

        // «Читаем и учим»: подсветка доступна и в режиме «Чтение»; нет её только в «Только читалке»
        if mode == .learning || !AppMode.isReaderOnly {
            section(String(localized: "Правила чтения"))
            Toggle("Подсветка правил", isOn: phonicsOn)
                .scaledFont(size: 16, weight: .semibold)
                .tint(Color.brandTint)
            if phonicsMode == "off" {
                Text("Подсветка сочетаний букв, которые читаются по особым правилам. Нажмите на слово — карточка покажет, как его читать.")
                    .scaledFont(size: 13)
                    .foregroundColor(Color.brandMuted)
            } else {
                PhonicsLegend(selection: phonicsSelection)
            }
        }

        // Статусы слов нужны, пока есть словарь: в «Только читалке» его нет
        if !AppMode.isReaderOnly {
            section(String(localized: "Статусы слов"))
            Toggle("Окрасить слова из словаря", isOn: $wordStatus)
                .scaledFont(size: 16, weight: .semibold)
                .tint(Color.brandTint)
            let palette = ReaderStyle.current().phonicsPalette(isDark: systemScheme == .dark)
            HStack(spacing: 18) {
                Label { Text("учу") } icon: { statusSwatch(palette.sketchLearningFill, fallback: palette.learning) }
                Label { Text("выучено") } icon: { statusSwatch(palette.sketchLearnedFill, fallback: palette.learned) }
            }
            .scaledFont(size: 14)
            .foregroundColor(Color.brandDark)
            Text("Слова, которые вы добавили в словарь, в тексте окрашены: «учу» — пока не выучено, «выучено» — когда слово повторяется уверенно. Незнакомые слова не красятся.")
                .scaledFont(size: 13)
                .foregroundColor(Color.brandMuted)
        }
    }

    /// Плашка в цветах темы; выбранная обведена
    private func themeChip(_ title: String, preview item: ReaderTheme, selected: Bool, action: @escaping () -> Void) -> some View {
        let preview = ReaderStyle(theme: item, fontSize: 17, font: font, spacing: spacing, night: night)
        return Button(action: action) {
            Text(title)
                .scaledFont(size: 16, weight: selected ? .semibold : .regular)
                .foregroundColor(preview.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(RoundedRectangle(cornerRadius: 14).fill(preview.background))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(selected ? Color.brandTint : Color.brandBorder, lineWidth: selected ? 2.5 : 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func section(_ title: String) -> some View {
        Text(title)
            .scaledFont(size: 15, weight: .semibold)
            .foregroundColor(Color.brandMuted)
    }

    /// Заготовки и ползунки «Своей»; книга за окном меняется сразу
    @ViewBuilder
    private var nightSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(NightPalette.presets, id: \.title) { preset in
                        Button(preset.title) {
                            nightBrightness = preset.palette.brightness
                            nightWarmth = preset.palette.warmth
                            nightText = preset.palette.text
                        }
                        .scaledFont(size: 14, weight: .semibold)
                        .foregroundColor(preset.palette.textColor)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(preset.palette.backgroundColor))
                        .overlay(Capsule().stroke(Color.brandBorder, lineWidth: 1))
                    }
                }
            }
            nightSlider(String(localized: "Яркость фона"), value: $nightBrightness, range: NightPalette.brightnessRange)
            nightSlider(String(localized: "Тёплость оттенка"), value: $nightWarmth, range: 0...1)
            nightSlider(String(localized: "Яркость текста"), value: $nightText, range: NightPalette.textRange)
            if night.contrast < 3 {
                Label("Текст почти сливается с фоном — измените яркость текста или фона", systemImage: "exclamationmark.triangle.fill")
                    .scaledFont(size: 13)
                    .foregroundColor(Color.brandTint)
            }
        }
        .padding(14)
        .background(Color.cardBackground)
        .cornerRadius(14)
    }

    private func nightSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .scaledFont(size: 14)
                .foregroundColor(Color.brandMuted)
            Slider(value: value, in: range)
                .tint(.brandTint)
        }
    }

    private func stepButton(_ icon: String, delta: Double) -> some View {
        Button {
            fontSize = min(max(fontSize + delta, ReaderSettings.fontSizeRange.lowerBound), ReaderSettings.fontSizeRange.upperBound)
        } label: {
            Image(systemName: icon)
                .scaledFont(size: 18, weight: .semibold)
                .foregroundColor(.brandDark)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.cardBackground))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(delta < 0 ? "Меньше" : "Больше")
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
