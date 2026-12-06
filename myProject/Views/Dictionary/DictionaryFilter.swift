import SwiftUI

enum DictionaryFilter: Hashable {
    case general
    case category(Category)
    case list(WordList)
    case mistakes
    /// Встроенные слова из списков Oxford 3000/5000; level — один уровень или все
    case oxford(level: String?)
    /// Встроенные слова не из Oxford: фразовые глаголы, выражения, предметы
    case extra
}

extension DictionaryFilter {
    /// Строка для запоминания набора между запусками
    var storageKey: String {
        switch self {
        case .general: "general"
        case .mistakes: "mistakes"
        case .extra: "extra"
        case .oxford(let level): "oxford:\(level ?? "")"
        case .category(let category): "category:\(category.id.uuidString)"
        case .list(let list): "list:\(list.id.uuidString)"
        }
    }
}

/// С какого места открыть «Папки»
enum FoldersStart: Identifiable {
    case root, topics

    var id: Self { self }
}
