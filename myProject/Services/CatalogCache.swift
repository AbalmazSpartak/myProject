import Foundation
import CryptoKit

/// Ответы каталогов (поиск Gutenberg, записи LibriVox) и обложки — на диске, в папке кэша.
/// Каталог открывается сразу, а без интернета показывает последнее найденное. iOS может очистить папку сама,
/// когда мало места, — тогда всё просто скачается заново
nonisolated enum CatalogCache {
    /// Свежий ответ — без запроса в сеть; старше — спрашиваем сеть, а не ответила — отдаём старый
    static let freshAge: TimeInterval = 24 * 60 * 60
    /// Файлы старше месяца удаляются, чтобы папка не росла годами (нужная обложка просто скачается заново)
    static let keepAge: TimeInterval = 30 * 24 * 60 * 60

    static var folder: URL { URL.cachesDirectory.appending(path: "Catalog", directoryHint: .isDirectory) }

    static func file(_ key: String, in folder: URL) -> URL {
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appending(path: name)
    }

    /// Сохранённый ответ и его возраст в секундах; nil — не сохраняли
    static func read(_ key: String, in folder: URL = folder, now: Date = Date()) -> (data: Data, age: TimeInterval)? {
        let url = file(key, in: folder)
        guard let data = try? Data(contentsOf: url),
              let saved = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
        return (data, now.timeIntervalSince(saved))
    }

    static func write(_ data: Data, key: String, in folder: URL = folder) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file(key, in: folder), options: .atomic)
        removeOld(in: folder)
    }

    /// Раз за запуск: удалить файлы старше keepAge
    private static let cleanup = OnceFlag()
    private static func removeOld(in folder: URL) {
        guard cleanup.claim() else { return }
        let manager = FileManager.default
        let files = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let limit = Date().addingTimeInterval(-keepAge)
        for url in files {
            let saved = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if saved < limit { try? manager.removeItem(at: url) }
        }
    }

    /// Свежий сохранённый ответ — сразу; иначе сеть, и ответ сохраняется; сеть не ответила — старый ответ, если он есть
    static func fetch(_ key: String, in folder: URL = folder, network: () async throws -> Data) async throws -> Data {
        let saved = read(key, in: folder)
        if let saved, saved.age < freshAge { return saved.data }
        do {
            let data = try await network()
            write(data, key: key, in: folder)
            return data
        } catch {
            if let saved { return saved.data }
            throw error
        }
    }
}

/// Флажок «уже было» для разовых дел из любого потока
nonisolated final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    /// true — только при первом вызове
    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
