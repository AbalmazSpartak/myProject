import Foundation
import Observation
import FluidAudio
import UIKit
import os

/// Kokoro на нейроядре (FluidAudio, Core ML): на iPhone 12 готовит речь в 5 раз быстрее, чем она звучит
/// (на процессоре через sherpa-onnx не успевал). Модель (~440 МБ) скачивается по кнопке в настройках;
/// в память загружается ~25 с — поэтому заранее, при открытии английской книги. В памяти ~700 МБ,
/// поэтому Kokoro на процессоре на это время выгружается; через 10 минут тишины выгружается и этот.
/// Видеоядро не используем: при заблокированном экране iOS его не даёт, а без него на iPhone 12 даже быстрее —
/// поэтому Kokoro читает и при заблокированном экране. Для этого FluidAudio — своя копия в Vendor/FluidAudio
/// (что изменено — Vendor/FluidAudio/LEXISTREAM.md).
/// На iOS 26.4 и новее авторы библиотеки сообщают о падениях при долгом синтезе (FluidAudio #844, #889) — см. isSupported
@MainActor
@Observable
final class KokoroML {
    static let shared = KokoroML()

    enum Phase: Equatable {
        case notDownloaded
        case downloading
        case ready
        case failed(String)
    }

    static let installedKey = "kokoro_ml_installed"
    /// Настройки: в режиме «Чтение» загружать заранее, при запуске приложения (по умолчанию — да)
    static let preloadKey = "kokoro_ml_preload"
    /// Язык последней открытой книги — нужен ли Kokoro вообще (русские книги читает Piper)
    static let lastBookLanguageKey = "last_book_language"
    static let downloadSize = "~440 МБ"

    private(set) var phase: Phase = .notDownloaded
    /// Модель в памяти — фразы готовятся сразу
    private(set) var isLoaded = false
    private var manager: KokoroAneManager?
    private var loadTask: Task<KokoroAneManager, Error>?
    private var unloadTask: Task<Void, Never>?

    private init() {
        phase = UserDefaults.standard.bool(forKey: Self.installedKey) && Self.modelsExist ? .ready : .notDownloaded
        // Модели старого режима (проба «без видеоядра») не нужны — место освобождаем
        if let legacy = Self.modelFolders.first?.appendingPathComponent("ANE") {
            try? FileManager.default.removeItem(at: legacy)
        }
        UserDefaults.standard.removeObject(forKey: "kokoro_ml_no_gpu")
    }

    /// iOS 18 – 26.3 — везде; 26.4 – 26.x — нет: Core ML у Kokoro падает при долгом синтезе.
    /// iOS 27 и новее — только на чипах без SME: падение без видеоядра (#889) — в ядре vadd_fp16_sme на A19 Pro,
    /// у iPhone 12 (A14) таких команд нет. Долгим чтением на iOS 27 не проверено
    nonisolated static let isSupported: Bool = {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        if version.majorVersion >= 27 { return !hasSME }
        return version.majorVersion < 26 || version.minorVersion < 4
    }()

