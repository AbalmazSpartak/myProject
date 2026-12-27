import SwiftUI

// Части страницы книги под карточкой места: плитки, описание, сведения, группа и теги, нижняя панель

/// Заголовок раздела: «О книге», «Озвучка», «Сведения»
struct BookSectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .scaledFont(size: AppDesign.isSketch ? 24 : 20, weight: .semibold, design: AppDesign.isSketch ? .rounded : .serif)
            .foregroundStyle(Color.brandDark)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Раздел: заголовок и содержимое под ним
struct BookSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            BookSectionTitle(text: title)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Карточка страницы книги: как LXCard, но в тёмной теме без обводки — тёмная карточка видна и так
struct BookPanel<Content: View>: View {
    var radius: CGFloat = 20
    @ViewBuilder var content: Content

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(Color.cardBackground, in: shape)
            .overlay(shape.stroke(AppDesign.isSketch || colorScheme == .dark ? Color.clear : Color.brandBorder, lineWidth: 1))
            .sketchFrame(AppDesign.isSketch, radius: radius, shadow: NewStyle.blue, offset: 3)
    }
}

// MARK: - Плитки

/// Главы, пометки, герои и поиск — в одно нажатие. Крупный текст — по две в ряд
struct BookPageTiles: View {
    enum Tile: CaseIterable, Identifiable {
        case chapters, marks, names, search
        var id: Self { self }

        var icon: String {
            switch self {
            case .chapters: "list.bullet"
            case .marks: "square.and.pencil"
            case .names: "person.2"
            case .search: "magnifyingglass"
            }
        }
    }

    /// nil — текст книги ещё разбирается: плитки видны, но пока не нажимаются
    let chapters: Int?
    let marks: Int
    var isLarge = false
    let onTap: (Tile) -> Void

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: isLarge ? 2 : 4)
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(Tile.allCases) { tile in
                Button {
                    Haptics.tap()
                    onTap(tile)
                } label: { label(tile) }
                    .buttonStyle(.plain)
            }
        }
        .disabled(chapters == nil)
    }

    private func label(_ tile: Tile) -> some View {
        let layout = isLarge ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 7))
        return BookPanel(radius: 17) {
            layout {
                Image(systemName: tile.icon)
                    .scaledFont(size: 21, weight: .medium)
                    .foregroundStyle(AppDesign.isSketch ? Color.brandDark : Color.brandTint)
                    // Значки разной высоты: подписи под ними — на одной линии
                    .frame(height: 25)
                    .accessibilityHidden(true)
                Text(title(tile))
                    .scaledFont(size: 13, weight: .medium)
                    .foregroundStyle(Color.brandDark)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(.horizontal, isLarge ? 10 : 4)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: isLarge ? 60 : 72)
        }
        .contentShape(Rectangle())
    }

    private func title(_ tile: Tile) -> String {
        switch tile {
        case .chapters: chapters.map(BookCounts.chapters) ?? String(localized: "Главы")
        case .marks: marks > 0 ? BookCounts.marks(marks) : String(localized: "Пометки")
        case .names: String(localized: "Герои")
        case .search: String(localized: "Поиск")
        }
    }
}

// MARK: - Описание

/// Описание книги: пять строк и «Ещё»; нажатие открывает целиком
struct BookAboutText: View {
    let text: String

    @State private var isExpanded = false
    /// Высота видимого текста и текста целиком: «Ещё» — только если он не поместился
    @State private var shownHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0

