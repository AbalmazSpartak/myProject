import SwiftUI

// Детали «Профиля» и настроек Stream: страница, группа строк, строка с выбранным значением, переключатель, крупная кнопка.
// Во всех трёх оформлениях одни и те же; макет и размеры — design/stream-profile/

enum SettingsStyle {
    /// Значки и то, что можно нажать: в «Скетче» — чернила, иначе основной цвет
    static var accent: Color { AppDesign.isSketch ? .brandDark : .brandTint }
    /// Включённый переключатель: в «Скетче» жёлтый, как всё выбранное
    static var toggle: Color { AppDesign.isSketch ? NewStyle.yellow : .brandTint }
    static let radius: CGFloat = 22
    /// Отступ строки и линии между строками; со значком линия начинается под названием
    static let inset: CGFloat = 16
    static let iconInset: CGFloat = 53
}

// MARK: - Страница

/// Экран настроек: прокрутка, поля по бокам, на боку — колонка по центру
struct SettingsPage<Content: View>: View {
    let title: String
    /// Показать сразу эту часть: после перестройки приложения экран открывается там же, где был
    var startsAt: String?
    @ViewBuilder var content: Content

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content }
                    .padding(.horizontal, SettingsStyle.inset)
                    .padding(.top, 10)
                    .padding(.bottom, 36)
                    .frame(maxWidth: PadLayout.columnWidth)
                    .frame(maxWidth: .infinity)
            }
            .onAppear { if let startsAt { proxy.scrollTo(startsAt, anchor: .center) } }
        }
        .background(Color.brandBackground.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }
}

/// Подпись над группой
struct SettingsTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .scaledFont(size: 14, weight: .semibold)
            .foregroundStyle(Color.brandMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.top, 20)
            .padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Пояснение под группой
struct SettingsNote: View {
    let text: String

    var body: some View {
        Text(text.bindingShortWords)
            .scaledFont(size: 14)
            .lineSpacing(2)
            .foregroundStyle(Color.brandMuted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.top, 9)
    }
}

/// Карточка со строками; между ними — тонкие линии
struct SettingsGroup<Content: View>: View {
    var title: String?
    var note: String?
    /// У строк есть значки: линия начинается под названием
    var hasIcons = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title { SettingsTitle(text: title) }
            BookPanel(radius: SettingsStyle.radius) {
                VStack(spacing: 0) {
                    Group(subviews: content) { rows in
                        ForEach(rows) { row in
                            if row.id != rows.first?.id {
                                LXDivider()
                                    .padding(.leading, hasIcons ? SettingsStyle.iconInset : SettingsStyle.inset)
                                    .padding(.trailing, 14)
                            }
                            row
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: SettingsStyle.radius, style: .continuous))
            }
            if let note { SettingsNote(text: note) }
        }
    }
}

extension String {
    /// Русские «и», «в», «на» не остаются в конце строки — переходят вместе со следующим словом
    var bindingShortWords: String {
        let words = split(separator: " ", omittingEmptySubsequences: false)
        return words.indices.reduce(into: "") { text, index in
            let word = words[index]
            text += word
            guard index < words.count - 1 else { return }
            let letters = word.drop { "(«".contains($0) }
            let isShort = (1...2).contains(letters.count) && letters.unicodeScalars.allSatisfy { (0x0400...0x04FF).contains($0.value) }
            text += isShort ? "\u{00A0}" : " "
        }
    }
}

// MARK: - Строки

/// Значок, название, пояснение под ним; значение — справа, а не поместилось — под названием
struct SettingsLabel: View {
    let title: String
    var icon: String?
    var detail: String?
    var value: String?
    /// Значение выбирают прямо здесь (меню) — оно основного цвета
    var isValueActive = false
    /// Вся строка — действие: «Добавить голос»
    var isAction = false

