import Foundation
import Observation
import SwiftData
import UIKit

/// Помощник приложения: какой сервис подключён и разговоры о книгах. Разговор живёт здесь, а не на экране:
/// ушли на другую вкладку — ответ дописывается
@Observable
final class AssistantCenter {
    static let shared = AssistantCenter()

    /// Подключённые сервисы. Связка ключей об изменениях не сообщает — обновляем сами
    private(set) var connected: Set<AssistantService> = []
    /// Кто отвечает; nil — никто не подключён
    private(set) var service: AssistantService?
    private(set) var model: AssistantModel?

    @ObservationIgnored private var talks: [UUID: AssistantTalk] = [:]
    /// Разобранный текст последней книги: он нужен на каждый вопрос, а разбор толстой книги — доли секунды
    @ObservationIgnored private var text: (book: UUID, bytes: Int, outline: BookOutline)?

    private init() { refresh() }

    // MARK: - Подключение

    func refresh() {
        connected = Set(AssistantService.allCases.filter(AssistantSettings.isConnected))
        let chosen = AssistantSettings.service
        service = connected.contains(chosen) ? chosen : AssistantService.allCases.first(where: connected.contains)
        if let service, service != chosen { AssistantSettings.service = service }
        model = service.flatMap(AssistantSettings.model)
    }

    /// Ключ проверен, читатель согласился отправлять отрывки
    func connect(_ service: AssistantService, key: String) -> Bool {
        guard AssistantKeys.set(key, for: service) else { return false }
        AssistantSettings.agree(to: service, true)
        AssistantSettings.service = service
        refresh()
        return true
    }

    func disconnect(_ service: AssistantService) {
        AssistantKeys.set(nil, for: service)
        AssistantSettings.agree(to: service, false)
        refresh()
    }

    func use(_ service: AssistantService) {
        AssistantSettings.service = service
        refresh()
    }

    func use(_ model: String, of service: AssistantService) {
        UserDefaults.standard.set(model, forKey: AssistantSettings.modelKey(service))
        refresh()
    }

    /// «DeepSeek, Flash» для строки настроек
    var summary: String {
        guard let service, let model else { return String(localized: "не подключён") }
        return service == .other ? model.title : "\(service.title), \(model.title)"
    }

    // MARK: - Разговоры

    private static var folder: URL { URL.applicationSupportDirectory.appending(path: "Assistant") }

    func talk(about book: UUID) -> AssistantTalk {
        if let talk = talks[book] { return talk }
        let talk = AssistantTalk(file: Self.folder.appending(path: "\(book.uuidString).json"), transport: AssistantClient.send)
        talk.keepsAwake = Self.keepAwake
        talks[book] = talk
        return talk
    }

    /// Книгу удалили — разговор о ней тоже
    func forget(book: UUID) {
        talk(about: book).reset()
        talks[book] = nil
        if text?.book == book { text = nil }
    }

    /// Свернули приложение посреди ответа: iPhone даёт около полминуты, обычно этого хватает
    private static func keepAwake() -> () -> Void {
        let application = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        let release = {
            guard task != .invalid else { return }
            application.endBackgroundTask(task)
            task = .invalid
        }
        task = application.beginBackgroundTask(withName: "assistant") { release() }
        return release
    }

    // MARK: - Книга для вопроса

    func outline(of book: Book) async -> BookOutline {
        let id = book.id, data = book.chaptersData
        if let text, text.book == id, text.bytes == data.count { return text.outline }
        let outline = await BookOutline.load(data)
        text = (id, data.count, outline)
        return outline
    }

    /// Весь абзац — чтобы на миг подсветить его в книге; текст уже не под рукой — без подсветки
    func range(of paragraph: Int, in book: Book) -> NSRange {
        guard let text, text.book == book.id, let place = text.outline.place(at: paragraph) else { return NSRange(location: 0, length: 0) }
        let paragraphs = text.outline.chapters[place.chapter].paragraphs, index = paragraph - text.outline.starts[place.chapter]
        guard paragraphs.indices.contains(index), !BookFigure.isFigure(paragraphs[index]) else { return NSRange(location: 0, length: 0) }
        return NSRange(location: 0, length: paragraphs[index].utf16.count)
    }

