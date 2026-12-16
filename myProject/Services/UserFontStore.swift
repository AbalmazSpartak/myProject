import UIKit
import CoreText
import UniformTypeIdentifiers

/// Свои шрифты: файлы, добавленные из «Файлов» (Настройки → Шрифт → Управление шрифтами).
/// Лежат в Application Support/UserFonts, подключаются при запуске приложения только для него самого
enum UserFontStore {
    /// Шрифт в списке: одна семья, все её начертания из добавленных файлов
    struct Family: Identifiable, Equatable {
        let name: String
        var styles: [String]
        var files: [URL]
        var bytes: Int
        var hasCyrillic: Bool
        var isMonospaced: Bool

        var id: String { name }
    }

    /// Какие файлы берём: обычные шрифты и веб-шрифты WOFF/WOFF2 (их система читает так же)
    static let extensions = ["ttf", "otf", "ttc", "woff", "woff2"]

    static let contentTypes: [UTType] = [.font] + extensions.compactMap { UTType(filenameExtension: $0) }

    static var folder: URL { URL.applicationSupportDirectory.appending(path: "UserFonts", directoryHint: .isDirectory) }

    static var fileURLs: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .filter { extensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// При запуске: подключить все свои шрифты, чтобы читалка нашла их по имени
    static func registerAll() {
        for url in fileURLs { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
    }

    /// Добавленные шрифты по семьям, по алфавиту
    static func families() -> [Family] {
        var result: [String: Family] = [:]
        for url in fileURLs {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            for (index, descriptor) in descriptors(url).enumerated() {
                let font = CTFontCreateWithFontDescriptor(descriptor, 12, nil)
                let name = CTFontCopyFamilyName(font) as String
                let style = CTFontCopyName(font, kCTFontStyleNameKey).map { $0 as String } ?? ""
                var family = result[name] ?? Family(name: name, styles: [], files: [], bytes: 0,
                                                    hasCyrillic: false, isMonospaced: false)
                if !style.isEmpty, !family.styles.contains(style) { family.styles.append(style) }
                if index == 0 { family.files.append(url); family.bytes += size }
                let characters = CTFontCopyCharacterSet(font) as CharacterSet
                family.hasCyrillic = family.hasCyrillic || "Жжя".unicodeScalars.allSatisfy(characters.contains)
                family.isMonospaced = family.isMonospaced || CTFontGetSymbolicTraits(font).contains(.traitMonoSpace)
                result[name] = family
            }
        }
        return result.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    enum AddError: Error {
        case notFont, unreadable
    }

    /// Скопировать файл шрифта к себе и подключить. Возвращает имена семей из файла
    static func add(_ source: URL) throws -> [String] {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: source) else { throw AddError.unreadable }
        guard let found = CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor], !found.isEmpty
        else { throw AddError.notFont }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = freeURL(for: source.lastPathComponent)
        try data.write(to: target)
        CTFontManagerRegisterFontsForURL(target as CFURL, .process, nil)
        return Array(Set(found.map { CTFontCopyFamilyName(CTFontCreateWithFontDescriptor($0, 12, nil)) as String }))
    }

    /// Удалить шрифт; если он выбран в настройках — вернуть системный
    static func delete(_ family: Family) {
        for url in family.files {
            CTFontManagerUnregisterFontsForURL(url as CFURL, .process, nil)
            try? FileManager.default.removeItem(at: url)
        }
        let defaults = UserDefaults.standard
        for key in [ReaderSettings.serifFamilyKey, ReaderSettings.sansFamilyKey] where defaults.string(forKey: key) == family.name {
            defaults.set("", forKey: key)
        }
        if defaults.string(forKey: ReaderSettings.monoFamilyKey) == family.name {
            defaults.set(ReaderFontCatalog.defaultMono, forKey: ReaderSettings.monoFamilyKey)
        }
    }

    /// Восстановление из резервной копии: свои шрифты — ровно те, что в копии
    static func replaceAll(with files: [(name: String, data: Data)]) {
        for url in fileURLs {
            CTFontManagerUnregisterFontsForURL(url as CFURL, .process, nil)
            try? FileManager.default.removeItem(at: url)
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in files {
            // Имя только последней частью: путь из копии не выводит за папку шрифтов
            let target = freeURL(for: (file.name as NSString).lastPathComponent)
            guard (try? file.data.write(to: target)) != nil else { continue }
            CTFontManagerRegisterFontsForURL(target as CFURL, .process, nil)
        }
    }

    private static func descriptors(_ url: URL) -> [CTFontDescriptor] {
        (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor]) ?? []
    }

    /// Имя файла, не занятое другим шрифтом: «Font.ttf», «Font 2.ttf»…
    private static func freeURL(for name: String) -> URL {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension.lowercased()
        var url = folder.appending(path: name)
        var number = 2
        while FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            url = folder.appending(path: "\(base) \(number).\(ext)")
            number += 1
        }
        return url
    }
}
