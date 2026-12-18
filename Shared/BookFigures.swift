import Foundation
import CoreGraphics

/// Картинка в тексте книги (схема, график, таблица со скана): абзац главы из одного знака — U+E000 + номер картинки.
/// Сама картинка — файл «<номер>.jpg» рядом с базой (BookFigureStore), размеры — в «figures.json» там же.
/// В абзаце нет ни букв, ни цифр: озвучка, поиск, перевод и счёт слов его пропускают сами.
/// Номер — в самом знаке, а не в номере абзаца: место картинки не теряется, когда главы делятся заново или начало книги обрезано
nonisolated enum BookFigure {
    /// Частная область Unicode: U+E000… — таких знаков в текстах книг нет; до U+F8FF (знак Apple) не доходим
    private static let first: UInt32 = 0xE000
    static let limit = 6000

    static func marker(_ id: Int) -> String {
        guard id >= 0, id < limit, let scalar = Unicode.Scalar(first + UInt32(id)) else { return "" }
        return String(Character(scalar))
    }

    /// Номер картинки, если абзац — картинка; иначе nil
    static func id(of paragraph: String) -> Int? {
        guard paragraph.utf16.count == 1, let scalar = paragraph.unicodeScalars.first,
              scalar.value >= first, scalar.value < first + UInt32(limit) else { return nil }
        return Int(scalar.value - first)
    }

    static func isFigure(_ paragraph: String) -> Bool { id(of: paragraph) != nil }
}

/// Размер вырезанной картинки в точках и чёрно-белая ли она: чёрно-белую в тёмной теме можно показать светлыми линиями на тёмном
nonisolated struct BookFigureInfo: Codable, Sendable, Hashable {
    var width: Int
    var height: Int
    var mono: Bool

    /// Высота к ширине
    var aspect: CGFloat { width > 0 ? CGFloat(height) / CGFloat(width) : 1 }
}

/// Картинки книг: Application Support/BookFigures/<id книги>/<номер>.jpg и figures.json (номер → размер)
nonisolated enum BookFigureStore {
    static let indexName = "figures.json"

    static var root: URL { URL.applicationSupportDirectory.appending(path: "BookFigures", directoryHint: .isDirectory) }

    static func folder(book: UUID) -> URL { root.appending(path: book.uuidString, directoryHint: .isDirectory) }

    static func fileName(_ id: Int) -> String { "\(id).jpg" }

    static func url(book: UUID, id: Int) -> URL { folder(book: book).appending(path: fileName(id)) }

    /// Перенести папку с картинками (временную, после разбора) к книге
    @discardableResult
    static func save(_ source: URL, book: UUID) -> Bool {
        let target = folder(book: book)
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
        try? FileManager.default.removeItem(at: folder(book: book))
    }

    /// Размеры картинок книги: номер → размер. Пусто — картинок нет
    static func info(book: UUID) -> [Int: BookFigureInfo] {
        guard let data = try? Data(contentsOf: folder(book: book).appending(path: indexName)),
              let list = try? JSONDecoder().decode([String: BookFigureInfo].self, from: data) else { return [:] }
        return Dictionary(list.compactMap { key, value in Int(key).map { ($0, value) } }, uniquingKeysWith: { first, _ in first })
    }

    static func encodedIndex(_ info: [Int: BookFigureInfo]) -> Data? {
        try? JSONEncoder().encode(Dictionary(uniqueKeysWithValues: info.map { (String($0.key), $0.value) }))
    }

    /// Все файлы папки книги (картинки и figures.json) — для резервной копии
    static func files(book: UUID) -> [(name: String, data: Data)] {
        let folder = folder(book: book)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        return names.sorted().compactMap { name in
            (try? Data(contentsOf: folder.appending(path: name))).map { (name, $0) }
        }
    }

    /// Файлы из резервной копии — в папку книги (прежние картинки этой книги заменяются)
    static func restore(_ files: [(name: String, data: Data)], book: UUID) {
        delete(book: book)
        guard !files.isEmpty else { return }
        let folder = folder(book: book)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in files where !file.name.contains("/") && !file.name.hasPrefix(".") {
            try? file.data.write(to: folder.appending(path: file.name))
        }
    }
}
