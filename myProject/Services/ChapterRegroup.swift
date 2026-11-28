import Foundation
import SwiftData

/// Один раз для уже добавленных книг: главы по строкам-заголовкам («STAVE ONE.» в EPUB Gutenberg, разрезанном по размеру).
/// Абзацы те же — место чтения, закладки и заметки не сдвигаются. Сопоставление с переводом раскладывается по новым главам;
/// записанная нейроозвучка глав, у которых сменилось число абзацев, сама станет «не записанной»
enum ChapterRegroup {
    private static let doneKey = "chapters_regrouped_v1"

    static func runOnce(in context: ModelContext) async {
        guard !UserDefaults.standard.bool(forKey: doneKey) else { return }
        let books = (try? context.fetch(FetchDescriptor<Book>())) ?? []
        var changed = false
        for book in books {
            let data = book.chaptersData, alignment = book.alignmentData
            let result = await Task.detached(priority: .utility) { regrouped(data, alignment: alignment) }.value
            guard let result else { continue }
            book.chaptersData = result.chapters
            book.alignmentData = result.alignment
            changed = true
        }
        if changed { context.saveReporting() }
        UserDefaults.standard.set(true, forKey: doneKey)
    }

    /// nil — книга не меняется
    nonisolated private static func regrouped(_ data: Data, alignment: Data?) -> (chapters: Data, alignment: Data?)? {
        guard let chapters = try? JSONDecoder().decode([BookChapter].self, from: data) else { return nil }
        let result = BookCleanup.regroupedByHeadings(chapters)
        guard result.map(\.title) != chapters.map(\.title) || result.map(\.paragraphs.count) != chapters.map(\.paragraphs.count),
              let encoded = try? JSONEncoder().encode(result) else { return nil }
        guard let alignment, let decoded = try? JSONDecoder().decode(BookAlignment.self, from: alignment) else {
            return (encoded, alignment)
        }
        // Сопоставление — по абзацу на каждый абзац главы: те же абзацы, только по-другому поделённые на главы
        let spans = decoded.chapters.flatMap { $0 }
        guard spans.count == result.reduce(0, { $0 + $1.paragraphs.count }) else { return (encoded, alignment) }
        var rest = spans[...]
        let split = result.map { chapter -> [BookAlignment.Span] in
            defer { rest = rest.dropFirst(chapter.paragraphs.count) }
            return Array(rest.prefix(chapter.paragraphs.count))
        }
        return (encoded, try? JSONEncoder().encode(BookAlignment(chapters: split)))
    }
}
