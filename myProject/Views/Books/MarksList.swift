import SwiftUI
import SwiftData

/// Фильтр списка «Закладки и заметки»
enum MarksFilter: String, CaseIterable, Identifiable {
    case all = "Все", bookmarks = "Закладки", notes = "Заметки", drawings = "Рисунки"
    var id: String { rawValue }
    /// Подпись фильтра; rawValue остаётся русским, переводится только подпись
    var title: String {
        switch self {
        case .all: String(localized: "Все")
        case .bookmarks: String(localized: "Закладки")
        case .notes: String(localized: "Заметки")
        case .drawings: String(localized: "Рисунки")
        }
    }

    /// Пустой список — что сказать
    var placeholder: (icon: String, title: String, text: String) {
        switch self {
        case .all:
            ("bookmark", String(localized: "Пока пусто"),
             String(localized: "Закладка и карандаш для рисования — вверху читалки. Заметка — выделите фразу долгим нажатием."))
        case .bookmarks:
            ("bookmark", String(localized: "Закладок пока нет"), String(localized: "В читалке нажмите на закладку вверху, и место появится здесь."))
        case .notes:
            ("note.text", String(localized: "Заметок пока нет"), String(localized: "Выделите фразу долгим нажатием и выберите «Заметка»."))
        case .drawings:
            ("pencil.tip", String(localized: "Рисунков пока нет"), String(localized: "Рисовать прямо на странице — карандаш в шапке читалки."))
        }
    }
}

/// Главы книги и текст абзацев — для подписей и цитат в списке
nonisolated struct MarksPlaces: Sendable {
    let starts: [Int]
    let titles: [String]
    private let paragraphs: [[String]]

    init(chapters: [BookChapter]) {
        var start = 0
        starts = chapters.map { chapter in
            defer { start += chapter.paragraphs.count }
            return start
        }
        let numbering = ChapterNumbering(chapters: chapters)
        titles = chapters.indices.map { numbering.listTitle(for: $0, title: chapters[$0].title) }
        paragraphs = chapters.map(\.paragraphs)
    }

    func chapter(of paragraph: Int) -> Int? {
        starts.lastIndex { $0 <= paragraph }
    }

    func text(of paragraph: Int) -> String? {
        guard let index = chapter(of: paragraph), paragraphs.indices.contains(index) else { return nil }
        let local = paragraph - starts[index]
        return paragraphs[index].indices.contains(local) ? paragraphs[index][local] : nil
    }
}

/// Строка списка: закладка, заметка, рукописная заметка или рисунки поверх текста одного абзаца
enum MarkItem: Identifiable {
    case bookmark(BookBookmark)
    case note(BookNote)
    case sketch(BookSketch)
    case ink(paragraph: Int, strokes: [InkStroke])

    var id: String {
        switch self {
        case .bookmark(let bookmark): bookmark.id.uuidString
        case .note(let note): note.id.uuidString
        case .sketch(let sketch): sketch.id.uuidString
        case .ink(let paragraph, _): "ink-\(paragraph)"
        }
    }

    var paragraph: Int {
        switch self {
        case .bookmark(let bookmark): bookmark.paragraph
        case .note(let note): note.paragraph
        case .sketch(let sketch): sketch.paragraph
        case .ink(let paragraph, _): paragraph
        }
    }

    /// Место в абзаце: страница открывается там, где оно стоит
    var location: Int {
        switch self {
        case .bookmark: 0
        case .note(let note): note.location ?? 0
        case .sketch(let sketch): sketch.location
        case .ink(_, let strokes): strokes.map(\.location).min() ?? 0
        }
    }

    var date: Date {
        switch self {
        case .bookmark(let bookmark): bookmark.created
        case .note(let note): note.created
        case .sketch(let sketch): sketch.edited
        case .ink(_, let strokes): strokes.map(\.created).max() ?? .distantPast
        }
    }

    func matches(_ filter: MarksFilter) -> Bool {
        switch (filter, self) {
        case (.all, _), (.bookmarks, .bookmark), (.notes, .note), (.notes, .sketch), (.drawings, .ink), (.drawings, .sketch): true
        default: false
        }
    }