    var body: some View {
        HStack(spacing: 13) {
            if let icon {
                Image(systemName: icon)
                    .scaledFont(size: 20)
                    .foregroundStyle(SettingsStyle.accent)
                    .frame(width: 24)
                    .accessibilityHidden(true)
            }
            if let value {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        name
                        // Без приоритета значению достаётся половина строки: оно переносится, хотя помещается целиком
                        text(value, size: 16).layoutPriority(1)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        name
                        text(value, size: 14)
                    }
                }
            } else {
                name
            }
        }
        .multilineTextAlignment(.leading)
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .scaledFont(size: 16, weight: isAction ? .medium : .regular)
                .foregroundStyle(isAction ? SettingsStyle.accent : Color.brandDark)
            if let detail {
                Text(detail.bindingShortWords)
                    .scaledFont(size: 14)
                    .foregroundStyle(Color.brandMuted)
                    // Длинное пояснение переносится, а не выталкивает значение под название
                    .frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func text(_ value: String, size: CGFloat) -> some View {
        Text(value)
            .scaledFont(size: size)
            .foregroundStyle(isValueActive ? SettingsStyle.accent : Color.brandMuted)
    }
}

/// Строка: подпись и то, что справа от неё (стрелка, корзина, число)
struct SettingsRow<Trailing: View>: View {
    let label: SettingsLabel
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            label
            trailing
        }
        .settingsRowPadding()
    }
}

extension View {
    /// Поля строки и высота, удобная для пальца
    func settingsRowPadding() -> some View {
        padding(.leading, SettingsStyle.inset)
            .padding(.trailing, 14)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
    }
}

/// Стрелка «дальше» и двойная стрелка меню
struct SettingsArrow: View {
    var isMenu = false

    var body: some View {
        Image(systemName: isMenu ? "chevron.up.chevron.down" : "chevron.right")
            .scaledFont(size: isMenu ? 12 : 13, weight: .semibold)
            .foregroundStyle(Color.brandMuted)
            .frame(width: 14)
            .accessibilityHidden(true)
    }
}

/// Строка, которая открывает экран или окно
struct SettingsLink: View {
    let label: SettingsLabel
    /// Уводит из приложения — стрелка наискосок
    var isExternal = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            SettingsRow(label: label) {
                if isExternal {
                    Image(systemName: "arrow.up.right")
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(Color.brandMuted)
                        .frame(width: 14)
                        .accessibilityHidden(true)
                } else {
                    SettingsArrow()
                }
            }
        }
        .settingsButton()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isExternal ? [.isButton, .isLink] : .isButton)
    }
}

/// Строка с выключателем
struct SettingsToggle: View {
    let label: SettingsLabel
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) { label }
            .tint(SettingsStyle.toggle)
            .settingsRowPadding()
    }
}

/// Строка с выбором из меню: выбранное видно справа
struct SettingsMenu<Value: Hashable, Option: View>: View {
    let title: String
    var icon: String?
    var detail: String?
    /// Выбранное — словами
    let value: String
    @Binding var selection: Value
    let options: [Value]
    @ViewBuilder let option: (Value) -> Option

    var body: some View {
        LXMenu {
            LXMenuPicker(title: title, selection: $selection, options: options, option: option)
        } label: {
            SettingsRow(label: SettingsLabel(title: title, icon: icon, detail: detail, value: value, isValueActive: true)) {
                SettingsArrow(isMenu: true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([value, detail].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
    }
}

/// Строка с числом: «Размер  − 18 +»
struct SettingsStepper: View {
    let title: String
    let value: String
    var canDecrease = true
    var canIncrease = true
    /// −1 или +1
    let step: (Int) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .scaledFont(size: 16)
                .foregroundStyle(Color.brandDark)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                button("minus", isEnabled: canDecrease, label: String(localized: "Меньше: \(title)")) { step(-1) }
                Text(value)
                    .scaledFont(size: 16, weight: .semibold)
                    .monospacedDigit()
                    .foregroundStyle(Color.brandDark)
                    .lineLimit(1)
                    .frame(minWidth: 40)
                button("plus", isEnabled: canIncrease, label: String(localized: "Больше: \(title)")) { step(1) }
            }
            .background(Color.brandFill, in: Capsule())
            .fixedSize()
        }
        .settingsRowPadding()
    }

    private func button(_ icon: String, isEnabled: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: icon)
                .scaledFont(size: 15, weight: .semibold)
                .foregroundStyle(isEnabled ? Color.brandDark : Color.brandMuted.opacity(0.5))
                .frame(width: 44, height: 40)
        }
        .buttonStyle(.sheet)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }
}

