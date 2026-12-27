import AVFoundation
import Foundation
import NaturalLanguage
import Observation
import SherpaOnnx
import UIKit

/// Нейросетевой голос Kokoro (82M, int8) через sherpa-onnx: работает на процессоре, без интернета.
/// Модель (~100 МБ архив, ~150 МБ распакованная) не входит в приложение — скачивается по кнопке в настройках «Озвучки» с официального релиза sherpa-onnx.
/// Пока голос не скачан, выключен или не справился — озвучивает системный голос, как раньше.
/// Книги вслух: английские — Kokoro (если устройство успевает) или лёгкий голос Piper, русские — Piper; Piper скачивается отдельно
@MainActor
@Observable
final class NeuralVoice {
    static let shared = NeuralVoice()

    enum Phase: Equatable {
        case notDownloaded
        case downloading(Double)
        case unpacking(Double)
        case ready
        case failed(String)
    }

    struct Voice: Identifiable, Hashable {
        let id: Int
        let name: String
        let accent: String
        let female: Bool

        var title: String { "\(name) · \(accent), \(female ? "жен." : "муж.")" }
        /// Акцент в настройках «Озвучки»
        var accentCode: String { accent == "брит." ? "en-GB" : "en-US" }
    }

    /// Голоса Kokoro по номерам. 0–10 — модель kokoro-en-v0_19 (Kokoro на процессоре) и Kokoro на нейроядре;
    /// 11–27 — только Kokoro на нейроядре (скачиваются при первом чтении, ~0,5 МБ). Номера сохранены в настройках — не менять.
    /// Внутри групп 11–27 — от лучших к слабым по оценке авторов Kokoro (VOICES.md)
    static let voices: [Voice] = [
        Voice(id: 0, name: "Default", accent: "амер.", female: true),
        Voice(id: 1, name: "Bella", accent: "амер.", female: true),
        Voice(id: 2, name: "Nicole", accent: "амер.", female: true),
        Voice(id: 3, name: "Sarah", accent: "амер.", female: true),
        Voice(id: 4, name: "Sky", accent: "амер.", female: true),
        Voice(id: 5, name: "Adam", accent: "амер.", female: false),
        Voice(id: 6, name: "Michael", accent: "амер.", female: false),
        Voice(id: 7, name: "Emma", accent: "брит.", female: true),
        Voice(id: 8, name: "Isabella", accent: "брит.", female: true),
        Voice(id: 9, name: "George", accent: "брит.", female: false),
        Voice(id: 10, name: "Lewis", accent: "брит.", female: false),
        // Только нейроядро. Замена на процессоре — cpuSpeaker
        Voice(id: 11, name: "Aoede", accent: "амер.", female: true),
        Voice(id: 12, name: "Kore", accent: "амер.", female: true),
        Voice(id: 13, name: "Alloy", accent: "амер.", female: true),
        Voice(id: 14, name: "Nova", accent: "амер.", female: true),
        Voice(id: 15, name: "Jessica", accent: "амер.", female: true),
        Voice(id: 16, name: "River", accent: "амер.", female: true),
        Voice(id: 17, name: "Fenrir", accent: "амер.", female: false),
        Voice(id: 18, name: "Puck", accent: "амер.", female: false),
        Voice(id: 19, name: "Echo", accent: "амер.", female: false),
        Voice(id: 20, name: "Eric", accent: "амер.", female: false),
        Voice(id: 21, name: "Liam", accent: "амер.", female: false),
        Voice(id: 22, name: "Onyx", accent: "амер.", female: false),
        Voice(id: 23, name: "Santa", accent: "амер.", female: false),
        Voice(id: 24, name: "Alice", accent: "брит.", female: true),
        Voice(id: 25, name: "Lily", accent: "брит.", female: true),
        Voice(id: 26, name: "Fable", accent: "брит.", female: false),
        Voice(id: 27, name: "Daniel", accent: "брит.", female: false),
    ]

    /// Сколько голосов у Kokoro на процессоре (kokoro-en-v0_19): номера 0–10
    static let cpuVoiceCount = 11

    /// Голоса, которые есть у обеих моделей, — для слов и тренировок (там часто читает Kokoro на процессоре)
    static var cpuVoices: [Voice] { Array(voices.prefix(cpuVoiceCount)) }

    /// Голос для Kokoro на процессоре: 0–10 как есть, у голосов только нейроядра — похожий того же акцента и пола
    /// (амер. жен. → Bella, амер. муж. → Michael, брит. жен. → Emma, брит. муж. → George). Номера — как в `voices`
    nonisolated static func cpuSpeaker(_ id: Int) -> Int {
        switch id {
        case 0..<11: id
        case 11...16: 1
        case 17...23: 6
        case 24...25: 7
        case 26...27: 9
        default: 1
        }
    }

    /// Голоса Kokoro выбранного акцента ("en-GB" — британские, иначе американские) — для слов: только общие с процессором
    static func voices(accent: String) -> [Voice] {
        cpuVoices.filter { $0.accentCode == accent }
    }

    /// Голос Kokoro не того акцента, что выбран в «Озвучке», — берём первый голос этого акцента
    static func alignWithAccent() {
        let defaults = UserDefaults.standard
        let accent = defaults.string(forKey: SpeechSettings.accentKey) ?? SpeechSettings.defaultAccent
        let id = defaults.object(forKey: voiceKey) as? Int ?? 1
        let list = voices(accent: accent)
        if !list.contains(where: { $0.id == id }), let first = list.first { defaults.set(first.id, forKey: voiceKey) }
    }

    /// Лёгкие голоса Piper для книг — только со свободной лицензией: CC0 или общественное достояние
    /// (у «Ирины» лицензия записи неизвестна; «Руслан», hfc и Ryan — только некоммерческие)
    enum PiperVoice: String, CaseIterable, Identifiable, Sendable {
        case dmitri, denis, kristin, cori, joe, norman
        case darkman, gosia, mc_speech, thorsten, davefx, ukrainian_tts, faber, cadu, ronnie, pim, jirka

        nonisolated var id: Self { self }

        /// Языки, для которых есть голоса, в порядке списка в настройках: код (как у `BookLanguage`) и название
        static let languages: [(code: String, title: String)] = [
            ("en", "Английский"), ("ru", "Русский"), ("pl", "Польский"), ("de", "Немецкий"), ("es", "Испанский"),
            ("uk", "Украинский"), ("pt", "Португальский"), ("nl", "Нидерландский"), ("cs", "Чешский"),
        ]

        /// Язык книг, которые читает голос
        nonisolated var language: String {
            switch self {
            case .dmitri, .denis: "ru"
            case .kristin, .cori, .joe, .norman: "en"
            case .darkman, .gosia, .mc_speech: "pl"
            case .thorsten: "de"
            case .davefx: "es"
            case .ukrainian_tts: "uk"
            case .faber, .cadu: "pt"
            case .ronnie, .pim: "nl"
            case .jirka: "cs"
            }
        }

