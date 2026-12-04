import Foundation

/// Реплики героев в абзаце английской книги — для многоголосой записи озвучки: рассказчик читает одним голосом,
/// реплики — другим. Реплика — текст в кавычках. Какие кавычки обозначают речь, решается по главе:
/// “…” и "…" (обычно американские книги) или ‘…’ и '…' (обычно британские).
/// Апостроф внутри слова (don’t) и в начале сокращений (’em, ’tis) реплику не открывает.
/// Короткие кавычки посреди фразы без знаков внутри (so-called “expert”, название книги) — не реплика.
/// Места — в UTF-16, как NSRange и SpokenText.Piece.starts
nonisolated enum DialogueSpans {
    enum Style: Sendable, Equatable {
        /// “…” и "…"
        case double
        /// ‘…’ и '…'
        case single
    }

    private static let leftDouble: UInt16 = 0x201C   // “
    private static let rightDouble: UInt16 = 0x201D  // ”
    private static let straightDouble: UInt16 = 0x22 // "
    private static let leftSingle: UInt16 = 0x2018   // ‘
    private static let rightSingle: UInt16 = 0x2019  // ’
    private static let straightSingle: UInt16 = 0x27 // '

    /// Сокращения, которые начинаются с апострофа: ’em, ’tis, ’cause — это не начало реплики
    private static let elisions: Set<String> = ["em", "tis", "twas", "twere", "twill", "til", "cause", "n", "bout", "ere"]

    /// Какими кавычками в главе обозначена речь: считаем открывающие кавычки обоих видов
    static func style(of paragraphs: [String]) -> Style {
        var double = 0
        var single = 0
        for paragraph in paragraphs {
            let units = Array(paragraph.utf16)
            for index in units.indices {
                if opensDouble(units, at: index) { double += 1 }
                if opensSingle(units, at: index) { single += 1 }
            }
        }
        return single > double ? .single : .double
    }

    /// Реплики абзаца вместе с кавычками. Кавычка не закрыта до конца абзаца — реплика идёт до конца
    /// (так в книгах пишут речь в несколько абзацев: закрывающей кавычки у первых абзацев нет)
    static func ranges(in paragraph: String, style: Style) -> [NSRange] {
        let units = Array(paragraph.utf16)
        var result: [NSRange] = []
        var open: Int?
        for index in units.indices {
            if let start = open {
                if closes(units, at: index, style: style) {
                    let span = NSRange(location: start, length: index + 1 - start)
                    if isSpeech(units, span: span, closed: true) { result.append(span) }
                    open = nil
                }
            } else if style == .double ? opensDouble(units, at: index) || units[index] == straightDouble
                                       : opensSingle(units, at: index) {
                open = index
            }
        }
        if let start = open {
            let span = NSRange(location: start, length: units.count - start)
            if isSpeech(units, span: span, closed: false) { result.append(span) }
        }
        return result
    }

    /// Куски произносимого текста по говорящему. units — произносимый текст, starts — место каждого его знака в абзаце
    /// (как у SpokenText.Piece). span — номер реплики в spans (nil — слова автора).
    /// Пробелы по краям и запятая в начале куска («, she said») отрезаются, куски без букв и цифр («.» после кавычки) выбрасываются
    static func parts(units: [UInt16], starts: [Int], spans: [NSRange]) -> [(range: Range<Int>, span: Int?)] {
        guard units.count == starts.count, !units.isEmpty else { return [] }
        guard !spans.isEmpty else { return [(0..<units.count, nil)] }
        func span(at position: Int) -> Int? { spans.firstIndex { NSLocationInRange(position, $0) } }
        var runs: [(range: Range<Int>, span: Int?)] = []
        var begin = 0
        var current = span(at: starts[0])
        for index in units.indices.dropFirst() {
            let next = span(at: starts[index])
            guard next != current else { continue }
            runs.append((begin..<index, current))
            begin = index
            current = next
        }
        runs.append((begin..<units.count, current))
        return runs.compactMap { run in
            var lower = run.range.lowerBound
            var upper = run.range.upperBound
            while lower < upper, isSpace(units[lower]) || isLeadingMark(units[lower]) { lower += 1 }
            while upper > lower, isSpace(units[upper - 1]) { upper -= 1 }
            guard units[lower..<upper].contains(where: isLetterOrDigit) else { return nil }
            return (lower..<upper, run.span)
        }
    }

    /// Начало текста одними буквами и цифрами в нижнем регистре — сверить реплику с разметкой («My dear Mr. Bennet,» → «mydearmrbennet»)
    static func letters(_ text: String, limit: Int = 24) -> String {
        String(text.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains).prefix(limit).map(Character.init))
    }

    // MARK: - Кавычки

    /// “ — всегда; " — в начале слова (перед ним начало абзаца, пробел или скобка)
    private static func opensDouble(_ units: [UInt16], at index: Int) -> Bool {
        switch units[index] {
        case leftDouble: true
        case straightDouble: index == 0 || isSpace(units[index - 1]) || isOpeningMark(units[index - 1])
        default: false
        }
    }

    /// ‘ или ' в начале слова, дальше буква или цифра и это не сокращение (’em, ’tis)
    private static func opensSingle(_ units: [UInt16], at index: Int) -> Bool {
        guard units[index] == leftSingle || units[index] == straightSingle else { return false }
        guard index == 0 || isSpace(units[index - 1]) || isOpeningMark(units[index - 1]) else { return false }
        guard index + 1 < units.count, isLetterOrDigit(units[index + 1]) else { return false }
        var end = index + 1
        while end < units.count, isLetter(units[end]) { end += 1 }
        let word = String(utf16CodeUnits: Array(units[(index + 1)..<end]), count: end - index - 1).lowercased()
        return !elisions.contains(word)
    }

    private static func closes(_ units: [UInt16], at index: Int, style: Style) -> Bool {
        switch style {
        case .double:
            return units[index] == rightDouble || units[index] == straightDouble
        case .single:
            // ’ закрывает, если за ним не буква (don’t — апостроф) и перед ним не пробел (’em — сокращение)
            guard units[index] == rightSingle || units[index] == straightSingle, index > 0, !isSpace(units[index - 1]) else { return false }
            return index + 1 == units.count || !isLetterOrDigit(units[index + 1])
        }
    }

    /// Не реплика: короткие кавычки посреди фразы без знаков внутри — so-called “expert”, название «The Raven»
    private static func isSpeech(_ units: [UInt16], span: NSRange, closed: Bool) -> Bool {
        let inner = units[(span.location + 1)..<(span.location + span.length - (closed ? 1 : 0))]
        guard inner.contains(where: isLetterOrDigit) else { return false }
        var before = span.location - 1
        while before >= 0, isSpace(units[before]) { before -= 1 }
        let midSentence = before >= 0 && isLetterOrDigit(units[before])
        guard midSentence else { return true }
        let hasMarks = inner.contains { ".,!?;:…—–".utf16.contains($0) }
        let words = String(utf16CodeUnits: Array(inner), count: inner.count).split(whereSeparator: \.isWhitespace).count
        return hasMarks || words > 3
    }

    // MARK: - Знаки

    private static func isSpace(_ unit: UInt16) -> Bool {
        Unicode.Scalar(unit).map(CharacterSet.whitespacesAndNewlines.contains) ?? false
    }

    private static func isLetter(_ unit: UInt16) -> Bool {
        Unicode.Scalar(unit).map(CharacterSet.letters.contains) ?? false
    }

    private static func isLetterOrDigit(_ unit: UInt16) -> Bool {
        Unicode.Scalar(unit).map(CharacterSet.alphanumerics.contains) ?? false
    }

    /// Перед открывающей кавычкой: скобка, тире, другая кавычка
    private static func isOpeningMark(_ unit: UInt16) -> Bool {
        "([{—–-“‘\"'".utf16.contains(unit)
    }

    /// В начале куска не читаем: запятая после закрывающей кавычки (‘Come here’, she said)
    private static func isLeadingMark(_ unit: UInt16) -> Bool {
        ",;:".utf16.contains(unit)
    }
}
