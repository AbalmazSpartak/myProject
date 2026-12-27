import Foundation

/// Записи LibriVox для книги: сохранённая и найденные. Поиск в LibriVox медленный — найденное помним, пока приложение открыто
enum LiveAudioLookup {
    private static var cache: [Int: [LibriVox.Audiobook]] = [:]

    static func cached(gutenbergID: Int?) -> [LibriVox.Audiobook]? {
        gutenbergID.flatMap { cache[$0] }
    }

    /// nil — LibriVox не ответил (не запоминаем, в следующий раз спросим снова)
    static func recordings(for book: Book) async -> [LibriVox.Audiobook]? {
        guard let id = book.gutenbergID else { return [] }
        if let cached = cache[id] { return cached }
        guard let found = try? await LibriVox.recordings(gutenbergID: id, title: book.title) else { return nil }
        cache[id] = found
        return found
    }
}

/// Сопоставление глав текста и глав записи: по номеру («CHAPTER II» ↔ «Chapters 01-02»), по названию, иначе по доле книги
nonisolated enum ChapterMatch {
    /// Глава записи для главы текста
    static func section(chapterTitle: String, chapterIndex: Int, chapterCount: Int, sections: [LibriVox.Section]) -> Int? {
        guard !sections.isEmpty else { return nil }
        if let number = chapterNumber(chapterTitle),
           let hit = sections.first(where: { numbers($0.title).contains(number) }) {
            return hit.number
        }
        let name = letters(chapterTitle)
        if name.count >= 6, let hit = sections.first(where: {
            let other = letters($0.title)
            return other.count >= 6 && (name.contains(other) || other.contains(name))
        }) {
            return hit.number
        }
        let share = Double(chapterIndex) / Double(max(chapterCount, 1))
        return sections[min(Int(share * Double(sections.count)), sections.count - 1)].number
    }

    /// Глава текста для главы записи
    static func chapter(section: LibriVox.Section, sectionIndex: Int, sectionCount: Int, titles: [String]) -> Int {
        guard !titles.isEmpty else { return 0 }
        if let first = numbers(section.title).first,
           let hit = titles.firstIndex(where: { chapterNumber($0) == first }) {
            return hit
        }
        let name = letters(section.title)
        if name.count >= 6, let hit = titles.firstIndex(where: {
            let other = letters($0)
            return other.count >= 6 && (other.contains(name) || name.contains(other))
        }) {
            return hit
        }
        let share = Double(sectionIndex) / Double(max(sectionCount, 1))
        return min(Int(share * Double(titles.count)), titles.count - 1)
    }

    /// «CHAPTER XII. …», «Chapter 3» → номер главы
    static func chapterNumber(_ title: String) -> Int? {
        guard let match = title.firstMatch(of: /(?i)chapter\s+([0-9]+|[ivxlc]+)\b/) else { return nil }
        let value = String(match.1)
        return Int(value) ?? roman(value)
    }

    /// «Chapters 01-02» → [1, 2]; «Chapter 07» → [7]
    static func numbers(_ title: String) -> [Int] {
        if let range = title.firstMatch(of: /(\d+)\s*[-–]\s*(\d+)/), let from = Int(range.1), let to = Int(range.2), from <= to {
            return Array(from...to)
        }
        return title.firstMatch(of: /(\d+)/).flatMap { Int($0.1) }.map { [$0] } ?? []
    }

    private static func roman(_ text: String) -> Int? {
        let values: [Character: Int] = ["i": 1, "v": 5, "x": 10, "l": 50, "c": 100]
        var total = 0, previous = 0
        for character in text.lowercased().reversed() {
            guard let value = values[character] else { return nil }
            total += value < previous ? -value : value
            previous = max(previous, value)
        }
        return total > 0 ? total : nil
    }

    private static func letters(_ text: String) -> String {
        // Без слова «chapter» и номеров: «CHAPTER I. Down the Rabbit-Hole» → «downtherabbithole»
        let cleaned = text.lowercased().replacing(/chapters?\s+[0-9ivxlc]+/, with: "")
        return String(cleaned.unicodeScalars.filter { CharacterSet.letters.contains($0) }.map(Character.init))
    }
}
