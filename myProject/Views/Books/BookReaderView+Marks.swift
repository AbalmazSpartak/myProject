import SwiftUI
import SwiftData
import PencilKit

extension BookReaderView {
    // MARK: - Закладки

    /// Абзацы открытой главы с закладкой (номера в главе)
    var chapterBookmarks: Set<Int> {
        guard chapterStarts.indices.contains(chapterIndex), let chapter else { return [] }
        let start = chapterStarts[chapterIndex]
        return Set(bookmarks.map { $0.paragraph - start }.filter { chapter.paragraphs.indices.contains($0) })
    }

    /// Места заметок открытой главы: абзац главы → символы абзаца
    var chapterNotedRanges: [Int: [NoteMark]] {
        guard chapterStarts.indices.contains(chapterIndex) else { return [:] }
        let start = chapterStarts[chapterIndex]
        var result: [Int: [NoteMark]] = [:]
        for note in notes {
            guard let location = note.location, let length = note.length, length > 0 else { continue }
            result[note.paragraph - start, default: []].append(NoteMark(range: NSRange(location: location, length: length),
                                                                      color: note.highlight, noteColor: note.noteColor,
                                                                      style: note.noteStyle, lineColor: note.noteColor?.color ?? Color.brandTint))
        }
        return result
    }

    /// Закладка на открытом месте: на открытой странице, в прокрутке — на абзаце вверху экрана
    var currentBookmark: BookBookmark? {
        guard chapterStarts.indices.contains(chapterIndex) else { return nil }
        let start = chapterStarts[chapterIndex]
        let range = style.layout == .pages ? pageParagraphs.range.map { (start + $0.lowerBound)...(start + $0.upperBound) } : nil
        return bookmarks.first { range?.contains($0.paragraph) ?? ($0.paragraph == book.position) }
    }

    // MARK: - Рисунки

    /// Штрихи открытой главы: абзацы — номера в главе
    var chapterInk: [InkStroke] {
        guard chapterStarts.indices.contains(chapterIndex), let chapter, !bookInk.strokes.isEmpty else { return [] }
        let start = chapterStarts[chapterIndex], range = start..<(start + chapter.paragraphs.count)
        return bookInk.strokes.filter { range.contains($0.paragraph) }.map { stroke in
            var local = stroke
            local.paragraph -= start
            return local
        }
    }

    /// Рукописные заметки открытой главы: абзацы — номера в главе
    var chapterSketches: [BookSketch] {
        guard chapterStarts.indices.contains(chapterIndex), let chapter, !bookInk.sketches.isEmpty else { return [] }
        let start = chapterStarts[chapterIndex], range = start..<(start + chapter.paragraphs.count)
        return bookInk.sketches.filter { range.contains($0.paragraph) }.map { sketch in
            var local = sketch
            local.paragraph -= start
            return local
        }
    }

    func startDrawing() {
        Haptics.tap()
        // Рисунки были скрыты — рисовать вслепую неудобно, показываем
        inkHidden = false
        withAnimation(.easeInOut(duration: 0.2)) { inkController.start() }
    }

    func finishDrawing() {
        guard inkController.isDrawing else { return }
        inkController.flush()
        withAnimation(.easeInOut(duration: 0.2)) {
            inkController.isDrawing = false
            inkController.isShowingHint = false
        }
    }

    /// «Рукописная заметка» из «Ещё» — к открытой странице: держится за начало абзаца вверху страницы
    func newPageSketch() {
        let paragraph = book.position
        guard let index = chapterStarts.lastIndex(where: { $0 <= paragraph }), chapters.indices.contains(index) else { return }
        let local = paragraph - chapterStarts[index]
        let text = chapters[index].paragraphs.indices.contains(local) ? chapters[index].paragraphs[local] : ""
        sketchDraft = SketchDraft(paragraph: paragraph, location: 0, quote: Self.opening(of: text))
    }

    /// Начало абзаца для цитаты: до 140 знаков, по границе слова
    private static func opening(of text: String) -> String {
        guard text.count > 140 else { return text }
        let cut = text.prefix(140)
        return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
    }

