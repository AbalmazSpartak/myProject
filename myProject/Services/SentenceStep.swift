import Foundation

/// Шаг по предложениям в чтении вслух. Место — абзац главы и символ в нём (UTF-16).
/// starts(абзац) — где в абзаце начинается каждое предложение, как его делит голос
/// (пусто — абзац без слов: «* * *», номер страницы; такие пропускаются)
enum SentenceStep {
    /// ◀ дольше стольких секунд от начала предложения — оно же сначала, как в музыкальном плеере
    static let restartAfter: TimeInterval = 2

    /// Начало предложения: абзац; start — первый произносимый символ (по нему находится уже готовый звук);
    /// offset — откуда начинать голос: у первого предложения абзаца — с начала абзаца (тире и вдох перед репликой на месте)
    struct Target: Equatable {
        let paragraph: Int
        let start: Int
        let offset: Int
    }

    /// Номер предложения, где стоит символ: последнее, что начинается не позже него; до первого — первое
    static func index(in starts: [Int], at location: Int) -> Int? {
        guard !starts.isEmpty else { return nil }
        return starts.lastIndex { $0 <= location } ?? 0
    }

    /// Начало предложения, где сейчас чтение; nil — в абзаце нет слов
    static func current(paragraph: Int, location: Int, starts: (Int) -> [Int]) -> Target? {
        let list = starts(paragraph)
        guard let index = index(in: list, at: location) else { return nil }
        return target(paragraph, list, index)
    }

    /// Символы предложения, где стоит место, — как его видит глаз: кавычка перед первым словом — его часть, пробел после точки — нет.
    /// Первое — с начала абзаца, вместе с тире реплики. nil — в абзаце нет слов
    static func range(starts: [Int], at location: Int, in text: String) -> NSRange? {
        let text = text as NSString, starts = visible(starts, in: text)
        guard let index = index(in: starts, at: location) else { return nil }
        let start = index == 0 ? 0 : starts[index]
        var end = index + 1 < starts.count ? starts[index + 1] : text.length
        while end > start, isSpace(text.character(at: end - 1)) { end -= 1 }
        return NSRange(location: start, length: end - start)
    }

    /// Предложение под пальцем: нажали и на его кавычку — это оно, а не предыдущее
    static func tapped(paragraph: Int, location: Int, starts: [Int], in text: String) -> Target? {
        index(in: visible(starts, in: text as NSString), at: location).map { target(paragraph, starts, $0) }
    }

    /// Голос кавычек и скобок не произносит, поэтому starts — первые буквы; для глаза предложение начинается со знака перед ними
    private static func visible(_ starts: [Int], in text: NSString) -> [Int] {
        starts.map { start in
            var start = min(start, text.length)
            while start > 0, "“”„«»\"‘’'([".utf16.contains(text.character(at: start - 1)) { start -= 1 }
            return start
        }
    }

    private static func isSpace(_ unit: unichar) -> Bool {
        Unicode.Scalar(unit).map(CharacterSet.whitespacesAndNewlines.contains) ?? false
    }

    /// Следующее предложение; nil — дальше в главе нет ни одного
    static func next(paragraph: Int, location: Int, paragraphCount: Int, starts: (Int) -> [Int]) -> Target? {
        let list = starts(paragraph)
        if let index = index(in: list, at: location), index + 1 < list.count {
            return target(paragraph, list, index + 1)
        }
        var later = paragraph + 1
        while later < paragraphCount {
            let list = starts(later)
            if !list.isEmpty { return target(later, list, 0) }
            later += 1
        }
        return nil
    }

    /// Предыдущее предложение; в первом предложении главы — его же начало
    static func previous(paragraph: Int, location: Int, starts: (Int) -> [Int]) -> Target? {
        let list = starts(paragraph)
        if let index = index(in: list, at: location), index > 0 {
            return target(paragraph, list, index - 1)
        }
        var earlier = paragraph - 1
        while earlier >= 0 {
            let list = starts(earlier)
            if !list.isEmpty { return target(earlier, list, list.count - 1) }
            earlier -= 1
        }
        return current(paragraph: paragraph, location: location, starts: starts)
    }

    /// ◀: предложение звучит дольше restartAfter — оно же сначала, только началось — предыдущее.
    /// При повторе — всегда предыдущее: текущее и так зазвучит снова
    static func back(paragraph: Int, location: Int, elapsed: TimeInterval, repeating: Bool,
                     starts: (Int) -> [Int]) -> Target? {
        if !repeating, elapsed > restartAfter, let current = current(paragraph: paragraph, location: location, starts: starts) {
            return current
        }
        return previous(paragraph: paragraph, location: location, starts: starts)
    }

    private static func target(_ paragraph: Int, _ starts: [Int], _ index: Int) -> Target {
        Target(paragraph: paragraph, start: starts[index], offset: index == 0 ? 0 : starts[index])
    }
}
