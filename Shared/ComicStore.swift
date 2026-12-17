import Foundation

/// Комиксы (CBZ): архив целиком лежит рядом с базой (Application Support/BookComics/<id книги>.cbz),
/// картинки страниц читаются из него по одной при листании. В базе у комикса — только имена страниц (Book.chapters)
nonisolated enum ComicStore {
    static var root: URL { URL.applicationSupportDirectory.appending(path: "BookComics", directoryHint: .isDirectory) }

    static func archive(book: UUID) -> URL { root.appending(path: book.uuidString + ".cbz") }

    /// Перенести архив (временную копию после разбора) к книге; false — не вышло, страниц у комикса не будет
    @discardableResult
    static func save(_ source: URL, book: UUID) -> Bool {
        let target = archive(book: book)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: target)
            do {
                try FileManager.default.moveItem(at: source, to: target)
            } catch {
                try FileManager.default.copyItem(at: source, to: target)
                try? FileManager.default.removeItem(at: source)
            }
            return true
        } catch {
            return false
        }
    }

    static func delete(book: UUID) {
        try? FileManager.default.removeItem(at: archive(book: book))
    }
}