    /// Книга · глава — в листе рукописной заметки
    func sketchPlace(_ paragraph: Int) -> String {
        guard let index = chapterStarts.lastIndex(where: { $0 <= paragraph }), chapters.indices.contains(index) else { return book.title }
        return "\(DictionaryView.shortName(book.title, limit: 24)) · \(numbering.listTitle(for: index, title: chapters[index].title))"
    }

    /// Нарисованное на странице главы `chapter`: штрихи, что держались за её символы, заменяются новыми
    func replaceInk(chapter: Int, segments: [ReaderPaginator.Segment], strokes: [InkStroke]) {
        guard chapterStarts.indices.contains(chapter) else { return }
        let start = chapterStarts[chapter]
        var ink = bookInk
        ink.strokes.removeAll { stroke in
            segments.contains { start + $0.paragraph == stroke.paragraph && stroke.location >= $0.range.location && stroke.location < NSMaxRange($0.range) }
        }
        ink.strokes += strokes.map { stroke in
            var placed = stroke
            placed.paragraph += start
            return placed
        }
        bookInk = ink
        book.ink = ink
    }

    /// «Нарисовать» из карточки выделения: абзац — номер в главе
    func newSketch(text: String, paragraph: Int, location: Int) {
        guard chapterStarts.indices.contains(chapterIndex) else { return }
        sketchDraft = SketchDraft(paragraph: chapterStarts[chapterIndex] + paragraph, location: location, quote: text)
    }

    func openSketch(_ id: UUID) {
        guard let sketch = bookInk.sketches.first(where: { $0.id == id }) else { return }
        sketchDraft = SketchDraft(id: sketch.id, paragraph: sketch.paragraph, location: sketch.location, quote: sketch.quote,
                                  drawing: sketch.drawing, isSaved: true)
    }

    func saveSketch(_ draft: SketchDraft, drawing: PKDrawing) {
        var ink = bookInk
        if drawing.strokes.isEmpty {
            // Лист стёрли целиком — заметки больше нет
            ink.sketches.removeAll { $0.id == draft.id }
        } else if let index = ink.sketches.firstIndex(where: { $0.id == draft.id }) {
            ink.sketches[index].drawing = drawing.dataRepresentation()
            ink.sketches[index].edited = Date()
        } else {
            ink.sketches.append(BookSketch(id: draft.id, paragraph: draft.paragraph, location: draft.location,
                                           quote: draft.quote, drawing: drawing.dataRepresentation()))
            Haptics.tap()
        }
        bookInk = ink
        book.ink = ink
    }

    func deleteSketch(_ id: UUID) {
        var ink = bookInk
        ink.sketches.removeAll { $0.id == id }
        bookInk = ink
        book.ink = ink
    }

    func saveNote() {
        guard let draft = noteDraft else { return }
        var list = book.notes
        list.append(BookNote(paragraph: draft.paragraph, text: draft.text,
                             note: noteText.trimmingCharacters(in: .whitespacesAndNewlines),
                             location: draft.range.location, length: draft.range.length, color: noteColor.rawValue))
        book.notes = list
        notes = book.notes
        noteDraft = nil
        Haptics.tap()
    }

    /// Маркер из карточки выделения: на уже закрашенном месте меняет цвет и вид, иначе — новая заметка без текста
    func applyHighlight(text: String, paragraph: Int, range: NSRange, color: NoteColor, style: NoteStyle) {
        guard chapterStarts.indices.contains(chapterIndex) else { return }
        let place = chapterStarts[chapterIndex] + paragraph
        var list = book.notes
        if let index = list.firstIndex(where: { Self.overlaps($0, paragraph: place, range: range) }) {
            list[index].color = color.rawValue
            list[index].style = style.stored
        } else {
            list.append(BookNote(paragraph: place, text: text, location: range.location, length: range.length,
                                 color: color.rawValue, style: style.stored))
        }
        book.notes = list
        notes = book.notes
        Haptics.tap()
    }

