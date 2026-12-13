#if DEBUG
import Foundation
import SwiftData

/// ВРЕМЕННО (тест многоголосой озвучки, 2026-12-03): запись глав, запущенная с компьютера —
/// devicectl device process launch … -debug_record_book <id книги> -debug_record_chapters 1,2,3.
/// Включает «Многоголосую озвучку» и пишет главы так же, как кнопка ⬇ в «Главах» на странице книги. Убрать после теста
enum DebugRecording {
    private static var started = false

    static func startIfAsked(in context: ModelContext) {
        let defaults = UserDefaults.standard
        guard !started, let idText = defaults.string(forKey: "debug_record_book"), let id = UUID(uuidString: idText) else { return }
        started = true
        let only = Set((defaults.string(forKey: "debug_record_chapters") ?? "").split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) })
        guard let book = try? context.fetch(FetchDescriptor<Book>(predicate: #Predicate { $0.id == id })).first else {
            DeviceLog.write("Запись с компьютера: книга \(idText) не найдена")
            return
        }
        defaults.set(true, forKey: NeuralVoice.multiVoiceKey)
        let data = book.chaptersData
        let title = book.title
        Task {
            let chapters = await Task.detached(priority: .userInitiated) {
                (try? JSONDecoder().decode([BookChapter].self, from: data)) ?? []
            }.value
            let language = BookLanguage.detect(chapters)
            DeviceLog.write("Запись с компьютера: «\(title)», язык \(language), главы \(only.sorted())")
            // -debug_record_fresh YES: эти главы записать заново (прежняя запись тем же голосом удаляется)
            if defaults.bool(forKey: "debug_record_fresh"), let voice = NeuralVoice.shared.bookVoice(language: language) {
                let key = AudiobookStore.currentKey(voice, title: title)
                for chapter in only { AudiobookStore.deleteChapter(book: id, key: key, index: chapter) }
                DeviceLog.write("Запись с компьютера: главы \(only.sorted()) удалены перед записью (\(key))")
            }
            AudiobookRecorder.shared.start(bookID: id, title: title, chaptersData: data, language: language,
                                           only: only.isEmpty ? nil : only)
            if AudiobookRecorder.shared.job == nil {
                DeviceLog.write("Запись с компьютера: не началась — нет нейроголоса для языка \(language) или уже идёт другая запись")
            }
        }
    }
}
#endif
