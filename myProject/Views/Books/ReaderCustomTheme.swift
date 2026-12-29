import SwiftUI

/// Своя тема, сохранённая под названием: встаёт первой в ряд заготовок «Своей»
nonisolated struct SavedReaderTheme: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var brightness: Double
    var warmth: Double
    var text: Double

    var palette: NightPalette { NightPalette(brightness: brightness, warmth: warmth, text: text) }
}

extension ReaderSettings {
    /// Сохранённые свои темы (JSON) — в настройках, база не меняется; входит в резервную копию
    static let savedThemesKey = "reader_saved_themes"
}

enum SavedReaderThemes {
    static func load(_ defaults: UserDefaults = .standard) -> [SavedReaderTheme] {
        guard let data = defaults.data(forKey: ReaderSettings.savedThemesKey) else { return [] }
        return (try? JSONDecoder().decode([SavedReaderTheme].self, from: data)) ?? []
    }

    static func save(_ themes: [SavedReaderTheme], _ defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(themes), forKey: ReaderSettings.savedThemesKey)
    }
}

/// Темы «Своей» в окне «Вид»: сохранённые и заготовки, каждая в своих цветах. Нажатие — книга сразу перекрашивается;
/// долгое нажатие на сохранённую — переименовать или удалить
struct ReaderThemeChips: View {
    @Binding var palette: NightPalette
    @Binding var saved: [SavedReaderTheme]
    /// Какую сохранённую тему переименовывают
    @State private var renamingID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(saved) { theme in
                        chip(theme.name, theme.palette)
                            .contextMenu {
                                Button("Переименовать", systemImage: "pencil") { renamingID = theme.id }
                                Button("Удалить", systemImage: "trash", role: .destructive) { delete(theme.id) }
                            }
                    }
                    ForEach(NightPalette.presets, id: \.title) { chip($0.title, $0.palette) }
                }
                .padding(.horizontal, SettingsStyle.inset)
            }
            .padding(.horizontal, -SettingsStyle.inset)
            if let renamingID, let theme = saved.first(where: { $0.id == renamingID }) {
                ReaderThemeNameField(title: String(localized: "Новое название темы"), initial: theme.name,
                                     onCancel: { self.renamingID = nil }, onSave: { rename(renamingID, to: $0) })
                    .id(renamingID)
            }
        }
    }

    /// Заготовка или сохранённая тема в своих цветах; выбранная (совпадает с настроенными) — в рамке
    private func chip(_ title: String, _ item: NightPalette) -> some View {
        let isCurrent = item.isClose(to: palette)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button {
            Haptics.tap()
            palette = item
        } label: {
            Text(title)
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(item.textColor)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(item.backgroundColor, in: shape)
                .overlay(shape.stroke(isCurrent ? Color.brandTint : Color.brandBorder, lineWidth: isCurrent ? 2 : 1))
                .padding(1)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private func rename(_ id: UUID, to name: String) {
        if let index = saved.firstIndex(where: { $0.id == id }), !name.isEmpty { saved[index].name = name }
        SavedReaderThemes.save(saved)
        renamingID = nil
    }

    private func delete(_ id: UUID) {
        saved.removeAll { $0.id == id }
        SavedReaderThemes.save(saved)
        if renamingID == id { renamingID = nil }
    }
}

extension NightPalette {
    /// Те же цвета: шаг кнопок — 10 из 100, разница в сотые не считается
    func isClose(to other: NightPalette) -> Bool {
        abs(brightness - other.brightness) < 0.005 && abs(warmth - other.warmth) < 0.005 && abs(text - other.text) < 0.005
    }
}

/// «Вид» → «Настроить свои цвета»: три ползунка с числом и кнопками «−» «+» шагом 10, «Сохранить тему».
/// Книга за окном меняется сразу
struct ReaderOwnColorsView: View {
    @Binding var palette: NightPalette
    @Binding var saved: [SavedReaderTheme]
    let titleColor: Color
    @State private var isNaming = false
    @Environment(\.dismiss) private var dismiss

    /// Шаг кнопок «−» «+»: 10 из 100
    private static let step = 0.1

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Пока вводится название — поле вместо ползунков, а не под клавиатурой
                if isNaming {
                    ReaderThemeNameField(title: String(localized: "Название новой темы"), initial: nextName,
                                         onCancel: { isNaming = false }, onSave: save)
                } else {
                    SettingsGroup {
                        valueRow(String(localized: "Яркость фона"), value: $palette.brightness, range: NightPalette.brightnessRange)
                        valueRow(String(localized: "Тёплость оттенка"), value: $palette.warmth, range: 0...1)
                        valueRow(String(localized: "Яркость текста"), value: $palette.text, range: NightPalette.textRange)
                    }
                    if palette.contrast < 3 {
                        Label("Текст почти сливается с фоном — измените яркость текста или фона", systemImage: "exclamationmark.triangle.fill")
                            .scaledFont(size: 14)
                            .foregroundStyle(Color.brandDark)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.brandFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    LXButton(title: String(localized: "Сохранить тему"), systemImage: "square.and.arrow.down") { isNaming = true }
                    Text("Сохранённая тема встанет первой в ряду тем. Долгое нажатие на неё — переименовать или удалить.")
                        .scaledFont(size: 14)
                        .foregroundStyle(titleColor.opacity(0.7))
                        .padding(.horizontal, 6)
                }
            }
            .padding(.horizontal, SettingsStyle.inset)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: PadLayout.columnWidth)
            .frame(maxWidth: .infinity)
        }
    }

    private var nextName: String { String(localized: "Моя тема \(saved.count + 1)") }

    /// Название, число из 100, кнопки «−» «+» шагом 10 и ползунок для точной подстройки
    private func valueRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        let current = value.wrappedValue
        return VStack(spacing: 0) {
            SettingsStepper(title: title, value: "\(Int((current * 100).rounded()))",
                            canDecrease: current > range.lowerBound + 0.001, canIncrease: current < range.upperBound - 0.001) { direction in
                // До сотых: шаг не набегает в 0,4000000001
                let next = ((current + Double(direction) * Self.step) * 100).rounded() / 100
                value.wrappedValue = min(max(next, range.lowerBound), range.upperBound)
            }
            Slider(value: value, in: range)
                .tint(.brandTint)
                .padding(.horizontal, SettingsStyle.inset)
                .padding(.bottom, 10)
                .accessibilityLabel(title)
        }
    }

    private func save(_ name: String) {
        saved.insert(SavedReaderTheme(name: name.isEmpty ? nextName : name, brightness: palette.brightness,
                                      warmth: palette.warmth, text: palette.text), at: 0)
        SavedReaderThemes.save(saved)
        // Назад к ряду тем: новая там первая и выбрана
        dismiss()
    }
}

