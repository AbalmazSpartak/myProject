import Foundation
import Security

/// Каталоги OPDS — открытый формат онлайн-библиотек (Project Gutenberg, домашняя библиотека Calibre и др.).
/// Лента Atom: разделы (ссылки на другие ленты) и книги (ссылки на файлы EPUB, FB2, MOBI…), поиск — по шаблону OpenSearch.
/// Поддерживается OPDS 1.x (XML); новый OPDS 2 (JSON) — нет
nonisolated enum OPDS {
    struct Link: Sendable, Hashable {
        let href: URL
        let rel: String
        let type: String
        let title: String
    }

    struct Entry: Identifiable, Sendable, Hashable {
        let id: String
        let title: String
        let author: String
        let summary: String
        /// Файлы книги, которые открывает приложение, — лучший формат первым
        let acquisitions: [Link]
        /// Раздел: ссылка на следующую ленту
        let navigation: URL?
        let thumbnail: URL?

        var isPublication: Bool { !acquisitions.isEmpty }
    }

    struct Feed: Sendable {
        var title: String
        var entries: [Entry]
        var next: URL?
        /// Описание поиска OpenSearch (его ещё надо скачать) или готовый шаблон с {searchTerms}
        var searchDescription: URL?
        var searchTemplate: String?
    }

    enum Failure: Error {
        case needsLogin, http(Int), notCatalog, opds2, unsupportedFile
    }

    static let atom = "http://www.w3.org/2005/Atom"

    // MARK: - Разбор ленты

    static func parse(_ data: Data, base: URL) -> Feed? {
        let reader = FeedReader(base: base)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = reader
        guard parser.parse() || reader.sawFeed, reader.sawFeed else { return nil }
        var feed = Feed(title: reader.feedTitle, entries: reader.entries)
        for link in reader.feedLinks {
            switch link.rel {
            case "next": feed.next = feed.next ?? link.href
            case "search":
                if link.type.contains("opensearchdescription") {
                    feed.searchDescription = feed.searchDescription ?? link.href
                } else if link.href.absoluteString.removingPercentEncoding?.contains("{searchTerms}") == true {
                    feed.searchTemplate = feed.searchTemplate ?? link.href.absoluteString.removingPercentEncoding
                }
            default: break
            }
        }
        return feed
    }

    /// Шаблон поиска из описания OpenSearch: <Url type="application/atom+xml" template="…{searchTerms}…">
    static func searchTemplate(fromDescription data: Data) -> String? {
        let text = String(decoding: data, as: UTF8.self)
        let urls = EPUBDocument.allMatches("<Url\\b[^>]*>", in: text)
        let atom = urls.first { EPUBDocument.attribute("type", in: $0)?.contains("atom") == true } ?? urls.first
        return atom.flatMap { EPUBDocument.attribute("template", in: $0) }.map(HTMLText.decoded)
    }

    /// Адрес поиска: {searchTerms} — запрос, необязательные {…?} — убираются, {startPage}/{startIndex} — с первой страницы
    static func searchURL(template: String, query: String, relativeTo base: URL? = nil) -> URL? {
        let terms = query.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? query
        let filled = template
            .replacingOccurrences(of: "{searchTerms}", with: terms)
            .replacingOccurrences(of: "\\{(?:[\\w:]+)\\?\\}", with: "", options: .regularExpression)
            .replacingOccurrences(of: "{startPage}", with: "1")
            .replacingOccurrences(of: "{startIndex}", with: "1")
            .replacingOccurrences(of: "{count}", with: "25")
        return URL(string: filled, relativeTo: base)?.absoluteURL
    }

    /// Страница сайта вместо ленты: ищем в ней ссылку на каталог (<link rel="alternate" type="…opds-catalog…">)
    static func catalogLink(inHTML data: Data, base: URL) -> URL? {
        let html = String(decoding: data.prefix(200_000), as: UTF8.self)
        return EPUBDocument.allMatches("<link\\b[^>]*>", in: html)
            .first { ($0.range(of: "opds-catalog", options: .caseInsensitive) != nil) || ($0.contains("application/atom+xml") && $0.contains("alternate")) }
            .flatMap { EPUBDocument.attribute("href", in: $0) }
            .flatMap { URL(string: HTMLText.decoded($0), relativeTo: base)?.absoluteURL }
    }

    // MARK: - Форматы файлов

    /// Расширение файла по типу MIME из каталога или ответа сервера; nil — приложение такой файл не открывает
    static func fileExtension(forType type: String?) -> String? {
        guard let type = type?.lowercased().split(separator: ";").first?.trimmingCharacters(in: .whitespaces), !type.isEmpty else { return nil }
        switch type {
        case "application/epub+zip": return "epub"
        case "application/x-fictionbook+xml", "application/x-fictionbook", "application/fb2", "text/fb2+xml", "application/fb2+xml": return "fb2"
        case "application/fb2+zip", "application/x-zip-compressed-fb2", "application/zip", "application/x-zip-compressed": return "zip"
        case "application/x-mobipocket-ebook", "application/vnd.amazon.ebook": return "mobi"
        case "application/x-mobi8-ebook", "application/vnd.amazon.mobi8-ebook", "application/x-azw3": return "azw3"
        case "application/pdf": return "pdf"
        case "text/plain": return "txt"
        case "text/html", "application/xhtml+xml": return "html"
        case "text/markdown", "text/x-markdown": return "md"
        case "application/vnd.comicbook+zip", "application/x-cbz": return "cbz"
        default: return nil
        }
    }

    static let preferredExtensions = ["epub", "fb2", "zip", "azw3", "mobi", "pdf", "txt", "md", "html", "cbz"]

    static func formatName(_ fileExtension: String) -> String {
        switch fileExtension {
        case "zip": "FB2.ZIP"
        case "md": "Markdown"
        default: fileExtension.uppercased()
        }
    }

    // MARK: - Сеть

    static func request(_ url: URL, catalog: OPDSCatalog?) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 30)
        if let catalog, let header = OPDSCatalogStore.authorization(for: catalog) {
            request.setValue(header, forHTTPHeaderField: "Authorization")
        }
        return request
    }

    /// Лента по адресу; страница сайта со ссылкой на каталог — переходим по ней
    static func feed(_ url: URL, catalog: OPDSCatalog?) async throws -> Feed {
        let (data, response) = try await URLSession.shared.data(for: request(url, catalog: catalog))
        try check(response)
        let finalURL = response.url ?? url
        if let feed = parse(data, base: finalURL) { return feed }
        let type = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if type.contains("json") { throw Failure.opds2 }
        if let link = catalogLink(inHTML: data, base: finalURL), link != url {
            let (data, response) = try await URLSession.shared.data(for: request(link, catalog: catalog))
            try check(response)
            if let feed = parse(data, base: response.url ?? link) { return feed }
        }
        throw Failure.notCatalog
    }

    static func searchTemplate(_ description: URL, catalog: OPDSCatalog?) async -> String? {
        guard let (data, response) = try? await URLSession.shared.data(for: request(description, catalog: catalog)),
              (try? check(response)) != nil else { return nil }
        return searchTemplate(fromDescription: data)
    }

    /// Файл книги — во временную папку с понятным именем (из него запасное название книги)
    static func download(_ link: Link, title: String, catalog: OPDSCatalog?) async throws -> URL {
        let (temporary, response) = try await URLSession.shared.download(for: request(link.href, catalog: catalog))
        try check(response)
        let suggested = response.suggestedFilename.map { ($0 as NSString).pathExtension.lowercased() }
        let ext = fileExtension(forType: link.type) ?? fileExtension(forType: response.mimeType)
            ?? [suggested, link.href.pathExtension.lowercased()].compactMap { $0 }.first { preferredExtensions.contains($0) }
        guard let ext else { throw Failure.unsupportedFile }
        let folder = FileManager.default.temporaryDirectory.appending(path: "OPDS/\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = safeFileName(title)
        let file = folder.appending(path: name).appendingPathExtension(ext)
        try FileManager.default.moveItem(at: temporary, to: file)
        return file
    }

    static func safeFileName(_ title: String) -> String {
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r")).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "Book" : String(cleaned.prefix(80))
    }

    private static func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        if http.statusCode == 401 || http.statusCode == 403 { throw Failure.needsLogin }
        if http.statusCode >= 400 { throw Failure.http(http.statusCode) }
    }
}

