import AVFoundation
import SwiftUI

/// Файлы озвучки на устройстве: Application Support/Audiobooks/<книга>/<голос>/chNNNN.m4a + .json.
/// Запись главы считается готовой, когда рядом лежит .json — он пишется последним.
/// Начатая глава — chNNNN.part.pcm + .part.jsonl (AudiobookDraft), пока она не дописана
nonisolated enum AudiobookStore {
    /// Битрейт AAC: мономорная речь, ~21 МБ на час звука
    static let bitRate = 48_000
    /// ~МБ на минуту записи — для оценки размера до записи
    static let megabytesPerMinute = Double(bitRate) / 8 * 60 / 1_000_000

    static func voiceKey(_ voice: NeuralVoice.BookVoice) -> String {
        switch voice.engine {
        case .kokoroML(let name): "kokoro-ml-\(name)"
        case .sherpa(.kokoro): "kokoro-\(voice.speaker)"
        case .sherpa(.piper(_, let file)): "piper-\(file)"
        }
    }

    /// Ключ многоголосой записи — рассказчик и голос реплик («kokoro-ml-af_heart+dlg-kokoro-ml-am_michael»):
    /// хранится отдельно от обычной записи тем же голосом. dialogue nil — обычная запись
    static func voiceKey(_ voice: NeuralVoice.BookVoice, dialogue: NeuralVoice.BookVoice?) -> String {
        guard let dialogue else { return voiceKey(voice) }
        return voiceKey(voice) + "+dlg-" + voiceKey(dialogue)
    }

    /// Ключ записи «по героям» (разметка говорящих, SpeakerScript): своя для каждой разметки
    static func castKey(_ voice: NeuralVoice.BookVoice, script id: String) -> String {
        voiceKey(voice) + "+cast-" + id.filter { $0.isLetter || $0.isNumber || $0 == "-" }
    }

    /// Ключ записи, которой сейчас пишется и читается книга: по героям (есть разметка), одним голосом реплик или обычная
    @MainActor
    static func currentKey(_ voice: NeuralVoice.BookVoice, title: String) -> String {
        guard let dialogue = NeuralVoice.dialogueVoice(for: voice) else { return voiceKey(voice) }
        if let script = SpeakerScript.find(title: title) { return castKey(voice, script: script.id) }
        return voiceKey(voice, dialogue: dialogue)
    }

    static var root: URL {
        URL.applicationSupportDirectory.appending(path: "Audiobooks", directoryHint: .isDirectory)
    }

    static func bookFolder(_ book: UUID) -> URL {
        root.appending(path: book.uuidString, directoryHint: .isDirectory)
    }

    static func folder(book: UUID, key: String) -> URL {
        bookFolder(book).appending(path: key, directoryHint: .isDirectory)
    }

    static func audioURL(book: UUID, key: String, chapter: Int, temporary: Bool = false) -> URL {
        folder(book: book, key: key).appending(path: String(format: temporary ? "ch%04d.tmp.m4a" : "ch%04d.m4a", chapter))
    }

    private static func metaURL(book: UUID, key: String, chapter: Int) -> URL {
        folder(book: book, key: key).appending(path: String(format: "ch%04d.json", chapter))
    }

    /// Файлы начатой главы: звук готовых предложений и журнал (AudiobookDraft)
    static func draftURLs(book: UUID, key: String, chapter: Int) -> (audio: URL, log: URL) {
        let folder = folder(book: book, key: key)
        return (folder.appending(path: String(format: "ch%04d.part.pcm", chapter)),
                folder.appending(path: String(format: "ch%04d.part.jsonl", chapter)))
    }

    /// Удалить запись главы этим голосом — готовую и начатую (перезаписать заново)
    static func deleteChapter(book: UUID, key: String, index: Int) {
        let manager = FileManager.default
        try? manager.removeItem(at: metaURL(book: book, key: key, chapter: index))
        try? manager.removeItem(at: audioURL(book: book, key: key, chapter: index))
        let draft = draftURLs(book: book, key: key, chapter: index)
        AudiobookDraft.remove(audio: draft.audio, log: draft.log)
    }

    /// Глава начата, но не дописана: запись продолжится с того же места
    static func hasDraft(book: UUID, key: String, index: Int) -> Bool {
        FileManager.default.fileExists(atPath: draftURLs(book: book, key: key, chapter: index).log.path)
    }

    /// Готовая запись главы этим голосом; nil — записи нет или она не подходит к тексту
    static func chapter(book: UUID, key: String, index: Int, paragraphCount: Int) -> (chapter: AudiobookChapter, url: URL)? {
        let url = audioURL(book: book, key: key, chapter: index)
        guard let data = try? Data(contentsOf: metaURL(book: book, key: key, chapter: index)),
              let chapter = try? JSONDecoder().decode(AudiobookChapter.self, from: data),
              chapter.paragraphCount == paragraphCount, !chapter.segments.isEmpty,
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return (chapter, url)
    }

    static func hasChapter(book: UUID, key: String, index: Int) -> Bool {
        FileManager.default.fileExists(atPath: metaURL(book: book, key: key, chapter: index).path)
    }

    static func recordedCount(book: UUID, key: String, chapters: Int) -> Int {
        (0..<chapters).filter { hasChapter(book: book, key: key, index: $0) }.count
    }

    static func save(_ chapter: AudiobookChapter, book: UUID, key: String, index: Int) throws {
        try JSONEncoder().encode(chapter).write(to: metaURL(book: book, key: key, chapter: index), options: .atomic)
    }

    /// Папка голоса — готова к записи; в копию устройства (iCloud) файлы не попадают
    static func prepareFolder(book: UUID, key: String) throws {
        var folder = Self.folder(book: book, key: key)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var root = Self.root
        try? root.setResourceValues(values)
        try? folder.setResourceValues(values)
    }

    /// Сколько глав записано (самым полным из голосов) и сколько места занимает озвучка; nil — озвучки нет
    static func summary(book: UUID) -> (chapters: Int, bytes: Int64)? {
        let manager = FileManager.default
        guard let voices = try? manager.contentsOfDirectory(at: bookFolder(book), includingPropertiesForKeys: nil) else { return nil }
        var most = 0
        for voice in voices {
            let files = (try? manager.contentsOfDirectory(atPath: voice.path)) ?? []
            most = max(most, files.filter { $0.hasPrefix("ch") && $0.hasSuffix(".json") }.count)
        }
        return most > 0 ? (most, size(book: book)) : nil
    }

    /// Сколько байт занимает озвучка книги (всеми голосами)
    static func size(book: UUID) -> Int64 {
        let folder = bookFolder(book)
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in files {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    static func delete(book: UUID) {
        try? FileManager.default.removeItem(at: bookFolder(book))
    }

    /// Звук с кадра start — count кадров, по порядку, как в файле
    static func samples(from file: AVAudioFile, start: Int, frames: Int) -> [Float]? {
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        file.framePosition = AVAudioFramePosition(start)
        do { try file.read(into: buffer, frameCount: AVAudioFrameCount(frames)) } catch { return nil }
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return nil }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }
}

/// Запись озвучки книги на устройстве: глава за главой тем же голосом, что читает книгу вслух.
/// Идёт, пока приложение открыто (экран не гаснет). Записанное остаётся при остановке, закрытии приложения и сбое:
/// готовые главы целиком, начатая — по предложениям, и запись продолжается с того же места
@MainActor
@Observable
final class AudiobookRecorder {
    static let shared = AudiobookRecorder()

    struct Job {
        let bookID: UUID
        let title: String
        let voiceKey: String
        /// 0…1 по абзацам всей книги
        var fraction: Double
        var chapter: Int
        let total: Int
        /// Записывают только эти главы (номера с нуля); nil — вся книга
        let only: Set<Int>?
        let startedAt = Date()
        /// С какой доли начали (часть глав уже была записана) — по ней считается, сколько ещё ждать
        var startFraction: Double?

        /// «Глава 3 из 13» при записи всей книги, «Глава 3» — одной главы
        var chapterText: String { only == nil ? String(localized: "Глава \(chapter + 1) из \(total)") : String(localized: "Глава \(chapter + 1)") }

        /// Сколько ещё идёт запись, секунды; nil — пока мало данных для оценки
        var remaining: TimeInterval? {
            guard let startFraction, fraction - startFraction > 0.01 else { return nil }
            let elapsed = Date().timeIntervalSince(startedAt)
            return elapsed * (1 - fraction) / (fraction - startFraction)
        }
    }

    private(set) var job: Job?
    /// Чем кончилась прошлая запись этой книги: nil — ничего или всё хорошо
    private(set) var failure: (bookID: UUID, text: String)?
    @ObservationIgnored private var task: Task<Void, Never>?

    private init() {}

    func isRecording(_ book: UUID) -> Bool { job?.bookID == book }

    func start(bookID: UUID, title: String, chaptersData: Data, language: String, only: Set<Int>? = nil) {
        guard job == nil, let voice = NeuralVoice.shared.bookVoice(language: language) else { return }
        failure = nil
        // Многоголосая запись: реплики — вторым голосом или (есть разметка говорящих) голосами героев; хранится отдельно от обычной
        let dialogue = NeuralVoice.dialogueVoice(for: voice)
        let script = dialogue == nil ? nil : SpeakerScript.find(title: title)
        let key = AudiobookStore.currentKey(voice, title: title)
        let isKokoroML = if case .kokoroML = voice.engine { true } else { false }
        // Записывается в обычном темпе: скорость книги — у проигрывателя
        let speed: Float = 1
        job = Job(bookID: bookID, title: title, voiceKey: key, fraction: 0, chapter: 0, total: 0, only: only)
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task {
            defer {
                job = nil
                task = nil
                UIApplication.shared.isIdleTimerDisabled = false
            }
            let chapters = await Task.detached(priority: .utility) {
                (try? JSONDecoder().decode([BookChapter].self, from: chaptersData)) ?? []
            }.value
            guard !chapters.isEmpty else { return }
            let totalParagraphs = max(chapters.enumerated().reduce(0) { only?.contains($1.offset) == false ? $0 : $0 + $1.element.paragraphs.count }, 1)
            job = Job(bookID: bookID, title: title, voiceKey: key, fraction: 0, chapter: 0, total: chapters.count, only: only)
            do { try AudiobookStore.prepareFolder(book: bookID, key: key) } catch {
                failure = (bookID, String(localized: "Не удалось создать папку для озвучки."))
                return
            }
            var done = 0
            for (index, chapter) in chapters.enumerated() {
                if Task.isCancelled { return }
                if let only, !only.contains(index) { continue }
                job?.chapter = index
                if AudiobookStore.hasChapter(book: bookID, key: key, index: index) || chapter.paragraphs.isEmpty {
                    done += chapter.paragraphs.count
                    job?.fraction = Double(done) / Double(totalParagraphs)
                    continue
                }
                do {
                    try await record(chapter, index: index, bookID: bookID, key: key, voice: voice, dialogue: dialogue,
                                     script: script, isKokoroML: isKokoroML, language: language, speed: speed) { paragraph in
                        let fraction = Double(done + paragraph) / Double(totalParagraphs)
                        self.job?.fraction = fraction
                        // Оставшееся время — от места, откуда начали сейчас (начатая глава продолжается с середины).
                        // Доля — из своей переменной: «job?.a = job?.b» читает job, пока его меняют, — Swift закрывает приложение
                        if self.job?.startFraction == nil { self.job?.startFraction = fraction }
                    }
                } catch is CancellationError {
                    return
                } catch {
                    failure = (bookID, String(localized: "Запись остановилась на главе \(index + 1). Записанное сохранено — нажмите «Продолжить запись», она пойдёт с того же места."))
                    return
                }
                done += chapter.paragraphs.count
            }
            job?.fraction = 1
        }
    }

    func cancel() {
        task?.cancel()
    }

    /// Удалить всё записанное в книге. Её запись ещё идёт — остановить и удалить снова: последнее предложение дописывается уже после остановки
    func discard(_ book: UUID) {
        AudiobookStore.delete(book: book)
        guard isRecording(book), let task else { return }
        cancel()
        Task {
            await task.value
            AudiobookStore.delete(book: book)
        }
    }

    /// dialogue — голос реплик (многоголосая запись); nil — всё читает voice.
    /// script — разметка говорящих: у размеченной реплики голос её героя, у остальных — dialogue
    /// Каждое готовое предложение сразу ложится в начатую главу (AudiobookDraft): после остановки, закрытия приложения
    /// или сбоя глава продолжается со следующего предложения. Дописанная глава сжимается в AAC
    private func record(_ chapter: BookChapter, index: Int, bookID: UUID, key: String, voice: NeuralVoice.BookVoice,
                        dialogue: NeuralVoice.BookVoice?, script: SpeakerScript?, isKokoroML: Bool, language: String,
                        speed: Float, progress: (Int) -> Void) async throws {
        let files = AudiobookStore.draftURLs(book: bookID, key: key, chapter: index)
        let paragraphCount = chapter.paragraphs.count
        let textLength = chapter.paragraphs.reduce(0) { $0 + $1.utf16.count }
        var draft = AudiobookDraft.resume(audio: files.audio, log: files.log, paragraphCount: paragraphCount,
                                          textLength: textLength, speed: speed)
        var writer = try draft.map { _ in try AudiobookDraft.Writer(audio: files.audio, log: files.log) }
        defer { writer?.close() }
        let resume = draft?.next ?? .init(paragraph: 0, piece: 0)
        if let draft, !draft.entries.isEmpty {
            DeviceLog.write("Запись озвучки: глава \(index) продолжается с абзаца \(resume.paragraph), уже записано предложений: \(draft.entries.count)")
        }
        // Какими кавычками в этой главе обозначена речь — по всей главе сразу
        let style = dialogue == nil ? nil : DialogueSpans.style(of: chapter.paragraphs)
        let cast = DialogueCast(narrator: voice, dialogue: dialogue, script: script)
        defer { cast.log(chapter: index) }
        let began = Date()
        var calls = 0
        var pace = BackgroundPace()
        for (paragraphIndex, text) in chapter.paragraphs.enumerated() where paragraphIndex >= resume.paragraph {
            progress(paragraphIndex)
            let sentences = SpokenText.pieces(of: text, from: 0, language: language)
            // Предложение режется на реплики и слова автора: «"I'm tired," said Harry.» — два куска, два голоса
            let spans = style.map { DialogueSpans.ranges(in: text, style: $0) } ?? []
            let parts = sentences.flatMap { $0.split(byDialogue: spans) }
            let pieces = isKokoroML
                ? parts.flatMap { part in ReaderSpeech.limited(part.piece).map { (piece: $0, span: part.span) } }
                : parts
            // Голос каждой реплики абзаца — один раз на абзац
            var voices: [Int: NeuralVoice.BookVoice] = [:]
            for span in spans.indices {
                voices[span] = cast.voice(chapter: index, paragraph: paragraphIndex, quote: span,
                                          text: (text as NSString).substring(with: spans[span]))
            }
            // Ещё не записанные куски; подряд идущие одного говорящего озвучиваются вместе (до 150 знаков) — интонация
            // как в живой речи, а не отдельное смазанное «Oh dear!» с секундой тишины вокруг; звук потом режется обратно
            let todo = pieces.indices.filter { !resume.passed(paragraph: paragraphIndex, piece: $0) }
            let speakers = todo.map { pieces[$0].span.flatMap { voices[$0] } ?? voice }
            let groups = SpeechCut.groups(zip(todo, speakers).map { (length: pieces[$0.0].piece.text.count, speaker: $0.1) }, limit: 150)
            for group in groups {
                try Task.checkCancellation()
                let numbers = Array(todo[group])
                let members = numbers.map { pieces[$0].piece }
                let generated = try await NeuralVoice.shared.bookAudio(members.map(\.text).joined(separator: " "),
                                                                       voice: speakers[group.lowerBound], speed: speed)
                try Task.checkCancellation()
                calls += 1
                let samples = ReaderSpeech.leveled(generated.audio.samples)
                let sampleRate = Double(generated.audio.sampleRate)
                if draft == nil {
                    let header = AudiobookDraft.Header(paragraphCount: paragraphCount, textLength: textLength, speed: speed, rate: sampleRate)
                    writer = try AudiobookDraft.start(header, audio: files.audio, log: files.log)
                    draft = AudiobookDraft(header: header)
                }
                guard var current = draft, let writer, sampleRate == current.header.rate, !samples.isEmpty else { continue }
                // По предложениям: границы по началам слов от модели (Kokoro на нейроядре), иначе по длине текста; тишина модели
                // по краям срезана (паузы между кусками задаёт плеер), лишний звук перед первым словом заглушён (SpeechCut.pieces)
                let parts = SpeechCut.pieces(samples, rate: sampleRate, words: generated.words, texts: members.map(\.text))
                for (offset, (number, cut)) in zip(numbers, parts).enumerated() {
                    let piece = members[offset]
                    let isLast = offset == numbers.count - 1
                    let part = cut.samples
                    guard !part.isEmpty else { continue }
                    // Время слов: у Kokoro на нейроядре от модели, у остальных — оценка (как при чтении вслух)
                    let starts = cut.starts
                        ?? (isKokoroML || !NeuralVoice.estimatesWordTimes ? nil
                            : ReaderSpeech.estimatedStarts(piece: piece, samples: part, rate: sampleRate))
                    let before = number == 0 && SpokenText.isDialogue(text) ? 0.15 : 0
                    let after = !isLast ? 0 : number == pieces.count - 1 ? ReaderSpeech.paragraphPause : ReaderSpeech.sentencePause
                    let place = ReaderSpeech.range(of: piece)
                    let entry = AudiobookDraft.Entry(piece: number, segment: .init(
                        paragraph: paragraphIndex, location: place.location, length: place.length,
                        start: current.frames, frames: part.count, before: before, after: after,
                        words: ReaderSpeech.wordMarks(starts, piece: piece).map { .init(time: $0.time, location: $0.range.location, length: $0.range.length) }))
                    try writer.append(part, entry: entry)
                    current.append(entry)
                }
                draft = current
                try await pace.rest()
            }
        }
        writer?.close()
        writer = nil
        // В главе без слов (одни «* * *») записывать нечего
        guard let done = draft, !done.entries.isEmpty else {
            AudiobookDraft.remove(audio: files.audio, log: files.log)
            try AudiobookStore.save(AudiobookChapter(rate: 0, paragraphCount: paragraphCount, segments: [], speed: Double(speed)),
                                    book: bookID, key: key, index: index)
            return
        }
        // Сжатие главы в AAC — несколько секунд, не на главном потоке. Остановка записи его не прерывает: глава уже готова
        let temporary = AudiobookStore.audioURL(book: bookID, key: key, chapter: index, temporary: true)
        let rate = done.header.rate
        try await Task.detached(priority: .utility) {
            try AudiobookDraft.encode(pcm: files.audio, rate: rate, bitRate: AudiobookStore.bitRate, to: temporary)
        }.value
        let final = AudiobookStore.audioURL(book: bookID, key: key, chapter: index)
        try? FileManager.default.removeItem(at: final)
        try FileManager.default.moveItem(at: temporary, to: final)
        try AudiobookStore.save(AudiobookChapter(rate: rate, paragraphCount: paragraphCount, segments: done.segments, speed: Double(speed)),
                                book: bookID, key: key, index: index)
        AudiobookDraft.remove(audio: files.audio, log: files.log)
        DeviceLog.write(String(format: "Запись озвучки: глава %d готова — предложений %d, звука %.0f с, в этот раз вызовов голоса %d за %.0f с",
                               index, done.entries.count, Double(done.frames) / rate, calls, Date().timeIntervalSince(began)))
    }
}

/// Отдых между фразами, пока приложение в фоне: iOS закрывает его, если оно больше минуты занимает процессор
/// сильнее чем на 80% (cpu_resource_fatal, iPhone 12, 2026-12-24 — в нагрузочной проверке Kokoro). Срабатывает
/// не каждый раз: саму запись без отдыха (~145%) iOS дважды не закрыла за 2,5 мин, на зарядке и на батарее, — это мера
/// предосторожности. Держим до половины; на экране отдыха нет.
/// Считается весь процесс — вместе с чтением вслух, если оно идёт одновременно
@MainActor
struct BackgroundPace {
    static let share = 0.5
    private var cpu = Self.cpuSeconds()
    private var time = Date()

    mutating func rest() async throws {
        defer {
            cpu = Self.cpuSeconds()
            time = Date()
        }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "debug_record_nopace") { return }
        #endif
        guard UIApplication.shared.applicationState == .background else { return }
        let pause = (Self.cpuSeconds() - cpu) / Self.share - Date().timeIntervalSince(time)
        if pause > 0 { try await Task.sleep(for: .seconds(min(pause, 10))) }
    }

    /// Сколько секунд процессора потратило приложение с запуска
    nonisolated static func cpuSeconds() -> Double {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }
}

