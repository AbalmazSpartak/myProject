import Foundation

/// Подсветка текста под живой голос LibriVox: слова, распознанные в записи главы (со временем), сопоставляются
/// со словами текста книги. Распознавание ошибается в отдельных словах, у чтеца бывают вступление («This is a LibriVox
/// recording…») и подписи, которых нет в тексте, — поэтому идём по обеим последовательностям и после расхождения
/// ищем ближайшее место, где снова совпадают три слова подряд. Слова без пары получают время между соседями.
/// Проба на «A Christmas Carol», Stave One: 89% слов текста со своим временем (карточка res13)
nonisolated enum LiveAlignment {
    /// Слово, распознанное в записи, и секунда, когда оно звучит
    struct Heard: Codable, Sendable, Equatable {
        let word: String
        let time: Double
    }

    /// Слово книги (сквозной номер абзаца, символы в нём) и когда его произносит чтец
    struct Mark: Codable, Sendable, Equatable {
        let paragraph: Int
        let location: Int
        let length: Int
        let time: Double
    }

    /// Слова строки: буквы и цифры без регистра; апостроф и дефис делят слово («Scrooge’s» → scrooge, s), как у распознавания
    static func tokens(_ text: String) -> [(token: String, range: NSRange)] {
        let ns = text as NSString
        guard let regex = try? NSRegularExpression(pattern: "[\\p{L}\\p{N}]+") else { return [] }
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map {
            (ns.substring(with: $0.range).lowercased(), $0.range)
        }
    }

    /// Совпадение трёх слов подряд — достаточно, чтобы считать место найденным
    private static let anchor = 3
    /// Насколько далеко вперёд ищем совпадение после расхождения (слов в каждой последовательности)
    private static let window = 40
    /// Потеряли место — ищем дальше по записи (вставка чтеца, пропуск в распознавании)
    private static let wideSearch = 800

    /// paragraphs — текст, который читает запись (глава или несколько), firstParagraph — сквозной номер первого абзаца
    static func align(heard: [Heard], paragraphs: [String], firstParagraph: Int) -> [Mark] {
        alignDetailed(heard: heard, paragraphs: paragraphs, firstParagraph: firstParagraph).marks
    }

    /// То же и сколько слов текста совпало с записью точно (остальные — время между соседями)
    static func alignDetailed(heard: [Heard], paragraphs: [String], firstParagraph: Int) -> (marks: [Mark], matched: Int, words: Int) {
        var text: [(token: String, paragraph: Int, range: NSRange)] = []
        for (index, paragraph) in paragraphs.enumerated() {
            text += tokens(paragraph).map { ($0.token, firstParagraph + index, $0.range) }
        }
        var spoken: [(token: String, time: Double)] = []
        for item in heard {
            spoken += tokens(item.word).map { ($0.token, item.time) }
        }
        let n = text.count, m = spoken.count
        guard n >= anchor, m >= anchor else { return ([], 0, n) }

        // Где в записи встречается каждая тройка слов — для поиска, когда место потеряно
        var positions: [String: [Int]] = [:]
        for j in 0...(m - anchor) {
            positions[(j..<j + anchor).map { spoken[$0].token }.joined(separator: " "), default: []].append(j)
        }
        func key(_ i: Int) -> String { (i..<i + anchor).map { text[$0].token }.joined(separator: " ") }
        func same(_ i: Int, _ j: Int) -> Bool {
            guard i + anchor <= n, j + anchor <= m else { return false }
            return (0..<anchor).allSatisfy { text[i + $0].token == spoken[j + $0].token }
        }
        /// Первое место в записи после from, где звучат три слова текста начиная с i
        func find(_ i: Int, after from: Int, within limit: Int) -> Int? {
            guard i + anchor <= n else { return nil }
            return positions[key(i)]?.first { $0 >= from && $0 < from + limit }
        }

        var times = [Double?](repeating: nil, count: n)
        var i = 0, j = 0
        // Начало: текст главы начинается не с первых слов записи (вступление чтеца, предисловие)
        start: for a in 0..<min(300, n) {
            if let found = find(a, after: 0, within: m) {
                i = a
                j = found
                break start
            }
        }
        while i < n, j < m {
            if text[i].token == spoken[j].token {
                times[i] = spoken[j].time
                i += 1
                j += 1
                continue
            }
            // Ближайшее место, где снова совпадают три слова: сначала с наименьшим сдвигом в обеих последовательностях
            var step: (Int, Int)?
            search: for sum in 1...(2 * window) {
                for a in max(0, sum - window)...min(sum, window) where same(i + a, j + sum - a) {
                    step = (a, sum - a)
                    break search
                }
            }
            if let (a, b) = step {
                i += a
                j += b
                continue
            }
            // Потеряли место: ищем следующие слова текста дальше по записи; не нашли — слово текста без пары
            var resync: (Int, Int)?
            for a in 0..<60 {
                if let found = find(i + a, after: j, within: wideSearch) {
                    resync = (i + a, found)
                    break
                }
            }
            if let (ni, nj) = resync {
                i = ni
                j = nj
            } else {
                i += 1
            }
        }

        // Слова без пары — время между соседями; за краями совпавших слов подсветки нет
        // Края — по уверенным местам: пять слов подряд совпали. Одиночные случайные совпадения в начале и в конце
        // (вступление чтеца, «End of chapter», начало следующей главы в окне текста) подсветку не тянут
        let solid = 5
        let runStarts = (0...max(n - solid, 0)).filter { k in k + solid <= n && (k..<k + solid).allSatisfy { times[$0] != nil } }
        guard let firstRun = runStarts.first, let lastRun = runStarts.last else { return ([], 0, n) }
        // От уверенных мест край продлевается, пока совпадает хотя бы половина слов (не дальше 30 слов): последняя фраза
        // с одним нераспознанным словом остаётся с подсветкой
        func extended(from edge: Int, step: Int) -> Int {
            var result = edge, hits = 0, k = edge
            for distance in 1...30 {
                k = edge + step * distance
                guard k >= 0, k < n else { break }
                if times[k] != nil {
                    hits += 1
                    if hits * 2 >= distance { result = k }
                }
            }
            return result
        }
        let first = extended(from: firstRun, step: -1), last = extended(from: lastRun + solid - 1, step: 1)
        let matched = times[first...last].filter { $0 != nil }.count
        var marks: [Mark] = []
        var previous = times[first] ?? 0
        var index = first
        while index <= last {
            if let time = times[index] {
                previous = max(previous, time)
                marks.append(Mark(paragraph: text[index].paragraph, location: text[index].range.location,
                                  length: text[index].range.length, time: previous))
                index += 1
                continue
            }
            // Кусок без пары: от previous до следующего известного времени, поровну на слово
            let next = (index...last).first { times[$0] != nil } ?? last
            let end = max(times[next] ?? previous, previous)
            let count = next - index + 1
            for k in index..<next {
                let time = previous + (end - previous) * Double(k - index + 1) / Double(count)
                marks.append(Mark(paragraph: text[k].paragraph, location: text[k].range.location,
                                  length: text[k].range.length, time: time))
            }
            index = next
        }
        return (marks, matched, n)
    }

    /// Секунда записи, когда чтец доходит до места в тексте (сквозной номер абзаца, символ); nil — места нет в разметке
    static func time(paragraph: Int, location: Int, in marks: [Mark]) -> Double? {
        marks.first { $0.paragraph > paragraph || ($0.paragraph == paragraph && NSMaxRange(NSRange(location: $0.location, length: $0.length)) > location) }?.time
    }

    /// Когда в записи звучит фраза (символы абзаца): от её первого слова до первого слова следующей; nil — фразы в разметке нет
    static func seconds(of phrase: NSRange, paragraph: Int, in marks: [Mark]) -> ClosedRange<Double>? {
        func isInside(_ mark: Mark) -> Bool { mark.paragraph == paragraph && mark.location >= phrase.location && mark.location < NSMaxRange(phrase) }
        guard let first = marks.firstIndex(where: isInside), let last = marks.lastIndex(where: isInside) else { return nil }
        let start = max(marks[first].time - 0.15, 0)
        // Чуть раньше следующего слова: иначе в повторе слышно его начало. Дальше ничего не размечено — слово звучит около секунды
        let end = last + 1 < marks.count ? marks[last + 1].time - 0.15 : marks[last].time + 1.2
        return start...max(end, start + 0.4)
    }

    /// Начало предложения, в котором стоит символ location: после «.», «!», «?», «…» и закрывающей кавычки.
    /// Смена голоса начинает фразу целиком, а не с середины
    static func sentenceStart(_ text: String, before location: Int) -> Int {
        let ns = text as NSString
        let ends = CharacterSet(charactersIn: ".!?…")
        let skipped = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "”’\"»)"))
        func scalar(_ index: Int) -> Unicode.Scalar? { Unicode.Scalar(ns.character(at: index)) }
        /// После знака в from — новое предложение: дальше (за пробелами и закрывающими кавычками) заглавная буква или открывающая кавычка
        func startsSentence(_ from: Int) -> Int? {
            var k = from
            while k < ns.length, let next = scalar(k), skipped.contains(next) { k += 1 }
            guard k < ns.length, let first = scalar(k) else { return nil }
            return CharacterSet.uppercaseLetters.contains(first) || "“\"‘«(".unicodeScalars.contains(first) ? k : nil
        }
        var k = max(0, min(location, ns.length))
        while k > 0 {
            if let previous = scalar(k - 1), ends.contains(previous), let start = startsSentence(k), start <= location { return start }
            k -= 1
        }
        return 0
    }

    /// Слово, которое звучит в секунду time: последнее с временем не позже неё
    static func mark(at time: Double, in marks: [Mark]) -> Mark? {
        guard let first = marks.first, time >= first.time - 0.2 else { return nil }
        var low = 0, high = marks.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if marks[middle].time <= time { low = middle } else { high = middle - 1 }
        }
        return marks[low]
    }
}