/// Кнопка-корзина в строке
struct SettingsTrash: View {
    let title: String
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: "trash")
                .scaledFont(size: 17)
                .foregroundStyle(Color.brandMuted)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
        .padding(.trailing, -10)
        .accessibilityLabel(title)
    }
}

// MARK: - Нажатие

/// Настройки открыты окном (из «Библиотеки»): в окне iPhone засчитывает обычную кнопку и после прокрутки пальцем по ней,
/// поэтому там строки нажимаются через SheetButtonStyle
private struct IsSettingsSheetKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var isSettingsSheet: Bool {
        get { self[IsSettingsSheetKey.self] }
        set { self[IsSettingsSheetKey.self] = newValue }
    }
}

private struct SettingsButtonModifier: ViewModifier {
    @Environment(\.isSettingsSheet) private var isSheet

    func body(content: Content) -> some View {
        if isSheet {
            content.buttonStyle(.sheet)
        } else {
            content.buttonStyle(SettingsPressStyle())
        }
    }
}

/// Нажатая строка темнеет вся, как в Настройках iPhone
private struct SettingsPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.brandFill : Color.clear)
    }
}

extension View {
    func settingsButton() -> some View { modifier(SettingsButtonModifier()) }
}

// MARK: - Переключатель

/// Несколько вариантов в ряд, выбран один: «Неделя | Месяц | Год»
struct SettingsSegments<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    /// Внутри карточки — на мягкой подложке, выбранный — основного цвета
    var isInset = false

    @Environment(\.colorScheme) private var colorScheme
    private var radius: CGFloat { isInset ? 14 : 16 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index], isOn = option.value == selection
                Button {
                    guard !isOn else { return }
                    Haptics.tap()
                    selection = option.value
                } label: {
                    Text(option.title)
                        .scaledFont(size: 15, weight: isOn ? .semibold : .medium)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(textColor(isOn))
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background { if isOn { mark } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(background, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        .sketchFrame(AppDesign.isSketch && !isInset, radius: radius, shadow: NewStyle.blue, offset: 2)
        .accessibilityElement(children: .contain)
    }

    private var background: Color {
        if isInset { return .brandFill }
        return AppDesign.isSketch || colorScheme == .dark ? .cardBackground : .brandFill
    }

    private func textColor(_ isOn: Bool) -> Color {
        guard isOn else { return .brandDark }
        if AppDesign.isSketch { return NewStyle.onYellow }
        return isInset ? .brandOnSoft : .brandDark
    }

    /// Плашка под выбранным
    @ViewBuilder
    private var mark: some View {
        let shape = RoundedRectangle(cornerRadius: radius - 3, style: .continuous)
        if AppDesign.isSketch {
            RoughRoundedRect(radius: radius - 3, seed: 5)
                .fill(NewStyle.yellow)
                .overlay(RoughRoundedRect(radius: radius - 3, seed: 5).stroke(NewStyle.outline, style: NewStyle.stroke))
        } else if isInset {
            shape.fill(Color.brandAccent)
        } else if colorScheme == .dark {
            shape.fill(Color.brandDark.opacity(0.2))
        } else {
            shape.fill(Color.cardBackground).shadow(color: .black.opacity(0.14), radius: 2, y: 1)
        }
    }
}

// MARK: - Кнопки

/// Крупная кнопка во всю ширину: главная — залитая, вторая — с обводкой
struct SettingsBigButton: View {
    let title: String
    let systemImage: String
    var isMain = false
    /// Уже делается — вместо значка крутится индикатор
    var isBusy = false
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 9) {
                if isBusy {
                    ProgressView().tint(color)
                } else {
                    Image(systemName: systemImage).scaledFont(size: 19, weight: .medium)
                }
                Text(title).multilineTextAlignment(.center)
            }
            .scaledFont(size: 17, weight: .semibold)
            .foregroundStyle(color)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: isMain ? 56 : 54)
            .background(background, in: shape)
            .overlay { if !isMain, !AppDesign.isSketch { shape.strokeBorder(Color.brandTint, lineWidth: 1.5) } }
            .sketchFrame(AppDesign.isSketch, radius: 20, shadow: isMain ? NewStyle.yellowShadow : NewStyle.blue, offset: 3)
            .contentShape(shape)
        }
        .settingsButtonPlain()
        .disabled(isBusy)
    }

    private var color: Color {
        if AppDesign.isSketch { return isMain ? NewStyle.onYellow : .brandDark }
        return isMain ? .brandOnButton : .brandTint
    }

    private var background: Color {
        if AppDesign.isSketch { return isMain ? NewStyle.yellow : .cardBackground }
        return isMain ? .brandButton : .clear
    }
}

