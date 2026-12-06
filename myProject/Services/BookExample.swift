import Foundation

/// Пример для карточки из книги: разумный кусок текста вокруг слова.
/// Предложение до 25 слов — целиком; короткое дополняется соседним из того же абзаца.
/// Длинное режется по запятым, тире и скобкам, а не посреди фразы, примерно до 15 слов; на месте обрезки — «…».
/// Слово выделено `<b>…</b>`, как примеры в базе (по ним работает «Вставь слово»)
nonisolated enum BookExample {
    /// Короче — добавляется соседнее предложение
    static let minWords = 6
    /// Длиннее — режется вокруг слова
    static let maxWords = 25
    /// Обрезанный кусок добирается соседними частями только до стольких слов: дальше смысла уже хватает,
    /// а кусок с «…» длиной почти в целое предложение читается хуже
    static let trimmedWords = 15
    /// Если даже часть со словом длиннее предела — столько слов с каждой стороны
    static let fallbackSide = 7

    /// paragraph — весь абзац книги, word — место слова (или фразы) в нём
    static func make(paragraph: String, word: Range<String.Index>) -> String {
        guard let range = range(paragraph: paragraph, word: word) else { return "" }
        return text(paragraph: paragraph, range: range, word: word)
    }

    /// Текст примера по его границам в абзаце: слово в `<b>…</b>`, «…» — там, где граница режет предложение
    static func text(paragraph: String, range: Range<String.Index>, word: Range<String.Index>) -> String {
        guard !range.isEmpty, range.lowerBound <= word.lowerBound, word.upperBound <= range.upperBound else { return "" }
        let sentences = sentenceRanges(in: paragraph)
        let cutLeft = sentences.first { $0.contains(range.lowerBound) }
            .map { hasWords(paragraph[$0.lowerBound..<range.lowerBound]) } ?? false
        let last = paragraph.index(before: range.upperBound)
        let cutRight = sentences.first { $0.contains(last) }
            .map { hasWords(paragraph[range.upperBound..<$0.upperBound]) } ?? false
        return compose(paragraph, selection: range, word: word, cutLeft: cutLeft, cutRight: cutRight)
    }

    /// Границы примера в абзаце (см. make); nil — место слова не в абзаце
    static func range(paragraph: String, word: Range<String.Index>) -> Range<String.Index>? {
        guard word.lowerBound >= paragraph.startIndex, word.upperBound <= paragraph.endIndex, !word.isEmpty else { return nil }
        let sentences = sentenceRanges(in: paragraph)
        guard let index = sentences.firstIndex(where: { $0.contains(word.lowerBound) }) else {
            return paragraph.startIndex..<paragraph.endIndex
        }
        // Фраза может заходить в следующее предложение — тогда берутся оба
        var first = index
        var last = sentences.lastIndex(where: { $0.lowerBound < word.upperBound }) ?? index
        last = max(last, index)
        var selection = sentences[first].lowerBound..<sentences[last].upperBound

        if wordCount(paragraph[selection]) < minWords {
            // Короткое: сначала предыдущее предложение, потом следующее — пока не наберётся и пока влезает
            while wordCount(paragraph[selection]) < minWords {
                if first > 0, wordCount(paragraph[sentences[first - 1].lowerBound..<selection.upperBound]) <= maxWords {
                    first -= 1
                } else if last + 1 < sentences.count, wordCount(paragraph[selection.lowerBound..<sentences[last + 1].upperBound]) <= maxWords {
                    last += 1
                } else {
                    break
                }
                selection = sentences[first].lowerBound..<sentences[last].upperBound
            }
            return selection
        }
        guard wordCount(paragraph[selection]) > maxWords else { return selection }
        return clauseWindow(paragraph, sentence: selection, word: word)
    }

    // MARK: - Расширение читателем

    enum Side: Sendable { case start, end }

    /// Граница на кусок дальше: до ближней запятой, тире, скобки или границы предложения, за ней — соседние предложения абзаца.
    /// nil — с этой стороны абзац кончился
    static func extended(_ range: Range<String.Index>, toward side: Side, in paragraph: String) -> Range<String.Index>? {
        let marks = boundaries(in: paragraph)
        switch side {
        case .start:
            guard let mark = marks.last(where: { $0 < range.lowerBound && hasWords(paragraph[$0..<range.lowerBound]) }) else { return nil }
            return mark..<range.upperBound
        case .end:
            guard let mark = marks.first(where: { $0 > range.upperBound && hasWords(paragraph[range.upperBound..<$0]) }) else { return nil }
            return range.lowerBound..<mark
        }
    }

    /// Где пример может начинаться и кончаться: края абзаца, предложений и их частей
    private static func boundaries(in paragraph: String) -> [String.Index] {
        var marks: Set<String.Index> = [paragraph.startIndex, paragraph.endIndex]
        for sentence in sentenceRanges(in: paragraph) {
            marks.formUnion([sentence.lowerBound, sentence.upperBound])
            for piece in clauses(in: paragraph, range: sentence) {
                marks.formUnion([piece.lowerBound, piece.upperBound])
            }
        }
        return marks.sorted()
    }

    /// Пример, который читатель может расширить перед добавлением слова: абзац, место слова и выбранные границы
    nonisolated struct Draft: Equatable, Sendable {
        let paragraph: String
        let word: Range<String.Index>
        /// Как выбрала программа — для «Как было»
        let initial: Range<String.Index>
        private(set) var range: Range<String.Index>

        init?(paragraph: String, word: Range<String.Index>) {
            guard let range = BookExample.range(paragraph: paragraph, word: word) else { return nil }
            self.paragraph = paragraph
            self.word = word
            initial = range
            self.range = range
        }

        var text: String { BookExample.text(paragraph: paragraph, range: range, word: word) }
        var isChanged: Bool { range != initial }
        func canExtend(_ side: Side) -> Bool { BookExample.extended(range, toward: side, in: paragraph) != nil }

        mutating func extend(_ side: Side) {
            if let wider = BookExample.extended(range, toward: side, in: paragraph) { range = wider }
        }

        mutating func reset() { range = initial }
    }

    // MARK: - Предложения и части

    /// Предложения абзаца. Перевод строки без точки в конце (стихи, перенос в тексте) — не конец предложения: части склеиваются
    static func sentenceRanges(in text: String) -> [Range<String.Index>] {
        var raw: [Range<String.Index>] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.bySentences, .substringNotRequired]) { _, range, _, _ in
            raw.append(range)
        }
        var result: [Range<String.Index>] = []
        for range in raw {
            if let previous = result.last, !endsSentence(text[previous]) {
                result[result.count - 1] = previous.lowerBound..<range.upperBound
            } else {
                result.append(range)
            }
        }
        return result
    }

    /// Последний значимый знак (без пробелов и закрывающих кавычек) — точка, ! ? или …;
    /// точка после сокращения («Mr.», «Dr.») или инициала («J.») — не конец
    private static func endsSentence(_ text: Substring) -> Bool {
        let closing: Set<Character> = ["”", "’", "\"", "'", "»", ")"]
        guard let last = text.last(where: { !$0.isWhitespace && !closing.contains($0) }) else { return true }
        guard ".!?…".contains(last) else { return false }
        guard last == "." else { return true }
        let lastWord = text.split(whereSeparator: \.isWhitespace).last.map { $0.filter(\.isLetter) } ?? ""
        if lastWord.count == 1, lastWord.first?.isUppercase == true { return false }
        return !abbreviations.contains(lastWord.lowercased())
    }

    private static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "st", "prof", "sr", "jr", "capt", "col", "gen", "lt", "sgt", "rev", "hon", "messrs",
        "mt", "ft", "vs", "etc", "eg", "ie", "no", "vol", "ch", "fig", "inc", "ltd", "co"
    ]

    /// Длинное предложение → часть со словом и соседние части (ближние первыми), пока влезают в trimmedWords
    private static func clauseWindow(_ text: String, sentence: Range<String.Index>, word: Range<String.Index>) -> Range<String.Index> {
        let pieces = clauses(in: text, range: sentence)
        guard let core = pieces.firstIndex(where: { $0.contains(word.lowerBound) }) else {
            return tokenWindow(text, sentence: sentence, word: word)
        }
        var left = core
        var right = pieces.lastIndex(where: { $0.lowerBound < word.upperBound }) ?? core
        right = max(right, core)
        var count = wordCount(text[pieces[left].lowerBound..<pieces[right].upperBound])
        guard count <= maxWords else { return tokenWindow(text, sentence: sentence, word: word) }
        /// Часть влезает до trimmedWords; пока кусок совсем короткий (меньше minWords) — до maxWords,
        /// иначе к «the book» не добавится длинная соседняя часть и пример останется из двух слов
        func fits(_ piece: Range<String.Index>) -> Bool {
            let total = count + wordCount(text[piece])
            return total <= trimmedWords || (count < minWords && total <= maxWords)
        }
        while true {
            let canLeft = left > 0 && fits(pieces[left - 1])
            let canRight = right + 1 < pieces.count && fits(pieces[right + 1])
            guard canLeft || canRight else { break }
            // Слово ближе к середине: добавляется та сторона, где сейчас меньше слов
            let before = wordCount(text[pieces[left].lowerBound..<word.lowerBound])
            let after = wordCount(text[word.upperBound..<pieces[right].upperBound])
            if canLeft && (!canRight || before <= after) {
                left -= 1
                count += wordCount(text[pieces[left]])
            } else {
                right += 1
                count += wordCount(text[pieces[right]])
            }
        }
        return pieces[left].lowerBound..<pieces[right].upperBound
    }

    /// Части предложения: граница после , ; : — – ) и перед (
    private static func clauses(in text: String, range: Range<String.Index>) -> [Range<String.Index>] {
        var result: [Range<String.Index>] = []
        var start = range.lowerBound
        var index = range.lowerBound
        while index < range.upperBound {
            let char = text[index]
            let next = text.index(after: index)
            if char == "(" && index > start {
                result.append(start..<index)
                start = index
            } else if ",;:—–)".contains(char) {
                result.append(start..<next)
                start = next
            }
            index = next
        }
        if start < range.upperBound { result.append(start..<range.upperBound) }
        return result.filter { hasWords(text[$0]) || $0.contains(range.lowerBound) }
    }

    /// Запасной путь: по fallbackSide слов с каждой стороны
    private static func tokenWindow(_ text: String, sentence: Range<String.Index>, word: Range<String.Index>) -> Range<String.Index> {
        var tokens: [Range<String.Index>] = []
        var tokenStart: String.Index?
        var index = sentence.lowerBound
        while index < sentence.upperBound {
            if text[index].isWhitespace {
                if let start = tokenStart { tokens.append(start..<index); tokenStart = nil }
            } else if tokenStart == nil {
                tokenStart = index
            }
            index = text.index(after: index)
        }
        if let start = tokenStart { tokens.append(start..<sentence.upperBound) }
        guard let first = tokens.firstIndex(where: { $0.upperBound > word.lowerBound }),
              let last = tokens.lastIndex(where: { $0.lowerBound < word.upperBound }) else { return sentence }
        let low = max(0, first - fallbackSide)
        let high = min(tokens.count - 1, max(last, first) + fallbackSide)
        return tokens[low].lowerBound..<tokens[high].upperBound
    }

    // MARK: - Сборка и чистка

    private static func compose(_ text: String, selection: Range<String.Index>, word: Range<String.Index>,
                                cutLeft: Bool, cutRight: Bool) -> String {
        var before = clean(String(text[selection.lowerBound..<word.lowerBound]))
        let core = clean(String(text[word])).trimmingCharacters(in: .whitespaces)
        var after = clean(String(text[word.upperBound..<selection.upperBound]))
        // Края: пробелы; на месте обрезки — ещё и знаки препинания, потом «…»
        let edge = CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",;:—–-"))
        before = String(before.drop { char in char.unicodeScalars.allSatisfy { (cutLeft ? edge : .whitespaces).contains($0) } })
        // Реплика в начале: «— Yes, …» → «Yes, …»
        if !cutLeft, let first = before.first, "—–".contains(first) {
            before = String(before.dropFirst().drop(while: \.isWhitespace))
        }
        if cutRight {
            while let last = after.last, last.unicodeScalars.allSatisfy({ edge.contains($0) }) { after.removeLast() }
        } else {
            while let last = after.last, last.isWhitespace { after.removeLast() }
        }
        var result = (cutLeft ? "…" : "") + before + "<b>" + core + "</b>" + after + (cutRight ? "…" : "")
        result = dropUnpaired(result)
        return result
    }

    /// Мягкие переносы и переводы строк убираются, пробелы — по одному
    static func clean(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\u{00AD}", with: "")
            .replacingOccurrences(of: "\u{200B}", with: "")
            .map { $0.isNewline || $0 == "\t" ? " " : $0 }
        var result = ""
        for char in flat where !(char == " " && result.last == " ") { result.append(char) }
        return result
    }

    /// Кавычки и скобки без пары (кусок вырезан из середины реплики) — убираются
    static func dropUnpaired(_ text: String) -> String {
        var chars = Array(text)
        var remove = Set<Int>()
        for (open, close) in [("“", "”"), ("(", ")"), ("«", "»")] as [(Character, Character)] {
            var stack: [Int] = []
            for (i, char) in chars.enumerated() {
                if char == open { stack.append(i) }
                else if char == close { if stack.isEmpty { remove.insert(i) } else { stack.removeLast() } }
            }
            remove.formUnion(stack)
        }
        // Прямые кавычки: нечётное число — лишняя та, что у края
        let straight = chars.indices.filter { chars[$0] == "\"" }
        if straight.count % 2 == 1, let lone = straight.first(where: { $0 <= 1 }) ?? straight.last { remove.insert(lone) }
        guard !remove.isEmpty else { return text }
        chars = chars.enumerated().filter { !remove.contains($0.offset) }.map(\.element)
        return clean(String(chars)).trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Подсчёт слов

    /// Слова — куски между пробелами, где есть буква или цифра («—» не слово)
    static func wordCount(_ text: Substring) -> Int {
        text.split(whereSeparator: \.isWhitespace).filter { $0.contains { $0.isLetter || $0.isNumber } }.count
    }

    private static func hasWords(_ text: Substring) -> Bool {
        text.contains { $0.isLetter || $0.isNumber }
    }
}
