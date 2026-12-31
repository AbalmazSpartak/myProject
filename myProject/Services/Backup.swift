import Foundation
import SwiftData

/// Резервная копия: прогресс слов, свои слова и словари, профиль, статистика, настройки,
/// темы «Сообщества» и (по желанию) книги и аудио. Один JSON-файл — его можно сохранить в iCloud Drive,
/// Google Drive или на iPhone через «Файлы»
nonisolated struct BackupFile: Codable, Sendable {
    static let currentVersion = 1

    var version = currentVersion
    var createdAt = Date()
    var includesMedia: Bool
    var words: [WordRecord]
    var lists: [ListRecord]
    var categories: [String]
    var profile: ProfileRecord?
    var topics: [TopicRecord]
    /// Оценки и реакции всех тем, и встроенных тоже — по id темы. В старых копиях поля нет
    var topicRatings: [UUID: TopicRatingRecord]?
    /// Обсуждения всех тем. В старых копиях поля нет
    var topicComments: [CommentRecord]?
    var books: [BookRecord]
    /// Настройки приложения и общие с виджетом (статистика, серия) — как есть, в формате plist
    var settings: Data
    var sharedSettings: Data
    /// Свои шрифты (Настройки → Шрифт → Управление шрифтами) — всегда, без переключателя. В копиях до 2026-12-16 поля нет
    var userFonts: [FontFileRecord]?
    /// Время чтения по дням и книгам (Профиль → Статистика) — в копиях до 2026-12-28 поля нет
    var readingLog: ReadingLog?

    /// Файл шрифта как есть
    struct FontFileRecord: Codable, Sendable {
        var name: String
        var data: Data
    }

    struct WordRecord: Codable, Sendable {
        var english: String
        var russian: String
        var partOfSpeech: String
        var transcription: String
        var example: String
        var cefrLevel: String
        var tags: String
        var categoryName: String?
        var isCustom: Bool
        var isMistake: Bool
        var isImageHidden: Bool
        var state: Int
        var difficulty: Double
        var stability: Double
        var dueDate: Date
        var reps: Int
        var lapses: Int
        var lastReview: Date?
        /// Пример из книги и его книга; в старых копиях их нет — читаются как nil
        var bookExample: String?
        var bookExampleSource: String?

        var key: String { [english, partOfSpeech, russian].joined(separator: "|") }
    }

    struct ListRecord: Codable, Sendable {
        var id: UUID
        var name: String
        var createdAt: Date
        var frequencies: [String: Int]
        var wordKeys: [String]
        /// Фото скана — только в копии с медиа; в старых копиях поля нет
        var photos: [Data]?
    }

    struct ProfileRecord: Codable, Sendable {
        var name: String
        var avatar: Data?
        var flashcardsEnRuCorrect: Int, flashcardsEnRuTotal: Int
        var flashcardsRuEnCorrect: Int, flashcardsRuEnTotal: Int
        var quizEnRuCorrect: Int, quizEnRuTotal: Int
        var quizRuEnCorrect: Int, quizRuEnTotal: Int
        var tetrisHighScore: Int
    }

    struct TopicRecord: Codable, Sendable {
        var id: UUID
        var section: String
        var title: String
        var text: String
        var words: [TopicWord]
        var createdAt: Date
        var blocksData: Data
        var savedAt: Date?
        var clips: [ClipRecord]
    }

    struct CommentRecord: Codable, Sendable {
        var id: UUID
        var topicID: UUID
        var text: String
        var authorName: String
        var createdAt: Date
        var editedAt: Date?
        var parentID: UUID?
        var isMine: Bool
        var isLikedByMe: Bool
    }

    struct TopicRatingRecord: Codable, Sendable {
        var rating: Int
        var reactions: [String]
    }

    struct ClipRecord: Codable, Sendable {
        var id: UUID
        var data: Data
        var fileExtension: String
    }

    struct BookRecord: Codable, Sendable {
        var id: UUID
        var title: String
        var author: String
        var addedAt: Date
        var lastOpenedAt: Date?
        var gutenbergID: Int?
        var cover: Data?
        var chaptersData: Data
        var position: Int
        /// В копиях до «Героев и мест» его нет
        var furthest: Int?
        /// Перевод книги и сопоставление абзацев — в копиях до перевода их нет
        var translationData: Data?
        var alignmentData: Data?
        var bookmarksData: Data?
        /// В копиях до заметок их нет
        var notesData: Data?
        /// В копиях до 2026-11-28 его нет
        var format: String?
        /// Рисунки и рукописные заметки (BookInk) — в копиях до 2026-12-04 их нет
        var inkData: Data?
        /// Шрифт, вшитый в книгу (EPUB, BookFontStore): имя из CSS и файлы. В копиях до 2026-12-16 их нет
        var fontFamily: String?
        var fontFiles: [FontFileRecord]?
        /// Своя группа и теги — в копиях до 2026-12-17 их нет
        var groupName: String?
        var tags: [String]?
        /// Подзаголовок, серия, издание, описание; язык, выбранный вручную; замки полей — в копиях до 2026-12-18 их нет
        var metadata: BookMetadata?
        var language: String?
        var lockedFields: [String]?
        /// Картинки в тексте (схемы со сканов PDF, BookFigureStore) — в копиях до 2026-12-18 их нет
        var figureFiles: [FontFileRecord]?
        /// Текст ещё не загружен (книгу добавили ради живой озвучки) — в копиях до 2026-12-28 поля нет
        var isTextPending: Bool?

        /// Закладки, заметки и рисунки; рисунки поверх текста — один на абзац, как на странице книги (MarkItem)
        var marksCount: Int {
            let bookmarks = bookmarksData.flatMap { try? JSONDecoder().decode([BookBookmark].self, from: $0).count } ?? 0
            let notes = notesData.flatMap { try? JSONDecoder().decode([BookNote].self, from: $0).count } ?? 0
            let ink = BookInk.decode(inkData)
            return bookmarks + notes + ink.sketches.count + Set(ink.strokes.map(\.paragraph)).count
        }
    }

    /// Что в копии — для подтверждения перед восстановлением
    var summary: String {
        AppScope.isReaderApp ? readerSummary : learningSummary
    }

    /// Stream: книги и пометки, а не слова
    private var readerSummary: String {
        let marks = books.reduce(0) { $0 + $1.marksCount }
        return [includesMedia ? BookCounts.books(books.count) : nil, marks > 0 ? BookCounts.marks(marks) : nil,
                String(localized: "настройки"), readingLog.map { _ in String(localized: "статистика") }]
            .compactMap { $0 }.joined(separator: ", ")
    }

    private var learningSummary: String {
        let learned = words.filter { $0.reps > 0 }.count
        var parts = [String(localized: "слов с прогрессом: \(learned)"), String(localized: "своих слов: \(words.filter(\.isCustom).count)"),
                     String(localized: "словарей: \(lists.count)"), String(localized: "тем: \(topics.count)")]
        if includesMedia { parts.append(String(localized: "книг: \(books.count)")) }
        if let userFonts, !userFonts.isEmpty { parts.append(String(localized: "своих шрифтов: \(userFonts.count)")) }
        return parts.joined(separator: ", ")
    }
}

