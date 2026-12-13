import SwiftUI
import PencilKit

/// Рукописная заметка по холсту: сверху — удалить, отменить, повторить, «Готово»; карточка с фразой из книги и «К месту ›»;
/// лист в точку; внизу — та же панель инструментов, что на страницах (без стрелок листания).
/// Одно окно и для новой заметки (читалка), и для правки (значок на полях, «Закладки и заметки»)
struct SketchEditorSheet: View {
    let quote: String
    /// Уже нарисованное (правка); nil — новый лист
    let initial: Data?
    /// Книга · глава — над фразой
    var place = ""
    /// Нарисованное; пустой лист у старой заметки — удалить её
    let onSave: (PKDrawing) -> Void
    /// «Удалить» — только у сохранённой заметки
    var onDelete: (() -> Void)?
    /// «К месту ›» — открыть книгу там, где заметка; лист перед этим сохраняется и закрывается
    var onGoTo: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var controller = InkController()
    @State private var drawing = PKDrawing()
    @State private var isLoaded = false
    @State private var isConfirmingDelete = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if !quote.isEmpty || !place.isEmpty { quoteCard }
            sheet
                .padding(.horizontal, 16)
                .padding(.top, 10)
            InkToolPanel(controller: controller)
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 8)
        }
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
        .lxDialog(String(localized: "Удалить рукописную заметку?"), isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                onDelete?()
                dismiss()
            }
            Button("Отмена", role: .cancel) {}
        }
    }

    private var topBar: some View {
        HStack(spacing: 0) {
            if onDelete != nil {
                Button { isConfirmingDelete = true } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 19))
                        .foregroundStyle(Color.brandMuted)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Удалить заметку")
            }
            Spacer(minLength: 8)
            InkUndoButtons(controller: controller, color: .brandDark)
            InkDoneButton { save() }
                .padding(.leading, 6)
        }
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .padding(.top, 16)
    }

    private var quoteCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(place)
                    .scaledFont(size: 12, weight: .medium)
                    .foregroundStyle(Color.brandMuted)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if onGoTo != nil {
                    Button {
                        save()
                        onGoTo?()
                    } label: {
                        Text("К месту ›")
                            .scaledFont(size: 13, weight: .semibold)
                            .foregroundStyle(Color.brandScale4)
                            .frame(minHeight: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Открыть книгу на месте заметки")
                }
            }
            if !quote.isEmpty {
                Text(String(quote.prefix(220)))
                    .italic()
                    .scaledFont(size: 17, design: .serif)
                    .foregroundStyle(Color.brandDark)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 14)
        .background(Color.brandFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    /// Лист в точку: точки помогают держать строку и размер, но не спорят с рисунком
    private var sheet: some View {
        ZStack {
            Color.cardBackground
            Canvas { context, size in
                let dot = Color.brandDark.opacity(0.16)
                for x in stride(from: 9.0, to: size.width, by: 18) {
                    for y in stride(from: 9.0, to: size.height, by: 18) {
                        context.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(dot))
                    }
                }
            }
            .allowsHitTesting(false)
            if isLoaded {
                InkCanvasView(drawing: drawing, key: "sketch", isEditing: true, controller: controller) { drawing = $0 }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.brandDark.opacity(0.12), lineWidth: 1))
    }

    private func save() {
        // Последний штрих мог ещё не дойти до drawing
        controller.flush()
        onSave(drawing)
        dismiss()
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
