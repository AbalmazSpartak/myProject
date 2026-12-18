import Foundation

/// Книги Kindle без защиты: MOBI (и AZW — тот же формат) и AZW3 (KF8).
/// Файл — база Palm: запись 0 — заголовки (PalmDOC, MOBI, EXTH с автором и обложкой), дальше — записи текста по 4 КБ,
/// сжатые PalmDOC (LZ77) или HUFF/CDIC; текст — HTML. В MOBI главы разделены <mbp:pagebreak/>,
/// в AZW3 — файлами-«скелетами» (<html>…), а после текста идут CSS и прочие «потоки» (таблица FDST), их не берём.
/// Купленные в Amazon книги зашифрованы (DRM) — их не открываем
nonisolated enum MOBIBook {
    enum Failure: Error {
        /// Книга с защитой от копирования (DRM)
        case drm
    }

    static func parse(_ data: Data, fallbackTitle: String) throws -> ParsedBook {
        let file = try PalmDatabase(data)
        let header = file.record(0)
        guard header.count >= 16 else { throw BookParser.ParseError.unreadable }
        let compression = be16(header, 0)
        let textLength = Int(be32(header, 4))
        let textRecords = Int(be16(header, 8))
        guard be16(header, 12) == 0 else { throw Failure.drm }

        // Простая книга Palm (TEXtREAd): сжатый обычный текст без заголовка MOBI
        guard file.kind == "BOOKMOBI" else {
            guard file.kind == "TEXtREAd" else { throw BookParser.ParseError.unreadable }
            let text = try decompressedText(file, records: textRecords, compression: compression, extraFlags: 0, huffman: nil)
            return try BookParser.parseText(Data(text.prefix(textLength)), title: fallbackTitle)
        }

        guard header.count >= 132, ascii(header, 16, 4) == "MOBI" else { throw BookParser.ParseError.unreadable }
        let headerLength = Int(be32(header, 20))
        let encoding = be32(header, 28)
        let version = be32(header, 36)
        let extraFlags = version >= 5 && headerLength >= 0xE4 && header.count >= 0xF4 ? Int(be16(header, 0xF2)) : 0
        let huffman = compression == 17480 ? (Int(be32(header, 112)), Int(be32(header, 116))) : nil
        let exth = be32(header, 128) & 0x40 != 0 ? EXTH(header, at: 16 + headerLength) : EXTH()

        var raw = try decompressedText(file, records: textRecords, compression: compression, extraFlags: extraFlags, huffman: huffman)
        if raw.count > textLength { raw.removeLast(raw.count - textLength) }
        // AZW3 (KF8): текст — первый поток из FDST, остальные (CSS, SVG) — не текст книги
        if version >= 8, header.count >= 0xC4, let flow = firstFlow(file, record: Int(be32(header, 0xC0))), flow < raw.count {
            raw.removeLast(raw.count - flow)
        }
        let html = encoding == 1252 ? (String(data: Data(raw), encoding: .windowsCP1252) ?? String(decoding: raw, as: UTF8.self))
                                    : String(decoding: raw, as: UTF8.self)

        let pattern = version >= 8 ? "<html\\b" : "<mbp:pagebreak\\b"
        var files = pieces(version >= 8 ? html : headingsFromFontSize(html), before: pattern)
        if files.count < 2 { files = HTMLText.sections(html) }
        let chapters = BookParser.splitByHeadings(BookParser.htmlChapters(files))
        guard !chapters.isEmpty else { throw BookParser.ParseError.empty }

        let fullName: String? = {
            let offset = Int(be32(header, 84)), length = Int(be32(header, 88))
            guard length > 0, offset >= 0, offset + length <= header.count else { return nil }
            return String(decoding: header[(header.startIndex + offset)..<(header.startIndex + offset + length)], as: UTF8.self)
        }()
        let title = [exth.strings[503]?.first, fullName].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? fallbackTitle
        let author = (exth.strings[100] ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
        let firstImage = Int(be32(header, 108))
        let cover = [exth.numbers[201], exth.numbers[202]].compactMap { $0 }
            .lazy.map { file.record(firstImage + Int($0)) }.first(where: isImage).map { Data($0) }
        return ParsedBook(title: HTMLText.decoded(title), author: HTMLText.decoded(author), cover: cover, chapters: chapters,
                          format: version >= 8 ? "AZW3" : "MOBI", metadata: exth.metadata)
    }

    // MARK: - Текст

    private static func decompressedText(_ file: PalmDatabase, records: Int, compression: UInt16, extraFlags: Int,
                                         huffman: (offset: Int, count: Int)?) throws -> [UInt8] {
        var decoder: HuffCDIC?
        switch compression {
        case 1, 2: break
        case 17480:
            guard let huffman, huffman.count >= 2,
                  let huff = HuffCDIC(huff: file.record(huffman.offset),
                                      cdics: (1..<huffman.count).map { file.record(huffman.offset + $0) }) else {
                throw BookParser.ParseError.unreadable
            }
            decoder = huff
        default:
            throw BookParser.ParseError.unreadable
        }
        guard records > 0, records < file.count else { throw BookParser.ParseError.unreadable }
        var text: [UInt8] = []
        for index in 1...records {
            let record = file.record(index)
            let body = Array(record.prefix(max(0, record.count - trailingSize(record, flags: extraFlags))))
            switch compression {
            case 1: text += body
            case 2: text += palmDOC(body)
            default: text += decoder?.unpack(body) ?? []
            }
        }
        return text
    }

    /// PalmDOC (LZ77): байт 1–8 — столько байт как есть; 0x80–0xBF — пара байт «назад на d, взять n»;
    /// 0xC0–0xFF — пробел и буква; остальное — сам байт
    static func palmDOC(_ input: [UInt8]) -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(input.count * 2)
        var index = 0
        while index < input.count {
            let byte = input[index]
            index += 1
            switch byte {
            case 0x01...0x08:
                let end = min(index + Int(byte), input.count)
                output += input[index..<end]
                index = end
            case 0x80...0xBF:
                guard index < input.count else { break }
                let pair = (Int(byte) << 8 | Int(input[index])) & 0x3FFF
                index += 1
                let distance = pair >> 3, length = (pair & 7) + 3
                guard distance > 0, distance <= output.count else { continue }
                // Копия может перекрываться с тем, что дописываем: берём байт за байтом
                let start = output.count - distance
                for offset in 0..<length { output.append(output[start + offset]) }
            case 0xC0...0xFF:
                output.append(0x20)
                output.append(byte ^ 0x80)
            default:
                output.append(byte)
            }
        }
        return output
    }

    /// Служебные данные в конце записи текста (флаги из заголовка MOBI): каждый бит, кроме нулевого, — запись с длиной,
    /// записанной с конца по 7 бит; нулевой бит — хвост многобайтной буквы (1–4 байта)
    static func trailingSize(_ record: ArraySlice<UInt8>, flags: Int) -> Int {
        var size = 0
        var bits = flags >> 1
        while bits != 0 {
            if bits & 1 != 0 { size += trailingEntrySize(record, end: record.count - size) }
            bits >>= 1
        }
        if flags & 1 != 0, record.count - size - 1 >= 0 {
            size += Int(record[record.startIndex + record.count - size - 1] & 0x3) + 1
        }
        return min(size, record.count)
    }

    private static func trailingEntrySize(_ record: ArraySlice<UInt8>, end: Int) -> Int {
        var result = 0, shift = 0, position = end
        while position > 0 {
            let byte = record[record.startIndex + position - 1]
            result |= Int(byte & 0x7F) << shift
            shift += 7
            position -= 1
            if byte & 0x80 != 0 || shift >= 28 { break }
        }
        return result
    }

    /// Конец первого потока KF8 по таблице FDST; nil — таблицы нет
    private static func firstFlow(_ file: PalmDatabase, record: Int) -> Int? {
        let fdst = file.record(record)
        guard fdst.count >= 20, ascii(fdst, 0, 4) == "FDST" else { return nil }
        let start = Int(be32(fdst, 4))
        guard be32(fdst, 8) >= 1, start + 8 <= fdst.count else { return nil }
        return Int(be32(fdst, start + 4))
    }

    private static let largeFontParagraph = try! NSRegularExpression(
        pattern: "<p\\b[^>]*>\\s*((?:<font\\s+size\\s*=\\s*[\"']?(?:[5-7]|\\+[2-4])[\"']?[^>]*>[^<]*</font>\\s*(?:<br\\s*/?>\\s*(?:</br>)?\\s*)?)+)</p>",
        options: .caseInsensitive)

    /// Старый MOBI (KindleGen, Calibre) пишет заголовок не <h2>, а абзацем крупным шрифтом:
    /// <p><font size="7">CHAPTER I.</font><br></br><font size="7">Down the Rabbit-Hole</font></p> → <h2>CHAPTER I. Down the Rabbit-Hole</h2>
    static func headingsFromFontSize(_ html: String) -> String {
        let source = html as NSString
        var result = ""
        var last = 0
        for match in largeFontParagraph.matches(in: html, range: NSRange(location: 0, length: source.length)) {
            result += source.substring(with: NSRange(location: last, length: match.range.location - last))
            // Строки заголовка: «Глава 1» + «Начало» → «Глава 1. Начало»; после знака препинания — просто пробел
            let parts = source.substring(with: match.range(at: 1))
                .replacingOccurrences(of: "<br\\s*/?>(?:</br>)?", with: "\u{1}", options: [.regularExpression, .caseInsensitive])
                .components(separatedBy: "\u{1}")
                .map { HTMLText.plain($0).replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            var heading = ""
            for part in parts {
                if let end = heading.last { heading += end.isLetter || end.isNumber ? ". " : " " }
                heading += part
            }
            let escaped = heading.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            result += "<h2>" + escaped + "</h2>"
            last = NSMaxRange(match.range)
        }
        result += source.substring(from: last)
        return result
    }

    /// Куски текста перед каждым совпадением (первый кусок — до первого совпадения)
    private static func pieces(_ text: String, before pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [text] }
        let cuts = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text)?.lowerBound }
        var result: [String] = []
        var from = text.startIndex
        for cut in cuts where cut > from {
            result.append(String(text[from..<cut]))
            from = cut
        }
        result.append(String(text[from...]))
        return result
    }

    private static func isImage(_ bytes: ArraySlice<UInt8>) -> Bool {
        let head = Array(bytes.prefix(4))
        return head.starts(with: [0xFF, 0xD8]) || head.starts(with: [0x89, 0x50, 0x4E, 0x47]) || head.starts(with: [0x47, 0x49, 0x46])
    }

    // MARK: - Числа в файле (старший байт первым)

    static func be16(_ bytes: ArraySlice<UInt8>, _ offset: Int) -> UInt16 {
        let start = bytes.startIndex + offset
        guard offset >= 0, start + 2 <= bytes.endIndex else { return 0 }
        return UInt16(bytes[start]) << 8 | UInt16(bytes[start + 1])
    }

    static func be32(_ bytes: ArraySlice<UInt8>, _ offset: Int) -> UInt32 {
        UInt32(be16(bytes, offset)) << 16 | UInt32(be16(bytes, offset + 2))
    }

    private static func ascii(_ bytes: ArraySlice<UInt8>, _ offset: Int, _ length: Int) -> String {
        let start = bytes.startIndex + offset
        guard start + length <= bytes.endIndex else { return "" }
        return String(decoding: bytes[start..<(start + length)], as: UTF8.self)
    }
}

