import SwiftUI

/// Окно заметки: выделенная фраза, описание и цвет маркера. Одно и то же для новой заметки (читалка)
/// и для правки (вкладка «Заметки»)
struct NoteEditorSheet: View {
    let title: String
    /// Выделенный текст — показывается на подложке выбранного цвета, как он будет выглядеть в книге
    let quote: String
    @Binding var text: String
    @Binding var color: NoteColor
    let onSave: () -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var isEditing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            LXNavBar(title: title) {
                LXTextButton(title: String(localized: "Отмена"), isMuted: true) { dismiss() }
            } trailing: {
                LXTextButton(title: String(localized: "Сохранить")) {
                    UserDefaults.standard.set(color.rawValue, forKey: NoteColor.lastKey)
                    onSave()
                    dismiss()
                }
            }
            .padding(.horizontal, -8)

            Text(String(quote.prefix(220)))
                .scaledFont(size: 17, design: .serif)
                .foregroundStyle(Color.brandDark)
                .padding(.horizontal, 3)
                .background(color.highlight, in: RoundedRectangle(cornerRadius: 3))
                .lineLimit(4)
                .animation(.easeOut(duration: 0.15), value: color)

            VStack(alignment: .leading, spacing: 10) {
                LXSectionLabel(text: String(localized: "Цвет"))
                HStack(spacing: 14) {
                    ForEach(NoteColor.allCases) { item in swatch(item) }
                }
            }

            LXField(label: String(localized: "Описание"), hint: String(localized: "Можно оставить пустым")) {
                TextField("О чём эта заметка", text: $text, axis: .vertical)
                    .scaledFont(size: 16)
                    .foregroundStyle(Color.brandDark)
                    .lineLimit(1...4)
                    .focused($isEditing)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .background(Color.brandBackground.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func swatch(_ item: NoteColor) -> some View {
        let isOn = item == color
        return Button {
            color = item
            Haptics.tap()
        } label: {
            Circle()
                .fill(item.color)
                .frame(width: 38, height: 38)
                .overlay {
                    if isOn {
                        Image(systemName: "checkmark")
                            .scaledFont(size: 15, weight: .bold)
                            .foregroundStyle(.black.opacity(0.7))
                    }
                }
                .padding(3)
                .overlay(Circle().stroke(isOn ? Color.brandDark : Color.clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension NoteColor {
    var color: Color {
        switch self {
        case .yellow: Color(red: 0.98, green: 0.82, blue: 0.24)
        case .green: Color(red: 0.49, green: 0.80, blue: 0.47)
        case .blue: Color(red: 0.44, green: 0.70, blue: 0.96)
        case .pink: Color(red: 0.95, green: 0.42, blue: 0.42)
        case .purple: Color(red: 0.70, green: 0.58, blue: 0.95)
        }
    }

    /// Подложка под текстом: заметная, но буквы читаются и на светлом, и на тёмном фоне
    var highlight: Color { color.opacity(0.45) }

    /// Цвет для новой заметки: последний выбранный, сначала — жёлтый
    static var last: NoteColor {
        UserDefaults.standard.string(forKey: lastKey).flatMap(NoteColor.init(rawValue:)) ?? .yellow
    }
}

/// Подсветка заметки в тексте: символы абзаца и цвет
struct NoteMark: Equatable {
    let range: NSRange
    let color: Color
    /// Какой это цвет маркера — на нём галочка в карточке выделения; nil — заметка из старой версии, без цвета
    var noteColor: NoteColor?
    var style: NoteStyle = .fill
    /// Линия подчёркивания — сам цвет, без прозрачности подложки
    var lineColor: Color = .clear

    /// Маркер на кусок текста: заливка — подложкой, подчёркивание — линией.
    /// Волну текст iOS рисовать не умеет — её кладёт слой WavyUnderlines поверх страницы
    func apply(to text: inout AttributedSubstring) {
        switch style {
        case .fill: text.backgroundColor = color
        case .underline: text.underlineStyle = Text.LineStyle(pattern: .solid, color: lineColor)
        case .wavy: break
        }
    }
}

/// Волнистые линии маркера под строками текста; места строк — из раскладки TextKit (ReaderPageLayout.underlines).
/// Середина волны — на 2 точки ниже, чем легла бы обычная линия подчёркивания этого шрифта
struct WavyUnderlines: View {
    let lines: [(from: CGFloat, to: CGFloat, y: CGFloat, color: Color)]
    let font: UIFont

    var body: some View {
        let size = font.pointSize
        let below = -CTFontGetUnderlinePosition(font as CTFont) + 2
        Canvas { context, _ in
            let height = max(size * 0.08, 1.4)
            let step = max(size * 0.2, 3.5)
            for line in lines {
                let y = line.y + below
                var path = Path()
                var x = line.from
                var up = true
                path.move(to: CGPoint(x: x, y: y))
                while x < line.to {
                    let next = min(x + step, line.to)
                    path.addQuadCurve(to: CGPoint(x: next, y: y), control: CGPoint(x: (x + next) / 2, y: up ? y - height * 2 : y + height * 2))
                    x = next
                    up.toggle()
                }
                context.stroke(path, with: .color(line.color), style: StrokeStyle(lineWidth: max(size * 0.07, 1.3), lineCap: .round))
            }
        }
        .allowsHitTesting(false)
    }
}

extension BookNote {
    /// Подложка в тексте книги; у старых заметок без цвета — как было
    var highlight: Color { noteColor?.highlight ?? Color.brandTint.opacity(0.28) }
}
