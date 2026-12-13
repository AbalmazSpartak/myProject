import Foundation
import Observation

/// Куда открыть приложение извне: команды Siri и «Команд», поиск Spotlight.
/// Ссылки те же, что у виджетов (lexistream://…), разбирает их ContentView
@MainActor
@Observable
final class AppRoute {
    static let shared = AppRoute()

    /// Ссылка ждёт, пока её разберёт ContentView (команда могла прийти до того, как экран появился)
    var pending: URL?

    static let scheme = AppBrand.urlScheme

    static func read(_ id: UUID) -> URL { URL(string: "\(scheme)://read/\(id.uuidString)")! }
    /// Открыть книгу и сразу читать вслух с места, где остановились
    static func listen(_ id: UUID) -> URL { URL(string: "\(scheme)://listen/\(id.uuidString)")! }
    /// Повторение слов (карточки)
    static let review = URL(string: "\(scheme)://review")!

    /// Карточка слова: у слова нет своего номера — оно узнаётся по написанию и части речи
    static func word(english: String, partOfSpeech: String) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "word"
        components.queryItems = [URLQueryItem(name: "w", value: english), URLQueryItem(name: "p", value: partOfSpeech)]
        return components.url!
    }

    /// Написание и часть речи из ссылки на карточку слова
    static func wordKey(_ url: URL) -> (english: String, partOfSpeech: String)? {
        guard url.scheme == scheme, url.host == "word",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let english = items.first(where: { $0.name == "w" })?.value, !english.isEmpty else { return nil }
        return (english, items.first { $0.name == "p" }?.value ?? "")
    }
}
