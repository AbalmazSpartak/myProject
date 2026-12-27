import Foundation
import SwiftData

/// Что показать, когда приложение запускается заново (Настройки → «При запуске»): библиотеку (главную) или книгу,
/// которую сейчас читают, — ту, что в библиотеке в «Продолжить чтение». Из фона iOS и так возвращает то, что было открыто.
/// Пока только в Stream (решение пользователя 2026-12-18: «позже в остальные перенесем»); работает в режиме «Чтение»
enum LaunchScreen: String, CaseIterable, Identifiable {
    case home
    case book

    static let storageKey = "launch_screen"

    var id: Self { self }

    var title: String {
        switch self {
        case .home: String(localized: "Библиотеку")
        case .book: String(localized: "Читаемую книгу")
        }
    }

    /// То же одним словом — справа в строке «При запуске»
    var shortTitle: String {
        switch self {
        case .home: String(localized: "Библиотека")
        case .book: String(localized: "Последняя книга")
        }
    }

    static var current: LaunchScreen {
        UserDefaults.standard.string(forKey: storageKey).flatMap(LaunchScreen.init) ?? .home
    }

    /// Запуск разбирается один раз: перестройка приложения из Настроек (цвета, шрифты) книгу снова не откроет
    private static var isHandled = false

    static func takeLaunch() -> Bool {
        defer { isHandled = true }
        return !isHandled
    }

    /// Последняя открытая книга; если ни одну ещё не открывали — нет книги
    static func book(in context: ModelContext) -> Book? {
        var descriptor = FetchDescriptor<Book>(predicate: #Predicate { $0.lastOpenedAt != nil },
                                               sortBy: [SortDescriptor(\.lastOpenedAt, order: .reverse)])
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }
}
