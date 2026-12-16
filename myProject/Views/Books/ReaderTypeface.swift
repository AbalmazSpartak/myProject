import SwiftUI
import UIKit
import CoreText

/// Шрифт текста в читалке: выбранный в настройках (категория, шрифт категории, насыщенность) или шрифт самой книги (EPUB, BookFontStore)
struct ReaderTypeface: Equatable {
    /// Категория: с засечками или без (старое значение «Georgia» читается как «с засечками»)
    let choice: ReaderFont
    /// Шрифт с засечками; пусто — системный New York
    var serifFamily = ""
    /// Шрифт без засечек; пусто — системный San Francisco
    var sansFamily = ""
    /// Насыщенность, как в CSS: 300 — тоньше, 400 — обычный, 700 — жирный
    var weight = ReaderFontCatalog.regularWeight
    /// Моноширинный шрифт писем и адресов (ReaderBlock берёт его из настроек) — здесь только для ключа разбивки
    var monoFamily = ReaderFontCatalog.defaultMono
    /// PostScript-имя обычного начертания шрифта книги; nil — шрифт из настроек
    var bookFontName: String?

    /// Для ключа разбивки на страницы: сменился шрифт — делить заново
    var id: String {
        let base = bookFontName.map { "book-" + $0 } ?? (choice == .sans ? "sans-" + sansFamily : "serif-" + serifFamily)
        return base + "-\(weight)-" + monoFamily
    }

    nonisolated func uiFont(size: CGFloat) -> UIFont {
        if let bookFontName, let custom = UIFont(name: bookFontName, size: size) {
            return ReaderFontCatalog.weighted(custom, weight: weight)
        }
        return choice == .sans
            ? ReaderFontCatalog.font(family: sansFamily, serif: false, weight: weight, size: size)
            : ReaderFontCatalog.font(family: serifFamily, serif: true, weight: weight, size: size)
    }

    func font(size: CGFloat) -> Font { Font(uiFont(size: size) as CTFont) }
}

/// Шрифты iPhone, которые можно выбрать для чтения, и сборка шрифта по имени и насыщенности
nonisolated enum ReaderFontCatalog {
    static let regularWeight = 400
    static let weightRange = 300...700

    /// Пустое имя — системный шрифт (New York, San Francisco, SF Mono). Шрифтов, которых нет на устройстве, в списке не будет
    static let serif = ["", "Georgia", "Palatino", "Times New Roman", "Baskerville", "Charter", "Iowan Old Style", "Hoefler Text", "Didot"]
    static let sans = ["", "Helvetica Neue", "Avenir Next", "Arial", "Verdana", "Gill Sans", "Futura", "Optima"]
    static let mono = ["Courier", "Courier New", "Menlo", ""]
    /// Шрифт машинописных абзацев (письма, адреса) по умолчанию — как было до выбора
    static let defaultMono = "Courier"

    static func available(_ families: [String]) -> [String] {
        let installed = Set(UIFont.familyNames)
        return families.filter { $0.isEmpty || installed.contains($0) }
    }

    static func title(_ family: String, serif: Bool) -> String {
        family.isEmpty ? (serif ? "New York" : "San Francisco") : family
    }

    static func monoTitle(_ family: String) -> String { family.isEmpty ? "SF Mono" : family }

    /// Есть ли в шрифте русские буквы: без них iPhone подставит для кириллицы другой шрифт
    static func hasCyrillic(_ family: String) -> Bool {
        guard !family.isEmpty else { return true }
        let font = UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: family]), size: 12) as CTFont
        let set = CTFontCopyCharacterSet(font) as CharacterSet
        return "Жжя".unicodeScalars.allSatisfy(set.contains)
    }

    static func uiWeight(_ weight: Int) -> UIFont.Weight {
        switch weight {
        case ..<350: .light
        case ..<450: .regular
        case ..<550: .medium
        case ..<650: .semibold
        default: .bold
        }
    }

    static func font(family: String, serif: Bool, weight: Int, size: CGFloat) -> UIFont {
        if family.isEmpty {
            let system = UIFont.systemFont(ofSize: size, weight: uiWeight(weight))
            guard serif else { return system }
            return system.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? system
        }
        let descriptor = UIFontDescriptor(fontAttributes: [.family: family, .traits: [UIFontDescriptor.TraitKey.weight: uiWeight(weight).rawValue]])
        let font = UIFont(descriptor: descriptor, size: size)
        // Шрифта нет на устройстве — системный той же категории
        return font.familyName == family ? font : Self.font(family: "", serif: serif, weight: weight, size: size)
    }

    /// Шрифт книги нужной насыщенности: ближайшее начертание той же семьи, если в книге оно есть
    static func weighted(_ font: UIFont, weight: Int) -> UIFont {
        guard weight != regularWeight else { return font }
        let descriptor = UIFontDescriptor(fontAttributes: [.family: font.familyName,
                                                          .traits: [UIFontDescriptor.TraitKey.weight: uiWeight(weight).rawValue]])
        let result = UIFont(descriptor: descriptor, size: font.pointSize)
        return result.familyName == font.familyName ? result : font
    }

    /// Машинописный курсив для писем и адресов: выбранный моноширинный шрифт, чуть мельче текста
    static func mono(size: CGFloat) -> UIFont {
        let family = UserDefaults.standard.string(forKey: ReaderSettings.monoFamilyKey) ?? defaultMono
        if family.isEmpty {
            let system = UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
            return system.fontDescriptor.withSymbolicTraits(.traitItalic).map { UIFont(descriptor: $0, size: size) } ?? system
        }
        let plain = UIFontDescriptor(fontAttributes: [.family: family])
        let descriptor = plain.withSymbolicTraits(.traitItalic) ?? plain
        let font = UIFont(descriptor: descriptor, size: size)
        return font.familyName == family ? font : .monospacedSystemFont(ofSize: size, weight: .regular)
    }
}

/// Подключает шрифты книги на время работы приложения и находит имя обычного начертания
enum BookFontLoader {
    /// Уже подключённые: номер книги → имя шрифта (nil — у книги своего шрифта нет или он не открылся)
    private static var names: [UUID: String?] = [:]

    /// После восстановления из копии: шрифты книг могли смениться — искать заново
    static func forgetAll() { names.removeAll() }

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
