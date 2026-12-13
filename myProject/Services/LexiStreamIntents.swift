import AppIntents
import SwiftData

// Команды Siri и приложения «Команды»: «Продолжи книгу», «Открой книгу», «Повтори слова».
// Сами они только открывают приложение и оставляют ссылку в AppRoute — дальше как при нажатии на виджет.
// Фразы на русском — в AppShortcuts.xcstrings (без русской строки Siri с русским языком их не узнаёт).
// Stream — только читалка (AppScope, метка сборки READER_APP): чтения вслух и повторения слов нет — остаются
// «Продолжи книгу» и «Открой книгу», обе просто открывают книгу. Список команд и подписи меняются при сборке, а не на лету

/// Книга библиотеки — для «Открой книгу» (Siri спросит, какую, и покажет список)
nonisolated struct BookEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Книга"
    static let defaultQuery = BookQuery()

    let id: UUID
    let title: String
    let author: String

    var displayRepresentation: DisplayRepresentation {
        author.isEmpty ? DisplayRepresentation(title: "\(title)") : DisplayRepresentation(title: "\(title)", subtitle: "\(author)")
    }
}

nonisolated struct BookQuery: EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [BookEntity] {
        await MainActor.run { LibraryLookup.books().filter { identifiers.contains($0.id) } }
    }

    /// Недавно открытые — первыми
    func suggestedEntities() async throws -> [BookEntity] {
        await MainActor.run { LibraryLookup.books() }
    }

    func entities(matching string: String) async throws -> [BookEntity] {
        await MainActor.run {
            LibraryLookup.books().filter {
                $0.title.localizedCaseInsensitiveContains(string) || $0.author.localizedCaseInsensitiveContains(string)
            }
        }
    }
}

/// Книги из той же базы, что у приложения (MyApp.sharedContainer)
@MainActor
enum LibraryLookup {
    static func books() -> [BookEntity] {
        guard let context = MyApp.sharedContainer?.mainContext else { return [] }
        let books = (try? context.fetch(FetchDescriptor<Book>())) ?? []
        return books
            .sorted { ($0.lastOpenedAt ?? $0.addedAt) > ($1.lastOpenedAt ?? $1.addedAt) }
            .map { BookEntity(id: $0.id, title: $0.title, author: $0.author) }
    }

    /// Последняя открытая книга — её продолжает «Продолжи книгу»
    static func lastBook() -> BookEntity? {
        guard let context = MyApp.sharedContainer?.mainContext else { return nil }
        var descriptor = FetchDescriptor<Book>(predicate: #Predicate { $0.lastOpenedAt != nil },
                                               sortBy: [SortDescriptor(\.lastOpenedAt, order: .reverse)])
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor).first).map { BookEntity(id: $0.id, title: $0.title, author: $0.author) }
    }
}

struct ContinueBookIntent: AppIntent {
    static let title: LocalizedStringResource = "Продолжить книгу"
    #if READER_APP
    static let description = IntentDescription("Открывает последнюю книгу на месте, где вы остановились.")
    #else
    static let description = IntentDescription("Открывает последнюю книгу и читает вслух с места, где вы остановились.")
    #endif
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let book = LibraryLookup.lastBook() else {
            return .result(dialog: "Вы ещё не открывали книг в \(AppBrand.name)")
        }
        AppRoute.shared.pending = AppScope.hasVoice ? AppRoute.listen(book.id) : AppRoute.read(book.id)
        return .result(dialog: "Продолжаю «\(book.title)»")
    }
}

struct OpenBookIntent: AppIntent {
    static let title: LocalizedStringResource = "Открыть книгу"
    static let description = IntentDescription("Открывает книгу из библиотеки на месте, где вы остановились.")
    static let openAppWhenRun = true

    @Parameter(title: "Книга", requestValueDialog: "Какую книгу открыть?")
    var book: BookEntity

    #if !READER_APP
    @Parameter(title: "Сразу читать вслух", default: false)
    var listens: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Открыть \(\.$book)") {
            \.$listens
        }
    }
    #else
    static var parameterSummary: some ParameterSummary {
        Summary("Открыть \(\.$book)")
    }
    #endif

    @MainActor
    func perform() async throws -> some IntentResult {
        #if READER_APP
        AppRoute.shared.pending = AppRoute.read(book.id)
        #else
        AppRoute.shared.pending = listens ? AppRoute.listen(book.id) : AppRoute.read(book.id)
        #endif
        return .result()
    }
}

struct ReviewWordsIntent: AppIntent {
    static let title: LocalizedStringResource = "Повторить слова"
    static let description = IntentDescription("Открывает повторение слов карточками.")
    static let openAppWhenRun = true
    #if READER_APP
    /// В Stream тренировок нет — в «Командах» этого действия не видно
    static let isDiscoverable = false
    #endif

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRoute.shared.pending = AppRoute.review
        return .result()
    }
}

/// Готовые команды: появляются в Siri, Spotlight и приложении «Команды» сами, без настройки
struct LexiStreamShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        #if READER_APP
        AppShortcut(intent: ContinueBookIntent(),
                    phrases: ["Продолжи книгу в \(.applicationName)",
                              "Продолжить чтение в \(.applicationName)"],
                    shortTitle: "Продолжить книгу",
                    systemImageName: "book")
        #else
        AppShortcut(intent: ContinueBookIntent(),
                    phrases: ["Продолжи книгу в \(.applicationName)",
                              "Читай вслух в \(.applicationName)",
                              "Продолжить чтение в \(.applicationName)"],
                    shortTitle: "Продолжить книгу",
                    systemImageName: "headphones")
        #endif
        AppShortcut(intent: OpenBookIntent(),
                    phrases: ["Открой книгу в \(.applicationName)",
                              "Открой \(\.$book) в \(.applicationName)"],
                    shortTitle: "Открыть книгу",
                    systemImageName: "book")
        #if !READER_APP
        AppShortcut(intent: ReviewWordsIntent(),
                    phrases: ["Повтори слова в \(.applicationName)",
                              "Повторить слова в \(.applicationName)"],
                    shortTitle: "Повторить слова",
                    systemImageName: "rectangle.stack")
        #endif
    }
}
