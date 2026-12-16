import SwiftUI
import UIKit
import CoreText

/// Шрифт текста в читалке: выбранный в «Оформлении» или шрифт самой книги (EPUB, BookFontStore)
struct ReaderTypeface: Equatable {
    let choice: ReaderFont
    /// PostScript-имя обычного начертания шрифта книги; nil — шрифт из «Оформления»
    var bookFontName: String?

    /// Для ключа разбивки на страницы: сменился шрифт — делить заново
    var id: String { bookFontName.map { "book-" + $0 } ?? choice.rawValue }

    nonisolated func uiFont(size: CGFloat) -> UIFont {
        if let bookFontName, let custom = UIFont(name: bookFontName, size: size) { return custom }
        return choice.uiFont(size: size)
    }

    func font(size: CGFloat) -> Font {
        bookFontName == nil ? choice.font(size: size) : Font(uiFont(size: size) as CTFont)
    }
}

/// Подключает шрифты книги на время работы приложения и находит имя обычного начертания
enum BookFontLoader {
    /// Уже подключённые: номер книги → имя шрифта (nil — у книги своего шрифта нет или он не открылся)
    private static var names: [UUID: String?] = [:]

    static func fontName(book: UUID) -> String? {
        if let cached = names[book] { return cached }
        let name = load(book)
        names[book] = name
        return name
    }

    private static func load(_ book: UUID) -> String? {
        guard let stored = BookFontStore.load(book: book) else { return nil }
        var regular: String?, first: String?
        for url in stored.files {
            guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
                  let descriptor = descriptors.first else { continue }
            // Уже подключён (та же книга открыта раньше или у двух книг один шрифт) — ошибка не мешает
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            let font = CTFontCreateWithFontDescriptor(descriptor, 12, nil)
            let name = CTFontCopyPostScriptName(font) as String
            let traits = CTFontGetSymbolicTraits(font)
            if first == nil { first = name }
            if regular == nil, !traits.contains(.traitBold), !traits.contains(.traitItalic) { regular = name }
        }
        if let name = regular ?? first, UIFont(name: name, size: 12) != nil { return name }
        // Шрифт только назван в CSS — берём, если такой есть на iPhone
        guard let family = UIFont.familyNames.first(where: { $0.caseInsensitiveCompare(stored.family) == .orderedSame })
        else { return nil }
        return UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: family]), size: 12).fontName
    }
}