    /// Всё, что отмечено в книге, по порядку чтения
    static func items(of book: Book, filter: MarksFilter) -> [MarkItem] {
        var items: [MarkItem] = []
        if filter == .all || filter == .bookmarks { items += book.bookmarks.map(MarkItem.bookmark) }
        if filter == .all || filter == .notes { items += book.notes.map(MarkItem.note) }
        if filter != .bookmarks, book.hasInk {
            let ink = book.ink
            items += ink.sketches.map(MarkItem.sketch)
            if filter != .notes {
                // Рисунки поверх текста — одной строкой на абзац
                items += Dictionary(grouping: ink.strokes, by: \.paragraph)
                    .map { MarkItem.ink(paragraph: $0.key, strokes: $0.value) }
            }
        }
        return items.sorted { ($0.paragraph, $0.location) < ($1.paragraph, $1.location) }
    }
}

/// Список «Закладки и заметки» по холсту: по главам (и по книгам, если их несколько), у строки — миниатюра страницы,
/// что это, где и когда, цитата и описание. Удаляет и правит заметки сам; открыть место или лист — забота экрана
struct MarksList: View {
    let books: [Book]
    let places: [UUID: MarksPlaces]
    let filter: MarksFilter
    /// Строки главы — карточкой, как остальное в «Содержании» читалки
    var isCarded = false
    /// Открыть книгу на месте: книга, абзац, место в абзаце
    let onOpen: (Book, Int, Int) -> Void
    let onOpenSketch: (Book, BookSketch) -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var editingNote: NoteEntry?
    @State private var editText = ""
    @State private var editColor = NoteColor.yellow

    private struct NoteEntry: Identifiable {
        let book: Book
        let note: BookNote
        var id: UUID { note.id }
    }

    /// Глава книги со своими строками
    private struct ChapterGroup: Identifiable {
        let id: String
        let book: Book
        let bookTitle: String?
        let title: String
        let items: [MarkItem]
    }

