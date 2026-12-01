import SwiftUI

/// Профиль → «Общее» → «Оформление» (и строка в Настройках): всё про внешний вид в одном месте —
/// стиль, тема, цвета приложения, оформление книг и вид «Обзора»
struct AppearanceSettingsView: View {
    @AppStorage("app_theme") private var selectedTheme: String = "system"
    @AppStorage(AppMode.storageKey) private var mode = AppMode.learning
    @AppStorage(AppMode.learningOnlyKey) private var learningOnly = false
    @AppStorage(AppPalette.accentKey) private var storedAccent = ""
    @AppStorage(AppPalette.buttonKey) private var storedButton = ""
    @AppStorage(AppPalette.backgroundKey) private var storedBackground = ""
    @AppStorage(AppPalette.blackKey) private var isBlack = false
    @AppStorage(AppDesign.storageKey) private var design = AppDesign.classic.rawValue
    @AppStorage(OverviewLayout.storageKey) private var overviewLayout = OverviewLayout.standard
    @State private var pickedAccent: AppPalette.Accent?
    @State private var pickedButton: AppPalette.Accent?
    @State private var pickedBackground: AppPalette.Background?
    @State private var showBookAppearance = false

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
                paletteSection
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
        .sheet(isPresented: $showBookAppearance) {
            ReaderAppearanceSheet()
                .presentationDetents([.medium, .large])
                .appThemedColorScheme()
        }
    }

    // MARK: Стиль

    /// Дизайн приложения: классический или «Скетч»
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
        } header: {
            SettingsView.header("Стиль")
        } footer: {
            Text("«Скетч» — контуры «от руки», цветные тени, пастельные цвета и другие шрифты; расположение экранов то же. Подключается к экранам по одному, остальные пока классические. После выбора приложение перерисуется. Данные не меняются, вернуться можно в любой момент.")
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
            SettingsView.header("Тема")
        } footer: {
            Text("«Чёрный фон ночью» — в тёмной теме фон чисто чёрный: на экране iPhone это бережёт батарею.")
                .textSelection(.enabled)
        }
    }

    private struct ThemeOption: Hashable, Identifiable {
        let id: String
        let title: String
        static let all = [ThemeOption(id: "system", title: "Системная"), ThemeOption(id: "light", title: "Светлая"), ThemeOption(id: "dark", title: "Тёмная")]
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

    // MARK: Цвета приложения

    private var shownAccent: AppPalette.Accent { pickedAccent ?? AppPalette.accent }
    private var shownButton: AppPalette.Accent { pickedButton ?? (storedButton.isEmpty ? shownAccent : AppPalette.button) }
    private var shownBackground: AppPalette.Background { pickedBackground ?? AppPalette.background }
    private var hasPaletteChanges: Bool {
        shownAccent != AppPalette.accent || shownButton != (storedButton.isEmpty ? AppPalette.accent : AppPalette.button) || shownBackground != AppPalette.background
    }

    /// Готовые цвета: основной, кнопок и фон. Применяются кнопкой — приложение перестраивается целиком
    @ViewBuilder
    private var paletteSection: some View {
        Section {
            // Пока кнопки не выбирали отдельно, они идут за основным цветом
            swatchRow("Основной цвет", selection: Binding(get: { shownAccent }, set: { pickedAccent = $0 }))
            swatchRow("Цвет кнопок", selection: Binding(get: { shownButton }, set: { pickedButton = $0 }))
            backgroundRow
            if hasPaletteChanges {
                Button("Применить цвета") {
                    markReturn()
                    storedAccent = shownAccent.rawValue
                    if pickedButton != nil { storedButton = shownButton.rawValue }
                    storedBackground = shownBackground.rawValue
                    pickedAccent = nil; pickedButton = nil; pickedBackground = nil
                }
            }
            if !storedAccent.isEmpty || !storedButton.isEmpty || !storedBackground.isEmpty {
                Button("Вернуть цвета по умолчанию", role: .destructive) {
                    markReturn()
                    storedAccent = ""; storedButton = ""; storedBackground = ""
                    pickedAccent = nil; pickedButton = nil; pickedBackground = nil
                }
            }
        } header: {
            SettingsView.header("Цвета приложения")
        } footer: {
            Text("Кружки фона: слева — светлая тема, справа — тёмная. Основной цвет — вкладки, значки и подсветка; цвет кнопок — «Читать», «Слушать», «Войти» и другие. После «Применить» приложение перерисуется.")
        }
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

    private func swatchRow(_ title: String, selection: Binding<AppPalette.Accent>) -> some View {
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
        } header: {
            SettingsView.header("Книги")
        } footer: {
            Text("Тема книги, шрифт, размер, интервал, переносы, страницы или лента — то же, что кнопка «Оформление» в читалке. Общее для всех книг.")
                .textSelection(.enabled)
        }
    }

    private var overviewSection: some View {
        Section(header: SettingsView.header("Обзор")) {
            NavigationLink {
                OverviewSettingsView()
            } label: {
                LabeledContent("Вид «Обзора»", value: overviewLayout == .standard ? "Стандартный" : "Настроен")
            }
        }
    }
}