enum BackupError: LocalizedError {
    case unreadable, newerVersion
    /// Страховочная копия текущих данных не записалась — заменять данные нельзя
    case safetyCopyFailed(String)
    /// Страницам комиксов из копии не хватает места
    case noRoom

    var errorDescription: String? {
        switch self {
        case .unreadable: return String(localized: "Это не резервная копия \(AppBrand.name) или файл повреждён.")
        case .newerVersion: return String(localized: "Копия сделана в более новой версии приложения — обновите приложение.")
        case .safetyCopyFailed(let reason): return String(localized: "Не удалось сохранить страховочную копию текущих данных (\(reason)). Восстановление остановлено")
        case .noRoom: return String(localized: "на iPhone мало места")
        }
    }
}

@MainActor
enum Backup {
    /// Настройки приложения, которые входят в копию. Служебные (хэш словаря, версии картинок) — нет:
    /// после восстановления приложение пересчитает их само
    private static let settingsKeys = [
        "app_theme", AppMode.storageKey, AppMode.askKey, "translation_mode", "show_word_images", Haptics.enabledKey, OverviewLayout.storageKey, PolyglotProgress.storageKey, RaceBotLevel.storageKey, RaceWordSource.storageKey, RaceAnswerMode.storageKey,
        ReaderSettings.themeKey, ReaderSettings.fontSizeKey, ReaderSettings.fontKey, ReaderSettings.overridesBookFontKey, ReaderSettings.serifFamilyKey, ReaderSettings.sansFamilyKey, ReaderSettings.fontWeightKey, ReaderSettings.monoFamilyKey, ReaderSettings.spacingKey,
        ReaderSettings.nightBrightnessKey, ReaderSettings.nightWarmthKey, ReaderSettings.nightTextKey, "scan_hide_learning",
        DailyReminder.enabledKey, DailyReminder.timeKey, CloudContext.enabledKey, CloudContext.qualityKey, BookWordsAI.choiceKey,
        SpeechSettings.accentKey, SpeechSettings.rateKey, BookSpeed.key, BookSpeed.oldRateKey, NeuralVoice.wordHighlightKey, SpeechSettings.autoSpeakKey, SpeechSettings.voiceKey,
        DailyNewWords.limitKey, "new_words_day", "new_words_count", SessionLength.key, StudyScope.storageKey,
        "books_order", LaunchScreen.storageKey,
    ] + lookKeys + readingKeys + [ReaderSettings.hyphenationKey, ReaderSettings.savedThemesKey, ReaderQuickAction.storageKey, ReaderAutoScroll.speedKey, AmbientPlayer.soundsKey, AmbientPlayer.volumeKey] + ReaderSettings.layoutKeys + RSVPSettings.allKeys
        + NeuralVoice.PiperVoice.languages.map { NeuralVoice.bookChoiceKey($0.code) } + RaceGhost.allKeys
    /// Стиль, цвета и шрифты приложения. Сменились — корень приложения строится заново (MyApp)
    private static let lookKeys = [
        AppDesign.storageKey, AppPalette.accentKey, AppPalette.buttonKey, AppPalette.backgroundKey, AppPalette.blackKey,
        StylePalette.classicKey, StylePalette.sketchKey, DevFontSet.classicKey, DevFontSet.sketchKey,
    ]
    /// Что ещё выбирают в читалке, плеере и каталогах. Пароли каталогов и ключи ИИ в копию не попадают: они в связке ключей
    private static let readingKeys = [
        GlassDensity.storageKey, ReaderSettings.layoutKey, ReaderSettings.pageTurnKey, ReaderSettings.parallelKey, ReaderSettings.phonicsKey,
        ReaderSettings.phonicsRulesKey, ReaderSettings.wordStatusKey, "reader_theme_basic", AppMode.tapTranslationKey,
        ReaderSelectionCard.systemTranslatorKey, BookPersonalFit.levelKey, NoteStyle.lastKey, NoteColor.lastKey, "player_shows_cover",
        "liveaudio_speed", "audio_library_sort", "audio_catalog_sort", OPDSCatalogStore.key,
        NeuralVoice.voiceKey, NeuralVoice.booksKey, NeuralVoice.englishBooksVoiceKey, NeuralVoice.multiVoiceKey, NeuralVoice.dialogueVoiceKey,
        KokoroML.preloadKey, ProfileAvatarArt.storageKey,
    ] + AssistantSettings.allKeys
    /// Общие с виджетом: оценки по дням, серия дней
    private static let sharedKeys = ["daily_study_ratings", "daily_study_totals", "streak_days", "streak_best", StudyScope.storageKey]

