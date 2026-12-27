import AVFoundation
import MediaPlayer
import NaturalLanguage
import Observation
import os
import SwiftData
import SwiftUI

/// Чтение книги вслух: абзац за абзацем, по предложениям, с подсветкой абзаца и произносимого слова.
/// Нейросетевым голосом, если он скачан (английские — Kokoro, русские — Piper), — с подсветкой предложения.
/// Играет и при выключенном экране, как аудиокнига: пауза — с экрана блокировки и кнопкой наушников
@MainActor
@Observable
final class ReaderSpeech: NSObject {
    /// Скорость чтения книг — одна на плеер и «Озвучку» (BookSpeed)
    static let speedKey = BookSpeed.key
    static let speeds = BookSpeed.steps
    /// «0,75×», «1×»
    static func speedTitle(_ value: Double) -> String {
        value == 1 ? "1×" : "\(value.formatted(.number.locale(AppLanguage.displayLocale)))×"
    }
    /// Паузы чтеца: между предложениями — короткая, между абзацами — длиннее
    static let sentencePause: TimeInterval = 0.12
    static let paragraphPause: TimeInterval = 0.3

    private(set) var isPlaying = false { didSet { reportTime() } }
    /// Читаемый абзац главы; nil — чтение не начиналось или остановлено
    private(set) var paragraph: Int?
    /// Произносимое слово внутри абзаца (UTF-16, как NSRange); у нейросетевого голоса — всё предложение
    private(set) var word: NSRange?
    /// Нейросетевой голос готовит фразу — на ▶️ крутится индикатор
    private(set) var isPreparing = false { didSet { reportTime() } }
    /// Текст подсвечивается под запись диктора (живой голос): абзац и слово — его, сам голос молчит
    private(set) var isFollowingRecording = false
    /// Плеер открыт, чтение не началось — первые фразы тихо готовятся заранее (▶️ пока серая, потом начнёт сразу)
    private(set) var isWarming = false
    /// «Повтор предложения»: текущее звучит по кругу, пока не выключат; ◀ ▶ переходят к соседнему — по кругу теперь оно
    private(set) var repeatsSentence = false
    /// Пауза перед каждым повтором — успеть повторить вслух
    static let repeatPause: TimeInterval = 0.8
    /// Когда нажали ▶️ — для замера «через сколько первый звук» (журнал отладочной сборки)
    @ObservationIgnored private var pressedAt: Date?
    /// Короткое сообщение в читалке (например, голос сменился сам); читалка показывает и убирает
    var notice: String?

    /// Глава кончилась — читалка открывает следующую и вызывает start
    @ObservationIgnored var onChapterEnd: (() -> Void)?
    /// Язык книги не английский — голос этого языка; nil — английский голос из «Озвучки»
    @ObservationIgnored var language: String?

    /// Системный голос; после остановки — новый (см. stopSynthesizer)
    @ObservationIgnored private var synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var paragraphs: [String] = []
    @ObservationIgnored private var title = ""
    @ObservationIgnored private var bookTitle = ""
    @ObservationIgnored private var author = ""
    @ObservationIgnored private var artwork: MPMediaItemArtwork?
    /// Начало каждого абзаца в символах от начала главы — для полоски на экране блокировки
    @ObservationIgnored private var offsets: [Int] = []
    /// Сколько символов в секунду читает голос; уточняется по прочитанным абзацам
    @ObservationIgnored private var charsPerSecond = 14.0
    @ObservationIgnored private var utteranceStart: Date?
    /// Предложения абзаца, отданные голосу: где в абзаце каждый их символ. Колбэки прерванных старых не засчитываются
    @ObservationIgnored private var maps: [ObjectIdentifier: SpokenText.Piece] = [:]
    /// Последнее предложение абзаца — после него следующий абзац
    @ObservationIgnored private var lastPiece: AVSpeechUtterance?
    @ObservationIgnored private var remoteReady = false

    // Нейросетевой голос: звук готовится по предложению вперёд и играет через свой плеер
    @ObservationIgnored private let audioEngine = AVAudioEngine()
    @ObservationIgnored private let player = AVAudioPlayerNode()
    /// Скорость записанной озвучки: звук записан на обычной скорости, быстрее и медленнее — здесь, без смены голоса
    @ObservationIgnored private let timePitch = AVAudioUnitTimePitch()
    @ObservationIgnored private var playerPitched = false
    /// Играет записанная озвучка главы, а не голос, готовящий фразы на лету
    @ObservationIgnored private var isPlayingRecording = false
    /// С какой скоростью голос говорил при записи этой главы: до выбранной её доводит проигрыватель
    @ObservationIgnored private var recordedSpeed = 1.0
    /// Частота, на которую подключён плеер (у Kokoro и Piper она разная); nil — плеер ещё не подключён
    @ObservationIgnored private var playerRate: Double?
    @ObservationIgnored private var neuralTask: Task<Void, Never>?
    /// Номер чтения нейросетевым голосом: после паузы или перемотки старые куски не засчитываются
    @ObservationIgnored private var generation = 0
    /// Готовые, но ещё не доигранные куски — по порядку, со своей длиной звука
    @ObservationIgnored private var queue: [Queued] = []
    /// Сколько сэмплов отдано плееру с последнего старта — где в его времени начинается каждый кусок
    @ObservationIgnored private var scheduledSamples = 0
    /// Подсветка слова по времени плеера (у Kokoro на нейроядре есть время каждого слова)
    @ObservationIgnored private var wordTask: Task<Void, Never>?
    /// Звук, который уже прозвучал (последние ~30 с): повтор и шаг назад играют его сразу, голос заново не считает
    @ObservationIgnored private var history: [Queued] = []
    private static let historySeconds = 30.0
    /// Номер раскладки звука по плееру: после перехода на другое предложение колбэки прежней раскладки не засчитываются
    @ObservationIgnored private var scheduleRound = 0
    /// Какое предложение повторяется (абзац и его начало); куски после него ждут в очереди, плееру не отданы
    @ObservationIgnored private var loopSentence: (paragraph: Int, start: Int)?
    /// Начала предложений в абзацах главы — для шага по предложениям; считаются по мере надобности
    @ObservationIgnored private var sentenceStartsCache: [Int: [Int]] = [:]
    /// Системный голос читает одно предложение (включён повтор) — по его концу решаем: ещё раз или дальше
    @ObservationIgnored private var singlePiece: AVSpeechUtterance?
    /// На паузе: сколько секунд уже звучало текущее предложение (для ◀)
    @ObservationIgnored private var pausedElapsed = 0.0

    /// Фраза, приготовленная заранее (при открытии книги), — ещё не в плеере: звук не включается
    private struct Prepared {
        let samples: [Float]
        let rate: Double
        let before: TimeInterval
        let after: TimeInterval
        let paragraph: Int
        let range: NSRange
        let words: [(time: Double, range: NSRange)]
    }

    /// Заранее приготовленное начало чтения: какая книга, глава и абзац, каким голосом и на какой скорости,
    /// фразы по порядку и откуда продолжать после них
    private struct Preroll {
        let bookID: UUID
        let chapter: Int
        let index: Int
        /// С какого символа абзаца index (пришли от диктора — с начала предложения)
        var offset = 0
        let voice: NeuralVoice.BookVoice
        let speed: Float
        let items: [Prepared]
        let next: (paragraph: Int, offset: Int)
    }

    /// Готовится при запуске приложения для последней книги, которую читали вслух Kokoro на нейроядре, —
    /// одна на всё приложение: читалка создаётся заново при каждом открытии книги
    private static var preroll: Preroll?
    private static var prerollTask: Task<Void, Never>?
    /// Последняя книга, которую читали вслух: «id|язык»
    static let lastReadAloudKey = "last_read_aloud_book"
    /// Какая книга и глава сейчас в читалке — чтобы взять приготовленное при запуске
    @ObservationIgnored private var bookID: UUID?
    @ObservationIgnored private var chapterIndex = 0
    /// Какая книга и глава загружены для чтения (load) — прогрев не начинает чужую главу
    func isLoaded(book: UUID, chapter: Int) -> Bool { bookID == book && chapterIndex == chapter && !paragraphs.isEmpty }

    /// Готовый кусок в очереди плеера: что подсвечивать, сколько звучит, с какого сэмпла плеера начинается
    /// и когда (от его начала, в секундах) начинается каждое слово
    private struct Queued {
        let paragraph: Int
        let range: NSRange
        let seconds: Double
        var startSample: Int
        let words: [(time: Double, range: NSRange)]
        /// Начало предложения, к которому относится кусок: длинное предложение голос читает несколькими кусками
        let sentence: Int
        /// Звук куска — хранится и после того, как прозвучал: повтор и шаг назад играют его заново
        let buffer: AVAudioPCMBuffer
        /// Отдан плееру; при повторе куски после повторяемого предложения ждут
        var isScheduled: Bool
    }
    /// Сколько секунд звука готово вперёд; голос готовит дальше, пока запас меньше lookahead
    @ObservationIgnored private var queuedSeconds = 0.0
    private static let lookahead = 18.0
    /// Kokoro: запас больше — куски крупнее и выгоднее; чтение начинается (и после перебоя продолжается),
    /// когда готово 10 с: с меньшим запасом на iPhone 12 следующий кусок не успевает
    private static let kokoroLookahead = 30.0
    private static let kokoroStartBuffer = 10.0
    /// Kokoro на нейроядре: чтение начинается, когда готово 5 с речи (раньше ждали 16 с — из-за разной громкости
    /// первых фраз; теперь громкость каждой фразы выравнивается, см. leveled), дальше считает пачками по 16 с
    private static let kokoroMLStartBuffer = 5.0
    private static let kokoroMLBatch = 16.0
    /// Ждём запаса holdThreshold секунд, прежде чем играть (старт или перебой)
    @ObservationIgnored private var isHolding = false
    @ObservationIgnored private var holdThreshold = 0.0
    /// Пауза нейросетевого голоса — настоящая: готовый звук ждёт, продолжение сразу
    @ObservationIgnored private var neuralPaused = false
    @ObservationIgnored private var neuralIsKokoro = false
    @ObservationIgnored private var producerDone = false
    /// Нейросетевой голос не справился — до выхода из читалки читает системный
    @ObservationIgnored private var neuralFailed = false
    /// Замер Kokoro: сколько фраз, сколько готовил и сколько звучит
    @ObservationIgnored private var kokoroCheck = (count: 0, made: 0.0, length: 0.0, underruns: 0)
    /// В памяти запасной Piper (читал фразу, которую не смог Kokoro на нейроядре) — перед Kokoro выгрузить:
    /// вместе они не помещаются
    @ObservationIgnored private var fallbackVoiceLoaded = false
    /// Подписки на события звука — пока идёт чтение, снимаются при выходе из читалки
    @ObservationIgnored private var audioObservers: [NSObjectProtocol] = []

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Время чтения голосом идёт, пока он звучит, а не готовится
    private func reportTime() {
        ReadingTime.shared.setVoice(self, book: isPlaying && !isPreparing ? bookID : nil, title: bookTitle)
    }

