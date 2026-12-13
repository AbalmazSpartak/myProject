#if DEBUG
import Foundation
import SwiftData

/// ВРЕМЕННО (проверка чтения вслух Kokoro на нейроядре, 2026-12-13): глава читается вслух без нажатий, запуск с компьютера —
/// devicectl device process launch … -debug_live_book <id книги> -debug_live_chapter 1 -debug_live_seconds 180.
/// Живым голосом, даже если глава записана. Всё, что уходит в плеер (вместе с паузами), — в Application Support/live-dump.pcm
/// (16 бит), куски по порядку — в live-dump.jsonl (место в тексте, паузы, частота, когда готов). Убрать после проверки
enum DebugLiveReading {
    /// Пока идёт проверка, читалка не берёт записанную озвучку (ReaderSpeech.recording)
    private(set) static var ignoresRecordings = false
    private static var started = false
    private static var speech: ReaderSpeech?
    private static var audio: FileHandle?
    private static var pieces: FileHandle?
    private static var frames = 0

    static func startIfAsked(in context: ModelContext) {
        let defaults = UserDefaults.standard
        guard !started, let idText = defaults.string(forKey: "debug_live_book"), let id = UUID(uuidString: idText) else { return }
        started = true
        let chapter = defaults.integer(forKey: "debug_live_chapter")
        let seconds = defaults.double(forKey: "debug_live_seconds") > 0 ? defaults.double(forKey: "debug_live_seconds") : 180
        guard let book = try? context.fetch(FetchDescriptor<Book>(predicate: #Predicate { $0.id == id })).first else {
            DeviceLog.write("Чтение с компьютера: книга \(idText) не найдена")
            return
        }
        let data = book.chaptersData
        let title = book.title
        let author = book.author
        let cover = book.coverData
        Task {
            let chapters = await Task.detached(priority: .userInitiated) {
                (try? JSONDecoder().decode([BookChapter].self, from: data)) ?? []
            }.value
            guard chapters.indices.contains(chapter) else {
                DeviceLog.write("Чтение с компьютера: в книге нет главы \(chapter)")
                return
            }
            // Сначала голос в память: «первый звук через …» — без загрузки модели
            var waited = 0
            while !KokoroML.shared.isLoaded, waited < 240 {
                try? await Task.sleep(for: .milliseconds(500))
                waited += 1
            }
            let folder = URL.applicationSupportDirectory
            let audioURL = folder.appending(path: "live-dump.pcm")
            let piecesURL = folder.appending(path: "live-dump.jsonl")
            for url in [audioURL, piecesURL] { FileManager.default.createFile(atPath: url.path(percentEncoded: false), contents: nil) }
            audio = try? FileHandle(forWritingTo: audioURL)
            pieces = try? FileHandle(forWritingTo: piecesURL)
            frames = 0
            ignoresRecordings = true
            let speech = ReaderSpeech()
            Self.speech = speech
            speech.load(paragraphs: chapters[chapter].paragraphs, chapterTitle: chapters[chapter].title, bookTitle: title,
                        author: author, cover: cover, bookID: id, chapter: chapter)
            let language = BookLanguage.detect(chapters)
            speech.language = language == BookLanguage.english ? nil : language
            DeviceLog.write("Чтение с компьютера: «\(title)», глава \(chapter), \(Int(seconds)) с, голос в памяти: \(KokoroML.shared.isLoaded)")
            speech.start(from: 0)
            try? await Task.sleep(for: .seconds(seconds))
            speech.stop()
            try? audio?.close()
            try? pieces?.close()
            audio = nil
            pieces = nil
            ignoresRecordings = false
            Self.speech = nil
            DeviceLog.write("Чтение с компьютера: остановлено, в файле \(frames) кадров звука")
        }
    }

    /// Из ReaderSpeech.enqueue: звук куска с паузами до и после — как его получил плеер
    static func record(_ buffer: UnsafeBufferPointer<Float>, rate: Double, paragraph: Int, range: NSRange,
                       before: Double, after: Double, words: Int) {
        guard let audio, let pieces else { return }
        audio.write(AudiobookDraft.pcm(Array(buffer)))
        let line = "{\"start\":\(frames),\"frames\":\(buffer.count),\"rate\":\(rate),\"paragraph\":\(paragraph),"
            + "\"location\":\(range.location),\"length\":\(range.length),\"before\":\(before),\"after\":\(after),"
            + "\"words\":\(words),\"time\":\(Date().timeIntervalSince1970)}\n"
        pieces.write(Data(line.utf8))
        frames += buffer.count
    }
}
#endif
