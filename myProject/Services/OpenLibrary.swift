import Foundation

/// Сведения о книге из Open Library (openlibrary.org, проект Internet Archive): бесплатно, без ключа и регистрации.
/// На сайт уходят только название и автор книги (или ISBN) — по кнопке поиска в окне «Изменить книгу»
nonisolated enum OpenLibrary {
    /// Сайт ответил ошибкой сервера (5xx): у них сбой, интернет у человека в порядке
    struct ServerDown: Error {}
    /// Слишком много запросов (429): Open Library пускает 1–3 запроса в секунду с одного адреса
    struct TooManyRequests: Error {}

    /// Найденное произведение — строка в списке «Найдено в Open Library»
    struct Candidate: Identifiable, Hashable, Sendable {
        /// Произведение: «/works/OL138052W»
        let id: String
        let title: String
        let subtitle: String
        let author: String
        let year: String
        let publisher: String
        let coverID: Int?
        /// Издание с обложкой («OL31754751M») — у него издатель, дата и ISBN
        let editionKey: String?
        /// Искали по ISBN — тогда издание именно это
        let isbn: String?

        var thumbnailURL: URL? { coverID.flatMap { URL(string: "https://covers.openlibrary.org/b/id/\($0)-M.jpg?default=false") } }
    }

    /// Что нашлось о книге: значения для полей окна «Изменить книгу» (пустые поля не трогают)
    struct Result: Sendable {
        var title = ""
        var subtitle = ""
        var author = ""
        var metadata = BookMetadata()
        var cover: Data?
    }

    private static let site = "https://openlibrary.org"
    /// Open Library просит называть приложение в User-Agent
    private static let userAgent = "\(AppBrand.name)/1.0 (iOS)"

    // MARK: - Поиск

    /// По ISBN, если он похож на настоящий; иначе по названию и автору, а не нашлось — по названию с автором одной строкой
    static func search(title: String, author: String, isbn: String) async throws -> [Candidate] {
        if let isbn = BookMetadata.isbn(from: isbn) {
            let found = try await search(["isbn": isbn], isbn: isbn)
            if !found.isEmpty { return found }
        }
        let title = searchTitle(title), author = BookMetadata.line(author)
        guard !title.isEmpty else { return [] }
        var query = ["title": title]
        if !author.isEmpty { query["author"] = author }
        let found = try await search(query, isbn: nil)
        guard found.isEmpty else { return found }
        return try await search(["q": [title, author].filter { !$0.isEmpty }.joined(separator: " ")], isbn: nil)
    }

    /// Название для поиска: без «(издание 2)», номера тома в скобках и подзаголовка после двоеточия
    static func searchTitle(_ title: String) -> String {
        let cut = title.replacingOccurrences(of: "\\s*[\\(\\[][^\\)\\]]*[\\)\\]]\\s*$", with: "", options: .regularExpression)
        let main = cut.components(separatedBy: ": ").first ?? cut
        return BookMetadata.line(main.isEmpty ? title : main)
    }

    private static func search(_ query: [String: String], isbn: String?) async throws -> [Candidate] {
        var components = URLComponents(string: "\(site)/search.json")
        components?.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } + [
            URLQueryItem(name: "fields", value: "key,title,subtitle,author_name,first_publish_year,publisher,cover_i,cover_edition_key"),
            URLQueryItem(name: "limit", value: "15"),
        ]
        guard let url = components?.url else { return [] }
        return candidates(from: try await fetch(url), isbn: isbn)
    }

    /// Ответ search.json → список
    static func candidates(from data: Data, isbn: String?) -> [Candidate] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let docs = json["docs"] as? [[String: Any]] else { return [] }
        return docs.compactMap { doc in
            guard let key = doc["key"] as? String, let title = doc["title"] as? String else { return nil }
            let authors = (doc["author_name"] as? [String]) ?? []
            return Candidate(id: key, title: BookMetadata.line(title), subtitle: BookMetadata.line(doc["subtitle"] as? String ?? ""),
                             author: authors.prefix(2).joined(separator: ", "),
                             year: (doc["first_publish_year"] as? Int).map(String.init) ?? "",
                             publisher: (doc["publisher"] as? [String])?.first ?? "",
                             coverID: doc["cover_i"] as? Int, editionKey: doc["cover_edition_key"] as? String, isbn: isbn)
        }
    }

    // MARK: - Подробности

    /// Описание и темы — у произведения; издатель, дата, ISBN — у издания; обложка — большая картинка
    static func details(_ candidate: Candidate) async throws -> Result {
        async let workData = fetch(URL(string: site + candidate.id + ".json"))
        // Издания может не быть (или ISBN неизвестен сайту) — тогда только произведение
        async let editionData = optionalFetch(editionURL(candidate))
        let workBytes = try await workData
        let work = (try? JSONSerialization.jsonObject(with: workBytes)) as? [String: Any] ?? [:]
        let edition = await editionData.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
        var result = result(candidate: candidate, work: work, edition: edition)
        let coverID = candidate.coverID ?? (edition["covers"] as? [Int])?.first { $0 > 0 }
        if let coverID, let url = URL(string: "https://covers.openlibrary.org/b/id/\(coverID)-L.jpg?default=false") {
            result.cover = try? await fetch(url)
        }
        return result
    }

    private static func editionURL(_ candidate: Candidate) -> URL? {
        if let isbn = candidate.isbn { return URL(string: "\(site)/isbn/\(isbn).json") }
        return candidate.editionKey.flatMap { URL(string: "\(site)/books/\($0).json") }
    }

    /// Поля из ответов works/<id>.json и books/<id>.json
    static func result(candidate: Candidate, work: [String: Any], edition: [String: Any]) -> Result {
        var result = Result()
        result.title = candidate.title
        result.subtitle = BookMetadata.line(edition["subtitle"] as? String ?? candidate.subtitle)
        result.author = candidate.author
        var metadata = BookMetadata()
        metadata.publisher = (edition["publishers"] as? [String])?.first ?? candidate.publisher
        metadata.published = edition["publish_date"] as? String ?? candidate.year
        metadata.isbn = ((edition["isbn_13"] as? [String]) ?? []).first ?? ((edition["isbn_10"] as? [String]) ?? []).first ?? candidate.isbn ?? ""
        let description = (work["description"] as? String) ?? ((work["description"] as? [String: Any])?["value"] as? String)
            ?? (edition["description"] as? String) ?? ((edition["description"] as? [String: Any])?["value"] as? String) ?? ""
        metadata.summary = cleanDescription(description)
        metadata.subjects = subjects((work["subjects"] as? [String]) ?? [])
        result.metadata = metadata.cleaned
        return result
    }

    /// Описание без сносок и ссылок Markdown: «([source][1])», «[1]: https://…», «----------» с припиской ниже
    static func cleanDescription(_ text: String) -> String {
        var value = text.replacingOccurrences(of: "\r\n", with: "\n")
        if let range = value.range(of: "\n\\s*-{3,}", options: .regularExpression) { value = String(value[..<range.lowerBound]) }
        value = value
            .replacingOccurrences(of: "\\s*\\(\\[[^\\]]*\\]\\[\\d+\\]\\)", with: "", options: .regularExpression)
            .replacingOccurrences(of: "(?m)^\\s*\\[\\d+\\]:\\s*\\S+.*$", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^\\)]+\\)", with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "\\[([^\\]]+)\\]\\[\\d+\\]", with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "\\*\\*|__", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        return BookMetadata.summary(fromHTML: value.trimmingCharacters(in: .whitespacesAndNewlines))
            .replacingOccurrences(of: "[ \\t]+\n", with: "\n", options: .regularExpression)
    }

    /// Темы для человека: без служебных («Accessible book», «nyt:…»), без длинных каталожных рубрик; не больше восьми
    static func subjects(_ list: [String]) -> [String] {
        let service = ["accessible book", "protected daisy", "in library", "lending library", "large type books",
                       "open library staff picks", "overdrive", "internet archive wishlist", "reading level"]
        let picked = list.filter { subject in
            let lower = subject.lowercased()
            return subject.count <= 40 && !subject.contains(":") && !subject.contains("(")
                && !service.contains { lower.hasPrefix($0) }
        }.map { subject -> String in
            // «JUVENILE FICTION» → «Juvenile fiction»
            guard subject == subject.uppercased(), subject.contains(where: \.isLetter) else { return subject }
            let lower = subject.lowercased()
            return lower.prefix(1).uppercased() + lower.dropFirst()
        }
        return Array(BookMetadata.subjects(picked).prefix(8))
    }

    // MARK: - Сеть

    private static func fetch(_ url: URL?) async throws -> Data {
        guard let url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode >= 500 { throw ServerDown() }
        if http.statusCode == 429 { throw TooManyRequests() }
        guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    private static func optionalFetch(_ url: URL?) async -> Data? {
        guard let url else { return nil }
        return try? await fetch(url)
    }

    /// Понятная причина для человека
    static func failureText(_ error: Error) -> String {
        if error is ServerDown {
            return String(localized: "Open Library сейчас не отвечает — сбой на их стороне. Попробуйте позже.")
        }
        if error is TooManyRequests {
            return String(localized: "Open Library просит подождать: слишком много запросов подряд. Попробуйте через минуту.")
        }
        return String(localized: "Нет связи с Open Library. Проверьте интернет и попробуйте ещё раз.")
    }
}