        private nonisolated var locale: String {
            switch self {
            case .dmitri, .denis: "ru_RU"
            case .cori: "en_GB"
            case .kristin, .joe, .norman: "en_US"
            case .darkman, .gosia, .mc_speech: "pl_PL"
            case .thorsten: "de_DE"
            case .davefx: "es_ES"
            case .ukrainian_tts: "uk_UA"
            case .faber, .cadu: "pt_BR"
            case .ronnie, .pim: "nl_NL"
            case .jirka: "cs_CZ"
            }
        }

        var title: String {
            switch self {
            case .dmitri: String(localized: "Дмитрий")
            case .denis: String(localized: "Денис")
            case .kristin: String(localized: "Кристин")
            case .cori: String(localized: "Кори")
            case .joe: String(localized: "Джо")
            case .norman: String(localized: "Норман")
            case .darkman: String(localized: "Даркман")
            case .gosia: String(localized: "Гося")
            case .mc_speech: "MC Speech"
            case .thorsten: String(localized: "Торстен")
            case .davefx: String(localized: "Дейв")
            case .ukrainian_tts: String(localized: "Украинский")
            case .faber: String(localized: "Фабер")
            case .cadu: String(localized: "Каду")
            case .ronnie: String(localized: "Ронни")
            case .pim: String(localized: "Пим")
            case .jirka: String(localized: "Йирка")
            }
        }

        /// Для списка в настройках: имя, акцент, голос
        var summary: String {
            switch self {
            case .dmitri, .denis, .darkman, .mc_speech, .thorsten, .davefx, .faber, .cadu, .ronnie, .jirka: "\(title) · муж."
            case .kristin: "\(title) · амер., жен."
            case .cori: "\(title) · брит., жен."
            case .joe, .norman: "\(title) · амер., муж."
            case .gosia: "\(title) · жен."
            case .ukrainian_tts, .pim: title
            }
        }

        nonisolated var folder: String { "vits-piper-\(locale)-\(rawValue)-medium" }
        nonisolated var modelFile: String { "\(locale)-\(rawValue)-medium.onnx" }
        nonisolated var archive: URL {
            URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/\(folder).tar.bz2")!
        }

        static func voices(for language: String) -> [PiperVoice] {
            allCases.filter { $0.language == language }
        }
    }

    /// Голос, которым читается книга
    struct BookVoice: Sendable, Equatable {
        /// sherpa-onnx на процессоре (Kokoro, Piper) или Kokoro на нейроядре (голос по имени)
        enum Engine: Sendable, Equatable {
            case sherpa(NeuralVoiceEngine.Model)
            case kokoroML(String)
        }

        let engine: Engine
        let speaker: Int
    }

    /// Голос Kokoro по номеру из настроек — имя у Kokoro на нейроядре (у «Default» — af_heart)
    static func kokoroName(_ id: Int) -> String {
        let names = ["af_heart", "af_bella", "af_nicole", "af_sarah", "af_sky", "am_adam", "am_michael",
                     "bf_emma", "bf_isabella", "bm_george", "bm_lewis",
                     "af_aoede", "af_kore", "af_alloy", "af_nova", "af_jessica", "af_river",
                     "am_fenrir", "am_puck", "am_echo", "am_eric", "am_liam", "am_onyx", "am_santa",
                     "bf_alice", "bf_lily", "bm_fable", "bm_daniel"]
        return names.indices.contains(id) ? names[id] : names[1]
    }

    // MARK: - Многоголосая запись

    /// Запись озвучки книги: реплики героев (текст в кавычках) — другим голосом. Только Kokoro: у Piper один голос
    static let multiVoiceKey = "audiobook_multivoice"
    /// Голос реплик — номер из `voices`; не выбран (или совпал с рассказчиком) — подбирается сам
    static let dialogueVoiceKey = "audiobook_dialogue_voice"

    /// Номер голоса Kokoro из `voices`, которым читает рассказчик; nil — не Kokoro (многоголосой записи нет)
    static func kokoroID(of voice: BookVoice) -> Int? {
        switch voice.engine {
        case .kokoroML(let name): voices.indices.first { kokoroName($0) == name }
        case .sherpa(.kokoro): voices.indices.contains(voice.speaker) ? voice.speaker : nil
        case .sherpa(.piper): nil
        }
    }

    /// Голос реплик к рассказчику: выбранный или другого пола с тем же акцентом — реплики сразу отличаются на слух
    static func dialogueVoiceID(narrator: Int) -> Int {
        if let chosen = UserDefaults.standard.object(forKey: dialogueVoiceKey) as? Int,
           voices.indices.contains(chosen), chosen != narrator { return chosen }
        let voice = voices[narrator]
        switch (voice.accentCode, voice.female) {
        case ("en-GB", true): return 9   // George
        case ("en-GB", false): return 7  // Emma
        case (_, true): return 6         // Michael
        case (_, false): return 1        // Bella
        }
    }

    /// Голос Kokoro по имени («bf_emma») тем же движком, что у рассказчика; nil — этим движком такого голоса нет
    /// (на нейроядре — любой из 28 английских, скачивается сам; на процессоре — только 11 из `voices`)
    static func kokoroVoice(named name: String, like narrator: BookVoice) -> BookVoice? {
        switch narrator.engine {
        case .kokoroML:
            return BookVoice(engine: .kokoroML(name), speaker: 0)
        case .sherpa(.kokoro(let model)):
            guard let id = voices.indices.first(where: { kokoroName($0) == name }) else { return nil }
            return BookVoice(engine: .sherpa(.kokoro(model)), speaker: cpuSpeaker(id))
        case .sherpa(.piper):
            return nil
        }
    }

    /// Чем читать реплики при записи этим голосом; nil — многоголосая запись выключена или голос не Kokoro
    static func dialogueVoice(for narrator: BookVoice) -> BookVoice? {
        guard UserDefaults.standard.bool(forKey: multiVoiceKey), let narratorID = kokoroID(of: narrator) else { return nil }
        let id = dialogueVoiceID(narrator: narratorID)
        switch narrator.engine {
        case .kokoroML: return BookVoice(engine: .kokoroML(kokoroName(id)), speaker: 0)
        case .sherpa(let model): return BookVoice(engine: .sherpa(model), speaker: cpuSpeaker(id))
        }
    }

    static let voiceKey = "neural_voice_id"
    /// «Подсветка слов»: по одному вслед за голосом; выключена — подсвечено всё предложение
    static let wordHighlightKey = "neural_word_highlight"
    static var highlightsWords: Bool { UserDefaults.standard.object(forKey: wordHighlightKey) as? Bool ?? true }
    /// У голосов без разметки времени (Piper, Kokoro на процессоре) время слов считается приблизительно
    static var estimatesWordTimes: Bool { highlightsWords }
    /// Читать книги вслух нейросетевым голосом (если он скачан); по умолчанию — да
    static let booksKey = "neural_voice_books"
    /// Замерено при чтении: Kokoro готовит речь медленнее, чем она звучит (iPhone 12, iPad Air 4 и старше)
    static let kokoroSlowKey = "neural_kokoro_too_slow"
    /// Кто читает английские книги: "kokoro", "piper" или "" — сам (Kokoro, если успевает)
    static let englishBooksVoiceKey = "neural_en_books_voice"
    static let downloadSize = "~100 МБ, на iPhone ~150 МБ"
    static let piperDownloadSize = "~67 МБ, на iPhone ~75 МБ"
    /// Для кнопки «Скачать»: одно число вместо двух
    static let piperDownloadSizeShort = "~75 МБ"

