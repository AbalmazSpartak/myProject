import SwiftUI
import UIKit

/// Картинки открытой книги для читалки (схемы и таблицы со сканов PDF): где файлы и какого они размера.
/// Абзац-картинка (BookFigure) на странице занимает всю ширину текста, но не выше страницы — тогда он уже
nonisolated struct ReaderFigures: Sendable, Equatable {
    var book: UUID?
    var info: [Int: BookFigureInfo] = [:]

    static let none = ReaderFigures()

    var isEmpty: Bool { info.isEmpty }

    func url(_ id: Int) -> URL? { book.map { BookFigureStore.url(book: $0, id: id) } }

    /// Номер картинки у абзаца; у книги без картинок — всегда nil (редкий знак из личной области Unicode в EPUB — просто текст)
    func id(of text: AttributedString) -> Int? { book == nil ? nil : BookFigure.id(of: text) }
    func id(of text: String) -> Int? { book == nil ? nil : BookFigure.id(of: text) }

    /// Самая большая высота картинки на странице высотой pageHeight: с запасом на отступ после абзаца —
    /// строка выше листа TextKit не поместилась бы ни на один лист, и деление на страницы оборвалось бы
    static func maxHeight(pageHeight: CGFloat) -> CGFloat {
        max(40, min(pageHeight * 0.9, pageHeight - ReaderPaginator.paragraphSpacing - 12))
    }

    /// Размер на странице: во всю ширину, а высокая — по высоте и уже. Картинка без размера (файл потерян) — полоса
    func size(_ id: Int, width: CGFloat, maxHeight: CGFloat) -> CGSize {
        guard width > 0, maxHeight > 0 else { return .zero }
        let aspect = max(info[id]?.aspect ?? 0.25, 0.04)
        var shown = CGSize(width: width, height: width * aspect)
        if shown.height > maxHeight { shown = CGSize(width: maxHeight / aspect, height: maxHeight) }
        return CGSize(width: shown.width.rounded(.down), height: shown.height.rounded(.down))
    }

    /// Абзацы-картинки в тексте TextKit (деление на страницы, раскладка для нажатий): знак картинки → вложение её размера,
    /// по центру и без красной строки. Длина текста не меняется — номера символов те же, что в абзацах книги
    func applyAttachments(to storage: NSTextStorage, paragraphs: [String], width: CGFloat, maxHeight: CGFloat, font: UIFont) {
        guard book != nil, paragraphs.contains(where: BookFigure.isFigure) else { return }
        let text = storage.string as NSString
        var location = 0
        for paragraph in paragraphs {
            let length = (paragraph as NSString).length
            defer { location += length + 1 }
            guard let id = BookFigure.id(of: paragraph), location + 1 <= text.length else { continue }
            let range = NSRange(location: location, length: 1)
            storage.replaceCharacters(in: range, with: "\u{FFFC}")
            let attachment = NSTextAttachment()
            let shown = size(id, width: width, maxHeight: maxHeight)
            // Ниже основания строки на высоту нижних выносных букв — высота строки ровно как у картинки
            attachment.bounds = CGRect(x: 0, y: font.descender, width: shown.width, height: shown.height)
            storage.addAttribute(.attachment, value: attachment, range: range)
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.paragraphSpacing = ReaderPaginator.paragraphSpacing
            storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: location, length: min(2, text.length - location)))
        }
    }
}

extension BookFigure {
    /// Номер картинки у абзаца со ссылками на слова — без копии всего текста абзаца
    nonisolated static func id(of text: AttributedString) -> Int? {
        let characters = text.characters
        guard let first = characters.first, characters.dropFirst().isEmpty else { return nil }
        return id(of: String(first))
    }
}

/// Картинка в тексте: на светлой странице белый фон скана сливается с бумагой (умножение цветов),
/// на тёмной чёрно-белая картинка обращается — светлые линии на тёмном. Пока файл читается — бледная рамка того же размера
struct ReaderFigureView: View {
    let url: URL?
    let info: BookFigureInfo?
    let size: CGSize
    let background: Color
    let textColor: Color

    @State private var image: UIImage?
    @State private var failed = false

    private var isDark: Bool { UIColor(background).isDarkBackground }

    var body: some View {
        ZStack {
            if let image {
                picture(image)
            } else {
                RoundedRectangle(cornerRadius: 6)
                    .fill(textColor.opacity(0.05))
                    .overlay {
                        if failed {
                            Image(systemName: "photo")
                                .font(.system(size: 22))
                                .foregroundStyle(textColor.opacity(0.35))
                        }
                    }
            }
        }
        .frame(width: size.width, height: size.height)
        .frame(maxWidth: .infinity)
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Рисунок"))
        .accessibilityHint(String(localized: "Нажмите, чтобы открыть крупно"))
        .task(id: url) {
            guard let url else { failed = true; return }
            image = await ReaderFigureCache.image(url)
            failed = image == nil
        }
    }

    @ViewBuilder
    private func picture(_ image: UIImage) -> some View {
        let base = Image(uiImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
        if isDark, info?.mono ?? true {
            base.colorInvert().blendMode(.screen)
        } else if isDark {
            base.opacity(0.9)
        } else {
            base.blendMode(.multiply)
        }
    }
}

/// Картинки, уже прочитанные с диска: при листании туда-обратно не читаются заново
enum ReaderFigureCache {
    nonisolated(unsafe) private static let cache: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 40
        return cache
    }()

    static func image(_ url: URL) async -> UIImage? {
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return nil }
            // Разжать сразу в фоне, а не при первой отрисовке на главном потоке
            return image.preparingForDisplay() ?? image
        }.value
        if let image { cache.setObject(image, forKey: url as NSURL) }
        return image
    }
}

/// Картинка крупно, на весь экран: щипок и двойное касание приближают, одно касание или «Закрыть» — назад
struct ReaderFigureViewer: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.white.ignoresSafeArea()
            if let image {
                ZoomableImage(image: image, onTap: {})
                    .ignoresSafeArea()
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(width: 44, height: 44)
                    .background(.regularMaterial, in: Circle())
            }
            .accessibilityLabel(String(localized: "Закрыть"))
            .padding(.trailing, 16)
            .padding(.top, 8)
        }
        // Светлая только сама картинка: preferredColorScheme поменял бы тему всего окна, а её задаёт читалка
        .environment(\.colorScheme, .light)
        .statusBarHidden()
        .task { image = await ReaderFigureCache.image(url) }
    }
}

/// Открытая крупно картинка: номер — для .fullScreenCover(item:)
struct ReaderFigureItem: Identifiable {
    let id: Int
    let url: URL
}

extension UIColor {
    /// Тёмный ли цвет фона: яркость меньше половины
    var isDarkBackground: Bool {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return false }
        return 0.299 * red + 0.587 * green + 0.114 * blue < 0.5
    }
}
