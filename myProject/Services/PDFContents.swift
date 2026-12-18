import CoreGraphics
import Foundation

/// Оглавление на скане. Vision читает номер страницы («…… 176») отдельной строкой у правого края, а пункт — слева;
/// длинный пункт идёт в две строки, вторая — с отступом. По тексту такая страница на оглавление не похожа: номера
/// склеиваются с чужими строками, а ряды точек вырезаются картинками. Поэтому оглавление узнаётся по виду страницы
/// и собирается пунктами — без точек, номеров (страницы бумажной книги в читалке ничего не значат) и шапки «viii Содержание»
nonisolated extension PDFBook {
    /// Страница оглавления: у правого края столбик отдельных номеров, в середине номеров нет (это не таблица),
    /// и у пунктов ряды точек или вверху «Содержание»
    static func isContentsLayout(_ lines: [PDFFigures.Line]) -> Bool {
        let numbers = lines.filter { isPageNumber($0.text) }
        let right = numbers.filter { $0.box.minX >= 0.75 }.count
        guard right >= 8, (numbers.count - right) * 10 <= right else { return false }
        let dotted = lines.filter { !isPageNumber($0.text) && $0.text.range(of: "(?:" + leader + ")$", options: .regularExpression) != nil }.count
        return dotted >= 3 || lines.contains { isContentsHeader($0.text) }
    }

    /// Страница оглавления → пункты, каждый отдельным абзацем, со знаком contentsMark («Глава 9…» в оглавлении не начинает главу)
    static func contentsText(_ lines: [PDFFigures.Line]) -> String {
        let sorted = lines.sorted { $0.box.midY > $1.box.midY }
        let heights = sorted.map(\.box.height).sorted()
        let usualHeight = heights.isEmpty ? 0 : heights[heights.count / 2]
        // Номер страницы — и то, что Vision сделал из него у самого края: «Xiv», «49С», «in» вместо тире
        func isNumberSlot(_ line: PDFFigures.Line) -> Bool {
            (isPageNumber(line.text) && line.box.minX >= 0.75)
                || (line.box.minX >= 0.85 && line.text.trimmingCharacters(in: .whitespaces).count <= 5)
        }
        let entries = sorted.filter { !isNumberSlot($0) }
        // Номер — к ближайшей по высоте строке: у пункта в две строки он стоит у второй, но бывает и между ними
        var numbered = Set<Int>()
        for number in sorted where isNumberSlot(number) {
            func distance(_ index: Int) -> CGFloat { abs(entries[index].box.midY - number.box.midY) }
            guard let nearest = entries.indices.min(by: { distance($0) < distance($1) }),
                  distance(nearest) < max(entries[nearest].box.height, number.box.height) * 0.7 else { continue }
            numbered.insert(nearest)
        }
        var items: [(text: String, x: CGFloat, ended: Bool)] = []
        for (index, line) in entries.enumerated() {
            // «Содержание» крупно посередине — заголовок, оставить; мелко у края с номером листа — шапка страницы
            if isContentsHeader(line.text) {
                let isTitle = abs(line.box.midX - 0.5) < 0.12 && line.box.height >= usualHeight * 1.5
                if isTitle { items.append((line.text.trimmingCharacters(in: .whitespaces), line.box.minX, true)) }
                continue
            }
            let (text, hadNumber) = contentsEntry(line.text)
            guard !text.isEmpty else { continue }
            let ended = hadNumber || numbered.contains(index)
            // Вторая строка длинного пункта: с отступом, прошлая строка без номера, и продолжает её
            // (со строчной буквы или ЗАГЛАВНЫМИ вслед за ЗАГЛАВНЫМИ)
            if let last = items.last, !last.ended, line.box.minX > last.x + 0.015, continues(last.text, with: text) {
                var joined = last.text
                if joined.hasSuffix("-"), !joined.hasSuffix(" -") { joined.removeLast(); joined += text } else { joined += " " + text }
                items[items.count - 1] = (joined, last.x, ended)
            } else {
                items.append((text, line.box.minX, ended))
            }
        }
        return items.map { contentsMark + $0.text }.joined(separator: "\n\n")
    }

    /// Ряд точек в конце пункта (с номером или без): «.....», «. . .», «…»
    private static let leader = "(\\s*[.…·_•]\\s*){2,}\\d{0,3}\\s*|\\s*…\\s*\\d{0,3}\\s*"

    /// Отдельная строка-номер: «.176», «... 199», «- 425», «—» (у пункта без страницы)
    private static func isPageNumber(_ text: String) -> Bool {
        text.range(of: "^[\\s.…·,_•-]*(\\d{1,3}|[-–—])\\s*$", options: .regularExpression) != nil
    }

    /// «Содержание», «viii Содержание», «Содержание їх» (римские цифры Vision часто читает кириллицей)
    private static func isContentsHeader(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespaces).range(of: "^([ivxlхіїт1]{1,5}\\s+)?(содержание|оглавление|contents)(\\s+[ivxlхіїт1]{1,5})?$",
                                                        options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Пункт без точек и номера в конце; hadNumber — номер или точки были (значит, пункт на этой строке кончился)
    private static func contentsEntry(_ line: String) -> (text: String, hadNumber: Bool) {
        var text = line.trimmingCharacters(in: .whitespaces)
        var hadNumber = false
        if let range = text.range(of: "(?:" + leader + ")$", options: .regularExpression) {
            text.removeSubrange(range)
            hadNumber = true
        }
        // Номер без точек («Почему стоит ценить стоимость? 11»), но не номер главы («Глава 3»)
        if text.range(of: "^(глава|часть|chapter|part)\\s+\\S+$", options: [.regularExpression, .caseInsensitive]) == nil,
           let range = text.range(of: "\\s+\\d{1,3}$", options: .regularExpression) {
            text.removeSubrange(range)
            hadNumber = true
        }
        // Точка-остаток ряда точек: «РЕЗЮМЕ.», «Экономическая прибыль (ЕР) .»
        if let range = text.range(of: "\\s*\\.$", options: .regularExpression), !text.hasSuffix("..") {
            text.removeSubrange(range)
        }
        return (text.trimmingCharacters(in: .whitespaces), hadNumber)
    }

    /// Строка продолжает прошлую: начинается со строчной («денежных потоков…») или обе ЗАГЛАВНЫМИ
    private static func continues(_ previous: String, with next: String) -> Bool {
        guard let first = next.first(where: \.isLetter) else { return false }
        if first.isLowercase { return true }
        func isUpper(_ text: String) -> Bool {
            let letters = text.filter(\.isLetter)
            return !letters.isEmpty && letters.filter(\.isUppercase).count * 10 >= letters.count * 8
        }
        return isUpper(previous) && isUpper(next)
    }
}
