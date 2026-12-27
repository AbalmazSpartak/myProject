import AVFoundation

/// Записанная озвучка главы: звук предложений подряд (AAC) и где какое предложение, чтобы читалка подсвечивала его при воспроизведении
nonisolated struct AudiobookChapter: Codable, Sendable {
    struct Word: Codable, Sendable {
        let time: Double
        let location: Int
        let length: Int
    }

    /// Одно предложение: куда оно попадает в абзаце, где его звук в файле и какие паузы вокруг (в файл они не пишутся)
    struct Segment: Codable, Sendable {
        let paragraph: Int
        let location: Int
        let length: Int
        /// Номер первого кадра звука в файле
        let start: Int
        let frames: Int
        let before: Double
        let after: Double
        let words: [Word]
    }

    let rate: Double
    /// Сколько было абзацев в главе при записи: изменился текст — запись не подходит
    let paragraphCount: Int
    let segments: [Segment]
    /// Во сколько раз быстрее обычного говорил голос при записи; nil — записана до 2026-12-28, тогда скорость зависела
    /// от бегунка в настройках (BookSpeed.oldRecordingSpeed)
    var speed: Double?
}

/// Начатая, ещё не готовая глава: звук готовых предложений подряд (PCM 16 бит, chNNNN.part.pcm) и журнал (chNNNN.part.jsonl):
/// первая строка — с какими настройками пишется глава, дальше по строке на каждое готовое предложение.
/// После перерыва (остановили запись, приложение закрылось, сбой) запись продолжается со следующего предложения, а не с начала главы.
/// Когда глава дописана, звук сжимается в AAC (encode) — файлы начатой главы удаляются
nonisolated struct AudiobookDraft: Sendable {
    /// Поменялся формат файлов — старые начатые главы пишутся заново
    static let version = 1

    /// С чем пишется глава: текст или скорость стали другими — начатое не подходит
    struct Header: Codable, Equatable, Sendable {
        let version: Int
        let paragraphCount: Int
        /// Длина текста главы в знаках: правку текста без смены числа абзацев тоже видно
        let textLength: Int
        let speed: Float
        /// Частота звука голоса, кадров в секунду
        let rate: Double

        init(paragraphCount: Int, textLength: Int, speed: Float, rate: Double) {
            version = AudiobookDraft.version
            self.paragraphCount = paragraphCount
            self.textLength = textLength
            self.speed = speed
            self.rate = rate
        }

        func fits(paragraphCount: Int, textLength: Int, speed: Float) -> Bool {
            version == AudiobookDraft.version && self.paragraphCount == paragraphCount
                && self.textLength == textLength && self.speed == speed
        }
    }

    /// Готовое предложение: какой это кусок абзаца (с какого продолжать) и где его звук
    struct Entry: Codable, Sendable {
        let piece: Int
        let segment: AudiobookChapter.Segment
    }

    let header: Header
    private(set) var entries: [Entry] = []

    /// Сколько кадров звука уже записано
    var frames: Int { entries.last.map { $0.segment.start + $0.segment.frames } ?? 0 }
    var segments: [AudiobookChapter.Segment] { entries.map(\.segment) }

    /// С какого куска продолжать: номер абзаца и номер куска в нём (кусков в абзаце может уже не остаться — тогда со следующего)
    var next: Place {
        guard let last = entries.last else { return Place(paragraph: 0, piece: 0) }
        return Place(paragraph: last.segment.paragraph, piece: last.piece + 1)
    }

    struct Place: Equatable, Sendable {
        let paragraph: Int
        let piece: Int

        /// Этот кусок записан раньше места продолжения — пропустить
        func passed(paragraph: Int, piece: Int) -> Bool {
            paragraph < self.paragraph || (paragraph == self.paragraph && piece < self.piece)
        }
    }

    mutating func append(_ entry: Entry) {
        entries.append(entry)
    }

    // MARK: - Журнал

    /// Начатая глава из журнала. Оборванная или испорченная строка (запись прервалась на ней) и всё после неё отбрасываются,
    /// как и предложения, чей звук не успел попасть в файл (availableFrames — сколько кадров в нём лежит)
    static func parse(_ data: Data, availableFrames: Int) -> AudiobookDraft? {
        let lines = data.split(separator: UInt8(ascii: "\n"))
        let decoder = JSONDecoder()
        guard let first = lines.first, let header = try? decoder.decode(Header.self, from: Data(first)) else { return nil }
        var draft = AudiobookDraft(header: header)
        for line in lines.dropFirst() {
            guard let entry = try? decoder.decode(Entry.self, from: Data(line)),
                  entry.segment.start == draft.frames, entry.segment.frames > 0,
                  draft.frames + entry.segment.frames <= availableFrames else { break }
            if let last = draft.entries.last {
                guard (entry.segment.paragraph, entry.piece) > (last.segment.paragraph, last.piece) else { break }
            }
            draft.append(entry)
        }
        return draft
    }

    /// Строка журнала: JSON и перевод строки (внутри JSON переводов строк нет)
    static func line(_ value: some Encodable) throws -> Data {
        var data = try JSONEncoder().encode(value)
        data.append(UInt8(ascii: "\n"))
        return data
    }

    // MARK: - Файлы

    /// Начатая глава с диска, если подходит к тексту и скорости; не подходит или испорчена — файлы удаляются (глава пишется заново).
    /// Звук и журнал обрезаются до последнего целого предложения — дальше можно сразу дописывать
    static func resume(audio: URL, log: URL, paragraphCount: Int, textLength: Int, speed: Float) -> AudiobookDraft? {
        let manager = FileManager.default
        guard manager.fileExists(atPath: log.path) else {
            try? manager.removeItem(at: audio)
            return nil
        }
        let bytes = (try? manager.attributesOfItem(atPath: audio.path)[.size] as? Int) ?? 0
        guard let data = try? Data(contentsOf: log), let draft = parse(data, availableFrames: bytes / 2),
              draft.header.fits(paragraphCount: paragraphCount, textLength: textLength, speed: speed) else {
            remove(audio: audio, log: log)
            return nil
        }
        do {
            let handle = try FileHandle(forWritingTo: audio)
            try handle.truncate(atOffset: UInt64(draft.frames * 2))
            try handle.close()
            var lines = try line(draft.header)
            for entry in draft.entries { lines.append(try line(entry)) }
            try lines.write(to: log, options: .atomic)
        } catch {
            remove(audio: audio, log: log)
            return nil
        }
        return draft
    }

    /// Новая начатая глава: пустой звук и журнал с настройками
    static func start(_ header: Header, audio: URL, log: URL) throws -> Writer {
        try Data().write(to: audio)
        try line(header).write(to: log)
        return try Writer(audio: audio, log: log)
    }

    static func remove(audio: URL, log: URL) {
        try? FileManager.default.removeItem(at: audio)
        try? FileManager.default.removeItem(at: log)
    }

    /// Дописывает начатую главу: сначала звук предложения, потом строку журнала — журнал не ссылается на звук, которого нет
    nonisolated final class Writer {
        private let audio: FileHandle
        private let log: FileHandle

        init(audio: URL, log: URL) throws {
            self.audio = try FileHandle(forWritingTo: audio)
            self.log = try FileHandle(forWritingTo: log)
            try self.audio.seekToEnd()
            try self.log.seekToEnd()
        }

        func append(_ samples: [Float], entry: Entry) throws {
            try audio.write(contentsOf: AudiobookDraft.pcm(samples))
            try log.write(contentsOf: AudiobookDraft.line(entry))
        }

        func close() {
            try? audio.close()
            try? log.close()
        }
    }

    // MARK: - Звук

    /// Звук → 16 бит (little-endian), за пределами −1…1 обрезается
    static func pcm(_ samples: [Float]) -> Data {
        var data = Data(count: samples.count * 2)
        data.withUnsafeMutableBytes { raw in
            for (index, sample) in samples.enumerated() {
                let value = Int16((max(-1, min(1, sample)) * 32767).rounded())
                raw.storeBytes(of: value.littleEndian, toByteOffset: index * 2, as: Int16.self)
            }
        }
        return data
    }

    struct EncodingError: Error {}

    /// Звук начатой главы — в файл главы AAC. Читается кусками по ~3 с: вся глава в память не грузится
    static func encode(pcm: URL, rate: Double, bitRate: Int, to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        let input = try FileHandle(forReadingFrom: pcm)
        defer { try? input.close() }
        let output = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: bitRate])
        defer { output.close() }
        let chunk = 1 << 16
        guard let buffer = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: AVAudioFrameCount(chunk)),
              let channel = buffer.floatChannelData?[0] else { throw EncodingError() }
        while let data = try input.read(upToCount: chunk * 2), data.count >= 2 {
            let count = data.count / 2
            data.withUnsafeBytes { raw in
                for index in 0..<count {
                    channel[index] = Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: index * 2, as: Int16.self))) / 32767
                }
            }
            buffer.frameLength = AVAudioFrameCount(count)
            try output.write(from: buffer)
        }
    }
}