    private var groups: [ChapterGroup] {
        let showsBooks = books.count > 1
        return books.flatMap { book -> [ChapterGroup] in
            let items = MarkItem.items(of: book, filter: filter)
            guard !items.isEmpty else { return [] }
            let place = places[book.id]
            var result: [ChapterGroup] = []
            for item in items {
                let chapter = place?.chapter(of: item.paragraph) ?? -1
                let id = "\(book.id)-\(chapter)"
                if let last = result.last, last.id == id {
                    result[result.count - 1] = ChapterGroup(id: id, book: book, bookTitle: last.bookTitle, title: last.title, items: last.items + [item])
                } else {
                    let title = place?.titles[safe: chapter] ?? ""
                    // Название книги — над первой её главой
                    let bookTitle = showsBooks && result.isEmpty ? book.title : nil
                    result.append(ChapterGroup(id: id, book: book, bookTitle: bookTitle, title: title, items: [item]))
                }
            }
            return result
        }
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(groups) { group in
                if let bookTitle = group.bookTitle {
                    Text(bookTitle)
                        .scaledFont(size: 20, weight: .semibold, design: .serif)
                        .foregroundStyle(Color.brandDark)
                        .lineLimit(2)
                        .padding(.horizontal, 16)
                        .padding(.top, 22)
                }
                if !group.title.isEmpty {
                    Text(group.title)
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(Color.brandMuted)
                        .lineLimit(1)
                        .padding(.horizontal, 16)
                        .padding(.top, 16)
                        .padding(.bottom, 6)
                }
                if isCarded {
                    BookPanel(radius: SettingsStyle.radius) {
                        VStack(spacing: 0) {
                            ForEach(group.items) { item in row(item, book: group.book, hasLine: item.id != group.items.first?.id) }
                        }
                    }
                    .padding(.horizontal, 16)
                } else {
                    ForEach(group.items) { item in row(item, book: group.book) }
                }
            }
        }
        .sheet(item: $editingNote) { entry in
            NoteEditorSheet(title: String(localized: "Заметка"), quote: entry.note.text, text: $editText, color: $editColor, onSave: saveEdit)
                .appThemedColorScheme()
        }
    }

    // MARK: - Строка

    private func row(_ item: MarkItem, book: Book, hasLine: Bool = true) -> some View {
        Button {
            Haptics.tap()
            if case .sketch(let sketch) = item { onOpenSketch(book, sketch) } else { onOpen(book, item.paragraph, item.location) }
        } label: {
            HStack(alignment: .top, spacing: 14) {
                MarkThumbnail(item: item)
                VStack(alignment: .leading, spacing: 4) {
                    kindLine(item, book: book)
                    quote(item, book: book)
                    if let detail = detail(item) {
                        Text(detail)
                            .scaledFont(size: 14)
                            .foregroundStyle(Color.brandMuted)
                            .multilineTextAlignment(.leading)
                            .lineLimit(3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 22)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .overlay(alignment: .trailing) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.brandDark.opacity(0.3))
                    .padding(.trailing, 16)
            }
            .overlay(alignment: .top) {
                if hasLine { Rectangle().fill(Color.brandDark.opacity(0.12)).frame(height: 1).padding(.leading, isCarded ? 16 : 0) }
            }
            .contentShape(Rectangle())
        }
        // В окне обычная кнопка срабатывает и после прокрутки пальцем по ней
        .modifier(MarkRowButton(isInSheet: isCarded))
        .lxContextMenu { menu(item, book: book) }
        .accessibilityHint(item.isSketch ? "Открыть рукописную заметку" : "Открыть книгу на этом месте")
    }

    private func kindLine(_ item: MarkItem, book: Book) -> some View {
        let percent = Int((Double(item.paragraph) / Double(max(book.paragraphCount, 1)) * 100).rounded())
        return HStack(spacing: 6) {
            Image(systemName: item.icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.brandScale4)
            Text(item.kind)
                .fontWeight(.semibold)
                .foregroundStyle(Color.brandDark)
                .lineLimit(1)
            Text("· \(percent)% · \(Self.dateText(item.date))")
                .foregroundStyle(Color.brandMuted)
                .lineLimit(1)
        }
        .scaledFont(size: 12)
    }

    @ViewBuilder
    private func quote(_ item: MarkItem, book: Book) -> some View {
        switch item {
        case .bookmark(let bookmark):
            if let text = places[book.id]?.text(of: bookmark.paragraph), !text.isEmpty {
                quoteText(AttributedString(text), lines: 2)
            }
        case .note(let note):
            quoteText(Self.highlighted(note), lines: 4)
        case .sketch(let sketch):
            if !sketch.quote.isEmpty {
                quoteText(AttributedString(sketch.quote), lines: 3, italic: true)
            }
        case .ink(let paragraph, let strokes):
            if let text = places[book.id]?.text(of: paragraph) {
                let words = Self.inkWords(strokes, in: text)
                quoteText(words.characters.isEmpty ? AttributedString(text) : words, lines: 3)
            }
        }
    }

    private func quoteText(_ text: AttributedString, lines: Int, italic: Bool = false) -> some View {
        Text(text)
            .italic(italic)
            .scaledFont(size: 16, design: .serif)
            .foregroundStyle(Color.brandDark)
            .multilineTextAlignment(.leading)
            .lineLimit(lines)
    }

    /// Фраза заметки — на подложке её цвета, построчно, как в книге
    private static func highlighted(_ note: BookNote) -> AttributedString {
        var text = AttributedString(note.text)
        text[AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] = note.highlight
        return text
    }

    private func detail(_ item: MarkItem) -> String? {
        switch item {
        case .bookmark(let bookmark): bookmark.note.isEmpty ? nil : bookmark.note
        case .note(let note): note.note.isEmpty ? nil : note.note
        default: nil
        }
    }

    @ViewBuilder
    private func menu(_ item: MarkItem, book: Book) -> some View {
        switch item {
        case .bookmark(let bookmark):
            Button(role: .destructive) { removeBookmark(bookmark, in: book) } label: {
                Label("Удалить закладку", systemImage: "trash")
            }
        case .note(let note):
            Button {
                editText = note.note
                editColor = note.noteColor ?? .last
                editingNote = NoteEntry(book: book, note: note)
            } label: { Label("Изменить заметку", systemImage: "pencil") }
            Button(role: .destructive) { removeNote(note, in: book) } label: {
                Label("Удалить заметку", systemImage: "trash")
            }
        case .sketch(let sketch):
            Button { onOpen(book, sketch.paragraph, sketch.location) } label: {
                Label("Открыть в книге", systemImage: "book")
            }
            Button(role: .destructive) { removeSketch(sketch, in: book) } label: {
                Label("Удалить заметку", systemImage: "trash")
            }
        case .ink(let paragraph, _):
            Button(role: .destructive) { removeInk(paragraph: paragraph, in: book) } label: {
                Label("Стереть рисунки", systemImage: "eraser")
            }
        }
    }

    // MARK: - Слова под рисунками

    /// Слова, за которые держатся штрихи: под линией пера — подчёркнуты его цветом, под маркером — подсвечены
    static func inkWords(_ strokes: [InkStroke], in text: String) -> AttributedString {
        let string = text as NSString
        var taken: [NSRange] = []
        var result = AttributedString()
        for stroke in strokes.sorted(by: { $0.location < $1.location }) {
            guard let range = wordRange(in: string, near: stroke.location),
                  !taken.contains(where: { NSIntersectionRange($0, range).length > 0 }) else { continue }
            taken.append(range)
            var word = AttributedString(string.substring(with: range))
            let look = InkPlacement.look(of: stroke)
            if look.isMarker {
                word[AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] = look.color.opacity(0.5)
            } else {
                word[AttributeScopes.SwiftUIAttributes.UnderlineStyleAttribute.self] = Text.LineStyle(pattern: .solid, color: look.color)
            }
            if !result.characters.isEmpty { result += AttributedString(", ") }
            result += word
            if taken.count == 6 { break }
        }
        return result
    }

    /// Слово у символа: штрих держится за символ у своей середины — это бывает пробел или запятая рядом со словом
    private static func wordRange(in string: NSString, near location: Int) -> NSRange? {
        func isLetter(_ index: Int) -> Bool {
            guard index >= 0, index < string.length, let scalar = Unicode.Scalar(string.character(at: index)) else { return false }
            return CharacterSet.alphanumerics.contains(scalar) || scalar == "'" || scalar == "’"
        }
        guard let start = [0, -1, 1, -2, 2, -3, 3].map({ location + $0 }).first(where: isLetter) else { return nil }
        var lower = start, upper = start
        while isLetter(lower - 1) { lower -= 1 }
        while isLetter(upper + 1) { upper += 1 }
        return NSRange(location: lower, length: upper - lower + 1)
    }

    static func dateText(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return String(localized: "сегодня") }
        if Calendar.current.isDateInYesterday(date) { return String(localized: "вчера") }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }

    // MARK: - Правки

    private func removeBookmark(_ bookmark: BookBookmark, in book: Book) {
        book.bookmarks = book.bookmarks.filter { $0.id != bookmark.id }
        modelContext.saveReporting()
    }

    private func removeNote(_ note: BookNote, in book: Book) {
        book.notes = book.notes.filter { $0.id != note.id }
        modelContext.saveReporting()
    }

    private func removeSketch(_ sketch: BookSketch, in book: Book) {
        var ink = book.ink
        ink.sketches.removeAll { $0.id == sketch.id }
        book.ink = ink
        modelContext.saveReporting()
    }

    private func removeInk(paragraph: Int, in book: Book) {
        var ink = book.ink
        ink.strokes.removeAll { $0.paragraph == paragraph }
        book.ink = ink
        modelContext.saveReporting()
    }

    private func saveEdit() {
        guard let entry = editingNote else { return }
        var list = entry.book.notes
        if let index = list.firstIndex(where: { $0.id == entry.note.id }) {
            list[index].note = editText.trimmingCharacters(in: .whitespacesAndNewlines)
            list[index].color = editColor.rawValue
            entry.book.notes = list
            modelContext.saveReporting()
        }
        editingNote = nil
    }
}