    /// Текст главы для чтения
    func load(paragraphs: [String], chapterTitle: String, bookTitle: String, author: String, cover: Data?,
              bookID: UUID, chapter: Int) {
        self.paragraphs = paragraphs
        sentenceStartsCache = [:]
        self.bookID = bookID
        chapterIndex = chapter
        title = chapterTitle
        if bookTitle != self.bookTitle || artwork == nil {
            artwork = Self.artwork(cover: cover, title: bookTitle)
        }
        self.bookTitle = bookTitle
        self.author = author
        var total = 0
        offsets = paragraphs.map { paragraph in
            defer { total += (paragraph as NSString).length }
            return total
        }
        offsets.append(total)
    }

    /// Начать с абзаца; offset — с какого символа в нём («Читать отсюда» в карточке слова)
    func start(from index: Int, offset: Int = 0) {
        guard paragraphs.indices.contains(index) else { return }
        // Два голоса разом не нужны: живая озвучка LibriVox встаёт на паузу
        LiveAudioPlayer.shared.pause()
        // Приготовленное заранее (при запуске приложения или пока открыт плеер) — если с того же места, тем же голосом и скоростью
        let ready = recording() == nil ? takePreroll(for: index, offset: offset) : nil
        DeviceLog.write("▶️ абзац \(index): \(ready != nil ? "заготовка есть" : "заготовки нет")\(isWarming ? " (прогрев не успел)" : "")")
        pressedAt = Date()
        Self.cancelPreroll()
        isWarming = false
        // Виджет «Сейчас слушаете»: какая книга и глава читаются вслух
        if let bookID {
            AppGroup.defaults.set(bookID.uuidString, forKey: AppGroup.listeningBookKey)
            AppGroup.defaults.set(title, forKey: AppGroup.listeningChapterKey)
        }
        // Книгу читает Kokoro на нейроядре — при следующем запуске приложения она приготовит начало заранее
        if let bookID, let voice = NeuralVoice.shared.bookVoice(language: language ?? BookLanguage.english),
           case .kokoroML = voice.engine {
            UserDefaults.standard.set("\(bookID.uuidString)|\(language ?? BookLanguage.english)", forKey: Self.lastReadAloudKey)
        }
        stopSynthesizer()
        activateSession()
        setUpRemoteCommands()
        isPlaying = true
        isFollowingRecording = false
        word = nil
        if let ready {
            speakNeural(index, from: offset, voice: ready.voice, prepared: ready)
        } else {
            speak(index, from: offset)
        }
    }

    /// Запуск приложения в режиме «Чтение»: последняя книга, которую читали вслух Kokoro на нейроядре,
    /// тихо, без звука готовит первые ~16 с с места остановки — откроете её, ▶️ начнёт чтение сразу.
    /// Только если включено «Загружать при запуске» и книга английская
    static func prepareLastBook(in context: ModelContext) {
        guard AppScope.hasVoice, AppMode.current == .reading,
              UserDefaults.standard.object(forKey: KokoroML.preloadKey) as? Bool ?? true,
              let saved = UserDefaults.standard.string(forKey: lastReadAloudKey)?.split(separator: "|"), saved.count == 2,
              let id = UUID(uuidString: String(saved[0])), saved[1].hasPrefix("en"),
              let voice = NeuralVoice.shared.bookVoice(language: String(saved[1])), case .kokoroML = voice.engine,
              let book = try? context.fetch(FetchDescriptor<Book>(predicate: #Predicate { $0.id == id })).first else { return }
        let data = book.chaptersData
        let position = book.position
        let language = String(saved[1])
        let speed = neuralSpeedSetting()
        cancelPreroll()
        prerollTask = Task {
            let chapters = await Task.detached(priority: .utility) {
                (try? JSONDecoder().decode([BookChapter].self, from: data)) ?? []
            }.value
            // Глава и абзац, где остановились, — как в читалке: место чтения — абзац вверху экрана
            var start = 0
            var chapter = 0
            for (index, item) in chapters.enumerated() {
                if start + item.paragraphs.count > position || index == chapters.count - 1 {
                    chapter = index
                    break
                }
                start += item.paragraphs.count
            }
            guard chapters.indices.contains(chapter), !chapters[chapter].paragraphs.isEmpty, !Task.isCancelled else { return }
            let paragraphs = chapters[chapter].paragraphs
            let index = min(max(position - start, 0), paragraphs.count - 1)
            guard let ready = await makePreroll(paragraphs: paragraphs, from: index, voice: voice, speed: speed, language: language),
                  !Task.isCancelled else { return }
            preroll = Preroll(bookID: id, chapter: chapter, index: index, voice: voice, speed: speed, items: ready.items, next: ready.next)
            #if DEBUG
            print(String(format: "[TTS] при запуске приготовлено: %.1f с речи, глава %d, абзац %d", ready.seconds, chapter, index))
            fflush(stdout)
            #endif
        }
    }

    /// Первые ≥5 с речи (kokoroMLStartBuffer) с абзаца index — целыми кусками голоса, по предложениям со звуком и подсветкой, без плеера
    private static func makePreroll(paragraphs: [String], from index: Int, offset: Int = 0, voice: NeuralVoice.BookVoice, speed: Float,
                                    language: String) async -> (items: [Prepared], next: (paragraph: Int, offset: Int), seconds: Double)? {
        var items: [Prepared] = []
        var seconds = 0.0
        var next = (paragraph: index, offset: offset)
        var paragraphIndex = index
        filling: while paragraphIndex < paragraphs.count {
            let text = paragraphs[paragraphIndex]
            let pieces = SpokenText.pieces(of: text, from: paragraphIndex == index ? offset : 0, language: language).flatMap { limited($0) }
            // Как при чтении (producePiper): подряд идущие предложения — одним вызовом, звук режется обратно по предложениям
            for group in speechGroups(pieces, together: true) {
                let members = Array(pieces[group])
                guard !Task.isCancelled,
                      let generated = try? await NeuralVoice.shared.bookAudio(members.map(\.text).joined(separator: " "),
                                                                              voice: voice, speed: speed) else { return nil }
                let rate = Double(generated.audio.sampleRate)
                let parts = SpeechCut.pieces(leveled(generated.audio.samples), rate: rate, words: generated.words,
                                             texts: members.map(\.text))
                for (offset, (piece, part)) in zip(members, parts).enumerated() {
                    let number = group.lowerBound + offset
                    let before = number == 0 && SpokenText.isDialogue(text) ? 0.15 : 0
                    let isLast = number == pieces.count - 1
                    let after = offset < members.count - 1 ? 0 : isLast ? paragraphPause : sentencePause
                    items.append(Prepared(samples: part.samples, rate: rate, before: before, after: after, paragraph: paragraphIndex,
                                          range: range(of: piece), words: wordMarks(part.starts, piece: piece)))
                    seconds += Double(part.samples.count) / rate + before + after
                    next = isLast ? (paragraphIndex + 1, 0) : (paragraphIndex, piece.ends[piece.ends.count - 1])
                }
                if seconds >= kokoroMLStartBuffer { break filling }
            }
            paragraphIndex += 1
        }
        guard !items.isEmpty else { return nil }
        return (items: items, next: next, seconds: seconds)
    }

    private func takePreroll(for index: Int, offset: Int) -> Preroll? {
        guard let preroll = Self.preroll, preroll.bookID == bookID, preroll.chapter == chapterIndex, preroll.index == index,
              preroll.offset == offset,
              preroll.speed == neuralSpeed(),
              preroll.voice == NeuralVoice.shared.bookVoice(language: language ?? BookLanguage.english) else { return nil }
        return preroll
    }

    /// Приготовленное больше не нужно (чтение началось) — и недоготовленное не тратит нейроядро
    private static func cancelPreroll() {
        prerollTask?.cancel()
        prerollTask = nil
        preroll = nil
    }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        utteranceStart = nil
        if neuralTask != nil {
            // Нейросетевой голос — настоящая пауза: готовый звук не выбрасываем, продолжение сразу
            pausedElapsed = sentenceElapsed()
            neuralPaused = true
            player.pause()
            wordTask?.cancel()
            isPreparing = false
        } else {
            // Не pauseSpeaking: после нескольких пауз с экрана блокировки continueSpeaking
            // «играет» без звука. Останавливаем, а продолжаем заново с этого слова
            stopSynthesizer()
        }
        updateNowPlaying()
    }

    // MARK: - Шаг по предложениям и повтор

    /// ▶ в плеере, ⏭ на экране блокировки, двойное нажатие на наушниках — следующее предложение
    func nextSentence() {
        guard let place = currentPlace() else { return }
        if let target = SentenceStep.next(paragraph: place.paragraph, location: place.location, paragraphCount: paragraphs.count,
                                          starts: { sentenceStarts($0) }) {
            go(to: target)
        } else {
            // Дальше в главе ни одного предложения — следующую главу читалка откроет сама
            stopSynthesizer()
            isPlaying = false
            paragraph = nil
            word = nil
            onChapterEnd?()
        }
    }

    /// ◀ в плеере, ⏮ на экране блокировки, тройное нажатие на наушниках — как в музыкальном плеере:
    /// предложение звучит дольше 2 с — оно же сначала, только началось — предыдущее
    func previousSentence() {
        guard let place = currentPlace() else { return }
        if let target = SentenceStep.back(paragraph: place.paragraph, location: place.location, elapsed: sentenceElapsed(),
                                          repeating: repeatsSentence, starts: { sentenceStarts($0) }) {
            go(to: target)
        } else {
            start(from: place.paragraph)
        }
    }

    /// Нажали на фразу в плеере — читать с неё: её звук уже готов — сразу, иначе голос готовит его
    func read(from paragraph: Int, at location: Int) {
        if let target = SentenceStep.current(paragraph: paragraph, location: location, starts: { sentenceStarts($0) }) {
            go(to: target)
        } else {
            start(from: paragraph, offset: location)
        }
    }

    /// Включили «Повтор предложения» — текущее звучит снова с начала и дальше по кругу; выключили — чтение идёт дальше
    func setRepeatsSentence(_ on: Bool) {
        guard on != repeatsSentence else { return }
        repeatsSentence = on
        if let item = queue.first {
            if on {
                loopSentence = (item.paragraph, item.sentence)
                replay(from: firstIndex(ofSentence: item.paragraph, item.sentence) ?? history.count, play: isPlaying)
            } else {
                // Куски после повторявшегося предложения — в плеер, следом за ним
                for position in queue.indices where !queue[position].isScheduled {
                    queue[position] = scheduled(queue[position])
                }
            }
            return
        }
        // Системный голос: включили — текущее предложение сначала, одно; выключили — по его концу читаем дальше (finished)
        guard on, neuralTask == nil, isPlaying, let paragraph else { return }
        let from = sentenceStart(paragraph: paragraph, location: word?.location ?? 0)
        stopSynthesizer()
        speakSystem(paragraph, from: from)
    }

    /// Где сейчас чтение: абзац и символ — кусок, который звучит (нейроголос), или произносимое слово (системный голос)
    private func currentPlace() -> (paragraph: Int, location: Int)? {
        guard !isFollowingRecording else { return nil }
        if let item = queue.first { return (item.paragraph, item.range.location) }
        guard let paragraph else { return nil }
        return (paragraph, word?.location ?? 0)
    }

    /// Перейти к предложению: его звук уже есть (прозвучал недавно или приготовлен вперёд) — сразу с него,
    /// иначе голос готовит заново с его начала
    private func go(to target: SentenceStep.Target) {
        if repeatsSentence { loopSentence = (target.paragraph, target.start) }
        if neuralTask != nil,
           let index = (history + queue).firstIndex(where: { $0.paragraph == target.paragraph && $0.range.location == target.start }) {
            LiveAudioPlayer.shared.pause()
            activateSession()
            replay(from: index, play: true)
            return
        }
        start(from: target.paragraph, offset: target.offset)
    }

    /// Где в абзаце начинается каждое предложение — как его делит голос; пусто — абзац без слов
    private func sentenceStarts(_ index: Int) -> [Int] {
        if let cached = sentenceStartsCache[index] { return cached }
        guard paragraphs.indices.contains(index) else { return [] }
        let starts = SpokenText.pieces(of: paragraphs[index], from: 0, language: language ?? BookLanguage.english).map { $0.starts[0] }
        sentenceStartsCache[index] = starts
        return starts
    }

    /// Начало предложения, в котором стоит символ location
    private func sentenceStart(paragraph: Int, location: Int) -> Int {
        let starts = sentenceStarts(paragraph)
        return SentenceStep.index(in: starts, at: location).map { starts[$0] } ?? location
    }

    /// Сколько звука в очереди ещё не прозвучало: queuedSeconds считает играющий кусок целиком, пока он не доиграет
    private func unplayedSeconds() -> TimeInterval {
        guard let item = queue.first, item.isScheduled, let rate = playerRate, let nodeTime = player.lastRenderTime,
              let time = player.playerTime(forNodeTime: nodeTime) else { return queuedSeconds }
        let played = min(max(Double(Int(time.sampleTime) - item.startSample) / rate, 0), item.seconds)
        return max(queuedSeconds - played, 0)
    }

    /// Сколько секунд уже звучит текущее предложение — для ◀
    private func sentenceElapsed() -> TimeInterval {
        if neuralPaused { return pausedElapsed }
        if let item = queue.first {
            guard let rate = playerRate, let nodeTime = player.lastRenderTime,
                  let time = player.playerTime(forNodeTime: nodeTime) else { return 0 }
            // Начало предложения — его первый кусок: длинное предложение звучит несколькими
            var start = item.startSample
            for earlier in history.reversed() {
                guard earlier.paragraph == item.paragraph, earlier.sentence == item.sentence, earlier.startSample < start else { break }
                start = earlier.startSample
            }
            return max(Double(Int(time.sampleTime) - start) / rate, 0)
        }
        // Системный голос — с начала произнесения; на паузе он остановлен: ушли от начала предложения — «давно»
        if let utteranceStart { return Date().timeIntervalSince(utteranceStart) }
        guard let paragraph, let word else { return 0 }
        return word.location > sentenceStart(paragraph: paragraph, location: word.location) ? .infinity : 0
    }

    /// Первый кусок предложения среди прозвучавшего и приготовленного (history + queue по порядку)
    private func firstIndex(ofSentence paragraph: Int, _ sentence: Int) -> Int? {
        (history + queue).firstIndex { $0.paragraph == paragraph && $0.sentence == sentence }
    }

    /// Играть с куска index (history + queue по порядку) — звук раскладывается по плееру заново, голос его не считает.
    /// lead — тишина перед ним (пауза перед повтором). При повторе плееру отдаётся только повторяемое предложение.
    /// play — false: на паузе только раскладываем, ▶️ продолжит отсюда
    private func replay(from index: Int, lead: TimeInterval = 0, play: Bool) {
        let all = history + queue
        guard all.indices.contains(index), let rate = playerRate else { return }
        scheduleRound += 1
        player.stop()
        scheduledSamples = 0
        if lead > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
           let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(lead * rate)),
           let channel = silence.floatChannelData?[0] {
            silence.frameLength = silence.frameCapacity
            channel.initialize(repeating: 0, count: Int(silence.frameLength))
            player.scheduleBuffer(silence)
            scheduledSamples = Int(silence.frameLength)
        }
        history = Array(all[..<index])
        queue = Array(all[index...])
        queuedSeconds = queue.reduce(0) { $0 + $1.seconds }
        if repeatsSentence { loopSentence = (queue[0].paragraph, queue[0].sentence) }
        for position in queue.indices {
            queue[position].isScheduled = false
            let item = queue[position]
            if repeatsSentence, !(isLoopSentence(item) && (position == 0 || queue[position - 1].isScheduled)) { continue }
            queue[position] = scheduled(item)
        }
        trimHistory()
        pausedElapsed = 0
        if play {
            neuralPaused = false
            isHolding = false
            isPreparing = false
            isPlaying = true
            if !audioEngine.isRunning { try? audioEngine.start() }
            player.play()
            followWords()
        }
        showCurrent()
    }

