import CoreGraphics
import Foundation

/// Буквица — крупная первая буква абзаца высотой в 2–4 строки у левого края страницы. Vision теряет её («— ольшинство»),
/// а строки рядом с ней на iPhone читает кашей. Буквицу уменьшаем до заглавной обычного текста, ставим перед остатком
/// слова в первой строке и распознаём страницу ещё раз («Большинство»). Отдельно одну крупную букву Vision не читает
nonisolated enum PDFDropCap {
    /// Серая копия страницы: яркость точек построчно, первая строка — верх страницы
    struct Gray: Sendable {
        let width: Int
        let height: Int
        var pixels: [UInt8]

        init(width: Int, height: Int, pixels: [UInt8]) {
            self.width = width
            self.height = height
            self.pixels = pixels
        }

        init?(image: CGImage) {
            let width = image.width, height = image.height
            guard width > 0, height > 0 else { return nil }
            var pixels = [UInt8](repeating: 255, count: width * height)
            let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { return nil }
            self.init(width: width, height: height, pixels: pixels)
        }

        /// Кусок (точки, от верха страницы) — картинкой для Vision
        func image(columns: Range<Int>? = nil, rows: Range<Int>? = nil) -> CGImage? {
            let columns = columns ?? 0..<width, rows = rows ?? 0..<height
            guard !columns.isEmpty, !rows.isEmpty else { return nil }
            var bytes = [UInt8]()
            bytes.reserveCapacity(columns.count * rows.count)
            for row in rows { bytes += pixels[(row * width + columns.lowerBound)..<(row * width + columns.upperBound)] }
            guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
            return CGImage(width: columns.count, height: rows.count, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: columns.count,
                           space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
    }

    /// Найденная буквица: рамка (доли страницы, отсчёт снизу, как у Vision), её точки, их столбцы и ряды,
    /// порог краски и шаг строк в точках
    struct Found: Sendable {
        var box: CGRect
        var points: [Int]
        var columns: Range<Int>
        var rows: Range<Int>
        var dark: UInt8
        var step: CGFloat
    }

    /// Буквица у левого края: одно пятно краски выше полутора шагов строк (и не выше четырёх с половиной), шириной
    /// с крупную букву, и справа от него — хотя бы две строки текста почти во всю ширину, верхняя — вровень с ним.
    /// Заголовок крупным шрифтом (одна строка рядом), рамка схемы (слишком большая) и вертикальная линейка (узкая) — не буквица
    static func find(_ gray: Gray, lines: [PDFFigures.Line]) -> Found? {
        let body = lines.filter { $0.box.width >= 0.4 }.sorted { $0.box.midY > $1.box.midY }
        guard body.count >= 3 else { return nil }
        let steps = zip(body, body.dropFirst()).map { $0.box.midY - $1.box.midY }.filter { $0 > 0.003 && $0 < 0.08 }.sorted()
        guard !steps.isEmpty else { return nil }
        let step = steps[steps.count / 2]
        let starts = body.filter { $0.box.width >= 0.6 }.map(\.box.minX).sorted()
        // Левый край текста — по строкам с самым малым отступом (на странице бывает много строк с отступом: списки, формулы)
        let margin = starts.isEmpty ? (body.map(\.box.minX).min() ?? 0) : starts[starts.count / 5]
        let width = gray.width, height = gray.height
        let stepPixels = step * CGFloat(height)
        let firstColumn = max(0, Int((margin - 0.03) * CGFloat(width))), lastColumn = min(width, Int((margin + 0.04) * CGFloat(width)))
        guard firstColumn < lastColumn else { return nil }
        // Краска — темнее половины яркости бумаги (бумага — почти самая светлая точка полосы у края)
        var levels = [Int](repeating: 0, count: 256)
        for row in stride(from: 0, to: height, by: 4) {
            for column in stride(from: firstColumn, to: lastColumn, by: 2) { levels[Int(gray.pixels[row * width + column])] += 1 }
        }
        let total = levels.reduce(0, +)
        var paper = 255, counted = 0
        for level in (0..<256).reversed() {
            counted += levels[level]
            if counted * 10 >= total { paper = level; break }
        }
        let dark = UInt8(max(30, min(200, paper * 55 / 100)))
        let maxHeight = Int(stepPixels * 4.6), maxWidth = width * 15 / 100
        var visited = [Bool](repeating: false, count: width * height)
        var stack: [Int] = []
        for row in 0..<height {
            for column in firstColumn..<lastColumn {
                let start = row * width + column
                guard !visited[start], gray.pixels[start] < dark else { continue }
                // Пятно краски (соседи и по диагонали); очень большое (рамка схемы, таблица) дальше не собираем
                var points: [Int] = [], tooBig = false
                var minX = column, maxX = column, minY = row, maxY = row
                visited[start] = true
                stack = [start]
                while let point = stack.popLast() {
                    let x = point % width, y = point / width
                    if !tooBig { points.append(point) }
                    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                    if maxY - minY > maxHeight || maxX - minX > width / 2 { tooBig = true }
                    for dy in -1...1 {
                        let ny = y + dy
                        guard ny >= 0, ny < height else { continue }
                        for dx in -1...1 where dx != 0 || dy != 0 {
                            let nx = x + dx
                            guard nx >= 0, nx < width else { continue }
                            let next = ny * width + nx
                            if !visited[next], gray.pixels[next] < dark { visited[next] = true; stack.append(next) }
                        }
                    }
                }
                guard !tooBig, CGFloat(maxY - minY + 1) >= stepPixels * 1.5 else { continue }
                // Буквица слиплась с первой буквой текста (скан жирный) — пятно шире, чем высокое: оставляем её столбцы
                if maxX - minX + 1 > maxWidth || (maxX - minX + 1) * 10 > (maxY - minY + 1) * 13 {
                    guard let tall = leftTall(points, width: width, from: minX, to: maxX, step: stepPixels) else { continue }
                    points = tall
                    minX = points.map { $0 % width }.min() ?? minX; maxX = points.map { $0 % width }.max() ?? maxX
                    minY = points.map { $0 / width }.min() ?? minY; maxY = points.map { $0 / width }.max() ?? maxY
                }
                let spotHeight = maxY - minY + 1, spotWidth = maxX - minX + 1
                guard CGFloat(spotHeight) >= stepPixels * 1.5, CGFloat(spotWidth) >= stepPixels * 0.7, spotWidth <= maxWidth else { continue }
                let box = CGRect(x: CGFloat(minX) / CGFloat(width), y: 1 - CGFloat(maxY + 1) / CGFloat(height),
                                 width: CGFloat(spotWidth) / CGFloat(width), height: CGFloat(spotHeight) / CGFloat(height))
                // Справа — строки текста, которые она обнимает по высоте: по краске (распознанным строкам рядом с буквицей
                // верить нельзя — Vision то пропускает их, то склеивает с ней). Но если Vision что-то рядом нашёл,
                // хоть одна строка должна быть обычной ширины, а не подписью схемы
                guard inkLines(gray, right: maxX + 1, rows: minY..<(maxY + 1), dark: dark, step: stepPixels) >= 2 else { continue }
                let overlapping = lines.filter { line in
                    let overlap = min(line.box.maxY, box.maxY) - max(line.box.minY, box.minY)
                    return line.box.maxX > box.maxX + 0.05 && overlap >= min(line.box.height, box.height) * 0.4
                }
                guard overlapping.isEmpty || overlapping.contains(where: { $0.box.width >= 0.5 }) else { continue }
                return Found(box: box, points: points, columns: minX..<(maxX + 1), rows: minY..<(maxY + 1), dark: dark, step: stepPixels)
            }
        }
        return nil
    }

    /// Пятно, слипшееся с текстом справа: столбцы от левого края, пока пятно в столбце выше шага строки
    /// (у буквы текста, даже «ф», оно ниже). nil — такого края нет
    private static func leftTall(_ points: [Int], width: Int, from minX: Int, to maxX: Int, step: CGFloat) -> [Int]? {
        var tops = [Int](repeating: Int.max, count: maxX - minX + 1), bottoms = [Int](repeating: -1, count: maxX - minX + 1)
        for point in points {
            let x = point % width - minX, y = point / width
            tops[x] = min(tops[x], y)
            bottoms[x] = max(bottoms[x], y)
        }
        let tall = Int(step * 0.9), start = Int(step * 0.5)
        guard start < tops.count, let cut = (start..<tops.count).first(where: { bottoms[$0] - tops[$0] + 1 < tall }) else { return nil }
        return points.filter { $0 % width - minX < cut }
    }

    /// Сколько строк текста справа от пятна (столбцы от right): полос, где краски много (строчные буквы),
    /// и почти по всей ширине (в 14 из 20 кусков); верхняя — вровень с верхом пятна. Подписи схемы — короткие, не в счёт
    static func inkLines(_ gray: Gray, right: Int, rows: Range<Int>, dark: UInt8, step: CGFloat) -> Int {
        let width = gray.width
        let left = min(width, right + width / 100), end = min(width, right + width * 41 / 100)
        let first = max(0, rows.lowerBound - Int(step * 0.3)), last = min(gray.height, rows.upperBound + Int(step * 0.3))
        guard end - left >= 20, first < last else { return 0 }
        let ink = (first..<last).map { row in (left..<end).reduce(0) { $0 + (gray.pixels[row * width + $1] < dark ? 1 : 0) } }
        guard let most = ink.max(), most > 0 else { return 0 }
        // Полосы рядов с краской
        var bands: [Range<Int>] = [], bandStart: Int?
        for (offset, count) in ink.enumerated() {
            if count * 100 >= most * 15 {
                if bandStart == nil { bandStart = offset }
            } else if let begin = bandStart {
                bands.append((first + begin)..<(first + offset))
                bandStart = nil
            }
        }
        if let begin = bandStart { bands.append((first + begin)..<last) }
        let chunk = (end - left) / 20
        let lines = bands.filter { band in
            CGFloat(band.count) >= step * 0.3 && (0..<20).filter { piece in
                band.contains { row in ((left + piece * chunk)..<(left + (piece + 1) * chunk)).contains { gray.pixels[row * width + $0] < dark } }
            }.count >= 14
        }
        guard let top = lines.first, CGFloat(abs(top.lowerBound - rows.lowerBound)) < step * 0.5 else { return 0 }
        return lines.count
    }

    /// Строки страницы с буквицей, распознанные заново (recognize — распознавание Vision). nil — буквицы нет (или не вышло)
    static func fixed(image: CGImage, lines: [PDFFigures.Line], recognize: (CGImage) -> [PDFFigures.Line]) -> [PDFFigures.Line]? {
        guard let gray = Gray(image: image), let cap = find(gray, lines: lines) else { return nil }
        func firstLine(_ lines: [PDFFigures.Line]) -> Int? {
            lines.indices.filter { index in
                let box = lines[index].box
                return box.maxY > cap.box.maxY - cap.step / CGFloat(gray.height) / 2 && box.minY < cap.box.maxY && box.maxX > cap.box.maxX + 0.05
            }.max { lines[$0].box.maxY < lines[$1].box.maxY }
        }
        // Цифру («1 октября») Vision и так читает верно, а уменьшенную — отдельной строкой, как номер страницы: не трогаем
        if let index = firstLine(lines), lines[index].text.first?.isNumber == true { return nil }
        guard let page = composed(gray, cap: cap) else { return nil }
        var again = recognize(page)
        guard !again.isEmpty else { return nil }
        guard let first = firstLine(again), let letter = again[first].text.first else { return again }
        if !wordLetters.contains(letter) {
            // «Э та книга»: буква, которая не бывает словом сама по себе, — к остатку слова
            if let match = again[first].text.range(of: "^\\p{Lu} (?=\\p{Ll})", options: .regularExpression) {
                again[first].text.replaceSubrange(match, with: String(letter))
            }
        } else if again[first].text.range(of: "^\\p{Lu}\\p{Ll}", options: .regularExpression) != nil {
            // «Вглаве» — «В главе» или «Вопрос»: по картинке не понять, решит словарь книги (withSpacedDropCaps)
            again[first].text = mark + again[first].text
        }
        return again
    }

    /// Буквы, которые бывают словом сами по себе («В главе», «С этой», «A few»)
    static let wordLetters: Set<Character> = ["А", "В", "И", "К", "О", "С", "У", "Я", "A", "I"]

    /// Невидимый знак перед строкой, которую начинает такая буквица; снимает withSpacedDropCaps
    static let mark = "\u{2064}"

    /// Тексты страниц книги: после буквицы-слова — пробел, если слитное слово больше в книге не встречается,
    /// а остаток — встречается («Вглаве» → «В главе», «Вопрос» остаётся); знак — долой
    static func withSpacedDropCaps(_ texts: [String]) -> [String] {
        guard texts.contains(where: { $0.contains(mark) }) else { return texts }
        var counts: [String: Int] = [:]
        for text in texts {
            for word in text.lowercased().split(whereSeparator: { !$0.isLetter }) { counts[String(word), default: 0] += 1 }
        }
        return texts.map { text in
            guard text.contains(mark) else { return text }
            var result = ""
            for (index, piece) in text.components(separatedBy: mark).enumerated() {
                guard index > 0 else { result = piece; continue }
                let word = piece.prefix { $0.isLetter }.lowercased()
                if word.count >= 3, counts[word, default: 0] <= 1, counts[String(word.dropFirst()), default: 0] >= 1, let letter = piece.first {
                    result += String(letter) + " " + piece.dropFirst()
                } else {
                    result += piece
                }
            }
            return result
        }
    }

    /// Страница без буквицы, с её уменьшенной копией перед остатком слова (если место для неё нашлось). nil — буквицы нет
    static func composed(_ gray: Gray, cap: Found) -> CGImage? {
        var gray = gray
        // Сама буква — только её точки, вокруг белое
        var letter = Gray(width: cap.columns.count, height: cap.rows.count, pixels: [UInt8](repeating: 255, count: cap.columns.count * cap.rows.count))
        for point in cap.points {
            letter.pixels[(point / gray.width - cap.rows.lowerBound) * letter.width + point % gray.width - cap.columns.lowerBound] = gray.pixels[point]
        }
        // Закрашиваем с запасом в 2 точки: серые края буквы светлее порога краски, иначе остаётся бледный контур
        for point in cap.points {
            let x = point % gray.width, y = point / gray.width
            for row in max(0, y - 2)...min(gray.height - 1, y + 2) {
                for column in max(0, x - 2)...min(gray.width - 1, x + 2) { gray.pixels[row * gray.width + column] = 255 }
            }
        }
        guard let masked = gray.image() else { return nil }
        return place(cap, in: gray).flatMap { rect in letter.image().flatMap { drawn($0, at: rect, over: masked) } } ?? masked
    }

    /// Куда поставить уменьшенную буквицу (точки, от верха страницы): верх буквицы — вровень с верхом заглавных первой строки,
    /// низ — на n-й строке; значит, её высота — (n − 1) шагов строк и ещё высота заглавной (около двух третей шага).
    /// Копия высотой с заглавную стоит на первой строке вплотную перед первой буквой текста
    static func place(_ cap: Found, in gray: Gray) -> CGRect? {
        let rows = CGFloat(cap.rows.count), step = cap.step
        let spanned = max(2, ((rows - step * 0.65) / step).rounded() + 1)
        let letterHeight = rows - (spanned - 1) * step
        guard letterHeight >= step * 0.4, letterHeight <= step else { return nil }
        let width = gray.width, top = cap.rows.lowerBound, baseline = min(gray.height, top + Int(letterHeight.rounded()))
        let left = cap.columns.upperBound, right = min(width, left + width / 4)
        guard left < right, top < baseline, let textStart = (left..<right).first(where: { column in
            (top..<baseline).contains { gray.pixels[$0 * width + column] < cap.dark }
        }) else { return nil }
        let letterWidth = letterHeight * CGFloat(cap.columns.count) / rows
        let x = CGFloat(textStart) - max(1, letterHeight * 0.08) - letterWidth
        guard x >= 0 else { return nil }
        return CGRect(x: x, y: CGFloat(top), width: letterWidth, height: letterHeight)
    }

    /// Страница с буквой поверх (rect — точки от верха страницы)
    private static func drawn(_ letter: CGImage, at rect: CGRect, over page: CGImage) -> CGImage? {
        let width = page.width, height = page.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.draw(page, in: CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.setBlendMode(.multiply)
        context.draw(letter, in: CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height))
        return context.makeImage()
    }
}
