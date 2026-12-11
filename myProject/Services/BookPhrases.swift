import Foundation

/// Выражения основной базы (words.csv): give up, look after, by the way, ice cream. Нажатие на слово в книге
/// показывает выражение, в которое слово входит («gave» в «gave it up» → give up — сдаваться), а потом само слово.
/// Вид выражения (фразовый глагол, устойчивое выражение) тоже берётся из базы: модель Apple на проверке путала виды,
/// ей доверяем только пояснение смысла в предложении
nonisolated enum BookPhrases {
    /// Выражения базы, разобранные на слова; готовится один раз, вне главного потока (читалка прогревает при открытии)
    static let bundled = TextWordExtractor.PhraseIndex(
        Bundle.main.url(forResource: "words", withExtension: "csv")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            .map(patterns(csv:)) ?? [])

    /// Строки CSV, где в столбце Word несколько слов: по одному выражению на написание, фразовый глагол — в приоритете
    /// (как при скане текста). Столбцы ищутся по заголовку (Word, PoS)
    static func patterns(csv: String) -> [PhrasePattern] {
        var lines = csv.split(whereSeparator: \.isNewline).makeIterator()
        let header = lines.next().map { BookDifficulty.Lexicon.fields(String($0)) } ?? []
        let wordColumn = header.firstIndex(of: "Word") ?? 0
        let posColumn = header.firstIndex(of: "PoS") ?? 1
        var byText: [String: PhrasePattern] = [:]
        var order: [String] = []
        while let line = lines.next() {
            let fields = BookDifficulty.Lexicon.fields(String(line))
            guard fields.count > max(wordColumn, posColumn) else { continue }
            let text = fields[wordColumn].trimmingCharacters(in: .whitespaces)
            guard text.contains(" ") else { continue }
            let key = text.lowercased()
            let partOfSpeech = fields[posColumn].trimmingCharacters(in: .whitespaces)
            if byText[key] == nil { order.append(key) }
            if byText[key] == nil || partOfSpeech == "phr. v." {
                byText[key] = PhrasePattern(text: text, partOfSpeech: partOfSpeech)
            }
        }
        return order.compactMap { byText[$0] }
    }

    /// Вид выражения по части речи из базы
    static func kind(of partOfSpeech: String) -> String {
        switch partOfSpeech {
        case "phr. v.": "фразовый глагол"
        case "phr.": "устойчивое выражение"
        case "n.": "составное слово"
        case "prep.": "составной предлог"
        case "modal v.": "модальный глагол"
        default: "выражение"
        }
    }
}