    // MARK: - Создание

    static func make(context: ModelContext, includeMedia: Bool) -> BackupFile {
        let allWords = context.fetchAllWords()
        // Встроенные слова без прогресса и правок в копию не нужны — они есть в приложении
        let words = allWords.filter { $0.isCustom || $0.reps > 0 || $0.isMistake || $0.isImageHidden || !$0.lists.isEmpty }
            .map(record)
        let lists = ((try? context.fetch(FetchDescriptor<WordList>())) ?? []).map { list in
            BackupFile.ListRecord(id: list.id, name: list.name, createdAt: list.createdAt, frequencies: list.frequencies,
                                  wordKeys: list.words.map(AppGroup.key(of:)), photos: includeMedia ? list.photos : nil)
        }
        let categories = ((try? context.fetch(FetchDescriptor<Category>())) ?? []).map(\.name)
        // Профилей в базе бывает несколько (создавались при первом открытии экранов) — берём тот, где больше данных
        let profile = ((try? context.fetch(FetchDescriptor<UserProfile>())) ?? [])
            .max { ($0.totalAnswers + $0.tetrisHighScore) < ($1.totalAnswers + $1.tetrisHighScore) }
            .map { p in
            BackupFile.ProfileRecord(
                name: p.name, avatar: p.avatarData,
                flashcardsEnRuCorrect: p.flashcardsEnRuCorrect, flashcardsEnRuTotal: p.flashcardsEnRuTotal,
                flashcardsRuEnCorrect: p.flashcardsRuEnCorrect, flashcardsRuEnTotal: p.flashcardsRuEnTotal,
                quizEnRuCorrect: p.quizEnRuCorrect, quizEnRuTotal: p.quizEnRuTotal,
                quizRuEnCorrect: p.quizRuEnCorrect, quizRuEnTotal: p.quizRuEnTotal,
                tetrisHighScore: p.tetrisHighScore)
        }
        let allTopics = (try? context.fetch(FetchDescriptor<CommunityTopic>())) ?? []
        let topicRatings = Dictionary(allTopics.filter { $0.rating > 0 || !$0.reactions.isEmpty }.map {
            ($0.id, BackupFile.TopicRatingRecord(rating: $0.rating, reactions: $0.reactions))
        }, uniquingKeysWith: { first, _ in first })
        let topicComments = allTopics.flatMap { topic in
            topic.comments.map {
                BackupFile.CommentRecord(id: $0.id, topicID: topic.id, text: $0.text, authorName: $0.authorName,
                                         createdAt: $0.createdAt, editedAt: $0.editedAt, parentID: $0.parentID,
                                         isMine: $0.isMine, isLikedByMe: $0.isLikedByMe)
            }
        }
        let topics = allTopics.filter(\.isMine).map { topic in
            BackupFile.TopicRecord(
                id: topic.id, section: topic.section, title: topic.title, text: topic.text, words: topic.words,
                createdAt: topic.createdAt, blocksData: topic.blocksData, savedAt: topic.savedAt,
                clips: includeMedia ? topic.audioClips.map { .init(id: $0.id, data: $0.data, fileExtension: $0.fileExtension) } : [])
        }
        let books: [BackupFile.BookRecord] = includeMedia ? ((try? context.fetch(FetchDescriptor<Book>())) ?? []).map { book -> BackupFile.BookRecord in
            let font = BookFontStore.load(book: book.id)
            return BackupFile.BookRecord(id: book.id, title: book.title, author: book.author, addedAt: book.addedAt,
                                  lastOpenedAt: book.lastOpenedAt, gutenbergID: book.gutenbergID, cover: book.coverData,
                                  chaptersData: book.chaptersData, position: book.position, furthest: book.furthest,
                                  translationData: book.translationData, alignmentData: book.alignmentData,
                                  bookmarksData: book.bookmarksData, notesData: book.notesData, format: book.format,
                                  inkData: book.inkData, fontFamily: font?.family,
                                  fontFiles: font.map { $0.files.compactMap(fontRecord) },
                                  groupName: book.groupName, tags: book.tags,
                                  metadata: book.metadata, language: book.language, lockedFields: book.lockedFields,
                                  figureFiles: figureRecords(book: book.id), isTextPending: book.isTextPending)
        } : []
        return BackupFile(includesMedia: includeMedia, words: words, lists: lists, categories: categories, profile: profile,
                          topics: topics, topicRatings: topicRatings, topicComments: topicComments, books: books,
                          settings: plist(from: .standard, keys: settingsKeys),
                          sharedSettings: plist(from: AppGroup.defaults, keys: sharedKeys),
                          userFonts: UserFontStore.fileURLs.compactMap(fontRecord), readingLog: ReadingTime.shared.log)
    }

