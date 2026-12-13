import SwiftUI

/// Настройки → «Оформление» → «Шрифты»: свой набор шрифтов для «Классики» и для «Скетча» на всём приложении.
/// Применяется перестройкой приложения, как смена стиля; после неё снова открываются Настройки → «Оформление» → «Шрифты»
struct FontSettingsView: View {
    @AppStorage(DevFontSet.classicKey) private var storedClassic = ""
    @AppStorage(DevFontSet.sketchKey) private var storedSketch = ""
    @State private var pickedClassic: String?
    @State private var pickedSketch: String?

    private var isSketch: Bool { AppDesign.isSketch }
    private var shownClassic: String { pickedClassic ?? storedClassic }
    private var shownSketch: String { pickedSketch ?? storedSketch }
    private var hasChanges: Bool { shownClassic != storedClassic || shownSketch != storedSketch }

    /// Набор, который виден в образце: выбранный для текущего стиля
    private var previewSet: DevFontSet? {
        let list = isSketch ? DevFontSet.sketch : DevFontSet.classic
        let id = isSketch ? shownSketch : shownClassic
        return id.isEmpty ? nil : list.first { $0.id == id }
    }

    var body: some View {
        Form {
            Section {
                sample
            } header: {
                Text("Образец · \(isSketch ? "Скетч" : "Классика")")
            } footer: {
                Text("Образец меняется сразу, приложение — после «Применить».")
            }

            fontSection(String(localized: "Шрифты «Классики»"), list: DevFontSet.classic, selection: shownClassic, sketch: false) { pickedClassic = $0 }
            fontSection(String(localized: "Шрифты «Скетча»"), list: DevFontSet.sketch, selection: shownSketch, sketch: true) { pickedSketch = $0 }

            Section {
                if hasChanges {
                    Button("Применить") { apply(classic: shownClassic, sketch: shownSketch) }
                }
                if !storedClassic.isEmpty || !storedSketch.isEmpty {
                    Button("Вернуть обычные", role: .destructive) { apply(classic: "", sketch: "") }
                }
            } footer: {
                Text("Меняются шрифты почти всех экранов. Не меняются системные кнопки iOS, сегменты «Классики» и текст внутри книг — у читалки свой выбор шрифта («Шрифт, размер и страница»). Шрифты другого стиля сработают, когда включите этот стиль.")
            }
        }
        .navigationTitle("Шрифты")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var sample: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Библиотека")
                .font(font(28, .semibold, isSketch ? .rounded : .serif))
            Text("Гордость и предубеждение")
                .font(font(19, .semibold, .serif))
            Text("serendipity — счастливая случайность. Карточки, повторение и слова из книг.")
                .font(font(15, .regular, .default))
            Text("Продолжить чтение · 42%")
                .font(font(13, .semibold, .default))
                .foregroundStyle(Color.brandMuted)
        }
        .foregroundStyle(Color.brandDark)
        .padding(.vertical, 6)
    }

    private func font(_ size: CGFloat, _ weight: Font.Weight, _ design: Font.Design) -> Font {
        AppFonts.font(size: size, weight: weight, design: design, sketch: isSketch, fontSet: previewSet)
    }

    private func fontSection(_ title: String, list: [DevFontSet], selection: String, sketch: Bool,
                             pick: @escaping (String) -> Void) -> some View {
        Section(title) {
            ForEach(list) { item in
                Button { pick(item.id) } label: {
                    HStack {
                        // Название — шрифтом самого варианта
                        Text(item.title)
                            .font(AppFonts.font(size: 16, weight: .regular, design: sketch ? .rounded : .serif,
                                                sketch: sketch, fontSet: item.id.isEmpty ? nil : item))
                            .foregroundStyle(Color.brandDark)
                        Spacer()
                        if item.id == selection {
                            Image(systemName: "checkmark").foregroundStyle(Color.brandTint)
                        }
                    }
                }
            }
        }
    }

    private func apply(classic: String, sketch: String) {
        SettingsReturn.isPending = true
        SettingsReturn.opensAppearance = true
        SettingsReturn.opensFonts = true
        storedClassic = classic
        storedSketch = sketch
        pickedClassic = nil; pickedSketch = nil
        // Шапки, вкладки и сегменты «Скетча» настраиваются через UIKit — перечитать шрифт
        SketchChrome.apply(isSketch)
    }
}
