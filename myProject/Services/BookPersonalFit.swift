import Foundation

/// Насколько книга по силам именно вам: по вашему уровню («Мой уровень» в Настройках) и словарю.
/// Знакомые слова — слова базы до вашего уровня и выученные слова словаря; «учу» — отдельно, как полузнакомые.
/// Считается по выборке, сохранённой в уровне книги (BookDifficulty.profile), — за миллисекунды, поэтому
/// пересчитывается сразу, когда вы меняете уровень или учите слова
nonisolated struct BookPersonalFit: Sendable, Equatable {
    enum Verdict: Int, Sendable, CaseIterable {
        case easy, comfortable, effort, challenge

        /// Сколько разных новых слов на 1000 ещё подходит под оценку (у «вызова» — без предела)
        static let limits = [25.0, 50.0, BookDifficulty.comfortable]

        init(newWords: Double) {
            self = Self.allCases.first { $0.rawValue < Self.limits.count && newWords <= Self.limits[$0.rawValue] } ?? .challenge
        }

        var title: String {
            switch self {
            case .easy: String(localized: "Легко")
            case .comfortable: String(localized: "По силам")
            case .effort: String(localized: "С небольшим усилием")
            case .challenge: String(localized: "Вызов")
            }
        }

        /// Пояснение — мягко, без «слишком сложно»
        var detail: String {
            switch self {
            case .easy: String(localized: "Почти все слова знакомы — можно просто читать.")
            case .comfortable: String(localized: "Новые слова встречаются, но не мешают: их можно нажать и сразу увидеть перевод.")
            case .effort: String(localized: "Новых слов заметно больше — удобно читать с переводом по нажатию.")
            case .challenge: String(localized: "Много новых слов — хорошая тренировка. Каждое выученное слово делает книгу легче.")
            }
        }
    }

    /// Доля слов текста, которые вы знаете, 0…1
    let known: Double
    /// Доля слов текста, которые вы учите (в словаре, ещё не выучены), 0…1
    let learning: Double
    /// Разных новых для вас слов на 1000 слов текста
    let newWords: Double

    var verdict: Verdict { Verdict(newWords: newWords) }

    /// Новых слов на страницу (≈ 300 слов на странице)
    var newWordsPerPage: Int { Int((newWords * BookDifficulty.wordsPerPage / 1000).rounded()) }

    /// Ключ настройки «Мой уровень»: "A1"…"C1", пусто — «Не знаю»
    static let levelKey = "reader_level"
}

nonisolated extension BookDifficulty {
    /// Личная оценка; nil — уровень не выбран (без него у новичка почти всё вышло бы незнакомым)
    func personalFit(level: Level?, dictionary: BookWordStatusSnapshot) -> BookPersonalFit? {
        guard let level, !profile.text.isEmpty else { return nil }
        // Состояние каждого слова книги: 0 — знакомо, 1 — учу, 2 — новое
        let states = profile.words.indices.map { index -> Int in
            let status = dictionary.status(surface: profile.words[index], lemma: nil)
            if status == .learned || profile.levels[index] <= level.rawValue { return 0 }
            return status == .learning ? 1 : 2
        }
        var counts = [0, 0, 0]
        for index in profile.text { counts[states[index]] += 1 }
        let total = Double(profile.text.count)
        return BookPersonalFit(
            known: Double(counts[0]) / total,
            learning: Double(counts[1]) / total,
            newWords: Self.distinctPer1000(profile.text) { states[$0] == 2 }
        )
    }
}
