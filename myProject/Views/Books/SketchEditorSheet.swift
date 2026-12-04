import SwiftUI
import PencilKit

/// Рукописная заметка: большой лист для рисования пальцем, сверху — фраза из книги, к которой он привязан.
/// Одно окно и для новой заметки (читалка), и для правки (значок на полях, вкладка «Заметки»)
struct SketchEditorSheet: View {
    let quote: String
    /// Уже нарисованное (правка); nil — новый лист
    let initial: Data?
    /// Нарисованное; пустой лист у старой заметки — удалить её
    let onSave: (PKDrawing) -> Void
    /// «Удалить» — только у сохранённой заметки
    var onDelete: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var controller = InkController()
    @State private var drawing = PKDrawing()
    @State private var isLoaded = false
    @State private var isConfirmingDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LXNavBar(title: "От руки") {
                LXTextButton(title: "Отмена", isMuted: true) { dismiss() }
            } trailing: {
                LXTextButton(title: "Сохранить") {
                    // Последний штрих мог ещё не дойти до drawing
                    controller.flush()
                    onSave(drawing)
                    dismiss()
                }
            }
            .padding(.horizontal, -8)

            if !quote.isEmpty {
                Text(String(quote.prefix(220)))
                    .scaledFont(size: 16, design: .serif)
                    .foregroundStyle(Color.brandMuted)
                    .lineLimit(3)
            }

            if isLoaded {
                InkCanvasView(drawing: drawing, key: "sketch", isEditing: true, controller: controller) { drawing = $0 }
                    .background(Color.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.brandBorder, lineWidth: 1))
            } else {
                Color.cardBackground
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }

            InkToolsBar(controller: controller, textColor: .brandDark, onDone: nil)
                .padding(.horizontal, -12)
            HStack {
                InkColorRow(controller: controller, textColor: .brandDark, size: 26)
                Spacer(minLength: 8)
                if onDelete != nil {
                    Button { isConfirmingDelete = true } label: {
                        Image(systemName: "trash")
                            .scaledFont(size: 18)
                            .foregroundStyle(Color.red)
                            .frame(width: 40, height: 40)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Удалить заметку")
                }
            }
            .padding(.bottom, 8)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .background(Color.brandBackground.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        // Случайный свайп вниз не должен терять рисунок
        .interactiveDismissDisabled(controller.canUndo)
        .onAppear {
            guard !isLoaded else { return }
            if let initial, let saved = try? PKDrawing(data: initial) { drawing = saved }
            isLoaded = true
        }
        .lxDialog("Удалить рукописную заметку?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                onDelete?()
                dismiss()
            }
            Button("Отмена", role: .cancel) {}
        }
    }
}

/// Миниатюра рукописной заметки: рисунок целиком, в цветах текущей темы
struct SketchThumbnail: View {
    let data: Data
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if let image = Self.image(data, dark: colorScheme == .dark, scale: displayScale) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
        } else {
            Image(systemName: "scribble")
                .scaledFont(size: 22)
                .foregroundStyle(Color.brandMuted)
        }
    }

    static func image(_ data: Data, dark: Bool, scale: CGFloat) -> UIImage? {
        guard let drawing = try? PKDrawing(data: data), !drawing.strokes.isEmpty else { return nil }
        var image: UIImage?
        // PencilKit берёт цвета по текущей теме: тёмные чернила в тёмной теме — светлые
        UITraitCollection(userInterfaceStyle: dark ? .dark : .light).performAsCurrent {
            image = drawing.image(from: drawing.bounds.insetBy(dx: -8, dy: -8), scale: scale)
        }
        return image
    }
}
