import Foundation
import NaturalLanguage

/// Уровень английской книги (A1–C2) для читателя, который плохо знает язык. Без ИИ и без сети, считается на телефоне.
/// Основа — слова: сколько разных незнакомых слов встретит на каждые 1000 слов читатель каждого уровня (слова выше его
/// уровня по базе words.csv и слова не из базы). Уровень книги — самый низкий уровень читателя, которому их не больше
/// comfortable (около 20 на страницу — их можно нажать и узнать перевод). Повтор одного слова не считается: нажал раз — запомнил.
/// Доля знакомых слов (классические 95%) на наших книгах почти не различала букварь и «Гордость и предубеждение»:
/// в детских книгах много простых, но редких в базе слов (hen, pond, nest) — проверено на 8 книгах Gutenberg.
/// Грамматика — простыми правилами (длинные предложения, придаточные, сложные времена, старинный язык):
/// заметно сложная — полступени сверху («B1+»). Имена героев и мест не считаются
nonisolated struct BookDifficulty: Codable, Sendable, Equatable {
    enum Level: Int, Codable, Sendable, CaseIterable, Comparable {
        case a1, a2, b1, b2, c1

        var name: String { ["A1", "A2", "B1", "B2", "C1"][rawValue] }

        /// «B1 · средний» — для выбора своего уровня
        var title: String { name + " · " + [String(localized: "начинающий"), String(localized: "элементарный"), String(localized: "средний"), String(localized: "выше среднего"), String(localized: "продвинутый")][rawValue] }

        init?(name: String) {
            guard let found = Self.allCases.first(where: { $0.name == name.uppercased() }) else { return nil }
            self = found
        }

        static func < (lhs: Level, rhs: Level) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// Уровень по словам; nil — даже читателю C1 незнакомых слов многовато («C2»)
    let level: Level?
    /// Грамматика заметно сложнее обычной — полступени сверху
    let harderGrammar: Bool
    /// Разных незнакомых слов на 1000 слов текста для читателя уровня [A1, A2, B1, B2, C1]
    let newWords: [Double]
    /// Доля слов текста вне базы (не имена): редкие, старинные, диалект, 0…1
    let rare: Double
    /// Средняя длина предложения, слов
    let sentenceLength: Double
    /// Чем грамматика сложнее обычной — для пояснения (пусто — ничем)
    let grammarReasons: [String]
    /// Сколько слов посчитано (без имён)
    let words: Int
    /// Оценка примерная: много слов вне базы, уровень на границе или мало текста
    let isApproximate: Bool
    /// Слова выборки — для личной оценки по уровню и словарю человека (BookPersonalFit.swift)
    let profile: Profile

    /// Словарь выборки: слово (словарная форма) и его уровень по базе (0…4 — A1…C1, 5 — не из базы);
    /// текст — номера слов подряд, в порядке книги (имена не входят)
    struct Profile: Codable, Sendable, Equatable {
        let words: [String]
        let levels: [Int]
        let text: [Int]

        init(_ items: [(key: String, level: Int)]) {
            var index: [String: Int] = [:]
            var words: [String] = [], levels: [Int] = [], text: [Int] = []
            text.reserveCapacity(items.count)
            for item in items {
                if let found = index[item.key] {
                    // Разные формы одного слова — у словарной формы самый простой уровень
                    levels[found] = min(levels[found], item.level)
                    text.append(found)
                } else {
                    index[item.key] = words.count
                    text.append(words.count)
                    words.append(item.key)
                    levels.append(item.level)
                }
            }
            self.words = words
            self.levels = levels
            self.text = text
        }
    }

    /// «B1», «B1+», «C2»
    var label: String {
        guard let level else { return "C2" }
        return level.name + (harderGrammar ? "+" : "")
    }

    /// Сколько разных незнакомых слов на 1000 слов ещё удобно (около 20 на страницу): подобрано на книгах Gutenberg —
    /// букварь McGuffey выходит A2, «Алиса» B1, «Шерлок Холмс» B2, «Рождественская песнь» C1
    static let comfortable = 70.0
    /// Слов на странице книги — для пояснения «новых слов на страницу»
    static let wordsPerPage = 300.0
    /// Сколько слов книги берём: хватает для оценки и считается быстро даже на толстой книге
    static let sampleLimit = 20_000
    /// Меньше — оценка ненадёжна, лучше не показывать
    static let minimumWords = 300
    /// Меньше — оценка примерная: короткий текст
    static let shortText = 3000
    /// Больше — оценка примерная: много слов не из базы (старинные, диалект)
    static let manyRare = 0.07

    /// Почему оценка примерная — для пояснения; nil — оценка обычная
    var approximateReason: String? {
        guard isApproximate else { return nil }
        if words < Self.shortText { return String(localized: "текст короткий") }
        if rare >= Self.manyRare { return String(localized: "много слов не из нашей базы: старинные, диалект, редкие") }
        return String(localized: "книга на границе двух уровней")
    }

    /// Новых слов на страницу для читателя уровня (≈ 300 слов на странице)
    func newWordsPerPage(for reader: Level) -> Int {
        Int((newWords[reader.rawValue] * Self.wordsPerPage / 1000).rounded())
    }

    // MARK: - Подсчёт

    /// Уровень книги; nil — текста слишком мало. lemmatize = false — без теггера iOS (только запасные правила форм)
    static func analyze(_ chapters: [BookChapter], lexicon: Lexicon, lemmatize: Bool = true) -> BookDifficulty? {
        analyze(paragraphs: sample(chapters), lexicon: lexicon, lemmatize: lemmatize)
    }

    static func analyze(paragraphs: [String], lexicon: Lexicon, lemmatize: Bool = true) -> BookDifficulty? {
        guard let wordRegex = try? NSRegularExpression(pattern: "[A-Za-z]+(?:['’][A-Za-z]+)*") else { return nil }

        struct Token {
            let lower: String
            let lemma: String?
        }
        var tokens: [Token] = []
        var lowercaseSeen: Set<String> = []
        var sentenceLengths: [Int] = []
        var archaic = 0
        var clauses = 0
        var complexForms = 0

        for paragraph in paragraphs {
            let ns = paragraph as NSString
            let lemmas = lemmatize ? BookWordStatusSnapshot.lemmas(in: paragraph) : [:]
            var previous = ""
            for match in wordRegex.matches(in: paragraph, range: NSRange(location: 0, length: ns.length)) {
                let raw = ns.substring(with: match.range).replacingOccurrences(of: "’", with: "'")
                let lower = raw.lowercased()
                if raw.first?.isLowercase == true { lowercaseSeen.insert(lower) }
                tokens.append(Token(lower: lower, lemma: lemmas[match.range.location]))
                if archaicWords.contains(lower) || (raw.first?.isLowercase == true && isArchaicVerb(lower, lexicon: lexicon)) { archaic += 1 }
                if clauseWords.contains(lower) { clauses += 1 }
                if complexPairs.contains(previous + " " + lower) { complexForms += 1 }
                previous = lower
            }
            // 'tis, 'twas — апостроф в начале слова в слово не попадает
            archaic += shortArchaic?.numberOfMatches(in: paragraph, range: NSRange(location: 0, length: ns.length)) ?? 0
            sentenceLengths += sentences(in: paragraph)
        }

        // Уровень каждого слова: 0…4 — A1…C1, 5 — не из базы. Ключ — словарная форма: walked и walks — одно слово
        var items: [(key: String, level: Int)] = []
        var rareCount = 0
        for token in tokens {
            // Одиночные буквы, кроме a и I, — обрывки («s» от сокращений, инициалы)
            if token.lower.count == 1, token.lower != "a", token.lower != "i" { continue }
            let isWord = lowercaseSeen.contains(token.lower)
            // Ни разу не встретилось со строчной буквы — имя, место, римская цифра: считаем, только если такое слово
            // есть в базе как есть («King», «Queen»), но не по окончаниям (Peter → pet, James → jam)
            if let level = isWord ? lexicon.level(of: token.lower, lemma: token.lemma) : lexicon.exactLevel(of: token.lower) {
                items.append((token.lemma ?? token.lower, level.rawValue))
            } else if isWord {
                items.append((token.lemma ?? token.lower, Level.allCases.count))
                rareCount += 1
            }
        }
        let total = items.count
        guard total >= minimumWords else { return nil }

        let profile = Profile(items)
        let newWords = Level.allCases.map { reader in
            distinctPer1000(profile.text) { profile.levels[$0] > reader.rawValue }
        }
        let level = Level.allCases.first { newWords[$0.rawValue] <= comfortable }
        let rare = Double(rareCount) / Double(total)

        // Грамматика: доли на 1000 слов, чтобы толстая и тонкая книги сравнивались одинаково
        let perThousand = { (count: Int) in Double(count) * 1000 / Double(total) }
        let averageSentence = sentenceLengths.isEmpty ? 0 : Double(sentenceLengths.reduce(0, +)) / Double(sentenceLengths.count)
        let longShare = sentenceLengths.isEmpty ? 0 : Double(sentenceLengths.count(where: { $0 >= 30 })) / Double(sentenceLengths.count)
        var reasons: [String] = []
        var points = 0
        if averageSentence >= Grammar.longAverage || longShare >= Grammar.longShare {
            points += averageSentence >= Grammar.veryLongAverage ? 2 : 1
            reasons.append(String(localized: "длинные предложения: в среднем \(Int(averageSentence.rounded())) слов"))
        }
        if perThousand(clauses) >= Grammar.clauses {
            points += 1
            reasons.append(String(localized: "много связок сложных предложений (which, although, whom…)"))
        }
        if perThousand(complexForms) >= Grammar.complexForms {
            points += 1
            reasons.append(String(localized: "сложные времена (had been, would have…)"))
        }
        if perThousand(archaic) >= Grammar.archaic {
            points += 2
            reasons.append(String(localized: "старинный язык (thou, hath, 'tis…)"))
        }
        let harderGrammar = points >= 2

        // Примерно: текста мало, много слов не из базы или книга на границе уровней (±5 слов на 1000)
        let index = level?.rawValue ?? Level.allCases.count
        let nearLower = index > 0 && newWords[index - 1] <= comfortable + 5
        let nearUpper = index < Level.allCases.count && newWords[index] >= comfortable - 5
        let isApproximate = total < shortText || rare >= manyRare || nearLower || nearUpper

        return BookDifficulty(level: level, harderGrammar: harderGrammar && level != nil, newWords: newWords, rare: rare,
                              sentenceLength: averageSentence, grammarReasons: harderGrammar ? reasons : [],
                              words: total, isApproximate: isApproximate, profile: profile)
    }

    /// Разных новых слов на 1000 слов текста: среднее по кускам текста в 1000 слов (так короткая и толстая книги
    /// сравниваются одинаково); текст короче 1000 слов — пересчёт на 1000. isNew — по номеру слова из Profile.words
    static func distinctPer1000(_ text: [Int], isNew: (Int) -> Bool) -> Double {
        guard !text.isEmpty else { return 0 }
        let window = 1000
        let chunks = text.count < window ? [text[...]] : stride(from: 0, through: text.count - window, by: window).map { text[$0..<$0 + window] }
        let scale = Double(window) / Double(min(text.count, window))
        let sum = chunks.reduce(0) { sum, chunk in sum + Set(chunk.filter(isNew)).count }
        return Double(sum) / Double(chunks.count) * scale
    }

    /// Пороги грамматики (подобраны на книгах Gutenberg)
    enum Grammar {
        static let longAverage = 20.0
        static let veryLongAverage = 28.0
        static let longShare = 0.2
        static let clauses = 9.0
        static let complexForms = 3.0
        static let archaic = 1.5
    }

    /// Выборка: книга целиком, если она короче sampleLimit, иначе 5 кусков подряд идущих абзацев из разных мест
    /// (с 5%, 25%, 45%, 65%, 85% книги). Заголовки без строчных букв («CHAPTER IV») и подписи «[Illustration: …]» не берём
    static func sample(_ chapters: [BookChapter], limit: Int = sampleLimit) -> [String] {
        let paragraphs = chapters.flatMap(\.paragraphs).filter { paragraph in
            paragraph.contains(where: \.isLowercase) && !(paragraph.hasPrefix("[") && paragraph.hasSuffix("]"))
        }
        let lengths = paragraphs.map { $0.split(whereSeparator: \.isWhitespace).count }
        guard lengths.reduce(0, +) > limit else { return paragraphs }
        let piece = limit / 5
        var result: [String] = []
        var end = 0
        for fraction in [0.05, 0.25, 0.45, 0.65, 0.85] {
            var index = max(Int(Double(paragraphs.count) * fraction), end)
            var taken = 0
            while index < paragraphs.count, taken < piece {
                result.append(paragraphs[index])
                taken += lengths[index]
                index += 1
            }
            end = index
        }
        return result
    }

    /// Длины предложений абзаца в словах. «Mr.», «Mrs.», «Dr.» и инициалы предложение не делят
    static func sentences(in paragraph: String) -> [Int] {
        let ns = paragraph as NSString
        let cleaned = abbreviation?.stringByReplacingMatches(in: paragraph, range: NSRange(location: 0, length: ns.length), withTemplate: "$1") ?? paragraph
        return cleaned.split(whereSeparator: { ".!?".contains($0) })
            .map { $0.split(whereSeparator: \.isWhitespace).count(where: { $0.contains(where: \.isLetter) }) }
            .filter { $0 > 0 }
    }

    private static let abbreviation = try? NSRegularExpression(pattern: "\\b(Mr|Mrs|Ms|Dr|St|Mt|Jr|Sr|[A-Z])\\.")
    private static let shortArchaic = try? NSRegularExpression(pattern: "(?i)(?<![A-Za-z])['’]t(?:is|was|were)\\b")

    // MARK: - Слова для грамматики

    private static let clauseWords: Set<String> = [
        "which", "whom", "whose", "whereas", "although", "though", "unless", "whereby", "wherein", "whilst", "whereupon",
        "notwithstanding", "albeit", "lest", "inasmuch", "hence", "thus", "moreover", "nevertheless", "furthermore", "therefore",
    ]

    private static let complexPairs: Set<String> = [
        "had been", "would have", "could have", "should have", "might have", "must have", "will have", "having been", "had had",
    ]

    private static let archaicWords: Set<String> = [
        "thou", "thee", "thy", "thine", "hath", "doth", "dost", "hast", "shalt", "ye", "ere", "nay", "whence", "thither",
        "hither", "wherefore", "methinks", "oft", "art'st", "canst", "wouldst", "couldst", "shouldst", "wert", "durst",
    ]

    /// «goeth», «maketh» — старинное окончание глагола; обычные слова на -eth («teeth») есть в базе, имена («Elizabeth») — с большой буквы
    private static func isArchaicVerb(_ word: String, lexicon: Lexicon) -> Bool {
        word.count >= 6 && word.hasSuffix("eth") && !lexicon.contains(word)
    }
}

// MARK: - База слов

nonisolated extension BookDifficulty {
    /// Слово → уровень из words.csv. У слова несколько строк (значений) — берём самый простой уровень;
    /// выражения из нескольких слов пропускаем: текст считается по одиночным словам
    nonisolated struct Lexicon: Sendable {
        private let levels: [String: Level]

        /// Основная база приложения — загружается один раз, при первом обращении
        static let bundled: Lexicon? = Bundle.main.url(forResource: "words", withExtension: "csv")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            .map { Lexicon(csv: $0) }

        init(levels: [String: Level]) {
            self.levels = levels
        }

        /// Столбцы ищутся по заголовку (Word, Level), поэтому порядок столбцов не важен
        init(csv: String) {
            var lines = csv.split(whereSeparator: \.isNewline).makeIterator()
            let header = lines.next().map { Self.fields(String($0)) } ?? []
            let wordColumn = header.firstIndex(of: "Word") ?? 0
            let levelColumn = header.firstIndex(of: "Level") ?? 5
            var levels: [String: Level] = [:]
            while let line = lines.next() {
                let fields = Self.fields(String(line))
                guard fields.count > max(wordColumn, levelColumn) else { continue }
                let word = fields[wordColumn].trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "’", with: "'")
                guard !word.isEmpty, !word.contains(" "), let level = Level(name: fields[levelColumn].trimmingCharacters(in: .whitespaces)) else { continue }
                levels[word] = min(levels[word] ?? level, level)
            }
            self.levels = levels
        }

        var count: Int { levels.count }

        func contains(_ word: String) -> Bool { levels[word] != nil }

        /// Уровень слова, только если оно есть в базе как есть
        func exactLevel(of word: String) -> Level? { levels[word] }

        /// Уровень слова из текста (строчными): само слово, сокращение («it's» → it), словарная форма от теггера,
        /// неправильные глаголы (went → go) и запасные правила окончаний (walked → walk).
        /// Форма совпала с другим словом базы (found — «основать» B2, но и find A1; saw — «пила», но и see) —
        /// берём более простой уровень: читатель узнает слово по знакомому значению
        func level(of word: String, lemma: String?) -> Level? {
            let forms = [levels[word], lemma.flatMap { levels[$0] }, Self.irregular[word].flatMap { levels[$0] }].compactMap { $0 }
            if let simplest = forms.min() { return simplest }
            if let apostrophe = word.firstIndex(of: "'") {
                let tail = word[word.index(after: apostrophe)...]
                // 's, 're, 'll, 've, 'd, 'm — короткая форма глагола или притяжательное: уровень у основы
                let head = String(word[..<apostrophe])
                if ["s", "re", "ll", "ve", "d", "m"].contains(String(tail)) { return level(of: head, lemma: nil) }
                // n't, которого нет в базе отдельной строкой (needn't, daren't): уровень у глагола
                if tail == "t", head.hasSuffix("n"), head.count > 1 {
                    let verb = String(head.dropLast())
                    return level(of: ["wo": "will", "ca": "can", "sha": "shall", "ai": "be"][verb] ?? verb, lemma: nil)
                }
                return nil
            }
            for base in BookWordStatusSnapshot.baseCandidates(of: word) {
                if let found = levels[base] { return found }
            }
            return nil
        }

        /// Поля строки CSV: запятые внутри кавычек не делят поле, "" — кавычка
        static func fields(_ line: String) -> [String] {
            var result: [String] = []
            var current = ""
            var quoted = false
            var characters = line.makeIterator()
            while let character = characters.next() {
                if character == "\"" {
                    if quoted, let next = characters.next() {
                        if next == "\"" { current.append("\"") } else {
                            quoted = false
                            if next == "," { result.append(current); current = "" } else { current.append(next) }
                        }
                    } else { quoted.toggle() }
                } else if character == ",", !quoted {
                    result.append(current)
                    current = ""
                } else {
                    current.append(character)
                }
            }
            result.append(current)
            return result
        }

        /// Частые неправильные формы: теггер iOS их знает, а запасные правила окончаний — нет
        static let irregular: [String: String] = [
            "had": "have", "has": "have", "did": "do", "does": "do", "done": "do", "went": "go", "gone": "go", "goes": "go",
            "said": "say", "says": "say", "made": "make", "got": "get", "gotten": "get", "came": "come", "saw": "see", "seen": "see",
            "knew": "know", "known": "know", "thought": "think", "took": "take", "taken": "take", "told": "tell", "found": "find",
            "gave": "give", "given": "give", "felt": "feel", "left": "leave", "kept": "keep", "began": "begin", "begun": "begin",
            "brought": "bring", "bought": "buy", "built": "build", "caught": "catch", "chose": "choose", "chosen": "choose",
            "drew": "draw", "drawn": "draw", "drank": "drink", "drunk": "drink", "drove": "drive", "driven": "drive",
            "ate": "eat", "eaten": "eat", "fell": "fall", "fallen": "fall", "fought": "fight", "flew": "fly", "flown": "fly",
            "forgot": "forget", "forgotten": "forget", "froze": "freeze", "frozen": "freeze", "grew": "grow", "grown": "grow",
            "heard": "hear", "held": "hold", "hid": "hide", "hidden": "hide", "hung": "hang", "laid": "lay", "lain": "lie",
            "lay": "lie", "led": "lead", "lent": "lend", "lost": "lose", "meant": "mean", "met": "meet", "paid": "pay",
            "ran": "run", "rang": "ring", "rode": "ride", "ridden": "ride", "rose": "rise", "risen": "rise", "sang": "sing",
            "sung": "sing", "sank": "sink", "sat": "sit", "sent": "send", "shook": "shake", "shaken": "shake", "shone": "shine",
            "shot": "shoot", "slept": "sleep", "spoke": "speak", "spoken": "speak", "spent": "spend", "stood": "stand",
            "stole": "steal", "stolen": "steal", "struck": "strike", "swam": "swim", "taught": "teach", "tore": "tear",
            "torn": "tear", "threw": "throw", "thrown": "throw", "understood": "understand", "woke": "wake", "woken": "wake",
            "wore": "wear", "worn": "wear", "won": "win", "wrote": "write", "written": "write", "sought": "seek", "sold": "sell",
            "fed": "feed", "fled": "flee", "bent": "bend", "bit": "bite", "bitten": "bite", "blew": "blow", "blown": "blow",
            "broke": "break", "broken": "break", "bound": "bind", "dealt": "deal", "dug": "dig", "dreamt": "dream",
            "knelt": "kneel", "leapt": "leap", "lit": "light", "slid": "slide", "spun": "spin", "stuck": "stick", "swept": "sweep",
            "swung": "swing", "wept": "weep", "wound": "wind", "men": "man", "women": "woman", "children": "child", "feet": "foot",
            "teeth": "tooth", "mice": "mouse", "geese": "goose", "lives": "life", "wives": "wife", "knives": "knife",
            "leaves": "leaf", "halves": "half", "selves": "self", "shelves": "shelf", "wolves": "wolf", "better": "good",
            "best": "good", "worse": "bad", "worst": "bad", "further": "far", "farther": "far", "elder": "old", "eldest": "old",
            "an": "a", "am": "be", "are": "be", "is": "be", "was": "be", "were": "be", "been": "be", "being": "be",
        ]
    }
}

