#if DEBUG
import Foundation
import SwiftData
import UIKit

/// Проверка записи глав в фоне, запуск с компьютера: -debug_record_test <id книги> -debug_record_chapters 3,4
/// -debug_record_seconds 150. С -debug_record_silent YES в фоне играет тишина — как будто идёт чтение вслух, и iOS
/// приложение не усыпляет; с -debug_record_nopace YES — без отдыха (BackgroundPace). Берёт только главы, которых ещё нет
/// в записи, и в конце удаляет сделанное; закрыла iOS посреди проверки — удалит при следующем запуске проверки.
/// Настройку «Многоголосая озвучка» не меняет
enum DebugBackgroundRecording {
    private static var started = false
    private static let madeKey = "debug_record_test_made"

    static func startIfAsked(in context: ModelContext) {
        let defaults = UserDefaults.standard
        guard !started, let idText = defaults.string(forKey: "debug_record_test"), let id = UUID(uuidString: idText),
              let book = try? context.fetch(FetchDescriptor<Book>(predicate: #Predicate { $0.id == id })).first,
              let voice = NeuralVoice.shared.bookVoice(language: BookLanguage.english) else { return }
        started = true
        let title = book.title
        let data = book.chaptersData
        let key = AudiobookStore.currentKey(voice, title: title)
        let wanted = (defaults.string(forKey: "debug_record_chapters") ?? "").split(separator: ",").compactMap { Int($0) }
        let seconds = max(defaults.double(forKey: "debug_record_seconds"), 30)
        Task {
            clean(book: id)
            let chapters = Set(wanted.filter {
                !AudiobookStore.hasChapter(book: id, key: key, index: $0) && !AudiobookStore.hasDraft(book: id, key: key, index: $0)
            })
            guard !chapters.isEmpty else { return DeviceLog.write("Проверка записи: конец — все главы уже записаны") }
            _ = try? await KokoroML.shared.synthesize("Hello.", voice: "af_heart", speed: 1)
            defaults.set(chapters.map { "\(key)|\($0)" }, forKey: madeKey)
            let keeper = defaults.bool(forKey: "debug_record_silent") ? SilentKeeper() : nil
            keeper?.start()
            let recorder = AudiobookRecorder.shared
            recorder.start(bookID: id, title: title, chaptersData: data, language: BookLanguage.english, only: chapters)
            DeviceLog.write("Проверка записи: начало, главы \(chapters.sorted()), голос \(key)")
            let began = Date()
            var cpu = BackgroundPace.cpuSeconds()
            var last = began
            while Date().timeIntervalSince(began) < seconds, recorder.job != nil {
                try? await Task.sleep(for: .seconds(10))
                let now = Date()
                let used = BackgroundPace.cpuSeconds()
                let state = switch UIApplication.shared.applicationState {
                case .active: "на экране"
                case .background: "в фоне"
                default: "неактивно"
                }
                DeviceLog.write(String(format: "Проверка записи: %.0f с, %@, глава %d, готово %.1f%%, процессор %.0f%% за %.0f с, %@",
                                       now.timeIntervalSince(began), state, recorder.job?.chapter ?? -1,
                                       (recorder.job?.fraction ?? 1) * 100, (used - cpu) / now.timeIntervalSince(last) * 100,
                                       now.timeIntervalSince(last), PhoneState.summary))
                cpu = used
                last = now
            }
            let failure = recorder.failure?.text
            recorder.cancel()
            while recorder.job != nil { try? await Task.sleep(for: .milliseconds(200)) }
            keeper?.stop()
            clean(book: id)
            DeviceLog.write("Проверка записи: конец, \(failure ?? "без ошибок"); пробная запись удалена")
        }
    }

    /// Удалить только то, что записала проверка (главы, которых до неё не было)
    private static func clean(book: UUID) {
        for item in UserDefaults.standard.stringArray(forKey: madeKey) ?? [] {
            let parts = item.split(separator: "|")
            guard parts.count == 2, let index = Int(parts[1]) else { continue }
            AudiobookStore.deleteChapter(book: book, key: String(parts[0]), index: index)
        }
        UserDefaults.standard.removeObject(forKey: madeKey)
    }
}
#endif
