import SwiftUI

/// Вкладки окна «Содержание»
enum ReaderContentsTab: String, CaseIterable, Identifiable {
    case chapters, marks, names

    var id: String { rawValue }

    var title: String {
        switch self {
        case .chapters: String(localized: "Главы")
        case .marks: String(localized: "Пометки")
        case .names: String(localized: "Герои и места")
        }
    }
}

/// «Содержание» в читалке — всё, чтобы найти место в книге: поиск всегда сверху, под ним главы, пометки, герои и места.
/// Начали искать — вместо вкладок найденное. Макет — design/stream-reader-menu
struct ReaderContentsSheet: View {
    let book: Book
    let chapters: [BookChapter]
    let numbering: ChapterNumbering
    let currentChapter: Int
    /// Самый дальний прочитанный абзац книги: герои после него не показываются
    let position: Int
    /// Режим «Страницы»; в прокрутке слово подсвечивается во всей главе
    let isPaged: Bool
    @Binding var tab: ReaderContentsTab
    @Binding var query: String
    @Binding var names: [BookName]?
    let onChapter: (Int) -> Void
    /// Открыть место пометки: абзац книги и место в нём
    let onMark: (Int, Int) -> Void
    let onSketch: (UUID) -> Void
    /// Первое упоминание героя
    let onPlace: (BookSearchResult) -> Void
    /// Найденное поиском
    let onResult: (BookSearchResult) -> Void
    /// Слово для подсветки на странице; пустое — подсветку снять
    let onPageSearch: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var detent = Self.standardDetent
    /// Искать не по всей книге, а подсветить слово на открытой странице
    @State private var searchesPage = false
    @State private var filter = MarksFilter.all
    @State private var places: MarksPlaces?
    @FocusState private var isSearchFocused: Bool

    private static let standardDetent = PresentationDetent.fraction(0.78)

