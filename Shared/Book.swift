import Foundation
import SwiftData

/// Книга в разделе «Книги»: главы уже разобраны при добавлении, читалка открывает их сразу
@Model
final class Book {
    var id: UUID = UUID()
    var title: String
    var author: String
    var addedAt: Date = Date()
    var lastOpenedAt: Date?
    /// Номер книги в каталоге Project Gutenberg — чтобы не скачать её второй раз
    var gutenbergID: Int?
    @Attribute(.externalStorage) var coverData: Data?
    /// Главы — JSON массива BookChapter
    @Attribute(.externalStorage) var chaptersData: Data
    var paragraphCount: Int
    /// Где остановились: номер абзаца от начала книги
    var position: Int = 0
    /// Дальше всего дочитано: номер абзаца от начала книги. Не уменьшается, когда вернулись к началу, — по нему «Герои и места» не открывают спойлеров
    var furthest: Int = 0
    /// Перевод книги, добавленный пользователем: главы — JSON массива BookChapter
    @Attribute(.externalStorage) var translationData: Data?
    /// Какие абзацы перевода стоят под каждым абзацем книги — JSON BookAlignment
    @Attribute(.externalStorage) var alignmentData: Data?
    /// Закладки — JSON массива BookBookmark
    var bookmarksData: Data?
    /// Заметки — JSON массива BookNote: выделенная фраза и описание
    var notesData: Data?
    /// Рисунки поверх текста и рукописные заметки — BookInk (BookInk.swift); у книг без рисунков пусто
    @Attribute(.externalStorage) var inkData: Data?
    /// Есть ли рисунки — для выборки книг во вкладке «Закладки» (по внешнему хранилищу не фильтруем)
    var hasInk: Bool = false
    /// Вместо текста — заглушка: книгу добавили ради живой озвучки, пока Project Gutenberg не отвечал
    var isTextPending: Bool = false
    /// Формат файла, из которого добавлена книга («EPUB», «PDF»…); у книг, добавленных до 2026-11-28, пусто
    var format: String = ""
    /// Своя группа книги («Учёба», «Отпуск»…) — одна или никакой (пусто). С версии схемы 2
    var groupName: String = ""
    /// Свои теги книги, сколько угодно («фэнтези», «перечитать»…). С версии схемы 2
    var tags: [String] = []
    /// Подзаголовок, серия, издание, темы и описание — поля BookMetadata (вместе — `metadata`). С версии схемы 3
    var subtitle: String = ""
    var series: String = ""
    var seriesIndex: Double?
    var seriesTotal: Int?
    var publisher: String = ""
    var published: String = ""
    var isbn: String = ""
    var identifier: String = ""
    var subjects: [String] = []
    var summary: String = ""
    /// Язык, выбранный вручную в окне «Изменить книгу» («en», «ru»…); пусто — определяем по тексту. С версии схемы 3
    var language: String = ""
    /// Поля, которые поиск в интернете не меняет (BookMetadata.Field) — замки в окне «Изменить книгу». С версии схемы 3
    var lockedFields: [String] = []

    /// JSON глав — для большой книги тяжёлый, поэтому `make` делает его в фоне
    nonisolated static func encodeChapters(_ chapters: [BookChapter]) -> Data {
        (try? JSONEncoder().encode(chapters)) ?? Data()
    }

    /// Книга из разобранного текста; главы кодируются в фоне, главный поток не ждёт
    static func make(_ parsed: ParsedBook, gutenbergID: Int? = nil) async -> Book {
        let data = await Task.detached(priority: .userInitiated) { encodeChapters(parsed.chapters) }.value
        let book = Book(parsed, chaptersData: data, gutenbergID: gutenbergID)
        // Шрифт книги — файлами рядом с базой (BookFontStore), по номеру книги
        if let font = parsed.font {
            let id = book.id
            await Task.detached(priority: .userInitiated) { BookFontStore.save(font, book: id) }.value
        }
        // Комикс или скан «как фото»: архив или PDF со страницами — к книге (ComicStore)
        if let archive = parsed.comicArchive {
            let id = book.id
            await Task.detached(priority: .userInitiated) { ComicStore.save(archive, book: id) }.value
        }
        // Картинки в тексте (схемы со скана) — к книге (BookFigureStore)
        if let figures = parsed.figures {
            let id = book.id
            await Task.detached(priority: .userInitiated) { _ = BookFigureStore.save(figures, book: id) }.value
        }
        return book
    }

    convenience init(_ parsed: ParsedBook, gutenbergID: Int? = nil) {
        self.init(parsed, chaptersData: Book.encodeChapters(parsed.chapters), gutenbergID: gutenbergID)
    }

    init(_ parsed: ParsedBook, chaptersData: Data, gutenbergID: Int? = nil) {
        title = parsed.title
        author = parsed.author
        coverData = parsed.cover
        self.chaptersData = chaptersData
        paragraphCount = parsed.chapters.reduce(0) { $0 + $1.paragraphs.count }
        self.gutenbergID = gutenbergID
        format = parsed.format
        metadata = parsed.metadata.cleaned
    }

    /// Подзаголовок, серия, издание, темы и описание одним значением
    var metadata: BookMetadata {
        get {
            BookMetadata(subtitle: subtitle, series: series, seriesIndex: seriesIndex, seriesTotal: seriesTotal,
                         publisher: publisher, published: published, isbn: isbn, identifier: identifier,
                         subjects: subjects, summary: summary)
        }
        set {
            subtitle = newValue.subtitle
            series = newValue.series
            seriesIndex = newValue.seriesIndex
            seriesTotal = newValue.seriesTotal
            publisher = newValue.publisher
            published = newValue.published
            isbn = newValue.isbn
            identifier = newValue.identifier
            subjects = newValue.subjects
            summary = newValue.summary
        }
    }

    var chapters: [BookChapter] {
        (try? JSONDecoder().decode([BookChapter].self, from: chaptersData)) ?? []
    }

    /// Книга из картинок страниц, без текста — комикс (CBZ: «абзацы» — имена картинок в архиве) или скан PDF «как фото»
    /// (isPhotoScan: «абзацы» — номера страниц); position — номер страницы; открывается ComicReaderView, без озвучки и языка
    var isComic: Bool { format == "CBZ" || isPhotoScan }

    /// Скан PDF, добавленный «как фото»: сам PDF — в ComicStore.scan
    var isPhotoScan: Bool { format == ComicStore.scanFormat }

    /// Прочитано, от 0 до 1
    var progress: Double {
        paragraphCount > 0 ? min(1, Double(position) / Double(paragraphCount)) : 0
    }
}
