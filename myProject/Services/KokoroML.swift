import AVFoundation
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

    nonisolated static let installedKey = "kokoro_ml_installed"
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
        phase = Self.isInstalled ? .ready : .notDownloaded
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
    nonisolated static var modelFolders: [URL] {
        let models = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("fluidaudio/Models", isDirectory: true)
        return [models.appendingPathComponent("kokoro-82m-coreml"), models.appendingPathComponent("kokoro")]
    }

    /// Файлы на месте и загрузка была доведена до конца
    nonisolated static var isInstalled: Bool { UserDefaults.standard.bool(forKey: installedKey) && modelsExist }

    private nonisolated static var modelsExist: Bool {
        modelFolders.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: - Загрузка

    /// Скачать (если нет) и сразу загрузить в память; скачали — английские книги читает он
    /// (thenUse — даже если до этого для них был выбран другой голос)
    func download(thenUse: Bool = false) {
        guard phase != .downloading else { return }
        phase = .downloading
        Task {
            do {
                _ = try await loaded()
                UserDefaults.standard.set(true, forKey: Self.installedKey)
                phase = .ready
                if thenUse { NeuralVoice.shared.useKokoro() }
            } catch {
                phase = .failed(String(localized: "Не удалось скачать голос. Проверьте интернет и место на iPhone."))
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

    /// Проба (раздел разработчика): новый генератор FluidAudio 0.18.6+ целиком на нейроядре (у авторов — бета) вместо
    /// Noise → Vocoder → Tail. Докачивает ~620 МБ (декодеры и пакеты генератора); выключили — эти файлы удаляются.
    /// По умолчанию выключен: прежний путь с нашим Tail (Vendor/FluidAudio/LEXISTREAM.md)
    nonisolated static let foldedKey = "kokoro_ml_folded"
    nonisolated static var usesFoldedGenerator: Bool { UserDefaults.standard.bool(forKey: foldedKey) }

    /// Включить или выключить новый генератор: модель выгружается; включили — докачивается и загружается заново,
    /// выключили — его файлы удаляются, следующая загрузка идёт прежним путём
    func setFoldedGenerator(_ isOn: Bool) {
        UserDefaults.standard.set(isOn, forKey: Self.foldedKey)
        Task {
            await unload()
            if isOn {
                download()
            } else {
                Self.removeFoldedFiles()
            }
        }
    }

    /// Файлы нового генератора: `decoder/` и `fold/` в каждой версии модели (ANE-v3/<версия>/<язык>/)
    private nonisolated static func removeFoldedFiles() {
        guard let releases = modelFolders.first?.appendingPathComponent("ANE-v3", isDirectory: true),
              let revisions = try? FileManager.default.contentsOfDirectory(at: releases, includingPropertiesForKeys: nil)
        else { return }
        for revision in revisions {
            for language in (try? FileManager.default.contentsOfDirectory(at: revision, includingPropertiesForKeys: nil)) ?? [] {
                for name in ["fold", "decoder"] {
                    try? FileManager.default.removeItem(at: language.appendingPathComponent(name, isDirectory: true))
                }
            }
        }
    }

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
        // С FluidAudio 0.18.5 — штатной настройкой computeUnits (Self.computeUnits), Tail и большой стек — наши (Vendor/FluidAudio).
        // С 0.18.7 новый генератор целиком на нейроядре по умолчанию выключен (usesFoldedGenerator — проба)
        let task = Task { () throws -> KokoroAneManager in
            // Kokoro на процессоре — из памяти: обе модели вместе не помещаются (на iPhone 12 iOS закрывала приложение)
            await NeuralVoice.shared.unloadEngine()
            let folded = Self.usesFoldedGenerator
            let manager = KokoroAneManager(computeUnits: Self.computeUnits, version: .v3, foldedGenerator: folded)
            try await manager.initialize()
            return manager
        }
        loadTask = task
        defer { loadTask = nil }
        let manager = try await task.value
        self.manager = manager
        isLoaded = true
        DeviceLog.write(String(format: "Kokoro: загружена за %.1f с%@", Date().timeIntervalSince(began),
                               Self.usesFoldedGenerator ? " (новый генератор)" : ""))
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

    #if DEBUG
    /// Наши правки движка по одной против оригинала — в одном запуске, вперемешку: нагрев и энергосбережение влияют на всех
    /// одинаково. Запуск — -debug_kokoro_compare YES; медианы (мс) — в debug.log
    func compare() async {
        let setups: [(name: String, stack: Bool, tail: Bool, albert: Bool)] = [
            ("оригинал", false, false, false), ("+стек", true, false, false), ("+Tail", false, true, false),
            ("+Albert 64", false, false, true), ("все три", true, true, true),
        ]
        let phrases = ["Oh dear!", "She looked at the clock.", "It was the best of times, it was the worst of times.",
                       "Alice was beginning to get very tired of sitting by her sister on the bank, and of having nothing to do."]
        guard let manager = try? await loaded() else { return DeviceLog.write("Сравнение: голос не загрузился") }
        func use(_ setup: (name: String, stack: Bool, tail: Bool, albert: Bool)) {
            KokoroAneGPUPolicy.usesLargeStack = setup.stack
            KokoroAneGPUPolicy.usesNativeTail = setup.tail
            KokoroAneGPUPolicy.skipsSmallAlbertBucket = setup.albert
        }
        defer { use(setups[4]) }
        func median(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.sorted()[values.count / 2] }
        var made: [String: [Double]] = [:], albert: [String: [Double]] = [:], tail: [String: [Double]] = [:]
        var first: [Int: [Float]] = [:], difference: [String: Float] = [:]
        DeviceLog.write("Сравнение: начало, \(PhoneState.summary)")
        // Нулевой круг — прогрев, не считается
        for round in 0..<6 {
            for (number, phrase) in phrases.enumerated() {
                for shift in setups.indices {
                    let setup = setups[(shift + round) % setups.count]
                    use(setup)
                    let began = Date()
                    guard let result = try? await manager.synthesizeDetailed(text: phrase, voice: "af_heart", speed: 1) else {
                        DeviceLog.write("Сравнение: ошибка, \(setup.name), «\(phrase)»")
                        continue
                    }
                    guard round > 0 else { continue }
                    let key = "\(number)|\(setup.name)"
                    made[key, default: []].append(Date().timeIntervalSince(began) * 1000)
                    albert[key, default: []].append(result.timings.albert)
                    tail[key, default: []].append(result.timings.tail)
                    if setup.name == "оригинал" { first[number] = result.samples }
                    if let base = first[number], base.count == result.samples.count {
                        let worst = zip(base, result.samples).reduce(Float(0)) { max($0, abs($1.0 - $1.1)) }
                        difference[key] = max(difference[key] ?? 0, worst)
                    }
                }
            }
        }
        for number in phrases.indices {
            for setup in setups {
                let key = "\(number)|\(setup.name)"
                DeviceLog.write(String(format: "Сравнение: %d симв., %@: всего %.0f мс, albert %.0f, tail %.0f, отличие звука %@",
                                       phrases[number].count, setup.name, median(made[key] ?? []), median(albert[key] ?? []),
                                       median(tail[key] ?? []), difference[key].map { String(format: "%.5f", $0) } ?? "другая длина"))
            }
        }
        DeviceLog.write("Сравнение: конец, \(PhoneState.summary)")
    }

    /// Нагрузочная проверка на вылеты: seconds секунд подряд готовит фразы разной длины (от слова до ~150 знаков — предел
    /// при чтении книг) разными голосами, без звука. Запуск — -debug_kokoro_soak 300; в фон приложение уводят с компьютера
    /// (открыть «Настройки»): тихий звук не даёт iOS его усыпить. Итоги — в debug.log каждые ~20 с и в конце
    func soak(seconds: Double) async {
        let text = """
        Alice was beginning to get very tired of sitting by her sister on the bank, and of having nothing to do: once or twice \
        she had peeped into the book her sister was reading, but it had no pictures or conversations in it, and what is the use \
        of a book, thought Alice, without pictures or conversations? So she was considering in her own mind, as well as she could, \
        for the hot day made her feel very sleepy and stupid, whether the pleasure of making a daisy-chain would be worth the \
        trouble of getting up and picking the daisies, when suddenly a White Rabbit with pink eyes ran close by her. In 1865 there \
        were 27 rabbits; Dr. Smith paid $3.50 for one! "Oh dear! Oh dear! I shall be too late!" it said.
        """
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let voices = ["af_heart", "am_michael", "bf_emma", "bm_george"]
        let keeper = SilentKeeper()
        keeper.start()
        defer { keeper.stop() }
        do {
            let manager = try await loaded()
            // Без наших правок — для сравнения: -debug_kokoro_original YES
            if UserDefaults.standard.bool(forKey: "debug_kokoro_original") {
                KokoroAneGPUPolicy.usesLargeStack = false
                KokoroAneGPUPolicy.usesNativeTail = false
                KokoroAneGPUPolicy.skipsSmallAlbertBucket = false
            }
            DeviceLog.write("Нагрузка: начало, \(Int(seconds)) с")
            let began = Date()
            var total = (count: 0, errors: 0, bad: 0, background: 0, sound: 0.0, made: 0.0, worst: 0.0)
            var reported = Date()
            var start = 0
            func report(_ title: String) {
                DeviceLog.write(String(format: "%@: %.0f с, фраз %d (в фоне %d), ошибок %d, плохой звук %d, речи %.0f с, ×%.3f, худшая ×%.2f, до лимита памяти %.0f МБ, %@",
                                       title, Date().timeIntervalSince(began), total.count, total.background, total.errors, total.bad,
                                       total.sound, total.made / max(total.sound, 0.01), total.worst,
                                       Double(os_proc_available_memory()) / 1_048_576, PhoneState.summary))
            }
            while Date().timeIntervalSince(began) < seconds {
                // Длина — по кругу 1…24 слова, место в тексте сдвигается: каждый раз другое число звуков
                let length = total.count % 24 + 1
                var phrase = (0..<length).map { words[(start + $0) % words.count] }.joined(separator: " ")
                if phrase.count > 150 { phrase = String(phrase.prefix(150)) }
                start = (start + length) % words.count
                let phraseBegan = Date()
                if UIApplication.shared.applicationState == .background { total.background += 1 }
                do {
                    let result = try await manager.synthesizeDetailed(text: phrase, voice: voices[total.count / 24 % voices.count], speed: 1)
                    let sound = Double(result.samples.count) / Double(max(result.sampleRate, 1))
                    let made = Date().timeIntervalSince(phraseBegan)
                    let peak = result.samples.reduce(Float(0)) { max($0, abs($1)) }
                    if !peak.isFinite || peak < 0.02 || peak > 1.5 || sound < 0.2 {
                        total.bad += 1
                        DeviceLog.write(String(format: "Нагрузка: плохой звук, пик %.3f, %.2f с — «%@»", peak, sound, phrase))
                    }
                    total.sound += sound
                    total.made += made
                    total.worst = max(total.worst, made / max(sound, 0.01))
                } catch {
                    total.errors += 1
                    DeviceLog.write("Нагрузка: ошибка \(error) — «\(phrase)»")
                }
                total.count += 1
                scheduleUnload()
                if Date().timeIntervalSince(reported) > 20 {
                    reported = Date()
                    report("Нагрузка")
                }
            }
            report("Нагрузка: конец")
        } catch {
            DeviceLog.write("Нагрузка: голос не загрузился — \(error)")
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

#if DEBUG
/// Тишина в плеер: пока идёт нагрузочная проверка, iOS не усыпляет приложение в фоне. Чужой звук не прерывает
@MainActor
final class SilentKeeper {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()

    func start() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 24_000) else { return }
        buffer.frameLength = 24_000
        buffer.floatChannelData?[0].initialize(repeating: 0, count: 24_000)
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        try? engine.start()
        player.scheduleBuffer(buffer, at: nil, options: .loops)
        player.play()
    }

    func stop() {
        player.stop()
        engine.stop()
    }
}
#endif
