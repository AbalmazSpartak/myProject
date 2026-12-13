import Foundation

/// Какое это приложение: LexiStream (ветка lexistream-dev) или Stream — только читалка (ветка stream).
/// В коде ветки различаются только этим файлом; остальное — настройки проекта: код приложения
/// (PRODUCT_BUNDLE_IDENTIFIER), имя под иконкой, метка сборки READER_APP (см. AppScope), Info.plist,
/// общая папка в *.entitlements и адрес ссылок в Info.plist. Сверку делает scripts/check_reader_plist.py
nonisolated enum AppBrand {
    /// Имя в текстах приложения и виджетов
    static let name = "LexiStream"
    /// Адрес ссылок (виджеты, Siri, Spotlight): lexistream://read/<id книги>. У двух приложений на одном iPhone
    /// адреса должны быть разными — иначе ссылку может открыть не то приложение
    static let urlScheme = "lexistream"
    /// Общая папка приложения и виджетов
    static let appGroupID = "group.com.personalteam.lexistream"
}