/// Голоса реплик главы при многоголосой записи: по разметке говорящих (SpeakerScript) или один общий голос реплик
final class DialogueCast {
    private let narrator: NeuralVoice.BookVoice
    private let dialogue: NeuralVoice.BookVoice?
    private let script: SpeakerScript?
    private let lines: [SpeakerScript.Key: SpeakerScript.Line]
    /// Для журнала: реплик по разметке, не совпавших с текстом книги, без разметки
    private var matched = 0
    private var mismatched = 0
    private var unlabeled = 0

    init(narrator: NeuralVoice.BookVoice, dialogue: NeuralVoice.BookVoice?, script: SpeakerScript?) {
        self.narrator = narrator
        self.dialogue = dialogue
        self.script = script
        lines = script?.index() ?? [:]
    }

    /// Голос реплики номер quote в абзаце; text — сама реплика (сверка с разметкой).
    /// Голос героя совпал с рассказчиком или такого голоса нет — общий голос реплик
    func voice(chapter: Int, paragraph: Int, quote: Int, text: String) -> NeuralVoice.BookVoice {
        guard let dialogue else { return narrator }
        guard let script else { return dialogue }
        guard let line = lines[.init(chapter: chapter, paragraph: paragraph, quote: quote)] else {
            unlabeled += 1
            return dialogue
        }
        if let expected = line.t {
            let actual = DialogueSpans.letters(text)
            let wanted = DialogueSpans.letters(expected)
            let count = min(actual.count, wanted.count, 12)
            guard count > 0, actual.prefix(count) == wanted.prefix(count) else {
                mismatched += 1
                return dialogue
            }
        }
        matched += 1
        guard let name = script.voiceName(for: line) else { return line.s == SpeakerScript.narrator ? narrator : dialogue }
        guard let own = NeuralVoice.kokoroVoice(named: name, like: narrator), own != narrator else { return dialogue }
        return own
    }

