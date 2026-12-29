import SwiftUI

// Внутренние экраны «Оформления»: «Свои цвета» и «Шрифты приложения».
// Выбранное видно сразу в образце, а приложение перестраивается по кнопке — иначе экран мигал бы на каждое нажатие

/// Нажатый кружок цвета: кольцо вокруг
private struct ColorCircle<Content: View>: View {
    let isOn: Bool
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(width: 38, height: 38)
            .clipShape(Circle())
            .overlay { Circle().strokeBorder(Color.gray.opacity(0.35), lineWidth: 1) }
            .padding(5)
            .overlay { if isOn { Circle().strokeBorder(Color.brandDark, lineWidth: 2.5) } }
            .frame(minWidth: 48, minHeight: 48)
            .contentShape(Rectangle())
    }
}

/// «Оформление» → «Свои цвета»: основной, кнопок и фон. Меняют набор цветов поверх, остальное — из набора
struct OwnColorsView: View {
    @AppStorage(AppPalette.accentKey) private var storedAccent = ""
    @AppStorage(AppPalette.buttonKey) private var storedButton = ""
    @AppStorage(AppPalette.backgroundKey) private var storedBackground = ""
    @State private var pickedAccent: AppPalette.Accent?
    @State private var pickedButton: AppPalette.Accent?
    @State private var pickedBackground: AppPalette.Background?

    @Environment(\.colorScheme) private var colorScheme

    // Набор цветов выбран, а свой цвет — нет: в кружках ничего не отмечено, цвет берётся из набора
    private var palette: StylePalette? { StylePalette.current }
    private var accent: AppPalette.Accent? {
        pickedAccent ?? AppPalette.Accent(rawValue: storedAccent) ?? (palette == nil ? .teal : nil)
    }
    /// Пока кнопки не выбирали отдельно, они идут за основным цветом
    private var button: AppPalette.Accent? { pickedButton ?? AppPalette.Accent(rawValue: storedButton) ?? accent }
    private var background: AppPalette.Background? {
        pickedBackground ?? AppPalette.Background(rawValue: storedBackground) ?? (palette == nil ? .paper : nil)
    }

    private var hasChanges: Bool {
        (pickedAccent.map { $0.rawValue != storedAccent } ?? false)
            || (pickedButton.map { $0.rawValue != storedButton } ?? false)
            || (pickedBackground.map { $0.rawValue != storedBackground } ?? false)
    }
    private var hasOwn: Bool { !storedAccent.isEmpty || !storedButton.isEmpty || !storedBackground.isEmpty }

    var body: some View {
        SettingsPage(title: String(localized: "Свои цвета")) {
            sample
            circles(String(localized: "Основной цвет"), note: String(localized: "Вкладки, значки и выбранное."), selection: accent) { pickedAccent = $0 }
            circles(String(localized: "Цвет кнопок"), note: String(localized: "«Читать», «Слушать» и другие."), selection: button) { pickedButton = $0 }
            backgrounds
            if hasChanges {
                SettingsBigButton(title: String(localized: "Применить"), systemImage: "checkmark", isMain: true, action: apply)
                    .padding(.top, 20)
            }
            if hasOwn {
                SettingsBigButton(title: String(localized: "Убрать свои цвета"), systemImage: "arrow.counterclockwise", action: clear)
                    .padding(.top, hasChanges ? 10 : 20)
            }
            SettingsNote(text: palette.map { String(localized: "Не отмечено — цвет из набора «\($0.shortTitle)».") }
                ?? String(localized: "После «Применить» приложение перерисуется. Набор цветов в «Оформлении» останется прежним."))
        }
    }

    // MARK: - Образец

