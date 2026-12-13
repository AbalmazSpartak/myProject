import Foundation

/// На какой язык переводить слова и фразы из книг.
/// LexiStream — всегда на русский (решение пользователя 2026-12-13): словарь приложения русский.
/// Stream — на язык телефона: немцу на немецкий; русский телефон — как в LexiStream, со словарём приложения
nonisolated enum TranslationTarget {
    /// Код языка перевода: "ru", "de", "en"…
    static var code: String {
        AppScope.isReaderApp ? phoneLanguage : "ru"
    }

    static var language: Locale.Language { Locale.Language(identifier: code) }

    /// Встроенный словарь приложения (words.csv) — русский: показывать его переводы можно только при переводе на русский
    static var usesAppDictionary: Bool { code == "ru" }

    /// Есть ли куда переводить английский текст: при английском языке телефона переводить нечего — остаётся «Толкование»
    static var canTranslateEnglish: Bool { code != "en" }

    /// Первый язык из настроек iPhone (или выбранный для этого приложения в Настройках → Stream → Язык)
    private static var phoneLanguage: String {
        let identifier = AppLanguage.phoneLanguages.first ?? "en"
        return Locale(identifier: identifier).language.languageCode?.identifier ?? "en"
    }
}
