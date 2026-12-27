import Foundation
import Observation
import SwiftData

/// Что занимает место на iPhone: голоса, «Живой голос», записанные главы и сами книги. Размеры — по файлам, считаются в фоне
nonisolated struct StorageUsage: Equatable, Sendable {
    /// Скачанный голос
    struct Voice: Equatable, Identifiable, Sendable {
        enum Kind: Hashable, Sendable {
            case kokoro
            /// «Лёгкая версия Kokoro» — на процессоре
            case kokoroLight
            case piper(language: String)
        }

        let kind: Kind
        let bytes: Int64
        var id: Kind { kind }
    }

    /// Доля одной книги; книги в библиотеке может уже не быть, а файлы остались
    struct Share: Equatable, Identifiable, Sendable {
        let id: UUID
        let bytes: Int64
        /// Сколько глав скачано или записано
        var chapters = 0
    }

    /// Страховочная копия, сделанная перед восстановлением (Backup)
    struct SafetyCopy: Equatable, Identifiable, Sendable {
        let url: URL
        let bytes: Int64
        let date: Date
        var id: URL { url }
    }

    var voices: [Voice] = []
    var live: [Share] = []
    var recorded: [Share] = []
    var books: [Share] = []
    var copies: [SafetyCopy] = []

    var voicesBytes: Int64 { voices.reduce(0) { $0 + $1.bytes } }
    var liveBytes: Int64 { live.reduce(0) { $0 + $1.bytes } }
    var recordedBytes: Int64 { recorded.reduce(0) { $0 + $1.bytes } }
    var booksBytes: Int64 { books.reduce(0) { $0 + $1.bytes } }
    var copiesBytes: Int64 { copies.reduce(0) { $0 + $1.bytes } }
    var total: Int64 { voicesBytes + liveBytes + recordedBytes + booksBytes + copiesBytes }

    // MARK: - Подсчёт

    static func size(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isDirectoryKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
        guard values.isDirectory == true else { return Int64(values.fileSize ?? 0) }
        guard let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in files { total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return total
    }

    static func measureVoices() -> [Voice] {
        var voices: [Voice] = []
        func add(_ kind: Voice.Kind, _ folders: [URL]) {
            let bytes = folders.reduce(0) { $0 + size(of: $1) }
            if bytes > 0 { voices.append(Voice(kind: kind, bytes: bytes)) }
        }
        if KokoroML.isInstalled { add(.kokoro, KokoroML.modelFolders) }
        if NeuralVoice.isInstalled { add(.kokoroLight, [NeuralVoice.modelFolder]) }
        for voice in NeuralVoice.PiperVoice.allCases where NeuralVoice.installedPiper(language: voice.language) == voice {
            add(.piper(language: voice.language), [NeuralVoice.root.appendingPathComponent(voice.folder, isDirectory: true)])
        }
        return voices
    }

    /// Папки книг: имя папки — номер книги
    private static func shares(in root: URL, chapters: (UUID) -> Int) -> [Share] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { folder in
            guard let id = UUID(uuidString: folder.lastPathComponent) else { return nil }
            let share = Share(id: id, bytes: size(of: folder), chapters: chapters(id))
            // Чтеца выбрали, но ничего не скачали — это не место
            return share.chapters > 0 || share.bytes > 1_000_000 ? share : nil
        }
        .sorted { $0.bytes > $1.bytes }
    }

    static func measureLive() -> [Share] {
        shares(in: LiveAudioStore.root) { id in
            LiveAudioStore.audiobook(book: id).map { LiveAudioStore.downloadedCount(book: id, audiobook: $0) } ?? 0
        }
    }

    static func measureRecorded() -> [Share] {
        shares(in: AudiobookStore.root) { AudiobookStore.summary(book: $0)?.chapters ?? 0 }
    }

    static func measureCopies() -> [SafetyCopy] {
        Backup.safetyCopies.map { url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return SafetyCopy(url: url, bytes: Int64(values?.fileSize ?? 0), date: values?.contentModificationDate ?? .distantPast)
        }
        .sorted { $0.date > $1.date }
    }

    /// Текст, обложка и пометки лежат в базе, картинки, шрифт и страницы сканов — файлами рядом.
    /// Файлы, чьих книг в библиотеке нет, — тоже: их видно и можно удалить
    static func measureBooks(in container: ModelContainer) -> [Share] {
        let ids = ((try? ModelContext(container).fetch(FetchDescriptor<Book>())) ?? []).map(\.id)
        return books(ids, in: container) + leftovers(besides: Set(ids))
    }

    private static func leftovers(besides ids: Set<UUID>) -> [Share] {
        var sizes: [UUID: Int64] = [:]
        for root in [BookFigureStore.root, BookFontStore.root, ComicStore.root] {
            for url in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
                guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent), !ids.contains(id) else { continue }
                sizes[id, default: 0] += size(of: url)
            }
        }
        return sizes.filter { $0.value > 0 }.map { Share(id: $0.key, bytes: $0.value) }.sorted { $0.bytes > $1.bytes }
    }

    private static func books(_ ids: [UUID], in container: ModelContainer) -> [Share] {
        ids.compactMap { id -> Share? in
            // Каждая книга — своим контекстом: её текст на мегабайты сразу освобождается
            var descriptor = FetchDescriptor<Book>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            guard let book = try? ModelContext(container).fetch(descriptor).first else { return nil }
            let parts = [book.chaptersData, book.coverData, book.translationData, book.alignmentData, book.bookmarksData, book.notesData, book.inkData]
            let text = parts.reduce(0) { $0 + Int64($1?.count ?? 0) }
            let files = [BookFigureStore.folder(book: id), BookFontStore.folder(book: id), ComicStore.archive(book: id), ComicStore.scan(book: id)]
            return Share(id: id, bytes: files.reduce(text) { $0 + size(of: $1) })
        }
        .sorted { $0.bytes > $1.bytes }
    }
}

/// Размеры для «Места на iPhone», «Озвучки» и строки в «Профиле». Прежние видны, пока считаются новые
@MainActor
@Observable
final class StorageMeter {
    static let shared = StorageMeter()

    /// nil — ещё не считали
    private(set) var usage: StorageUsage?
    @ObservationIgnored private var task: Task<Void, Never>?

    func refresh(_ container: ModelContainer) {
        task?.cancel()
        task = Task {
            async let voices = Task.detached(priority: .utility) { StorageUsage.measureVoices() }.value
            async let live = Task.detached(priority: .utility) { StorageUsage.measureLive() }.value
            async let recorded = Task.detached(priority: .utility) { StorageUsage.measureRecorded() }.value
            async let books = Task.detached(priority: .utility) { StorageUsage.measureBooks(in: container) }.value
            async let copies = Task.detached(priority: .utility) { StorageUsage.measureCopies() }.value
            let usage = await StorageUsage(voices: voices, live: live, recorded: recorded, books: books, copies: copies)
            guard !Task.isCancelled else { return }
            self.usage = usage
        }
    }
}