    private nonisolated static let archiveURL = URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/kokoro-int8-en-v0_19.tar.bz2")!
    private nonisolated static let folderName = "kokoro-int8-en-v0_19"

    private(set) var phase: Phase = .notDownloaded
    /// Голоса Piper по языкам книг («ru», «en») — скачиваются отдельно
    private(set) var piperPhases: [String: Phase] = [:]
    /// Какой голос Piper качали последним: у языка один ход загрузки, а голосов в списке несколько
    private(set) var wantedPiper: PiperVoice?
    /// Kokoro не успевает читать книги на этом устройстве — книги читает Piper или системный голос
    private(set) var kokoroTooSlow = UserDefaults.standard.bool(forKey: NeuralVoice.kokoroSlowKey)
    private(set) var englishBooksVoice = UserDefaults.standard.string(forKey: NeuralVoice.englishBooksVoiceKey) ?? ""
    /// Чем читаются книги на языке: "system", "piper:<голос>" или "kokoro:<номер>" (английский); выбирается в «Озвучке»
    private(set) var bookChoices: [String: String] = [:]
    /// Фраза «Прослушать» для книг готовится
    private(set) var isPreviewingBook = false
    private let systemPreview = AVSpeechSynthesizer()
    /// Голос Piper, фраза которого готовится для «Прослушать», — в настройках крутится индикатор
    private(set) var previewing: PiperVoice?
    private var previewTask: Task<Void, Never>?
    private let previewNode = AVAudioPlayerNode()
    /// Частота, на которую подключён плеер «Прослушать»; nil — ещё не подключён
    private var previewRate: Double?
    /// Одна загрузка за раз: архивы распаковываются в общую папку
    private var downloadTask: Task<Void, Never>?
    private let audioEngine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private var isEngineReady = false
    /// Номер воспроизведения: после stop() старые куски не считаются
    private var playback = 0
    /// Сколько кусков ещё в очереди плеера
    private var scheduled = 0
    private static let format = AVAudioFormat(standardFormatWithSampleRate: Double(NeuralVoiceEngine.sampleRate), channels: 1)!
    private let engine = NeuralVoiceEngine()
    private var speakTask: Task<Void, Never>?
    private var pendingKey: String?
    private var cache: [String: [Float]] = [:]
    private var cacheOrder: [String] = []
    /// Фраза готовится — в настройках видно «Готовлю голос…»
    private(set) var isPreparing = false

