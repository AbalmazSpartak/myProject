import CoreSpotlight
import SwiftData
import UIKit
import UniformTypeIdentifiers

/// Поиск iPhone (Spotlight): книги библиотеки и свои слова — те, что в ваших словарях, и добавленные вами
/// (не вся база в 16 тысяч слов). Номер записи — ссылка lexistream://, по нажатию её открывает ContentView.
/// Обновляется при запуске и при уходе в фон; не изменилось — ничего не делаем
@MainActor
enum SpotlightIndex {
    private static let signatureKey = "spotlight_signature"
    private static let idsKey = "spotlight_ids"

    nonisolated private struct Entry: Sendable {
        let id: String
        let domain: String
        let title: String
        let detail: String
        let keywords: [String]
        let cover: Data?

        func withCover(_ data: Data?) -> Entry {
            Entry(id: id, domain: domain, title: title, detail: detail, keywords: keywords, cover: data)
        }
    }

    static func refresh(in context: ModelContext) {
        let books = (try? context.fetch(FetchDescriptor<Book>())) ?? []
        let bookEntries = books.map(entry)
        // В Stream словаря нет — в поиске iPhone только книги (AppScope)
        let entries = bookEntries + (AppScope.hasWordLists ? words(in: context) : [])
        // Подпись — всё, что видно в поиске, кроме обложек (их читать с диска долго, меняют их редко)
        let stamp = String(stableHash(entries.map { "\($0.id)|\($0.title)|\($0.detail)" }.joined(separator: "\n")))
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: signatureKey) != stamp else { return }
        let old = Set(defaults.stringArray(forKey: idsKey) ?? [])
        let removed = Array(old.subtracting(entries.map(\.id)))
        // Обложки — только когда список и правда обновляется
        let covers = Dictionary(books.map { (AppRoute.read($0.id).absoluteString, $0.coverData) }, uniquingKeysWith: { first, _ in first })
        let full = entries.map { $0.withCover(covers[$0.id] ?? nil) }
        Task.detached(priority: .utility) {
            let items = full.map(Self.item)
            let index = CSSearchableIndex.default()
            do {
                if !removed.isEmpty { try await index.deleteSearchableItems(withIdentifiers: removed) }
                try await index.indexSearchableItems(items)
            } catch {
                return
            }
            let ids = full.map(\.id)
            await MainActor.run {
                UserDefaults.standard.set(stamp, forKey: signatureKey)
                UserDefaults.standard.set(ids, forKey: idsKey)
            }
        }
    }

    private static func entry(_ book: Book) -> Entry {
        Entry(id: AppRoute.read(book.id).absoluteString, domain: "books", title: book.title,
              detail: book.author.isEmpty ? String(localized: "Книга") : String(localized: "Книга · \(book.author)"),
              keywords: [book.title, book.author].filter { !$0.isEmpty }, cover: nil)
    }

    private static func words(in context: ModelContext) -> [Entry] {
        let lists = (try? context.fetch(FetchDescriptor<WordList>())) ?? []
        let custom = (try? context.fetch(FetchDescriptor<Word>(predicate: #Predicate { $0.isCustom }))) ?? []
        var seen = Set<String>()
        var result: [Entry] = []
        for word in lists.flatMap(\.words) + custom {
            let id = AppRoute.word(english: word.english, partOfSpeech: word.partOfSpeech).absoluteString
            guard seen.insert(id).inserted else { continue }
            let source = word.bookExampleSource.isEmpty ? "" : String(localized: " · из книги «\(word.bookExampleSource)»")
            result.append(Entry(id: id, domain: "words", title: word.english, detail: word.russian + source,
                                keywords: [word.english, word.russian], cover: nil))
        }
        return result
    }

    nonisolated private static func item(_ entry: Entry) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .content)
        attributes.title = entry.title
        attributes.displayName = entry.title
        attributes.contentDescription = entry.detail
        attributes.keywords = entry.keywords
        if let cover = entry.cover { attributes.thumbnailData = thumbnail(cover) }
        return CSSearchableItem(uniqueIdentifier: entry.id, domainIdentifier: entry.domain, attributeSet: attributes)
    }

    /// Обложка в поиске — маленькая: целиком она весит мегабайты
    nonisolated private static func thumbnail(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let scale = min(1, 180 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.7) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// Хеш строки, одинаковый между запусками (hashValue меняется при каждом запуске)
    private static func stableHash(_ text: String) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return hash
    }
}