    /// Картинки книги; nil — их нет
    private static func figureRecords(book: UUID) -> [BackupFile.FontFileRecord]? {
        let files = BookFigureStore.files(book: book)
        return files.isEmpty ? nil : files.map { BackupFile.FontFileRecord(name: $0.name, data: $0.data) }
    }

    private static func fontRecord(_ url: URL) -> BackupFile.FontFileRecord? {
        (try? Data(contentsOf: url)).map { BackupFile.FontFileRecord(name: url.lastPathComponent, data: $0) }
    }

    private static func record(_ word: Word) -> BackupFile.WordRecord {
        BackupFile.WordRecord(
            english: word.english, russian: word.russian, partOfSpeech: word.partOfSpeech,
            transcription: word.transcription, example: word.example, cefrLevel: word.cefrLevel, tags: word.tags,
            categoryName: word.category?.name, isCustom: word.isCustom, isMistake: word.isMistake,
            isImageHidden: word.isImageHidden, state: word.state.rawValue, difficulty: word.difficulty,
            stability: word.stability, dueDate: word.dueDate, reps: word.reps, lapses: word.lapses, lastReview: word.lastReview,
            bookExample: word.bookExample.isEmpty ? nil : word.bookExample,
            bookExampleSource: word.bookExampleSource.isEmpty ? nil : word.bookExampleSource)
    }

