import Foundation

/// Свои группы и теги книг: группа у книги одна («Учёба», «Отпуск»), тегов сколько угодно («фэнтези», «перечитать»).
/// Имена без лишних пробелов; «Фэнтези» и «фэнтези» — одно и то же, пишется как в первый раз
nonisolated enum BookLabels {
    static let maxLength = 40

    /// Без пробелов по краям и двойных внутри, не длиннее maxLength
    static func clean(_ name: String) -> String {
        String(name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(maxLength))
    }

    /// Ключ для сравнения: без регистра (ё и е не путаем: «все» и «всё» — разное)
    static func key(_ name: String) -> String { clean(name).lowercased() }

    static func same(_ lhs: String, _ rhs: String) -> Bool { key(lhs) == key(rhs) }

    /// Написание, которое уже есть среди names («фэнтези» → «Фэнтези»); нет такого — само имя, очищенное
    static func spelling(_ name: String, among names: [String]) -> String {
        names.first { same($0, name) } ?? clean(name)
    }

    /// Все разные имена по алфавиту (из групп или тегов всех книг), без пустых
    static func all(_ names: [String]) -> [String] {
        var seen: Set<String> = []
        let unique = names.map(clean).filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        return unique.sorted { LibraryOrder.textOrder($0, $1) == .orderedAscending }
    }

    /// Добавить тег, если такого ещё нет; пустой не добавляется
    static func adding(_ tag: String, to tags: [String]) -> [String] {
        let tag = clean(tag)
        guard !tag.isEmpty, !tags.contains(where: { same($0, tag) }) else { return tags }
        return tags + [tag]
    }

    /// Есть тег — убрать, нет — добавить
    static func toggling(_ tag: String, in tags: [String]) -> [String] {
        tags.contains { same($0, tag) } ? tags.filter { !same($0, tag) } : adding(tag, to: tags)
    }
}
