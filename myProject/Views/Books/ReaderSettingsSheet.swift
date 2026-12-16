import SwiftUI

/// Настройки чтения из шестерёнки внизу читалки: вкладки значками, под ними — настройки выбранной.
/// Пока одна вкладка — «Шрифт» (в ней же свои шрифты — UserFontsView); остальные добавляются в Tab
struct ReaderSettingsSheet: View {
    /// Любая правка — читалка перестраивает страницу сразу
    var onChange: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ReaderSettings.overridesBookFontKey) private var overridesBookFont = false
    @AppStorage(ReaderSettings.fontSizeKey) private var fontSize = ReaderSettings.defaultFontSize
    @AppStorage(ReaderSettings.fontWeightKey) private var weight = ReaderFontCatalog.regularWeight
    @AppStorage(ReaderSettings.fontKey) private var category = ReaderFont.serif
    @AppStorage(ReaderSettings.serifFamilyKey) private var serifFamily = ""
    @AppStorage(ReaderSettings.sansFamilyKey) private var sansFamily = ""
    @AppStorage(ReaderSettings.monoFamilyKey) private var monoFamily = ReaderFontCatalog.defaultMono

    enum Tab: String, CaseIterable, Identifiable {
        case font

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .font: "textformat"
            }
        }

        var title: String {
            switch self {
            case .font: String(localized: "Шрифт")
            }
        }
    }

    @State private var tab = Tab.font
    /// Свои шрифты (Управление шрифтами) — в меню шрифтов первым блоком
    @State private var userFamilies = UserFontStore.families()

    private var changeKey: String {
        ["\(overridesBookFont)", "\(fontSize)", "\(weight)", category.rawValue, serifFamily, sansFamily, monoFamily]
            .joined(separator: "|")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                tabBar
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        switch tab {
                        case .font: fontTab
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 30)
                }
            }
            .padding(.top, 14)
            .background(Color.brandBackground.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
        // «Назад» с экрана своих шрифтов — в цвет приложения, а не системный синий
        .tint(.brandTint)
        .onAppear { ReaderSettings.migrateGeorgia() }
        .onChange(of: changeKey) { _, _ in onChange() }
    }

    // MARK: - Шапка и вкладки

    private var header: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .scaledFont(size: 20, weight: .semibold)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Закрыть")
            Spacer()
            Text(tab.title)
                .scaledFont(size: 17, weight: .semibold)
            Spacer()
            Menu {
                Button("Сбросить шрифт", role: .destructive, action: resetFont)
            } label: {
                Image(systemName: "ellipsis")
                    .rotationEffect(.degrees(90))
                    .scaledFont(size: 18, weight: .semibold)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Ещё")
        }
        .foregroundColor(.brandDark)
        .padding(.horizontal, 10)
    }

    private var tabBar: some View {
        HStack(spacing: 6) {
            ForEach(Tab.allCases) { item in
                Button { tab = item } label: {
                    Image(systemName: item.icon)
                        .scaledFont(size: 20, weight: .medium)
                        .frame(width: 52, height: 40)
                        .background(RoundedRectangle(cornerRadius: 10).fill(tab == item ? Color.brandFill : .clear))
                }
                .buttonStyle(.plain)
                .foregroundColor(.brandDark)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    // MARK: - Вкладка «Шрифт»

    @ViewBuilder
    private var fontTab: some View {
        card {
            Toggle("Переопределить шрифт книги", isOn: $overridesBookFont)
                .scaledFont(size: 16)
                .tint(Color.brandTint)
                .padding(.vertical, 12)
        }
        note(overridesBookFont
             ? String(localized: "Все книги — шрифтом, выбранным ниже.")
             : String(localized: "Книга, в которую издатель вложил свой шрифт, идёт им. Остальные — шрифтом, выбранным ниже."))

        sectionTitle(String(localized: "Размер шрифта"))
        card {
            stepperRow(String(localized: "Размер шрифта"), value: Int(fontSize),
                       canDecrease: fontSize > ReaderSettings.fontSizeRange.lowerBound,
                       canIncrease: fontSize < ReaderSettings.fontSizeRange.upperBound) { fontSize += Double($0) }
        }

        sectionTitle(String(localized: "Насыщенность шрифта"))
        card {
            stepperRow(String(localized: "Насыщенность шрифта"), value: weight,
                       canDecrease: weight > ReaderFontCatalog.weightRange.lowerBound,
                       canIncrease: weight < ReaderFontCatalog.weightRange.upperBound) { weight += $0 * 100 }
        }
        note(String(localized: "400 — обычный, 700 — жирный. Если в шрифте нет нужного начертания, берётся ближайшее."))

        sectionTitle(String(localized: "Предпочитаемый шрифт"))
        card {
            pickerRow(String(localized: "Категория шрифта"), value: category.title, valueFont: nil) {
                Picker(String(localized: "Категория шрифта"), selection: $category) {
                    ForEach(ReaderFont.categories) { Text($0.title).tag($0) }
                }
            }
            Divider()
            fontRow(String(localized: "Шрифт с засечками"), selection: $serifFamily, families: ReaderFontCatalog.serif,
                    own: userFamilies.map(\.name), serif: true)
            Divider()
            fontRow(String(localized: "Шрифт без засечек"), selection: $sansFamily, families: ReaderFontCatalog.sans,
                    own: userFamilies.map(\.name), serif: false)
            Divider()
            pickerRow(String(localized: "Моноширинный шрифт"), value: ReaderFontCatalog.monoTitle(monoFamily),
                      valueFont: monoPreview(monoFamily)) {
                Picker(String(localized: "Моноширинный шрифт"), selection: $monoFamily) {
                    let own = userFamilies.filter(\.isMonospaced).map(\.name)
                    if !own.isEmpty {
                        Section(String(localized: "Свои шрифты")) {
                            ForEach(own, id: \.self) { Text($0).tag($0) }
                        }
                    }
                    Section {
                        ForEach(ReaderFontCatalog.available(ReaderFontCatalog.mono), id: \.self) {
                            Text(ReaderFontCatalog.monoTitle($0)).tag($0)
                        }
                    }
                }
            }
        }
        note(String(localized: "Моноширинный шрифт — для писем, записок и адресов в книгах."))
        if !ReaderFontCatalog.hasCyrillic(category == .sans ? sansFamily : serifFamily) {
            Label("В выбранном шрифте нет русских букв — в русских книгах их покажет системный шрифт.",
                  systemImage: "exclamationmark.triangle")
                .scaledFont(size: 13)
                .foregroundColor(.brandMuted)
                .padding(.horizontal, 4)
        }

        sectionTitle(String(localized: "Свои шрифты"))
        card {
            NavigationLink {
                UserFontsView(families: $userFamilies)
            } label: {
                HStack {
                    Text("Управление шрифтами")
                        .scaledFont(size: 16)
                    Spacer()
                    if !userFamilies.isEmpty {
                        Text("\(userFamilies.count)")
                            .scaledFont(size: 16)
                            .foregroundColor(.brandMuted)
                    }
                    Image(systemName: "chevron.right")
                        .scaledFont(size: 14, weight: .semibold)
                        .foregroundColor(.brandMuted)
                }
                .foregroundColor(.brandDark)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func fontRow(_ title: String, selection: Binding<String>, families: [String], own: [String], serif: Bool) -> some View {
        pickerRow(title, value: ReaderFontCatalog.title(selection.wrappedValue, serif: serif),
                  valueFont: Font(ReaderFontCatalog.font(family: selection.wrappedValue, serif: serif,
                                                         weight: ReaderFontCatalog.regularWeight, size: 16) as CTFont)) {
            Picker(title, selection: selection) {
                if !own.isEmpty {
                    Section(String(localized: "Свои шрифты")) {
                        ForEach(own, id: \.self) { Text($0).tag($0) }
                    }
                }
                Section {
                    ForEach(ReaderFontCatalog.available(families), id: \.self) {
                        Text(ReaderFontCatalog.title($0, serif: serif)).tag($0)
                    }
                }
            }
        }
    }

    private func monoPreview(_ family: String) -> Font {
        let font = family.isEmpty ? UIFont.monospacedSystemFont(ofSize: 16, weight: .regular)
            : UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: family]), size: 16)
        return Font(font as CTFont)
    }

    private func resetFont() {
        overridesBookFont = false
        fontSize = ReaderSettings.defaultFontSize
        weight = ReaderFontCatalog.regularWeight
        category = .serif
        serifFamily = ""
        sansFamily = ""
        monoFamily = ReaderFontCatalog.defaultMono
    }

    // MARK: - Строки и карточки

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .padding(.horizontal, 16)
            .background(RoundedRectangle(cornerRadius: 18).fill(Color.brandFill))
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .scaledFont(size: 14, weight: .medium)
            .foregroundColor(.brandMuted)
            .padding(.horizontal, 4)
            .padding(.top, 14)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .scaledFont(size: 13)
            .foregroundColor(.brandMuted)
            .padding(.horizontal, 4)
    }

    /// Название, число и кнопки «−» «+»; step — −1 или +1
    private func stepperRow(_ title: String, value: Int, canDecrease: Bool, canIncrease: Bool,
                            step: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .scaledFont(size: 16)
                .foregroundColor(.brandDark)
            Spacer(minLength: 8)
            Text("\(value)")
                .scaledFont(size: 17, weight: .medium)
                .monospacedDigit()
                .foregroundColor(.brandDark)
            roundButton("minus", enabled: canDecrease) { step(-1) }
                .accessibilityLabel(String(localized: "Меньше: \(title)"))
            roundButton("plus", enabled: canIncrease) { step(1) }
                .accessibilityLabel(String(localized: "Больше: \(title)"))
        }
        .padding(.vertical, 10)
    }

    private func roundButton(_ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .scaledFont(size: 16, weight: .semibold)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.brandBackground))
        }
        .buttonStyle(.plain)
        .foregroundColor(enabled ? .brandDark : .brandMuted.opacity(0.5))
        .disabled(!enabled)
    }

    /// Название слева, справа — кнопка-меню с текущим значением (шрифт показан самим собой)
    private func pickerRow<Choices: View>(_ title: String, value: String, valueFont: Font?,
                                          @ViewBuilder choices: () -> Choices) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .scaledFont(size: 16)
                .foregroundColor(.brandDark)
            Spacer(minLength: 8)
            Menu { choices() } label: {
                HStack(spacing: 6) {
                    Group {
                        if let valueFont { Text(value).font(valueFont) } else { Text(value).scaledFont(size: 16) }
                    }
                    .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .scaledFont(size: 12, weight: .semibold)
                }
                .foregroundColor(.brandDark)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.brandBackground))
            }
        }
        .padding(.vertical, 10)
    }
}