    /// Карточка книги с выбранными цветами — в той теме, что включена сейчас
    private var sample: some View {
        let isDark = colorScheme == .dark
        // «Чёрный фон ночью» важнее любого фона
        let own = isDark && AppPalette.isBlack ? nil : background
        func tone(_ pair: AppPalette.Pair) -> Color { Color(hex: isDark ? pair.1 : pair.0) }
        let page = own.map { tone($0.bg) } ?? Color.brandBackground
        let card = own.map { tone($0.card) } ?? Color.cardBackground
        let track = own.map { tone($0.fill) } ?? Color.brandFill
        let main = accent.map { tone($0.tint) } ?? Color.brandTint
        let filled = button.map { tone($0.tint) } ?? Color.brandButton
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "book").scaledFont(size: 20).foregroundStyle(main)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Сейчас читаю").scaledFont(size: 16, weight: .semibold).foregroundStyle(Color.brandDark)
                    Capsule().fill(track).frame(height: 6)
                        .overlay(alignment: .leading) { Capsule().fill(main).frame(width: 90, height: 6) }
                }
            }
            Text("Читать")
                .scaledFont(size: 15, weight: .semibold)
                // Ночью кнопки светлые, текст на них тёмный — как в приложении
                .foregroundStyle(isDark ? Color.black.opacity(0.85) : .white)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(filled, in: Capsule())
        }
        .padding(14)
        .background(card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(16)
        .background(page, in: RoundedRectangle(cornerRadius: SettingsStyle.radius, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: SettingsStyle.radius, style: .continuous).strokeBorder(Color.brandBorder, lineWidth: 1) }
        .accessibilityHidden(true)
    }

    // MARK: - Кружки

    private func circles(_ title: String, note: String, selection: AppPalette.Accent?, onPick: @escaping (AppPalette.Accent) -> Void) -> some View {
        SettingsGroup(title: title, note: note) {
            HStack(spacing: 0) {
                ForEach(AppPalette.Accent.allCases) { item in
                    let isOn = selection == item
                    Button {
                        Haptics.tap()
                        onPick(item)
                    } label: {
                        ColorCircle(isOn: isOn) { Color(hex: colorScheme == .dark ? item.tint.1 : item.tint.0) }
                    }
                    .settingsButtonPlain()
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 12)
        }
    }

    /// Пополам: слева фон светлой темы, справа — тёмной
    private var backgrounds: some View {
        SettingsGroup(title: String(localized: "Фон"), note: String(localized: "Слева — днём, справа — ночью.")) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(AppPalette.Background.allCases) { item in
                    let isOn = background == item
                    Button {
                        Haptics.tap()
                        pickedBackground = item
                    } label: {
                        VStack(spacing: 5) {
                            ColorCircle(isOn: isOn) {
                                HStack(spacing: 0) {
                                    Color(hex: item.bg.0)
                                    Color(hex: item.bg.1)
                                }
                            }
                            Text(item.title)
                                .scaledFont(size: 14, weight: isOn ? .semibold : .regular)
                                .foregroundStyle(Color.brandDark)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .settingsButtonPlain()
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Применить

    /// Сохраняется только то, что выбрали: остальное по-прежнему берётся из набора
    private func apply() {
        rebuild {
            if let pickedAccent { storedAccent = pickedAccent.rawValue }
            if let pickedButton { storedButton = pickedButton.rawValue }
            if let pickedBackground { storedBackground = pickedBackground.rawValue }
        }
    }

    private func clear() {
        rebuild {
            storedAccent = ""
            storedButton = ""
            storedBackground = ""
        }
    }

    private func rebuild(_ change: () -> Void) {
        SettingsReturn.opensColors = true
        SettingsReturn.rebuild(.colors, change)
    }
}

/// «Оформление» → «Шрифты» → «В приложении»: набор шрифтов включённого стиля, у «Скетча» свои наборы
struct AppFontsView: View {
    @AppStorage(DevFontSet.classicKey) private var classic = ""
    @AppStorage(DevFontSet.sketchKey) private var sketch = ""
    @State private var picked: String?

    private var isSketch: Bool { AppDesign.isSketch }
    private var stored: String { isSketch ? sketch : classic }
    private var shown: String { picked ?? stored }
    private var sets: [DevFontSet] { isSketch ? DevFontSet.sketch : DevFontSet.classic }

    var body: some View {
        SettingsPage(title: String(localized: "Шрифты")) {
            sample
            SettingsGroup {
                ForEach(sets) { row($0) }
            }
            .padding(.top, 14)
            if shown != stored {
                SettingsBigButton(title: String(localized: "Применить"), systemImage: "checkmark", isMain: true, action: apply)
                    .padding(.top, 16)
            }
            SettingsNote(text: isSketch
                ? String(localized: "Меняются шрифты на экранах приложения. У «Классического» и «Стекла» свой выбор, шрифт внутри книг — отдельно: кнопка «Вид» в читалке.")
                : String(localized: "Меняются шрифты на экранах приложения. У «Скетча» свой выбор, шрифт внутри книг — отдельно: кнопка «Вид» в читалке."))
        }
    }

    /// Образец меняется сразу, приложение — после «Применить»
    private var sample: some View {
        BookPanel(radius: SettingsStyle.radius) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Библиотека").font(font(28, .semibold, isSketch ? .rounded : .serif))
                Text("Гордость и предубеждение").font(font(19, .semibold, .serif))
                Text("Глава 7, осталось 20 минут. Продолжить с того же места.").font(font(16, .regular, .default))
            }
            .foregroundStyle(Color.brandDark)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityHidden(true)
    }

    private func font(_ size: CGFloat, _ weight: Font.Weight, _ design: Font.Design) -> Font {
        AppFonts.font(size: size, weight: weight, design: design, sketch: isSketch, fontSet: sets.first { !$0.id.isEmpty && $0.id == shown })
    }

    private func row(_ item: DevFontSet) -> some View {
        let isOn = item.id == shown
        return Button {
            Haptics.tap()
            picked = item.id
        } label: {
            HStack(spacing: 10) {
                // Название — шрифтом самого варианта
                Text(item.title)
                    .font(AppFonts.font(size: 17, weight: .regular, design: isSketch ? .rounded : .serif, sketch: isSketch,
                                        fontSet: item.id.isEmpty ? nil : item))
                    .foregroundStyle(Color.brandDark)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if isOn { SettingsCheck() }
            }
            .settingsRowPadding()
        }
        .settingsButton()
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func apply() {
        SettingsReturn.opensFonts = true
        SettingsReturn.rebuild(.fonts) {
            if isSketch { sketch = shown } else { classic = shown }
        }
    }
}

/// Галочка у выбранной строки
struct SettingsCheck: View {
    var body: some View {
        Image(systemName: "checkmark")
            .scaledFont(size: 16, weight: .semibold)
            .foregroundStyle(SettingsStyle.accent)
            .accessibilityHidden(true)
    }
}
