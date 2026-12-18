import Foundation

/// Черновик окна «Изменить книгу»: в книгу пишется только по «Сохранить». Числа и темы — текстом, как в полях
struct BookEditDraft: Equatable {
    var title: String
    var author: String
    var cover: Data?
    var subtitle: String
    var series: String
    var seriesIndex: String
    var seriesTotal: String
    var publisher: String
    var published: String
    var isbn: String
    var identifier: String
    /// Через запятую
    var subjects: String
    var summary: String
    /// Пусто — «Авто» (по тексту книги)
    var language: String
    var locked: Set<BookMetadata.Field>

    init(_ book: Book) {
        title = book.title
        author = book.author
        cover = book.coverData
        let metadata = book.metadata
        subtitle = metadata.subtitle
        series = metadata.series
        seriesIndex = BookMetadata.numberText(metadata.seriesIndex)
        seriesTotal = metadata.seriesTotal.map(String.init) ?? ""
        publisher = metadata.publisher
        published = metadata.published
        isbn = metadata.isbn
        identifier = metadata.identifier
        subjects = metadata.subjects.joined(separator: ", ")
        summary = metadata.summary
        language = book.language
        locked = Set(book.lockedFields.compactMap(BookMetadata.Field.init(rawValue:)))
    }

    var metadata: BookMetadata {
        BookMetadata(subtitle: subtitle, series: series, seriesIndex: BookMetadata.number(from: seriesIndex),
                     seriesTotal: Int(seriesTotal.trimmingCharacters(in: .whitespaces)),
                     publisher: publisher, published: published, isbn: isbn, identifier: identifier,
                     subjects: BookMetadata.subjects(from: subjects), summary: summary).cleaned
    }

    /// Номер или «всего в серии» вписаны, но это не число
    var hasBadSeriesNumbers: Bool {
        let index = seriesIndex.trimmingCharacters(in: .whitespaces), total = seriesTotal.trimmingCharacters(in: .whitespaces)
        return (!index.isEmpty && BookMetadata.number(from: index) == nil) || (!total.isEmpty && (Int(total) ?? 0) <= 0)
    }

    /// Найденное в интернете — в поля без замка. Пустое найденное поле вписанное не стирает. Возвращает изменённые поля
    @discardableResult
    mutating func apply(_ result: OpenLibrary.Result) -> [BookMetadata.Field] {
        let found = result.metadata
        let values: [(BookMetadata.Field, WritableKeyPath<BookEditDraft, String>, String)] = [
            (.title, \.title, result.title), (.subtitle, \.subtitle, result.subtitle), (.author, \.author, result.author),
            (.publisher, \.publisher, found.publisher), (.published, \.published, found.published), (.isbn, \.isbn, found.isbn),
            (.subjects, \.subjects, found.subjects.joined(separator: ", ")), (.summary, \.summary, found.summary),
        ]
        var changed: [BookMetadata.Field] = []
        for (field, path, value) in values {
            let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !locked.contains(field), !value.isEmpty, self[keyPath: path] != value else { continue }
            self[keyPath: path] = value
            changed.append(field)
        }
        if !locked.contains(.cover), let image = result.cover, image != cover {
            cover = image
            changed.insert(.cover, at: 0)
        }
        return changed
    }

    /// Название поля для сообщения «Изменено: название, обложка»
    static func name(_ field: BookMetadata.Field) -> String {
        switch field {
        case .cover: String(localized: "обложка")
        case .title: String(localized: "название")
        case .subtitle: String(localized: "подзаголовок")
        case .author: String(localized: "автор")
        case .publisher: String(localized: "издатель")
        case .published: String(localized: "дата издания")
        case .isbn: String(localized: "ISBN")
        case .subjects: String(localized: "темы")
        case .summary: String(localized: "описание")
        }
    }
}
