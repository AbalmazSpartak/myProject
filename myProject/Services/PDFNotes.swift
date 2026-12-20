import CoreGraphics
import Foundation

/// Раскладка строк страницы скана: сноска внизу и большие промежутки между строками
nonisolated extension PDFFigures {
    /// Знак строки-сноски: PDFBook.paragraphs ставит её отдельным абзацем после абзаца, который она прервала
    static let footnoteMark = "\u{2062}"

    /// Строки страницы сверху вниз (line — у строки текста, nil — у строки-картинки) → текст страницы.
    /// Сноска: блок внизу страницы за большим промежутком, набранный мельче текста (больше букв на ту же ширину)
    /// или с номером сноски впереди («1 …», «* …») — каждая сноска одной строкой со знаком footnoteMark в конце страницы.
    /// Сноска набрана тем же шрифтом — по тому, что текст над ней оборвался на полуслове.
    /// Большой промежуток под строкой, кончившей предложение (заголовок внизу страницы, конец раздела), — пустая строка,
    /// граница абзаца; не там, где следующая строка со строчной буквы (фраза продолжается) или набрана крупно (название главы)
    static func laidOut(_ items: [(text: String, line: Line?)]) -> String {
        // Строки текста (номер страницы и подпись типографии не в счёт)
        let text = items.indices.filter { items[$0].line != nil && !isPageMark(items[$0].text) }
        guard text.count >= 8 else { return items.map(\.text).joined(separator: "\n") }
        func box(_ index: Int) -> CGRect { items[index].line?.box ?? .zero }
        // Соседние строки текста без картинки между ними
        let pairs = zip(text, text.dropFirst()).filter { a, b in !items[(a + 1)..<b].contains { $0.line == nil } }
        let gaps = pairs.map { box($0.0).midY - box($0.1).midY }.sorted()
        let heights = text.map { box($0).height }.sorted()
        guard !gaps.isEmpty, gaps[gaps.count / 2] > 0 else { return items.map(\.text).joined(separator: "\n") }
        let usualGap = gaps[gaps.count / 2], usualHeight = heights[heights.count / 2]
        func gap(_ pair: (Int, Int)) -> CGFloat { box(pair.0).midY - box(pair.1).midY }
        func isBig(_ pair: (Int, Int)) -> Bool { gap(pair) > usualGap * 2.2 }

        // Сноска: самый нижний большой промежуток в нижней половине страницы (перед строкой с номером сноски хватит и
        // промежутка поменьше), под ним — не больше 22 строк и ни одной картинки
        var notes: [[Int]] = []
        if let pair = pairs.last(where: { pair in
            box(pair.1).midY < 0.45 && (isBig(pair) || (gap(pair) > usualGap * 1.6 && hasNoteNumber(items[pair.1].text)))
        }) {
            let block = text.filter { $0 >= pair.1 }
            let body = text.filter { $0 < pair.1 }
            if block.count <= 22, !items[pair.1...].contains(where: { $0.line == nil }),
               let bodyDensity = density(body.map { items[$0] }), let blockDensity = density(block.map { items[$0] }) {
                let marked = hasNoteNumber(items[block[0]].text)
                // Текст над промежутком оборвался на полуслове (абзац продолжится на следующей странице), а блок — с заглавной:
                // это вставка, хоть и тем же шрифтом
                let interrupted = box(pair.0).width >= 0.7 && !endsSentence(items[pair.0].text)
                    && items[pair.1].text.first(where: { $0.isLetter || $0.isNumber }).map { $0.isUppercase || $0.isNumber } == true
                // Короткая первая строка без номера над несколькими строками — заголовок раздела внизу страницы, не сноска
                let heading = !marked && block.count > 1 && box(block[0]).width < 0.6
                if !heading, blockDensity >= bodyDensity * 1.1 || (marked && blockDensity >= bodyDensity)
                    || (interrupted && blockDensity >= bodyDensity * 0.95) {
                    // Несколько сносок подряд — каждая со своего номера
                    for index in block {
                        if notes.isEmpty || hasNoteNumber(items[index].text) { notes.append([index]) } else { notes[notes.count - 1].append(index) }
                    }
                }
            }
        }
        let inNotes = Set(notes.flatMap { $0 })

        var result: [String] = []
        var previous: Int?
        for index in items.indices where !inNotes.contains(index) {
            if items[index].line == nil { previous = nil }
            if let line = items[index].line, !isPageMark(items[index].text) {
                if let above = previous, isBig((above, index)), box(above).width >= 0.5, endsSentence(items[above].text),
                   max(box(above).height, line.box.height) < usualHeight * 1.4,
                   items[index].text.first(where: \.isLetter)?.isLowercase != true {
                    result.append("")
                }
                previous = index
            }
            result.append(items[index].text)
        }
        for note in notes {
            result.append(footnoteMark + joined(note.map { items[$0].text }))
        }
        return result.joined(separator: "\n")
    }

    /// Номер страницы («105», «• 25») или подпись типографии («2 - 1719») — не строка текста
    private static func isPageMark(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespaces)
            .range(of: "^([•·]\\s*)?\\d{1,4}$|^\\d{1,3}\\s*[-–—]\\s*\\d{3,5}$", options: .regularExpression) != nil
    }

    /// Строка кончила предложение: «…стоимость.», «например:», «(см. гл. 6).»
    private static func endsSentence(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespaces).range(of: "[.!?…:;][\"»”)]*$", options: .regularExpression) != nil
    }

    /// «1 Подробное описание…», «13 См.: …», «* Во избежание…», «' A. Jackson…» — начало сноски (не «31 декабря»)
    private static func hasNoteNumber(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespaces).range(of: "^(\\d{1,2}\\s+|[*'’‘]\\s*)\\p{Lu}", options: .regularExpression) != nil
    }

    /// Плотность набора: букв на ширину строки (по длинным строкам; мелкий шрифт — больше). nil — длинных строк мало
    private static func density(_ items: [(text: String, line: Line?)]) -> CGFloat? {
        let lines = items.compactMap { item in item.line.map { (item.text, $0.box.width) } }
        let long = lines.filter { $0.1 >= 0.8 }
        let picked = long.isEmpty && lines.count <= 3 ? lines : long
        guard !picked.isEmpty else { return nil }
        let values = picked.map { CGFloat($0.0.count) / max($0.1, 0.01) }.sorted()
        return (values[(values.count - 1) / 2] + values[values.count / 2]) / 2
    }

    /// Строки сноски — одной строкой: перенос по слогам склеивается
    private static func joined(_ lines: [String]) -> String {
        lines.map { $0.trimmingCharacters(in: .whitespaces) }.reduce("") { text, line in
            if text.isEmpty { return line }
            if text.hasSuffix("-"), !text.hasSuffix(" -") { return String(text.dropLast()) + line }
            return text + " " + line
        }
    }
}