    private var isCut: Bool { fullHeight > shownHeight + 1 }
    private var linkColor: Color { AppDesign.isSketch ? .brandDark : .brandTint }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            styledText
                .lineLimit(isExpanded ? nil : 5)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shownHeight = $0 }
                .background {
                    styledText
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                        .hidden()
                }
                .overlay(alignment: .bottomTrailing) {
                    if isCut {
                        Text("Ещё")
                            .scaledFont(size: 16, weight: .semibold)
                            .foregroundStyle(linkColor)
                            .padding(.leading, 46)
                            .background {
                                LinearGradient(stops: [.init(color: Color.brandBackground.opacity(0), location: 0),
                                                       .init(color: Color.brandBackground, location: 0.5)],
                                               startPoint: .leading, endPoint: .trailing)
                            }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { toggle() }
                .accessibilityAddTraits(isCut ? .isButton : [])
                .accessibilityHint(isCut ? "Показать целиком" : "")
            if isExpanded {
                Button("Свернуть", action: toggle)
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(linkColor)
                    .buttonStyle(.plain)
                    .frame(minHeight: 32)
            }
        }
    }

    private var styledText: some View {
        Text(text)
            .scaledFont(size: 16)
            .lineSpacing(4)
            .foregroundStyle(Color.brandDark)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toggle() {
        guard isCut || isExpanded else { return }
        withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
    }
}

// MARK: - Сведения

/// Справка: слева название, справа значение, между строками — тонкие линии
struct BookFactsCard: View {
    struct Fact: Identifiable {
        let title: String
        let value: String
        var id: String { title }
    }

    let facts: [Fact]

    var body: some View {
        BookPanel {
            VStack(spacing: 0) {
                ForEach(facts) { fact in
                    if fact.id != facts.first?.id { LXDivider() }
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            title(fact)
                            Spacer(minLength: 0)
                            value(fact)
                        }
                        // Не поместилось в строку — значение под названием
                        VStack(alignment: .leading, spacing: 2) {
                            title(fact)
                            value(fact)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 11)
                    .accessibilityElement(children: .combine)
                }
            }
            .scaledFont(size: 16)
            .padding(.horizontal, 16)
            .padding(.vertical, 2)
        }
    }

    private func title(_ fact: Fact) -> some View {
        Text(fact.title).foregroundStyle(Color.brandDark)
    }

    private func value(_ fact: Fact) -> some View {
        Text(fact.value).foregroundStyle(Color.brandMuted)
    }
}

// MARK: - Группа и теги

/// Своя группа и теги книги; нажатие — окно «Группа и теги»
struct BookLabelChips: View {
    let group: String
    let tags: [String]
    let onEdit: () -> Void

    var body: some View {
        FlowLayout(spacing: 8, centered: false) {
            if !group.isEmpty {
                chip(group, systemImage: "folder")
                    .accessibilityLabel("Группа: \(group)")
            }
            ForEach(tags, id: \.self) { tag in
                chip(tag, systemImage: "tag")
                    .accessibilityLabel("Тег: \(tag)")
            }
            Button(action: onEdit) {
                Label("Добавить", systemImage: "plus")
                    .labelStyle(BookChipLabelStyle())
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(AppDesign.isSketch ? Color.brandDark : Color.brandTint)
                    .padding(.horizontal, 6)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Добавить группу и теги")
        }
    }

    private func chip(_ text: String, systemImage: String) -> some View {
        Button(action: onEdit) {
            Label(text, systemImage: systemImage)
                .labelStyle(BookChipLabelStyle())
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(AppDesign.isSketch ? Color.brandDark : Color.brandOnSoft)
                .lineLimit(1)
                .padding(.horizontal, 13)
                .frame(minHeight: 34)
                .background(AppDesign.isSketch ? NewStyle.pastels[1] : Color.brandAccent, in: Capsule())
                .sketchFrame(AppDesign.isSketch, radius: 17, offset: 2)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Поменять группу и теги книги")
    }
}

/// Значок и слово вплотную: у обычного Label промежуток слишком широкий
private struct BookChipLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.scaledFont(size: 12, weight: .semibold)
            configuration.title
        }
    }
}

// MARK: - Нижняя панель

/// «Продолжить» и «Плеер» — внизу экрана, пока страница листается под ними.
/// «Стекло» — плавающая стеклянная панель, «Классический» и «Скетч» — плашка во всю ширину
struct BookActionBar: View {
    struct Action {
        let title: String
        let icon: String
        let perform: () -> Void
    }