/// База Palm: заголовок 78 байт, список записей (смещение, флаги), записи подряд до конца файла
nonisolated struct PalmDatabase {
    /// Тип и создатель: «BOOKMOBI» — MOBI/AZW/AZW3, «TEXtREAd» — простой текст PalmDOC
    let kind: String
    private let bytes: [UInt8]
    private let offsets: [Int]

    init(_ data: Data) throws {
        let bytes = [UInt8](data)
        guard bytes.count >= 86 else { throw BookParser.ParseError.unreadable }
        let all = bytes[...]
        let count = Int(MOBIBook.be16(all, 76))
        guard count > 0, 78 + count * 8 <= bytes.count else { throw BookParser.ParseError.unreadable }
        let offsets = (0..<count).map { Int(MOBIBook.be32(all, 78 + $0 * 8)) }
        guard zip(offsets, offsets.dropFirst()).allSatisfy({ $0 <= $1 }), let last = offsets.last, last <= bytes.count else {
            throw BookParser.ParseError.unreadable
        }
        kind = String(decoding: bytes[60..<68], as: UTF8.self)
        self.bytes = bytes
        self.offsets = offsets
    }

    var count: Int { offsets.count }

    /// Запись по номеру; нет такой — пусто
    func record(_ index: Int) -> ArraySlice<UInt8> {
        guard offsets.indices.contains(index) else { return [] }
        let end = index + 1 < offsets.count ? offsets[index + 1] : bytes.count
        return bytes[offsets[index]..<end]
    }
}

