import Foundation

// Книги из интернета без WebKit (проверяются тестами на Mac): лента RSS/Atom → книга, адрес или поиск в браузере,
// страницы сайта → главы книги, правила сборщика «следующая глава»

/// Лента RSS 2.0, RSS 1.0 (RDF) или Atom: каждая запись — глава книги
nonisolated struct WebFeed: Sendable {
    struct Item: Sendable, Hashable {
        var title: String
        var link: URL?
        /// HTML записи: полный текст (content:encoded, Atom content) или краткий (description, summary)
        var html: String
        var date: Date?
        var author: String

        var textLength: Int { HTMLText.paragraphs(html).joined().count }

        /// В ленте только начало записи — полный текст стоит взять со страницы
        var isShort: Bool {
            let paragraphs = HTMLText.paragraphs(html)
            let text = paragraphs.joined(separator: " ")
            if text.count < 600 { return true }
            let tail = (paragraphs.last ?? "").lowercased()
            return ["read more", "continue reading", "читать далее", "читать дальше", "[…]", "[...]", "…"].contains { tail.hasSuffix($0) }
        }
    }

    enum Failure: Error, Equatable {
        case badAddress, notFeed, http(Int), insecure, empty
    }

    var title: String
    var author: String
    var link: URL?
    var items: [Item]

    /// Записи от старых к новым: по датам, если они у всех, иначе — обратный порядок ленты (в ленте сверху новые)
    var chronological: [Item] {
        if !items.isEmpty, items.allSatisfy({ $0.date != nil }) {
            return items.enumerated().sorted { lhs, rhs in
                lhs.element.date! == rhs.element.date! ? lhs.offset > rhs.offset : lhs.element.date! < rhs.element.date!
            }.map(\.element)
        }
        return items.reversed()
    }

    /// Половина записей и больше — короткие: предложить брать текст со страниц
    var mostlyShort: Bool {
        let withLinks = items.filter { $0.link != nil }
        return !withLinks.isEmpty && withLinks.filter(\.isShort).count * 2 >= withLinks.count
    }

    static func parse(_ data: Data, base: URL?) throws -> WebFeed {
        let reader = FeedReader(base: base)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = reader
        _ = parser.parse()
        guard reader.isFeed else { throw Failure.notFeed }
        return WebFeed(title: reader.title.trimmingCharacters(in: .whitespacesAndNewlines), author: reader.author, link: reader.link,
                       items: reader.items)
    }

    /// Ленты, которые страница сайта указывает в <link rel="alternate" type="application/rss+xml">
    static func feedLinks(inHTML html: String, base: URL) -> [URL] {
        EPUBDocument.allMatches("<link\\b[^>]*>", in: html).compactMap { tag in
            guard let rel = EPUBDocument.attribute("rel", in: tag)?.lowercased(), rel.split(separator: " ").contains("alternate"),
                  let type = EPUBDocument.attribute("type", in: tag)?.lowercased(),
                  type.contains("rss") || type.contains("atom"),
                  let href = EPUBDocument.attribute("href", in: tag) else { return nil }
            return URL(string: HTMLText.decoded(href), relativeTo: base)?.absoluteURL
        }
    }

    /// Частые адреса ленты, если сайт её не указал
    static func commonFeedURLs(for site: URL) -> [URL] {
        guard var components = URLComponents(url: site, resolvingAgainstBaseURL: true) else { return [] }
        components.query = nil
        components.fragment = nil
        return ["/feed", "/rss", "/feed.xml", "/rss.xml", "/atom.xml", "/index.xml"].compactMap { path in
            components.path = path
            return components.url
        }
    }

    /// Главы книги: записи от старых к новым; pages — полный текст, взятый со страниц записей (по адресу)
    static func chapters(_ items: [Item], pages: [URL: [String]] = [:]) -> [BookChapter] {
        var chapters: [BookChapter] = []
        for item in items {
            var paragraphs = HTMLText.paragraphs(item.html)
            if let link = item.link, let page = pages[link], page.joined().count > paragraphs.joined().count {
                paragraphs = page
            }
            paragraphs = WebBook.withoutHeading(paragraphs, title: item.title)
            guard paragraphs.contains(where: { $0.contains(where: \.isLetter) }) else { continue }
            let title = item.title.isEmpty ? String(localized: "Запись \(chapters.count + 1)") : item.title
            chapters.append(BookChapter(title: title, paragraphs: paragraphs))
        }
        return chapters
    }

    static func book(_ feed: WebFeed, title: String, items: [Item], pages: [URL: [String]] = [:]) throws -> ParsedBook {
        let name = title.isEmpty ? (feed.title.isEmpty ? (feed.link?.host() ?? String(localized: "Лента")) : feed.title) : title
        let authors = Set(items.map(\.author).filter { !$0.isEmpty })
        let author = feed.author.isEmpty ? (authors.count == 1 ? authors.first! : "") : feed.author
        let chapters = BookCleanup.clean(chapters(items, pages: pages), title: name, author: author)
        guard !chapters.isEmpty else { throw Failure.empty }
        return ParsedBook(title: name, author: author, cover: nil, chapters: chapters, format: "RSS")
    }

    /// Даты RSS (RFC 822: «Tue, 10 Jun 2003 04:00:00 GMT») и Atom (ISO 8601)
    struct DateReader {
        private let iso = ISO8601DateFormatter()
        private let isoFraction: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter
        }()
        private let rfc: [DateFormatter] = ["EEE, d MMM yyyy HH:mm:ss zzz", "EEE, d MMM yyyy HH:mm:ss Z", "d MMM yyyy HH:mm:ss Z",
                                            "EEE, d MMM yyyy HH:mm zzz", "EEE, d MMM yyyy HH:mm Z", "EEE, d MMM yyyy", "yyyy-MM-dd"].map {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = $0
            return formatter
        }

        func date(_ text: String) -> Date? {
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            if let date = iso.date(from: text) ?? isoFraction.date(from: text) { return date }
            return rfc.lazy.compactMap { $0.date(from: text) }.first
        }
    }
}

