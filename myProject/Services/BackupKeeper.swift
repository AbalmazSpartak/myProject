import Foundation
import Observation
import SwiftData

/// Когда сделали последнюю копию и сколько она заняла
nonisolated enum BackupHistory {
    /// Секунды с 1970 года; 0 — копии ещё не делали
    static let dateKey = "backup_last_date"
    static let sizeKey = "backup_last_size"

    static func save(size: Int64, date: Date = Date()) {
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: dateKey)
        UserDefaults.standard.set(Int(size), forKey: sizeKey)
    }
}

/// Прочитанный файл копии. Страницы комиксов и сканов остаются в архиве, пока не согласятся восстановить
nonisolated struct BackupPackage: Sendable {
    let file: BackupFile
    /// Временная копия файла: доступ к исходному (iCloud Drive, Google Drive) закрывается сразу после выбора
    let source: URL
    var pages: [BackupArchive.Entry] = []
}

extension Backup {
    private nonisolated static var folder: URL { URL.temporaryDirectory.appending(path: "Backup", directoryHint: .isDirectory) }

    /// Пустая папка для новой работы: от прошлой в ней могло что-то остаться
    private nonisolated static func freshFolder() throws -> URL {
        clean()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    nonisolated static func clean() { try? FileManager.default.removeItem(at: folder) }

    /// Страницы комикса или скана на диске; nil — это обычная книга или файла нет
    static func pagesFile(of book: Book) -> URL? {
        guard book.isComic else { return nil }
        return [ComicStore.archive(book: book.id), ComicStore.scan(book: book.id)]
            .first { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    }

    /// Готовый файл копии: со страницами — архив, без них — один JSON, как раньше
    nonisolated static func write(_ backup: BackupFile, pages: [UUID: URL], name: String) throws -> URL {
        let folder = try freshFolder()
        let json = try encode(backup)
        guard !pages.isEmpty else {
            let url = folder.appending(path: name + ".json")
            try json.write(to: url, options: .atomic)
            return url
        }
        let url = folder.appending(path: name + ".zip")
        try BackupArchive.write([(BackupArchive.jsonName, .data(json))] + pages.map { book, file in
            (BackupArchive.pagesName(book: book, isScan: file.pathExtension == "pdf"), .file(file))
        }, to: url)
        return url
    }

    /// Файл, выбранный в «Файлах»: копия с любыми страницами или без них
    nonisolated static func read(_ url: URL) throws -> BackupPackage {
        let isAccessing = url.startAccessingSecurityScopedResource()
        defer { if isAccessing { url.stopAccessingSecurityScopedResource() } }
        let copy = try freshFolder().appending(path: "copy")
        // Через координатор: файл из iCloud Drive, которого ещё нет на iPhone, сначала скачается
        var failure: NSError?
        var result: Result<Void, any Error> = .success(())
        NSFileCoordinator().coordinate(readingItemAt: url, error: &failure) { file in
            result = Result { try FileManager.default.copyItem(at: file, to: copy) }
        }
        if let failure { throw failure }
        try result.get()
        guard BackupArchive.isArchive(copy) else {
            return BackupPackage(file: try decode(Data(contentsOf: copy)), source: copy)
        }
        guard let entries = try? BackupArchive.entries(of: copy), let json = entries.first(where: { $0.name == BackupArchive.jsonName }) else {
            throw BackupError.unreadable
        }
        return BackupPackage(file: try decode(BackupArchive.data(json, of: copy)), source: copy, pages: entries.filter { BackupArchive.pages($0.name) != nil })
    }

    /// Страницы сначала распаковываются рядом: не хватило места или файл повреждён — данные на iPhone ещё не тронуты
    static func restore(_ package: BackupPackage, context: ModelContext) async throws {
        let books = Set(package.file.books.map(\.id))
        let pages = package.pages.filter { BackupArchive.pages($0.name).map { books.contains($0.book) } ?? false }
        let folder = Self.folder.appending(path: "pages", directoryHint: .isDirectory)
        if !pages.isEmpty {
            try await Task.detached(priority: .userInitiated) {
                let size = pages.reduce(0) { $0 + Int64($1.size) }
                guard hasRoom(for: size) else { throw BackupError.noRoom }
                for entry in pages { try BackupArchive.extract(entry, of: package.source, to: folder.appending(path: entry.name)) }
            }.value
        }
        try await restore(package.file, context: context)
        for entry in pages {
            if let book = BackupArchive.pages(entry.name)?.book { ComicStore.save(folder.appending(path: entry.name), book: book) }
        }
    }
}

/// Создание копии и восстановление из неё. Живёт отдельно от экрана: после восстановления приложение может перестроиться
/// (вернулись стиль и цвета), и экран откроется заново
@MainActor
@Observable
final class BackupKeeper {
    static let shared = BackupKeeper()

    enum Work { case making, reading, restoring }

    private(set) var work: Work?
    /// Файл готов — ждёт, куда его сохранят
    private(set) var ready: URL?
    /// Копия прочитана — ждёт согласия заменить данные
    private(set) var pending: BackupPackage?
    var message: String?
    /// Копия сменила вид приложения — оно строится заново, и прежний экран ещё живёт рядом с новым. Спрашивает тот, что появился последним
    private(set) var screen: UUID?

    private init() {}

    func appeared(_ screen: UUID) { self.screen = screen }

    // MARK: - Создание

    /// withPages — вместе со страницами комиксов и сканов
    func make(context: ModelContext, withPages: Bool) {
        guard work == nil else { return }
        work = .making
        Task {
            defer { work = nil }
            // Данные собираются на главном потоке — сначала пусть покажется индикатор
            try? await Task.sleep(for: .milliseconds(60))
            let backup = Backup.make(context: context, includeMedia: true)
            var pages: [UUID: URL] = [:]
            if withPages {
                for book in (try? context.fetch(FetchDescriptor<Book>())) ?? [] { pages[book.id] = Backup.pagesFile(of: book) }
            }
            let name = Backup.fileName()
            do {
                ready = try await Task.detached(priority: .userInitiated) { [pages] in try Backup.write(backup, pages: pages, name: name) }.value
            } catch BackupArchive.Failure.tooLarge {
                message = String(localized: "Страницы комиксов и сканов занимают больше 4 ГБ, в один файл они не помещаются. Выключите их и создайте копию ещё раз.")
            } catch {
                message = String(localized: "Копия не создалась: \(error.localizedDescription)")
            }
            if ready == nil { Backup.clean() }
        }
    }

    /// Файл сохранили в «Файлы»
    func saved(_ result: Result<URL, any Error>) {
        switch result {
        case .success:
            if let ready { BackupHistory.save(size: StorageUsage.size(of: ready)) }
            message = String(localized: "Копия сохранена.")
        case .failure(let error):
            message = String(localized: "Копия не сохранилась: \(error.localizedDescription)")
        }
        forgetReady()
    }

    /// Передумали выбирать, куда сохранить
    func forgetReady() {
        ready = nil
        Backup.clean()
    }

    // MARK: - Восстановление

    func read(_ url: URL) {
        guard work == nil else { return }
        work = .reading
        Task {
            defer { work = nil }
            do {
                pending = try await Task.detached(priority: .userInitiated) { try Backup.read(url) }.value
            } catch {
                message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                Backup.clean()
            }
        }
    }

    /// Отказались. Согласились — копия уже взята в работу, и её файл ещё нужен
    func forgetPending() {
        guard pending != nil else { return }
        pending = nil
        Backup.clean()
    }

    func restore(context: ModelContext) {
        guard let package = pending, work == nil else { return }
        pending = nil
        work = .restoring
        Task {
            defer { work = nil }
            do {
                try await Backup.restore(package, context: context)
                // Приложение строится заново — окно «Готово» пропало бы вместе с прежним экраном
                if SettingsReturn.opensBackup { try? await Task.sleep(for: .seconds(1)) }
                message = String(localized: "Готово: \(package.file.summary).")
            } catch {
                message = String(localized: "Не получилось восстановить: \(error.localizedDescription). Данные не изменились.")
            }
            Backup.clean()
            StorageMeter.shared.refresh(context.container)
        }
    }
}
