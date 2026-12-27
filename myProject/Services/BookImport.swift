import Foundation
import SwiftData
import UniformTypeIdentifiers

/// Импорт книги из файла: EPUB, FB2, TXT и PDF (и они же в ZIP) — и из кнопки «Добавить», и из «Открыть в…» других приложений
nonisolated enum BookImport {
    /// Какие файлы приложение берёт как книги
    static func isBookFile(_ url: URL) -> Bool {
        ["epub", "fb2", "zip", "txt", "text", "pdf", "html", "htm", "xhtml", "md", "markdown", "mobi", "azw", "azw3", "prc", "cbz"].contains(url.pathExtension.lowercased())
    }

    /// asPages — скан PDF «как фото» (страницы-картинки без распознавания, ScanImportChoice)
    static func parse(_ url: URL, asPages: Bool = false, progress: PDFBook.Progress? = nil) throws -> ParsedBook {
        switch url.pathExtension.lowercased() {
        case "pdf": try asPages ? PDFBook.parsePages(url) : PDFBook.parse(url, progress: progress)
        case "zip": try parseArchive(url, progress: progress)
        case "cbz": try ComicBook.parse(url)
        default: try BookParser.parse(url)
        }
    }

    /// Файл, открытый из другого приложения, iOS кладёт копией в «Documents/Inbox» и сама не убирает: книга разобрана — копия только занимает место
    static func discardInboxCopy(_ url: URL) {
        let inbox = URL.documentsDirectory.appending(path: "Inbox", directoryHint: .isDirectory).resolvingSymlinksInPath().path
        guard url.resolvingSymlinksInPath().path.hasPrefix(inbox + "/") else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Книга в ZIP: EPUB, FB2 и TXT разбирает BookParser, PDF — PDFBook через временный файл (PDFKit читает с диска);
    /// в архиве только картинки — это комикс
    private static func parseArchive(_ url: URL, progress: PDFBook.Progress?) throws -> ParsedBook {
        let isAccessing = url.startAccessingSecurityScopedResource()
        defer { if isAccessing { url.stopAccessingSecurityScopedResource() } }
        // Отображение файла в память: большой архив (комикс) не читается целиком
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        let found: BookArchive.Found
        do {
            found = try BookArchive.book(in: data)
        } catch BookParser.ParseError.noBookInArchive(let kinds) {
            if let archive = ZipArchive(data: data), !ComicBook.pages(in: archive).isEmpty { return try ComicBook.parse(url) }
            throw BookParser.ParseError.noBookInArchive(kinds: kinds)
        }
        let title = BookArchive.title(zipName: url.deletingPathExtension().lastPathComponent, found: found)
        guard found.fileExtension == "pdf" else {
            return try BookParser.parse(found.data, fileExtension: found.fileExtension, fileName: title)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Имя файла — запасное название книги, если в самом PDF его нет
        let file = folder.appendingPathComponent(title.isEmpty ? "Book" : title).appendingPathExtension("pdf")
        try found.data.write(to: file)
        return try PDFBook.parse(file, progress: progress)
    }

    /// Понятное объяснение, почему файл не открылся
    static func message(for error: Error) -> String {
        switch error {
        case PDFBook.Failure.locked:
            return String(localized: "PDF защищён паролем. Снимите защиту и добавьте его снова.")
        case PDFBook.Failure.noText:
            return String(localized: "В этом PDF нет текста, и распознать его по картинкам страниц не получилось. Попробуйте файл получше качеством или PDF с выделяемым текстом.")
        case MOBIBook.Failure.drm:
            return String(localized: "Книга защищена от копирования (DRM) — так Amazon продаёт книги для Kindle. Её откроет только приложение Kindle. Книги MOBI, AZW и AZW3 без защиты (например, из Project Gutenberg) открываются.")
        case BookParser.ParseError.emptyComic:
            return String(localized: "В комиксе нет страниц: в архиве не нашлось картинок.")
        case BookParser.ParseError.brokenArchive:
            return String(localized: "Архив не открывается: файл повреждён или скачался не полностью. Попробуйте скачать его ещё раз.")
        case BookParser.ParseError.noBookInArchive(let kinds) where kinds.isEmpty:
            return String(localized: "В архиве нет книги: он пустой или в нём только папки и служебные файлы.")
        case BookParser.ParseError.noBookInArchive(let kinds):
            let list = kinds.prefix(5).joined(separator: ", ")
            return String(localized: "В архиве нет книги, которую можно открыть: внутри только \(list). Из архивов открываются книги EPUB, FB2, MOBI, AZW3, PDF, HTML, MD и TXT, а ещё комиксы — картинки страниц.")
        case BookParser.ParseError.lockedArchive:
            return String(localized: "Архив защищён паролем или сжат необычным способом, поэтому книгу из него не достать. Распакуйте архив (например, нажмите на него в приложении «Файлы») и добавьте книгу оттуда.")
        case BookParser.ParseError.archivedBookTooLarge:
            return String(localized: "Книга в архиве слишком большая, чтобы открыть её прямо из архива. Распакуйте архив (нажмите на него в приложении «Файлы») и добавьте книгу оттуда.")
        default:
            return String(localized: "Не получилось открыть книгу. Подходят .epub без защиты (например, не из Apple Books), .fb2, .mobi, .azw3, .txt, .md, .html, .pdf с текстом и комиксы .cbz — и они же в архиве .zip.")
        }
    }
}

extension UTType {
    /// Файлы, из которых получается книга: EPUB, FB2, обычный текст, PDF, HTML, Markdown и они же в ZIP
    static let readableBookFiles: [UTType] = [.epub, .fictionBook, .zip, .plainText, .pdf, .html, .markdown, .comicBook] + kindleBooks
}
