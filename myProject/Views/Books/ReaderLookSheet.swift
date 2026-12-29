import SwiftUI

/// «Вид» — как выглядит книга: цвет, яркость и размер; шрифт; страница. Каждая настройка здесь один раз.
/// Открывается из читалки (книга над окном видна и меняется сразу) и из «Профиль» → «Оформление» → «Внутри книг».
/// Макет — design/stream-reader-menu
struct ReaderLookSheet: View {
    /// Любая правка — читалка перестраивает страницу сразу
    var onChange: () -> Void = {}

    // Главное
    @AppStorage(ReaderSettings.themeKey) private var theme = ReaderTheme.app
    /// Последний выбор под «Как в приложении» (с телефоном / светлая / тёмная) — кнопка возвращает его после «Своей»
    @AppStorage("reader_theme_basic") private var basicTheme = ReaderTheme.app
    @AppStorage(ReaderSettings.nightBrightnessKey) private var nightBrightness = NightPalette.standard.brightness
    @AppStorage(ReaderSettings.nightWarmthKey) private var nightWarmth = NightPalette.standard.warmth
    @AppStorage(ReaderSettings.nightTextKey) private var nightText = NightPalette.standard.text
    @AppStorage(ReaderSettings.fontSizeKey) private var fontSize = ReaderSettings.defaultFontSize
    @AppStorage(ReaderSettings.spacingKey) private var spacing = ReaderSpacing.normal
    @AppStorage(ReaderSettings.lineHeightKey) private var lineHeight = ReaderSpacing.normal.lineHeight
    // Шрифт
    @AppStorage(ReaderSettings.fontKey) private var category = ReaderFont.serif
    @AppStorage(ReaderSettings.serifFamilyKey) private var serifFamily = ""
    @AppStorage(ReaderSettings.sansFamilyKey) private var sansFamily = ""
    @AppStorage(ReaderSettings.monoFamilyKey) private var monoFamily = ReaderFontCatalog.defaultMono
    @AppStorage(ReaderSettings.fontWeightKey) private var weight = ReaderFontCatalog.regularWeight
    @AppStorage(ReaderSettings.overridesBookFontKey) private var overridesBookFont = false
    // Страница
    @AppStorage(ReaderSettings.layoutKey) private var layout = ReaderLayout.pages
    @AppStorage(ReaderSettings.paragraphIndentKey) private var indentEm = 0.0
    @AppStorage(ReaderSettings.letterSpacingKey) private var letterSpacing = 0.0
    @AppStorage(ReaderSettings.justifyKey) private var justified = false
    @AppStorage(ReaderSettings.hyphenationKey) private var hyphenation = false
    @AppStorage(ReaderSettings.pageTurnKey) private var pageTurn = ReaderPageTurn.slide
    @AppStorage(ReaderSettings.marginTopKey) private var marginTop = Double(ReaderPageSetup.defaultTop)
    @AppStorage(ReaderSettings.marginBottomKey) private var marginBottom = Double(ReaderPageSetup.defaultBottom)
    @AppStorage(ReaderSettings.marginLeftKey) private var marginLeft = Double(ReaderPageSetup.defaultSide)
    @AppStorage(ReaderSettings.marginRightKey) private var marginRight = Double(ReaderPageSetup.defaultSide)
    @AppStorage(ReaderSettings.showsChapterTitleKey) private var showsChapterTitle = true
    @AppStorage(ReaderSettings.showsPageNumberKey) private var showsPageNumber = true
    @AppStorage(ReaderSettings.pageNumberStyleKey) private var numberStyle = ReaderPageNumberStyle.pages
    @AppStorage(ReaderSettings.showsClockKey) private var showsClock = false
    @AppStorage(ReaderSettings.showsBatteryKey) private var showsBattery = false
    // Слова (не в Stream)
    @AppStorage(AppMode.storageKey) private var mode = AppMode.learning
    @AppStorage(AppMode.tapTranslationKey) private var tapTranslation = true
    @AppStorage(ReaderSettings.phonicsKey) private var phonicsMode = "off"
    @AppStorage(ReaderSettings.phonicsRulesKey) private var phonicsRules = ""
    @AppStorage(ReaderSettings.wordStatusKey) private var wordStatus = false

