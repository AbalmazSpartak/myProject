import Foundation

/// Комиксы (CBZ): архив целиком лежит рядом с базой (Application Support/BookComics/<id книги>.cbz),
/// картинки страниц читаются из него по одной при листании. В базе у комикса — только имена страниц (Book.chapters).
/// Так же — скан PDF, открытый «как фото» (<id книги>.pdf, в базе — номера страниц)
nonisolated enum ComicStore {
    static var root: URL { URL.applicationSupportDirectory.appending(path: "BookComics", directoryHint: .isDirectory) }

    static func archive(book: UUID) -> URL { root.appending(path: book.uuidString + ".cbz") }

    static func scan(book: UUID) -> URL { root.appending(path: book.uuidString + ".pdf") }

    /// Формат книги-скана «как фото» (Book.format)
    static let scanFormat = "PDF (фото)"

    /// Перенести архив или PDF (временную копию после разбора) к книге; false — не вышло, страниц у книги не будет
    @discardableResult
    static func save(_ source: URL, book: UUID) -> Bool {
        let target = source.pathExtension.lowercased() == "pdf" ? scan(book: book) : archive(book: book)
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
        try? FileManager.default.removeItem(at: scan(book: book))
    }
}