    private init() {
        phase = Self.isInstalled ? .ready : .notDownloaded
        for (language, _) in PiperVoice.languages {
            piperPhases[language] = Self.installedPiper(language: language) != nil ? .ready : .notDownloaded
        }
        reloadChoices()
        // Системе не хватает памяти — модель голоса выгружаем, если сейчас ничего не звучит (загрузится снова при следующей фразе)
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.playerNode.isPlaying else { return }
                await self.engine.unload()
            }
        }
    }

    // MARK: - Где лежит модель

    /// Application Support/NeuralVoice — не попадает в резервную копию iCloud
    nonisolated static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("NeuralVoice", isDirectory: true)
    }

    nonisolated static var modelFolder: URL { root.appendingPathComponent(folderName, isDirectory: true) }

    nonisolated static var isInstalled: Bool {
        let folder = modelFolder
        return ["model.int8.onnx", "voices.bin", "tokens.txt", "espeak-ng-data"].allSatisfy {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
    }

    /// Скачанный голос Piper для книг на этом языке
    nonisolated static func installedPiper(language: String) -> PiperVoice? {
        PiperVoice.allCases.first { voice in
            let folder = root.appendingPathComponent(voice.folder, isDirectory: true)
            return voice.language == language && [voice.modelFile, "tokens.txt", "espeak-ng-data"].allSatisfy {
                FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
            }
        }
    }

    /// «pt-BR», «en_US» → «pt», «en»
    nonisolated static func languageCode(_ language: String) -> String {
        String(language.lowercased().prefix { $0 != "-" && $0 != "_" })
    }

    /// Скачан хотя бы один голос Piper — на любом языке
    var hasPiper: Bool { piperPhases.values.contains(.ready) }

    func piperPhase(_ language: String) -> Phase {
        piperPhases[language] ?? .notDownloaded
    }

    var isDownloading: Bool { downloadTask != nil }

    /// Kokoro на процессоре скачан — слова озвучиваются им; нет — Kokoro на нейроядре (wordsOnNeuralEngineOnly) или системным
    var isActive: Bool { phase == .ready && AppScope.hasVoice }

    var selectedVoice: Int {
        UserDefaults.standard.object(forKey: Self.voiceKey) as? Int ?? 1
    }

    /// Модели на процессоре нет, но скачан Kokoro на нейроядре — слова и выделенное говорит он, тем же голосом, что и книгу
    /// (раньше в этом случае говорил системный голос iOS). В приложении с тренировками — только если он уже в памяти:
    /// ради одного слова ~700 МБ не загружаем
    private var wordsOnNeuralEngineOnly: Bool {
        phase != .ready && AppScope.hasVoice && KokoroML.shared.isReady && (AppScope.isReaderApp || KokoroML.shared.isLoaded)
    }

    /// Голос для слов: выбранный в «Озвучке»; когда модель только на нейроядре — голос английских книг
    private var wordVoice: Int {
        guard wordsOnNeuralEngineOnly, let voice = bookVoice(language: BookLanguage.english), case .kokoroML = voice.engine,
              let id = Self.kokoroID(of: voice) else { return selectedVoice }
        return id
    }

    /// Нажали «Озвучить», а Kokoro на нейроядре не в памяти (выгрузился после 10 минут тишины): загружаем и ждём.
    /// Обычно это 2–5 с; после обновления приложения — ~20 с, столько не ждём: эту фразу скажет системный голос
    private func waitForNeuralEngine() async throws {
        guard !KokoroML.shared.isLoaded else { return }
        KokoroML.shared.preload()
        let deadline = ContinuousClock.now + .seconds(7)
        while !KokoroML.shared.isLoaded {
            guard ContinuousClock.now < deadline else { throw NeuralVoiceError.empty }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    // MARK: - Загрузка

    private static var downloadFailed: String { String(localized: "Не удалось скачать голос. Проверьте интернет и место на iPhone.") }
    private static var unpackFailed: String { String(localized: "Голос скачался не полностью. Попробуйте ещё раз.") }

    /// thenUse — скачали, и книги дальше читает он
    func download(thenUse: Bool = false) {
        guard downloadTask == nil else { return }
        phase = .downloading(0)
        downloadTask = Task {
            do {
                let archive = try await Self.fetch(Self.archiveURL) { fraction in
                    Task { @MainActor in
                        if case .downloading = NeuralVoice.shared.phase { NeuralVoice.shared.phase = .downloading(fraction) }
                    }
                }
                phase = .unpacking(0)
                try await Task.detached(priority: .userInitiated) {
                    try Self.install(archive, folder: Self.folderName) { fraction in
                        Task { @MainActor in NeuralVoice.shared.phase = .unpacking(fraction) }
                    }
                }.value
                phase = Self.isInstalled ? .ready : .failed(Self.unpackFailed)
                if thenUse { useKokoro() }
            } catch is CancellationError {
                phase = .notDownloaded
            } catch {
                phase = .failed(Self.downloadFailed)
            }
            downloadTask = nil
        }
    }

    /// Голос Piper для книг; другой голос того же языка после установки удаляется — место не копится.
    /// thenUse — скачали, и книги на этом языке дальше читает он
    func downloadPiper(_ voice: PiperVoice, thenUse: Bool = false) {
        guard downloadTask == nil else { return }
        let language = voice.language
        wantedPiper = voice
        piperPhases[language] = .downloading(0)
        downloadTask = Task {
            do {
                let archive = try await Self.fetch(voice.archive) { fraction in
                    Task { @MainActor in
                        let shared = NeuralVoice.shared
                        if case .downloading = shared.piperPhase(language) { shared.piperPhases[language] = .downloading(fraction) }
                    }
                }
                piperPhases[language] = .unpacking(0)
                try await Task.detached(priority: .userInitiated) {
                    try Self.install(archive, folder: voice.folder) { fraction in
                        Task { @MainActor in NeuralVoice.shared.piperPhases[language] = .unpacking(fraction) }
                    }
                }.value
                for other in PiperVoice.voices(for: language) where other != voice {
                    try? FileManager.default.removeItem(at: Self.root.appendingPathComponent(other.folder))
                }
                piperPhases[language] = Self.installedPiper(language: language) == voice ? .ready : .failed(Self.unpackFailed)
                // Прежний голос этого языка удалён: если читал он, дальше читает новый
                if piperPhases[language] == .ready, thenUse || bookChoice(language).hasPrefix("piper:") {
                    setBookChoice(language, "piper:\(voice.rawValue)")
                }
            } catch is CancellationError {
                piperPhases[language] = Self.installedPiper(language: language) != nil ? .ready : .notDownloaded
            } catch {
                piperPhases[language] = .failed(Self.downloadFailed)
            }
            downloadTask = nil
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        phase = Self.isInstalled ? .ready : .notDownloaded
        for (language, _) in PiperVoice.languages {
            piperPhases[language] = Self.installedPiper(language: language) != nil ? .ready : .notDownloaded
        }
    }

    /// Удалить модель — освобождает место; озвучка снова системная. Голоса Piper остаются
    func remove() {
        stop()
        cache = [:]
        cacheOrder = []
        Task { await engine.unload() }
        try? FileManager.default.removeItem(at: Self.modelFolder)
        phase = .notDownloaded
        kokoroRemoved()
    }

    /// Kokoro удалён совсем (процессор и нейроядро) — английские книги дальше читает скачанный Piper, а нет его — голос iPhone
    func kokoroRemoved() {
        if phase != .ready, !KokoroML.shared.isReady, bookChoice("en").hasPrefix("kokoro:") { setBookChoice("en", downloadedChoice("en") ?? "system") }
    }

    /// Выгрузить модель из памяти (проба Kokoro на нейроядре — памяти на обе не хватает)
    func unloadEngine() async {
        // Нейроядро загружается ради нажатого слова (waitForNeuralEngine) — это слово и ждёт загрузки, его не отменяем
        if !(wordsOnNeuralEngineOnly && pendingKey != nil) { stop() }
        await engine.unload()
    }

    /// Удалить голос Piper этого языка — его книги дальше читает скачанный Kokoro или голос iPhone
    func removePiper(language: String) {
        Task { await engine.unload() }
        for voice in PiperVoice.voices(for: language) {
            try? FileManager.default.removeItem(at: Self.root.appendingPathComponent(voice.folder))
        }
        piperPhases[language] = .notDownloaded
        if bookChoice(language).hasPrefix("piper:") { setBookChoice(language, downloadedChoice(language) ?? "system") }
    }

    /// Выбор в настройках: кто читает английские книги (прежний выбор — только для переноса на новый)
    func setEnglishBooksVoice(_ choice: String) {
        englishBooksVoice = choice
        UserDefaults.standard.set(choice, forKey: Self.englishBooksVoiceKey)
    }

    // MARK: - Кто читает книги

    static func bookChoiceKey(_ language: String) -> String { "book_voice_\(language)" }

    /// Чем читаются книги на этом языке. Пока выбора не было — как они читались до появления выбора
    func bookChoice(_ language: String) -> String {
        let language = Self.languageCode(language)
        return bookChoices[language] ?? legacyChoice(language)
    }

    /// Прочитать выбор заново: при запуске и после того, как настройки вернулись из резервной копии
    func reloadChoices() {
        englishBooksVoice = UserDefaults.standard.string(forKey: Self.englishBooksVoiceKey) ?? ""
        for (language, _) in PiperVoice.languages {
            bookChoices[language] = UserDefaults.standard.string(forKey: Self.bookChoiceKey(language))
        }
    }

    func setBookChoice(_ language: String, _ choice: String) {
        bookChoices[language] = choice
        UserDefaults.standard.set(choice, forKey: Self.bookChoiceKey(language))
    }

    /// Как книги читались, пока выбора не было: скачанный голос читает, если не выключено «Читать книги этим голосом»
    private func legacyChoice(_ language: String) -> String {
        guard UserDefaults.standard.object(forKey: Self.booksKey) as? Bool ?? true else { return "system" }
        let piper = Self.installedPiper(language: language).map { "piper:\($0.rawValue)" }
        guard language == "en" else { return piper ?? "system" }
        let kokoro = phase == .ready || KokoroML.shared.isReady ? "kokoro:\(selectedVoice)" : nil
        switch englishBooksVoice {
        case "kokoro": return kokoro ?? piper ?? "system"
        case "piper": return piper ?? kokoro ?? "system"
        default: return (KokoroML.shared.isReady || !kokoroTooSlow ? kokoro : nil) ?? piper ?? "system"
        }
    }

    /// Подпись выбранного голоса для строки «Голос» в «Книгах»
    func bookVoiceTitle(_ language: String) -> String {
        let choice = bookChoice(language)
        if choice.hasPrefix("piper:"), let voice = PiperVoice(rawValue: String(choice.dropFirst(6))) { return "Piper · \(voice.title)" }
        if choice.hasPrefix("kokoro:"), let id = Int(choice.dropFirst(7)), let voice = Self.voices.first(where: { $0.id == id }) {
            return "Kokoro · \(voice.name)"
        }
        return "Системный"
    }

    /// Замер скорости Kokoro при чтении — когда английские книги читает Kokoro
    var checksKokoroSpeed: Bool { bookChoice("en").hasPrefix("kokoro:") }

    /// Замер при чтении: Kokoro не успевает — английские книги дальше читает Piper или системный голос
    func markKokoroTooSlow() {
        kokoroTooSlow = true
        UserDefaults.standard.set(true, forKey: Self.kokoroSlowKey)
    }

    /// «Проверить снова» в настройках — следующее чтение опять замерит Kokoro
    func resetKokoroCheck() {
        kokoroTooSlow = false
        UserDefaults.standard.set(false, forKey: Self.kokoroSlowKey)
    }

    // MARK: - Книги вслух

    /// Нейросетевой голос для книги на этом языке по выбору в «Озвучке»; nil — книгу читает системный.
    /// Kokoro на процессоре на A14 и старше не успевает — тогда вместо него Piper, если скачан
    func bookVoice(language: String) -> BookVoice? {
        let language = Self.languageCode(language)
        let choice = bookChoice(language)
        // Как читалось раньше — запоминаем, чтобы выбор не уплывал после скачиваний и удалений.
        // Голосов ещё нет — это не выбор: первый скачанный начнёт читать сам
        if bookChoices[language] == nil, choice != "system" || downloadedChoice(language) != nil { setBookChoice(language, choice) }
        if choice.hasPrefix("piper:") {
            guard let voice = PiperVoice(rawValue: String(choice.dropFirst(6))), voice.language == language,
                  piperPhase(language) == .ready, Self.installedPiper(language: language) == voice else { return nil }
            return piperBookVoice(language: language)
        }
        guard choice.hasPrefix("kokoro:"), language == "en" else { return nil }
        let id = Int(choice.dropFirst(7)) ?? selectedVoice
        // Kokoro: на нейроядре — если скачан и iOS подходит, иначе на процессоре (если успевает)
        if KokoroML.shared.isReady { return BookVoice(engine: .kokoroML(Self.kokoroName(id)), speaker: 0) }
        if phase == .ready, !kokoroTooSlow { return BookVoice(engine: .sherpa(.kokoro(Self.modelFolder)), speaker: Self.cpuSpeaker(id)) }
        return piperBookVoice(language: language)
    }

    /// Что с нейроголосом для книг на языке: читает их, скачан, но выключен, не скачан или такого языка нет
    enum BookVoiceStatus { case on, off, missing, unavailable }

    func bookVoiceStatus(_ language: String) -> BookVoiceStatus {
        let language = Self.languageCode(language)
        if bookVoice(language: language) != nil { return .on }
        if downloadedChoice(language) != nil { return .off }
        return PiperVoice.languages.contains { $0.code == language } ? .missing : .unavailable
    }

    /// Скачанный голос, который может читать книги на этом языке, — как строка выбора; nil — такого нет
    private func downloadedChoice(_ language: String) -> String? {
        if language == "en", KokoroML.shared.isReady || phase == .ready && !kokoroTooSlow { return "kokoro:\(selectedVoice)" }
        guard piperPhase(language) == .ready else { return nil }
        return Self.installedPiper(language: language).map { "piper:\($0.rawValue)" }
    }

    /// Скачали Kokoro — английские книги дальше читает он; какой из его голосов — выбирали раньше
    func useKokoro() {
        guard phase == .ready || KokoroML.shared.isReady, !bookChoice("en").hasPrefix("kokoro:") else { return }
        setBookChoice("en", "kokoro:\(selectedVoice)")
    }

    /// Книги на этом языке дальше читает скачанный голос, а не голос iPhone
    func useDownloadedVoice(_ language: String) {
        let language = Self.languageCode(language)
        if let choice = downloadedChoice(language) { setBookChoice(language, choice) }
    }

    /// Собираются скачать голос для книг. Пока голосов не было, запоминался голос iPhone — это не выбор, скачанный его сменит
    func forgetSystemFallback(_ language: String) {
        let language = Self.languageCode(language)
        guard bookChoices[language] == "system", downloadedChoice(language) == nil else { return }
        bookChoices[language] = nil
        UserDefaults.standard.removeObject(forKey: Self.bookChoiceKey(language))
    }

    /// Скачанный голос Piper для книг на этом языке — запасной, если фразу не смог прочитать Kokoro на нейроядре
    func piperBookVoice(language: String) -> BookVoice? {
        let language = Self.languageCode(language)
        guard piperPhase(language) == .ready, let voice = Self.installedPiper(language: language) else { return nil }
        return BookVoice(engine: .sherpa(.piper(Self.root.appendingPathComponent(voice.folder, isDirectory: true), file: voice.modelFile)),
                         speaker: 0)
    }

    /// «Прослушать» в настройках: короткая фраза голосом Piper
    func previewPiper(_ voice: PiperVoice) {
        stop()
        previewing = voice
        let text = voice.language == "ru" ? "Здравствуйте! Так будут звучать русские книги." : "Hello! This is how English books will sound."
        let model = NeuralVoiceEngine.Model.piper(Self.root.appendingPathComponent(voice.folder, isDirectory: true), file: voice.modelFile)
        previewTask = Task {
            let audio = try? await engine.audio(text, model: model, speaker: 0, speed: 1)
            guard !Task.isCancelled else { return }
            previewing = nil
            if let audio { try? playPreview(audio) }
        }
    }

    /// «Прослушать» для книг: короткая фраза тем голосом и с той скоростью, что выбраны для книг на этом языке
    func previewBook(language: String) {
        stop()
        systemPreview.stopSpeaking(at: .immediate)
        let language = Self.languageCode(language)
        let text = Self.previewText(language)
        guard let voice = bookVoice(language: language) else {
            let utterance = AVSpeechUtterance(string: text)
            let accent = UserDefaults.standard.string(forKey: SpeechSettings.accentKey) ?? SpeechSettings.defaultAccent
            utterance.voice = language == "en"
                ? SpeechSettings.resolveVoice(accent: accent, identifier: UserDefaults.standard.string(forKey: SpeechSettings.voiceKey) ?? "")
                : SpeechSettings.bestVoice(language: language)
            utterance.rate = SpeechSettings.systemRate(speed: BookSpeed.current)
            systemPreview.speak(utterance)
            return
        }
        isPreviewingBook = true
        previewTask = Task {
            let result = try? await bookAudio(text, voice: voice, speed: Float(max(BookSpeed.current, 1)))
            guard !Task.isCancelled else { return }
            isPreviewingBook = false
            if let audio = result?.audio { try? playPreview(audio) }
        }
    }

    /// Фраза для пробы голоса на языке книги
    static func previewText(_ language: String) -> String {
        switch language {
        case "ru": "Здравствуйте! Так будут звучать книги."
        case "pl": "Cześć! Tak będą brzmiały książki."
        case "de": "Hallo! So werden Bücher klingen."
        case "es": "¡Hola! Así sonarán los libros."
        case "uk": "Привіт! Так звучатимуть книги."
        case "pt": "Olá! É assim que os livros vão soar."
        case "nl": "Hallo! Zo klinken boeken."
        case "cs": "Ahoj! Takto budou znít knihy."
        case "fr": "Bonjour ! Voici la voix qui lira vos livres."
        case "it": "Ciao! Ecco la voce che leggerà i tuoi libri."
        default: "Hello! This is how books will sound."
        }
    }

    private func playPreview(_ audio: NeuralVoiceEngine.Audio) throws {
        let rate = Double(audio.sampleRate)
        if previewRate != rate {
            audioEngine.stop()
            if previewRate == nil { audioEngine.attach(previewNode) } else { audioEngine.disconnectNodeOutput(previewNode) }
            audioEngine.connect(previewNode, to: audioEngine.mainMixerNode,
                                format: AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
            previewRate = rate
        }
        if !audioEngine.isRunning {
            try AVAudioSession.sharedInstance().setActive(true)
            try audioEngine.start()
        }
        guard !audio.samples.isEmpty, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(audio.samples.count)),
              let channel = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = buffer.frameCapacity
        audio.samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: audio.samples.count) }
        previewNode.scheduleBuffer(buffer, completionHandler: nil)
        previewNode.play()
    }

    /// Предложение книги — звук; готовится на своём потоке, главный не ждёт
    /// words — начала произнесённых слов в секундах (их отдаёт только Kokoro на нейроядре)
    func bookAudio(_ text: String, voice: BookVoice, speed: Float) async throws -> (audio: NeuralVoiceEngine.Audio, words: [Double]?) {
        switch voice.engine {
        case .sherpa(let model):
            return (try await engine.audio(text, model: model, speaker: voice.speaker, speed: speed), nil)
        case .kokoroML(let name):
            return try await KokoroML.shared.synthesize(text, voice: name, speed: speed)
        }
    }

    /// Скачать файл с прогрессом во временную папку
    private nonisolated static func fetch(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let delegate = DownloadProgress(progress)
        let (temporary, response) = try await URLSession.shared.download(from: url, delegate: delegate)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.removeItem(at: kept)
        try FileManager.default.moveItem(at: temporary, to: kept)
        return kept
    }

    /// Распаковать архив в общую папку голосов. Сначала во временную папку, и только потом — на место прежнего голоса:
    /// оборвалась распаковка (нет места, выход из приложения) — рабочий голос остаётся нетронутым
    private nonisolated static func install(_ archive: URL, folder: String, progress: @escaping @Sendable (Double) -> Void) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var rootFolder = root
        try? rootFolder.setResourceValues(values)
        defer { try? manager.removeItem(at: archive) }
        let staging = root.appendingPathComponent(".installing-\(folder)", isDirectory: true)
        try? manager.removeItem(at: staging)
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }
        try TarBz2Extractor.extract(archive, to: staging, progress: progress)
        let unpacked = staging.appendingPathComponent(folder, isDirectory: true)
        guard manager.fileExists(atPath: unpacked.path(percentEncoded: false)) else { throw NeuralVoiceError.empty }
        let target = root.appendingPathComponent(folder, isDirectory: true)
        try? manager.removeItem(at: target)
        try manager.moveItem(at: unpacked, to: target)
    }

    // MARK: - Речь

    /// Сказать текст нейросетевым голосом; false — голос недоступен, говорит системный.
    /// Длинный текст режется на куски по предложениям и запятым: первый звучит почти сразу,
    /// следующий готовится, пока звучит предыдущий. Пока фраза готовится, повторное нажатие на неё
    /// ничего не запускает заново, а нажатие на другую отменяет старую — очередь не копится
    @discardableResult
    func speak(_ text: String, slow: Bool = false) -> Bool {
        // Выбрали системный голос в «Озвучке» — слова говорит он, даже если Kokoro скачан
        guard isActive || wordsOnNeuralEngineOnly, !SpeechSettings.forcesSystemVoice else { return false }
        let neuralOnly = wordsOnNeuralEngineOnly
        let voice = wordVoice
        // Скорость из «Озвучки» (0,75…1,25); «медленно» — ещё на 30% тише
        let parts = Self.split(text)
        let base = parts.count == 1 && SpeechSettings.wordSlowFactor > 0 ? SpeechSettings.wordSlowFactor : SpeechSettings.neuralSpeedFactor
        let speed = Float(base * (slow ? 0.7 : 1.0))
        let key = "\(voice)|\(speed)|\(text)"
        if pendingKey == key { return true }
        stop()
        guard !parts.isEmpty else { return true }
        pendingKey = key
        isPreparing = true
        let folder = Self.modelFolder
        let began = ContinuousClock.now
        speakTask = Task {
            var index = 0
            do {
                while index < parts.count {
                    let partKey = "\(voice)|\(speed)|\(parts[index])"
                    let samples: [Float]
                    var source = "кеш"
                    var generated = Duration.zero
                    if let cached = cache[partKey] {
                        samples = cached
                    } else if let running = prefetching[partKey], let ready = try? await running.value {
                        // Это слово уже готовится (или подготовлено) с момента выделения — ждём то же, а не делаем заново
                        samples = ready
                        source = "заранее"
                        generated = ContinuousClock.now - began
                    } else {
                        try Task.checkCancellation()
                        if neuralOnly { try await waitForNeuralEngine() }
                        // Kokoro на нейроядре уже в памяти (читается книга) — слово им: быстрее, и вторая модель не нужна
                        let onNeuralEngine = KokoroML.shared.isLoaded
                        source = onNeuralEngine ? "нейроядро" : "процессор"
                        let started = ContinuousClock.now
                        // Без знака в конце модель обрывает последний звук — хрип. Так кончается и одно слово, и последний кусок
                        // длинного выделения (выделили не до точки) — обоим точка и мягкий конец
                        let single = parts.count == 1
                        let raw = try await sound(Self.speechInput(parts[index]), voice: voice, speed: speed, word: single,
                                                  onNeuralEngine: onNeuralEngine, folder: folder)
                        let trimmed = index == 0 ? WordStretch.withoutLeadingSilence(raw) : raw
                        samples = index == parts.count - 1 ? Self.polished(trimmed) : trimmed
                        generated = ContinuousClock.now - started
                        remember(samples, for: partKey)
                    }
                    try Task.checkCancellation()
                    try schedule(samples)
                    if index == 0 {
                        // Замер: сколько от нажатия до начала звука и сколько из этого заняла подготовка звука (с загрузкой модели, если она была холодной)
                        DeviceLog.write("Озвучить: \(source), голос \(Self.kokoroName(voice)), слов \(text.split(whereSeparator: \.isWhitespace).count), до звука \(Self.milliseconds(ContinuousClock.now - began)) мс")
                        print("[TTS слово] \(source): до звука \(Self.milliseconds(ContinuousClock.now - began)) мс, подготовка \(Self.milliseconds(generated)) мс, «\(parts[0])»")
                    }
                    isPreparing = false
                    index += 1
                }
                finish(key)
            } catch is CancellationError {
            } catch {
                // Не справился — недосказанное системным голосом
                DeviceLog.write("Озвучить: Kokoro не ответил — системный голос (\(error))")
                finish(key)
                TextToSpeechManager.shared.speakWithSystemVoice(parts[index...].joined(separator: " "), slow: slow)
            }
        }
        return true
    }

    /// Слово или фраза звучит прямо сейчас (для проверки на телефоне)
    var isSounding: Bool { isEngineReady && playerNode.isPlaying && scheduled > 0 }
    /// Звук отпущен — чужая музыка снова громкая (для проверки на телефоне)
    var isReleased: Bool { !audioEngine.isRunning }

    func stop() {
        previewTask?.cancel()
        previewTask = nil
        previewing = nil
        isPreviewingBook = false
        if previewRate != nil { previewNode.stop() }
        speakTask?.cancel()
        speakTask = nil
        pendingKey = nil
        isPreparing = false
        playback += 1
        scheduled = 0
        if isEngineReady { playerNode.stop() }
        // Прервали на полуслове — музыка другого приложения не должна остаться приглушённой
        if audioEngine.isRunning { releaseWhenQuiet(playback) }
    }

    /// Предложения; длинные (больше 10 слов) — ещё и по запятым, кусками не короче 4 слов
    nonisolated static func split(_ text: String) -> [String] {
        var sentences: [String] = []
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let sentence = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { sentences.append(sentence) }
            return true
        }
        func words(_ string: String) -> Int { string.split(whereSeparator: \.isWhitespace).count }
        var parts: [String] = []
        for sentence in sentences {
            guard words(sentence) > 10 else {
                parts.append(sentence)
                continue
            }
            var current = ""
            for character in sentence {
                current.append(character)
                if ",;:—".contains(character), words(current) >= 4 {
                    parts.append(current.trimmingCharacters(in: .whitespaces))
                    current = ""
                }
            }
            let rest = current.trimmingCharacters(in: .whitespaces)
            if rest.isEmpty { continue }
            if words(rest) < 3, let last = parts.popLast() {
                parts.append(last + " " + rest)
            } else {
                parts.append(rest)
            }
        }
        return parts
    }

    /// Звуки слов, которые готовятся заранее, — ключ как у кеша
    private var prefetching: [String: Task<[Float], Error>] = [:]

    /// Слово выделили, но «Озвучить» ещё не нажали: готовим звук сейчас, чтобы нажатие звучало сразу.
    /// Тот же голос и скорость, что при нажатии (обычная скорость, не «медленно»); готовое — в кеш.
    /// Только короткий текст одним куском; системному голосу готовить нечего
    func prefetch(_ text: String) {
        guard isActive || wordsOnNeuralEngineOnly, !SpeechSettings.forcesSystemVoice else { return }
        // Говорить будет нейроядро, а модель выгрузилась — загружаем, пока читают перевод
        if wordsOnNeuralEngineOnly, !KokoroML.shared.isBusy { KokoroML.shared.preload() }
        // Нейроядро грузится — модель на процессоре рядом не загружаем: вместе в памяти они не помещаются
        if KokoroML.shared.isBusy, !KokoroML.shared.isLoaded { return }
        let parts = Self.split(text)
        guard parts.count == 1, let part = parts.first, part.split(whereSeparator: \.isWhitespace).count <= 4 else { return }
        let voice = wordVoice
        let speed = Float(SpeechSettings.wordSlowFactor > 0 ? SpeechSettings.wordSlowFactor : SpeechSettings.neuralSpeedFactor)
        let key = "\(voice)|\(speed)|\(part)"
        guard cache[key] == nil, prefetching[key] == nil else { return }
        let folder = Self.modelFolder
        let onNeuralEngine = KokoroML.shared.isLoaded
        prefetching[key] = Task {
            defer { prefetching[key] = nil }
            let input = Self.speechInput(part)
            let raw = try await sound(input, voice: voice, speed: speed, word: true, onNeuralEngine: onNeuralEngine, folder: folder)
            let samples = Self.polished(WordStretch.withoutLeadingSilence(raw))
            remember(samples, for: key)
            return samples
        }
    }

    /// Звук куска текста. Одиночное слово медленнее обычного модель делает на обычной скорости, а замедляется готовый звук:
    /// на низкой скорости Kokoro растягивает конец слова в хрип (WordStretch). Не вышло замедлить — модель на нужной скорости, как раньше
    private func sound(_ input: String, voice: Int, speed: Float, word: Bool, onNeuralEngine: Bool, folder: URL) async throws -> [Float] {
        func run(_ modelSpeed: Float) async throws -> [Float] {
            onNeuralEngine
                ? try await KokoroML.shared.synthesize(input, voice: Self.kokoroName(voice), speed: modelSpeed).audio.samples
                : try await engine.generate(input, voice: voice, speed: modelSpeed, folder: folder)
        }
        let modelSpeed = word ? WordStretch.modelSpeed(for: speed) : speed
        let raw = try await run(modelSpeed)
        guard modelSpeed != speed else { return raw }
        if let slowed = WordStretch.slowedDown(raw, rate: speed / modelSpeed) { return slowed }
        return try await run(speed)
    }

    /// Текст для модели: у одиночного слова без знака в конце — точка («Now» → «Now.»). Без неё модель обрывает последний звук
    /// и в конце слышен хрип; с точкой заканчивает, как фразу. В кеше и на экране слово остаётся прежним
    /// Исключение — «who»: в af_heart с любым знаком в конце гласная начинается как в «hue» («хью»), без знака — чистое «ху»,
    /// как внутри фразы (в других голосах не хуже). У остальных слов отказ от точки ничего не улучшил — проверено 99 коротких
    nonisolated static func speechInput(_ part: String) -> String {
        let word = part.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        if word.lowercased() == "who" { return word }
        guard let last = part.last, last.isLetter || last.isNumber else { return part }
        return part + "."
    }

    /// Короткое слово: мягкое начало, затухание в конце и немного тишины после — остаток звука не обрывается резко
    nonisolated static func polished(_ samples: [Float]) -> [Float] {
        guard samples.count > 1_200 else { return samples }
        var result = samples
        let fadeIn = 120   // 5 мс при 24 кГц
        for index in 0..<fadeIn { result[index] *= Float(index) / Float(fadeIn) }
        let fadeOut = 600  // 25 мс
        for index in 0..<fadeOut { result[result.count - 1 - index] *= Float(index) / Float(fadeOut) }
        result.append(contentsOf: [Float](repeating: 0, count: 2_400))  // 100 мс тишины
        return result
    }

    private nonisolated static func milliseconds(_ duration: Duration) -> Int {
        let parts = duration.components
        return Int(parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000)
    }

    /// Открыли английскую книгу: слова при нажатии озвучивает модель на процессоре, и в «Чтении» её никто не загружал —
    /// первое слово ждало 2–3 с. Не грузим, если слова скажет Kokoro на нейроядре (он грузится при открытии книги и сам
    /// выгружает эту модель — вместе в памяти они не помещаются) или выбран системный голос
    func warmUpForWords() {
        guard !SpeechSettings.forcesSystemVoice, !KokoroML.shared.isBusy else { return }
        if let voice = bookVoice(language: BookLanguage.english), case .kokoroML = voice.engine { return }
        warmUp()
    }

    /// Загрузить модель заранее — первая фраза не ждёт 2–3 с загрузки
    func warmUp() {
        guard isActive else { return }
        let folder = Self.modelFolder
        let speaker = selectedVoice
        Task { try? await engine.warmUp(folder, speaker: speaker) }
    }

    private func finish(_ key: String) {
        guard pendingKey == key else { return }
        pendingKey = nil
        isPreparing = false
    }

    /// Последние озвученные фразы — повтор того же слова звучит сразу
    private func remember(_ samples: [Float], for key: String) {
        if cache[key] == nil { cacheOrder.append(key) }
        cache[key] = samples
        if cacheOrder.count > 40 { cache[cacheOrder.removeFirst()] = nil }
    }

    // MARK: - Воспроизведение

    /// Куски ставятся в очередь плеера друг за другом — без пауз между ними
    private func schedule(_ samples: [Float]) throws {
        if !isEngineReady {
            audioEngine.attach(playerNode)
            audioEngine.connect(playerNode, to: audioEngine.mainMixerNode, format: Self.format)
            isEngineReady = true
        }
        if !audioEngine.isRunning {
            try AVAudioSession.sharedInstance().setActive(true)
            try audioEngine.start()
        }
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        scheduled += 1
        let current = playback
        playerNode.scheduleBuffer(buffer) { [weak self] in
            Task { @MainActor in self?.bufferFinished(current) }
        }
        if !playerNode.isPlaying { playerNode.play() }
    }

    /// Всё сказано — через секунду тишины выключаем звук, и музыка возвращается к прежней громкости.
    /// Сессию не трогаем, если её взяла запись голоса («Произнеси») или читалка читает вслух
    private func bufferFinished(_ current: Int) {
        guard current == playback else { return }
        scheduled -= 1
        guard scheduled == 0, pendingKey == nil else { return }
        releaseWhenQuiet(current)
    }

    private func releaseWhenQuiet(_ current: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, current == self.playback, self.scheduled == 0, self.pendingKey == nil else { return }
                self.audioEngine.stop()
                let session = AVAudioSession.sharedInstance()
                guard session.category == .playback, !TextToSpeechManager.keepsSessionActive,
                      !TextToSpeechManager.shared.isSpeaking else { return }
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }
}

