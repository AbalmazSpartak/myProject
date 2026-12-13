import Foundation
import ObjectiveC

/// Язык интерфейса внутри приложения (Stream, Настройки → «Язык приложения»): как в системе, русский или английский.
/// Меняется сразу, без перезапуска: Bundle.main подменяется на папку нужного языка (.lproj), а корень приложения
/// строится заново (.id в MyApp). Язык телефона не трогаем: по нему переводятся слова из книг (TranslationTarget)
nonisolated enum AppLanguage {
    static let storageKey = "app_language"

    /// "" — как в системе; иначе код языка ("ru", "en")
    static var stored: String { UserDefaults.standard.string(forKey: storageKey) ?? "" }

    /// Варианты: названия языков — на самих языках, как в iOS
    static let choices: [(code: String, title: String)] = [("ru", "Русский"), ("en", "English")]

    /// Включить сохранённый язык — при запуске, до первых экранов
    static func applyAtLaunch() {
        LanguageBundle.install()
        LanguageBundle.override = bundle(for: stored)
    }

    /// Сменить язык: сначала подменяем строки, потом сохраняем — сохранение перестраивает приложение
    static func set(_ code: String) {
        LanguageBundle.install()
        LanguageBundle.override = bundle(for: code)
        UserDefaults.standard.set(code, forKey: storageKey)
    }

    /// Даты и числа — на языке интерфейса; «как в системе» — nil
    static var locale: Locale? {
        switch stored {
        case "en": Locale(identifier: "en_US")
        case "ru": Locale(identifier: "ru_RU")
        default: nil
        }
    }

    /// Для форматирования в коде (названия языков, числа): язык интерфейса, иначе системный
    static var displayLocale: Locale { locale ?? .current }

    private static func bundle(for code: String) -> Bundle? {
        guard !code.isEmpty, let path = Bundle.main.path(forResource: code, ofType: "lproj") else { return nil }
        return Bundle(path: path)
    }
}

/// Bundle.main с подменой строк: если выбран язык в приложении, строки берутся из его .lproj
private nonisolated final class LanguageBundle: Bundle, @unchecked Sendable {
    /// Меняется только с главного потока (запуск, Настройки); читается при отрисовке
    nonisolated(unsafe) static var override: Bundle?

    private static let installed: Void = { object_setClass(Bundle.main, LanguageBundle.self) }()
    static func install() { _ = installed }

    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        if let override = Self.override {
            return override.localizedString(forKey: key, value: value, table: tableName)
        }
        return super.localizedString(forKey: key, value: value, table: tableName)
    }
}