    private var searchText: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var accent: Color { AppDesign.isSketch ? .brandDark : .brandTint }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                searchField
                if searchText.isEmpty {
                    SettingsSegments(options: ReaderContentsTab.allCases.map { ($0, $0.title) }, selection: $tab)
                } else {
                    SettingsSegments(options: [(false, String(localized: "По книге")),
                                               (true, isPaged ? String(localized: "На странице") : String(localized: "В главе"))],
                                     selection: $searchesPage)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 24)
            .padding(.bottom, 10)
            .frame(maxWidth: PadLayout.columnWidth)
            content
                .frame(maxWidth: PadLayout.columnWidth, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // «Стекло» — лист из плотного стекла, тон — из темы приложения
        .glassSheetBackground(Color.brandBackground)
        .environment(\.glassPageTone, nil)
        .presentationDetents([Self.standardDetent, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(24)
        // Клавиатура закрывает половину окна — под найденное нужен весь экран
        .onChange(of: isSearchFocused) { _, isOn in if isOn { detent = .large } }
        .onChange(of: searchesPage) { _, isOn in if !isOn { onPageSearch("") } }
        .task(id: "\(searchesPage)|\(query)") {
            guard searchesPage else { return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            onPageSearch(searchText)
        }
    }

    @ViewBuilder
    private var content: some View {
        if searchText.isEmpty {
            switch tab {
            case .chapters: chapterList
            case .marks: marks
            case .names: nameList
            }
        } else if searchesPage {
            pageSearch
        } else {
            BookSearchList(chapters: chapters, query: query, numbering: numbering) { result in
                onResult(result)
                dismiss()
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
    }

    // MARK: - Поиск

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .scaledFont(size: 17)
                .foregroundStyle(Color.brandMuted)
                .accessibilityHidden(true)
            TextField("Найти слово или фразу", text: $query)
                .scaledFont(size: 16)
                .foregroundStyle(Color.brandDark)
                .focused($isSearchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit { if searchesPage { dismiss() } }
            if !query.isEmpty {
                Button {
                    query = ""
                    searchesPage = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .scaledFont(size: 17)
                        .foregroundStyle(Color.brandMuted)
                        .frame(width: 34, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Очистить поиск")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, query.isEmpty ? 14 : 6)
        .frame(minHeight: 48)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(AppDesign.isSketch ? Color.clear : Color.brandBorder, lineWidth: 1))
        .sketchFrame(AppDesign.isSketch, radius: 14, shadow: NewStyle.blue, offset: 3)
    }

    private var pageSearch: some View {
        VStack(spacing: 16) {
            Text(isPaged ? "Слово подсветится на странице и останется на ней при листании. Уберёте его кнопкой внизу."
                         : "Слово подсветится во всей главе. Уберёте его кнопкой внизу.")
                .scaledFont(size: 15)
                .foregroundStyle(Color.brandMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
            LXButton(title: String(localized: "Показать"), systemImage: "text.magnifyingglass") {
                onPageSearch(searchText)
                dismiss()
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    // MARK: - Главы

    private var chapterList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                BookPanel(radius: SettingsStyle.radius) {
                    LazyVStack(spacing: 0) {
                        ForEach(chapters.indices, id: \.self) { index in
                            chapterRow(index).id(index)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: SettingsStyle.radius, style: .continuous))
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .onAppear {
                // Первые главы видны и так; дальше — открываем на текущей
                if currentChapter > 5 { proxy.scrollTo(currentChapter, anchor: .center) }
            }
        }
    }

    private func chapterRow(_ index: Int) -> some View {
        let isCurrent = index == currentChapter
        return Button {
            Haptics.tap()
            onChapter(index)
            dismiss()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(numbering.listTitle(for: index, title: chapters[index].title))
                    .scaledFont(size: 17, weight: isCurrent ? .semibold : .regular, design: .serif)
                    .foregroundStyle(isCurrent ? accent : Color.brandDark)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isCurrent {
                    Text("вы здесь")
                        .scaledFont(size: 13)
                        .foregroundStyle(accent)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .frame(minHeight: 46)
            // «Скетч»: текущая глава — жёлтой плашкой
            .background(isCurrent && AppDesign.isSketch ? NewStyle.yellow.opacity(0.55) : Color.clear)
            .overlay(alignment: .top) { if index > 0 { LXDivider().padding(.leading, 16) } }
        }
        .buttonStyle(.sheet)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: - Пометки

    private var marks: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(MarksFilter.allCases) { item in
                        LXChip(title: item.title, isOn: filter == item) { filter = item }
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollClipDisabled()
            if MarkItem.items(of: book, filter: filter).isEmpty {
                let text = filter.placeholder
                TabPlaceholder(icon: text.icon, title: text.title, text: text.text)
            } else {
                ScrollView {
                    MarksList(books: [book], places: places.map { [book.id: $0] } ?? [:], filter: filter, isCarded: true,
                              onOpen: { _, paragraph, location in
                                  onMark(paragraph, location)
                                  dismiss()
                              },
                              onOpenSketch: { _, sketch in
                                  onSketch(sketch.id)
                                  dismiss()
                              })
                        .padding(.bottom, 24)
                }
            }
        }
        .task {
            guard places == nil else { return }
            let chapters = chapters
            places = await Task.detached(priority: .userInitiated) { MarksPlaces(chapters: chapters) }.value
        }
    }

    // MARK: - Герои и места

    private var nameList: some View {
        let seen = BookNames.seen(names ?? [], upTo: position)
        return Group {
            if names == nil {
                ProgressView("Ищу имена…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if seen.isEmpty {
                TabPlaceholder(icon: "person.2", title: String(localized: "Пока нет имён"), text: String(localized: "Имена появятся по мере чтения."))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        BookPanel(radius: SettingsStyle.radius) {
                            LazyVStack(spacing: 0) {
                                ForEach(seen, id: \.name.id) { item in
                                    nameRow(item.name, count: item.count)
                                        .overlay(alignment: .top) { if item.name.id != seen.first?.name.id { LXDivider().padding(.leading, 16) } }
                                }
                            }
                        }
                        SettingsNote(text: String(localized: "Только те, кто уже встретился вам в книге. Дальше того места, где вы читаете, ничего не показываем."))
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                }
            }
        }
        .task {
            guard names == nil else { return }
            let chapters = chapters
            names = await Task.detached(priority: .userInitiated) { BookNames.find(in: chapters) }.value
        }
    }

    private func nameRow(_ name: BookName, count: Int) -> some View {
        HStack(spacing: 4) {
            Button {
                Haptics.tap()
                onPlace(BookSearchResult(id: 0, chapter: name.first.chapter, paragraph: name.first.paragraph,
                                         range: name.first.range, snippet: AttributedString()))
                dismiss()
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(name.name)
                        .scaledFont(size: 17, weight: .semibold)
                        .foregroundStyle(Color.brandDark)
                    Text(firstMet(name, count: count))
                        .scaledFont(size: 14)
                        .foregroundStyle(Color.brandMuted)
                        .lineLimit(1)
                }
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.sheet)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            Button {
                Haptics.tap()
                query = name.name
            } label: {
                Image(systemName: "magnifyingglass")
                    .scaledFont(size: 18, weight: .medium)
                    .foregroundStyle(accent)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.sheet)
            .accessibilityLabel("Все места, где встречается «\(name.name)»")
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
    }

    /// «Упоминаний: 11 · впервые: глава 1»; у главы без номера — её название
    private func firstMet(_ name: BookName, count: Int) -> String {
        let chapter = name.first.chapter
        if numbering.numbers.indices.contains(chapter), let number = numbering.numbers[chapter] {
            return String(localized: "Упоминаний: \(count) · впервые: глава \(number)")
        }
        return String(localized: "Упоминаний: \(count) · впервые: \(numbering.name(for: chapter, title: chapters[safe: chapter]?.title ?? ""))")
    }
}
