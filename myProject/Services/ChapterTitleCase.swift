import Foundation

/// Названия глав из одних заглавных букв — обычным письмом: «PETER BREAKS THROUGH» → «Peter Breaks Through».
/// Меняется только показ: текст книги и сохранённое название остаются как в файле.
/// По-английски с большой буквы каждое слово, кроме коротких служебных; по-русски — начало фразы и имена
nonisolated enum ChapterTitleCase {
    /// names — какие слова названий — имена, строчными («чичикова», `names(in:paragraphs:)`). nil — имена неизвестны:
    /// русское название остаётся заглавными, иначе из «ПРИЕЗД ЧИЧИКОВА» вышло бы «Приезд чичикова»
    static func readable(_ title: String, names: Set<String>? = nil) -> String {
        guard isAllCaps(title) else { return title }
        let isRussian = hasCyrillic(title)
        if isRussian, names == nil { return title }
        let tokens = tokens(of: title)
        let lastWord = tokens.lastIndex { $0.isWord }
        var result = "", startsPhrase = true
        for (index, token) in tokens.enumerated() {
            guard token.isWord else {
                if endsPhrase(token.text, after: index > 0 ? tokens[index - 1].text : "") { startsPhrase = true }
                result += token.text
                continue
            }
            let isEdge = startsPhrase || index == lastWord
            // «2ND», «19TH» — хвост числа
            let followsDigit = index > 0 && tokens[index - 1].text.last?.isNumber == true
            result += followsDigit ? token.text.lowercased()
                : isRussian ? russian(token.text, startsPhrase: startsPhrase, names: names ?? [])
                : english(token.text, isEdge: isEdge)
            startsPhrase = false
        }
        return result
    }

    /// Русское название из заглавных букв: чтобы написать его обычно, нужны имена из текста книги
    static func needsNames(_ title: String) -> Bool { isAllCaps(title) && hasCyrillic(title) }

    /// Какие слова русских названий из заглавных букв — имена: в тексте книги они хотя бы дважды стоят с большой буквы и ни разу
    /// с маленькой — в той же форме или в другом падеже («ПИСЬМО ИЗ ПЕТЕРБУРГА», а в тексте «Петербург»). nil — таких названий нет.
    /// Проходит весь текст, на толстой книге до секунды — зовите в фоне
    static func names(in titles: [String], paragraphs: some Sequence<String>) -> Set<String>? {
        let words = Set(titles.filter(needsNames).flatMap { tokens(of: $0).filter(\.isWord).map { $0.text.lowercased() } })
        guard !words.isEmpty else { return nil }
        // Основа не короче трёх букв: слова с другим началом можно не разбирать
        let starts = Set(words.map { $0.prefix(3) })
        var forms = Seen(), stems = Seen()
        for paragraph in paragraphs {
            for word in paragraph.split(whereSeparator: { !$0.isLetter }) where word.count >= 2 {
                let key = word.lowercased()
                guard starts.contains(key.prefix(3)) else { continue }
                let isLowercase = word.first?.isLowercase == true
                if !isLowercase, word.allSatisfy(\.isUppercase) { continue }
                forms.add(key, isLowercase: isLowercase)
                stems.add(stem(key), isLowercase: isLowercase)
            }
        }
        return words.filter { forms.isName($0) || stems.isName(stem($0)) }
    }

    /// Как слово встречалось в тексте: сколько раз с большой буквы и было ли с маленькой
    private struct Seen {
        private var capitalized: [String: Int] = [:]
        private var lowercase: Set<String> = []

        mutating func add(_ word: String, isLowercase: Bool) {
            if isLowercase { lowercase.insert(word) } else { capitalized[word, default: 0] += 1 }
        }

        func isName(_ word: String) -> Bool { capitalized[word, default: 0] >= 2 && !lowercase.contains(word) }
    }

    /// Падежные окончания имён, длинные раньше коротких. «ов» и «ев» здесь нет: это часть фамилии («Чичиков», «Чичикова»)
    private static let endings = ["ього", "ьему", "ого", "его", "ому", "ему", "ыми", "ими", "ием", "иями", "ами", "ями",
                                  "ый", "ий", "ой", "ей", "ая", "яя", "ую", "юю", "ою", "ею", "ым", "им", "ом", "ем", "ия", "ию", "ии", "ие",
                                  "ам", "ям", "ах", "ях", "ью", "а", "я", "ы", "и", "у", "ю", "е", "о", "ь", "й"]

    /// Слово без окончания: «петербурга» и «петербург» → «петербург», «вронского» → «вронск». Короче трёх букв не режем
    private static func stem(_ word: String) -> String {
        let word = word.replacingOccurrences(of: "ё", with: "е")
        for ending in endings where word.hasSuffix(ending) && word.count - ending.count >= 3 {
            return String(word.dropLast(ending.count))
        }
        return word
    }

    /// Все буквы заглавные; одна буква («I.») — не название
    private static func isAllCaps(_ title: String) -> Bool {
        var letters = 0
        for character in title where character.isLetter {
            guard character.isUppercase else { return false }
            letters += 1
        }
        return letters > 1
    }

    private static func hasCyrillic(_ title: String) -> Bool {
        title.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
    }

    // MARK: - Слова

    private struct Token {
        var text: String
        let isWord: Bool
    }

    /// Слова (апостроф внутри слова — его часть: «DON’T») и всё, что между ними
    private static func tokens(of title: String) -> [Token] {
        let characters = Array(title)
        var result: [Token] = []
        for (index, character) in characters.enumerated() {
            let isInnerApostrophe = (character == "'" || character == "’") && index > 0 && index + 1 < characters.count
                && characters[index - 1].isLetter && characters[index + 1].isLetter
            let isWord = character.isLetter || isInnerApostrophe
            if let last = result.indices.last, result[last].isWord == isWord {
                result[last].text.append(character)
            } else {
                result.append(Token(text: String(character), isWord: isWord))
            }
        }
        return result
    }

    /// После «Mr.» фраза не кончилась: «MR. AND MRS. DARLING» → «Mr. and Mrs. Darling»
    private static let abbreviations: Set<String> = ["mr", "mrs", "ms", "dr", "st", "messrs", "prof", "capt", "col", "gen", "rev", "sr", "jr", "vs", "no", "vol"]

    private static func endsPhrase(_ separator: String, after word: String) -> Bool {
        if separator.hasPrefix("."), !separator.hasPrefix(".."), abbreviations.contains(word.lowercased()) { return false }
        return separator.contains { ".!?…:;—–".contains($0) }
    }

    /// Служебные слова — с маленькой, если не в начале и не в конце
    private static let small: Set<String> = ["a", "an", "the", "and", "but", "or", "nor", "for", "as", "at", "by", "from",
                                             "in", "into", "of", "on", "to", "upon", "with"]

    private static func english(_ word: String, isEdge: Bool) -> String {
        if isRomanNumeral(word) { return word }
        let lower = word.lowercased()
        if !isEdge, small.contains(lower) { return lower }
        var result = capitalized(lower)
        // «O’BRIEN», «D’ARTAGNAN» — и после апострофа с большой; «McDONALD» — после «Mc»
        for prefix in ["O'", "O’", "D'", "D’", "L'", "L’", "Mc"] where result.hasPrefix(prefix) && result.count >= prefix.count + 3 {
            result = prefix + capitalized(String(result.dropFirst(prefix.count)))
            break
        }
        return result
    }

    private static func russian(_ word: String, startsPhrase: Bool, names: Set<String>) -> String {
        if isRomanNumeral(word) { return word }
        let lower = word.lowercased()
        return startsPhrase || names.contains(lower) ? capitalized(lower) : lower
    }

    private static func capitalized(_ word: String) -> String {
        word.prefix(1).uppercased() + word.dropFirst()
    }

    /// Римский номер до 399: «HENRY VIII» остаётся как есть. Слова с M и D («MIX», «DID») номерами не считаем
    static func isRomanNumeral(_ word: String) -> Bool {
        word.range(of: "^(?=[IVXLC])C{0,3}(?:XC|XL|L?X{0,3})(?:IX|IV|V?I{0,3})$", options: .regularExpression) != nil
    }
}
