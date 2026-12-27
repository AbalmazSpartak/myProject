import Foundation

/// Время в плеере на выбранной скорости: сколько прошло в главе, сколько осталось до её конца и до конца книги.
/// У нейроголоса — по длине текста, поэтому приблизительно; у записи диктора — по самой записи
nonisolated struct PlayerClock: Equatable, Sendable {
    /// Секунды — уже с учётом скорости
    let passed: Double
    let chapterLeft: Double
    let bookLeft: Double
    /// Место в главе, 0…1
    let fraction: Double
    /// Какая часть книги позади, 0…1
    let bookFraction: Double

    /// Нейроголос: глава с нуля, абзац в ней и символ в абзаце
    init(outline: BookOutline, chapter: Int, spot: PlayerSpot, speed: Double) {
        guard outline.chapters.indices.contains(chapter) else {
            self.init(passed: 0, chapterLeft: 0, bookLeft: 0, fraction: 0, bookFraction: 0)
            return
        }
        let range = outline.paragraphs(of: chapter)
        let paragraph = min(range.lowerBound + max(spot.paragraph, 0), range.upperBound)
        let length = outline.characters(in: chapter), start = outline.characters(before: range.lowerBound)
        let read = min(outline.characters(before: paragraph) - start + max(spot.offset, 0), length)
        let perSecond = BookTime.charactersPerSecond * max(speed, 0.1)
        self.init(passed: Double(read) / perSecond, chapterLeft: Double(length - read) / perSecond,
                  bookLeft: Double(outline.characters - start - read) / perSecond,
                  fraction: length > 0 ? Double(read) / Double(length) : 0,
                  // Как на странице книги: по номеру абзаца
                  bookFraction: outline.paragraphCount > 0 ? Double(paragraph) / Double(outline.paragraphCount) : 0)
    }

    /// Запись диктора: длина каждой её главы в секундах, какая играет (с нуля), место в ней и её настоящая длина
    init(sections: [Double], index: Int, time: Double, duration: Double, speed: Double) {
        guard sections.indices.contains(index) else {
            self.init(passed: 0, chapterLeft: 0, bookLeft: 0, fraction: 0, bookFraction: 0)
            return
        }
        let duration = duration.isFinite && duration > 0 ? duration : sections[index]
        let time = min(max(time.isFinite ? time : 0, 0), duration), speed = max(speed, 0.1)
        let before = sections.prefix(index).reduce(0, +), after = sections.dropFirst(index + 1).reduce(0, +)
        let total = before + duration + after
        self.init(passed: time / speed, chapterLeft: (duration - time) / speed, bookLeft: (duration - time + after) / speed,
                  fraction: duration > 0 ? time / duration : 0, bookFraction: total > 0 ? (before + time) / total : 0)
    }

    private init(passed: Double, chapterLeft: Double, bookLeft: Double, fraction: Double, bookFraction: Double) {
        self.passed = passed
        self.chapterLeft = chapterLeft
        self.bookLeft = bookLeft
        self.fraction = min(max(fraction, 0), 1)
        self.bookFraction = min(max(bookFraction, 0), 1)
    }

    /// «9:40», «1:02:03»
    static func text(_ seconds: Double) -> String {
        let whole = Int((seconds.isFinite ? max(seconds, 0) : 0).rounded())
        return whole >= 3600
            ? String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60)
            : String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

/// Место в главе: абзац (с нуля) и символ в нём (UTF-16)
nonisolated struct PlayerSpot: Equatable, Sendable {
    var paragraph: Int
    var offset = 0
}

/// Какие абзацы главы держать в живом тексте плеера. Обычная глава — целиком; книга без глав одним куском (миллион знаков) —
/// только вокруг читаемого места: раскладка всего текста подвесила бы экран
nonisolated enum PlayerTextWindow {
    /// Знаков в окне: больше любой обычной главы
    static let limit = 60_000

    /// Абзацы вокруг места: поровну знаков до и после, у края главы — больше с другой стороны
    static func range(lengths: [Int], around paragraph: Int, limit: Int = limit) -> Range<Int> {
        guard !lengths.isEmpty else { return 0..<0 }
        guard lengths.reduce(0, +) > limit else { return 0..<lengths.count }
        let center = min(max(paragraph, 0), lengths.count - 1)
        var lower = center, upper = center + 1, total = lengths[center], before = 0
        while lower > 0, before < limit / 2, total < limit {
            lower -= 1
            before += lengths[lower]
            total += lengths[lower]
        }
        while upper < lengths.count, total < limit {
            total += lengths[upper]
            upper += 1
        }
        while lower > 0, total < limit {
            lower -= 1
            total += lengths[lower]
        }
        return lower..<upper
    }

    /// Место подошло к краю окна, а глава там не кончается — окно пора передвинуть
    static func needsMove(_ window: Range<Int>, lengths: [Int], paragraph: Int, limit: Int = limit) -> Bool {
        guard window.contains(paragraph) else { return true }
        let edge = limit / 8
        if window.lowerBound > 0, lengths[window.lowerBound..<paragraph].reduce(0, +) < edge { return true }
        return window.upperBound < lengths.count && lengths[paragraph..<window.upperBound].reduce(0, +) < edge
    }
}