nonisolated extension WebFeed {
    /// Лента по адресу: сам адрес ленты или страница сайта, которая на неё ссылается (или лежит по частому адресу /feed, /rss…)
    static func load(_ input: String) async throws -> (feed: WebFeed, url: URL) {
        guard let url = WebAddress.url(from: input) else { throw Failure.badAddress }
        let (data, final) = try await fetch(url)
        if let feed = try? parse(data, base: final) { return (feed, final) }
        let found = feedLinks(inHTML: BookParser.htmlString(data), base: final)
        var tried: Set<String> = [final.absoluteString]
        for candidate in found.isEmpty ? commonFeedURLs(for: final) : found where tried.insert(candidate.absoluteString).inserted {
            guard let (data, final) = try? await fetch(candidate), let feed = try? parse(data, base: final) else { continue }
            return (feed, final)
        }
        throw Failure.notFeed
    }

    private static func fetch(_ url: URL) async throws -> (Data, URL) {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("application/rss+xml, application/atom+xml, application/xml;q=0.9, text/xml;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw Failure.http(http.statusCode) }
            return (data, response.url ?? url)
        } catch let error as URLError where error.code == .appTransportSecurityRequiresSecureConnection {
            // Адрес http:// без шифрования iOS не открывает — пробуем тот же адрес по https
            guard url.scheme?.lowercased() == "http", var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else { throw Failure.insecure }
            components.scheme = "https"
            guard let secure = components.url else { throw Failure.insecure }
            do { return try await fetch(secure) } catch { throw Failure.insecure }
        }
    }
}