private struct MarkRowButton: ViewModifier {
    let isInSheet: Bool

    func body(content: Content) -> some View {
        if isInSheet { content.buttonStyle(.sheet) } else { content.buttonStyle(.plain) }
    }
}

private extension MarkItem {
    var isSketch: Bool {
        if case .sketch = self { true } else { false }
    }

    var kind: String {
        switch self {
        case .bookmark: String(localized: "Закладка")
        case .note: String(localized: "Заметка")
        case .sketch: String(localized: "Рукописная заметка")
        case .ink: String(localized: "Рисунки на странице")
        }
    }

    var icon: String {
        switch self {
        case .bookmark: "bookmark"
        case .note: "highlighter"
        case .sketch: "pencil.and.scribble"
        case .ink: "pencil.tip"
        }
    }
}

/// Миниатюра страницы 44×56: строки текста и что на них — ленточка закладки, подсветка заметки, линии рисунков;
/// у рукописной заметки — сам рисунок
struct MarkThumbnail: View {
    let item: MarkItem

    private static let widths: [CGFloat] = [30, 26, 30, 27, 30, 22, 29, 25, 18]

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.brandFill)
            if case .sketch(let sketch) = item {
                SketchThumbnail(data: sketch.drawing)
                    .padding(4)
            } else {
                Canvas { context, _ in draw(in: &context) }
            }
        }
        .frame(width: 44, height: 56)
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.brandDark.opacity(0.12), lineWidth: 1))
        .accessibilityHidden(true)
    }

    private func lineY(_ index: Int) -> CGFloat { 9.5 + CGFloat(index) * 5 }

    private func draw(in context: inout GraphicsContext) {
        // Подсветка — под строками, как маркер на бумаге
        switch item {
        case .note(let note):
            context.fill(Path(roundedRect: CGRect(x: 6, y: 8, width: 32, height: 8), cornerRadius: 1.5), with: .color(note.highlight))
        case .ink(_, let strokes):
            for (index, stroke) in strokes.prefix(3).enumerated() {
                let look = InkPlacement.look(of: stroke)
                let y = lineY(index * 2 + 2)
                if look.isMarker {
                    context.fill(Path(roundedRect: CGRect(x: 13, y: y - 1.5, width: 16, height: 4.5), cornerRadius: 1.5), with: .color(look.color.opacity(0.6)))
                }
            }
        default:
            break
        }
        for (index, width) in Self.widths.enumerated() {
            context.fill(Path(CGRect(x: 7, y: lineY(index), width: width, height: 1.6)), with: .color(Color.brandDark.opacity(0.3)))
        }
        switch item {
        case .bookmark:
            var ribbon = Path()
            ribbon.move(to: CGPoint(x: 29, y: 0))
            ribbon.addLine(to: CGPoint(x: 37, y: 0))
            ribbon.addLine(to: CGPoint(x: 37, y: 13))
            ribbon.addLine(to: CGPoint(x: 33, y: 10))
            ribbon.addLine(to: CGPoint(x: 29, y: 13))
            ribbon.closeSubpath()
            context.fill(ribbon, with: .color(Color.brandTint))
        case .ink(_, let strokes):
            for (index, stroke) in strokes.prefix(3).enumerated() {
                let look = InkPlacement.look(of: stroke)
                if !look.isMarker {
                    let y = lineY(index * 2 + 2)
                    context.fill(Path(CGRect(x: 9, y: y + 2.4, width: 18, height: 1.4)), with: .color(look.color))
                }
            }
        default:
            break
        }
    }
}

