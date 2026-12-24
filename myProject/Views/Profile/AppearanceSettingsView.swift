import SwiftUI

/// Профиль → «Общее» → «Оформление» (и строка в Настройках): всё про внешний вид в одном месте —
/// стиль, тема, цвета и шрифты приложения, оформление книг и вид «Обзора»
struct AppearanceSettingsView: View {
    @AppStorage("app_theme") private var selectedTheme: String = "system"
    @AppStorage(AppMode.storageKey) private var mode = AppMode.learning
    @AppStorage(AppMode.learningOnlyKey) private var learningOnly = false
    @AppStorage(AppPalette.accentKey) private var storedAccent = ""
    @AppStorage(AppPalette.buttonKey) private var storedButton = ""
    @AppStorage(AppPalette.backgroundKey) private var storedBackground = ""
    @AppStorage(AppPalette.blackKey) private var isBlack = false
    @AppStorage(StylePalette.classicKey) private var classicPalette = ""
    @AppStorage(StylePalette.sketchKey) private var sketchPalette = ""
    @AppStorage(AppDesign.storageKey) private var design = AppDesign.classic.rawValue
    @AppStorage(OverviewLayout.storageKey) private var overviewLayout = OverviewLayout.standard
    @AppStorage(CatHouseView.enabledKey) private var showsCat = true
    @State private var pickedAccent: AppPalette.Accent?
    @State private var pickedButton: AppPalette.Accent?
    @State private var pickedBackground: AppPalette.Background?
    @State private var showBookAppearance = false
    /// После «Применить» шрифты приложение перестраивается — снова открыть «Шрифты»
    @State private var showFonts = false
    @State private var askReset = false

    /// Перестройка всего приложения — после неё снова открыть Настройки и этот экран
    private func markReturn() {
        SettingsReturn.isPending = true
        SettingsReturn.opensAppearance = true
    }