    /// Кусок — в плеер, следом за уже отданными
    private func scheduled(_ item: Queued) -> Queued {
        var item = item
        item.startSample = scheduledSamples
        item.isScheduled = true
        scheduledSamples += Int(item.buffer.frameLength)
        let current = generation
        let round = scheduleRound
        player.scheduleBuffer(item.buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in self?.bufferPlayed(current, round: round) }
        }
        return item
    }

    private func isLoopSentence(_ item: Queued) -> Bool {
        guard let loopSentence else { return false }
        return item.paragraph == loopSentence.paragraph && item.sentence == loopSentence.start
    }

    /// Прозвучавшее храним ~30 с — дальше старое выбрасываем; повторяемое предложение — целиком, даже очень длинное
    private func trimHistory() {
        var total = history.reduce(0) { $0 + $1.seconds }
        while total > Self.historySeconds, history.count > 1, !(repeatsSentence && isLoopSentence(history[0])) {
            total -= history.removeFirst().seconds
        }
    }

    /// Голос книги — заранее в память: Kokoro на нейроядре загружается ~25 с, первая фраза не ждёт
    func preloadVoice() {
        guard AppScope.hasVoice, let voice = NeuralVoice.shared.bookVoice(language: language ?? BookLanguage.english),
              case .kokoroML = voice.engine else { return }
        KokoroML.shared.preload()
    }

    /// Скорость сменили во время чтения — дальше с этого же слова уже на новой (абзац отдан голосу целиком)
    func speedChanged() {
        #if DEBUG
        print("[TTS] перезапуск с текущего места (скорость или звук переключился)")
        fflush(stdout)
        #endif
        // Записанная озвучка: скорость — у проигрывателя, без перезапуска (движок остановлен — звук переключился, тогда как обычно)
        if isPlayingRecording, audioEngine.isRunning {
            timePitch.rate = stretch
            return
        }
        // На паузе готовый звук — на старой скорости: выбрасываем, продолжение приготовит заново
        if neuralPaused {
            stopNeural()
            return
        }
        guard isPlaying, let paragraph else { return }
        // При повторе — с начала повторяемого предложения, а не с середины
        let from = repeatsSentence ? sentenceStart(paragraph: paragraph, location: word?.location ?? 0) : word?.location ?? 0
        stopSynthesizer()
        speak(paragraph, from: from)
    }

    /// Сменили голос: пауза на этом же слове, готовый звук старого голоса выбрасывается — ▶️ продолжит уже новым.
    /// Сам новый голос не включается
    func voiceChanged() {
        pause()
        if neuralPaused { stopNeural() }
        // Прежний голос мог не справиться — новому даём попробовать, иначе любой выбранный голос звучал бы системным
        neuralFailed = false
    }

    func resume() {
        guard !isPlaying, let paragraph else { return }
        LiveAudioPlayer.shared.pause()
        activateSession()
        isPlaying = true
        if neuralPaused {
            neuralPaused = false
            if isHolding {
                isPreparing = true
                startPlaybackIfReady()
            } else {
                if !audioEngine.isRunning { try? audioEngine.start() }
                player.play()
                followWords()
            }
            updateNowPlaying()
            return
        }
        speak(paragraph, from: word?.location ?? 0)
    }

    /// Выход из читалки: тишина, подсветка снимается, экран блокировки очищается
    /// Плеер открыт, а чтение ещё не началось: тихо, без звука готовим первые фразы с этого места (Kokoro на нейроядре).
    /// Нажмут ▶️ отсюда — чтение начнётся сразу. Пока готовим, кнопка серая (isWarming)
    func prepareStart(from index: Int, offset: Int = 0) {
        guard !isPlaying, paragraph == nil, paragraphs.indices.contains(index), let bookID, recording() == nil,
              let voice = NeuralVoice.shared.bookVoice(language: language ?? BookLanguage.english),
              case .kokoroML = voice.engine, KokoroML.shared.isReady else { return }
        let speed = neuralSpeed()
        // Уже приготовлено для этого места — ничего не делаем
        if let ready = Self.preroll, ready.bookID == bookID, ready.chapter == chapterIndex, ready.index == index,
           ready.offset == offset, ready.speed == speed, ready.voice == voice { return }
        Self.cancelPreroll()
        let chapter = chapterIndex, paragraphs = paragraphs, language = language ?? BookLanguage.english
        isWarming = true
        let began = Date()
        DeviceLog.write("прогрев: начат, абзац \(index), символ \(offset)")
        Self.prerollTask = Task { [weak self] in
            let ready = await Self.makePreroll(paragraphs: paragraphs, from: index, offset: offset, voice: voice, speed: speed,
                                               language: language)
            guard !Task.isCancelled else { return }
            DeviceLog.write(String(format: "прогрев: готов за %.1f с, речи %.1f с", Date().timeIntervalSince(began), ready?.seconds ?? 0))
            if let ready {
                Self.preroll = Preroll(bookID: bookID, chapter: chapter, index: index, offset: offset, voice: voice, speed: speed,
                                       items: ready.items, next: ready.next)
                #if DEBUG
                print(String(format: "[TTS] в плеере приготовлено: %.1f с речи, абзац %d", ready.seconds, index))
                fflush(stdout)
                #endif
            }
            self?.isWarming = false
        }
    }

    /// Подсветить слово, которое сейчас читает диктор (paragraph — номер абзаца в главе). Пока звучит нейроголос — не трогаем
    func follow(paragraph: Int, word: NSRange) {
        guard !isPlaying else { return }
        isFollowingRecording = true
        if self.paragraph != paragraph { self.paragraph = paragraph }
        if self.word != word { self.word = word }
    }

    /// Диктор замолчал или сменили голос — подсветка под запись снимается
    func stopFollowing() {
        guard isFollowingRecording else { return }
        isFollowingRecording = false
        paragraph = nil
        word = nil
    }

    func stop() {
        isPlaying = false
        isFollowingRecording = false
        // Готовили начало для прежнего места — бросаем (приготовленное целиком остаётся: вернутся туда же — начнёт сразу)
        if isWarming {
            Self.prerollTask?.cancel()
            Self.prerollTask = nil
            isWarming = false
        }
        paragraph = nil
        word = nil
        stopSynthesizer()
        audioEngine.stop()
        audioObservers.forEach(NotificationCenter.default.removeObserver)
        audioObservers = []
        TextToSpeechManager.keepsSessionActive = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Речь

    private func speak(_ index: Int, from offset: Int = 0) {
        if !neuralFailed, let voice = NeuralVoice.shared.bookVoice(language: language ?? BookLanguage.english) {
            speakNeural(index, from: offset, voice: voice, recorded: recording(voice))
        } else {
            speakSystem(index, from: offset)
        }
    }

    /// Абзац (с символа offset) — системному голосу сразу всеми предложениями: между ними паузы, но без задержек на запуск.
    /// При повторе — одно предложение, по его концу решаем, что дальше (finished). delay — пауза перед ним (перед повтором)
    private func speakSystem(_ index: Int, from offset: Int = 0, delay: TimeInterval = 0) {
        paragraph = index
        let text = paragraphs[index]
        let start = offset > 0 && offset < (text as NSString).length ? offset : 0
        word = start > 0 ? word : nil
        maps = [:]
        lastPiece = nil
        singlePiece = nil
        utteranceStart = nil
        var pieces = SpokenText.pieces(of: text, from: start, language: language ?? BookLanguage.english)
        guard !pieces.isEmpty else {
            // Абзац без слов («* * *», одна сноска) — сразу дальше
            paragraphFinished()
            return
        }
        let single = repeatsSentence
        if single { pieces = [pieces[0]] }
        let voice = currentVoice()
        let rate = currentRate()
        for (number, piece) in pieces.enumerated() {
            let utterance = AVSpeechUtterance(string: piece.text)
            utterance.voice = voice
            utterance.rate = rate
            // Перед репликой — вдох
            if number == 0, start == 0, SpokenText.isDialogue(text) { utterance.preUtteranceDelay = 0.15 }
            if number == 0, delay > 0 { utterance.preUtteranceDelay = delay }
            let isLast = number == pieces.count - 1
            utterance.postUtteranceDelay = isLast ? Self.paragraphPause : Self.sentencePause
            maps[ObjectIdentifier(utterance)] = piece
            if single {
                singlePiece = utterance
            } else if isLast {
                lastPiece = utterance
            }
            synthesizer.speak(utterance)
        }
        updateNowPlaying()
    }

    private func currentVoice() -> AVSpeechSynthesisVoice? {
        if let language { return SpeechSettings.bestVoice(language: language) }
        let accent = UserDefaults.standard.string(forKey: SpeechSettings.accentKey) ?? SpeechSettings.defaultAccent
        let identifier = UserDefaults.standard.string(forKey: SpeechSettings.voiceKey) ?? ""
        return SpeechSettings.resolveVoice(accent: accent, identifier: identifier)
    }

    private func currentRate() -> Float {
        SpeechSettings.systemRate(speed: BookSpeed.current)
    }

    private func stopSynthesizer() {
        maps = [:]
        lastPiece = nil
        singlePiece = nil
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
            // Остановленный посреди фразы голос iOS иногда глохнет: фразы, отданные сразу после остановки (шаг, повтор,
            // смена скорости), и все следующие не звучат. Новый голос начинает сразу
            synthesizer.delegate = nil
            synthesizer = AVSpeechSynthesizer()
            synthesizer.delegate = self
        }
        stopNeural()
    }

    private func finished(_ utterance: AVSpeechUtterance) {
        guard let piece = maps[ObjectIdentifier(utterance)], isPlaying else { return }
        calibrate(utterance)
        if utterance === singlePiece, let paragraph {
            singlePiece = nil
            if repeatsSentence {
                // Повтор: то же предложение с начала, после паузы
                speakSystem(paragraph, from: sentenceStart(paragraph: paragraph, location: piece.starts[0]), delay: Self.repeatPause)
            } else if let next = SentenceStep.next(paragraph: paragraph, location: piece.starts[0], paragraphCount: paragraphs.count,
                                                   starts: { sentenceStarts($0) }),
                      next.paragraph == paragraph {
                // Повтор выключили — дальше по абзацу со следующего предложения
                speakSystem(paragraph, from: next.offset)
            } else {
                paragraphFinished()
            }
            return
        }
        if utterance === lastPiece { paragraphFinished() }
    }

    private func paragraphFinished() {
        guard let paragraph else { return }
        word = nil
        if paragraphs.indices.contains(paragraph + 1) {
            speak(paragraph + 1)
        } else {
            // Следующую главу читалка готовит сама и продолжает чтение
            isPlaying = false
            self.paragraph = nil
            onChapterEnd?()
        }
    }

    /// Произносимое слово в предложении → то же место в абзаце
    private func spoke(_ range: NSRange, in utterance: AVSpeechUtterance) {
        guard let piece = maps[ObjectIdentifier(utterance)], !piece.starts.isEmpty else { return }
        let lower = min(range.location, piece.starts.count - 1)
        let upper = min(max(range.location + range.length, lower + 1), piece.starts.count)
        let start = piece.starts[lower]
        word = NSRange(location: start, length: max(piece.ends[upper - 1] - start, 1))
    }

    /// Сессия звука — общая с озвучкой слов; пока идёт чтение, озвучка слов её не выключает.
    /// Без .duckOthers: приглушающее приложение iOS не считает плеером — кнопка наушников
    /// и экран блокировки достались бы другому. Музыка на время книги встаёт на паузу
    private func activateSession() {
        TextToSpeechManager.keepsSessionActive = true
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        observeAudio()
    }

    private func observeAudio() {
        guard audioObservers.isEmpty else { return }
        let center = NotificationCenter.default
        audioObservers = [
            // Наушники вынули — пауза, как у любого плеера
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
                let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                guard reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
                MainActor.assumeIsolated { self?.pause() }
            },
            // Звук переключился на другое устройство — плеер нейросетевого голоса остановлен, продолжаем с предложения
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: audioEngine, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.speedChanged() }
            },
        ]
    }

    /// Предложение прочитано без пауз — уточняем скорость голоса для полоски времени
    private func calibrate(_ utterance: AVSpeechUtterance) {
        let length = (utterance.speechString as NSString).length
        guard let utteranceStart, length > 40 else { return }
        let seconds = Date().timeIntervalSince(utteranceStart) - utterance.postUtteranceDelay
        guard seconds > 1 else { return }
        charsPerSecond = charsPerSecond * 0.6 + Double(length) / seconds * 0.4
    }

    private func started(_ utterance: AVSpeechUtterance) {
        guard maps[ObjectIdentifier(utterance)] != nil else { return }
        utteranceStart = Date()
        updateNowPlaying()
    }

    // MARK: - Нейросетевой голос

    /// Звук готовится вперёд, пока звучит готовое, — главы идут без пауз. Piper — по предложению,
    /// Kokoro — большими кусками (см. produceKokoro). Подсвечивается предложение целиком: время отдельных слов
    /// модель не отдаёт. Пока запас не накоплен, на ▶️ крутится индикатор
    private func speakNeural(_ index: Int, from offset: Int, voice: NeuralVoice.BookVoice, prepared: Preroll? = nil,
                              recorded: (chapter: AudiobookChapter, url: URL)? = nil) {
        stopNeural()
        isPlayingRecording = recorded != nil
        recordedSpeed = recorded.map { $0.chapter.speed ?? BookSpeed.oldRecordingSpeed } ?? 1
        timePitch.rate = stretch
        paragraph = index
        isPreparing = true
        // Kokoro на процессоре не успевает короткими фразами — ему большие куски; Piper и Kokoro на нейроядре — по предложению
        let isKokoro = if case .sherpa(.kokoro) = voice.engine { true } else { false }
        neuralIsKokoro = isKokoro
        holdThreshold = isKokoro ? Self.kokoroStartBuffer : 0
        // Kokoro на нейроядре: с запасом перед стартом громкость ровная — без него на iPhone 12
        // первые фразы звучали заметно громче остальных
        if case .kokoroML = voice.engine { holdThreshold = Self.kokoroMLStartBuffer }
        // Запись готова целиком: запас не копим, играем сразу, и замер скорости Kokoro не нужен
        if recorded != nil {
            neuralIsKokoro = false
            holdThreshold = 0
        }
        isHolding = true
        let current = generation
        let language = language ?? BookLanguage.english
        let speed = neuralSpeed()
        // Приготовленное заранее — сразу в плеер: запас уже есть, чтение начинается без ожидания
        for item in prepared?.items ?? [] {
            guard enqueue(item.samples[...], rate: item.rate, before: item.before, after: item.after, paragraph: item.paragraph,
                          range: item.range, words: item.words, generation: current) else {
                fail(paragraph: item.paragraph, from: item.range.location)
                return
            }
        }
        let from: (paragraph: Int, offset: Int) = prepared?.next ?? (index, offset)
        let paragraphCount = paragraphs.count
        neuralTask = Task {
            if let recorded {
                await produceRecorded(recorded.chapter, url: recorded.url, from: index, offset: offset, generation: current)
            } else if from.paragraph < paragraphCount {
                if isKokoro {
                    await produceKokoro(from: from.paragraph, offset: from.offset, voice: voice, speed: speed, language: language,
                                        generation: current)
                } else {
                    await producePiper(from: from.paragraph, offset: from.offset, voice: voice, speed: speed, language: language,
                                       generation: current)
                }
            }
            guard generation == current else { return }
            producerDone = true
            if queue.isEmpty {
                chapterFinished()
            } else {
                startPlaybackIfReady()
            }
        }
    }

    /// Куски абзаца, которые голос говорит одним вызовом. Kokoro на нейроядре — подряд идущие предложения вместе,
    /// до 150 знаков (как запись озвучки): отдельное «Oh dear!» он говорит смазанно, с секундой тишины вокруг.
    /// Piper — по одному: он и так звучит ровно
    static func speechGroups(_ pieces: [SpokenText.Piece], together: Bool) -> [Range<Int>] {
        together
            ? SpeechCut.groups(pieces.map { (length: $0.text.count, speaker: 0) }, limit: 150)
            : pieces.indices.map { $0..<($0 + 1) }
    }

    /// Piper готовит быстро — по предложению, с паузами чтеца между ними. Kokoro на нейроядре — подряд идущие предложения
    /// абзаца одним вызовом (speechGroups), звук режется обратно по предложениям (SpeechCut.pieces) — так же, как в записи
    /// озвучки. И при заблокированном экране (видеоядро он не использует); не справился с куском — его читает Piper (если скачан)
    private func producePiper(from index: Int, offset: Int, voice: NeuralVoice.BookVoice, speed: Float,
                              language: String, generation current: Int) async {
        let isKokoroML = if case .kokoroML = voice.engine { true } else { false }
        let fallbackVoice = isKokoroML ? NeuralVoice.shared.piperBookVoice(language: language) : nil
        var paragraphIndex = index
        var from = offset
        while paragraphIndex < paragraphs.count {
            let text = paragraphs[paragraphIndex]
            let sentences = SpokenText.pieces(of: text, from: from, language: language)
            let pieces = isKokoroML ? sentences.flatMap { Self.limited($0) } : sentences
            for group in Self.speechGroups(pieces, together: isKokoroML) {
                guard await waitForRoom(limit: Self.lookahead, generation: current) else { return }
                // Kokoro на нейроядре считает пачками: набрал запас — отдыхает, пока не останется 6 с
                // (так проверено: громкость ровная, и батарея меньше греется). Остаток — без уже прозвучавшего: кусок
                // в 10 с считался бы запасом, пока не доиграет, и следующий начинали бы готовить в тишине (пауза ~1 с)
                if isKokoroML, queuedSeconds >= Self.kokoroMLBatch {
                    #if DEBUG
                    print("[TTS] \(Self.clock()) расчёты СТОП (запас \(Int(queuedSeconds)) с)")
                    fflush(stdout)
                    #endif
                    while unplayedSeconds() >= 6 || neuralPaused, generation == current, !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(200))
                    }
                    guard generation == current, !Task.isCancelled else { return }
                }
                if isKokoroML { await releaseFallbackVoice() }
                let members = Array(pieces[group])
                guard let result = await generate(members.map(\.text).joined(separator: " "), voice: voice, speed: speed,
                                                  generation: current, fallback: (paragraphIndex, members[0].starts[0]),
                                                  retry: fallbackVoice) else { return }
                let rate = Double(result.audio.sampleRate)
                // Kokoro на нейроядре — по предложениям, без тишины модели по краям (и прочитанное запасным Piper — по длине текста);
                // Piper — как есть
                let parts = isKokoroML
                    ? SpeechCut.pieces(result.audio.samples, rate: rate, words: result.words, texts: members.map(\.text))
                    : [(samples: result.audio.samples, starts: result.words)]
                #if DEBUG
                if let words = result.words {
                    print("[TTS] слова: модель \(words.count), подсветка \(parts.allSatisfy { $0.starts != nil } ? "по словам" : "по предложению"), предложений \(members.count) — «\(members[0].text.prefix(40))»")
                    fflush(stdout)
                }
                #endif
                for (offset, (piece, part)) in zip(members, parts).enumerated() {
                    let number = group.lowerBound + offset
                    // Перед репликой — вдох; после предложения — короткая пауза, после абзаца — длиннее;
                    // между предложениями одного куска — пауза самой модели
                    let before = number == 0 && from == 0 && SpokenText.isDialogue(text) ? 0.15 : 0
                    let after = offset < members.count - 1 ? 0 : number == pieces.count - 1 ? Self.paragraphPause : Self.sentencePause
                    // Piper и Kokoro на процессоре не отдают время слов — считаем приблизительно (если не выключено в «Озвучке»)
                    let starts = part.starts ?? (isKokoroML || !NeuralVoice.estimatesWordTimes
                                                 ? nil
                                                 : Self.estimatedStarts(piece: piece, samples: part.samples, rate: rate))
                    guard enqueue(part.samples[...], rate: rate, before: before, after: after, paragraph: paragraphIndex,
                                  range: Self.range(of: piece), words: Self.wordMarks(starts, piece: piece), generation: current) else {
                        fail(paragraph: paragraphIndex, from: piece.starts[0])
                        return
                    }
                }
            }
            paragraphIndex += 1
            from = 0
        }
    }

    /// Kokoro на каждый вызов тратит ~1,35 с «разгона» (iPhone 12) плюс ~0,8 с на секунду речи — короткими фразами
    /// он не успевает, большими кусками успевает. Поэтому куски — через абзацы, размером по запасу: успеет
    /// приготовиться, пока звучит готовое (от 8 до 25 с речи). Чтение начинается, когда готово 10 с.
    /// Звук куска делится обратно на предложения — подсветка идёт по ним
    private func produceKokoro(from index: Int, offset: Int, voice: NeuralVoice.BookVoice, speed: Float,
                               language: String, generation current: Int) async {
        var sentences: [(paragraph: Int, piece: SpokenText.Piece, endsParagraph: Bool)] = []
        var nextParagraph = index
        var from = offset
        while true {
            guard await waitForRoom(limit: Self.kokoroLookahead, generation: current) else { return }
            // До старта — стартовый запас; дальше — 85% того, что уже готово
            let seconds = isHolding && queue.isEmpty ? holdThreshold : min(max(queuedSeconds * 0.85, 8), 25)
            let target = max(Int(seconds * charsPerSecond), 40)
            var length = sentences.reduce(0) { $0 + $1.piece.text.count }
            while length < target, nextParagraph < paragraphs.count {
                let pieces = SpokenText.pieces(of: paragraphs[nextParagraph], from: from, language: language)
                for (number, piece) in pieces.enumerated() {
                    sentences.append((nextParagraph, piece, number == pieces.count - 1))
                    length += piece.text.count
                }
                nextParagraph += 1
                from = 0
            }
            guard !sentences.isEmpty else { return }
            // Кусок — целые предложения, пока не набрана нужная длина
            var batch: [(paragraph: Int, piece: SpokenText.Piece, endsParagraph: Bool)] = []
            var batchLength = 0
            while let next = sentences.first, batch.isEmpty || batchLength + next.piece.text.count <= target {
                batch.append(sentences.removeFirst())
                batchLength += next.piece.text.count
            }
            let first = batch[0]
            guard let result = await generate(batch.map(\.piece.text).joined(separator: " "), voice: voice, speed: speed,
                                              generation: current, fallback: (first.paragraph, first.piece.starts[0])) else { return }
            let rate = Double(result.audio.sampleRate)
            if NeuralVoice.shared.checksKokoroSpeed,
               kokoroCantKeepUp(made: result.made, length: Double(result.audio.samples.count) / rate) {
                switchFromKokoro(paragraph: first.paragraph, from: first.piece.starts[0])
                return
            }
            // Границы предложений — по длине текста (с поправкой на паузу после каждого), подогнанные к тишине
            let pause = Int(charsPerSecond * 0.35)
            let parts = SpeechCut.split(result.audio.samples, rate: rate, weights: batch.map { $0.piece.text.count + pause })
            for (number, (sentence, part)) in zip(batch, parts).enumerated() {
                let after = number < batch.count - 1 ? 0 : sentence.endsParagraph ? Self.paragraphPause : Self.sentencePause
                guard enqueue(result.audio.samples[part], rate: rate, before: 0, after: after, paragraph: sentence.paragraph,
                              range: Self.range(of: sentence.piece), generation: current) else {
                    fail(paragraph: sentence.paragraph, from: sentence.piece.starts[0])
                    return
                }
            }
        }
    }

    /// Во сколько раз проигрыватель ускоряет или замедляет готовый звук
    private var stretch: Float { Float(BookSpeed.current / max(recordedSpeed, 0.1)) }

    /// Записанная озвучка текущей главы тем голосом, которым читает книга сейчас; nil — записи нет.
    /// Включена многоголосая запись — сначала она (по героям, если есть разметка, иначе одним голосом реплик),
    /// нет её у главы — обычная запись тем же голосом
    private func recording(_ voice: NeuralVoice.BookVoice? = nil) -> (chapter: AudiobookChapter, url: URL)? {
        #if DEBUG
        // Проверка чтения вслух с компьютера (DebugLiveReading) — живым голосом, даже если глава записана
        if DebugLiveReading.ignoresRecordings { return nil }
        #endif
        guard !neuralFailed, let bookID, !paragraphs.isEmpty,
              let voice = voice ?? NeuralVoice.shared.bookVoice(language: language ?? BookLanguage.english) else { return nil }
        var keys = [AudiobookStore.currentKey(voice, title: bookTitle)]
        if let dialogue = NeuralVoice.dialogueVoice(for: voice) { keys.append(AudiobookStore.voiceKey(voice, dialogue: dialogue)) }
        keys.append(AudiobookStore.voiceKey(voice))
        var tried = Set<String>()
        for key in keys where tried.insert(key).inserted {
            if let found = AudiobookStore.chapter(book: bookID, key: key, index: chapterIndex, paragraphCount: paragraphs.count) {
                return found
            }
        }
        return nil
    }

    /// Вместо голоса — звук из файла: предложение за предложением в тот же плеер, с той же подсветкой и паузами
    private func produceRecorded(_ chapter: AudiobookChapter, url: URL, from index: Int, offset: Int,
                                 generation current: Int) async {
        guard let file = try? AVAudioFile(forReading: url) else {
            fail(paragraph: index, from: offset)
            return
        }
        let first = chapter.segments.firstIndex { $0.paragraph > index || ($0.paragraph == index && $0.location + $0.length > offset) }
            ?? chapter.segments.count
        for segment in chapter.segments[first...] {
            guard await waitForRoom(limit: Self.lookahead, generation: current) else { return }
            guard let samples = AudiobookStore.samples(from: file, start: segment.start, frames: segment.frames) else {
                fail(paragraph: segment.paragraph, from: segment.location)
                return
            }
            let words = segment.words.map { (time: $0.time, range: NSRange(location: $0.location, length: $0.length)) }
            guard enqueue(samples[...], rate: chapter.rate, before: segment.before, after: segment.after,
                          paragraph: segment.paragraph, range: NSRange(location: segment.location, length: segment.length),
                          words: words, generation: current) else {
                fail(paragraph: segment.paragraph, from: segment.location)
                return
            }
        }
    }

    /// Ждём, пока запас не опустится ниже limit; на паузе не готовим — модель свободна для слов из карточки.
    /// false — чтение остановлено или начато заново
    private func waitForRoom(limit: Double, generation current: Int) async -> Bool {
        while queuedSeconds >= limit || neuralPaused, generation == current, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(200))
        }
        return generation == current && !Task.isCancelled
    }

    /// Kokoro на нейроядре и Piper не держим в памяти вместе: iOS закрывала приложение (Kokoro ~700 МБ).
    /// Прошлую фразу читал запасной Piper — выгрузить его, дальше снова Kokoro
    private func releaseFallbackVoice() async {
        guard fallbackVoiceLoaded else { return }
        fallbackVoiceLoaded = false
        await NeuralVoice.shared.unloadEngine()
    }

    /// Звук от модели и сколько он готовился; модель не справилась — дальше системным голосом (nil).
    /// retry — голос на случай, если этот не справился (Kokoro на нейроядре — запасной Piper на эту фразу)
    private func generate(_ text: String, voice: NeuralVoice.BookVoice, speed: Float, generation current: Int,
                          fallback: (paragraph: Int, offset: Int), retry: NeuralVoice.BookVoice? = nil) async
        -> (audio: NeuralVoiceEngine.Audio, made: Double, words: [Double]?)? {
        let began = Date()
        do {
            let generated = try await NeuralVoice.shared.bookAudio(text, voice: voice, speed: speed)
            var audio = generated.audio
            guard generation == current else { return nil }
            // Каждый кусок модель выдаёт со своей громкостью — выравниваем, чтобы чтение не «скакало»
            audio = NeuralVoiceEngine.Audio(samples: Self.leveled(audio.samples), sampleRate: audio.sampleRate)
            let made = Date().timeIntervalSince(began)
            #if DEBUG
            let length = Double(audio.samples.count) / Double(audio.sampleRate)
            let state = UIApplication.shared.applicationState == .active ? "открыто" : "В ФОНЕ"
            let engine = if case .kokoroML = voice.engine { "Kokoro-нейроядро" } else { "sherpa (Piper/Kokoro-процессор)" }
            print(String(format: "[TTS] %@, %@: %.2f с готовил → %.2f с звука (×%.2f), запас %.1f с, %d симв., до лимита памяти %.0f МБ",
                         engine, state, made, length, made / max(length, 0.01), queuedSeconds, text.count,
                         Double(os_proc_available_memory()) / 1_048_576))
            fflush(stdout)
            #endif
            return (audio, made, generated.words)
        } catch {
            guard generation == current, !(error is CancellationError) else { return nil }
            #if DEBUG
            let state = UIApplication.shared.applicationState == .active ? "открыто" : "В ФОНЕ"
            print("[TTS] ОШИБКА голоса (\(state)) через \(String(format: "%.1f", Date().timeIntervalSince(began))) с: \(error) → \(retry == nil ? "дальше системный голос" : "эту фразу — Piper")")
            fflush(stdout)
            #endif
            if let retry {
                // Kokoro и Piper вместе в памяти не помещаются — Kokoro из памяти (к следующей фразе загрузится снова)
                if case .kokoroML = voice.engine, KokoroML.shared.isLoaded {
                    await KokoroML.shared.unload()
                }
                fallbackVoiceLoaded = true
                return await generate(text, voice: retry, speed: speed, generation: current, fallback: fallback)
            }
            fail(paragraph: fallback.paragraph, from: fallback.offset)
            return nil
        }
    }

    /// Нейросетевой голос не справился — до смены голоса или выхода из читалки читает системный, с этого места
    private func fail(paragraph index: Int, from offset: Int) {
        DeviceLog.write("Голос книги не справился (\(isPlaying ? "чтение" : "пауза")), абзац \(index) → системный")
        neuralFailed = true
        guard isPlaying else {
            stayPaused(paragraph: index, from: offset)
            return
        }
        stopNeural()
        speakSystem(index, from: offset)
    }

    /// Фраза, начатая до паузы, готовится и на паузе; голос на ней сменился — молчим и запоминаем место,
    /// ▶️ продолжит с него (resume). Иначе новый голос заговорил бы сам, а плеер показывал бы паузу
    private func stayPaused(paragraph index: Int, from offset: Int) {
        // Есть непрозвучавший звук — место на экране уже верное: на нём и остановились
        if queue.isEmpty {
            paragraph = index
            word = offset > 0 ? NSRange(location: offset, length: 1) : nil
        }
        stopNeural()
        updateNowPlaying()
    }

    /// Замер Kokoro по кускам 2–4 (в первом — загрузка модели): готовит ли он быстрее, чем звучит
    private func kokoroCantKeepUp(made: Double, length: Double) -> Bool {
        kokoroCheck.count += 1
        guard kokoroCheck.count > 1, kokoroCheck.count <= 4 else { return false }
        kokoroCheck.made += made
        kokoroCheck.length += length
        return kokoroCheck.count == 4 && kokoroCheck.made >= kokoroCheck.length
    }

    /// Kokoro не успевает — запоминаем и продолжаем с этого места другим голосом: Piper, если скачан, иначе системным
    private func switchFromKokoro(paragraph index: Int, from offset: Int) {
        NeuralVoice.shared.markKokoroTooSlow()
        DeviceLog.write("Kokoro на процессоре не успевает (\(isPlaying ? "чтение" : "пауза")), абзац \(index)")
        let resume = queue.first.map { ($0.paragraph, $0.range.location) } ?? (index, offset)
        let next = NeuralVoice.shared.bookVoice(language: language ?? BookLanguage.english)
        notice = if next != nil {
            String(localized: "Kokoro не успевает на этом устройстве — читает голос Piper")
        } else if AppScope.isReaderApp {
            String(localized: "Kokoro не успевает на этом iPhone — дальше читает голос iPhone. Есть голоса легче: «Профиль» → «Озвучка»")
        } else {
            "Kokoro не успевает на этом устройстве — читает системный голос. Быстрый голос Piper: Настройки → Озвучка → Нейросетевой голос"
        }
        guard isPlaying else {
            stayPaused(paragraph: index, from: offset)
            return
        }
        stopNeural()
        speak(resume.0, from: resume.1)
    }

    /// Звук — в очередь плеера, с тишиной до и после; false — плеер не запустился
    private func enqueue(_ samples: ArraySlice<Float>, rate: Double, before: TimeInterval, after: TimeInterval,
                         paragraph: Int, range: NSRange, words: [(time: Double, range: NSRange)] = [],
                         generation current: Int) -> Bool {
        guard current == generation else { return true }
        // Плеер уже на другой частоте (Kokoro 24 кГц, Piper 22,05 кГц — фразу не смог Kokoro, прочитал запасной Piper):
        // подгоняем звук, а не переподключаем плеер — иначе пропал бы уже приготовленный запас
        var samples = samples
        var rate = rate
        if let playing = playerRate, playing != rate, !queue.isEmpty {
            samples = Self.resampled(samples, from: rate, to: playing)[...]
            rate = playing
        }
        do { try preparePlayer(rate: rate) } catch { return false }
        let lead = Int(before * rate)
        let count = lead + samples.count + Int(after * rate)
        guard count > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let channel = buffer.floatChannelData?[0] else { return true }
        buffer.frameLength = AVAudioFrameCount(count)
        channel.initialize(repeating: 0, count: count)
        samples.withUnsafeBufferPointer { part in
            if let base = part.baseAddress { channel.advanced(by: lead).update(from: base, count: part.count) }
        }
        #if DEBUG
        DebugLiveReading.record(UnsafeBufferPointer(start: channel, count: count), rate: rate, paragraph: paragraph, range: range,
                                before: before, after: after, words: words.count)
        #endif
        let seconds = Double(count) / rate
        let item = Queued(paragraph: paragraph, range: range, seconds: seconds, startSample: scheduledSamples,
                          words: words.map { ($0.time + before, $0.range) },
                          sentence: sentenceStart(paragraph: paragraph, location: range.location), buffer: buffer, isScheduled: false)
        // Плееру — сразу; при повторе — только куски повторяемого предложения, остальные ждут в очереди.
        // Очередь пуста — чтение только началось: повторяется предложение, с которого начали
        if queue.isEmpty { loopSentence = (item.paragraph, item.sentence) }
        let schedules = !repeatsSentence || (isLoopSentence(item) && queue.allSatisfy(\.isScheduled))
        queue.append(schedules ? scheduled(item) : item)
        queuedSeconds += seconds
        // Скорость голоса для полоски времени — по настоящей длине звука
        if seconds > 1 { charsPerSecond = charsPerSecond * 0.6 + Double(range.length) / seconds * 0.4 }
        startPlaybackIfReady()
        return true
    }

    private func preparePlayer(rate: Double) throws {
        // Через timePitch: записанная озвучка (её скорость — у проигрывателя) и живой нейроголос ниже 1× (модель говорит в обычном темпе)
        let pitched = isPlayingRecording || BookSpeed.current < 1
        if playerRate != rate || playerPitched != pitched {
            audioEngine.stop()
            if playerRate == nil {
                audioEngine.attach(player)
                audioEngine.attach(timePitch)
            } else {
                audioEngine.disconnectNodeOutput(player)
                audioEngine.disconnectNodeOutput(timePitch)
            }
            let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)
            if pitched {
                audioEngine.connect(player, to: timePitch, format: format)
                audioEngine.connect(timePitch, to: audioEngine.mainMixerNode, format: format)
            } else {
                audioEngine.connect(player, to: audioEngine.mainMixerNode, format: format)
            }
            playerRate = rate
            playerPitched = pitched
            scheduledSamples = 0
            // Прозвучавшее — в прежнем формате, в переподключённый плеер его не отдать
            history = []
        }
        if !audioEngine.isRunning { try audioEngine.start() }
    }

    /// Запас накоплен (или больше готовить нечего) — играем
    private func startPlaybackIfReady() {
        guard isHolding, !neuralPaused, !queue.isEmpty, queuedSeconds >= holdThreshold || producerDone else { return }
        isHolding = false
        if let pressedAt {
            DeviceLog.write(String(format: "первый звук через %.1f с после ▶️ (запас %.1f с)", Date().timeIntervalSince(pressedAt), queuedSeconds))
            self.pressedAt = nil
        }
        isPreparing = false
        if !audioEngine.isRunning { try? audioEngine.start() }
        player.play()
        showCurrent()
        followWords()
    }

    /// Предложение доиграло — подсветка на следующее; всё доиграло и больше нечего — глава кончилась
    private func bufferPlayed(_ current: Int, round: Int) {
        guard current == generation, round == scheduleRound, !queue.isEmpty else { return }
        let played = queue.removeFirst()
        #if DEBUG
        print("[TTS] \(Self.clock()) доиграл абзац \(played.paragraph), \(played.range.location)…\(played.range.location + played.range.length)")
        fflush(stdout)
        #endif
        queuedSeconds = max(queuedSeconds - played.seconds, 0)
        history.append(played)
        trimHistory()
        // Повтор: предложение доиграло — после паузы ещё раз с его начала
        if repeatsSentence, queue.first.map({ $0.paragraph != played.paragraph || $0.sentence != played.sentence }) ?? true,
           let first = firstIndex(ofSentence: played.paragraph, played.sentence) {
            replay(from: first, lead: Self.repeatPause, play: isPlaying)
            return
        }
        if !queue.isEmpty {
            showCurrent()
        } else if producerDone {
            chapterFinished()
        } else {
            // Голос не успел приготовить следующее — ждём запаса (Kokoro — как на старте, чтобы не заикаться)
            player.pause()
            isHolding = true
            holdThreshold = neuralIsKokoro ? Self.kokoroStartBuffer : 0
            isPreparing = true
            #if DEBUG
            print("[TTS] запас кончился — пауза")
            fflush(stdout)
            #endif
            if neuralIsKokoro, NeuralVoice.shared.checksKokoroSpeed {
                kokoroCheck.underruns += 1
                // Запас кончается второй раз — Kokoro здесь не тянет
                if kokoroCheck.underruns >= 2 { switchFromKokoro(paragraph: played.paragraph, from: played.range.location) }
            }
        }
    }

    private func showCurrent() {
        guard let first = queue.first else { return }
        paragraph = first.paragraph
        word = (NeuralVoice.highlightsWords ? first.words.first?.range : nil) ?? first.range
        updateNowPlaying()
    }

    /// Подсветка слова по тому, сколько плеер уже проиграл: время каждого слова — от Kokoro на нейроядре
    private func followWords() {
        wordTask?.cancel()
        wordTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(60))
                guard isPlaying, let item = queue.first, !item.words.isEmpty, NeuralVoice.highlightsWords, let rate = playerRate,
                      let nodeTime = player.lastRenderTime, let time = player.playerTime(forNodeTime: nodeTime) else { continue }
                let elapsed = Double(Int(time.sampleTime) - item.startSample) / rate
                let current = item.words.last { $0.time <= elapsed } ?? item.words[0]
                if word != current.range { word = current.range }
            }
        }
    }

    /// Длинное предложение — кусками до 150 символов (по «,;:—», иначе по пробелу). Память Kokoro на нейроядре
    /// растёт с длиной фразы: 150 символов — ~400 МБ сверху, на ~300 символах iOS закрывала приложение
    static func limited(_ piece: SpokenText.Piece, to limit: Int = 150) -> [SpokenText.Piece] {
        let text = piece.text as NSString
        guard text.length > limit else { return [piece] }
        var parts: [SpokenText.Piece] = []
        var start = 0
        while text.length - start > limit {
            let window = NSRange(location: start, length: limit)
            var cut = start + limit
            // Последний знак паузы в окне (не в первой трети — кусок не крошечный), иначе последний пробел
            for marks in [",;:—–", " "] {
                let found = text.rangeOfCharacter(from: CharacterSet(charactersIn: marks), options: .backwards, range: window)
                if found.location != NSNotFound, found.location > start + limit / 3 {
                    cut = found.location + 1
                    break
                }
            }
            parts.append(slice(piece, from: start, to: cut))
            start = cut
        }
        parts.append(slice(piece, from: start, to: text.length))
        return parts.filter { !$0.text.isEmpty }
    }

    /// Часть куска без пробелов по краям — со своими местами в абзаце
    private static func slice(_ piece: SpokenText.Piece, from start: Int, to end: Int) -> SpokenText.Piece {
        let text = piece.text as NSString
        var lower = start
        var upper = end
        while lower < upper, text.character(at: lower) == 32 { lower += 1 }
        while upper > lower, text.character(at: upper - 1) == 32 { upper -= 1 }
        return SpokenText.Piece(text: text.substring(with: NSRange(location: lower, length: upper - lower)),
                                starts: Array(piece.starts[lower..<upper]), ends: Array(piece.ends[lower..<upper]))
    }

    /// Слова предложения со временем начала — если модель произнесла столько же слов, сколько в тексте;
    /// не совпало (число цифрами, сокращение) — пусто, подсвечивается всё предложение
    static func wordMarks(_ starts: [Double]?, piece: SpokenText.Piece) -> [(time: Double, range: NSRange)] {
        guard let starts, !starts.isEmpty else { return [] }
        let text = piece.text as NSString
        let ranges = wordPattern.matches(in: piece.text, range: NSRange(location: 0, length: text.length)).map(\.range)
        guard ranges.count == starts.count else { return [] }
        return zip(starts, ranges).map { time, range in
            let lower = piece.starts[range.location]
            return (time, NSRange(location: lower, length: piece.ends[range.location + range.length - 1] - lower))
        }
    }

    /// Приблизительное время начала каждого слова в звуке предложения: речь между первым и последним слышимым звуком
    /// делится по длине слов (буквы + небольшой вес на слово), после запятой, двоеточия и тире — добавка на паузу.
    /// Начало и конец предложения точные, внутри слово может сдвигаться примерно на 0,2 с
    static func estimatedStarts(piece: SpokenText.Piece, samples: [Float], rate: Double) -> [Double]? {
        let text = piece.text as NSString
        let ranges = wordPattern.matches(in: piece.text, range: NSRange(location: 0, length: text.length)).map(\.range)
        guard !ranges.isEmpty, rate > 0 else { return nil }
        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        guard peak > 0 else { return nil }
        let threshold = peak * 0.03
        guard let first = samples.firstIndex(where: { abs($0) > threshold }),
              let last = samples.lastIndex(where: { abs($0) > threshold }), last > first else { return nil }
        let begin = Double(first) / rate
        let length = Double(last + 1 - first) / rate
        // Вес слова и пауза после него
        var offsets: [Double] = []
        var total = 0.0
        for (number, range) in ranges.enumerated() {
            offsets.append(total)
            total += Double(range.length) + 2
            let next = range.location + range.length
            if number < ranges.count - 1, next < text.length {
                switch text.character(at: next) {
                case 44, 59, 58, 8212, 8211: total += 3  // , ; : — –
                default: break
                }
            }
        }
        guard total > 0 else { return nil }
        return offsets.map { begin + length * $0 / total }
    }

    /// Слово: буквы и цифры, внутри — апостроф или дефис (I’m, good-bye)
    private static let wordPattern = try! NSRegularExpression(pattern: #"[\p{L}\p{N}]+(?:['’\-][\p{L}\p{N}]+)*"#)

    private func chapterFinished() {
        // Следующую главу читалка готовит сама и продолжает чтение
        isPlaying = false
        paragraph = nil
        word = nil
        onChapterEnd?()
    }

    private func stopNeural() {
        generation += 1
        isPlayingRecording = false
        neuralTask?.cancel()
        neuralTask = nil
        queue = []
        history = []
        queuedSeconds = 0
        producerDone = false
        neuralPaused = false
        isHolding = false
        isPreparing = false
        wordTask?.cancel()
        wordTask = nil
        if playerRate != nil { player.stop() }
        scheduledSamples = 0
    }

    /// Громкость куска — к одному уровню: средняя громкость речи (без тишины) → 0,1, пики не выше 0,95
    static func leveled(_ samples: [Float]) -> [Float] {
        let window = 480
        var energies: [Float] = []
        var index = 0
        while index + window <= samples.count {
            var energy: Float = 0
            for sample in samples[index..<(index + window)] { energy += sample * sample }
            energies.append(energy / Float(window))
            index += window
        }
        // Речь — окна громче четверти самого громкого: паузы среднюю не занижают
        guard let loudest = energies.max(), loudest > 0 else { return samples }
        let speech = energies.filter { $0 > loudest * 0.25 * 0.25 }
        let rms = sqrt(speech.reduce(0, +) / Float(max(speech.count, 1)))
        guard rms > 0.0001 else { return samples }
        let peak = samples.reduce(0) { max($0, abs($1)) }
        let gain = min(0.1 / rms, 0.95 / max(peak, 0.0001))
        #if DEBUG
        print(String(format: "[TTS] громкость: речь %.3f, пик %.2f, множитель %.2f, %.1f с", rms, peak, gain, Double(samples.count) / 24_000))
        fflush(stdout)
        #endif
        return samples.map { $0 * gain }
    }

    /// Другая частота — линейной интерполяцией: для речи на смене голоса достаточно
    private static func resampled(_ samples: ArraySlice<Float>, from source: Double, to target: Double) -> [Float] {
        let input = Array(samples)
        guard input.count > 1 else { return input }
        let count = Int(Double(input.count) * target / source)
        let step = source / target
        return (0..<count).map { index in
            let position = Double(index) * step
            let lower = min(Int(position), input.count - 2)
            let fraction = Float(position - Double(lower))
            return input[lower] + (input[lower + 1] - input[lower]) * fraction
        }
    }

    #if DEBUG
    private static func clock() -> String {
        Date().formatted(.dateTime.hour().minute().second())
    }
    #endif

    static func range(of piece: SpokenText.Piece) -> NSRange {
        NSRange(location: piece.starts[0], length: piece.ends[piece.ends.count - 1] - piece.starts[0])
    }

    /// Скорость, с которой говорит сама модель
    private func neuralSpeed() -> Float {
        Self.neuralSpeedSetting()
    }

    /// Ниже 1× модель не замедляем: Kokoro тогда растягивает концы слов в скрип (см. WordStretch).
    /// Голос говорит в обычном темпе, а готовый звук замедляет проигрыватель без смены высоты (preparePlayer, timePitch)
    private static func neuralSpeedSetting() -> Float {
        Float(max(BookSpeed.current, 1))
    }

    // MARK: - Экран блокировки и наушники

    private func setUpRemoteCommands() {
        guard !remoteReady else { return }
        remoteReady = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isPlaying ? self.pause() : self.resume()
            }
            return .success
        }
        // ⏮ ⏭ — по предложениям, как кнопки плеера; у AirPods это тройное и двойное нажатие
        center.nextTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.nextSentence() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.previousSentence() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = event.positionTime
            MainActor.assumeIsolated { self?.seek(to: time) }
            return .success
        }
    }

    /// Полоска на экране блокировки перетащена — читаем с абзаца, куда она попала
    private func seek(to time: TimeInterval) {
        guard !paragraphs.isEmpty else { return }
        let index = (0..<paragraphs.count).last { seconds(at: offsets[$0], paragraph: $0) <= time } ?? 0
        start(from: index)
    }

    /// Время от начала главы; паузы между абзацами — отдельно, паузы между предложениями входят в скорость
    private func seconds(at characters: Int, paragraph: Int) -> TimeInterval {
        Double(characters) / (charsPerSecond * playbackStretch) + Double(paragraph) * Self.paragraphPause
    }

    /// Скорость голоса (charsPerSecond) у нейроголоса и записи меряется по готовому звуку; если его ускоряет
    /// или замедляет проигрыватель (timePitch), настоящее время — с этой поправкой. Системный голос меряется вживую
    private var playbackStretch: Double {
        guard playerPitched, !synthesizer.isSpeaking, !synthesizer.isPaused, timePitch.rate > 0 else { return 1 }
        return Double(timePitch.rate)
    }

    private func updateNowPlaying() {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: author.isEmpty ? bookTitle : author,
            MPMediaItemPropertyAlbumTitle: bookTitle,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if let total = offsets.last, total > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = seconds(at: total, paragraph: paragraphs.count)
            if let paragraph, offsets.indices.contains(paragraph) {
                info[MPNowPlayingInfoPropertyElapsedPlaybackTime] =
                    seconds(at: offsets[paragraph] + (word?.location ?? 0), paragraph: paragraph)
            }
        }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// Обложка для экрана блокировки; без картинки — та же плашка с названием, что в библиотеке
    private static func artwork(cover: Data?, title: String) -> MPMediaItemArtwork? {
        let image: UIImage? = cover.flatMap(UIImage.init(data:)) ?? {
            let renderer = ImageRenderer(content: BookCover(data: nil, title: title).frame(width: 300, height: 450))
            renderer.scale = 2
            return renderer.uiImage
        }()
        return image.map(Self.artwork(image:))
    }

    /// Картинку система просит из своего потока — замыкание не должно быть привязано к главному
    private nonisolated static func artwork(image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}

