import Foundation

/// Закладка в книге: абзац от начала книги, когда поставлена и заметка к ней
nonisolated struct BookBookmark: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var paragraph: Int
    var created = Date()
    var note = ""
}

extension Book {
    /// Закладки по порядку в книге
    var bookmarks: [BookBookmark] {
        get { bookmarksData.flatMap { try? JSONDecoder().decode([BookBookmark].self, from: $0) } ?? [] }
        set { bookmarksData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue.sorted { $0.paragraph < $1.paragraph }) }
    }
}

/// Заметка в книге: выделенная фраза, абзац от начала книги и описание читателя
nonisolated struct BookNote: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var paragraph: Int
    var text: String
    var note = ""
    var created = Date()
    /// Где выделенное стоит в абзаце (символы абзаца) — по нему страница подсвечивает заметку; у старых заметок нет
    var location: Int?
    var length: Int?
    /// Цвет маркера (`NoteColor.rawValue`); у старых заметок нет — прежняя подсветка основным цветом.
    /// Строкой, а не перечислением: неизвестный цвет из будущей версии не ломает чтение всех заметок книги
    var color: String?

    var noteColor: NoteColor? { color.flatMap(NoteColor.init(rawValue:)) }
}

/// Цвета маркера заметок — как у маркеров на бумаге
nonisolated enum NoteColor: String, CaseIterable, Identifiable, Sendable {
    case yellow, green, blue, pink, purple

    var id: String { rawValue }

    var name: String {
        switch self {
        case .yellow: String(localized: "Жёлтый")
        case .green: String(localized: "Зелёный")
        case .blue: String(localized: "Голубой")
        case .pink: String(localized: "Розовый")
        case .purple: String(localized: "Сиреневый")
        }
    }

    /// Последний выбранный цвет — новая заметка начинается с него
    static let lastKey = "note_last_color"
}

extension Book {
    /// Заметки по порядку в книге
    var notes: [BookNote] {
        get { notesData.flatMap { try? JSONDecoder().decode([BookNote].self, from: $0) } ?? [] }
        set { notesData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue.sorted { $0.paragraph < $1.paragraph }) }
    }
}
