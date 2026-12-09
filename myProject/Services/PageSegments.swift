import Foundation

/// Какие куски абзацев попадают на страницу, занимающую символы `chars` склеенного текста (абзацы через «\n»).
/// Идёт только по абзацам страницы, а не по всей главе: первый находится бинарным поиском
nonisolated enum PageSegments {
    /// Кусок абзаца на странице: номер абзаца, где начинается и сколько символов
    struct Piece: Equatable, Sendable {
        let paragraph: Int
        let location: Int
        let length: Int
    }

    /// Абзацы, которые почти наверняка на открытой странице, — их красят первыми, остальная глава следом.
    /// От места чтения: назад около страницы (страница может начинаться с абзацев выше) и вперёд около страницы.
    /// atEnd — открыли последнюю страницу главы: берём конец главы. letters — сколько букв примерно вмещает страница
    static func visibleParagraphs(lengths: [Int], from start: Int, atEnd: Bool, letters: Int = 1200) -> Range<Int> {
        guard !lengths.isEmpty else { return 0..<0 }
        if atEnd {
            var lower = lengths.count, count = 0
            while lower > 0, count < letters * 2 {
                lower -= 1
                count += lengths[lower]
            }
            return lower..<lengths.count
        }
        let start = min(max(start, 0), lengths.count - 1)
        var lower = start, before = 0
        while lower > 0, before < letters {
            lower -= 1
            before += lengths[lower]
        }
        var upper = start, after = 0
        while upper < lengths.count, after < letters {
            after += lengths[upper]
            upper += 1
        }
        return lower..<upper
    }

    /// starts — с какого символа склеенного текста начинается каждый абзац; lengths — длины абзацев
    static func pieces(starts: [Int], lengths: [Int], chars: NSRange) -> [Piece] {
        guard !starts.isEmpty, starts.count == lengths.count else { return [] }
        // Последний абзац, который начинается не позже начала страницы
        var low = 0, high = starts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if starts[middle] <= chars.location { low = middle } else { high = middle - 1 }
        }
        var result: [Piece] = []
        var index = low
        while index < starts.count, starts[index] < NSMaxRange(chars) {
            let from = max(chars.location, starts[index]), to = min(NSMaxRange(chars), starts[index] + lengths[index])
            if to > from { result.append(Piece(paragraph: index, location: from - starts[index], length: to - from)) }
            index += 1
        }
        return result
    }
}
