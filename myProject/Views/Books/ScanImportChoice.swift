import UIKit

/// Скан PDF без текста при добавлении: открыть страницы как фото (сразу, как комикс) или распознать текст (OCR, схемы картинками).
/// Окно — поверх всего, что открыто (библиотека, браузер, каталог), поэтому любой способ добавить книгу спрашивает одинаково
enum ScanImportChoice {
    nonisolated enum Mode {
        case pages, text
    }

    /// nil — передумали (Отмена). Не PDF и PDF с текстом — без вопроса, .text
    static func ask(_ url: URL) async -> Mode? {
        guard url.pathExtension.lowercased() == "pdf" else { return .text }
        guard await Task.detached(priority: .userInitiated, operation: { PDFBook.isScan(url) }).value else { return .text }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(
                title: String(localized: "Скан без текста"),
                message: String(localized: "В этом PDF только картинки страниц.\n\nКак фото — откроется сразу: листать и увеличивать, как бумажную книгу.\n\nРаспознать текст — книгу можно озвучивать, переводить и искать, схемы и таблицы останутся картинками. Большая книга распознаётся несколько минут."),
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "Страницы как фото"), style: .default) { _ in
                continuation.resume(returning: .pages)
            })
            alert.addAction(UIAlertAction(title: String(localized: "Распознать текст"), style: .default) { _ in
                continuation.resume(returning: .text)
            })
            alert.addAction(UIAlertAction(title: String(localized: "Отмена"), style: .cancel) { _ in
                continuation.resume(returning: nil)
            })
            guard let top = topController() else {
                continuation.resume(returning: .text)
                return
            }
            top.present(alert, animated: true)
        }
    }

    private static func topController() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard var top = (windows.first(where: \.isKeyWindow) ?? windows.first)?.rootViewController else { return nil }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}
