import CoreGraphics
import Foundation
import PDFKit

/// Скан PDF «как фото»: без распознавания — страницы-картинки, как у комикса. В книге «абзацы» — номера страниц
/// («1», «2»…), сам PDF лежит рядом с базой (ComicStore.scan), листает ComicReaderView
nonisolated extension PDFBook {
    /// В PDF нет текста — только картинки страниц (так же решает parse, перед тем как распознавать)
    static func isScan(_ url: URL) -> Bool {
        let isAccessing = url.startAccessingSecurityScopedResource()
        defer { if isAccessing { url.stopAccessingSecurityScopedResource() } }
        guard let document = PDFDocument(url: url), !document.isLocked, document.pageCount > 0 else { return false }
        return !(0..<document.pageCount).contains { document.page(at: $0)?.string?.contains(where: \.isLetter) == true }
    }

    /// Книга из страниц-картинок: копия PDF во временную папку (Book.make переносит её к книге), страницы по номерам
    static func parsePages(_ url: URL) throws -> ParsedBook {
        let isAccessing = url.startAccessingSecurityScopedResource()
        defer { if isAccessing { url.stopAccessingSecurityScopedResource() } }
        guard let document = PDFDocument(url: url), document.pageCount > 0 else { throw BookParser.ParseError.unreadable }
        if document.isLocked { throw Failure.locked }
        let (title, author, cover) = details(document, url: url)
        let folder = FileManager.default.temporaryDirectory.appending(path: "Comics", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: UUID().uuidString + ".pdf")
        try FileManager.default.copyItem(at: url, to: copy)
        return ParsedBook(title: title, author: author, cover: cover,
                          chapters: [BookChapter(title: "Страницы", paragraphs: (1...document.pageCount).map(String.init))],
                          format: ComicStore.scanFormat, comicArchive: copy)
    }

    /// Страница PDF картинкой: большая сторона — maxPixel точек, белый фон, с учётом поворота страницы
    static func pageImage(_ page: CGPDFPage, maxPixel: Int) -> CGImage? {
        let box = page.getBoxRect(.cropBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let angle = ((page.rotationAngle % 360) + 360) % 360
        let size = angle == 90 || angle == 270 ? CGSize(width: box.height, height: box.width) : box.size
        let scale = CGFloat(maxPixel) / max(size.width, size.height)
        let width = max(1, Int((size.width * scale).rounded())), height = max(1, Int((size.height * scale).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.scaleBy(x: scale, y: scale)
        // Поворот страницы (/Rotate) — по часовой стрелке
        switch angle {
        case 90: context.translateBy(x: 0, y: size.height); context.rotate(by: -.pi / 2)
        case 180: context.translateBy(x: size.width, y: size.height); context.rotate(by: .pi)
        case 270: context.translateBy(x: size.width, y: 0); context.rotate(by: .pi / 2)
        default: break
        }
        context.translateBy(x: -box.minX, y: -box.minY)
        context.clip(to: box)
        context.drawPDFPage(page)
        return context.makeImage()
    }
}

/// Открытый PDF для листания: страницы рисуются по одной в фоне (по очереди — одновременно один документ не рисуем)
nonisolated final class ScanPDF: @unchecked Sendable {
    private let document: CGPDFDocument
    private let lock = NSLock()

    init?(url: URL) {
        guard let document = CGPDFDocument(url as CFURL), document.numberOfPages > 0 else { return nil }
        self.document = document
    }

    /// Страница по номеру с единицы
    func image(page number: Int, maxPixel: Int) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        guard let page = document.page(at: number) else { return nil }
        return PDFBook.pageImage(page, maxPixel: maxPixel)
    }
}
