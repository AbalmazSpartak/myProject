import SwiftUI

/// Озвучка книги на её странице: что записано нейроголосом и какая есть запись «Живого голоса» (LibriVox).
/// Одни данные на карточку «Озвучка» и на окно с подробностями
@MainActor
@Observable
final class BookAudio {
    let book: Book
    /// Главы и язык книги; nil — текст ещё разбирается
    var outline: BookOutline? {
        didSet { refreshNeural() }
    }

    // Нейроголос: главы — номера с нуля
    private(set) var recorded: Set<Int> = []
    /// Начатые, но не дописанные: запись продолжится с того же места
    private(set) var started: Set<Int> = []
    /// Размер каждой записанной главы
    private(set) var chapterSizes: [Int: Int64] = [:]
    /// Сколько занимают все записи книги, всеми голосами
    private(set) var neuralSize: Int64 = 0
    /// Разметка говорящих (тест «голоса по героям»); nil — нет
    private(set) var script: SpeakerScript?

    // «Живой голос»
    private(set) var saved: LibriVox.Audiobook?
    private(set) var downloaded = 0
    private(set) var liveSize: Int64 = 0
    /// Записи этой книги, из которых можно выбрать; saved уже выбрана
    private(set) var found: [LibriVox.Audiobook] = []
    private(set) var isSearching = false
    var choice = 0
    private(set) var liveError: String?

    init(book: Book) {
        self.book = book
    }

    // MARK: - Нейроголос

    /// Язык книги: выбранный в «Изменить книгу», иначе определённый по тексту
    var language: String? { book.language.isEmpty ? outline?.language : book.language }

    /// Голос, которым сейчас читается книга; nil — нейросетевого нет, записать нечего
    var voice: NeuralVoice.BookVoice? { language.flatMap { NeuralVoice.shared.bookVoice(language: $0) } }

    var voiceStatus: NeuralVoice.BookVoiceStatus { language.map { NeuralVoice.shared.bookVoiceStatus($0) } ?? .unavailable }

    /// Голос рассказчика среди голосов Kokoro; nil — многоголосой записи нет (Piper)
    var narratorID: Int? { voice.flatMap(NeuralVoice.kokoroID) }

    /// Нейроголос книгу не читает — почему
    var voiceNote: String {
        switch voiceStatus {
        case .on: ""
        case .off: String(localized: "Голос скачан, но книги читает голос iPhone")
        case .missing: NeuralVoice.shared.kokoroTooSlow && NeuralVoice.shared.phase == .ready
            ? String(localized: "Kokoro не успевает на этом iPhone. Есть голоса легче")
            : String(localized: "Голос ещё не скачан, читает голос iPhone")
        case .unavailable: String(localized: "Для этого языка его нет, читает голос iPhone")
        }
    }

    /// «Включить»: книги на этом языке читает скачанный голос
    func turnVoiceOn() {
        guard let language else { return }
        NeuralVoice.shared.useDownloadedVoice(language)
    }

    /// Все главы записаны
    var isComplete: Bool { outline.map { !$0.chapters.isEmpty && recorded.count >= $0.chapters.count } ?? false }

    /// «3 из 17 глав»: титул и содержание главами не считаются
    var recordedText: String {
        guard let outline else { return "" }
        return BookCounts.chapters(recorded.count { outline.numbering.numbers[$0] != nil }, of: outline.numbering.count)
    }

    /// Сколько займёт запись всей книги: ~150 слов в минуту речи
    var estimatedSize: Int64 {
        Int64(Double(outline?.words ?? 0) / 150 * AudiobookStore.megabytesPerMinute * 1_000_000)
    }

    /// Записать недостающие главы; only — только эти
    func record(only: Set<Int>? = nil) {
        guard let language else { return }
        AudiobookRecorder.shared.start(bookID: book.id, title: book.title, chaptersData: book.chaptersData, language: language, only: only)
    }

    func deleteRecording() {
        AudiobookStore.delete(book: book.id)
        refreshNeural()
    }

