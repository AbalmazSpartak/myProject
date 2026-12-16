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

/// «Своя» в «Оформлении»: сохранённые темы и заготовки, три ползунка с числом и кнопками «−» «+» шагом 10,
/// «Сохранить тему». Книга за окном меняется сразу
struct CustomThemeEditor: View {
    @Binding var brightness: Double
    @Binding var warmth: Double
    @Binding var text: Double
    @State private var saved = SavedReaderThemes.load()
    @State private var isNaming = false
    /// nil — новая тема, иначе — переименование этой
    @State private var renamingID: UUID?
    @State private var name = ""
    @FocusState private var isNameFocused: Bool

    /// Шаг кнопок «−» «+»: 10 из 100
    private static let step = 0.1

    private var palette: NightPalette { NightPalette(brightness: brightness, warmth: warmth, text: text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(saved) { theme in
                        chip(theme.name, theme.palette)
                            .contextMenu {
                                Button("Переименовать", systemImage: "pencil") { askName(renaming: theme) }
                                Button("Удалить", systemImage: "trash", role: .destructive) { delete(theme.id) }
                            }
                    }
                    ForEach(NightPalette.presets, id: \.title) { chip($0.title, $0.palette) }
                }
            }
            // Пока вводится название — поле сразу под рядом тем, а не под клавиатурой и вкладками окна
            if isNaming {
                nameField
            } else {
                valueRow(String(localized: "Яркость фона"), value: $brightness, range: NightPalette.brightnessRange)
                valueRow(String(localized: "Тёплость оттенка"), value: $warmth, range: 0...1)
                valueRow(String(localized: "Яркость текста"), value: $text, range: NightPalette.textRange)
                if palette.contrast < 3 {
                    Label("Текст почти сливается с фоном — измените яркость текста или фона", systemImage: "exclamationmark.triangle.fill")
                        .scaledFont(size: 13)
                        .foregroundColor(Color.brandTint)
                }
                Button { askName(renaming: nil) } label: {
                    Label("Сохранить тему", systemImage: "square.and.arrow.down")
                        .scaledFont(size: 15, weight: .semibold)
                        .foregroundColor(.brandTint)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(RoundedRectangle(cornerRadius: 10).stroke(Color.brandTint, lineWidth: 1.5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if !saved.isEmpty {
                    Text("Долгое нажатие на сохранённую тему — переименовать или удалить.")
                        .scaledFont(size: 12)
                        .foregroundColor(Color.brandMuted)
                }
            }
        }
        .padding(14)
        .background(Color.cardBackground)
        .cornerRadius(14)
    }

    /// Название темы — прямо в блоке, а не всплывающим окном: окно iOS светлое или тёмное по телефону,
    /// а не по теме книги, и текст в его поле на тёмной теме выходил белым по белому
    private var nameField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(renamingID == nil ? String(localized: "Название новой темы") : String(localized: "Новое название темы"))
                .scaledFont(size: 14)
                .foregroundColor(Color.brandMuted)
            TextField("Название темы", text: $name)
                .scaledFont(size: 16)
                .foregroundColor(.brandDark)
                .focused($isNameFocused)
                .submitLabel(.done)
                .onSubmit(commitName)
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.brandInputBg))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.brandMuted.opacity(0.3), lineWidth: 1))
            HStack(spacing: 10) {
                Button("Отмена") { isNaming = false }
                    .scaledFont(size: 15, weight: .semibold)
                    .foregroundColor(.brandDark)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(RoundedRectangle(cornerRadius: 10).stroke(Color.brandBorder, lineWidth: 1))
                    .contentShape(Rectangle())
                Button("Сохранить", action: commitName)
                    .scaledFont(size: 15, weight: .semibold)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.brandTint))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .onAppear { isNameFocused = true }
    }

    /// Заготовка или сохранённая тема в своих цветах; выбранная (совпадает с ползунками) — в рамке
    private func chip(_ title: String, _ chipPalette: NightPalette) -> some View {
        let isCurrent = abs(chipPalette.brightness - brightness) < 0.005 && abs(chipPalette.warmth - warmth) < 0.005
            && abs(chipPalette.text - text) < 0.005
        return Button(title) {
            brightness = chipPalette.brightness
            warmth = chipPalette.warmth
            text = chipPalette.text
        }
        .scaledFont(size: 14, weight: .semibold)
        .foregroundColor(chipPalette.textColor)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule().fill(chipPalette.backgroundColor))
        .overlay(Capsule().stroke(isCurrent ? Color.brandTint : Color.brandBorder, lineWidth: isCurrent ? 2 : 1))
        .padding(1)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    /// Название, число из 100, кнопки «−» «+» шагом 10 и ползунок для точной подстройки
    private func valueRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        let current = value.wrappedValue
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Text(title)
                    .scaledFont(size: 14)
                    .foregroundColor(Color.brandMuted)
                Spacer(minLength: 8)
                Text("\(Int((current * 100).rounded()))")
                    .scaledFont(size: 15, weight: .medium)
                    .monospacedDigit()
                    .foregroundColor(.brandDark)
                    .frame(minWidth: 28, alignment: .trailing)
                stepButton("minus", enabled: current > range.lowerBound + 0.001) { shift(value, by: -Self.step, in: range) }
                    .accessibilityLabel(String(localized: "Меньше: \(title)"))
                stepButton("plus", enabled: current < range.upperBound - 0.001) { shift(value, by: Self.step, in: range) }
                    .accessibilityLabel(String(localized: "Больше: \(title)"))
            }
            Slider(value: value, in: range)
                .tint(.brandTint)
                .accessibilityLabel(title)
        }
    }

    private func stepButton(_ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .scaledFont(size: 14, weight: .semibold)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.brandInputBg))
                .overlay(Circle().stroke(Color.brandMuted.opacity(0.3), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .foregroundColor(enabled ? .brandDark : .brandMuted.opacity(0.5))
        .disabled(!enabled)
    }

    /// ±10 из 100; до сотых, чтобы шаг не набегал в 0,4000000001
    private func shift(_ value: Binding<Double>, by delta: Double, in range: ClosedRange<Double>) {
        let next = ((value.wrappedValue + delta) * 100).rounded() / 100
        value.wrappedValue = min(max(next, range.lowerBound), range.upperBound)
    }

    private func askName(renaming theme: SavedReaderTheme?) {
        renamingID = theme?.id
        name = theme?.name ?? String(localized: "Моя тема \(saved.count + 1)")
        isNaming = true
        isNameFocused = true
    }

    private func commitName() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? String(localized: "Моя тема \(saved.count + 1)") : trimmed
        if let renamingID, let index = saved.firstIndex(where: { $0.id == renamingID }) {
            saved[index].name = title
        } else {
            saved.insert(SavedReaderTheme(name: title, brightness: brightness, warmth: warmth, text: text), at: 0)
        }
        SavedReaderThemes.save(saved)
        isNaming = false
    }

    private func delete(_ id: UUID) {
        saved.removeAll { $0.id == id }
        SavedReaderThemes.save(saved)
    }
}