private struct SettingsPlainModifier: ViewModifier {
    @Environment(\.isSettingsSheet) private var isSheet

    func body(content: Content) -> some View {
        if isSheet { content.buttonStyle(.sheet) } else { content.buttonStyle(.plain) }
    }
}

extension View {
    /// Кнопка без подсветки всей строки
    func settingsButtonPlain() -> some View { modifier(SettingsPlainModifier()) }
}

/// Круглая кнопка 44 в шапке: карандаш у имени
struct SettingsCircleLabel: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .scaledFont(size: 18, weight: .medium)
            .foregroundStyle(SettingsStyle.accent)
            .frame(width: 44, height: 44)
            .glassOr(.thin, in: Circle()) {
                $0.background {
                    if AppDesign.isSketch {
                        RoughRoundedRect(radius: 22, seed: 41).fill(Color.cardBackground)
                    } else {
                        Circle().fill(Color.brandFill)
                    }
                }
                .sketchFrame(AppDesign.isSketch, radius: 22, offset: 2)
            }
            .contentShape(Circle())
    }
}

// MARK: - Тона графиков

/// Части одного целого — тонами основного цвета: глазами и голосом, голоса, записи, книги, копии.
/// Рядом всегда подпись, цвет — не единственная подсказка
enum SettingsTone {
    static func color(_ index: Int, _ scheme: ColorScheme) -> Color {
        if AppDesign.isSketch { return [NewStyle.yellow, NewStyle.blue, NewStyle.peach, Color.brandFill, Color.brandMuted][index % 5] }
        let isDark = scheme == .dark
        // Доля карточки в смеси: ночью карточка тёмная, днём светлая
        return switch index % 5 {
        case 0: .brandTint
        case 1: Color.brandTint.mix(with: .cardBackground, by: isDark ? 0.48 : 0.36, in: .device)
        case 2: Color.brandTint.mix(with: .cardBackground, by: isDark ? 0.7 : 0.66, in: .device)
        case 3: Color.brandDark.mix(with: .cardBackground, by: isDark ? 0.66 : 0.64, in: .device)
        default: Color.brandDark.mix(with: .cardBackground, by: isDark ? 0.4 : 0.3, in: .device)
        }
    }
}

/// Квадратик цвета у подписи
struct SettingsSwatch: View {
    let index: Int
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 3.5, style: .continuous)
        shape.fill(SettingsTone.color(index, colorScheme))
            .overlay { if AppDesign.isSketch { shape.stroke(NewStyle.outline, lineWidth: 1.2) } }
            .frame(width: 11, height: 11)
            .accessibilityHidden(true)
    }
}
