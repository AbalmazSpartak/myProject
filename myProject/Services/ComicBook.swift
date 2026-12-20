import Foundation
import ImageIO
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

/// Комикс: CBZ (или ZIP, где только картинки) — страницы-картинки по порядку имён.
/// Текста нет: в книге хранятся имена страниц, архив — в ComicStore, листает ComicReaderView
nonisolated enum ComicBook {
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "avif", "bmp", "tif", "tiff"]

    /// Страницы: картинки архива по порядку имён («2.jpg» раньше «10.jpg»), без папок и служебных файлов macOS
    static func pages(in archive: ZipArchive) -> [ZipArchive.Entry] {
        archive.entries
            .filter { entry in
                let base = (entry.name as NSString).lastPathComponent
                return !entry.isDirectory && !entry.name.hasPrefix("__MACOSX/") && !base.hasPrefix(".")
                    && imageExtensions.contains((entry.name as NSString).pathExtension.lowercased())
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Архив копируется во временный файл: после разбора доступ к исходному файлу (из «Файлов») закрывается
    static func parse(_ url: URL) throws -> ParsedBook {
        let isAccessing = url.startAccessingSecurityScopedResource()
        defer { if isAccessing { url.stopAccessingSecurityScopedResource() } }
        let folder = FileManager.default.temporaryDirectory.appending(path: "Comics", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: UUID().uuidString + ".cbz")
        try FileManager.default.copyItem(at: url, to: copy)
        do {
            return try parse(archiveAt: copy, fileName: url.deletingPathExtension().lastPathComponent)
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw error
        }
    }

    static func parse(archiveAt file: URL, fileName: String) throws -> ParsedBook {
        let data = try Data(contentsOf: file, options: .alwaysMapped)
        guard let archive = ZipArchive(data: data) else { throw BookParser.ParseError.brokenArchive }
        let pages = pages(in: archive)
        guard let first = pages.first else { throw BookParser.ParseError.emptyComic }
        if first.isEncrypted { throw BookParser.ParseError.lockedArchive }
        guard let firstImage = archive.contents(of: first) else {
            throw first.method == 0 || first.method == 8 ? BookParser.ParseError.brokenArchive : BookParser.ParseError.lockedArchive
        }
        let info = archive.entries.first { ($0.name as NSString).lastPathComponent.lowercased() == "comicinfo.xml" }
            .flatMap { archive.contents(of: $0) }
            .map { String(decoding: $0, as: UTF8.self) }
        let (title, author) = details(info, fileName: fileName)
        return ParsedBook(title: title, author: author, cover: cover(from: firstImage),
                          chapters: [BookChapter(title: "Страницы", paragraphs: pages.map(\.name))],
                          format: "CBZ", comicArchive: file, metadata: metadata(info))
    }

    /// Серия, номер выпуска, издатель, год, жанры и описание из ComicInfo.xml
    static func metadata(_ info: String?) -> BookMetadata {
        guard let info else { return BookMetadata() }
        func value(_ tag: String) -> String {
            guard let text = EPUBDocument.firstMatch("<\(tag)>([\\s\\S]*?)</\(tag)>", in: info) else { return "" }
            return HTMLText.decoded(text).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var result = BookMetadata()
        result.series = value("Series")
        result.seriesIndex = BookMetadata.number(from: value("Number"))
        result.seriesTotal = Int(value("Count"))
        // Название выпуска — подзаголовок, когда названием книги стала «Серия #номер»
        if !result.series.isEmpty { result.subtitle = value("Title") }
        result.publisher = value("Publisher")
        result.published = [value("Year"), value("Month"), value("Day")].prefix { !$0.isEmpty }
            .enumerated().map { $0.offset == 0 ? $0.element : String(repeating: "0", count: max(0, 2 - $0.element.count)) + $0.element }
            .joined(separator: "-")
        result.subjects = BookMetadata.subjects(from: value("Genre")) + BookMetadata.subjects(from: value("Tags"))
        result.summary = value("Summary")
        result.isbn = BookMetadata.isbn(from: value("GTIN")) ?? ""
        return result.cleaned
    }

    /// Название и автор из ComicInfo.xml (стандарт ComicRack): «Серия #номер» или <Title>, автор — <Writer>; иначе имя файла
    static func details(_ info: String?, fileName: String) -> (title: String, author: String) {
        func value(_ tag: String) -> String {
            guard let info, let text = EPUBDocument.firstMatch("<\(tag)>([\\s\\S]*?)</\(tag)>", in: info) else { return "" }
            return HTMLText.decoded(text).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let series = value("Series"), number = value("Number"), title = value("Title")
        let name = series.isEmpty ? title : (number.isEmpty ? series : "\(series) #\(number)")
        return (name.isEmpty ? fileName : name, value("Writer"))
    }

    // MARK: - Картинки

    /// Картинка, уменьшенная до maxPixel по большей стороне (ImageIO: без распаковки полного размера в память)
    static func thumbnail(_ data: Data, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Обложка для библиотеки: первая страница, до 900 точек, JPEG
    static func cover(from data: Data) -> Data? {
        guard let image = thumbnail(data, maxPixel: 900) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}

#if canImport(UIKit)
/// Страницы открытого комикса: архив из ComicStore отображён в память, картинка распаковывается и уменьшается в фоне.
/// У скана «как фото» вместо архива — PDF, страница рисуется по номеру
nonisolated final class ComicPages: Sendable {
    let names: [String]
    private let archive: ZipArchive?
    private let entries: [String: ZipArchive.Entry]
    private let scan: ScanPDF?

    init(book: UUID, names: [String], isScan: Bool = false) {
        self.names = names
        if isScan {
            archive = nil
            entries = [:]
            scan = ScanPDF(url: ComicStore.scan(book: book))
            return
        }
        let archive = (try? Data(contentsOf: ComicStore.archive(book: book), options: .alwaysMapped)).flatMap { ZipArchive(data: $0) }
        self.archive = archive
        entries = Dictionary((archive?.entries ?? []).map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        scan = nil
    }

    /// Архива (или PDF) нет — книгу восстановили из копии без файлов страниц или файл удалён
    var isMissing: Bool { archive == nil && scan == nil }

    func image(named name: String, maxPixel: Int) async -> UIImage? {
        if let scan {
            guard let number = Int(name) else { return nil }
            return await Task.detached(priority: .userInitiated) {
                scan.image(page: number, maxPixel: maxPixel).map { UIImage(cgImage: $0) }
            }.value
        }
        guard let archive, let entry = entries[name] else { return nil }
        return await Task.detached(priority: .userInitiated) {
            guard let data = archive.contents(of: entry), let image = ComicBook.thumbnail(data, maxPixel: maxPixel) else { return nil }
            return UIImage(cgImage: image)
        }.value
    }
}
#endif