/// Разбор ленты: RSS (<rss>/<rdf:RDF>, <item>) и Atom (<feed>, <entry>). Пространства имён — по адресам, не по префиксам
private nonisolated final class FeedReader: NSObject, XMLParserDelegate {
    private static let atom = "http://www.w3.org/2005/Atom"
    private static let content = "http://purl.org/rss/1.0/modules/content/"
    private static let dublinCore = "http://purl.org/dc/elements/1.1/"

    let base: URL?
    private(set) var isFeed = false
    private(set) var title = ""
    private(set) var author = ""
    private(set) var link: URL?
    private(set) var items: [WebFeed.Item] = []

    private var item: WebFeed.Item?
    private var itemContent = ""
    private var itemSummary = ""
    private var text = ""
    private var path: [String] = []
    /// Atom <content type="xhtml">: внутри — разметка, собираем её обратно в HTML
    private var xhtmlDepth = 0
    private var contentIsPlainText = false
    private let dates = WebFeed.DateReader()

    init(base: URL?) { self.base = base }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?,
                attributes: [String: String] = [:]) {
        if xhtmlDepth > 0 {
            xhtmlDepth += 1
            let href = attributes["href"].map { " href=\"\(Self.escaped($0))\"" } ?? ""
            text += "<\(elementName)\(href)>"
            return
        }
        let name = elementName.lowercased()
        if path.isEmpty {
            isFeed = ["rss", "rdf", "feed"].contains(name)
            guard isFeed else { parser.abortParsing(); return }
        }
        path.append(name)
        text = ""
        switch name {
        case "item", "entry":
            item = WebFeed.Item(title: "", link: nil, html: "", date: nil, author: "")
            itemContent = ""
            itemSummary = ""
        case "link" where namespaceURI == Self.atom || attributes["href"] != nil:
            // Atom: <link rel="alternate" href="…"/>; rel не указан — тоже alternate
            let rel = attributes["rel"]?.lowercased() ?? "alternate"
            guard rel == "alternate", let href = attributes["href"], let url = URL(string: href, relativeTo: base)?.absoluteURL else { break }
            if item != nil { if item?.link == nil { item?.link = url } } else if link == nil { link = url }
        case "content" where namespaceURI == Self.atom:
            let type = attributes["type"]?.lowercased() ?? "text"
            contentIsPlainText = type == "text"
            if type == "xhtml" { xhtmlDepth = 1 }
        case "summary":
            contentIsPlainText = (attributes["type"]?.lowercased() ?? "text") == "text"
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += xhtmlDepth > 0 ? Self.escaped(string) : string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        text += String(decoding: CDATABlock, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if xhtmlDepth > 1 {
            xhtmlDepth -= 1
            text += "</\(elementName)>"
            return
        }
        if xhtmlDepth == 1 { xhtmlDepth = 0 }
        let name = elementName.lowercased()
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parent = path.dropLast().last ?? ""
        if item != nil {
            switch name {
            case "item", "entry":
                if var item {
                    item.html = itemContent.isEmpty ? itemSummary : itemContent
                    if !item.title.isEmpty || !item.html.isEmpty { items.append(item) }
                }
                item = nil
            case "title" where parent == "item" || parent == "entry":
                item?.title = HTMLText.plain(value).replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
            case "link" where namespaceURI != Self.atom && item?.link == nil:
                item?.link = URL(string: value, relativeTo: base)?.absoluteURL
            case "guid" where item?.link == nil && value.hasPrefix("http"):
                item?.link = URL(string: value)
            case "encoded" where namespaceURI == Self.content:
                itemContent = value
            case "content" where namespaceURI == Self.atom:
                itemContent = contentIsPlainText ? Self.html(fromPlain: value) : value
            case "description", "summary":
                if itemSummary.isEmpty { itemSummary = contentIsPlainText && name == "summary" ? Self.html(fromPlain: value) : value }
            case "pubdate", "published", "date":
                item?.date = dates.date(value)
            case "updated" where item?.date == nil:
                item?.date = dates.date(value)
            case "name" where parent == "author":
                if item?.author.isEmpty == true { item?.author = value }
            case "creator" where namespaceURI == Self.dublinCore, "author" where namespaceURI != Self.atom:
                if item?.author.isEmpty == true { item?.author = Self.authorName(value) }
            default:
                break
            }
        } else {
            switch name {
            case "title" where ["channel", "feed"].contains(parent) && title.isEmpty:
                title = HTMLText.plain(value)
            case "link" where namespaceURI != Self.atom && parent == "channel" && link == nil:
                link = URL(string: value, relativeTo: base)?.absoluteURL
            case "name" where parent == "author" && path.count == 3 && author.isEmpty:
                author = value
            default:
                break
            }
        }
        path.removeLast()
        text = ""
        contentIsPlainText = false
    }

    /// RSS <author> часто «mail@example.com (Имя)» — берём имя
    private static func authorName(_ value: String) -> String {
        if let open = value.firstIndex(of: "("), let close = value.lastIndex(of: ")"), open < close {
            return String(value[value.index(after: open)..<close]).trimmingCharacters(in: .whitespaces)
        }
        return value.contains("@") ? "" : value
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    /// Текст без разметки: абзацы — через пустую строку
    private static func html(fromPlain text: String) -> String {
        escaped(text).components(separatedBy: "\n\n").map { "<p>\($0)</p>" }.joined()
    }
}

/// Адресная строка браузера и поле ленты: адрес сайта или слова для поиска
nonisolated enum WebAddress {
    /// «example.com/feed» → https://example.com/feed; не похоже на адрес — nil
    static func url(from input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        // Ссылки-подписки «feed://site/rss» и «feed:https://site/rss»
        if text.lowercased().hasPrefix("feed:") {
            text = String(text.dropFirst(5))
            if text.hasPrefix("//") { text = "https:" + text }
        }
        if let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host() != nil {
            return url
        }
        // Без схемы: нужна точка в имени сайта («example.com», «192.168.1.5:8080») или localhost
        let host = text.split(separator: "/", maxSplits: 1).first.map(String.init) ?? text
        guard host.contains(".") || host.hasPrefix("localhost"), !host.hasPrefix("."), !host.hasSuffix("."),
              let url = URL(string: "https://" + text), url.host() != nil else { return nil }
        return url
    }

    /// Поиск DuckDuckGo: не следит за людьми и не просит согласий на cookie
    static func search(_ query: String) -> URL {
        var components = URLComponents(string: "https://duckduckgo.com/")!
        components.queryItems = [URLQueryItem(name: "q", value: query.trimmingCharacters(in: .whitespacesAndNewlines))]
        return components.url!
    }

    /// Расширения файлов-книг, которые браузер скачивает в библиотеку, а не показывает
    static let bookFileExtensions: Set<String> = ["epub", "fb2", "zip", "mobi", "azw", "azw3", "prc", "pdf", "cbz"]

    /// Ответ сайта — файл книги: тип файла книги, или «скачать как файл» (Content-Disposition: attachment) с именем книги,
    /// или неопознанные данные по адресу с расширением книги
    static func isBookDownload(mimeType: String?, fileName: String?, disposition: String?) -> Bool {
        let fileExtension = (fileName.map { ($0 as NSString).pathExtension.lowercased() }) ?? ""
        let fb2zip = fileName?.lowercased().hasSuffix(".fb2.zip") == true
        if let type = OPDS.fileExtension(forType: mimeType), !["html", "txt", "md"].contains(type) {
            // ZIP бывает чем угодно — книга, если имя похоже на книгу или тип прямо про книгу
            return type != "zip" || fb2zip || fileExtension == "zip" || mimeType?.lowercased().contains("fb2") == true
        }
        let isAttachment = disposition?.lowercased().hasPrefix("attachment") == true
        let isUnknown = mimeType == nil || ["application/octet-stream", "binary/octet-stream", "application/download",
                                            "application/force-download", "application/x-download"].contains(mimeType!.lowercased())
        return (isAttachment || isUnknown) && (bookFileExtensions.contains(fileExtension) || fb2zip)
    }

    /// Расширение для скачанного файла: из имени, если оно книжное, иначе — по типу
    static func bookFileExtension(fileName: String, mimeType: String?) -> String? {
        let fileExtension = (fileName as NSString).pathExtension.lowercased()
        if bookFileExtensions.contains(fileExtension) { return fileExtension }
        return OPDS.fileExtension(forType: mimeType)
    }
}

/// Основной текст страницы сайта (его достаёт WebPageReader): заголовок, HTML главного блока, ссылка «дальше»
nonisolated struct WebPage: Sendable {
    let url: URL
    let title: String
    let author: String
    let contentHTML: String
    let next: URL?
    let paragraphs: [String]

    init(url: URL, title: String, author: String = "", contentHTML: String, next: URL?) {
        self.url = url
        self.title = title
        self.author = author
        self.contentHTML = contentHTML
        self.next = next
        paragraphs = HTMLText.paragraphs(contentHTML)
    }

    var textLength: Int { paragraphs.reduce(0) { $0 + $1.count } }
    var hasText: Bool { paragraphs.contains { $0.contains(where: \.isLetter) } }
}

/// Страницы сайта → книга: одна страница (статья — главы по её заголовкам) или главы, собранные подряд
nonisolated enum WebBook {
    /// Первый абзац повторяет заголовок главы — убрать
    static func withoutHeading(_ paragraphs: [String], title: String) -> [String] {
        guard let first = paragraphs.first, !title.isEmpty,
              BookDuplicates.normalized(first) == BookDuplicates.normalized(title) else { return paragraphs }
        return Array(paragraphs.dropFirst())
    }

    static func book(page: WebPage, title: String) throws -> ParsedBook {
        let name = title.isEmpty ? page.title : title
        var chapters = BookParser.htmlChapters(HTMLText.sections(page.contentHTML), untitledFirst: name)
        if chapters.count == 1 {
            chapters[0] = BookChapter(title: name, paragraphs: withoutHeading(chapters[0].paragraphs, title: name))
        }
        chapters = BookCleanup.clean(BookParser.splitByHeadings(chapters), title: name, author: page.author)
        guard !chapters.isEmpty else { throw WebFeed.Failure.empty }
        return ParsedBook(title: name.isEmpty ? (page.url.host() ?? "") : name, author: page.author, cover: nil, chapters: chapters, format: "WEB")
    }

    static func book(pages: [WebPage], title: String) throws -> ParsedBook {
        var chapters: [BookChapter] = []
        let titles = chapterTitles(pages.map(\.title))
        for (page, chapterTitle) in zip(pages, titles) {
            let paragraphs = withoutHeading(withoutHeading(page.paragraphs, title: page.title), title: chapterTitle)
            guard paragraphs.contains(where: { $0.contains(where: \.isLetter) }) else { continue }
            let name = chapterTitle.isEmpty ? String(localized: "Глава \(chapters.count + 1)") : chapterTitle
            chapters.append(BookChapter(title: name, paragraphs: paragraphs))
        }
        let author = pages.first?.author ?? ""
        chapters = BookCleanup.clean(chapters, title: title, author: author)
        guard !chapters.isEmpty else { throw WebFeed.Failure.empty }
        return ParsedBook(title: title, author: author, cover: nil, chapters: chapters, format: "WEB")
    }
}

nonisolated extension WebBook {
    /// Части заголовка: «Роман — Глава 1 | Сайт», «Книга/Chapter 2» (Wikisource), «Сайт: Глава 3»
    private static let separator = try! NSRegularExpression(pattern: "\\s+[-|–—·»:]\\s+|\\s*/\\s*|:\\s+")

    static func segments(_ title: String) -> [String] {
        let range = NSRange(title.startIndex..., in: title)
        var parts: [String] = []
        var from = title.startIndex
        for match in separator.matches(in: title, range: range) {
            guard let cut = Range(match.range, in: title) else { continue }
            parts.append(String(title[from..<cut.lowerBound]))
            from = cut.upperBound
        }
        parts.append(String(title[from...]))
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Названия глав без того, что у всех одинаковое (название книги, сайт): «Книга/Chapter 2» → «Chapter 2».
    /// Все названия одинаковые — пусто (тогда главы нумеруются)
    static func chapterTitles(_ titles: [String]) -> [String] {
        guard titles.count >= 2 else { return titles }
        if Set(titles).count == 1 { return titles.map { _ in "" } }
        let split = titles.map(segments)
        let shortest = split.map(\.count).min() ?? 0
        var prefix = 0
        while prefix < shortest - 1, split.allSatisfy({ $0[prefix] == split[0][prefix] }) { prefix += 1 }
        var suffix = 0
        while prefix + suffix < shortest - 1, split.allSatisfy({ $0[$0.count - 1 - suffix] == split[0][split[0].count - 1 - suffix] }) { suffix += 1 }
        guard prefix + suffix > 0 else { return titles }
        return split.map { $0[prefix..<($0.count - suffix)].joined(separator: " — ") }
    }

    /// Название книги из заголовка окна: без главы и сайта («Роман — Глава 1 — Сайт» → «Роман»)
    static func bookTitle(windowTitle: String, chapterTitle: String) -> String {
        let chapter = chapterTitle.lowercased()
        let isChapter = { (text: String) -> Bool in
            text.lowercased() == chapter
                || text.range(of: "^(глава|chapter|часть|part|том|vol\\.?|ch\\.|episode|эпизод|\\d+[.:)]?(\\s|$))", options: [.regularExpression, .caseInsensitive]) != nil
        }
        let parts = segments(windowTitle).filter { !isChapter($0) }
        return parts.first ?? (segments(chapterTitle).first ?? chapterTitle)
    }
}

/// Сборщик «глава за главой»: брать ли очередную страницу и идти ли дальше. Решения без WebKit — их проверяют тесты
nonisolated enum WebCollector {
    enum Stop: Error, Equatable {
        /// Собрано столько, сколько просили
        case limit
        /// На странице нет ссылки «Следующая глава»
        case noNext
        /// Ссылка ведёт на другой сайт
        case otherSite
        /// Ссылка ведёт на страницу, которая уже была
        case loop
        /// На странице нет текста
        case empty
        /// Текст повторяет прошлую страницу
        case repeated
        /// Страница намного короче глав до неё — похоже, оглавление или конец книги
        case short
        /// Страница не открылась
        case failed
        /// Нажали «Стоп»
        case stopped
    }

    /// Ключ адреса для «уже были»: без http/https, «www.», #якоря и последней «/»
    static func key(_ url: URL) -> String {
        var host = (url.host() ?? "").lowercased()
        if host.hasPrefix("www.") { host.removeFirst(4) }
        var path = url.path(percentEncoded: true)
        while path.hasSuffix("/") { path.removeLast() }
        let port = url.port.map { ":\($0)" } ?? ""
        let query = url.query(percentEncoded: true).map { "?" + $0 } ?? ""
        return host + port + path + query
    }

    /// Тот же сайт: совпадают имена без «www.» или последние две части имени (m.site.com и site.com)
    static func sameSite(_ lhs: URL, _ rhs: URL) -> Bool {
        func parts(_ url: URL) -> [Substring] {
            (url.host() ?? "").lowercased().split(separator: ".").drop { $0 == "www" || $0 == "m" }.map { $0 }
        }
        let left = parts(lhs), right = parts(rhs)
        guard !left.isEmpty, !right.isEmpty else { return false }
        return left == right || left.suffix(2) == right.suffix(2)
    }

    /// Брать ли страницу в книгу (nil — брать)
    static func reject(_ page: WebPage, after pages: [WebPage]) -> Stop? {
        guard page.hasText else { return .empty }
        guard let last = pages.last else { return nil }
        if WebBook.withoutHeading(page.paragraphs, title: page.title) == WebBook.withoutHeading(last.paragraphs, title: last.title) { return .repeated }
        if pages.count >= 2 {
            let lengths = pages.map(\.textLength).sorted()
            let median = lengths[lengths.count / 2]
            if page.textLength * 5 < median { return .short }
        }
        return nil
    }

    /// Куда идти после страницы
    static func next(after page: WebPage, start: URL, visited: Set<String>, count: Int, limit: Int) -> Result<URL, Stop> {
        guard count < limit else { return .failure(.limit) }
        guard let next = page.next else { return .failure(.noNext) }
        guard sameSite(next, start) else { return .failure(.otherSite) }
        guard !visited.contains(key(next)) else { return .failure(.loop) }
        return .success(next)
    }
}