    @State private var tab = Tab.main
    @State private var savedThemes = SavedReaderThemes.load()
    /// Свои шрифты — в меню шрифтов первым блоком
    @State private var userFamilies = UserFontStore.families()

    /// Сразу 70% экрана, тянется во весь, ниже не сворачивается (решение пользователя 2026-12-29).
    /// До этой высоты книга над окном видна и листается
    static let browseDetent = PresentationDetent.fraction(0.7)

    enum Tab: String, CaseIterable, Identifiable {
        case main, font, page, words

        var id: String { rawValue }

        var title: String {
            switch self {
            case .main: String(localized: "Главное")
            case .font: String(localized: "Шрифт")
            case .page: String(localized: "Страница")
            case .words: String(localized: "Слова")
            }
        }
    }

    /// «Слова» — только если там что-то есть: карточка слова, правила чтения или статусы слов
    private var tabs: [Tab] {
        let showsWords = AppScope.hasWordCard || mode == .learning || !AppMode.isReaderOnly
        return Tab.allCases.filter { $0 != .words || showsWords }
    }

    private var night: Binding<NightPalette> {
        Binding(get: { NightPalette(brightness: nightBrightness, warmth: nightWarmth, text: nightText) }, set: { new in
            nightBrightness = new.brightness
            nightWarmth = new.warmth
            nightText = new.text
            // Сепия или серая из старых версий: тронули «Свою» — она и включается
            if isCustomTheme { theme = .nightCustom }
        })
    }

    private var style: ReaderStyle {
        ReaderStyle(theme: theme, fontSize: fontSize, font: category, spacing: spacing, night: night.wrappedValue)
    }

    private var scheme: ColorScheme { style.colorScheme ?? AppTheme.colorScheme }