    /// В журнал отладочной сборки (debug.log): совпала ли разметка с книгой
    func log(chapter: Int) {
        guard script != nil, matched + mismatched + unlabeled > 0 else { return }
        DeviceLog.write("Разметка героев, глава \(chapter): по разметке \(matched), не совпало с текстом \(mismatched), без разметки \(unlabeled)")
    }
}

extension SpokenText.Piece {
    /// Предложение — куски по говорящему: реплики (места абзаца в spans) отдельно от слов автора.
    /// span — номер реплики в абзаце, nil — слова автора. Без реплик — само предложение целиком, голосом рассказчика
    func split(byDialogue spans: [NSRange]) -> [(piece: SpokenText.Piece, span: Int?)] {
        guard !spans.isEmpty else { return [(self, nil)] }
        let units = Array(text.utf16)
        return DialogueSpans.parts(units: units, starts: starts, spans: spans).map { part in
            let range = part.range
            let piece = SpokenText.Piece(text: String(utf16CodeUnits: Array(units[range]), count: range.count),
                                         starts: Array(starts[range]), ends: Array(ends[range]))
            return (piece, part.span)
        }
    }
}

extension AudiobookRecorder.Job {
    /// «≈ 40 мин», «≈ 2 ч 5 мин»
    var remainingText: String? {
        guard let remaining else { return nil }
        let minutes = Int((remaining / 60).rounded(.up))
        return minutes >= 60 ? String(localized: "≈ \(minutes / 60) ч \(minutes % 60) мин") : String(localized: "≈ \(max(minutes, 1)) мин")
    }
}

/// Полоса прогресса записи озвучки: видна в библиотеке, пока идёт запись, — не нужно держать страницу книги открытой
struct AudiobookRecordingBar: View {
    @State private var recorder = AudiobookRecorder.shared

    var body: some View {
        if let job = recorder.job {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "waveform")
                    Text("Записываю озвучку: \(job.title)")
                        .lineLimit(1)
                    Spacer()
                    Text("\(Int(job.fraction * 100))%")
                        .monospacedDigit()
                }
                .scaledFont(size: 14, weight: .semibold)
                .foregroundColor(.brandDark)
                ProgressView(value: job.fraction)
                    .tint(.brandTint)
                HStack {
                    Text(job.chapterText + (job.remainingText.map { String(localized: " · осталось \($0)") } ?? ""))
                    Spacer()
                    Button("Остановить") { recorder.cancel() }
                        .foregroundColor(.brandTint)
                }
                .scaledFont(size: 13)
                .foregroundColor(Color.brandMuted)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.cardBackground))
            .shadow(color: .black.opacity(0.1), radius: 6, y: 2)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