/// «Закладки и заметки» на странице книги (в читалке — вкладка «Содержания»): всё отмеченное в этой книге, по главам, с фильтром
struct BookMarksSheet: View {
    let book: Book
    let chapters: [BookChapter]
    /// Открыть место в книге: абзац и место в нём
    let onOpen: (Int, Int) -> Void
    let onOpenSketch: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var filter = MarksFilter.all
    @State private var places: MarksPlaces?

    private var isEmpty: Bool { MarkItem.items(of: book, filter: filter).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(MarksFilter.allCases) { item in
                        LXChip(title: item.title, isOn: filter == item) { filter = item }
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollClipDisabled()
            .padding(.top, 4)
            if isEmpty {
                let text = filter.placeholder
                TabPlaceholder(icon: text.icon, title: text.title, text: text.text)
            } else {
                ScrollView {
                    MarksList(books: [book], places: places.map { [book.id: $0] } ?? [:], filter: filter,
                              onOpen: { _, paragraph, location in
                                  onOpen(paragraph, location)
                                  dismiss()
                              },
                              onOpenSketch: { _, sketch in
                                  onOpenSketch(sketch.id)
                                  dismiss()
                              })
                        .padding(.top, 6)
                        .padding(.bottom, 24)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.brandBackground.ignoresSafeArea())
        .task {
            let chapters = chapters
            places = await Task.detached(priority: .userInitiated) { MarksPlaces(chapters: chapters) }.value
        }
    }

    private var header: some View {
        ZStack {
            VStack(spacing: 0) {
                Text("Закладки и заметки")
                    .scaledFont(size: 17, weight: .semibold)
                    .foregroundStyle(Color.brandDark)
                Text(book.title)
                    .scaledFont(size: 13)
                    .foregroundStyle(Color.brandMuted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 60)
            HStack {
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.brandMuted)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.brandFill))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Закрыть")
            }
            .padding(.trailing, 8)
        }
        .padding(.top, 14)
        .padding(.bottom, 6)
    }
}
