import Foundation

/// Порядок книг в «Все книги»: группы (свои группы, теги, автор, статус, формат) и сортировка по нескольким признакам —
/// что выше в списке, то главнее, следующие решают, когда первые совпадают; у каждого признака своё направление
nonisolated struct LibraryOrder: Codable, Equatable, Sendable {
    enum Key: String, Codable, CaseIterable, Sendable, Identifiable {
        // Порядок списка вначале: после последнего чтения — дата добавления (неоткрытые — от новых к старым, как раньше)
        case opened, added, title, author, format, length, progress, remaining

        var id: Self { self }

        var title: String {
            switch self {
            case .opened: String(localized: "Последнее чтение")
            case .title: String(localized: "Название")
            case .author: String(localized: "Автор")
            case .format: String(localized: "Формат")
            case .length: String(localized: "Объём")
            case .added: String(localized: "Дата добавления")
            case .progress: String(localized: "Прогресс чтения")
            case .remaining: String(localized: "Осталось читать")
            }
        }

        /// Что значит стрелка: «А → Я», «Сначала новые»…
        func direction(ascending: Bool) -> String {
            switch self {
            case .title, .author, .format:
                ascending ? String(localized: "А → Я") : String(localized: "Я → А")
            case .opened, .added:
                ascending ? String(localized: "Сначала давние") : String(localized: "Сначала новые")
            case .length:
                ascending ? String(localized: "Сначала короткие") : String(localized: "Сначала длинные")
            case .progress:
                ascending ? String(localized: "Сначала меньше прочитано") : String(localized: "Сначала больше прочитано")
            case .remaining:
                ascending ? String(localized: "Сначала почти дочитанные") : String(localized: "Сначала где больше осталось")
            }
        }

        /// Направление, с которым признак стоит в списке вначале
        var defaultAscending: Bool {
            switch self {
            case .opened, .added, .progress: false
            case .title, .author, .format, .length, .remaining: true
            }
        }
    }

    struct Rule: Codable, Equatable, Sendable, Identifiable {
        var key: Key
        var ascending: Bool
        var id: Key { key }
    }

    enum Grouping: String, Codable, CaseIterable, Sendable, Identifiable {
        // Порядок строк в окне «Порядок книг»; сохраняется по имени, так что строки можно переставлять
        case none, group, tag, author, status, format

        var id: Self { self }

        var title: String {
            switch self {
            case .none: String(localized: "Без групп")
            case .group: String(localized: "Группы")
            case .tag: String(localized: "Теги")
            case .author: String(localized: "Авторы")
            case .status: String(localized: "Статус")
            case .format: String(localized: "Формат")
            }
        }
    }

    enum Status: Int, CaseIterable, Sendable {
        case reading, unread, finished

        var title: String {
            switch self {
            case .reading: String(localized: "Читаю")
            case .unread: String(localized: "Не начаты")
            case .finished: String(localized: "Прочитаны")
            }
        }
    }

    /// Что о книге нужно для порядка
    struct Item: Sendable {
        var title: String
        var author: String
        var format: String
        var added: Date
        var opened: Date?
        /// Длина текста (абзацев)
        var length: Int
        /// Прочитано, от 0 до 1
        var progress: Double
        /// Своя группа книги (пусто — без группы) и теги
        var group: String = ""
        var tags: [String] = []

        var remaining: Double { Double(length) * (1 - progress) }

        /// Как у подписи под обложкой: 0 — «Не начата», от 98% — «Прочитана»
        var status: Status {
            if progress <= 0 { return .unread }
            return progress >= 0.98 ? .finished : .reading
        }
    }

    struct Group<Value>: Identifiable {
        let id: String
        let title: String
        let values: [Value]
    }

    var grouping: Grouping
    var rules: [Rule]

    /// Главный признак — верхний
    var main: Rule { rules.first ?? Rule(key: .opened, ascending: false) }

    static let standard = make(first: .opened)

    /// Все признаки по порядку списка; first — наверх
    static func make(first: Key, grouping: Grouping = .none) -> LibraryOrder {
        let keys = [first] + Key.allCases.filter { $0 != first }
        return LibraryOrder(grouping: grouping, rules: keys.map { Rule(key: $0, ascending: $0.defaultAscending) })
    }

    /// Прежняя настройка «books_sort»: недавно открытые, недавно добавленные, по алфавиту, по прогрессу
    static func legacy(_ raw: String?) -> LibraryOrder {
        switch raw {
        case "added": make(first: .added)
        case "title": make(first: .title)
        case "progress": make(first: .progress)
        default: standard
        }
    }

    /// Из сохранённой строки. Признаки, которых не было в прошлой версии, дописываются в конец, повторы убираются
    static func decode(_ text: String) -> LibraryOrder? {
        guard !text.isEmpty, var order = try? JSONDecoder().decode(LibraryOrder.self, from: Data(text.utf8)) else { return nil }
        var seen: Set<Key> = []
        order.rules = order.rules.filter { seen.insert($0.key).inserted }
        order.rules += Key.allCases.filter { !seen.contains($0) }.map { Rule(key: $0, ascending: $0.defaultAscending) }
        return order
    }

    var encoded: String {
        (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    mutating func toggle(_ key: Key) {
        guard let index = rules.firstIndex(where: { $0.key == key }) else { return }
        rules[index].ascending.toggle()
    }

    // MARK: - Сортировка и группы

    /// По признакам сверху вниз; совсем одинаковые остаются в прежнем порядке
    func sorted<Value>(_ values: [Value], item: (Value) -> Item) -> [Value] {
        let items = values.map(item)
        let order = items.indices.sorted { lhs, rhs in
            for rule in rules {
                let result = Self.compare(items[lhs], items[rhs], by: rule)
                if result != .orderedSame { return result == .orderedAscending }
            }
            return lhs < rhs
        }
        return order.map { values[$0] }
    }

    /// Слова — без учёта регистра, числа — по величине («Том 2» раньше «Том 10»)
    static func textOrder(_ lhs: String, _ rhs: String) -> ComparisonResult {
        lhs.compare(rhs, options: [.caseInsensitive, .numeric], range: nil, locale: .current)
    }

    /// Пустое (нет автора, не открывали) — всегда в конце, в какую сторону ни сортируй
    static func compare(_ lhs: Item, _ rhs: Item, by rule: Rule) -> ComparisonResult {
        func ordered<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
            a == b ? .orderedSame : ((a < b) == rule.ascending ? .orderedAscending : .orderedDescending)
        }
        func text(_ a: String, _ b: String) -> ComparisonResult {
            let a = a.trimmingCharacters(in: .whitespaces), b = b.trimmingCharacters(in: .whitespaces)
            if a.isEmpty || b.isEmpty { return a.isEmpty == b.isEmpty ? .orderedSame : (a.isEmpty ? .orderedDescending : .orderedAscending) }
            let result = textOrder(a, b)
            guard result != .orderedSame, !rule.ascending else { return result }
            return result == .orderedAscending ? .orderedDescending : .orderedAscending
        }
        switch rule.key {
        case .opened:
            switch (lhs.opened, rhs.opened) {
            case let (a?, b?): return ordered(a, b)
            case (nil, nil): return .orderedSame
            case (nil, _): return .orderedDescending
            case (_, nil): return .orderedAscending
            }
        case .title: return text(lhs.title, rhs.title)
        case .author: return text(lhs.author, rhs.author)
        case .format: return text(lhs.format, rhs.format)
        case .length: return ordered(lhs.length, rhs.length)
        case .added: return ordered(lhs.added, rhs.added)
        case .progress: return ordered(lhs.progress, rhs.progress)
        case .remaining: return ordered(lhs.remaining, rhs.remaining)
        }
    }

    /// Группы для «Все книги»; внутри группы — порядок values (уже отсортированных).
    /// Авторы и форматы — по алфавиту в направлении своего признака, «Без автора» и «Другое» — в конце; статусы — читаю, не начаты, прочитаны.
    /// Свои группы и теги — по алфавиту, «Без группы» и «Без тегов» — в конце; книга с тремя тегами — в трёх разделах
    func groups<Value>(_ values: [Value], item: (Value) -> Item) -> [Group<Value>] {
        switch grouping {
        case .none:
            return [Group(id: "all", title: "", values: values)]
        case .status:
            let statuses = values.map { item($0).status }
            return Status.allCases.compactMap { status in
                let members = zip(values, statuses).filter { $0.1 == status }.map(\.0)
                return members.isEmpty ? nil : Group(id: "status-\(status.rawValue)", title: status.title, values: members)
            }
        case .author, .format, .group, .tag:
            let names: [[String]] = values.map {
                let item = item($0)
                switch grouping {
                case .author: return [item.author]
                case .format: return [item.format]
                case .group: return [item.group]
                default: return item.tags.isEmpty ? [""] : item.tags
                }
            }
            // «Lewis Carroll» и «lewis carroll» — одна группа, подпись — как у первой книги
            var order: [String] = []
            var members: [String: [Value]] = [:]
            var display: [String: String] = [:]
            for (value, bookNames) in zip(values, names) {
                var seen: Set<String> = []
                for raw in bookNames {
                    let name = raw.trimmingCharacters(in: .whitespaces)
                    let groupKey = grouping == .format ? name.uppercased() : name.lowercased()
                    guard seen.insert(groupKey).inserted else { continue }
                    if members[groupKey] == nil {
                        order.append(groupKey)
                        display[groupKey] = name
                    }
                    members[groupKey, default: []].append(value)
                }
            }
            // Авторы и форматы — в направлении своего признака сортировки; свои группы и теги — всегда А → Я
            let key: Key? = grouping == .author ? .author : (grouping == .format ? .format : nil)
            let ascending = key.flatMap { key in rules.first { $0.key == key }?.ascending } ?? true
            order.sort { lhs, rhs in
                if lhs.isEmpty || rhs.isEmpty { return !lhs.isEmpty }
                let result = Self.textOrder(display[lhs] ?? lhs, display[rhs] ?? rhs)
                return ascending ? result == .orderedAscending : result == .orderedDescending
            }
            return order.map { groupKey in
                let name = display[groupKey] ?? groupKey
                let title = switch grouping {
                case .author: name.isEmpty ? String(localized: "Без автора") : name
                case .group: name.isEmpty ? String(localized: "Без группы") : name
                case .tag: name.isEmpty ? String(localized: "Без тегов") : name
                default: Self.formatTitle(name)
                }
                return Group(id: "\(grouping.rawValue)-\(groupKey)", title: title, values: members[groupKey] ?? [])
            }
        }
    }

    /// Подпись группы формата: «Сайты» вместо WEB, «Комиксы» вместо CBZ…
    static func formatTitle(_ format: String) -> String {
        switch format.uppercased() {
        case "": String(localized: "Другое")
        case "WEB": String(localized: "Сайты")
        case "RSS": String(localized: "Ленты RSS")
        case "CBZ": String(localized: "Комиксы")
        case "MD": "Markdown"
        default: format.uppercased()
        }
    }
}

extension LibraryOrder.Item {
    init(_ book: Book) {
        self.init(title: book.title, author: book.author, format: book.format, added: book.addedAt, opened: book.lastOpenedAt,
                  length: book.paragraphCount, progress: book.progress, group: book.groupName, tags: book.tags)
    }
}