extension ReaderSpeech: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange,
                                       utterance: AVSpeechUtterance) {
        nonisolated(unsafe) let utterance = utterance
        Task { @MainActor in self.spoke(characterRange, in: utterance) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        nonisolated(unsafe) let utterance = utterance
        Task { @MainActor in self.started(utterance) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        nonisolated(unsafe) let utterance = utterance
        Task { @MainActor in self.finished(utterance) }
    }
}

/// Текст абзаца для голоса — по предложениям, как читает чтец: без сносок [1] и _подчёркиваний_ из текстов Gutenberg,
/// «т. е.» → «то есть», CHAPTER IV → CHAPTER 4, тире внутри фразы — пауза, а тире реплики не читается.
/// starts, ends — где в абзаце каждый символ произносимого текста (UTF-16): по ним подсвечивается слово в книге
enum SpokenText {
    struct Piece {
        let text: String
        let starts: [Int]
        let ends: [Int]
    }

    private typealias Spoken = (units: [unichar], starts: [Int], ends: [Int])

    /// Что найти и чем заменить; пустая строка — не читать
    private static let rules: [(NSRegularExpression, (String) -> String)] = [
        (regex("_"), { _ in "" }),
        // Кавычки не читаются: Piper на «!”» в конце фразы давал запинку; апостроф внутри слова (I’m, won’t) остаётся
        (regex(#"[“”„«»"]|(?<!\p{L})['‘’]|['‘’](?!\p{L})"#), { _ in "" }),
        (regex(#"\s?\[\d{1,3}\]|\s?\{\d{1,3}\}|[¹²³⁴⁵⁶⁷⁸⁹⁰]+"#), { _ in "" }),
        // В конце предложения точка сокращения — и точка предложения
        (regex(#"\bи\s?т\.\s?д\.(?=\s*(?:$|[—–A-ZА-ЯЁ"“«]))"#), { _ in "и так далее." }),
        (regex(#"\bи\s?т\.\s?д\."#), { _ in "и так далее" }),
        (regex(#"\bи\s?т\.\s?п\.(?=\s*(?:$|[—–A-ZА-ЯЁ"“«]))"#), { _ in "и тому подобное." }),
        (regex(#"\bи\s?т\.\s?п\."#), { _ in "и тому подобное" }),
        (regex(#"\bт\.\s?е\."#), { _ in "то есть" }),
        (regex(#"\bт\.\s?к\."#), { _ in "так как" }),
        (regex(#"\bi\.\s?e\."#), { _ in "that is" }),
        (regex(#"\be\.\s?g\."#), { _ in "for example" }),
        // Номер главы римскими цифрами — арабскими: голос читает «Chapter four», а не «Chapter i-v».
        // Только в заголовке: после номера — конец, точка, тире или заглавная («for my part I think» не трогаем)
        (regex(#"(?<=\b(?:CHAPTER|Chapter|BOOK|Book|PART|Part|ГЛАВА|Глава|ЧАСТЬ|Часть|КНИГА|Книга)\s)[IVXLC]+\b(?=\s*$|\s*[.:—–]|\s+[A-ZА-ЯЁ"“«])"#,
               caseSensitive: true), { arabic($0) }),
        (regex(#"^\s*[IVXLC]+(?=\.?\s*$)"#, caseSensitive: true), { arabic($0) }),
        // Тире реплики в начале не читается; после «!», «?», «.» — просто пробел; внутри фразы — пауза, как запятая
        (regex(#"^\s*[—–]\s*"#), { _ in "" }),
        (regex(#"(?<=[!?.…])\s+[—–]\s+"#), { _ in " " }),
        (regex(#",?\s+[—–]\s+|\s*--\s*"#), { _ in ", " }),
        (regex(#"(?<=\w)[—–](?=\w)"#), { _ in ", " }),
    ]

    /// Абзац с символа start — предложения для голоса
    static func pieces(of paragraph: String, from start: Int, language: String) -> [Piece] {
        let source = paragraph as NSString
        guard start < source.length, !isPageMark(paragraph) else { return [] }
        var spoken: Spoken = (Array(source.substring(from: start).utf16), Array(start..<source.length),
                              Array(start + 1...source.length))
        for (pattern, replacement) in rules {
            spoken = apply(pattern, replacement, to: spoken)
        }
        let text = String(utf16CodeUnits: spoken.units, count: spoken.units.count)
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        tokenizer.setLanguage(NLLanguage(rawValue: language))
        var pieces: [Piece] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let found = NSRange(range, in: text)
            var lower = found.location
            var upper = found.location + found.length
            while lower < upper, isSpace(spoken.units[lower]) { lower += 1 }
            while upper > lower, isSpace(spoken.units[upper - 1]) { upper -= 1 }
            let piece = String(utf16CodeUnits: Array(spoken.units[lower..<upper]), count: upper - lower)
            // «* * *» и прочее без букв и цифр — не читаем
            if piece.contains(where: { $0.isLetter || $0.isNumber }) {
                pieces.append(Piece(text: piece, starts: Array(spoken.starts[lower..<upper]), ends: Array(spoken.ends[lower..<upper])))
            }
            return true
        }
        return pieces
    }

    /// Номер между тире («-2-», «— 12 —») — номер страницы или главы, вслух его не читаем
    static func isPageMark(_ paragraph: String) -> Bool {
        paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
            .range(of: "^[-–—−]\\s*\\d{1,4}\\s*[-–—−]$", options: .regularExpression) != nil
    }

    /// Реплика: абзац начинается с тире или кавычки
    static func isDialogue(_ paragraph: String) -> Bool {
        guard let first = paragraph.first(where: { !$0.isWhitespace }) else { return false }
        return "—–“\"«‘'".contains(first)
    }

    /// Замена по правилу; каждый символ замены указывает на всё найденное — слово подсветится целиком
    private static func apply(_ pattern: NSRegularExpression, _ replacement: (String) -> String, to spoken: Spoken) -> Spoken {
        let string = String(utf16CodeUnits: spoken.units, count: spoken.units.count) as NSString
        let matches = pattern.matches(in: string as String, range: NSRange(location: 0, length: string.length))
        guard !matches.isEmpty else { return spoken }
        var result: Spoken = ([], [], [])
        var last = 0
        for match in matches {
            let range = match.range
            guard range.length > 0 else { continue }
            result.units += spoken.units[last..<range.location]
            result.starts += spoken.starts[last..<range.location]
            result.ends += spoken.ends[last..<range.location]
            let replaced = replacement(string.substring(with: range))
            let units = Array(replaced.utf16)
            // Пауза вместо тире («, ») не растягивает подсветку соседнего слова на тире
            let isPause = !replaced.contains { $0.isLetter || $0.isNumber }
            let start = spoken.starts[range.location]
            result.units += units
            result.starts += Array(repeating: start, count: units.count)
            result.ends += Array(repeating: isPause ? start : spoken.ends[range.location + range.length - 1], count: units.count)
            last = range.location + range.length
        }
        result.units += spoken.units[last...]
        result.starts += spoken.starts[last...]
        result.ends += spoken.ends[last...]
        return result
    }

    /// IV → 4; не римское число — как было
    private static func arabic(_ roman: String) -> String {
        let values: [Character: Int] = ["I": 1, "V": 5, "X": 10, "L": 50, "C": 100]
        var total = 0
        var largest = 0
        for character in roman.trimmingCharacters(in: .whitespaces).reversed() {
            guard let value = values[character] else { return roman }
            total += value < largest ? -value : value
            largest = max(largest, value)
        }
        return total > 0 ? String(total) : roman
    }

    private static func isSpace(_ unit: unichar) -> Bool {
        Unicode.Scalar(unit).map(CharacterSet.whitespacesAndNewlines.contains) ?? false
    }

    private static func regex(_ pattern: String, caseSensitive: Bool = false) -> NSRegularExpression {
        // Шаблоны написаны здесь же — ошибка в них видна при первом чтении вслух
        try! NSRegularExpression(pattern: pattern, options: caseSensitive ? [] : [.caseInsensitive])
    }
}

extension BookSpeed {
    /// Прежний бегунок «Скорость чтения» — в одну скорость с плеером: при запуске и после восстановления из копии
    @MainActor
    static func mergeOldSettings() {
        mergeOldSettings(wordsRate: UserDefaults.standard.object(forKey: SpeechSettings.rateKey) as? Double) {
            SpeechSettings.neuralSpeedFactor(rate: $0)
        }
    }
}
