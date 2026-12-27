import SwiftUI
import SwiftData
import WidgetKit
import AppIntents

@main
struct MyApp: App {
    @Environment(\.scenePhase) private var scenePhase
    #if DEBUG
    @MainActor private static var benchStarted = false
    #endif
    @AppStorage(StudyScope.storageKey) private var studyScope = StudyScope()
    @AppStorage(AppMode.storageKey) private var mode = AppMode.learning
    @AppStorage(AppPalette.accentKey) private var paletteAccent = ""
    @AppStorage(AppDesign.storageKey) private var appDesign = AppDesign.classic.rawValue
    @AppStorage(AppPalette.buttonKey) private var paletteButton = ""
    @AppStorage(AppPalette.backgroundKey) private var paletteBackground = ""
    @AppStorage(AppPalette.blackKey) private var paletteBlack = false
    @AppStorage(StylePalette.classicKey) private var classicPalette = ""
    @AppStorage(StylePalette.sketchKey) private var sketchPalette = ""
    /// Шрифты приложения (Настройки → «Оформление» → «Шрифты»): смена перестраивает приложение
    @AppStorage(DevFontSet.classicKey) private var devFontsClassic = ""
    @AppStorage(DevFontSet.sketchKey) private var devFontsSketch = ""

    // Создаем ModelContainer один раз и храним его в свойстве
    private var container: ModelContainer?
    /// Та же база — для команд Siri и «Команд» (LexiStreamIntents): они работают вне экранов
    static var sharedContainer: ModelContainer?
    /// Если база не открылась — вместо падения показываем экран с причиной и копией данных
    private var startupError: String?

    init() {
        // Выпуск — читалка: режим «Только читалка» до того, как кто-то прочтёт настройки (AppScope)
        AppScope.applyAtLaunch()
        AppLanguage.applyAtLaunch()
        BookSpeed.mergeOldSettings()
        AppFonts.register()
        // Свои шрифты из Настроек → Шрифт → Управление шрифтами
        UserFontStore.registerAll()
        SketchChrome.apply(AppDesign.isSketch)
        do {
            // База — в общей с виджетом папке: виджет «Повторение» оценивает слова прямо в ней
            let sharedContainer = try AppGroup.container(url: Self.storeURL())
            self.container = sharedContainer
            Self.sharedContainer = sharedContainer

            // Извлекаем контекст в локальную переменную, чтобы безопасно передать его в Task
            let mainContext = sharedContainer.mainContext

            // Загружаем words.csv при первом запуске и сливаем его обновления
            Task { @MainActor in
                // Один профиль: убирает дубликаты, если они успели появиться
                UserProfile.ensureSingle(in: mainContext)
                await DataPreloader.syncAtLaunch(context: mainContext)
                // В Stream своих словарей нет — и встроенного «Интерфейс приложений» тоже (AppScope)
                if AppScope.hasWordLists { InterfaceDictionary.sync(context: mainContext) }
                // Обрывки «ca» / «wo» / «sha» из разобранных книг — в can't / won't / shall
                DataPreloader.fixContractionFragments(context: mainContext)
                DataPreloader.resetImagesIfSourcesChanged(context: mainContext)
                // «Чтение»: голос для английских книг — заранее в память, и начало последней озвученной книги
                // готовится заранее (если включено в настройках)
                if AppScope.hasVoice {
                    KokoroML.shared.preloadIfReading()
                    ReaderSpeech.prepareLastBook(in: mainContext)
                }
                // Поиск iPhone: книги и свои слова; Siri — список книг для «Открой книгу»
                SpotlightIndex.refresh(in: mainContext)
                LexiStreamShortcuts.updateAppShortcutParameters()
                // Читалка: словарь произношений (подсветка правил, «Как читать») и словарные формы iOS (статусы слов)
                // готовятся в фоне — первая раскраска книги без разовой задержки
                if !AppMode.isLearningOnly {
                    Task.detached(priority: .utility) {
                        _ = PronunciationDictionary.shared.phones(for: "a")
                        _ = BookWordStatusSnapshot.lemmas(in: "Words were read.")
                    }
                }
                guard AppMode.current == .learning else { return }
                // Слова озвучивает нейроголос — модель в памяти заранее, первое слово без ожидания
                NeuralVoice.shared.warmUp()
                await Self.prepareLearning(context: mainContext)
            }
        } catch {
            self.container = nil
            self.startupError = String(describing: error)
        }
    }

