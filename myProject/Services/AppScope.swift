import Foundation

/// Что входит в приложение. Первая версия для людей — читалка: библиотека, книги, перевод слова по нажатию,
/// закладки и заметки. Без озвучки книг (нейроголоса, живой голос, запись глав), без обучения, аккаунта и ИИ-подсказок.
/// Код всего этого остаётся — он только спрятан, вернуть: `releaseIsReader = false`.
///
/// Выпускная сборка (Release) — всегда читалка. Отладочная — как раньше, со всем; читалку в ней можно примерить:
/// Настройки → «Раздел разработчика» → «Как в выпуске: только читалка» (действует со следующего запуска).
/// Фоновый звук в Info.plist выпускной сборки тоже убран — у неё свой файл Info-Reader.plist
nonisolated enum AppScope {
    /// Выпуск = читалка без лишнего
    static let releaseIsReader = true
    /// Отладочная сборка: примерить читалку как в выпуске
    static let debugReaderKey = "debug_reader_release"

    static var isReaderApp: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: debugReaderKey)
        #else
        releaseIsReader
        #endif
    }

    /// Чтение книг вслух: нейроголоса, живой голос LibriVox, запись глав, плеер. Слово и предложение по кнопке
    /// произносит системный голос iOS — он остаётся
    static var hasVoice: Bool { !isReaderApp }
    /// Вход и синхронизация — синхронизации ещё нет, вход ничего не даёт
    static var hasAccount: Bool { !isReaderApp }
    /// Словарь из книги: 5000 частых слов книги с переводом — для обучения; переводить может ИИ на нашем сервере
    static var hasBookDictionary: Bool { !isReaderApp }

    /// Вызывается первым при запуске: читалка — те же настройки, что у «Только читалки» в Настройках, поэтому
    /// режимы, вкладки и тексты работают как в ней. ИИ-подсказки выключены (они и так выключены по умолчанию)
    @MainActor static func applyAtLaunch() {
        guard isReaderApp else { return }
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: AppMode.readerOnlyKey)
        defaults.set(false, forKey: AppMode.learningOnlyKey)
        defaults.set(AppMode.reading.rawValue, forKey: AppMode.storageKey)
        defaults.set(true, forKey: AppMode.chosenKey)
        defaults.set(false, forKey: AppMode.askKey)
        defaults.set(false, forKey: CloudContext.enabledKey)
    }
}