    /// Всё, что меняет вид книги: читалка перестраивается сразу, не дожидаясь закрытия окна
    private var changeKey: String {
        [theme.rawValue, "\(nightBrightness)", "\(nightWarmth)", "\(nightText)", "\(fontSize)", "\(lineHeight)",
         category.rawValue, serifFamily, sansFamily, monoFamily, "\(weight)", "\(overridesBookFont)",
         "\(indentEm)", "\(letterSpacing)", "\(justified)", "\(hyphenation)", pageTurn.rawValue,
         "\(marginTop)", "\(marginBottom)", "\(marginLeft)", "\(marginRight)",
         "\(showsChapterTitle)", "\(showsPageNumber)", numberStyle.rawValue, "\(showsClock)", "\(showsBattery)",
         "\(tapTranslation)", phonicsMode, phonicsRules, "\(wordStatus)"].joined(separator: "|")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                SettingsSegments(options: tabs.map { ($0, $0.title) }, selection: $tab)
                    .padding(.horizontal, SettingsStyle.inset)
                    .padding(.top, 24)
                    .padding(.bottom, 4)
                    .frame(maxWidth: PadLayout.columnWidth)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        switch tab {
                        case .main: mainTab
                        case .font: fontTab
                        case .page: pageTab
                        case .words: wordsTab
                        }
                    }
                    .padding(.horizontal, SettingsStyle.inset)
                    .padding(.bottom, 28)
                    .frame(maxWidth: PadLayout.columnWidth)
                    .frame(maxWidth: .infinity)
                }
                // Другая вкладка открывается с начала
                .id(tab)
            }
            .background(style.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
        .tint(AppDesign.isSketch ? .brandDark : .brandTint)
        // Фон окна — цвет страницы книги: окно перекрашивается вместе с ней
        .presentationBackground(style.background)
        // Окно светлое или тёмное, как выбранная тема книги, и меняется сразу: схема окна, заданная при открытии
        // (preferredColorScheme читалки), к уже открытому окну не доходит
        .environment(\.colorScheme, scheme)
        .presentationDetents([Self.browseDetent, .large])
        .presentationContentInteraction(.scrolls)
        .presentationDragIndicator(.visible)
        .onAppear {
            ReaderSettings.migrateGeorgia()
            ReaderSettings.migrateLineHeight()
        }
        .onChange(of: changeKey) { _, _ in onChange() }
        .onChange(of: theme) { _, new in if [.app, .paper, .night].contains(new) { basicTheme = new } }
    }

    // MARK: - Главное

    /// «Как в приложении» (с телефоном / светлая / тёмная) или «Своя»; сепия и серая из старых версий — тоже «Своя»
    private var isCustomTheme: Bool { ![.app, .paper, .night].contains(theme) }

    @ViewBuilder
    private var mainTab: some View {
        title(String(localized: "Цвет"))
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                themeChip(String(localized: "Как в приложении"), preview: isCustomTheme ? basicTheme : theme, selected: !isCustomTheme) {
                    if isCustomTheme { theme = basicTheme }
                }
                themeChip(String(localized: "Своя"), preview: theme == .nightCustom || !isCustomTheme ? .nightCustom : theme, selected: isCustomTheme) {
                    theme = .nightCustom
                }
            }
            if isCustomTheme {
                ReaderThemeChips(palette: night, saved: $savedThemes)
                SettingsGroup {
                    link(String(localized: "Настроить свои цвета")) {
                        ReaderOwnColorsView(palette: night, saved: $savedThemes, titleColor: style.text)
                            .modifier(inner(String(localized: "Свои цвета")))
                    }
                }
            } else {
                SettingsSegments(options: [(.app, String(localized: "Как в приложении")), (.paper, String(localized: "Светлая")),
                                           (.night, String(localized: "Тёмная"))], selection: $theme)
            }
        }
        title(String(localized: "Яркость"))
        BrightnessSlider()
        title(String(localized: "Текст"))
        SettingsGroup {
            SettingsStepper(title: String(localized: "Размер"), value: "\(Int(fontSize))",
                            canDecrease: fontSize > ReaderSettings.fontSizeRange.lowerBound,
                            canIncrease: fontSize < ReaderSettings.fontSizeRange.upperBound) { fontSize += Double($0) }
            number(String(localized: "Между строками"), value: lineHeightValue, range: ReaderSettings.lineHeightRange, step: 0.1)
        }
        reset(String(localized: "Сбросить цвет и размер")) {
            theme = .app
            fontSize = ReaderSettings.defaultFontSize
            lineHeightValue.wrappedValue = ReaderSpacing.normal.lineHeight
        }
    }

    /// Интервал числом; рядом хранится и прежний «Плотно / Обычно / Свободно» — его читают старые версии
    private var lineHeightValue: Binding<Double> {
        Binding(get: { lineHeight }, set: { value in
            lineHeight = value
            if let matching = ReaderSpacing.matching(value) { spacing = matching }
        })
    }

    /// Плашка в цветах темы; выбранная обведена
    private func themeChip(_ title: String, preview item: ReaderTheme, selected: Bool, action: @escaping () -> Void) -> some View {
        let preview = ReaderStyle(theme: item, fontSize: 17, font: category, spacing: spacing, night: night.wrappedValue)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            Haptics.tap()
            action()
        } label: {
            Text(title)
                .scaledFont(size: 16, weight: selected ? .semibold : .medium)
                .foregroundStyle(preview.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(preview.background, in: shape)
                .overlay(shape.stroke(selected ? Color.brandTint : Color.brandBorder, lineWidth: selected ? 2.5 : 1))
        }
        .buttonStyle(.sheet)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - Шрифт

    private var isSerif: Bool { category != .sans }
    private var family: Binding<String> { isSerif ? $serifFamily : $sansFamily }

    @ViewBuilder
    private var fontTab: some View {
        VStack(spacing: 14) {
            SettingsSegments(options: ReaderFont.categories.map { ($0, $0.title) }, selection: $category)
                .padding(.top, 10)
            SettingsGroup {
                fontRow(String(localized: "Шрифт"), selection: family, own: userFamilies.map(\.name),
                        families: ReaderFontCatalog.available(isSerif ? ReaderFontCatalog.serif : ReaderFontCatalog.sans),
                        name: { ReaderFontCatalog.title($0, serif: isSerif) },
                        font: Font(ReaderFontCatalog.font(family: family.wrappedValue, serif: isSerif,
                                                          weight: ReaderFontCatalog.regularWeight, size: 16) as CTFont))
                SettingsStepper(title: String(localized: "Насыщенность"), value: "\(weight)",
                                canDecrease: weight > ReaderFontCatalog.weightRange.lowerBound,
                                canIncrease: weight < ReaderFontCatalog.weightRange.upperBound) { weight += $0 * 100 }
                fontRow(String(localized: "Для писем и записок"), selection: $monoFamily,
                        own: userFamilies.filter(\.isMonospaced).map(\.name),
                        families: ReaderFontCatalog.available(ReaderFontCatalog.mono),
                        name: { ReaderFontCatalog.monoTitle($0) }, font: monoPreview)
            }
            if !ReaderFontCatalog.hasCyrillic(family.wrappedValue) {
                Label("В выбранном шрифте нет русских букв — в русских книгах их покажет системный шрифт.",
                      systemImage: "exclamationmark.triangle")
                    .scaledFont(size: 14)
                    .foregroundStyle(style.text.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
            }
        }
        SettingsGroup {
            SettingsToggle(label: SettingsLabel(title: String(localized: "Переопределить шрифт книги")), isOn: $overridesBookFont)
        }
        .padding(.top, 14)
        note(overridesBookFont
             ? String(localized: "Все книги — шрифтом, выбранным выше.")
             : String(localized: "Если издатель вложил в книгу свой шрифт, она идёт им. Остальные книги — шрифтом, выбранным выше."))
        SettingsGroup {
            link(String(localized: "Свои шрифты"), value: userFamilies.isEmpty ? nil : "\(userFamilies.count)") {
                UserFontsView(families: $userFamilies)
                    .modifier(inner(String(localized: "Свои шрифты")))
            }
        }
        .padding(.top, 14)
        reset(String(localized: "Сбросить шрифт")) {
            category = .serif
            serifFamily = ""
            sansFamily = ""
            monoFamily = ReaderFontCatalog.defaultMono
            weight = ReaderFontCatalog.regularWeight
            overridesBookFont = false
        }
    }

    private var monoPreview: Font {
        let font = monoFamily.isEmpty ? UIFont.monospacedSystemFont(ofSize: 16, weight: .regular)
            : UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: monoFamily]), size: 16)
        return Font(font as CTFont)
    }

    /// Выбор шрифта из меню: свои — первым блоком, название выбранного показано им самим
    private func fontRow(_ title: String, selection: Binding<String>, own: [String], families: [String],
                         name: @escaping (String) -> String, font: Font) -> some View {
        menuRow(title, value: name(selection.wrappedValue), font: font) {
            if !own.isEmpty {
                Section(String(localized: "Свои шрифты")) {
                    LXMenuPicker(title: title, selection: selection, options: own) { Text($0) }
                }
            }
            Section {
                LXMenuPicker(title: title, selection: selection, options: families) { Text(name($0)) }
            }
        }
    }

    // MARK: - Страница

    @ViewBuilder
    private var pageTab: some View {
        title(String(localized: "Абзац"))
        SettingsGroup {
            number(String(localized: "Отступ первой строки"), value: $indentEm, range: ReaderSettings.paragraphIndentRange, step: 0.2)
            number(String(localized: "Между буквами"), value: $letterSpacing, range: ReaderSettings.letterSpacingRange, step: 0.5, signed: true)
            SettingsToggle(label: SettingsLabel(title: String(localized: "По ширине страницы")), isOn: $justified)
            SettingsToggle(label: SettingsLabel(title: String(localized: "Перенос слов")), isOn: $hyphenation)
        }
        title(String(localized: "В режиме страниц"))
        SettingsGroup {
            menuRow(String(localized: "Листание"), value: pageTurn.title) {
                LXMenuPicker(title: String(localized: "Листание"), selection: $pageTurn, options: ReaderPageTurn.allCases) { Text($0.title) }
            }
            margin(String(localized: "Поле сверху"), value: $marginTop, range: ReaderPageSetup.topRange)
            margin(String(localized: "Поле снизу"), value: $marginBottom, range: ReaderPageSetup.bottomRange)
            margin(String(localized: "Поле слева"), value: $marginLeft, range: ReaderPageSetup.sideRange)
            margin(String(localized: "Поле справа"), value: $marginRight, range: ReaderPageSetup.sideRange)
        }
        title(String(localized: "Заголовок и нижняя строка"))
        SettingsGroup {
            SettingsToggle(label: SettingsLabel(title: String(localized: "Название главы вверху")), isOn: $showsChapterTitle)
            SettingsToggle(label: SettingsLabel(title: String(localized: "Номер страницы")), isOn: $showsPageNumber)
            if showsPageNumber {
                menuRow(String(localized: "Вид номера"), value: numberStyle.title) {
                    LXMenuPicker(title: String(localized: "Вид номера"), selection: $numberStyle, options: ReaderPageNumberStyle.allCases) { Text($0.title) }
                }
            }
            SettingsToggle(label: SettingsLabel(title: String(localized: "Время")), isOn: $showsClock)
            SettingsToggle(label: SettingsLabel(title: String(localized: "Заряд батареи")), isOn: $showsBattery)
        }
        if layout == .scroll {
            note(String(localized: "Сейчас включена прокрутка: номер страницы, время и заряд появятся в режиме страниц."))
        }
        reset(String(localized: "Сбросить страницу")) {
            indentEm = 0
            letterSpacing = 0
            justified = false
            hyphenation = false
            pageTurn = .slide
            marginTop = Double(ReaderPageSetup.defaultTop)
            marginBottom = Double(ReaderPageSetup.defaultBottom)
            marginLeft = Double(ReaderPageSetup.defaultSide)
            marginRight = Double(ReaderPageSetup.defaultSide)
            showsChapterTitle = true
            showsPageNumber = true
            numberStyle = .pages
            showsClock = false
            showsBattery = false
        }
    }

    private func margin(_ title: String, value: Binding<Double>, range: ClosedRange<CGFloat>) -> some View {
        number(title, value: value, range: Double(range.lowerBound)...Double(range.upperBound), step: 4, digits: 0)
    }

    // MARK: - Слова (не в Stream)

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

    @ViewBuilder
    private var wordsTab: some View {
        // Stream: карточки слова нет — нечего и включать (AppScope)
        if AppScope.hasWordCard {
            title(String(localized: "Слова"))
            SettingsGroup {
                SettingsToggle(label: SettingsLabel(title: String(localized: "Перевод по нажатию")), isOn: $tapTranslation)
            }
            note(tapTranslation
                 ? String(localized: "Нажмите на слово в тексте — откроется карточка с переводом и кнопкой «В словарь».")
                 : String(localized: "Выключено: нажатие на слово ничего не открывает. Слова можно выделить долгим нажатием."))
        }
        // «Читаем и учим»: подсветка доступна и в режиме «Чтение»; нет её только в «Только читалке»
        if mode == .learning || !AppMode.isReaderOnly {
            title(String(localized: "Правила чтения"))
            SettingsGroup {
                SettingsToggle(label: SettingsLabel(title: String(localized: "Подсветка правил")), isOn: phonicsOn)
            }
            if phonicsMode == "off" {
                note(String(localized: "Подсветка сочетаний букв, которые читаются по особым правилам. Нажмите на слово — карточка покажет, как его читать."))
            } else {
                PhonicsLegend(selection: phonicsSelection)
                    .padding(.top, 12)
            }
        }
        // Статусы слов нужны, пока есть словарь: в «Только читалке» его нет
        if !AppMode.isReaderOnly {
            title(String(localized: "Статусы слов"))
            SettingsGroup {
                SettingsToggle(label: SettingsLabel(title: String(localized: "Окрасить слова из словаря")), isOn: $wordStatus)
            }
            let palette = ReaderStyle.current().phonicsPalette(isDark: scheme == .dark)
            HStack(spacing: 18) {
                Label { Text("учу") } icon: { statusSwatch(palette.sketchLearningFill, fallback: palette.learning) }
                Label { Text("выучено") } icon: { statusSwatch(palette.sketchLearnedFill, fallback: palette.learned) }
            }
            .scaledFont(size: 14)
            .foregroundStyle(style.text)
            .padding(.horizontal, 8)
            .padding(.top, 10)
            note(String(localized: "Слова, которые вы добавили в словарь, в тексте окрашены: «учу» — пока не выучено, «выучено» — когда слово повторяется уверенно. Незнакомые слова не красятся."))
        }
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

    // MARK: - Строки

    /// Подпись над группой — цветом текста книги: он точно виден на цвете её страницы
    private func title(_ text: String) -> some View {
        Text(text)
            .scaledFont(size: 14, weight: .semibold)
            .foregroundStyle(style.text.opacity(0.7))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.top, 18)
            .padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }

    private func note(_ text: String) -> some View {
        Text(text.bindingShortWords)
            .scaledFont(size: 14)
            .foregroundStyle(style.text.opacity(0.7))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.top, 9)
    }

    private func reset(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Text(title)
                .scaledFont(size: 16, weight: .medium)
                .foregroundStyle(AppDesign.isSketch ? style.text : Color.brandTint)
                .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.sheet)
        .padding(.top, 10)
    }

    /// Число с кнопками «−» «+» шагом step; signed — «+0,5» со знаком
    private func number(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double,
                        digits: Int = 1, signed: Bool = false) -> some View {
        let current = value.wrappedValue
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(digits)).locale(AppLanguage.displayLocale)
        return SettingsStepper(title: title,
                               value: signed ? current.formatted(format.sign(strategy: .always(includingZero: false))) : current.formatted(format),
                               canDecrease: current > range.lowerBound + step / 100,
                               canIncrease: current < range.upperBound - step / 100) { direction in
            // Округление до сотых: шаг 0,1 не набегает в 1,4000000001
            let next = ((current + Double(direction) * step) * 100).rounded() / 100
            value.wrappedValue = min(max(next, range.lowerBound), range.upperBound)
        }
    }

    /// Строка с выбором из меню; значение — своим шрифтом, если он задан
    private func menuRow<Choices: View>(_ title: String, value: String, font: Font? = nil,
                                        @ViewBuilder choices: () -> Choices) -> some View {
        LXMenu(content: choices) {
            HStack(spacing: 8) {
                Text(title)
                    .scaledFont(size: 16)
                    .foregroundStyle(Color.brandDark)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Group {
                    if let font { Text(value).font(font) } else { Text(value).scaledFont(size: 16) }
                }
                .foregroundStyle(Color.brandMuted)
                .lineLimit(1)
                SettingsArrow(isMenu: true)
            }
            .settingsRowPadding()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityAddTraits(.isButton)
    }

    /// Строка, которая открывает экран внутри окна
    private func link<Destination: View>(_ title: String, value: String? = nil, @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            SettingsRow(label: SettingsLabel(title: title, value: value)) { SettingsArrow() }
        }
        .buttonStyle(.plain)
    }

    /// Внутренний экран: тот же фон и те же цвета, что у окна
    private func inner(_ title: String) -> ReaderLookInnerScreen {
        ReaderLookInnerScreen(title: title, background: style.background, scheme: scheme)
    }
}

private struct ReaderLookInnerScreen: ViewModifier {
    let title: String
    let background: Color
    let scheme: ColorScheme

    func body(content: Content) -> some View {
        content
            .background(background.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(scheme, for: .navigationBar)
    }
}
