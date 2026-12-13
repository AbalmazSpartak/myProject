import Foundation

/// Язык интерфейса внутри приложения (Stream, Настройки → «Язык приложения»): как в системе, русский или английский.
/// Так же, как iOS меняет язык одного приложения (Настройки iPhone → приложение → Язык): выбор пишется в AppleLanguages
/// этого приложения и действует со следующего запуска — тогда переводится всё: SwiftUI, String(localized:), даты, системные окна.
/// Подмена строк «на лету» на iPhone с iOS 18 не доставала до текста SwiftUI — половина экрана оставалась русской.
/// Язык телефона запоминается до смены: по нему переводятся слова из книг (TranslationTarget)
nonisolated enum AppLanguage {
    static let storageKey = "app_language"
    private static let appleLanguagesKey = "AppleLanguages"
    /// Языки телефона на момент выбора своего языка (после выбора Locale.preferredLanguages отдаёт выбранный)
    private static let phoneLanguagesKey = "app_language_phone_languages"

    /// "" — как в системе; иначе код языка ("ru", "en")
    static var stored: String { UserDefaults.standard.string(forKey: storageKey) ?? "" }

    /// Варианты: названия языков — на самих языках, как в iOS
    static let choices: [(code: String, title: String)] = [("ru", "Русский"), ("en", "English")]

    /// Выбор при запуске: «как в системе» после своего языка тоже требует перезапуска
    private static let launchedWith = stored

    /// Приложение сейчас не на выбранном языке — нужен перезапуск
    static var needsRestart: Bool {
        if stored.isEmpty { return !launchedWith.isEmpty }
        return Bundle.main.preferredLocalizations.first != stored
    }

    /// При запуске, до первых экранов: запомнить выбор; выбор из прошлой версии (без AppleLanguages) — дописать
    static func applyAtLaunch() {
        _ = launchedWith
        if !stored.isEmpty, UserDefaults.standard.stringArray(forKey: appleLanguagesKey)?.first != stored {
            set(stored)
        }
    }

    static func set(_ code: String) {
        let defaults = UserDefaults.standard
        if code.isEmpty {
            defaults.removeObject(forKey: appleLanguagesKey)
            defaults.removeObject(forKey: phoneLanguagesKey)
        } else {
            if defaults.stringArray(forKey: phoneLanguagesKey) == nil {
                defaults.set(Locale.preferredLanguages, forKey: phoneLanguagesKey)
            }
            defaults.set([code], forKey: appleLanguagesKey)
        }
        defaults.set(code, forKey: storageKey)
    }

    /// Языки телефона, а не приложения: при своём языке приложения — запомненные до выбора
    static var phoneLanguages: [String] {
        UserDefaults.standard.stringArray(forKey: phoneLanguagesKey) ?? Locale.preferredLanguages
    }

    /// Для форматирования в коде (названия языков, числа) — язык, на котором приложение запущено
    static var displayLocale: Locale { .current }
}