// MARK: - Хранение результата

nonisolated extension BookDifficulty {
    /// Номер способа подсчёта: поменяли подсчёт — старые результаты не берём
    static let version = 2

    /// Файл с результатом: книга + размер текста (текст поменялся — считаем заново) + версия подсчёта
    static func cacheKey(book: UUID, textSize: Int) -> String {
        "\(book.uuidString)-\(textSize)-v\(version)"
    }

    static var cacheFolder: URL {
        URL.cachesDirectory.appending(path: "BookDifficulty", directoryHint: .isDirectory)
    }

    static func cached(_ key: String, in folder: URL = cacheFolder) -> BookDifficulty? {
        guard let data = try? Data(contentsOf: folder.appending(path: key + ".json")) else { return nil }
        return try? JSONDecoder().decode(BookDifficulty.self, from: data)
    }

    /// Сохранить и убрать прежние результаты этой книги (другой текст или старая версия подсчёта)
    static func store(_ value: BookDifficulty, key: String, in folder: URL = cacheFolder) {
        let manager = FileManager.default
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let book = String(key.prefix(36))
        for old in (try? manager.contentsOfDirectory(atPath: folder.path())) ?? [] where old.hasPrefix(book) && old != key + ".json" {
            try? manager.removeItem(at: folder.appending(path: old))
        }
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: folder.appending(path: key + ".json"), options: .atomic)
    }
}