    /// Всё для ответа: собирается перед каждым вопросом, поэтому место чтения и настройки — нынешние
    func setup(for book: Book, talk: AssistantTalk) async throws -> AssistantTalk.Setup {
        guard let connection = AssistantSettings.connection else { throw AssistantError.badKey }
        let outline = await outline(of: book)
        let chapters = outline.chapters
        var reached = book.position
        if !AssistantSettings.allowsSpoilers, let ahead = Self.ahead(of: book, in: outline) {
            reached = ahead.isSameChapter ? book.furthest
                : try await talk.hasRead(upTo: book.furthest, near: outline.placeTitle(book.position), far: outline.placeTitle(book.furthest)) ? book.furthest : book.position
        }
        let marks = book.notes.map { AssistantBook.Mark(paragraph: $0.paragraph, quote: $0.text, note: $0.note) }
            + book.bookmarks.map { AssistantBook.Mark(paragraph: $0.paragraph, note: $0.note) }
        let seen = AssistantBook(
            title: book.title, author: book.author, language: book.language.isEmpty ? outline.language : book.language,
            sections: chapters.indices.map { .init(title: outline.numbering.listTitle(for: $0, title: chapters[$0].title), paragraphs: chapters[$0].paragraphs) },
            position: book.position, reached: reached, allowsSpoilers: AssistantSettings.allowsSpoilers,
            marks: marks.sorted { $0.paragraph < $1.paragraph }, portion: connection.service == .other ? 6000 : 16_000,
            names: { BookNames.find(in: chapters).map { ($0.name, $0.positions) } })
        return AssistantTalk.Setup(connection: connection, book: seen, placeTitle: { outline.placeTitle($0) }, language: Self.language,
                                   asksCost: AssistantSettings.asksCost)
    }

    /// Книгу открывали дальше, чем читают сейчас. В той же главе — пролистали назад, прочитано до дальнего места.
    /// В другой — неизвестно: перечитывают или только заглядывали вперёд
    private static func ahead(of book: Book, in outline: BookOutline) -> (isSameChapter: Bool, furthest: Int)? {
        guard book.furthest > book.position else { return nil }
        return (outline.place(at: book.position)?.chapter == outline.place(at: book.furthest)?.chapter, book.furthest)
    }

    /// Докуда помощник знает книгу — для строки над разговором
    func reached(_ book: Book, in outline: BookOutline, talk: AssistantTalk) -> Int {
        guard let ahead = Self.ahead(of: book, in: outline) else { return book.position }
        return ahead.isSameChapter || talk.knownAnswer(upTo: ahead.furthest) == true ? ahead.furthest : book.position
    }

    /// Язык ответов по-английски — «Russian»: на языке телефона, как и перевод выделенного
    private static var language: String {
        Locale(identifier: "en").localizedString(forLanguageCode: TranslationTarget.code) ?? "English"
    }

    /// «Добавить» на карточке помощника
    func add(_ proposal: AssistantProposal, to book: Book, talk: AssistantTalk) {
        switch proposal.kind {
        case .note:
            let defaults = UserDefaults.standard
            let color = defaults.string(forKey: NoteColor.lastKey).flatMap(NoteColor.init) ?? .yellow
            let style = defaults.string(forKey: NoteStyle.lastKey).flatMap(NoteStyle.init) ?? .fill
            book.notes += [BookNote(paragraph: proposal.paragraph, text: proposal.quote, note: proposal.text,
                                    location: proposal.location, length: proposal.length, color: color.rawValue, style: style.stored)]
        case .bookmark:
            book.bookmarks += [BookBookmark(paragraph: proposal.paragraph, note: proposal.text)]
        }
        book.modelContext?.saveReporting()
        talk.settle(proposal, as: .added)
    }
}

extension BookOutline {
    /// Сколько прочитано — по абзацам, как `Book.progress`: в библиотеке и в чате должно быть одно число
    nonisolated func percent(at paragraph: Int) -> Int {
        Int((min(1, Double(paragraph) / Double(max(paragraphCount, 1))) * 100).rounded())
    }

    /// «Глава 4, начало»; у раздела без номера — его название, у книги одним куском — проценты
    nonisolated func placeTitle(_ paragraph: Int) -> String {
        guard let place = place(at: paragraph) else { return "" }
        guard chapters.count > 1 else {
            return String(localized: "\(percent(at: paragraph))% книги")
        }
        let name = numbering.numbers[place.chapter].map { String(localized: "Глава \($0)") } ?? name(of: place.chapter)
        let short = name.count > 28 ? name.prefix(26).trimmingCharacters(in: .whitespaces) + "…" : name
        return switch place.fraction {
        case ..<0.2: String(localized: "\(short), начало")
        case ..<0.8: String(localized: "\(short), середина")
        default: String(localized: "\(short), конец")
        }
    }
}
