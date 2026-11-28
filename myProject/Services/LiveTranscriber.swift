import Foundation
import Speech
import AVFoundation
import Observation

/// Подсветка текста под живой голос: скачанная глава записи один раз распознаётся на телефоне (без интернета),
/// слова сопоставляются с текстом книги (LiveAlignment), разметка сохраняется рядом с главой (LiveAudioStore).
/// Только на устройстве: если распознавания на устройстве нет — подсветки нет, запись никуда не отправляется
@Observable
final class LiveTranscriber {
    static let shared = LiveTranscriber()

    /// Какая глава сейчас обрабатывается
    private(set) var working: (book: UUID, section: Int)?
    /// Растёт после каждой готовой разметки — читалка перечитывает её
    private(set) var finished = 0
    /// Сколько главы уже распознано (0…1) — для подписи в плеере
    private(set) var progress = 0.0
    /// Почему подсветки не будет (нет разрешения, нет распознавания на устройстве)
    private(set) var unavailable: String?

    private var queue: [(book: Book, section: LibriVox.Section)] = []

    func isWorking(book: UUID, section: Int?) -> Bool {
        working?.book == book && working?.section == section
    }

    /// Подготовить разметку главы, если её ещё нет и глава скачана
    func prepare(book: Book, section: LibriVox.Section) {
        guard let audiobook = LiveAudioStore.audiobook(book: book.id),
              LiveAudioStore.isDownloaded(book: book.id, section: section.number),
              LiveAudioStore.alignment(book: book.id, section: section.number, audiobookID: audiobook.id,
                                       paragraphCount: book.paragraphCount) == nil,
              !isWorking(book: book.id, section: section.number),
              !queue.contains(where: { $0.book.id == book.id && $0.section.number == section.number }) else { return }
        queue.append((book, section))
        if working == nil { Task { await runQueue() } }
    }

    private func runQueue() async {
        while !queue.isEmpty {
            let (book, section) = queue.removeFirst()
            guard let audiobook = LiveAudioStore.audiobook(book: book.id) else { continue }
            working = (book.id, section.number)
            progress = 0
            defer { working = nil }
            guard await Self.authorized() else {
                unavailable = "Подсветка текста под живой голос — нужно разрешение «Распознавание речи» в настройках iPhone."
                queue.removeAll()
                return
            }
            let file = LiveAudioStore.file(book: book.id, section: section.number)
            let data = book.chaptersData, paragraphCount = book.paragraphCount
            let titles = book.chapters.enumerated().map { $1.title.isEmpty ? "Глава \($0 + 1)" : $1.title }
            let sections = audiobook.sections
            let began = Date()
            guard let heard = await Self.recognize(file, progress: { value in
                Task { @MainActor in LiveTranscriber.shared.progress = value }
            }) else {
                unavailable = "Подсветка текста под живой голос недоступна: на этом iPhone нет распознавания английской речи без интернета."
                queue.removeAll()
                return
            }
            let result = await Task.detached(priority: .utility) {
                Self.align(heard: heard, chaptersData: data, titles: titles, section: section, sections: sections)
            }.value
            guard let result else { continue }
            LiveAudioStore.saveAlignment(.init(audiobookID: audiobook.id, paragraphCount: paragraphCount, marks: result.marks,
                                               processingSeconds: Date().timeIntervalSince(began),
                                               matched: result.matched, words: result.words),
                                         book: book.id, section: section.number)
            finished += 1
        }
    }

    // MARK: - Распознавание

    private static func authorized() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
            }
        default: return false
        }
    }

    /// Слова записи со временем; кусками по минуте (длинный звук целиком распознаётся хуже). nil — нет распознавания на устройстве
    nonisolated private static func recognize(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async -> [LiveAlignment.Heard]? {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.supportsOnDeviceRecognition,
              let file = try? AVAudioFile(forReading: url) else { return nil }
        let rate = file.processingFormat.sampleRate
        let total = Double(file.length) / rate
        var words: [LiveAlignment.Heard] = []
        var start = 0.0
        while start < total {
            let length = min(60, total - start)
            file.framePosition = AVAudioFramePosition(start * rate)
            let frames = AVAudioFrameCount(length * rate)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
                  (try? file.read(into: buffer, frameCount: frames)) != nil else { break }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = false
            request.append(buffer)
            request.endAudio()
            let offset = start
            let segments = await withCheckedContinuation { continuation in
                let collector = PhraseCollector { continuation.resume(returning: $0) }
                collector.task = recognizer.recognitionTask(with: request, delegate: collector)
            }
            words += segments.map { LiveAlignment.Heard(word: $0.word, time: offset + $0.time) }
            start += length
            progress(min(start / max(total, 1), 1))
        }
        return words
    }

    // MARK: - Сопоставление

    /// Текст, который читает глава записи: подходящая глава книги и следующие, пока слов не станет с запасом
    /// (в записи бывает «Chapters 01 to 02»)
    nonisolated private static func align(heard: [LiveAlignment.Heard], chaptersData: Data, titles: [String],
                                          section: LibriVox.Section, sections: [LibriVox.Section])
        -> (marks: [LiveAlignment.Mark], matched: Int, words: Int)? {
        guard let chapters = try? JSONDecoder().decode([BookChapter].self, from: chaptersData), !chapters.isEmpty,
              let index = sections.firstIndex(where: { $0.number == section.number }) else { return nil }
        let chapter = ChapterMatch.chapter(section: section, sectionIndex: index, sectionCount: sections.count, titles: titles)
        let first = chapters.prefix(chapter).reduce(0) { $0 + $1.paragraphs.count }
        var paragraphs: [String] = []
        var words = 0
        for item in chapters[chapter...] {
            paragraphs += item.paragraphs
            words += item.paragraphs.reduce(0) { $0 + $1.split(separator: " ").count }
            if words >= heard.count * 13 / 10 { break }
        }
        let result = LiveAlignment.alignDetailed(heard: heard, paragraphs: paragraphs, firstParagraph: first)
        return result.marks.isEmpty ? nil : result
    }
}

/// Распознавание отдаёт каждую законченную фразу отдельно — собираем все, конец — когда задача завершилась
nonisolated private final class PhraseCollector: NSObject, SFSpeechRecognitionTaskDelegate, @unchecked Sendable {
    private var words: [(word: String, time: Double)] = []
    private let done: ([(word: String, time: Double)]) -> Void
    private var isDone = false
    private let lock = NSLock()
    /// Задача держит делегат слабо — держим её и себя, пока не закончили
    var task: SFSpeechRecognitionTask?
    private var keepAlive: PhraseCollector?

    /// Кусок не распознался за 2 минуты — завершаем с тем, что есть, обработка идёт дальше
    private static let timeout: TimeInterval = 120

    init(done: @escaping ([(word: String, time: Double)]) -> Void) {
        self.done = done
        super.init()
        keepAlive = self
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.timeout) { [weak self] in
            self?.task?.cancel()
            self?.finish()
        }
    }

    func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didFinishRecognition result: SFSpeechRecognitionResult) {
        lock.lock()
        words += result.bestTranscription.segments.map { ($0.substring, $0.timestamp) }
        lock.unlock()
    }

    func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didFinishSuccessfully successfully: Bool) {
        finish()
    }

    private func finish() {
        lock.lock()
        guard !isDone else { lock.unlock(); return }
        isDone = true
        let result = words
        lock.unlock()
        done(result)
        keepAlive = nil
        self.task = nil
    }
}