    var body: some Scene {
        WindowGroup {
            if let container {
                ContentView()
                    // Цвета читаются при отрисовке — после «Применить» в Настройках корень строится заново
                    .id("\(paletteAccent)|\(paletteButton)|\(paletteBackground)|\(paletteBlack)|\(classicPalette)|\(sketchPalette)|\(appDesign)|\(devFontsClassic)|\(devFontsSketch)")
                    .modelContext(container.mainContext)
                    .appThemedColorScheme()
                    // Текст растёт по «Размеру текста» iPhone, но не до самых огромных размеров, где ломаются шапки и карточки
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            } else {
                StartupFailureView(error: startupError ?? String(localized: "неизвестная ошибка"))
                    .appThemedColorScheme()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                reloadWordsChangedByWidget()
                // Один раз: главы уже добавленных книг по строкам-заголовкам («STAVE ONE.»)
                if let context = container?.mainContext { Task { await ChapterRegroup.runOnce(in: context) } }
                // Вернулись в приложение — Kokoro мог выгрузиться (10 минут без чтения)
                if AppScope.hasVoice { KokoroML.shared.preloadIfReading() }
                #if DEBUG
                // Энергосбережение, нагрев, зарядка — в журнал (от них скорость голоса меняется в 1,5–2 раза)
                PhoneState.startLogging()
                // Замер скорости Kokoro на телефоне: запуск с -debug_kokoro_bench YES (один раз за запуск)
                if UserDefaults.standard.bool(forKey: "debug_kokoro_bench"), !Self.benchStarted {
                    Self.benchStarted = true
                    Task { await KokoroML.shared.benchmark() }
                }
                // Правки движка Kokoro по одной против оригинала: запуск с -debug_kokoro_compare YES
                if UserDefaults.standard.bool(forKey: "debug_kokoro_compare"), !Self.benchStarted {
                    Self.benchStarted = true
                    Task { await KokoroML.shared.compare() }
                }
                // Слова и фразы разной длины системным голосом и Kokoro — в файлы: запуск с -debug_word_voice YES
                if UserDefaults.standard.bool(forKey: "debug_word_voice"), !Self.benchStarted {
                    Self.benchStarted = true
                    Task { await DebugWordVoice.run() }
                }
                if UserDefaults.standard.bool(forKey: "debug_word_stop"), !Self.benchStarted {
                    Self.benchStarted = true
                    Task { await DebugWordVoice.checkStop() }
                }
                // Нагрузочная проверка Kokoro на вылеты: запуск с -debug_kokoro_soak <секунд>
                let soakSeconds = UserDefaults.standard.double(forKey: "debug_kokoro_soak")
                if soakSeconds > 0, !Self.benchStarted {
                    Self.benchStarted = true
                    Task { await KokoroML.shared.soak(seconds: soakSeconds) }
                }
                // ВРЕМЕННО: запись глав с компьютера (-debug_record_book …), см. DebugRecording.swift
                if let context = container?.mainContext { DebugRecording.startIfAsked(in: context) }
                // Запись глав в фоне: -debug_record_test <id книги> …, см. DebugBackgroundRecording.swift
                if let context = container?.mainContext { DebugBackgroundRecording.startIfAsked(in: context) }
                // ВРЕМЕННО: чтение главы вслух с компьютера (-debug_live_book …), см. DebugLiveReading.swift
                if let context = container?.mainContext { DebugLiveReading.startIfAsked(in: context) }
                #endif
                if mode == .learning { NeuralVoice.shared.warmUp() }
                // Сообщения об ошибках и сигналы словаря, сохранённые без интернета; новые правки словаря
                Task {
                    guard let container else { return }
                    await WordReports.flush()
                    await DictionarySignals.flush()
                    if mode == .learning { await DictionaryPatch.sync(context: container.mainContext) }
                }
            case .background:
                shareWithWidget()
                // Добавили книгу или слово — в поиске iPhone и в списке книг Siri они появятся сразу
                if let context = container?.mainContext {
                    SpotlightIndex.refresh(in: context)
                    LexiStreamShortcuts.updateAppShortcutParameters()
                }
            default: break
            }
        }
        .onChange(of: mode) { _, mode in
            // Тексты напоминаний — про слова или про чтение
            DailyReminder.refresh()
            // Из «Чтения» в «Изучение» — догоняем то, что при запуске пропустили
            guard mode == .learning else { return }
            guard let container else { return }
            Task { await Self.prepareLearning(context: container.mainContext) }
        }
    }