/// EXTH — дополнительные сведения MOBI: 100 — автор, 503 — название, 201/202 — номер картинки обложки/миниатюры;
/// 101 — издатель, 103 — описание, 104 — ISBN, 105 — темы, 106 — дата издания
nonisolated struct EXTH {
    var strings: [UInt32: [String]] = [:]
    var numbers: [UInt32: UInt32] = [:]

    var metadata: BookMetadata {
        func first(_ type: UInt32) -> String {
            HTMLText.decoded(strings[type]?.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "")
        }
        var result = BookMetadata()
        result.publisher = first(101)
        result.summary = BookMetadata.summary(fromHTML: first(103))
        result.isbn = BookMetadata.isbn(from: first(104)) ?? ""
        result.subjects = (strings[105] ?? []).map(HTMLText.decoded).flatMap(BookMetadata.subjects(from:))
        result.published = first(106)
        return result.cleaned
    }

    init() {}

    init(_ header: ArraySlice<UInt8>, at offset: Int) {
        guard offset + 12 <= header.count,
              MOBIBook.be32(header, offset) == 0x4558_5448 else { return } // «EXTH»
        let count = Int(MOBIBook.be32(header, offset + 8))
        var position = offset + 12
        for _ in 0..<count {
            let type = MOBIBook.be32(header, position)
            let length = Int(MOBIBook.be32(header, position + 4))
            guard length >= 8, position + length <= header.count else { return }
            let start = header.startIndex + position + 8
            let value = header[start..<(header.startIndex + position + length)]
            strings[type, default: []].append(String(decoding: value, as: UTF8.self))
            if value.count == 4 { numbers[type] = MOBIBook.be32(value, 0) }
            position += length
        }
    }
}