    /// Что записано этим голосом: ключ зависит от голоса и от многоголосой озвучки — это разные записи
    func refreshNeural() {
        neuralSize = AudiobookStore.size(book: book.id)
        let isMultiVoice = UserDefaults.standard.bool(forKey: NeuralVoice.multiVoiceKey) && narratorID != nil
        script = isMultiVoice ? SpeakerScript.find(title: book.title) : nil
        guard let outline, let voice else {
            (recorded, started, chapterSizes) = ([], [], [:])
            return
        }
        let key = AudiobookStore.currentKey(voice, title: book.title)
        recorded = Set(outline.chapters.indices.filter { AudiobookStore.hasChapter(book: book.id, key: key, index: $0) })
        started = Set(outline.chapters.indices.filter { !recorded.contains($0) && AudiobookStore.hasDraft(book: book.id, key: key, index: $0) })
        chapterSizes = Dictionary(uniqueKeysWithValues: recorded.compactMap { index in
            let url = AudiobookStore.audioURL(book: book.id, key: key, chapter: index)
            return (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { (index, Int64($0)) }
        })
    }

    // MARK: - «Живой голос»

    /// Запись, которую слушают или предлагают; nil — у книги её нет
    var live: LibriVox.Audiobook? { saved ?? (found.isEmpty ? nil : found[min(choice, found.count - 1)]) }

    func loadLive() async {
        refreshLive()
        guard saved == nil, book.gutenbergID != nil else { return }
        if let cached = LiveAudioLookup.cached(gutenbergID: book.gutenbergID) {
            found = cached
            return
        }
        isSearching = true
        defer { isSearching = false }
        found = await LiveAudioLookup.recordings(for: book) ?? []
    }

    func refreshLive() {
        saved = LiveAudioStore.audiobook(book: book.id)
        downloaded = saved.map { LiveAudioStore.downloadedCount(book: book.id, audiobook: $0) } ?? 0
        liveSize = saved == nil ? 0 : LiveAudioStore.size(book: book.id)
    }

    /// Выбрать найденную запись этой книге, чтобы слушать или скачать; false — не вышло сохранить
    func keepLive() -> Bool {
        if saved != nil { return true }
        guard let live else { return false }
        do {
            try LiveAudioStore.save(live, book: book.id)
        } catch {
            liveError = String(localized: "Не получилось сохранить запись на устройстве.")
            return false
        }
        liveError = nil
        refreshLive()
        return true
    }

    func downloadLive() {
        guard keepLive() else { return }
        LiveAudioDownloader.shared.start(book: book.id)
    }

    func deleteLive() {
        if LiveAudioDownloader.shared.isDownloading(book.id) { LiveAudioDownloader.shared.cancel() }
        if LiveAudioPlayer.shared.isCurrent(book.id) { LiveAudioPlayer.shared.stop() }
        LiveAudioStore.delete(book: book.id)
        Task { await loadLive() }
    }

    /// Книгу дальше читает эта запись; скачанное другого чтеца при этом удаляется
    func switchLive(to audiobook: LibriVox.Audiobook) -> Bool {
        if saved?.id != audiobook.id {
            guard (try? LiveAudioPlayer.shared.replaceRecording(book: book.id, with: audiobook)) != nil else { return false }
        }
        LiveAudioStore.setPrefersLive(true, book: book.id)
        refreshLive()
        return true
    }
}

extension NeuralVoice {
    /// Как назвать голос книги: «Bella» и «Kokoro · женский, американский»; у голоса Default имени нет — «Kokoro», у Piper — «Piper»
    static func name(of voice: BookVoice) -> String {
        guard let id = kokoroID(of: voice) else { return "Piper" }
        return id == 0 ? "Kokoro" : voices[id].name
    }

    func detail(of voice: BookVoice, language: String) -> String {
        guard let id = Self.kokoroID(of: voice) else {
            return Self.installedPiper(language: Self.languageCode(language)).map { "Piper · \($0.title)" } ?? "Piper"
        }
        return "Kokoro · \(Self.voices[id].spokenDetail)"
    }
}

extension NeuralVoice.Voice {
    /// «женский, американский»
    var spokenDetail: String {
        (female ? String(localized: "женский") : String(localized: "мужской")) + ", "
            + (accentCode == "en-GB" ? String(localized: "британский") : String(localized: "американский"))
    }
}

extension LibriVox.Audiobook {
    /// Кто читает: имя чтеца, «Читают 5 чтецов» или «Запись LibriVox»
    var readerName: String {
        readers.count == 1 ? readers[0] : readerText.isEmpty ? String(localized: "Запись LibriVox") : readerText.capitalizedFirst
    }
}

/// Следит за записью и загрузкой, пока открыта страница книги: главы дописались или скачались — данные обновляются
struct BookAudioUpdates: ViewModifier {
    let audio: BookAudio
    @State private var recorder = AudiobookRecorder.shared
    @State private var downloader = LiveAudioDownloader.shared
    @AppStorage(NeuralVoice.multiVoiceKey) private var multiVoice = false
    @AppStorage(NeuralVoice.dialogueVoiceKey) private var dialogueVoiceID = -1

    func body(content: Content) -> some View {
        content
            .onChange(of: recorder.job?.chapter) { _, _ in audio.refreshNeural() }
            .onChange(of: recorder.job == nil) { _, _ in audio.refreshNeural() }
            // Многоголосая запись и запись другим голосом — отдельные: список записанных глав меняется
            .onChange(of: multiVoice) { _, _ in audio.refreshNeural() }
            .onChange(of: dialogueVoiceID) { _, _ in audio.refreshNeural() }
            .onChange(of: audio.voice) { _, _ in audio.refreshNeural() }
            .onChange(of: downloader.job?.done) { _, _ in audio.refreshLive() }
    }
}
