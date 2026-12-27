import SwiftUI
import SwiftData
import PencilKit

/// Вкладка «Закладки» режима «Чтение»: закладки, заметки и рисунки из всех книг — тем же списком, что в читалке
/// («Закладки и заметки»): фильтр Все / Закладки / Заметки / Рисунки, по книгам и главам
struct ReaderBookmarksTab: View {
    /// Открытая рукописная заметка
    private struct SketchEntry: Identifiable {
        let book: Book
        let sketch: BookSketch
        var id: UUID { sketch.id }
    }

    @Environment(\.modelContext) private var modelContext
    @Query(filter: #Predicate<Book> { $0.bookmarksData != nil || $0.notesData != nil || $0.hasInk }, sort: \Book.title) private var allBooks: [Book]

    @State private var filter = MarksFilter.all
    /// nil — «Все книги»
    @State private var bookFilter: UUID?
    @State private var places: [UUID: MarksPlaces] = [:]
    @State private var openedBook: Book?
    @State private var openedSketch: SketchEntry?
    /// «К месту ›» в листе рукописной заметки: книга открывается, когда лист закрылся
    @State private var pendingPlace: (book: Book, paragraph: Int)?

    /// Книги, где есть что показать под выбранным фильтром
    private var books: [Book] {
        allBooks.filter { book in
            switch filter {
            case .all: true
            case .bookmarks: !book.bookmarks.isEmpty
            case .notes: !book.notes.isEmpty || book.hasInk
            case .drawings: book.hasInk
            }
        }
    }

    private var shownBooks: [Book] {
        books.filter { bookFilter == nil || $0.id == bookFilter }
    }

    private var isEmpty: Bool {
        shownBooks.allSatisfy { MarkItem.items(of: $0, filter: filter).isEmpty }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Закладки")
                        .scaledFont(size: AppDesign.isSketch ? 38 : 34, weight: .semibold, design: AppDesign.isSketch ? .rounded : .serif)
                        .foregroundStyle(Color.brandDark)
                    filterChips
                    if books.count > 1 { bookChips }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)

                if isEmpty {
                    let text = filter.placeholder
                    TabPlaceholder(icon: text.icon, title: text.title, text: text.text)
                } else {
                    ScrollView {
                        MarksList(books: shownBooks, places: places, filter: filter,
                                  onOpen: { book, paragraph, _ in open(book, at: paragraph) },
                                  onOpenSketch: { book, sketch in openedSketch = SketchEntry(book: book, sketch: sketch) })
                            .padding(.top, 8)
                            .padding(.bottom, 24)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.brandBackground.ignoresSafeArea())
            // Нижняя панель с тумблером режима — только на самой вкладке, внутри стека: открытая книга её не показывает
            .sketchTabBarInset()
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $openedBook) { book in
                BookReaderView(book: book)
                    .toolbar(.hidden, for: .navigationBar)
                    .toolbar(.hidden, for: .tabBar)
            }
            .task(id: allBooks.map(\.id)) { await loadPlaces() }
            .onChange(of: filter) { _, _ in bookFilter = nil }
            .sheet(item: $openedSketch, onDismiss: {
                guard let place = pendingPlace else { return }
                pendingPlace = nil
                open(place.book, at: place.paragraph)
            }) { entry in
                SketchEditorSheet(quote: entry.sketch.quote, initial: entry.sketch.drawing,
                                  place: placeLine(book: entry.book, paragraph: entry.sketch.paragraph),
                                  onSave: { saveSketch(entry, drawing: $0) },
                                  onDelete: { saveSketch(entry, drawing: nil) },
                                  onGoTo: { pendingPlace = (entry.book, entry.sketch.paragraph) })
                    .appThemedColorScheme()
            }
        }
    }

    // MARK: - Части

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(MarksFilter.allCases) { item in
                    LXChip(title: item.title, isOn: filter == item) { filter = item }
                }
            }
        }
        .scrollClipDisabled()
    }

    private var bookChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                LXChip(title: String(localized: "Все книги"), systemImage: "books.vertical", isOn: bookFilter == nil) { bookFilter = nil }
                ForEach(books) { book in
                    LXChip(title: DictionaryView.shortName(book.title, limit: 24), isOn: bookFilter == book.id) {
                        bookFilter = book.id
                    }
                }
            }
        }
        .scrollClipDisabled()
    }

    /// Книга · глава — над цитатой в листе рукописной заметки
    private func placeLine(book: Book, paragraph: Int) -> String {
        var parts = [DictionaryView.shortName(book.title, limit: 24)]
        if let place = places[book.id], let chapter = place.chapter(of: paragraph), place.titles.indices.contains(chapter) {
            parts.append(place.titles[chapter])
        }
        return parts.joined(separator: " · ")
    }

    private func open(_ book: Book, at paragraph: Int) {
        // Как «слушать с главы»: читалка открывается там, где отметка
        book.position = paragraph
        modelContext.saveReporting()
        openedBook = book
    }

    /// nil — удалить заметку
    private func saveSketch(_ entry: SketchEntry, drawing: PKDrawing?) {
        entry.book.updateSketch(entry.sketch.id, drawing: drawing)
        modelContext.saveReporting()
    }

    // MARK: - Данные

    /// Главы и текст книг с отметками: JSON книги разбирается один раз на книгу и в фоне
    private func loadPlaces() async {
        let pending = allBooks.filter { places[$0.id] == nil }.map { ($0.id, $0.chaptersData) }
        guard !pending.isEmpty else { return }
        let loaded = await Task.detached(priority: .userInitiated) { () -> [(UUID, MarksPlaces)] in
            pending.map { id, data in
                (id, MarksPlaces(chapters: (try? JSONDecoder().decode([BookChapter].self, from: data)) ?? []))
            }
        }.value
        for (id, place) in loaded { places[id] = place }
    }
}

extension Book {
    /// Рукописную заметку поправили; nil или стёртый целиком лист — заметки больше нет
    func updateSketch(_ id: UUID, drawing: PKDrawing?) {
        var ink = ink
        if let drawing, !drawing.strokes.isEmpty {
            guard let index = ink.sketches.firstIndex(where: { $0.id == id }) else { return }
            ink.sketches[index].drawing = drawing.dataRepresentation()
            ink.sketches[index].edited = Date()
        } else {
            ink.sketches.removeAll { $0.id == id }
        }
        self.ink = ink
    }
}
