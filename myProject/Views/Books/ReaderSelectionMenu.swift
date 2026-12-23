import SwiftUI

/// Меню у выделенного текста: сверху ряд значков (копировать, маркер или корзина, заметка, поиск, толкование, перевод,
/// озвучка, ещё), снизу — вид маркера и цвет. Стиль и цвет сразу красят выделенное и запоминаются.
/// «Перевести» открывает прежнюю панель внизу экрана (ReaderLookupPanel)
struct ReaderSelectionMenu: View {
    let layout: ReaderPageLayout
    let selected: NSRange
    /// Заметки главы: по ним видно, закрашено ли выделенное
    let noted: [Int: [NoteMark]]
    let language: String
    /// Маркер: выделенный текст, абзац главы, место в нём, цвет и вид
    let onHighlight: (String, Int, NSRange, NoteColor, NoteStyle) -> Void
    let onRemoveHighlight: (Int, NSRange) -> Void
    let onNote: (String, Int, NSRange) -> Void
    var onSketch: ((String, Int, NSRange) -> Void)?
    let onSearch: (String) -> Void
    let onTranslate: () -> Void
    let onClose: () -> Void

    /// Высота меню — по ней читалка решает, ставить его под выделением или над ним
    static let height: CGFloat = 99

    /// Нижний ряд (вид и цвет маркера): на 40% ниже ряда значков (44 + 8 отступов) и ещё +10%
    private static let rowHeight: CGFloat = 34

    @AppStorage(NoteColor.lastKey) private var colorRaw = NoteColor.yellow.rawValue
    @AppStorage(NoteStyle.lastKey) private var styleRaw = NoteStyle.fill.rawValue
    @State private var definedWord: DefinedWord?
    @State private var googlePage: GooglePage?

    private var color: NoteColor { NoteColor(rawValue: colorRaw) ?? .yellow }
    private var style: NoteStyle { NoteStyle(rawValue: styleRaw) ?? .fill }
    private var text: String { layout.string(selected) }
    private var part: (paragraph: Int, range: NSRange)? { layout.firstParagraphPart(of: selected) }
    private var isEnglish: Bool { language == BookLanguage.english }

