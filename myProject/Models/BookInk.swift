import Foundation

/// Штрих, нарисованный поверх текста книги. Страницы перестраиваются при смене шрифта и поворота экрана,
/// поэтому штрих держится не за страницу, а за символ: абзац от начала книги и место в нём.
/// Сам штрих (PencilKit, `PKDrawing` из одного штриха) хранится в точках от левого верхнего угла этого символа
/// при кегле `fontSize`; при другом кегле он растягивается во столько же раз
nonisolated struct InkStroke: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var paragraph: Int
    var location: Int
    var fontSize: Double
    var drawing: Data
    var created = Date()
}

/// Рукописная заметка: отдельный лист для рисования, привязанный к месту в книге, как текстовая заметка.
/// От шрифта не зависит — лист рисуется как есть
nonisolated struct BookSketch: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var paragraph: Int
    /// Где в абзаце стоит место (символы абзаца) — по нему на странице ставится значок
    var location: Int
    /// Фраза, к которой привязан лист (выделенное), — подпись в списке заметок
    var quote: String
    var drawing: Data
    var created = Date()
    var edited = Date()
}

/// Всё нарисованное в книге — одним файлом у книги
nonisolated struct BookInk: Codable, Hashable, Sendable {
    var strokes: [InkStroke] = []
    var sketches: [BookSketch] = []

    var isEmpty: Bool { strokes.isEmpty && sketches.isEmpty }

    static func decode(_ data: Data?) -> BookInk {
        data.flatMap { try? PropertyListDecoder().decode(BookInk.self, from: $0) } ?? BookInk()
    }

    func encoded() -> Data? {
        guard !isEmpty else { return nil }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try? encoder.encode(self)
    }
}

extension Book {
    /// Рисунки поверх текста и рукописные заметки
    var ink: BookInk {
        get { BookInk.decode(inkData) }
        set {
            inkData = newValue.encoded()
            hasInk = !newValue.isEmpty
        }
    }
}