/// Название темы — прямо в окне, а не всплывающим окном: окно iOS светлое или тёмное по телефону,
/// а не по теме книги, и текст в его поле на тёмной теме выходил белым по белому
private struct ReaderThemeNameField: View {
    let title: String
    let onCancel: () -> Void
    let onSave: (String) -> Void
    @State private var name: String
    @FocusState private var isFocused: Bool

    init(title: String, initial: String, onCancel: @escaping () -> Void, onSave: @escaping (String) -> Void) {
        self.title = title
        self.onCancel = onCancel
        self.onSave = onSave
        _name = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .scaledFont(size: 14)
                .foregroundStyle(Color.brandMuted)
            TextField("Название темы", text: $name)
                .scaledFont(size: 16)
                .foregroundStyle(Color.brandDark)
                .focused($isFocused)
                .submitLabel(.done)
                .onSubmit(commit)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Color.brandInputBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.brandMuted.opacity(0.3), lineWidth: 1))
            HStack(spacing: 10) {
                LXButton(title: String(localized: "Отмена"), style: .outline, action: onCancel)
                LXButton(title: String(localized: "Сохранить"), action: commit)
            }
        }
        .padding(14)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: SettingsStyle.radius, style: .continuous))
        .onAppear { isFocused = true }
    }

    private func commit() { onSave(name.trimmingCharacters(in: .whitespacesAndNewlines)) }
}