    private var isHighlighted: Bool {
        guard let part else { return false }
        return noted[part.paragraph]?.contains { NSIntersectionRange($0.range, part.range).length > 0 } ?? false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            actions
            HStack(spacing: 6) {
                ForEach(NoteStyle.allCases) { item in
                    styleButton(item)
                }
                Spacer(minLength: 4)
                colors
            }
        }
        .sheet(item: $definedWord) { defined in
            SystemDefinitionView(term: defined.term)
                .ignoresSafeArea()
        }
        .sheet(item: $googlePage) { page in
            SafariSheet(url: page.url)
                .ignoresSafeArea()
        }
    }

    // MARK: - Ряд действий

    private var actions: some View {
        HStack(spacing: 0) {
            action("doc.on.doc", String(localized: "Копировать")) {
                UIPasteboard.general.string = text
                onClose()
            }
            if isHighlighted {
                action("trash", String(localized: "Убрать выделение")) {
                    if let part { onRemoveHighlight(part.paragraph, part.range) }
                }
            } else {
                action("highlighter", String(localized: "Маркер")) { highlight() }
            }
            action("square.and.pencil", String(localized: "Заметка")) {
                if let part { onNote(text, part.paragraph, part.range) }
                onClose()
            }
            action("magnifyingglass", String(localized: "Поиск по книге")) {
                onSearch(text.trimmingCharacters(in: .whitespacesAndNewlines))
                onClose()
            }
            action("character.book.closed", String(localized: "Толкование")) {
                definedWord = DefinedWord(term: text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)))
            }
            action("translate", String(localized: "Перевести"), action: onTranslate)
            action("headphones", String(localized: "Озвучить")) { speak() }
            more
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 4)
        // «Стекло» — обычная стеклянная панель с тоном страницы
        .glassOr(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous)) {
            $0.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.black.opacity(0.08), lineWidth: 1))
                .shadow(color: .black.opacity(0.15), radius: 10, y: 3)
        }
    }

    /// «Ещё»: Google Переводчик (фраза), рукописная заметка, «Поделиться»
    private var more: some View {
        Menu {
            if isEnglish, TranslationTarget.canTranslateEnglish {
                Button {
                    if let url = ReaderSelectionPanel.googleTranslateURL(text) { googlePage = GooglePage(url: url) }
                } label: {
                    Label("Google", systemImage: "globe")
                }
            }
            if let onSketch {
                Button {
                    if let part { onSketch(text, part.paragraph, part.range) }
                    onClose()
                } label: {
                    Label("Нарисовать", systemImage: "pencil.and.scribble")
                }
            }
            Button {
                ReaderSelectionActions.share(text)
                onClose()
            } label: {
                Label("Поделиться", systemImage: "square.and.arrow.up")
            }
        } label: {
            icon("wrench.adjustable")
        }
        .accessibilityLabel("Ещё")
    }

    private func action(_ name: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            icon(name)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .scaledFont(size: 21)
            .foregroundColor(.primary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
    }

    // MARK: - Вид и цвет маркера

    private func styleButton(_ item: NoteStyle) -> some View {
        let isOn = item == style
        return Button {
            styleRaw = item.rawValue
            highlight()
        } label: {
            ZStack {
                if !AppDesign.isGlass { Circle().fill(.regularMaterial) }
                // «Стекло»: край — у стекла, кольцо — только у выбранного вида
                Circle().stroke(isOn ? Color.primary.opacity(0.8) : AppDesign.isGlass ? Color.clear : Color.black.opacity(0.08), lineWidth: isOn ? 2 : 1)
                styleSample(item)
            }
            .frame(width: Self.rowHeight, height: Self.rowHeight)
            .glassOr(.thin, in: Circle()) { $0.shadow(color: .black.opacity(0.12), radius: 6, y: 2) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    @ViewBuilder
    private func styleSample(_ item: NoteStyle) -> some View {
        let letter = Text("A").font(.system(size: 14, weight: .semibold)).foregroundColor(.primary)
        switch item {
        case .fill:
            letter
                .frame(width: 20, height: 20)
                .background(RoundedRectangle(cornerRadius: 3).fill(color.color))
        case .underline:
            letter.overlay(alignment: .bottom) {
                Rectangle().fill(color.color).frame(width: 13, height: 2).offset(y: 3)
            }
        case .wavy:
            letter.overlay(alignment: .bottom) {
                Wave().stroke(color.color, lineWidth: 1.5).frame(width: 13, height: 3).offset(y: 4)
            }
        }
    }

    private var colors: some View {
        HStack(spacing: 6) {
            ForEach(NoteColor.allCases) { item in
                Button {
                    colorRaw = item.rawValue
                    highlight()
                } label: {
                    Circle()
                        .fill(item.color)
                        .frame(width: 22, height: 22)
                        .overlay {
                            if item == color {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.black.opacity(0.8))
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.name)
                .accessibilityAddTraits(item == color ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
        .frame(height: Self.rowHeight)
        .glassOr(.thin, in: Capsule()) {
            $0.background(.regularMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.black.opacity(0.08), lineWidth: 1))
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        }
    }

    private func highlight() {
        guard let part else { return }
        onHighlight(text, part.paragraph, part.range, color, style)
    }

    private func speak() {
        ReaderSelectionActions.speak(text, language: language)
    }
}

/// Волнистая линия для значка «волнистое подчёркивание»
nonisolated private struct Wave: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let step = rect.width / 4
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        for index in 0..<4 {
            let x = rect.minX + step * CGFloat(index)
            path.addQuadCurve(to: CGPoint(x: x + step, y: rect.midY),
                              control: CGPoint(x: x + step / 2, y: index.isMultiple(of: 2) ? rect.minY : rect.maxY))
        }
        return path
    }
}