/// Сама модель: загружается при первой фразе и держится в памяти, пока голосом пользуются;
/// через 3 минуты тишины выгружается — память нужна приложению
actor NeuralVoiceEngine {
    static let sampleRate = 24_000

    /// Kokoro — английский, много голосов; Piper — один голос в модели (русский для книг)
    enum Model: Sendable, Equatable {
        case kokoro(URL)
        case piper(URL, file: String)
    }

    struct Audio: Sendable {
        let samples: [Float]
        let sampleRate: Int
    }

    private var tts: SherpaOnnxOfflineTtsWrapper?
    /// Какая модель в памяти: другая — выгружаем и загружаем нужную
    private var loaded: Model?
    /// С каким языком espeak загружен Kokoro: британские голоса — «en-gb», иначе произношение выходит американским и с искажениями
    private var loadedLang = ""
    /// Британская фонетика в этой модели не нашлась — дальше сразу американская
    private var britishUnsupported = false
    private static let britishLang = "en-gb-x-rp"
    private var unloadTask: Task<Void, Never>?

    func generate(_ text: String, voice: Int, speed: Float, folder: URL) throws -> [Float] {
        try audio(text, model: .kokoro(folder), speaker: voice, speed: speed).samples
    }

    func audio(_ text: String, model: Model, speaker: Int, speed: Float) throws -> Audio {
        // Отменили, пока ждали очереди, — не тратим секунды на устаревшую фразу
        try Task.checkCancellation()
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return Audio(samples: [], sampleRate: Self.sampleRate) }
        // Голоса 11–27 есть только у Kokoro на нейроядре; модель на процессоре знает 0–10 — похожий голос
        var speaker = speaker
        if case .kokoro = model { speaker = NeuralVoice.cpuSpeaker(speaker) }
        var lang = Self.lang(for: model, speaker: speaker)
        if lang == Self.britishLang, britishUnsupported { lang = "en-us" }
        var generated = try load(model, lang: lang).generate(text: clean, sid: speaker, speed: speed)
        // Нет такого голоса espeak — библиотека возвращает пустоту (раньше на этом падало приложение): читаем по-старому
        if generated.audio == nil, lang == Self.britishLang {
            britishUnsupported = true
            generated = try load(model, lang: "en-us").generate(text: clean, sid: speaker, speed: speed)
        }
        scheduleUnload()
        guard generated.audio != nil else { throw NeuralVoiceError.empty }
        let samples = generated.samples
        guard !samples.isEmpty else { throw NeuralVoiceError.empty }
        return Audio(samples: samples, sampleRate: Int(generated.sampleRate))
    }

    func warmUp(_ folder: URL, speaker: Int) throws {
        _ = try load(.kokoro(folder), lang: Self.lang(for: .kokoro(folder), speaker: NeuralVoice.cpuSpeaker(speaker)))
        scheduleUnload()
    }

    /// Голоса Kokoro 7–10 (Emma, Isabella, George, Lewis) — британские
    nonisolated static func lang(for model: Model, speaker: Int) -> String {
        guard case .kokoro = model else { return "" }
        return speaker >= 7 ? britishLang : "en-us"
    }

    func unload() {
        unloadTask?.cancel()
        tts = nil
        loaded = nil
    }

    private func load(_ model: Model, lang: String = "") throws -> SherpaOnnxOfflineTtsWrapper {
        if let tts, loaded == model, loadedLang == lang { return tts }
        tts = nil
        loaded = nil
        // Замер на A14: 4 потока быстрее всего (2 — на 10% медленнее, 3 — ещё медленнее: поток уходит на экономное ядро)
        let threads = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount - 2))
        let folder: URL
        let required: String
        switch model {
        case .kokoro(let url): (folder, required) = (url, "model.int8.onnx")
        case .piper(let url, let file): (folder, required) = (url, file)
        }
        let path = { (name: String) in folder.appendingPathComponent(name).path }
        guard FileManager.default.fileExists(atPath: path(required)) else { throw NeuralVoiceError.notInstalled }
        var config = switch model {
        case .kokoro:
            sherpaOnnxOfflineTtsConfig(model: sherpaOnnxOfflineTtsModelConfig(
                kokoro: sherpaOnnxOfflineTtsKokoroModelConfig(model: path("model.int8.onnx"), voices: path("voices.bin"),
                                                              tokens: path("tokens.txt"), dataDir: path("espeak-ng-data"), lang: lang),
                numThreads: threads, debug: 0))
        case .piper(_, let file):
            sherpaOnnxOfflineTtsConfig(model: sherpaOnnxOfflineTtsModelConfig(
                vits: sherpaOnnxOfflineTtsVitsModelConfig(model: path(file), lexicon: "", tokens: path("tokens.txt"),
                                                          dataDir: path("espeak-ng-data")),
                numThreads: threads, debug: 0))
        }
        let created = SherpaOnnxOfflineTtsWrapper(config: &config)
        guard created.tts != nil else { throw NeuralVoiceError.notInstalled }
        tts = created
        loaded = model
        loadedLang = lang
        return created
    }

    private func scheduleUnload() {
        unloadTask?.cancel()
        unloadTask = Task {
            try? await Task.sleep(for: .seconds(180))
            guard !Task.isCancelled else { return }
            tts = nil
            loaded = nil
        }
    }
}

enum NeuralVoiceError: Error { case notInstalled, empty }

/// Прогресс загрузки модели
nonisolated private final class DownloadProgress: NSObject, URLSessionTaskDelegate, Sendable {
    private let report: @Sendable (Double) -> Void

    init(_ report: @escaping @Sendable (Double) -> Void) {
        self.report = report
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let report = self.report
        // Наблюдение держится, пока жив task — через свойство progress
        let observation = task.progress.observe(\.fractionCompleted) { progress, _ in
            report(progress.fractionCompleted)
        }
        objc_setAssociatedObject(task, &DownloadProgress.key, observation, .OBJC_ASSOCIATION_RETAIN)
    }

    nonisolated(unsafe) private static var key = 0
}