    /// Матричные команды процессора (SME): A18, M4 и новее
    private nonisolated static var hasSME: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm.FEAT_SME", &value, &size, nil, 0) == 0 && value != 0
    }

    /// Модель в памяти или грузится прямо сейчас
    var isBusy: Bool { isLoaded || loadTask != nil }

    /// Скачан и на этой iOS работает
    var isReady: Bool { phase == .ready && Self.isSupported }

    /// Где FluidAudio держит модели: сам Kokoro и общий для него разбор произношения
    private nonisolated static var modelFolders: [URL] {
        let models = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("fluidaudio/Models", isDirectory: true)
        return [models.appendingPathComponent("kokoro-82m-coreml"), models.appendingPathComponent("kokoro")]
    }

    private nonisolated static var modelsExist: Bool {
        modelFolders.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: - Загрузка

    /// Скачать (если нет) и сразу загрузить в память; скачали — английские книги читает он
    func download() {
        guard phase != .downloading else { return }
        phase = .downloading
        Task {
            do {
                _ = try await loaded()
                UserDefaults.standard.set(true, forKey: Self.installedKey)
                phase = .ready
            } catch {
                phase = .failed("Не удалось скачать голос. Проверьте интернет и место на iPhone.")
            }
        }
    }

    /// Режим «Чтение», запуск или возврат в приложение: загрузить заранее — к нажатию ▶️ уже готов.
    /// Только если это включено и английские книги читает Kokoro на нейроядре; последняя книга английская —
    /// или приложение обновилось: тогда iOS заново компилирует модель под нейроядро (~25 с вместо ~2 с) — пусть это
    /// случится сейчас, при запуске, а не при первом открытии книги
    func preloadIfReading() {
        guard AppScope.hasVoice, AppMode.current == .reading,
              UserDefaults.standard.object(forKey: Self.preloadKey) as? Bool ?? true,
              let voice = NeuralVoice.shared.bookVoice(language: BookLanguage.english),
              case .kokoroML = voice.engine else { return }
        let english = (UserDefaults.standard.string(forKey: Self.lastBookLanguageKey) ?? BookLanguage.english).hasPrefix("en")
        if english || UserDefaults.standard.string(forKey: Self.compiledBuildKey) != Self.buildID {
            preload()
        }
    }

    /// Для какой сборки приложения модель уже компилировалась под нейроядро
    private static let compiledBuildKey = "kokoro_ml_compiled_build"

    /// Сборка приложения: версия, номер и время самого файла программы (номер сборки при разработке не меняется)
    private static var buildID: String {
        let info = Bundle.main.infoDictionary
        let version = "\(info?["CFBundleShortVersionString"] ?? "")-\(info?["CFBundleVersion"] ?? "")"
        let date = (try? Bundle.main.executableURL?.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate?.timeIntervalSince1970 ?? 0
        return "\(version)-\(Int(date))"
    }

    /// Загрузить заранее — первая фраза книги не ждёт ~25 с
    func preload() {
        guard isReady else { return }
        Task { _ = try? await loaded() }
    }

    /// Удалить модель — освобождает ~440 МБ
    func remove() {
        Task {
            await unload()
            for folder in Self.modelFolders { try? FileManager.default.removeItem(at: folder) }
            UserDefaults.standard.set(false, forKey: Self.installedKey)
            phase = .notDownloaded
            NeuralVoice.shared.kokoroRemoved()
        }
    }

    func unload() async {
        unloadTask?.cancel()
        await manager?.cleanup()
        manager = nil
        isLoaded = false
    }

    /// Без видеоядра: Noise и Tail на процессоре, быстрый вокодер выключен, остальное — нейроядро (штатный вариант FluidAudio
    /// для iOS 27; на iOS 26 и старше по умолчанию Noise и Tail шли бы на видеоядро, которого нет при заблокированном экране)
    nonisolated static let computeUnits = KokoroAneComputeUnits.aneTailCpu

    private func loaded() async throws -> KokoroAneManager {
        if let manager { return manager }
        if let loadTask { return try await loadTask.value }
        // Загрузка запоминается (loadTask) сразу, без ожиданий до этого места: раньше перед ней выгружался Piper, и вызов,
        // пришедший за это время (запуск приложения + заготовка фраз), запускал вторую загрузку — две копии по ~700 МБ
        // (в журнале телефона по две строки «загрузка началась» в одну секунду)
        let began = Date()
        let compiled = UserDefaults.standard.string(forKey: Self.compiledBuildKey) == Self.buildID
        DeviceLog.write("Kokoro: загрузка в память началась (\(compiled ? "модель уже скомпилирована" : "после обновления — компиляция"))")
        // Без моделей видеоядра (быстрый вокодер с декодерами, Noise и Tail на видеоядре): фразы идут путём
        // нейроядро + процессор. Замер на iPhone 12 (2026-11-29): так даже быстрее — фраза 7 с звука за 0,93 с
        // против 1,09 с, короткая 3,4 с — 0,42 с против 1,26 с; свободной памяти ~1540 МБ вместо ~1040 МБ;
        // первая загрузка после обновления ~20 с вместо ~34 с. И работает при заблокированном экране.
        // С FluidAudio 0.18.5 — штатной настройкой computeUnits (Self.computeUnits), Tail и большой стек — наши (Vendor/FluidAudio)
        let task = Task { () throws -> KokoroAneManager in
            // Kokoro на процессоре — из памяти: обе модели вместе не помещаются (на iPhone 12 iOS закрывала приложение)
            await NeuralVoice.shared.unloadEngine()
            let manager = KokoroAneManager(computeUnits: Self.computeUnits, version: .v3)
            try await manager.initialize()
            return manager
        }
        loadTask = task
        defer { loadTask = nil }
        let manager = try await task.value
        self.manager = manager
        isLoaded = true
        DeviceLog.write(String(format: "Kokoro: загружена за %.1f с", Date().timeIntervalSince(began)))
        // Скомпилирована для этой сборки — дальше загрузка ~2 с
        UserDefaults.standard.set(Self.buildID, forKey: Self.compiledBuildKey)
        scheduleUnload()
        return manager
    }

    private func scheduleUnload() {
        unloadTask?.cancel()
        unloadTask = Task {
            try? await Task.sleep(for: .seconds(600))
            guard !Task.isCancelled else { return }
            await unload()
        }
    }

    // MARK: - Речь

    /// Звук и начало каждого произнесённого слова в секундах (nil — сопоставить не удалось)
    func synthesize(_ text: String, voice: String, speed: Float) async throws -> (audio: NeuralVoiceEngine.Audio, words: [Double]?) {
        let manager = try await loaded()
        scheduleUnload()
        let background = UIApplication.shared.applicationState == .background
        let began = Date()
        let result = try await manager.synthesizeDetailed(text: text, voice: voice, speed: speed)
        Self.logTimings(result, text: text, background: background, made: Date().timeIntervalSince(began))
        return (NeuralVoiceEngine.Audio(samples: result.samples, sampleRate: result.sampleRate), Self.wordStarts(result))
    }

    #if DEBUG
    /// Замер скорости Kokoro на телефоне: четыре фразы по два раза — в журнал (debug.log) и в консоль. Запуск с аргументом
    /// -debug_kokoro_bench YES (devicectl device process launch … --console). Первая фраза — прогрев
    func benchmark() async {
        let phrases = [
            "It was the best of times, it was the worst of times.",
            "Alice was beginning to get very tired of sitting by her sister on the bank, and of having nothing to do.",
            "The sun had not yet risen, and the little town lay quiet under a grey sky, waiting for the morning to come.",
            "\"Well,\" said the old man slowly, \"I suppose we shall have to find another way across the river before the snow.\"",
        ]
        do {
            let manager = try await loaded()
            DeviceLog.write("Замер: начало")
            print("[TTS] замер: начало"); fflush(stdout)
            for phrase in phrases {
                for _ in 0..<2 {
                    let began = Date()
                    let result = try await manager.synthesizeDetailed(text: phrase, voice: "af_heart", speed: 1)
                    Self.logTimings(result, text: phrase, background: false, made: Date().timeIntervalSince(began))
                }
            }
            DeviceLog.write("Замер: конец")
            print("[TTS] замер: конец"); fflush(stdout)
        } catch {
            DeviceLog.write("Замер: ошибка \(error)")
            print("[TTS] замер: ошибка \(error)"); fflush(stdout)
        }
    }
    #endif

    /// Журнал замеров (debug.log, только отладочная сборка): на экране или в фоне, путь, скорость относительно звучания,
    /// этапы, запас памяти и состояние телефона (энергосбережение, нагрев, зарядка)
    private static func logTimings(_ result: KokoroAneSynthesisResult, text: String, background: Bool, made: Double) {
        #if DEBUG
        let seconds = Double(result.samples.count) / Double(max(result.sampleRate, 1))
        let t = result.timings
        let stages = [("albert", t.albert), ("post", t.postAlbert), ("align", t.alignment), ("prosody", t.prosody),
                      ("source", t.nativeSource), ("decoder", t.decoder), ("generator", t.generator),
                      ("noise", t.noise), ("vocoder", t.vocoder), ("tail", t.tail)]
            .filter { $0.1 > 0 }.map { "\($0.0) \(Int($0.1.rounded()))" }.joined(separator: ", ")
        let line = String(format: "Kokoro %@ — %@: %d симв., %.2f с звука за %.2f с (×%.2f); мс: %@; до лимита памяти %.0f МБ; телефон: %@",
                          background ? "В ФОНЕ" : "на экране", KokoroAneGPUPolicy.lastPath, text.count, seconds, made,
                          made / max(seconds, 0.01), stages, Double(os_proc_available_memory()) / 1_048_576, PhoneState.summary)
        DeviceLog.write(line)
        print("[TTS] " + line)
        fflush(stdout)
        #endif
    }

    /// Начала слов: звуки (IPA) один к одному с длительностями модели, слова — через пробел.
    /// Звуков больше или меньше, чем длительностей (символ не из словаря модели, текст разбит на куски), — nil
    nonisolated static func wordStarts(_ result: KokoroAneSynthesisResult) -> [Double]? {
        let scalars = Array(result.phonemes.unicodeScalars)
        let durations = result.predictedDurations
        guard durations.count == scalars.count + 2, !result.samples.isEmpty else {
            #if DEBUG
            print("[TTS] звуков \(scalars.count), длительностей \(durations.count) — без подсветки слов: \(result.phonemes)")
            fflush(stdout)
            #endif
            return nil
        }
        let total = durations.reduce(0) { $0 + Int($1) }
        guard total > 0 else { return nil }
        let secondsPerFrame = Double(result.samples.count) / Double(result.sampleRate) / Double(total)
        // Первая длительность — начало (BOS)
        var frames = Int(durations[0])
        var starts: [Double] = []
        var inWord = false
        for (index, scalar) in scalars.enumerated() {
            if scalar == " " {
                inWord = false
            } else if !inWord, scalar.properties.isAlphabetic {
                starts.append(Double(frames) * secondsPerFrame)
                inWord = true
            }
            frames += Int(durations[index + 1])
        }
        return starts
    }
}
