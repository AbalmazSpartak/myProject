import Foundation
import CoreGraphics
import CryptoKit

/// Основной шрифт текста книги, как его задал издатель в CSS EPUB
nonisolated struct BookFont: Sendable, Equatable {
    /// Имя из CSS (font-family): у вшитого шрифта — имя из @font-face, у невшитого — шрифт, который ищем на iPhone
    var family: String
    /// Вшитые файлы этого шрифта (обычный, курсив, жирный…), уже расшифрованные. Пусто — шрифт только назван
    var files: [File] = []

    struct File: Sendable, Equatable {
        /// Имя для папки книги: «0.ttf», «1.otf»…
        var name: String
        var data: Data
    }
}

/// Поиск основного шрифта в EPUB: правила CSS для body, p и их классов, вшитые файлы из @font-face
nonisolated enum EPUBFonts {
    /// Больше — не берём: шрифт не стоит десятков мегабайт в каждой книге
    static let maxTotalSize = 30 * 1024 * 1024
    /// Сколько первых глав смотреть, чтобы узнать классы <body> и <p> и найти <style> внутри глав
    static let sampledChapters = 6

    /// Общие имена CSS — не шрифт, а «любой с засечками» и т. п.: такие оставляем нашему выбору
    private static let genericFamilies: Set<String> = [
        "serif", "sans-serif", "monospace", "cursive", "fantasy", "system-ui", "ui-serif", "ui-sans-serif",
        "ui-monospace", "inherit", "initial", "unset", "default", "revert",
    ]

    static func mainFont(in epub: EPUBDocument) -> BookFont? {
        let encryption = obfuscatedFiles(in: epub.archive)
        var sheets: [(path: String, css: String)] = epub.archive.entries.map(\.name)
            .filter { ($0 as NSString).pathExtension.lowercased() == "css" }
            .compactMap { path in epub.archive.contents(of: path).map { (path, String(decoding: $0, as: UTF8.self)) } }
        var bodyClasses = Set<String>(), paragraphClasses = Set<String>()
        for path in epub.chapterPaths.prefix(sampledChapters) {
            guard let html = epub.html(at: path) else { continue }
            for style in EPUBDocument.allMatches("<style\\b[^>]*>[\\s\\S]*?</style>", in: html) {
                sheets.append((path, style))
            }
            for tag in EPUBDocument.allMatches("<body\\b[^>]*>", in: html) { bodyClasses.formUnion(classes(in: tag)) }
            for tag in EPUBDocument.allMatches("<p\\b[^>]*>", in: html) { paragraphClasses.formUnion(classes(in: tag)) }
        }
        guard let family = mainFamily(css: sheets.map(\.css), bodyClasses: bodyClasses, paragraphClasses: paragraphClasses)
        else { return nil }

        // Вшитые файлы того же имени: обычный, курсив, жирный — все начертания, которые есть
        var files: [BookFont.File] = []
        var seen = Set<String>(), total = 0
        for sheet in sheets {
            for face in fontFaces(in: sheet.css) where face.family.caseInsensitiveCompare(family) == .orderedSame {
                for url in face.urls {
                    let path = EPUBDocument.resolve(url, relativeTo: sheet.path)
                    guard seen.insert(path).inserted, var data = epub.archive.contents(of: path) else { continue }
                    if let algorithm = encryption[path] {
                        guard let key = epub.uniqueIdentifier,
                              let plain = deobfuscated(data, algorithm: algorithm, identifier: key) else { continue }
                        data = plain
                    }
                    // Не шрифт (DRM, битый файл, неизвестный формат) — пропускаем
                    guard total + data.count <= maxTotalSize, isFont(data) else { continue }
                    total += data.count
                    let ext = (path as NSString).pathExtension.lowercased()
                    files.append(BookFont.File(name: "\(files.count).\(ext.isEmpty ? "ttf" : ext)", data: data))
                }
            }
        }
        return BookFont(family: family, files: files)
    }

    /// Имя основного шрифта: font-family из самого точного правила — p (и классы абзацев) важнее body (и его классов), body важнее html.
    /// При равенстве — правило, которое идёт позже. Общие имена (serif…) пропускаются
    static func mainFamily(css sheets: [String], bodyClasses: Set<String>, paragraphClasses: Set<String>) -> String? {
        var best: (rank: Int, family: String)?
        for sheet in sheets {
            let css = withoutComments(sheet)
                .replacingOccurrences(of: "@font-face\\s*\\{[^}]*\\}", with: "", options: [.regularExpression, .caseInsensitive])
            for rule in EPUBDocument.allMatches("[^{}]+\\{[^{}]*\\}", in: css) {
                guard let brace = rule.firstIndex(of: "{") else { continue }
                let selectors = rule[..<brace], body = String(rule[brace...])
                guard let value = declaration("font-family", in: body), let family = firstFamily(value) else { continue }
                let rank = selectors.split(separator: ",")
                    .map { selectorRank(String($0), bodyClasses: bodyClasses, paragraphClasses: paragraphClasses) }
                    .max() ?? 0
                if rank > 0, rank >= (best?.rank ?? 0) { best = (rank, family) }
            }
        }
        return best?.family
    }

    /// 3 — абзац (p, p.text, .text у абзацев), 2 — body или его класс, 1 — html; 0 — правило не про основной текст
    private static func selectorRank(_ selector: String, bodyClasses: Set<String>, paragraphClasses: Set<String>) -> Int {
        // Последнее звено селектора: «div.main p.text» → «p.text»; псевдоклассы (:first-child) не про весь текст
        guard let last = selector.split(whereSeparator: { " >+~\n\t".contains($0) }).last,
              !last.contains(":"), !last.contains("[") else { return 0 }
        let parts = last.lowercased().split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let tag = parts.first ?? "", classes = Set(parts.dropFirst())
        guard !tag.contains("#") else { return 0 }
        if tag == "p" || (tag.isEmpty && !classes.isEmpty && classes.isSubset(of: paragraphClasses)) { return 3 }
        if tag == "body" || (tag.isEmpty && !classes.isEmpty && classes.isSubset(of: bodyClasses)) { return 2 }
        if tag == "html" || tag == "*" { return 1 }
        return 0
    }

    struct FontFace: Equatable {
        var family: String
        var urls: [String]
    }

    /// Правила @font-face: имя шрифта и адреса файлов
    static func fontFaces(in css: String) -> [FontFace] {
        EPUBDocument.allMatches("@font-face\\s*\\{[^}]*\\}", in: withoutComments(css)).compactMap { block in
            guard let value = declaration("font-family", in: block), let family = firstFamily(value) else { return nil }
            let urls = EPUBDocument.allMatches("url\\([^)]*\\)", in: block).compactMap { raw -> String? in
                let inner = raw.dropFirst(4).dropLast()
                let url = inner.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\"'"))
                guard !url.isEmpty, !url.hasPrefix("data:"), !url.contains("://") else { return nil }
                return url.removingPercentEncoding ?? url
            }
            return urls.isEmpty ? nil : FontFace(family: family, urls: urls)
        }
    }

    /// Первое настоящее имя из списка «"Charis SIL", Georgia, serif»
    static func firstFamily(_ value: String) -> String? {
        value.split(separator: ",")
            .map { $0.replacingOccurrences(of: "!important", with: "").trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\"'")) }
            .first { !$0.isEmpty && !genericFamilies.contains($0.lowercased()) }
    }

    private static func declaration(_ name: String, in block: String) -> String? {
        EPUBDocument.firstMatch("(?:^|[{;\\s])\(name)\\s*:\\s*([^;}]+)", in: block)
    }

    private static func withoutComments(_ css: String) -> String {
        css.replacingOccurrences(of: "/\\*[\\s\\S]*?\\*/", with: "", options: .regularExpression)
    }

    private static func classes(in tag: String) -> [String] {
        (EPUBDocument.attribute("class", in: tag) ?? "").lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
    }

    static func isFont(_ data: Data) -> Bool {
        guard let provider = CGDataProvider(data: data as CFData) else { return false }
        return CGFont(provider) != nil
    }

    // MARK: - «Шифровка» шрифтов (font obfuscation): не защита, а XOR начала файла ключом из номера книги

    enum Obfuscation: Equatable {
        /// http://www.idpf.org/2008/embedding — первые 1040 байт, ключ — SHA-1 номера книги без пробелов
        case idpf
        /// http://ns.adobe.com/pdf/enc#RC — первые 1024 байта, ключ — 16 байт UUID книги
        case adobe
    }

    /// META-INF/encryption.xml: какие файлы «зашифрованы» и как. Настоящее шифрование (DRM) сюда не попадает
    static func obfuscatedFiles(in archive: ZipArchive) -> [String: Obfuscation] {
        guard let xml = archive.contents(of: "META-INF/encryption.xml").map({ String(decoding: $0, as: UTF8.self) }) else { return [:] }
        var result: [String: Obfuscation] = [:]
        for block in EPUBDocument.allMatches("<(?:\\w+:)?EncryptedData\\b[\\s\\S]*?</(?:\\w+:)?EncryptedData>", in: xml) {
            guard let algorithm = EPUBDocument.firstMatch("EncryptionMethod\\b[^>]*\\bAlgorithm\\s*=\\s*[\"']([^\"']+)[\"']", in: block),
                  let uri = EPUBDocument.firstMatch("CipherReference\\b[^>]*\\bURI\\s*=\\s*[\"']([^\"']+)[\"']", in: block) else { continue }
            let path = EPUBDocument.resolve(uri.removingPercentEncoding ?? uri, relativeTo: "")
            switch algorithm {
            case "http://www.idpf.org/2008/embedding": result[path] = .idpf
            case "http://ns.adobe.com/pdf/enc#RC": result[path] = .adobe
            default: continue
            }
        }
        return result
    }

    /// Снять «шифровку»: та же операция XOR в обе стороны. nil — ключ не подходит под способ
    static func deobfuscated(_ data: Data, algorithm: Obfuscation, identifier: String) -> Data? {
        let key: [UInt8], count: Int
        switch algorithm {
        case .idpf:
            // По стандарту убираются пробел, табуляция и переводы строки (по одному знаку: «\r\n» в Swift — один символ)
            var cleaned = String.UnicodeScalarView()
            cleaned.append(contentsOf: identifier.unicodeScalars.filter { ![0x20, 0x09, 0x0D, 0x0A].contains($0.value) })
            key = Array(Insecure.SHA1.hash(data: Data(String(cleaned).utf8)))
            count = 1040
        case .adobe:
            var hex = identifier.lowercased()
            if hex.hasPrefix("urn:uuid:") { hex.removeFirst(9) }
            hex = hex.filter(\.isHexDigit)
            guard hex.count == 32 else { return nil }
            var bytes: [UInt8] = []
            var index = hex.startIndex
            while index < hex.endIndex {
                let next = hex.index(index, offsetBy: 2)
                bytes.append(UInt8(hex[index..<next], radix: 16) ?? 0)
                index = next
            }
            key = bytes
            count = 1024
        }
        var bytes = [UInt8](data)
        for i in 0..<min(count, bytes.count) { bytes[i] ^= key[i % key.count] }
        return Data(bytes)
    }
}