    let main: Action
    var second: Action?

    /// Просвет над панелью: текст под неё уходит плавно, а не обрывается
    private static let fade: CGFloat = 42

    var body: some View {
        if AppDesign.isGlass {
            buttons
                .padding(8)
                .glassSurface(.regular, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                .padding(.horizontal, 12)
                .padding(.bottom, 2)
                .frame(maxWidth: PadLayout.columnWidth)
                .frame(maxWidth: .infinity)
                .background(alignment: .bottom) { fade }
        } else {
            buttons
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 6)
                .frame(maxWidth: PadLayout.columnWidth)
                .frame(maxWidth: .infinity)
                .background(Color.cardBackground.ignoresSafeArea(edges: .bottom))
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(AppDesign.isSketch ? NewStyle.outline.opacity(0.7) : Color.brandMuted.opacity(0.25))
                        .frame(height: AppDesign.isSketch ? NewStyle.lineWidth : 0.5)
                }
        }
    }

    private var fade: some View {
        LinearGradient(stops: [.init(color: Color.brandBackground.opacity(0), location: 0),
                               .init(color: Color.brandBackground.opacity(0.52), location: 0.12),
                               .init(color: Color.brandBackground.opacity(0.88), location: 0.24),
                               .init(color: Color.brandBackground, location: 0.34)],
                       startPoint: .top, endPoint: .bottom)
            .padding(.top, -Self.fade)
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
    }

    private var buttons: some View {
        BookBarLayout(spacing: 8) {
            button(main, isMain: true)
            if let second { button(second, isMain: false) }
        }
        .buttonStyle(.plain)
    }

    private func button(_ action: Action, isMain: Bool) -> some View {
        Button {
            Haptics.tap()
            action.perform()
        } label: {
            if AppDesign.isSketch {
                NewButtonLabel(title: action.title, systemImage: action.icon, isMain: isMain)
                    .padding(.trailing, 3)
                    .padding(.bottom, 3)
            } else {
                let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
                HStack(spacing: 9) {
                    Image(systemName: action.icon).scaledFont(size: 19, weight: .medium)
                    Text(action.title).lineLimit(1).minimumScaleFactor(BookBarLayout.scale)
                }
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(isMain ? Color.brandOnButton : Color.brandButton)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(isMain ? Color.brandButton : Color.cardBackground, in: shape)
                .overlay { if !isMain { shape.strokeBorder(Color.brandButton, lineWidth: 1.5) } }
                .contentShape(shape)
            }
        }
    }
}

/// Две кнопки в ряд, главная чуть шире; не помещаются (очень крупный текст) — друг под другом
private struct BookBarLayout: Layout {
    var spacing: CGFloat
    /// Во сколько раз главная кнопка шире второй
    private let ratio: CGFloat = 1.18
    /// Насколько подписи можно уменьшить, чтобы кнопки остались в одном ряду
    static let scale: CGFloat = 0.85

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width } + spacing
        let sizes = frames(width: width, subviews: subviews)
        return CGSize(width: width, height: sizes.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        guard subviews.count == 2 else {
            var y: CGFloat = 0
            return ideal.map { size in
                defer { y += size.height + spacing }
                return CGRect(x: 0, y: y, width: width, height: size.height)
            }
        }
        let second = (width - spacing) / (1 + ratio), main = width - spacing - second
        let height = max(ideal[0].height, ideal[1].height)
        if ideal[0].width * Self.scale <= main, ideal[1].width * Self.scale <= second {
            return [CGRect(x: 0, y: 0, width: main, height: height), CGRect(x: main + spacing, y: 0, width: second, height: height)]
        }
        return [CGRect(x: 0, y: 0, width: width, height: height), CGRect(x: 0, y: height + spacing, width: width, height: height)]
    }
}
