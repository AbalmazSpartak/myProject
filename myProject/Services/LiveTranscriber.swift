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
    /// Очередь уже идёт — второй раз не запускаем (иначе две главы распознаются одновременно)
    private var isRunning = false
    /// Главы, которые не удалось распознать в этот запуск приложения, — не повторяем по кругу
    private var failed: Set<String> = []

    /// Глава не распозналась — подпись в плеере вместо вечных «0%»
    func hasFailed(book: UUID, section: Int?) -> Bool {
        section.map { failed.contains("\(book)|\($0)") } ?? false
    }

    func isWorking(book: UUID, section: Int?) -> Bool {
        working?.book == book && working?.section == section
    }

    /// Подготовить разметку главы, если её ещё нет и глава скачана.
    /// Вместо текста книги пока заглушка — не с чем сопоставлять, а неудача закрыла бы подсветку и для настоящего текста
    func prepare(book: Book, section: LibriVox.Section) {
        guard !book.isTextPending, let audiobook = LiveAudioStore.audiobook(book: book.id),
              LiveAudioStore.isDownloaded(book: book.id, section: section.number),
              LiveAudioStore.alignment(book: book.id, section: section.number, audiobookID: audiobook.id,
                                       paragraphCount: book.paragraphCount) == nil,
              !isWorking(book: book.id, section: section.number), !hasFailed(book: book.id, section: section.number),
              !queue.contains(where: { $0.book.id == book.id && $0.section.number == section.number }) else { return }
        queue.append((book, section))
        guard !isRunning else { return }
        isRunning = true
        Task { await runQueue() }
    }

    private func runQueue() async {
        defer { isRunning = false }
        while !queue.isEmpty {
            let (book, section) = queue.removeFirst()
            guard let audiobook = LiveAudioStore.audiobook(book: book.id) else { continue }
            working = (book.id, section.number)
            progress = 0
            Self.trace("старт: глава \(section.number), статус разрешения \(SFSpeechRecognizer.authorizationStatus().rawValue)")
            defer { working = nil }
            let isAuthorized = await Self.authorized()
            Self.trace("разрешение: \(isAuthorized)")
            guard isAuthorized else {
                unavailable = String(localized: "Чтобы видеть живой текст, разрешите «Распознавание речи» в настройках iPhone.")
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
                unavailable = String(localized: "Живого текста не будет: этот iPhone не распознаёт английскую речь без интернета.")
                queue.removeAll()
                return
            }
            Self.trace("распознано слов: \(heard.count) за \(Int(Date().timeIntervalSince(began))) с")
            let result = await Task.detached(priority: .utility) {
                Self.align(heard: heard, chaptersData: data, titles: titles, section: section, sections: sections)
            }.value
            Self.trace("сопоставлено: \(result.map { "\($0.matched) из \($0.words)" } ?? "нет")")
            guard let result else {
                failed.insert("\(book.id)|\(section.number)")
                continue
            }
            LiveAudioStore.saveAlignment(.init(audiobookID: audiobook.id, paragraphCount: paragraphCount, marks: result.marks,
                                               processingSeconds: Date().timeIntervalSince(began),
                                               matched: result.matched, words: result.words),
                                         book: book.id, section: section.number)
            finished += 1
        }
    }

    // MARK: - Журнал (отладка: Application Support/LiveAudio/transcriber.log, забирается с телефона)

    nonisolated static func trace(_ text: String) {
        #if DEBUG
        let url = URL.applicationSupportDirectory.appending(path: "LiveAudio/transcriber.log")
        let line = "\(Date().formatted(.iso8601.time(includingFractionalSeconds: true))) [\(Thread.isMainThread ? "main" : "bg")] \(text)\n"
        print("[LiveTranscriber]", text)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
        #endif
    }

    // MARK: - Распознавание

    private static func authorized() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            // Ответ iOS приходит не в главном потоке: без @Sendable замыкание считалось бы «главнопоточным», и Swift 6 роняет приложение
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { @Sendable status in continuation.resume(returning: status == .authorized) }
            }
        default: return false
        }
    }

    /// Слова записи со временем; кусками по минуте (длинный звук целиком распознаётся хуже). nil — нет распознавания на устройстве
    nonisolated private static func recognize(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async -> [LiveAlignment.Heard]? {
        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        trace("распознаватель: \(recognizer != nil), доступен \(recognizer?.isAvailable ?? false), на устройстве \(recognizer?.supportsOnDeviceRecognition ?? false)")
        guard let recognizer, recognizer.supportsOnDeviceRecognition else { return nil }
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch {
            trace("файл не открылся: \(error)")
            return nil
        }
        trace("файл: \(file.processingFormat), кадров \(file.length)")
        let rate = file.processingFormat.sampleRate
        let total = Double(file.length) / rate
        var words: [LiveAlignment.Heard] = []
        var start = 0.0
        while start < total {
            let length = min(60, total - start)
            file.framePosition = AVAudioFramePosition(start * rate)
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = false
            // Звук — порциями по ~0,4 с, как с микрофона: один блок на минуту iPhone не принимает («No speech detected»)
            var left = AVAudioFrameCount(length * rate)
            var loudest: Float = 0
            while left > 0 {
                let frames = min(left, 8192)
                guard let piece = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
                      (try? file.read(into: piece, frameCount: frames)) != nil, piece.frameLength > 0 else { break }
                if start == 0, let samples = piece.floatChannelData?[0] {
                    for k in 0..<Int(piece.frameLength) { loudest = max(loudest, abs(samples[k])) }
                }
                request.append(piece)
                left -= piece.frameLength
            }
            request.endAudio()
            if start == 0 { trace("первый кусок: громкость до \(loudest)") }
            let offset = start
            trace("кусок с \(Int(start)) с: отдаю распознаванию")
            let segments = await withCheckedContinuation { continuation in
                let collector = PhraseCollector { continuation.resume(returning: $0) }
                collector.task = recognizer.recognitionTask(with: request, delegate: collector)
            }
            trace("кусок с \(Int(start)) с: \(segments.count) слов")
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
            guard let self, !self.isDone else { return }
            LiveTranscriber.trace("таймаут куска: состояние задачи \(self.task?.state.rawValue ?? -1)")
            self.task?.cancel()
            self.finish()
        }
    }

    func speechRecognitionDidDetectSpeech(_ task: SFSpeechRecognitionTask) {
        LiveTranscriber.trace("делегат: речь найдена")
    }

    func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didHypothesizeTranscription transcription: SFTranscription) {
        LiveTranscriber.trace("делегат: промежуточно \(transcription.segments.count) слов")
    }

    func speechRecognitionTaskWasCancelled(_ task: SFSpeechRecognitionTask) {
        LiveTranscriber.trace("делегат: отменено")
    }

    func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didFinishRecognition result: SFSpeechRecognitionResult) {
        LiveTranscriber.trace("делегат: фраза \(result.bestTranscription.segments.count) слов, final \(result.isFinal)")
        lock.lock()
        words += result.bestTranscription.segments.map { ($0.substring, $0.timestamp) }
        lock.unlock()
    }

    func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didFinishSuccessfully successfully: Bool) {
        LiveTranscriber.trace("делегат: задача завершена, успешно \(successfully), ошибка \(task.error.map { "\($0)" } ?? "нет")")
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