    private static var lookValues: [String] {
        lookKeys.map { "\(UserDefaults.standard.object(forKey: $0) ?? "")" }
    }

    private static func plist(from defaults: UserDefaults, keys: [String]) -> Data {
        var values: [String: Any] = [:]
        for key in keys {
            if let value = defaults.object(forKey: key) { values[key] = value }
        }
        return (try? PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)) ?? Data()
    }

    nonisolated static func encode(_ backup: BackupFile) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(backup)
    }

    nonisolated static func decode(_ data: Data) throws -> BackupFile {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let backup = try? decoder.decode(BackupFile.self, from: data) else { throw BackupError.unreadable }
        guard backup.version <= BackupFile.currentVersion else { throw BackupError.newerVersion }
        return backup
    }

    static func fileName(for date: Date = Date()) -> String {
        "\(AppBrand.name)-\(date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day()))"
    }

    // MARK: - Восстановление: текущее заменяется тем, что в копии

    /// С этих слов начинаются имена страховочных копий в «Документах» приложения
    private nonisolated static let safetyPrefix = "Перед восстановлением"

    /// Со временем до секунды: второе восстановление за день не затрёт первую копию — прежние данные могут быть только в ней
    static func safetyName(for date: Date = Date()) -> String {
        let time = Calendar(identifier: .gregorian).dateComponents([.hour, .minute, .second], from: date)
        return "\(safetyPrefix) \(fileName(for: date)) " + String(format: "%02d.%02d.%02d", time.hour ?? 0, time.minute ?? 0, time.second ?? 0) + ".json"
    }

    /// Страховочные копии прошлых восстановлений: видны и удаляются в «Месте на iPhone»
    nonisolated static var safetyCopies: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: URL.documentsDirectory, includingPropertiesForKeys: [.fileSizeKey, .creationDateKey])) ?? [])
            .filter { $0.lastPathComponent.precomposedStringWithCanonicalMapping.hasPrefix(safetyPrefix) }
    }

    /// Места должно хватить с запасом
    nonisolated static func hasRoom(for bytes: Int64) -> Bool {
        let free = (try? URL.documentsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? Int64.max
        return free > bytes * 12 / 10 + 5_000_000
    }

    /// Страховочная копия текущих данных: собирается из базы на главном потоке, кодируется и пишется в фоне.
    /// Не записалась или записалась не целиком — ошибка, и восстановление не начинается: иначе данные заменились бы без страховки
    private static func writeSafetyCopy(context: ModelContext) async throws {
        let safety = make(context: context, includeMedia: true)
        let url = URL.documentsDirectory.appending(path: safetyName())
        try await Task.detached(priority: .userInitiated) {
            let data: Data
            do { data = try encode(safety) } catch { throw BackupError.safetyCopyFailed(String(localized: "не удалось подготовить")) }
            guard hasRoom(for: Int64(data.count)) else { throw BackupError.safetyCopyFailed(String(localized: "на iPhone мало места")) }
            do { try data.write(to: url, options: .atomic) } catch { throw BackupError.safetyCopyFailed(String(localized: "запись не удалась")) }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? -1
            guard size == data.count else { throw BackupError.safetyCopyFailed(String(localized: "файл записался не целиком")) }
        }.value
    }

    /// Перед заменой текущие данные сохраняются в «Документы» приложения — на случай, если копия окажется не той
    static func restore(_ backup: BackupFile, context: ModelContext) async throws {
        try await writeSafetyCopy(context: context)

        // 1. Убираем своё: свои слова, словари, свои темы, книги; у встроенных слов — сбрасываем прогресс
        for word in context.fetchAllWords() {
            if word.isCustom {
                context.delete(word)
            } else {
                resetProgress(word)
            }
        }
        for list in (try? context.fetch(FetchDescriptor<WordList>())) ?? [] { context.delete(list) }
        for topic in ((try? context.fetch(FetchDescriptor<CommunityTopic>())) ?? []).filter(\.isMine) { context.delete(topic) }
        // Обсуждения встроенных тем тоже — копия вернёт их, а не добавит вторыми
        if backup.topicComments != nil {
            for comment in (try? context.fetch(FetchDescriptor<TopicComment>())) ?? [] { context.delete(comment) }
        }
        if backup.includesMedia {
            let restored = Set(backup.books.map(\.id))
            for book in (try? context.fetch(FetchDescriptor<Book>())) ?? [] {
                // Шрифт книги, которой нет в копии, больше не нужен; у той, что вернётся, — заменится из копии
                if !restored.contains(book.id) {
                    BookFontStore.delete(book: book.id)
                    BookFigureStore.delete(book: book.id)
                    AssistantCenter.shared.forget(book: book.id)
                }
                context.delete(book)
            }
        }

        // 2. Темы-папки: недостающие создаём
        var categories = Dictionary(((try? context.fetch(FetchDescriptor<Category>())) ?? []).map { ($0.name, $0) },
                                    uniquingKeysWith: { first, _ in first })
        for name in backup.categories where categories[name] == nil {
            let category = Category(name: name)
            context.insert(category)
            categories[name] = category
        }

        // 3. Слова: встроенным — прогресс, свои — заново
        var byKey: [String: Word] = [:]
        for word in context.fetchAllWords() where !word.isCustom { byKey[AppGroup.key(of: word)] = word }
        for record in backup.words {
            let word: Word
            if !record.isCustom, let existing = byKey[record.key] {
                word = existing
            } else {
                word = Word(english: record.english, russian: record.russian, transcription: record.transcription,
                            example: record.example, cefrLevel: record.cefrLevel, partOfSpeech: record.partOfSpeech,
                            tags: record.tags, isCustom: true)
                context.insert(word)
                byKey[record.key] = word
            }
            if let name = record.categoryName { word.category = categories[name] }
            word.isMistake = record.isMistake
            word.isImageHidden = record.isImageHidden
            word.state = FSRSState(rawValue: record.state) ?? .new
            word.difficulty = record.difficulty
            word.stability = record.stability
            word.dueDate = record.dueDate
            word.reps = record.reps
            word.lapses = record.lapses
            word.lastReview = record.lastReview
            if let example = record.bookExample {
                word.bookExample = example
                word.bookExampleSource = record.bookExampleSource ?? ""
            }
        }

        // 4. Словари — с теми же id: на них ссылается выбор словарей для изучения
        for record in backup.lists {
            let list = WordList(name: record.name)
            list.id = record.id
            list.createdAt = record.createdAt
            list.frequencies = record.frequencies
            if let photos = record.photos { list.photos = photos }
            context.insert(list)
            for key in record.wordKeys {
                if let word = byKey[key], !word.lists.contains(where: { $0.id == list.id }) { word.lists.append(list) }
            }
        }

        // 5. Профиль
        if let record = backup.profile {
            apply(record, to: UserProfile.ensureSingle(in: context))
        }


        // 6. Свои темы «Сообщества» и их записи
        for record in backup.topics {
            let topic = CommunityTopic(section: record.section, title: record.title, blocks: [], words: record.words)
            topic.id = record.id
            topic.text = record.text
            topic.createdAt = record.createdAt
            topic.blocksData = record.blocksData
            topic.savedAt = record.savedAt
            topic.isMine = true
            context.insert(topic)
            for clipRecord in record.clips {
                let clip = TopicAudioClip(id: clipRecord.id, data: clipRecord.data, fileExtension: clipRecord.fileExtension)
                context.insert(clip)
                clip.topic = topic
            }
        }

        // Оценки и реакции — и своим, и встроенным темам
        if let ratings = backup.topicRatings {
            for topic in (try? context.fetch(FetchDescriptor<CommunityTopic>())) ?? [] {
                guard let record = ratings[topic.id] else { continue }
                topic.rating = record.rating
                topic.reactions = record.reactions
            }
        }

        // Обсуждения — к темам по id
        if let records = backup.topicComments {
            let byID = Dictionary(((try? context.fetch(FetchDescriptor<CommunityTopic>())) ?? []).map { ($0.id, $0) },
                                  uniquingKeysWith: { first, _ in first })
            for record in records {
                guard let topic = byID[record.topicID] else { continue }
                let comment = TopicComment(text: record.text, authorName: record.authorName, parentID: record.parentID)
                comment.id = record.id
                comment.createdAt = record.createdAt
                comment.editedAt = record.editedAt
                comment.isMine = record.isMine
                comment.isLikedByMe = record.isLikedByMe
                context.insert(comment)
                comment.topic = topic
            }
        }

        // 7. Книги — с местом чтения
        for record in backup.books {
            let chapters = (try? JSONDecoder().decode([BookChapter].self, from: record.chaptersData)) ?? []
            let book = Book(ParsedBook(title: record.title, author: record.author, cover: record.cover, chapters: chapters),
                            gutenbergID: record.gutenbergID)
            book.id = record.id
            book.addedAt = record.addedAt
            book.lastOpenedAt = record.lastOpenedAt
            book.position = record.position
            book.furthest = record.furthest ?? record.position
            book.translationData = record.translationData
            book.alignmentData = record.alignmentData
            book.bookmarksData = record.bookmarksData
            book.notesData = record.notesData
            book.format = record.format ?? ""
            book.inkData = record.inkData
            book.hasInk = record.inkData != nil
            book.groupName = record.groupName ?? ""
            book.tags = record.tags ?? []
            if let metadata = record.metadata { book.metadata = metadata.cleaned }
            book.language = record.language ?? ""
            book.lockedFields = record.lockedFields ?? []
            book.isTextPending = record.isTextPending ?? false
            context.insert(book)
            if let family = record.fontFamily {
                let files = (record.fontFiles ?? []).map { BookFont.File(name: $0.name, data: $0.data) }
                BookFontStore.save(BookFont(family: family, files: files), book: record.id)
            }
            // Картинок в копии нет (старая копия) — прежние картинки книги остаются: абзацы-картинки в главах те же
            if let figures = record.figureFiles {
                BookFigureStore.restore(figures.map { ($0.name, $0.data) }, book: record.id)
            }
        }

        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }

        // 8. Настройки и статистика — после того как данные сохранены
        if let log = backup.readingLog { ReadingTime.shared.replace(with: log) }
        let look = lookValues
        // Какой рисунок выбран для аватарки: в копии его может не быть (там фото или буква), а прежний относился к прежней аватарке
        UserDefaults.standard.removeObject(forKey: ProfileAvatarArt.storageKey)
        apply(backup.settings, to: .standard)
        apply(backup.sharedSettings, to: AppGroup.defaults)
        BookSpeed.mergeOldSettings()
        NeuralVoice.shared.reloadChoices()
        SketchChrome.apply(AppDesign.isSketch)
        // Вид сменился — приложение перестроится; после этого снова открыть «Резервную копию», откуда восстанавливали
        if AppScope.isReaderApp, lookValues != look {
            SettingsReturn.isPending = true
            SettingsReturn.opensBackup = true
        }

        // 9. Свои шрифты — как в копии (в старых копиях их нет — свои шрифты не трогаем); шрифты книг читалка подхватит заново
        if let fonts = backup.userFonts {
            UserFontStore.replaceAll(with: fonts.map { ($0.name, $0.data) })
        }
        BookFontLoader.forgetAll()
    }

    private static func apply(_ record: BackupFile.ProfileRecord, to profile: UserProfile) {
        profile.name = record.name
        profile.avatarData = record.avatar
        profile.flashcardsEnRuCorrect = record.flashcardsEnRuCorrect
        profile.flashcardsEnRuTotal = record.flashcardsEnRuTotal
        profile.flashcardsRuEnCorrect = record.flashcardsRuEnCorrect
        profile.flashcardsRuEnTotal = record.flashcardsRuEnTotal
        profile.quizEnRuCorrect = record.quizEnRuCorrect
        profile.quizEnRuTotal = record.quizEnRuTotal
        profile.quizRuEnCorrect = record.quizRuEnCorrect
        profile.quizRuEnTotal = record.quizRuEnTotal
        profile.tetrisHighScore = record.tetrisHighScore
    }

    private static func resetProgress(_ word: Word) {
        word.isMistake = false
        word.state = .new
        word.difficulty = 0
        word.stability = 0
        word.dueDate = Date()
        word.reps = 0
        word.lapses = 0
        word.lastReview = nil
        word.lists = []
    }

    private static func apply(_ data: Data, to defaults: UserDefaults) {
        guard let values = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { return }
        for (key, value) in values { defaults.set(value, forKey: key) }
    }
}
