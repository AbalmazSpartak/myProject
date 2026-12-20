import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Схемы, графики и таблицы на странице скана PDF: такие места вырезаются картинкой, а их надписи (подписи осей, числа таблицы)
/// не попадают в текст книги мусором. Подпись «Рисунок 1.5. …» / «Таблица 1.1. …» и «Источник: …» остаются текстом рядом с картинкой.
/// Как ищем: «чернила» страницы сеткой клеток; всё тёмное, что не под распознанными строками, — линии рисунка;
/// ряды из трёх и больше коротких кусков (или чисел) подряд — таблица; к области добавляются строки внутри неё
nonisolated enum PDFFigures {
    /// Строка, распознанная Vision: текст и рамка в долях страницы, начало внизу слева
    struct Line: Sendable, Equatable {
        var text: String
        var box: CGRect
    }

    /// Найденная картинка: рамка (доли страницы, как у Vision) и номера строк — подпись над ней, под ней и надписи внутри
    struct Region: Sendable, Equatable {
        var box: CGRect
        var above: [Int] = []
        var below: [Int] = []
        var inside: [Int] = []
    }

    /// Насколько каждая клетка страницы темнее бумаги: 0 — бумага, 255 — чёрная; строка 0 — верх страницы
    struct InkGrid: Sendable {
        let columns: Int
        let rows: Int
        var dark: [UInt8]

        init(columns: Int, rows: Int, dark: [UInt8]) {
            self.columns = columns
            self.rows = rows
            self.dark = dark
        }

        /// Страница, уменьшенная до сетки: каждая клетка — самая тёмная точка своего кусочка (копии вчетверо крупнее сетки).
        /// По самой тёмной, а не по средней: тонкая линия оси или линейка таблицы не бледнеет при уменьшении
        init?(image: CGImage, columns: Int = 300) {
            guard image.width > 0, image.height > 0 else { return nil }
            let pool = 4
            let rows = max(1, Int((Double(columns) * Double(image.height) / Double(image.width)).rounded()))
            let width = columns * pool, height = rows * pool
            var gray = [UInt8](repeating: 255, count: width * height)
            let drawn = gray.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                context.interpolationQuality = .medium
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { return nil }
            var darkest = [UInt8](repeating: 255, count: columns * rows)
            gray.withUnsafeBufferPointer { pixels in
                darkest.withUnsafeMutableBufferPointer { cells in
                    for y in 0..<height {
                        let rowStart = y * width, cellRow = (y / pool) * columns
                        for x in 0..<width {
                            let value = pixels[rowStart + x], cell = cellRow + x / pool
                            if value < cells[cell] { cells[cell] = value }
                        }
                    }
                }
            }
            // Бумага — яркость, светлее которой лишь пятая часть клеток (серый скан, пожелтевшая страница)
            var histogram = [Int](repeating: 0, count: 256)
            for value in darkest { histogram[Int(value)] += 1 }
            var paper = 255, brighter = 0
            while paper > 0, brighter + histogram[paper] < darkest.count / 5 {
                brighter += histogram[paper]
                paper -= 1
            }
            self.columns = columns
            self.rows = rows
            dark = darkest.map { UInt8(max(0, paper - Int($0))) }
        }

        /// Доля клеток с чернилами в рамке (доли страницы, начало внизу)
        func inkShare(in box: CGRect, level: UInt8) -> Double {
            let top = max(0, Int((1 - box.maxY) * CGFloat(rows))), bottom = min(rows - 1, Int((1 - box.minY) * CGFloat(rows)))
            let left = max(0, Int(box.minX * CGFloat(columns))), right = min(columns - 1, Int(box.maxX * CGFloat(columns)))
            guard top <= bottom, left <= right else { return 0 }
            var inked = 0
            for row in top...bottom {
                for column in left...right where dark[row * columns + column] >= level { inked += 1 }
            }
            return Double(inked) / Double((bottom - top + 1) * (right - left + 1))
        }
    }

    /// Темнее бумаги на столько — уже линия (тонкая линия в клетке заметна и после уменьшения)
    static let inkLevel: UInt8 = 60

    private static let captionPattern = "^\\s*(рисунок|рис\\.|таблица|табл\\.|схема|диаграмма|график|иллюстрация|figure|fig\\.|table|exhibit|chart|diagram)\\s*[0-9IVXА-ЯA-Z]"
    private static let notePattern = "^\\s*(источник|источники|примечание|примечания|source|sources|note|notes)\\b"

    static func isCaption(_ text: String) -> Bool {
        text.range(of: captionPattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func isNote(_ text: String) -> Bool {
        text.range(of: notePattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    // MARK: - Поиск на странице

    /// Картинки страницы сверху вниз
    static func regions(lines: [Line], ink: InkGrid) -> [Region] {
        guard ink.columns > 10, ink.rows > 10 else { return [] }
        let lineHeight = median(lines.map(\.box.height)) ?? 0.012
        let bodyWidth = bodyLineWidth(lines)
        let captions = Set(lines.indices.filter { isCaption(lines[$0].text) || isNote(lines[$0].text) })
        // Повёрнутая страница (таблица боком): Vision читает её, но рамки строк — в повёрнутом виде и не там, где чернила.
        // Тогда вся страница — одна картинка, а подпись «Таблица …» — текстом над ней
        if isTurned(lines: lines, ink: ink), let content = inkBounds(ink) {
            let caption = lines.indices.filter { isCaption(lines[$0].text) }.prefix(1)
            let hidden = lines.indices.filter { !caption.contains($0) }
            return [Region(box: content, above: Array(caption), inside: hidden)]
        }
        let graphic = graphicCells(lines: lines, ink: ink)
        // Рисунок в рамке — вся рамка: иначе подписи и числа внутри режут его на куски. Рамка, где внутри много строк
        // обычного текста (обложка с описанием книги, врезка), — не рисунок
        let framed = frames(ink).filter { frame in
            let body = lines.filter { isBodyLike($0, bodyWidth: bodyWidth) && frame.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }
            return body.count < 5 || body.reduce(0) { $0 + $1.box.width * $1.box.height } < 0.12 * frame.width * frame.height
        }
        var blocks = framed + graphicBlocks(graphic, columns: ink.columns, rows: ink.rows)
        // В оглавлении столбик номеров страниц справа — не таблица
        if !isContents(lines) {
            blocks += ruledTables(rules(graphic, columns: ink.columns, rows: ink.rows), lines: lines, bodyWidth: bodyWidth)
            blocks += tableBlocks(lines: lines, lineHeight: lineHeight)
        }
        blocks = merged(blocks, gap: 0.02)
        var used = Set<Int>()
        var result: [Region] = []
        for var box in blocks.sorted(by: { $0.maxY > $1.maxY }) {
            // Строки внутри области (подписи осей, числа) — её часть; короткие у самого края (деления осей) — тоже;
            // область растёт до них, пока растёт
            var inside: [Int] = []
            for _ in 0..<5 {
                let near = box.insetBy(dx: -0.025, dy: -lineHeight * 0.9), tight = box.insetBy(dx: -0.004, dy: -0.004)
                let found = lines.indices.filter { index in
                    guard !used.contains(index), !inside.contains(index), !captions.contains(index) else { return false }
                    let line = lines[index]
                    let zone = isBodyLike(line, bodyWidth: bodyWidth) ? tight : near
                    let common = line.box.intersection(zone)
                    return !common.isNull && common.width * common.height >= 0.5 * line.box.width * line.box.height
                }
                guard !found.isEmpty else { break }
                inside += found
                for index in found { box = box.union(lines[index].box) }
            }
            // Рамка вокруг обычного текста (врезка) — не картинка: внутри почти одни длинные строки
            let long = inside.filter { isBodyLike(lines[$0], bodyWidth: bodyWidth) }
            let longArea = long.reduce(0) { $0 + lines[$1].box.width * lines[$1].box.height }
            if long.count >= 4, longArea >= 0.3 * box.width * box.height { continue }
            guard box.width * box.height >= 0.015, box.height >= 0.03, box.width >= 0.12 else { continue }
            used.formUnion(inside)
            var region = Region(box: box, inside: inside.sorted())
            region.above = captionAbove(box, lines: lines, used: used, lineHeight: lineHeight)
            used.formUnion(region.above)
            // Подпись, задевшая верх картинки, — уже текстом над ней: её полоска из картинки долой
            if let caption = region.above.map({ lines[$0].box }).filter({ $0.minY < region.box.maxY }).map(\.minY).min(),
               caption - region.box.minY >= 0.6 * region.box.height {
                region.box = CGRect(x: region.box.minX, y: region.box.minY, width: region.box.width, height: caption - region.box.minY)
            }
            region.below = noteBelow(box, lines: lines, used: used, lineHeight: lineHeight)
            used.formUnion(region.below)
            result.append(region)
        }
        // Две области наложились после роста — одна картинка
        var joined: [Region] = []
        for region in result.sorted(by: { $0.box.maxY > $1.box.maxY }) {
            if let last = joined.last, last.box.intersects(region.box) {
                joined[joined.count - 1].box = last.box.union(region.box)
                joined[joined.count - 1].inside = (last.inside + region.inside + region.above + region.below).sorted()
            } else {
                joined.append(region)
            }
        }
        return joined
    }

    /// Страница оглавления: много номеров страниц у правого края — больше, чем чисел в остальной странице
    static func isContents(_ lines: [Line]) -> Bool {
        let numbers = lines.filter { $0.text.count <= 4 && !$0.text.isEmpty && $0.text.allSatisfy(\.isNumber) }
        let atRight = numbers.filter { $0.box.minX >= 0.75 }.count
        return atRight >= 6 && atRight * 5 >= numbers.count * 3
    }

    /// Рамки строк почти не попадают на чернила — строки прочитаны с повёрнутой страницы
    static func isTurned(lines: [Line], ink: InkGrid) -> Bool {
        let sizable = lines.filter { $0.text.count >= 4 }
        guard sizable.count >= 8 else { return false }
        let empty = sizable.filter { ink.inkShare(in: $0.box, level: inkLevel) < 0.04 }.count
        return empty * 2 >= sizable.count
    }

    /// Где на странице вообще есть чернила (без пятен у краёв скана)
    private static func inkBounds(_ ink: InkGrid) -> CGRect? {
        var minRow = ink.rows, maxRow = -1, minColumn = ink.columns, maxColumn = -1
        let marginRows = ink.rows / 40, marginColumns = ink.columns / 40
        for row in marginRows..<(ink.rows - marginRows) {
            for column in marginColumns..<(ink.columns - marginColumns) where ink.dark[row * ink.columns + column] >= inkLevel {
                minRow = min(minRow, row); maxRow = max(maxRow, row)
                minColumn = min(minColumn, column); maxColumn = max(maxColumn, column)
            }
        }
        guard maxRow > minRow, maxColumn > minColumn else { return nil }
        return CGRect(x: CGFloat(minColumn) / CGFloat(ink.columns), y: 1 - CGFloat(maxRow + 1) / CGFloat(ink.rows),
                      width: CGFloat(maxColumn - minColumn + 1) / CGFloat(ink.columns), height: CGFloat(maxRow - minRow + 1) / CGFloat(ink.rows))
    }

    /// Клетки с чернилами, которых нет под строками текста (с запасом на выносные элементы букв)
    private static func graphicCells(lines: [Line], ink: InkGrid) -> [Bool] {
        let columns = ink.columns, rows = ink.rows
        var graphic = [Bool](repeating: false, count: columns * rows)
        for index in graphic.indices where ink.dark[index] >= inkLevel { graphic[index] = true }
        for line in lines {
            let box = line.box
            let padY = box.height * 0.25, padX = box.height * 0.5 * CGFloat(rows) / CGFloat(columns)
            let top = max(0, Int(((1 - box.maxY - padY) * CGFloat(rows)).rounded(.down)))
            let bottom = min(rows - 1, Int(((1 - box.minY + padY) * CGFloat(rows)).rounded(.up)))
            let left = max(0, Int(((box.minX - padX) * CGFloat(columns)).rounded(.down)))
            let right = min(columns - 1, Int(((box.maxX + padX) * CGFloat(columns)).rounded(.up)))
            guard top <= bottom, left <= right else { continue }
            for row in top...bottom {
                for column in left...right { graphic[row * columns + column] = false }
            }
        }
        // Отточие в оглавлении («Резюме ……… 23»): точки между текстом и номером страницы в той же строке — не линейка
        for number in lines where number.text.count <= 4 && number.text.allSatisfy(\.isNumber) {
            let row = lines.filter { other in
                other.box.maxX < number.box.minX && other.text.contains(where: \.isLetter)
                    && min(other.box.maxY, number.box.maxY) - max(other.box.minY, number.box.minY) >= 0.5 * min(other.box.height, number.box.height)
            }
            guard let title = row.max(by: { $0.box.maxX < $1.box.maxX }) else { continue }
            let band = title.box.union(number.box)
            let top = max(0, Int(((1 - band.maxY) * CGFloat(rows)).rounded(.down)) - 1)
            let bottom = min(rows - 1, Int(((1 - band.minY) * CGFloat(rows)).rounded(.up)) + 1)
            let left = max(0, Int((title.box.maxX * CGFloat(columns)).rounded(.down)))
            let right = min(columns - 1, Int((number.box.minX * CGFloat(columns)).rounded(.up)))
            guard top <= bottom, left <= right else { continue }
            for row in top...bottom {
                for column in left...right { graphic[row * columns + column] = false }
            }
        }
        return graphic
    }

    /// Области линий и заливок: близкие линии рисунка — одна область (склеиваются через промежутки)
    private static func graphicBlocks(_ graphic: [Bool], columns: Int, rows: Int) -> [CGRect] {
        let gap = max(2, Int((CGFloat(columns) * 0.015).rounded()))
        let joined = dilated(graphic, columns: columns, rows: rows, radius: gap)
        var label = [Int](repeating: -1, count: columns * rows)
        var boxes: [CGRect] = []
        var stack: [Int] = []
        for start in joined.indices where joined[start] && label[start] < 0 {
            let number = boxes.count
            label[start] = number
            stack.append(start)
            var minRow = rows, maxRow = -1, minColumn = columns, maxColumn = -1, count = 0
            while let index = stack.popLast() {
                let row = index / columns, column = index % columns
                if graphic[index] {
                    count += 1
                    minRow = min(minRow, row); maxRow = max(maxRow, row)
                    minColumn = min(minColumn, column); maxColumn = max(maxColumn, column)
                }
                for (dr, dc) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                    let r = row + dr, c = column + dc
                    guard r >= 0, r < rows, c >= 0, c < columns else { continue }
                    let next = r * columns + c
                    if joined[next], label[next] < 0 {
                        label[next] = number
                        stack.append(next)
                    }
                }
            }
            boxes.append(.null)
            guard count >= 40, maxRow >= minRow else { continue }
            let width = CGFloat(maxColumn - minColumn + 1) / CGFloat(columns)
            let height = CGFloat(maxRow - minRow + 1) / CGFloat(rows)
            // Край скана (тень переплёта, полоса у обреза) — тонкая полоса у самого края страницы
            let atSide = minColumn <= 2 || maxColumn >= columns - 3, atEnd = minRow <= 2 || maxRow >= rows - 3
            if atSide, width < 0.06 { continue }
            if atEnd, height < 0.04 { continue }
            // Буквица, точка, пятно — мелочь; линия под колонтитулом или над сноской — плоская полоса
            guard height >= 0.035, width >= 0.1 else { continue }
            boxes[number] = CGRect(x: CGFloat(minColumn) / CGFloat(columns), y: 1 - CGFloat(maxRow + 1) / CGFloat(rows),
                                   width: width, height: height)
        }
        return boxes.filter { !$0.isNull }
    }

    /// Линейки: длинные тонкие горизонтальные линии (не короче пятой части страницы)
    private static func rules(_ graphic: [Bool], columns: Int, rows: Int) -> [CGRect] {
        let minimum = columns / 5
        var found: [(row: Int, from: Int, to: Int)] = []
        for row in 0..<rows {
            var start: Int?
            var last = 0
            for column in 0...columns {
                let on = column < columns && graphic[row * columns + column]
                if on {
                    if start == nil { start = column }
                    last = column
                } else if let first = start, column - last > 2 || column == columns {
                    // Разрыв в пару клеток (пунктир, плохой скан) линейку не рвёт
                    if last - first + 1 >= minimum { found.append((row, first, last)) }
                    start = nil
                }
            }
        }
        // Соседние строки сетки одной линейки (толстая линия) — одна линейка
        var result: [CGRect] = []
        var lastRow = -10
        for rule in found {
            let box = CGRect(x: CGFloat(rule.from) / CGFloat(columns), y: 1 - CGFloat(rule.row + 1) / CGFloat(rows),
                             width: CGFloat(rule.to - rule.from + 1) / CGFloat(columns), height: 1 / CGFloat(rows))
            if rule.row - lastRow <= 1, let previous = result.last, abs(previous.minX - box.minX) < 0.03, abs(previous.maxX - box.maxX) < 0.03 {
                result[result.count - 1] = previous.union(box)
            } else {
                result.append(box)
            }
            lastRow = rule.row
        }
        // Высокая «линейка» — уже не линейка (заливка, столбик графика): такие остаются графикой
        return result.filter { $0.height <= 0.012 }
    }

    /// Рамки и оси: длинная вертикальная линия, а у её верхнего или нижнего конца начинается длинная горизонтальная —
    /// уголок рамки (бывает скруглённым, рамка бывает открытой с одной стороны) или осей графика. Всё внутри — один рисунок:
    /// иначе подписи и числа внутри режут его на куски. Линии ищутся по всем чернилам, без вычета строк текста,
    /// и с перекосом скана. Рамка вокруг обычного текста (врезка) потом отбрасывается в regions
    static func frames(_ ink: InkGrid) -> [CGRect] {
        let columns = ink.columns, rows = ink.rows
        let raw = ink.dark.map { $0 >= inkLevel }
        let horizontal = traced(along: columns, across: rows, minimum: columns / 4) { raw[$1 * columns + $0] }.map { line in
            CGRect(x: CGFloat(line.from) / CGFloat(columns), y: 1 - CGFloat(line.high + 1) / CGFloat(rows),
                   width: CGFloat(line.to - line.from + 1) / CGFloat(columns), height: CGFloat(line.high - line.low + 1) / CGFloat(rows))
        }
        let vertical = traced(along: rows, across: columns, minimum: rows * 8 / 100, clearSides: true) { raw[$0 * columns + $1] }.map { line in
            CGRect(x: CGFloat(line.low) / CGFloat(columns), y: 1 - CGFloat(line.to + 1) / CGFloat(rows),
                   width: CGFloat(line.high - line.low + 1) / CGFloat(columns), height: CGFloat(line.to - line.from + 1) / CGFloat(rows))
        }
        let reach: CGFloat = 0.025
        var result: [CGRect] = []
        for side in vertical {
            let touching = horizontal.filter { line in
                (abs(line.minX - side.midX) <= reach || abs(line.maxX - side.midX) <= reach)
                    && (abs(line.midY - side.maxY) <= reach || abs(line.midY - side.minY) <= reach)
            }
            guard !touching.isEmpty else { continue }
            let box = touching.reduce(side) { $0.union($1) }.insetBy(dx: -0.008, dy: -0.004)
            guard !result.contains(where: { $0.contains(box) }) else { continue }
            result.removeAll { box.contains($0) }
            result.append(box)
        }
        return result
    }

    /// Линии по одной оси сетки: идут вдоль, сдвигаясь поперёк на клетку (перекос скана); разрыв в пару клеток не рвёт.
    /// on(вдоль, поперёк) — чернила в клетке. Строка текста тоже даёт горизонтальную «линию» — рамку от неё отличает бок.
    /// clearSides: по обе стороны линии почти везде пусто — так край колонки мелкого текста (первые буквы строк одна под другой)
    /// не сойдёт за вертикальную линию
    static func traced(along: Int, across: Int, minimum: Int, clearSides: Bool = false,
                       on cell: (Int, Int) -> Bool) -> [(from: Int, to: Int, low: Int, high: Int)] {
        func on(_ position: Int, _ offset: Int) -> Bool {
            position >= 0 && position < along && offset >= 0 && offset < across && cell(position, offset)
        }
        let drift = max(3, across / 50)
        var result: [(from: Int, to: Int, low: Int, high: Int)] = []
        for offset in 0..<across {
            // Начало линии — перед клеткой чернил нет
            for position in 0..<along where on(position, offset) && !on(position - 1, offset) && !on(position - 1, offset - 1) && !on(position - 1, offset + 1) {
                var current = offset, last = position, low = offset, high = offset, gap = 0, next = position
                var steps = 0, clear = 0
                // Сбоку пусто (у толстой линии — через клетку)
                func isClear(_ at: Int, _ direction: Int) -> Bool {
                    !on(at, current + 2 * direction) || (on(at, current + direction) && !on(at, current + 3 * direction))
                }
                while next + 1 < along {
                    next += 1
                    if on(next, current) {
                    } else if on(next, current - 1) {
                        current -= 1
                    } else if on(next, current + 1) {
                        current += 1
                    } else {
                        gap += 1
                        if gap > 2 { break }
                        continue
                    }
                    gap = 0
                    last = next
                    steps += 1
                    if !clearSides || (isClear(next, -1) && isClear(next, 1)) { clear += 1 }
                    low = min(low, current)
                    high = max(high, current)
                    if high - low > drift { break }
                }
                guard last - position + 1 >= minimum, high - low <= drift, Double(clear) >= 0.6 * Double(steps) else { continue }
                result.append((position, last, low, high))
            }
        }
        return result
    }

    /// Таблица между линейками одной ширины: сверху и снизу (и под шапкой); между ними — ряды текста, а не абзацы
    private static func ruledTables(_ rules: [CGRect], lines: [Line], bodyWidth: CGFloat) -> [CGRect] {
        var tables: [CGRect] = []
        var rest = rules.sorted { $0.maxY > $1.maxY }
        while let top = rest.first {
            rest.removeFirst()
            let same = rest.filter { abs($0.minX - top.minX) < 0.04 && abs($0.maxX - top.maxX) < 0.04 }
            // До последней линейки той же ширины, но не через абзацы обычного текста
            var bottom = top
            for rule in same {
                let between = lines.filter { $0.box.midY < bottom.minY && $0.box.midY > rule.maxY && overlapsHorizontally($0.box, top) }
                if between.filter({ isBodyLike($0, bodyWidth: bodyWidth) }).count >= 2 { break }
                bottom = rule
            }
            guard bottom != top else { continue }
            rest.removeAll { rule in same.contains(rule) && rule.minY >= bottom.minY }
            let box = top.union(bottom)
            let rowsInside = lines.filter { box.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }
            guard rowsInside.count >= 3, box.height >= 0.03 else { continue }
            tables.append(box)
        }
        return tables
    }

    /// Таблицы по тексту: скопление коротких кусков (числа, слова ячеек) в несколько колонок — хотя бы девять кусков
    /// в трёх колонках подряд по высоте. Ровных рядов не ищем: на слегка перекошенном скане ряд «плывёт» по высоте
    private static func tableBlocks(lines: [Line], lineHeight: CGFloat) -> [CGRect] {
        let cells = lines.filter { line in
            line.text.count <= 16 && line.box.width <= 0.25 && line.text.contains { $0.isLetter || $0.isNumber }
        }.sorted { $0.box.midY > $1.box.midY }
        var blocks: [CGRect] = []
        var group: [Line] = []
        func close() {
            defer { group = [] }
            guard group.count >= 9 else { return }
            // Колонки — по левому краю, с шагом в двадцатую часть страницы
            let columns = Set(group.map { Int(($0.box.minX * 20).rounded()) })
            let box = group.map(\.box).reduce(CGRect.null) { $0.union($1) }
            guard columns.count >= 3, box.height >= lineHeight * 3 else { return }
            blocks.append(box)
        }
        for cell in cells {
            if let last = group.last, last.box.midY - cell.box.midY > lineHeight * 2.5 { close() }
            group.append(cell)
        }
        close()
        return blocks
    }

    /// Подпись над картинкой: строка «Рисунок …» / «Таблица …» не выше нескольких строк над ней и всё между ними
    private static func captionAbove(_ box: CGRect, lines: [Line], used: Set<Int>, lineHeight: CGFloat) -> [Int] {
        let candidates = lines.indices
            .filter { !used.contains($0) && lines[$0].box.minY >= box.maxY - lineHeight * 0.3
                && lines[$0].box.minY - box.maxY <= lineHeight * 6 && overlapsHorizontally(lines[$0].box, box) }
            .sorted { lines[$0].box.minY < lines[$1].box.minY }
        guard let caption = candidates.prefix(4).firstIndex(where: { isCaption(lines[$0].text) }) else { return [] }
        return Array(candidates[...caption]).sorted { lines[$0].box.midY > lines[$1].box.midY }
    }

    /// «Источник: …», «Примечание: …» сразу под картинкой — с продолжением в следующих строках
    private static func noteBelow(_ box: CGRect, lines: [Line], used: Set<Int>, lineHeight: CGFloat) -> [Int] {
        let candidates = lines.indices
            .filter { !used.contains($0) && lines[$0].box.maxY <= box.minY + lineHeight * 0.3
                && box.minY - lines[$0].box.maxY <= lineHeight * 3 && overlapsHorizontally(lines[$0].box, box) }
            .sorted { lines[$0].box.maxY > lines[$1].box.maxY }
        guard let first = candidates.first, isNote(lines[first].text) else { return [] }
        var result = [first]
        for next in candidates.dropFirst() {
            let previous = lines[result.last!].box
            guard previous.minY - lines[next].box.maxY <= lineHeight * 0.9, result.count < 3, !isNote(lines[next].text) else { break }
            result.append(next)
        }
        return result
    }

    // MARK: - Текст страницы с картинками

    /// Разделитель частей строки-картинки: знак картинки, подпись над ней, подпись под ней
    static let partSeparator = "\u{1F}"

    /// Строки страницы сверху вниз; вместо картинки и её подписей — одна строка «знак␟над␟под» (PDFBook.paragraphs ставит её
    /// после абзаца, который картинка прервала). ids — номера картинок по порядку regions; nil — картинку сохранить не вышло,
    /// тогда её надписи остаются текстом, как раньше
    /// Сноска внизу страницы — одной строкой со знаком footnoteMark (её тоже ставит после прерванного абзаца),
    /// большой промежуток между строками текста — пустой строкой (граница абзаца), см. laidOut
    static func pageText(lines: [Line], regions: [Region], ids: [Int?]) -> String {
        var hidden = Set<Int>()
        var items: [(top: CGFloat, text: String, line: Line?)] = []
        for (number, region) in regions.enumerated() {
            guard number < ids.count, let id = ids[number] else { continue }
            hidden.formUnion(region.inside + region.above + region.below)
            let above = region.above.map { lines[$0].text }.joined(separator: " ")
            let below = region.below.map { lines[$0].text }.joined(separator: " ")
            let top = region.above.map { lines[$0].box.maxY }.max() ?? region.box.maxY
            items.append((top, [BookFigure.marker(id), above, below].joined(separator: partSeparator), nil))
        }
        for index in lines.indices where !hidden.contains(index) {
            items.append((lines[index].box.midY, lines[index].text, lines[index]))
        }
        return laidOut(items.sorted { $0.top > $1.top }.map { (text: $0.text, line: $0.line) })
    }

    /// Строка-картинка из pageText: номер-знак, подпись над и под; nil — обычная строка
    static func figureLine(_ line: String) -> (marker: String, above: String, below: String)? {
        guard let first = line.first, BookFigure.isFigure(String(first)) else { return nil }
        let parts = line.components(separatedBy: partSeparator)
        guard BookFigure.isFigure(parts[0]) else { return nil }
        return (parts[0], parts.count > 1 ? parts[1] : "", parts.count > 2 ? parts[2] : "")
    }

    // MARK: - Вырезка

    /// Кусок страницы с картинкой — с небольшим полем, не шире maxWidth точек; mono — почти без цвета (скан чёрно-белый)
    static func crop(_ page: CGImage, box: CGRect, maxWidth: Int = 1400) -> (image: CGImage, mono: Bool)? {
        let width = CGFloat(page.width), height = CGFloat(page.height)
        let padded = box.insetBy(dx: -0.008, dy: -0.006).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        // Vision считает снизу, картинка — сверху
        let rect = CGRect(x: padded.minX * width, y: (1 - padded.maxY) * height, width: padded.width * width, height: padded.height * height)
            .integral
        guard rect.width >= 8, rect.height >= 8, let piece = page.cropping(to: rect) else { return nil }
        let mono = isMono(piece)
        let scale = min(1, CGFloat(maxWidth) / CGFloat(piece.width))
        let target = CGSize(width: max(1, (CGFloat(piece.width) * scale).rounded()), height: max(1, (CGFloat(piece.height) * scale).rounded()))
        let space = mono ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
        let info = mono ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        guard let context = CGContext(data: nil, width: Int(target.width), height: Int(target.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: info) else { return nil }
        context.interpolationQuality = .high
        context.draw(piece, in: CGRect(origin: .zero, size: target))
        return context.makeImage().map { ($0, mono) }
    }

    /// Почти без цвета: проверяем каждую восьмую точку уменьшенной копии
    private static func isMono(_ image: CGImage) -> Bool {
        let side = 64
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return true }
        var colored = 0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let red = Int(pixels[index]), green = Int(pixels[index + 1]), blue = Int(pixels[index + 2])
            if max(red, green, blue) - min(red, green, blue) > 28 { colored += 1 }
        }
        return colored * 50 < side * side
    }

    // MARK: - Помощники

    private static func median(_ values: [CGFloat]) -> CGFloat? {
        guard !values.isEmpty else { return nil }
        return values.sorted()[values.count / 2]
    }

    /// Ширина обычной строки текста страницы — по длинным строкам
    private static func bodyLineWidth(_ lines: [Line]) -> CGFloat {
        median(lines.filter { $0.text.count >= 40 }.map(\.box.width)) ?? 0.7
    }

    private static func isBodyLike(_ line: Line, bodyWidth: CGFloat) -> Bool {
        line.text.count >= 40 && line.box.width >= bodyWidth * 0.75
    }

    private static func overlapsHorizontally(_ a: CGRect, _ b: CGRect) -> Bool {
        min(a.maxX, b.maxX) - max(a.minX, b.minX) > 0.3 * min(a.width, b.width)
    }

    /// Рамки, которые касаются или почти касаются, — одной рамкой
    static func merged(_ boxes: [CGRect], gap: CGFloat) -> [CGRect] {
        var result = boxes
        var changed = true
        while changed {
            changed = false
            outer: for i in result.indices {
                for j in result.indices where j > i {
                    if result[i].insetBy(dx: -gap, dy: -gap).intersects(result[j]) {
                        result[i] = result[i].union(result[j])
                        result.remove(at: j)
                        changed = true
                        break outer
                    }
                }
            }
        }
        return result
    }

    /// Расширение отмеченных клеток на radius во все стороны (квадратом): сначала по строкам, потом по столбцам
    private static func dilated(_ grid: [Bool], columns: Int, rows: Int, radius: Int) -> [Bool] {
        var horizontal = [Bool](repeating: false, count: grid.count)
        for row in 0..<rows {
            var last = -radius - 1
            // Ближайшая отмеченная клетка слева и справа — за два прохода
            for column in 0..<columns {
                if grid[row * columns + column] { last = column }
                if column - last <= radius { horizontal[row * columns + column] = true }
            }
            last = columns + radius + 1
            for column in stride(from: columns - 1, through: 0, by: -1) {
                if grid[row * columns + column] { last = column }
                if last - column <= radius { horizontal[row * columns + column] = true }
            }
        }
        var result = [Bool](repeating: false, count: grid.count)
        for column in 0..<columns {
            var last = -radius - 1
            for row in 0..<rows {
                if horizontal[row * columns + column] { last = row }
                if row - last <= radius { result[row * columns + column] = true }
            }
            last = rows + radius + 1
            for row in stride(from: rows - 1, through: 0, by: -1) {
                if horizontal[row * columns + column] { last = row }
                if last - row <= radius { result[row * columns + column] = true }
            }
        }
        return result
    }
}

/// Картинки книги во временной папке при разборе: «<номер>.jpg» и figures.json; Book.make переносит папку к книге
nonisolated final class PDFFigureWriter {
    private let folder: URL
    private var info: [Int: BookFigureInfo] = [:]

    init?() {
        folder = FileManager.default.temporaryDirectory.appending(path: "Figures-" + UUID().uuidString, directoryHint: .isDirectory)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return nil }
    }

    var count: Int { info.count }

    /// Сохранить картинку; номер — для абзаца-картинки. nil — не сохранилась или картинок уже слишком много
    func add(_ image: CGImage, mono: Bool) -> Int? {
        let id = info.count
        guard id < BookFigure.limit else { return nil }
        let url = folder.appending(path: BookFigureStore.fileName(id))
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.72] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        info[id] = BookFigureInfo(width: image.width, height: image.height, mono: mono)
        return id
    }

    /// Папка для ParsedBook.figures; без картинок — nil (и папки нет)
    func finish() -> URL? {
        guard !info.isEmpty, let data = BookFigureStore.encodedIndex(info),
              (try? data.write(to: folder.appending(path: BookFigureStore.indexName))) != nil else {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
        return folder
    }
}