extension EPUBDocument {
    /// Путь внутри архива по ссылке из файла: «../Fonts/a.ttf» из «OEBPS/Styles/main.css» → «OEBPS/Fonts/a.ttf»
    nonisolated static func resolve(_ href: String, relativeTo file: String) -> String {
        let link = href.split(separator: "#").first.map(String.init) ?? href
        var parts = link.hasPrefix("/") ? [] : (file as NSString).deletingLastPathComponent.split(separator: "/").map(String.init)
        for part in link.split(separator: "/").map(String.init) {
            switch part {
            case ".", "": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(part)
            }
        }
        return parts.joined(separator: "/")
    }
}

/// Шрифты книг на диске: Application Support/BookFonts/<id книги>/ — файлы шрифта и family.txt с именем из CSS.
/// Не в базе: так не нужна новая версия схемы, а большие файлы не лежат в SwiftData
nonisolated enum BookFontStore {
    static var root: URL { URL.applicationSupportDirectory.appending(path: "BookFonts", directoryHint: .isDirectory) }

    static func folder(book: UUID) -> URL { root.appending(path: book.uuidString, directoryHint: .isDirectory) }

    static func save(_ font: BookFont, book: UUID) {
        let folder = folder(book: book)
        try? FileManager.default.removeItem(at: folder)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in font.files { try file.data.write(to: folder.appending(path: file.name)) }
            try Data(font.family.utf8).write(to: folder.appending(path: "family.txt"))
        } catch {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// Имя шрифта из CSS и адреса вшитых файлов; nil — у книги своего шрифта нет
    static func load(book: UUID) -> (family: String, files: [URL])? {
        let folder = folder(book: book)
        guard let data = try? Data(contentsOf: folder.appending(path: "family.txt")) else { return nil }
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent != "family.txt" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        return (String(decoding: data, as: UTF8.self), files)
    }

    static func delete(book: UUID) {
        try? FileManager.default.removeItem(at: folder(book: book))
    }
}