    /// Нужно только «Изучению»: в «Чтении» не запускается — меньше работы при каждом открытии
    private static func prepareLearning(context: ModelContext) async {
        // Встроенные темы «Сообщества» — после переустановки возвращаются, с новой версией обновляются
        BuiltInTopics.sync(context: context)
        // Одобренные правки словаря с сервера — поверх words.csv
        await DictionaryPatch.sync(context: context)
        // Голос для озвучки — заранее, чтобы первое слово не запиналось
        TextToSpeechManager.shared.prepare()
    }

    /// Виджет оценил слова, пока приложение было в фоне. Слова в памяти — со старым расписанием,
    /// и сохранение приложения затёрло бы ответы виджета; повторный запрос подтягивает их из базы
    private func reloadWordsChangedByWidget() {
        guard let context = container?.mainContext else { return }
        for key in Set(AppGroup.takeWordsChangedByWidget()) {
            _ = AppGroup.word(forKey: key, in: context)
        }
    }

    /// Уходим в фон: сохранить прогресс и обновить виджет — у слов могло поменяться расписание
    private func shareWithWidget() {
        container?.mainContext.saveReporting()
        // «Продолжить чтение» показывает место в книге — обновляем виджеты в любом режиме
        // Не все виджеты: «Слово дня» меняется в полночь само, а каждое обновление открывает базу и тратит бюджет виджетов
        defer {
            for kind in ["ReadingWidget", "ListeningWidget", "WordReviewWidget", "StreakWidget"] {
                WidgetCenter.shared.reloadTimelines(ofKind: kind)
            }
        }
        // Виджет «Повторение» — для изучения: в «Чтении» тренировок нет, расписание слов не меняется
        guard mode == .learning else { return }
        AppGroup.defaults.set(studyScope.rawValue, forKey: StudyScope.storageKey)
    }

    /// База в общей папке. При первом запуске с виджетом её копия переносится из папки приложения;
    /// старая остаётся как есть — запасной. Нет доступа к общей папке или копирование не удалось — работаем по-старому
    static func storeURL() -> URL {
        let old = AppGroup.appStoreURL
        guard let shared = AppGroup.sharedStoreURL else { return old }
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: shared.path(percentEncoded: false)) || !fileManager.fileExists(atPath: old.path(percentEncoded: false)) {
            return shared
        }
        let folder = shared.deletingLastPathComponent()
        // База — файл и его журналы (-wal, -shm), картинки и обложки — в соседней папке .default_SUPPORT
        let names = ["default.store", "default.store-wal", "default.store-shm", ".default_SUPPORT"]
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            // Сама база — последней: пока её нет, копирование при следующем запуске начнётся заново
            for name in names.reversed() {
                let source = old.deletingLastPathComponent().appending(path: name)
                let target = folder.appending(path: name)
                guard fileManager.fileExists(atPath: source.path(percentEncoded: false)) else { continue }
                try? fileManager.removeItem(at: target)
                try fileManager.copyItem(at: source, to: target)
            }
            return shared
        } catch {
            for name in names { try? fileManager.removeItem(at: folder.appending(path: name)) }
            return old
        }
    }
}