    var body: some View {
        LXForm {
            Group {
                designSection
                themeSection
                schemeSection
                // Ручные цвета — поправка поверх палитры
                paletteSection
                fontsSection
                // Без читалки («Только учу») оформлять книги негде
                if !learningOnly { booksSection }
                if mode == .learning { overviewSection }
            }
            .listRowBackground(Color.cardBackground)
        }
        .brandListBackground()
        .tint(Color.brandTint)
        .listRowSeparatorTint(AppDesign.isSketch ? NewStyle.outline.opacity(0.25) : Color.brandBorder)
        .navigationTitle("Оформление")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showFonts) { FontSettingsView() }
        .onAppear {
            if SettingsReturn.opensFonts {
                SettingsReturn.opensFonts = false
                showFonts = true
            }
        }
        .lxDialog(String(localized: "Сбросить цвета?"), isPresented: $askReset, titleVisibility: .visible) {
            Button("Сбросить", role: .destructive, action: resetColors)
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Палитра «\(AppDesign.isSketch ? "Скетча" : "Классики")» станет «Сейчас», ручные цвета уберутся. Тема и «Чёрный фон ночью» не меняются.")
        }
        .sheet(isPresented: $showBookAppearance) {
            ReaderAppearanceSheet()
                .presentationDetents([.medium, .large])
                .appThemedColorScheme()
        }
    }

    // MARK: Стиль

    /// Дизайн приложения: классический, «Скетч» или «Стекло»
    private var designSection: some View {
        Section {
            let designBinding = Binding(get: { design }, set: { markReturn(); SketchChrome.apply($0 == AppDesign.sketch.rawValue); design = $0 })
            if AppDesign.isSketch {
                SketchTabs(items: AppDesign.allCases, title: \.title,
                           selection: Binding(get: { AppDesign(rawValue: design) ?? .classic }, set: { designBinding.wrappedValue = $0.rawValue }))
            } else {
                Picker("Стиль приложения", selection: designBinding) {
                    ForEach(AppDesign.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
            }
            if AppDesign.isGlass { GlassDensityRow() }
        } header: {
            SettingsView.header(String(localized: "Стиль"))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("«Скетч» — контуры «от руки», цветные тени, пастельные цвета и другие шрифты; расположение экранов то же. Подключается к экранам по одному, остальные пока классические. После выбора приложение перерисуется. Данные не меняются, вернуться можно в любой момент.")
                Text("«Стекло» — полупрозрачные панели поверх книги, кнопки и экраны те же. Подключается к экранам по одному, остальные пока классические.")
            }
            .textSelection(.enabled)
        }
    }

    // MARK: Тема

    private var themeSection: some View {
        Section {
            themePicker
            Toggle(isOn: Binding(get: { isBlack }, set: { markReturn(); isBlack = $0 })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Чёрный фон ночью")
                    // Переключатель работает всегда, но виден только в тёмной теме — при светлой скажем об этом
                    if selectedTheme == "light" {
                        Text("Выбрана светлая тема: чёрный фон появится, когда включите тёмную или системную при тёмном режиме iPhone")
                            .scaledFont(size: 12)
                            .foregroundStyle(Color.brandMuted)
                    }
                }
            }
        } header: {
            SettingsView.header(String(localized: "Тема"))
        } footer: {
            Text("«Чёрный фон ночью» — в тёмной теме фон чисто чёрный: на экране iPhone это бережёт батарею.")
                .textSelection(.enabled)
        }
    }

    private struct ThemeOption: Hashable, Identifiable {
        let id: String
        let title: String
        static let all = [ThemeOption(id: "system", title: String(localized: "Системная")), ThemeOption(id: "light", title: String(localized: "Светлая")), ThemeOption(id: "dark", title: String(localized: "Тёмная"))]
    }

    private var themePicker: some View {
        Group {
            if AppDesign.isSketch {
                SketchTabs(items: ThemeOption.all, title: \.title,
                           selection: Binding(get: { ThemeOption.all.first { $0.id == selectedTheme } ?? ThemeOption.all[0] },
                                              set: { selectedTheme = $0.id }))
            } else {
                Picker("Тема оформления", selection: $selectedTheme) {
                    ForEach(ThemeOption.all) { Text($0.title).tag($0.id) }
                }
                .pickerStyle(.segmented)
            }
        }
    }

    // MARK: Палитра

    /// Выбор палитры включённого стиля: у «Классики» и «Скетча» он свой
    private var shownPalette: String { AppDesign.isSketch ? sketchPalette : classicPalette }

    /// Палитры стиля (день + ночь); «Сейчас» — прежние цвета с ручным выбором ниже
    private var schemeSection: some View {
        let isSketch = AppDesign.isSketch
        return Section {
            // Третья часть кружка: у «Скетча» — главная заливка (жёлтая сейчас), у «Классики» — акцент
            schemeRow(title: String(localized: "Сейчас"), day: AppPalette.background.bg.0, night: AppPalette.background.bg.1,
                      accent: isSketch ? 0xEBBF47 : AppPalette.accent.tint.0, id: "")
            ForEach(isSketch ? StylePalette.sketch : StylePalette.classic) { item in
                schemeRow(title: item.title, day: item.bg.0, night: item.bg.1,
                          accent: item.main?.0 ?? item.accent.0, id: item.id)
            }
            if !shownPalette.isEmpty || !storedAccent.isEmpty || !storedButton.isEmpty || !storedBackground.isEmpty {
                Button("Сбросить по умолчанию", role: .destructive) { askReset = true }
            }
        } header: {
            SettingsView.header(isSketch ? String(localized: "Палитра · Скетч") : String(localized: "Палитра · Классика"))
        } footer: {
            Text(isSketch
                 ? "Палитра меняет все цвета «Скетча» в светлой и тёмной теме: фон, карточки, текст, главную заливку вместо жёлтой и цветные тени. Кружок: дневной фон, ночной фон и главная заливка. У «Классики» палитра выбирается отдельно. Цвета ниже, если выбрать их вручную, меняют палитру поверх."
                 : "Палитра меняет все цвета — и в светлой теме, и в тёмной: фон, карточки, акцент и текст. Кружок: дневной фон, ночной фон и акцент. У «Скетча» палитра выбирается отдельно. Цвета ниже, если выбрать их вручную, меняют палитру поверх.")
                .textSelection(.enabled)
        }
    }

    private func schemeRow(title: String, day: UInt32, night: UInt32, accent: UInt32, id: String) -> some View {
        let isOn = shownPalette == id
        return Button {
            guard !isOn else { return }
            markReturn()
            if AppDesign.isSketch { sketchPalette = id } else { classicPalette = id }
            // Нижние вкладки и сегменты «Скетча» красятся через UIKit — перечитать цвета
            SketchChrome.apply(AppDesign.isSketch)
        } label: {
            HStack(spacing: 14) {
                // Три части: дневной фон, ночной фон, акцент
                HStack(spacing: 0) {
                    Self.color(day)
                    Self.color(night)
                    Self.color(accent)
                }
                .frame(width: 30, height: 30)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.brandBorder, lineWidth: 1))
                Text(title).foregroundStyle(Color.brandDark)
                Spacer()
                if isOn { Image(systemName: "checkmark").foregroundStyle(Color.brandTint) }
            }
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: Цвета приложения

    /// Палитра без ручного цвета — в кружках ничего не отмечено (цвет берётся из палитры)
    private var defaultAccent: AppPalette.Accent? { shownPalette.isEmpty ? .teal : nil }
    private var shownAccent: AppPalette.Accent? { pickedAccent ?? AppPalette.Accent(rawValue: storedAccent) ?? defaultAccent }
    /// Пока кнопки не выбирали отдельно, они идут за основным цветом
    private var shownButton: AppPalette.Accent? { pickedButton ?? AppPalette.Accent(rawValue: storedButton) ?? shownAccent }
    private var shownBackground: AppPalette.Background? {
        pickedBackground ?? AppPalette.Background(rawValue: storedBackground) ?? (shownPalette.isEmpty ? .paper : nil)
    }
    private var hasPaletteChanges: Bool {
        (pickedAccent.map { $0.rawValue != storedAccent } ?? false)
            || (pickedButton.map { $0.rawValue != storedButton } ?? false)
            || (pickedBackground.map { $0.rawValue != storedBackground } ?? false)
    }

    /// Ручные цвета: основной, кнопок и фон — поверх палитры. Применяются кнопкой — приложение перестраивается целиком
    @ViewBuilder
    private var paletteSection: some View {
        Section {
            swatchRow(String(localized: "Основной цвет"), selection: Binding(get: { shownAccent }, set: { pickedAccent = $0 }))
            swatchRow(String(localized: "Цвет кнопок"), selection: Binding(get: { shownButton }, set: { pickedButton = $0 }))
            backgroundRow
            if hasPaletteChanges {
                Button("Применить цвета") {
                    markReturn()
                    // Сохраняется только то, что выбрали: остальное по-прежнему берётся из палитры
                    if let pickedAccent { storedAccent = pickedAccent.rawValue }
                    if let pickedButton { storedButton = pickedButton.rawValue }
                    if let pickedBackground { storedBackground = pickedBackground.rawValue }
                    pickedAccent = nil; pickedButton = nil; pickedBackground = nil
                    SketchChrome.apply(AppDesign.isSketch)
                }
            }
            if !storedAccent.isEmpty || !storedButton.isEmpty || !storedBackground.isEmpty {
                Button("Вернуть цвета по умолчанию", role: .destructive) {
                    markReturn()
                    storedAccent = ""; storedButton = ""; storedBackground = ""
                    pickedAccent = nil; pickedButton = nil; pickedBackground = nil
                    SketchChrome.apply(AppDesign.isSketch)
                }
            }
        } header: {
            SettingsView.header(String(localized: "Цвета приложения"))
        } footer: {
            Text(shownPalette.isEmpty
                 ? "Кружки фона: слева — светлая тема, справа — тёмная. Основной цвет — вкладки, значки и подсветка; цвет кнопок — «Читать», «Слушать», «Войти» и другие. После «Применить» приложение перерисуется."
                 : "Выбрана палитра: здесь можно поменять её отдельные цвета. Не отмечено — цвет из палитры. Основной цвет — вкладки, значки и подсветка; цвет кнопок — «Читать», «Слушать», «Войти» и другие; фон — фон, карточки и линии. «Вернуть цвета по умолчанию» убирает ручные цвета, палитра остаётся.")
        }
    }

    /// «Сбросить по умолчанию»: палитра включённого стиля — «Сейчас», ручных цветов нет
    private func resetColors() {
        markReturn()
        if AppDesign.isSketch { sketchPalette = "" } else { classicPalette = "" }
        storedAccent = ""; storedButton = ""; storedBackground = ""
        pickedAccent = nil; pickedButton = nil; pickedBackground = nil
        SketchChrome.apply(AppDesign.isSketch)
    }

    private var backgroundRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Цвет фона")
            HStack(spacing: 14) {
                ForEach(AppPalette.Background.allCases) { item in
                    let isOn = shownBackground == item
                    Button { pickedBackground = item } label: {
                        VStack(spacing: 4) {
                            // Пополам: слева фон светлой темы, справа — тёмной
                            HStack(spacing: 0) {
                                Self.color(item.bg.0)
                                Self.color(item.bg.1)
                            }
                            .frame(width: 34, height: 34)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(isOn ? Color.brandTint : Color.brandBorder, lineWidth: isOn ? 3 : 1))
                            Text(item.title).scaledFont(size: 11).foregroundColor(isOn ? .brandDark : .brandMuted)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Фон: \(item.title)")
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
    }

    private static func color(_ hex: UInt32) -> Color {
        Color(UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1))
    }

    private func swatchRow(_ title: String, selection: Binding<AppPalette.Accent?>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
            HStack(spacing: 14) {
                ForEach(AppPalette.Accent.allCases) { item in
                    let isOn = selection.wrappedValue == item
                    Button { selection.wrappedValue = item } label: {
                        Circle()
                            .fill(Self.color(item.tint.0))
                            .frame(width: 34, height: 34)
                            .overlay(Circle().stroke(Color.brandDark, lineWidth: isOn ? 3 : 0).padding(-4))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: Шрифты

    /// Набор шрифтов текущего стиля — на отдельном экране с образцом
    private var fontsSection: some View {
        let current = DevFontSet.current(sketch: AppDesign.isSketch)
        return Section {
            Button { showFonts = true } label: {
                HStack {
                    Text("Шрифты").foregroundStyle(Color.brandDark)
                    Spacer()
                    Text(current?.title ?? String(localized: "Обычные")).foregroundStyle(Color.brandMuted).lineLimit(1)
                    Image(systemName: "chevron.right").scaledFont(size: 13, weight: .semibold).foregroundStyle(Color.brandMuted)
                }
            }
        } header: {
            SettingsView.header(String(localized: "Шрифты"))
        } footer: {
            Text("Заголовки и текст на экранах приложения, отдельно для «Классики» и «Скетча». Шрифт внутри книг — в разделе «Книги».")
                .textSelection(.enabled)
        }
    }

    // MARK: Книги и «Обзор»

    /// Та же шторка, что в читалке: настройки общие для всех книг
    private var booksSection: some View {
        Section {
            Button { showBookAppearance = true } label: {
                HStack {
                    Label {
                        Text("Шрифт, размер и страница").foregroundStyle(Color.brandDark)
                    } icon: {
                        Image(systemName: "textformat.size").foregroundStyle(Color.brandTint)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").scaledFont(size: 13, weight: .semibold).foregroundStyle(Color.brandMuted)
                }
            }
            if AppScope.hasCat {
                Toggle("Кот в домике", isOn: $showsCat)
            }
        } header: {
            SettingsView.header(String(localized: "Книги"))
        } footer: {
            Text("Тема книги, шрифт, размер, интервал, переносы, страницы или лента — то же, что кнопка «Оформление» в читалке. Общее для всех книг. Кот живёт в домике справа внизу в Библиотеке и читалке: дважды коснитесь домика — выйдет.")
                .textSelection(.enabled)
        }
    }

    private var overviewSection: some View {
        Section(header: SettingsView.header(String(localized: "Обзор"))) {
            NavigationLink {
                OverviewSettingsView()
            } label: {
                LabeledContent("Вид «Обзора»", value: overviewLayout == .standard ? "Стандартный" : "Настроен")
            }
        }
    }
}