/// Сжатие HUFF/CDIC (книги из Amazon): код Хаффмана → номер фразы в словарях CDIC; фраза сама может быть сжата
nonisolated struct HuffCDIC {
    private struct Code {
        let length: Int
        let terminal: Bool
        let max: UInt64
    }

    private let table: [Code]
    private let minCodes: [UInt64]
    private let maxCodes: [UInt64]
    /// Фраза и признак «уже распакована»; nil — сейчас распаковывается (защита от зацикливания в испорченном файле)
    private var phrases: [(bytes: [UInt8], ready: Bool)?] = []

    init?(huff: ArraySlice<UInt8>, cdics: [ArraySlice<UInt8>]) {
        guard huff.count >= 24, MOBIBook.be32(huff, 0) == 0x4855_4646, MOBIBook.be32(huff, 4) == 24 else { return nil } // «HUFF»
        let tableOffset = Int(MOBIBook.be32(huff, 8)), limitsOffset = Int(MOBIBook.be32(huff, 12))
        guard tableOffset + 256 * 4 <= huff.count, limitsOffset + 64 * 4 <= huff.count else { return nil }
        var table: [Code] = []
        for index in 0..<256 {
            let value = MOBIBook.be32(huff, tableOffset + index * 4)
            let length = Int(value & 0x1F)
            guard length > 0 else { return nil }
            table.append(Code(length: length, terminal: value & 0x80 != 0,
                              max: ((UInt64(value >> 8) + 1) << UInt64(32 - length)) - 1))
        }
        var minCodes: [UInt64] = [0], maxCodes: [UInt64] = [(1 << 32) - 1]
        for length in 1...32 {
            let low = UInt64(MOBIBook.be32(huff, limitsOffset + (length - 1) * 8))
            let high = UInt64(MOBIBook.be32(huff, limitsOffset + (length - 1) * 8 + 4))
            minCodes.append(low << UInt64(32 - length))
            maxCodes.append(((high + 1) << UInt64(32 - length)) - 1)
        }
        self.table = table
        self.minCodes = minCodes
        self.maxCodes = maxCodes
        for cdic in cdics {
            guard cdic.count >= 16, MOBIBook.be32(cdic, 0) == 0x4344_4943, MOBIBook.be32(cdic, 4) == 16 else { return nil } // «CDIC»
            let total = Int(MOBIBook.be32(cdic, 8)), bits = Int(MOBIBook.be32(cdic, 12))
            guard bits < 32 else { return nil }
            let count = min(1 << bits, total - phrases.count)
            guard count >= 0 else { return nil }
            for index in 0..<count {
                let offset = Int(MOBIBook.be16(cdic, 16 + index * 2))
                let header = Int(MOBIBook.be16(cdic, 16 + offset))
                let start = cdic.startIndex + 18 + offset
                let end = min(start + (header & 0x7FFF), cdic.endIndex)
                phrases.append(start <= end ? (Array(cdic[start..<end]), header & 0x8000 != 0) : ([], true))
            }
        }
    }

    mutating func unpack(_ data: [UInt8]) -> [UInt8] {
        var bitsLeft = data.count * 8
        let padded = data + [UInt8](repeating: 0, count: 8)
        var position = 0
        var window = Self.be64(padded, position)
        var shift = 32
        var output: [UInt8] = []
        while true {
            if shift <= 0 {
                position += 4
                window = Self.be64(padded, position)
                shift += 32
            }
            let code = (window >> UInt64(shift)) & 0xFFFF_FFFF
            let entry = table[Int(code >> 24)]
            var length = entry.length
            var max = entry.max
            if !entry.terminal {
                while length < 32, code < minCodes[length] { length += 1 }
                max = maxCodes[length]
            }
            shift -= length
            bitsLeft -= length
            guard bitsLeft >= 0, max >= code else { break }
            let index = Int((max - code) >> UInt64(32 - length))
            guard phrases.indices.contains(index), let phrase = phrases[index] else { break }
            if phrase.ready {
                output += phrase.bytes
            } else {
                phrases[index] = nil
                let expanded = unpack(phrase.bytes)
                phrases[index] = (expanded, true)
                output += expanded
            }
        }
        return output
    }

    private static func be64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        guard offset + 8 <= bytes.count else { return 0 }
        return bytes[offset..<(offset + 8)].reduce(0) { $0 << 8 | UInt64($1) }
    }
}