/// Разбор Atom: заголовок ленты, её ссылки (next, search) и записи; текст записей — без разметки
nonisolated private final class FeedReader: NSObject, XMLParserDelegate {
    private enum Field { case feedTitle, id, title, authorName, summary }

    let base: URL
    var sawFeed = false
    var feedTitle = ""
    var feedLinks: [OPDS.Link] = []
    var entries: [OPDS.Entry] = []

    private var depth = 0
    private var entryDepth: Int?
    private var authorDepth: Int?
    private var capture: (field: Field, depth: Int, isHTML: Bool)?
    private var buffer = ""
    // Текущая запись
    private var id = "", title = "", authors: [String] = [], summary = "", links: [OPDS.Link] = []

    init(base: URL) { self.base = base }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        depth += 1
        if capture != nil {
            // Внутри содержимого (xhtml): новый абзац — с новой строки
            if ["p", "div", "br", "li"].contains(name) { buffer += "\n" }
            return
        }
        let isAtom = namespaceURI == OPDS.atom || namespaceURI == nil || namespaceURI?.isEmpty == true
        guard isAtom else {
            // Автор из Dublin Core, если <author> нет
            if name == "creator", entryDepth != nil { capture = (.authorName, depth, false); buffer = "" }
            return
        }
        switch name {
        case "feed":
            sawFeed = true
        case "entry":
            entryDepth = depth
            id = ""; title = ""; authors = []; summary = ""; links = []
        case "link":
            guard let href = attributes["href"], let url = URL(string: href.trimmingCharacters(in: .whitespaces), relativeTo: base)?.absoluteURL else { return }
            let link = OPDS.Link(href: url, rel: attributes["rel"] ?? "", type: attributes["type"] ?? "", title: attributes["title"] ?? "")
            if entryDepth != nil { links.append(link) } else { feedLinks.append(link) }
        case "author":
            if entryDepth != nil { authorDepth = depth }
        case "name" where authorDepth != nil:
            capture = (.authorName, depth, false); buffer = ""
        case "title":
            if entryDepth != nil, depth == (entryDepth ?? 0) + 1 { capture = (.title, depth, false); buffer = "" }
            else if entryDepth == nil, feedTitle.isEmpty { capture = (.feedTitle, depth, false); buffer = "" }
        case "content", "summary":
            if entryDepth != nil, summary.isEmpty || name == "content" {
                capture = (.summary, depth, attributes["type"]?.lowercased() == "html"); buffer = ""
            }
        case "id":
            if entryDepth != nil, depth == (entryDepth ?? 0) + 1 { capture = (.id, depth, false); buffer = "" }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capture != nil { buffer += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        defer { depth -= 1 }
        if let current = capture, current.depth == depth {
            capture = nil
            let text = clean(current.isHTML ? HTMLText.plain(buffer) : buffer)
            switch current.field {
            case .feedTitle: feedTitle = text
            case .id: id = text
            case .title: title = text
            case .authorName: if !text.isEmpty { authors.append(text) }
            case .summary: summary = text
            }
            return
        }
        if capture != nil { return }
        if name == "author", authorDepth == depth { authorDepth = nil }
        if name == "entry", entryDepth == depth {
            entryDepth = nil
            entries.append(makeEntry())
        }
    }

    private func clean(_ text: String) -> String {
        text.components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    private func makeEntry() -> OPDS.Entry {
        let blocked = ["buy", "borrow", "subscribe"]
        let files = links.filter { link in
            link.rel.hasPrefix("http://opds-spec.org/acquisition") && !blocked.contains { link.rel.hasSuffix($0) }
        }
        .filter { OPDS.fileExtension(forType: $0.type) != nil }
        .sorted {
            let order = OPDS.preferredExtensions
            return (order.firstIndex(of: OPDS.fileExtension(forType: $0.type) ?? "") ?? 99)
                < (order.firstIndex(of: OPDS.fileExtension(forType: $1.type) ?? "") ?? 99)
        }
        let feeds = links.filter { $0.type.contains("application/atom+xml") && !["related", "self", "alternate"].contains($0.rel) }
        let navigation = (feeds.first { $0.rel == "subsection" } ?? feeds.first)?.href
        let images = links.filter { $0.rel.contains("thumbnail") } + links.filter { $0.rel == "http://opds-spec.org/image" || $0.rel.contains("cover") }
        return OPDS.Entry(id: id.isEmpty ? (files.first?.href.absoluteString ?? navigation?.absoluteString ?? UUID().uuidString) : id,
                          title: title.isEmpty ? String(localized: "Без названия") : title,
                          author: authors.joined(separator: ", "),
                          summary: summary,
                          acquisitions: files,
                          navigation: files.isEmpty ? navigation : nil,
                          thumbnail: images.first?.href)
    }
}

// MARK: - Список каталогов

/// Каталог в списке: адрес, имя; логин — здесь, пароль — в связке ключей. searchTemplate — свой поиск, если описание у каталога сломано
nonisolated struct OPDSCatalog: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var url: URL
    var username = ""
    var searchTemplate: String?
}

nonisolated enum OPDSCatalogStore {
    private static let key = "opds_catalogs"
    private static let keychainService = "opds-catalogs"

    /// Заранее — только законные бесплатные каталоги. У Project Gutenberg описание поиска не открывается — шаблон свой
    static let presets = [
        OPDSCatalog(name: "Project Gutenberg", url: URL(string: "https://www.gutenberg.org/ebooks.opds/")!,
                    searchTemplate: "https://www.gutenberg.org/ebooks/search.opds/?query={searchTerms}"),
    ]

    static func load() -> [OPDSCatalog] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return presets }
        return (try? JSONDecoder().decode([OPDSCatalog].self, from: data)) ?? presets
    }

    static func save(_ catalogs: [OPDSCatalog]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(catalogs), forKey: key)
    }

    /// Заголовок «Authorization: Basic …», если у каталога есть логин
    static func authorization(for catalog: OPDSCatalog) -> String? {
        guard !catalog.username.isEmpty else { return nil }
        let password = self.password(for: catalog) ?? ""
        return "Basic " + Data("\(catalog.username):\(password)".utf8).base64EncodedString()
    }

    static func password(for catalog: OPDSCatalog) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService,
                                    kSecAttrAccount as String: catalog.id.uuidString,
                                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func setPassword(_ password: String?, for catalog: OPDSCatalog) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService,
                                   kSecAttrAccount as String: catalog.id.uuidString]
        SecItemDelete(base as CFDictionary)
        guard let password, !password.isEmpty else { return }
        var item = base
        item[kSecValueData as String] = Data(password.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}

extension CharacterSet {
    /// Значение параметра в адресе: без &, =, + и пробела
    nonisolated static let urlQueryValueAllowed: CharacterSet = {
        var set = CharacterSet.urlQueryAllowed
        set.remove(charactersIn: "&=+?#")
        return set
    }()
}
