import Foundation

/// Главы записи LibriVox для показа. Каждый чтец называет их по-своему: «Chapter 4 The Flight», «04 - The Flight», «IV», «Stave 1»,
/// «Chapters 1-4», «A Scandal in Bohemia, Part 1» — а в плеере они читаются так же, как главы книги: «The Flight», «Глава 4 из 17».
/// Запись поделена не по главам — вместо номера главы «Запись 2 из 40»
nonisolated struct RecordingChapters: Sendable, Equatable {
    /// Для списка: «The Flight»; своего названия нет — «Глава 4», «Главы 1–4»
    let names: [String]
    /// Крупно в плеере: «The Flight», а у главы с одним номером — «Глава 4 из 17»
    let headlines: [String]
    /// Под ним: «Глава 4 из 17 · запись LibriVox», «Запись 2 из 40 · LibriVox»
    let places: [String]
    /// Номер для списка: главы, а если запись поделена иначе — по порядку; nil — предисловие
    let numbers: [Int?]

    init(titles: [String]) {
        let parts = titles.enumerated().map { Self.parse($1, index: $0) }
        let chapters = parts.compactMap(\.number)
        // Номера глав — если каждая запись это одна глава и номера идут подряд, а не начинаются заново во второй части книги
        let isByChapter = !chapters.isEmpty && !parts.contains { $0.isPiece } && zip(chapters, chapters.dropFirst()).allSatisfy { $0 < $1 }
        let count = max(chapters.count, chapters.last ?? 0)
        names = parts.map { $0.name ?? $0.number.map { String(localized: "Глава \($0)") } ?? "" }
        numbers = parts.indices.map { isByChapter ? parts[$0].number : $0 + 1 }
        headlines = parts.indices.map { index in
            if let name = parts[index].name { return name }
            guard let number = parts[index].number else { return "" }
            return isByChapter ? String(localized: "Глава \(number) из \(count)") : String(localized: "Глава \(number)")
        }
        places = parts.indices.map { index in
            guard isByChapter, let number = parts[index].number else { return String(localized: "Запись \(index + 1) из \(titles.count) · LibriVox") }
            // Номер главы уже крупно — второй раз не повторяем
            return parts[index].name == nil ? String(localized: "Запись LibriVox") : String(localized: "Глава \(number) из \(count) · запись LibriVox")
        }
    }

    /// name — nil, если в названии только номер; isPiece — несколько глав сразу или кусок одной
    private static func parse(_ title: String, index: Int) -> (name: String?, number: Int?, isPiece: Bool) {
        let title = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !title.isEmpty else { return (String(localized: "Запись \(index + 1)"), nil, false) }
        // «Chapters 1-4», «Chapter 1 to 3»
        if let match = title.wholeMatch(of: /(?i)chapters?\s+(\d+)\s*(?:[-–—&]|to|and)\s*(\d+)/), let from = Int(match.1), let to = Int(match.2) {
            return (String(localized: "Главы \(from)–\(to)"), nil, true)
        }
        // «A Scandal in Bohemia, Part 1», «01 At the Admiral Benbow - 02 Black Dog»
        let isPiece = title.firstMatch(of: /(?i)^chapters\b|\bpart\s+(?:\d+|one|two|three|four|[ivx]+)\b|\bpt\.?\s*\d|[-–—+&]\s*\d{1,3}\s+\p{L}/) != nil
        // «01 - My Early Home», «01-Jonathan Harker’s Journal», «01 At the Admiral Benbow» — номер по порядку
        if let match = title.prefixMatch(of: /(\d{1,3})(?:\s*[-–—:.]\s*|\s+)(?=[\p{L}“"‘'«])/), let number = Int(match.1),
           match.0.contains(where: { "-–—:.".contains($0) }) || abs(number - index - 1) <= 1 {
            // Две главы в одной записи — название целиком: иначе номер останется только у второй
            if isPiece, title.firstMatch(of: /[-–—+&]\s*\d{1,3}\s+\p{L}/) != nil { return (title, nil, true) }
            return (String(title[match.range.upperBound...]), number > 0 ? number : nil, isPiece)
        }
        guard !isPiece, let number = ParallelText.chapterNumber(title) else { return (title, nil, isPiece) }
        return (ChapterNumbering.cleanTitle(title), number, false)
    }
}