    /// «Убрать» в карточке выделения: снимает маркер (и заметку) с выделенного места
    func removeHighlight(paragraph: Int, range: NSRange) {
        guard chapterStarts.indices.contains(chapterIndex) else { return }
        let place = chapterStarts[chapterIndex] + paragraph
        book.notes = book.notes.filter { !Self.overlaps($0, paragraph: place, range: range) }
        notes = book.notes
        Haptics.tap()
    }

    private static func overlaps(_ note: BookNote, paragraph: Int, range: NSRange) -> Bool {
        guard note.paragraph == paragraph, let location = note.location, let length = note.length else { return false }
        return NSIntersectionRange(NSRange(location: location, length: length), range).length > 0
    }

    /// Закладка в шапке: одно нажатие ставит, второе снимает. Закладку с заметкой — только после вопроса
    func toggleBookmark() {
        Haptics.tap()
        if let current = currentBookmark {
            freshBookmark = nil
            if current.note.isEmpty { removeBookmark(current) } else { pendingBookmark = current }
            return
        }
        let bookmark = BookBookmark(paragraph: book.position)
        bookmarks.append(bookmark)
        saveBookmarks()
        withAnimation(.easeOut(duration: 0.2)) { freshBookmark = bookmark.id }
    }

    /// Заметка к только что поставленной закладке
    func saveBookmarkNote() {
        guard let id = notedBookmark, let index = bookmarks.firstIndex(where: { $0.id == id }) else { return }
        bookmarks[index].note = bookmarkNote.trimmingCharacters(in: .whitespacesAndNewlines)
        saveBookmarks()
    }

    func removeBookmark(_ bookmark: BookBookmark) {
        bookmarks.removeAll { $0.id == bookmark.id }
        saveBookmarks()
    }

    /// Всё до абзаца вверху открытой страницы — из книги: главы, закладки и место чтения сдвигаются на столько же
    func trimBeforeCurrentPosition() {
        let cut = book.position
        guard cut > 0, alignment == nil else { return }
        speech.stop()
        var remaining = cut
        var kept: [BookChapter] = []
        for var item in chapters {
            if remaining >= item.paragraphs.count {
                remaining -= item.paragraphs.count
                continue
            }
            if remaining > 0 {
                item.paragraphs.removeFirst(remaining)
                remaining = 0
            }
            kept.append(item)
        }
        guard !kept.isEmpty, let data = try? JSONEncoder().encode(kept) else { return }
        glance = nil
        book.chaptersData = data
        book.paragraphCount = kept.reduce(0) { $0 + $1.paragraphs.count }
        book.position = 0
        bookmarks = bookmarks.filter { $0.paragraph >= cut }.map { bookmark in
            var shifted = bookmark
            shifted.paragraph -= cut
            return shifted
        }
        book.bookmarks = bookmarks
        modelContext.saveReporting()
        chapters = kept
        numbering = ChapterNumbering(titles: kept.map(\.title), names: numbering.names)
        var start = 0
        chapterStarts = kept.map { chapter in
            defer { start += chapter.paragraphs.count }
            return start
        }
        chapterIndex = 0
        startParagraph = 0
        contentVersion += 1
        refreshOutline()
        bookNames = nil
        Haptics.tap()
    }

    func saveBookmarks() {
        book.bookmarks = bookmarks
        bookmarks = book.bookmarks
        modelContext.saveReporting()
    }

    /// Переход к абзацу книги: другая глава открывается на нём, в открытой — прокрутка или листание к нему.
    /// `location` — место в абзаце: длинный абзац на нескольких страницах открывается на нужной
    func open(_ paragraph: Int, location: Int = 0) {
        guard let index = chapterStarts.lastIndex(where: { $0 <= paragraph }), chapters.indices.contains(index) else { return }
        pendingStart = nil
        speech.stop()
        let local = paragraph - chapterStarts[index]
        mark.show(paragraph: local, range: NSRange(location: location, length: 0))
        book.position = paragraph
        if index != chapterIndex {
            startParagraph = local
            chapterIndex = index
        }
    }
}
