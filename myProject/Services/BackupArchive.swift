import Foundation
import zlib

/// Резервная копия со страницами комиксов и сканов: обычный ZIP, файлы в нём не сжаты — страницы уже сжаты сами.
/// Пишется и читается по частям, сотни мегабайт в памяти не лежат (ZipArchive для этого не годится: у него предел 50 МБ на файл)
nonisolated enum BackupArchive {
    struct Entry: Equatable, Sendable {
        let name: String
        /// Где в архиве начинается сам файл
        let offset: UInt64
        let size: UInt64
        let crc: UInt32
    }

    enum Source: Sendable {
        case data(Data)
        case file(URL)
    }

    enum Failure: Error, Equatable {
        /// Больше 4 ГБ — в обычный ZIP не помещается
        case tooLarge
        case damaged
    }

    /// Сама копия — тот же JSON, что и без страниц
    static let jsonName = "backup.json"
    private static let pagesFolder = "comics/"

    /// «comics/<id книги>.cbz» и .pdf
    static func pagesName(book: UUID, isScan: Bool) -> String { pagesFolder + book.uuidString + (isScan ? ".pdf" : ".cbz") }

    /// Чьи это страницы; nil — в архиве лежит что-то другое
    static func pages(_ name: String) -> (book: UUID, isScan: Bool)? {
        guard name.hasPrefix(pagesFolder) else { return nil }
        let file = name.dropFirst(pagesFolder.count)
        guard let dot = file.lastIndex(of: "."), let book = UUID(uuidString: String(file[..<dot])) else { return nil }
        switch file[dot...] {
        case ".pdf": return (book, true)
        case ".cbz": return (book, false)
        default: return nil
        }
    }

    // MARK: - Запись

    static func write(_ sources: [(name: String, source: Source)], to url: URL, date: Date = Date()) throws {
        guard FileManager.default.createFile(atPath: url.path(percentEncoded: false), contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        let time = dosTime(date)
        var position: UInt64 = 0
        var directory = Data()
        for (name, source) in sources {
            let title = Data(name.utf8)
            let start = position
            // Размер и контрольная сумма станут известны, когда файл запишется, — место под них пока пустое
            try file.write(contentsOf: number(0x0403_4B50, 4) + attributes(time) + Data(count: 12) + number(UInt64(title.count), 2) + number(0, 2) + title)
            position += 30 + UInt64(title.count)
            var crc: UInt32 = 0
            var size: UInt64 = 0
            try read(source) { part in
                crc = checksum(crc, part)
                size += UInt64(part.count)
                guard position + size < limit else { throw Failure.tooLarge }
                try file.write(contentsOf: part)
            }
            position += size
            let sizes = number(UInt64(crc), 4) + number(size, 4) + number(size, 4)
            try file.seek(toOffset: start + 14)
            try file.write(contentsOf: sizes)
            try file.seek(toOffset: position)
            // Запись в оглавлении: 0x0314 — архив из Unix, 0o100644 — обычный файл
            directory += number(0x0201_4B50, 4) + number(0x0314, 2) + attributes(time) + sizes
            directory += number(UInt64(title.count), 2) + Data(count: 8) + number(0o100644 << 16, 4) + number(start, 4) + title
        }
        guard position + UInt64(directory.count) < limit else { throw Failure.tooLarge }
        let count = number(UInt64(sources.count), 2)
        try file.write(contentsOf: directory + number(0x0605_4B50, 4) + Data(count: 4) + count + count
            + number(UInt64(directory.count), 4) + number(position, 4) + Data(count: 2))
    }

    /// Версия 2.0, имя в UTF-8, без сжатия, время
    private static func attributes(_ time: Data) -> Data { number(20, 2) + number(0x0800, 2) + number(0, 2) + time }

    private static func read(_ source: Source, _ use: (Data) throws -> Void) throws {
        switch source {
        case .data(let data):
            try use(data)
        case .file(let url):
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            try read(file, count: .max, use)
        }
    }

    /// Файл частями: прочитанная часть сразу освобождается
    private static func read(_ file: FileHandle, count: UInt64, _ use: (Data) throws -> Void) throws {
        var left = count
        while left > 0 {
            try Task.checkCancellation()
            let isOver = try autoreleasepool { () -> Bool in
                guard let part = try file.read(upToCount: Int(min(left, UInt64(chunk)))), !part.isEmpty else { return true }
                left -= UInt64(part.count)
                try use(part)
                return false
            }
            if isOver { break }
        }
        guard count == .max || left == 0 else { throw Failure.damaged }
    }

    // MARK: - Чтение

    /// ZIP начинается с «PK»; иначе это JSON
    static func isArchive(_ url: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        return (try? file.read(upToCount: 4)) == number(0x0403_4B50, 4)
    }

    /// Что лежит в архиве. Сжатых файлов и чужих архивов не понимает: копию пишет только само приложение
    static func entries(of url: URL) throws -> [Entry] {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let length = try file.seekToEnd()
        // Конец оглавления — в последних байтах, за ним может стоять только подпись до 64 КБ
        let tail = try bytes(file, at: length - min(length, 65_557), count: Int(min(length, 65_557)))
        guard let mark = tail.range(of: number(0x0605_4B50, 4), options: .backwards)?.lowerBound, tail.count - mark >= 22 else { throw Failure.damaged }
        let count = value(tail, mark + 10, 2), size = value(tail, mark + 12, 4), start = value(tail, mark + 16, 4)
        guard start + size <= length else { throw Failure.damaged }
        let directory = try bytes(file, at: start, count: Int(size))
        var entries: [Entry] = []
        var place = 0
        for _ in 0..<count {
            guard place + 46 <= directory.count, value(directory, place, 4) == 0x0201_4B50, value(directory, place + 10, 2) == 0 else { throw Failure.damaged }
            let nameLength = Int(value(directory, place + 28, 2))
            let next = place + 46 + nameLength + Int(value(directory, place + 30, 2) + value(directory, place + 32, 2))
            guard next <= directory.count else { throw Failure.damaged }
            let header = value(directory, place + 42, 4), size = value(directory, place + 24, 4)
            // Перед самим файлом — ещё один заголовок, длина его полей своя
            let local = try bytes(file, at: header, count: 30)
            guard value(local, 0, 4) == 0x0403_4B50 else { throw Failure.damaged }
            let offset = header + 30 + value(local, 26, 2) + value(local, 28, 2)
            guard offset + size <= length else { throw Failure.damaged }
            entries.append(Entry(name: String(decoding: directory[(place + 46)..<(place + 46 + nameLength)], as: UTF8.self),
                                 offset: offset, size: size, crc: UInt32(value(directory, place + 16, 4))))
            place = next
        }
        return entries
    }

    /// Файл из архива целиком — для самой копии
    static func data(_ entry: Entry, of url: URL) throws -> Data {
        var data = Data(capacity: Int(entry.size))
        try read(entry, of: url) { data += $0 }
        return data
    }

    /// Файл из архива — на диск. Прежний заменяется, только когда новый записан целиком и сошлась контрольная сумма
    static func extract(_ entry: Entry, of url: URL, to target: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let draft = target.appendingPathExtension("part")
        guard manager.createFile(atPath: draft.path(percentEncoded: false), contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        do {
            let file = try FileHandle(forWritingTo: draft)
            defer { try? file.close() }
            try read(entry, of: url) { try file.write(contentsOf: $0) }
        } catch {
            try? manager.removeItem(at: draft)
            throw error
        }
        try? manager.removeItem(at: target)
        try manager.moveItem(at: draft, to: target)
    }

    private static func read(_ entry: Entry, of url: URL, _ use: (Data) throws -> Void) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        try file.seek(toOffset: entry.offset)
        var crc: UInt32 = 0
        try read(file, count: entry.size) { part in
            crc = checksum(crc, part)
            try use(part)
        }
        guard crc == entry.crc else { throw Failure.damaged }
    }

    // MARK: - Числа

    private static let limit = UInt64(UInt32.max)
    private static let chunk = 1 << 20

    private static func bytes(_ file: FileHandle, at offset: UInt64, count: Int) throws -> Data {
        try file.seek(toOffset: offset)
        guard let data = try file.read(upToCount: count), data.count == count else { throw Failure.damaged }
        return data
    }

    /// Число младшим байтом вперёд
    private static func number(_ value: UInt64, _ count: Int) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * UInt64($0))) })
    }

    private static func value(_ data: Data, _ offset: Int, _ count: Int) -> UInt64 {
        (0..<count).reduce(0) { $0 | UInt64(data[data.startIndex + offset + $1]) << (8 * UInt64($1)) }
    }

    private static func checksum(_ crc: UInt32, _ data: Data) -> UInt32 {
        data.withUnsafeBytes { UInt32(truncatingIfNeeded: crc32(uLong(crc), $0.bindMemory(to: UInt8.self).baseAddress, uInt($0.count))) }
    }

    /// Время как в MS-DOS: с точностью до двух секунд, с 1980 года
    private static func dosTime(_ date: Date) -> Data {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let time = (parts.hour ?? 0) << 11 | (parts.minute ?? 0) << 5 | (parts.second ?? 0) / 2
        let day = max((parts.year ?? 1980) - 1980, 0) << 9 | (parts.month ?? 1) << 5 | (parts.day ?? 1)
        return number(UInt64(time), 2) + number(UInt64(day), 2)
    }
}
