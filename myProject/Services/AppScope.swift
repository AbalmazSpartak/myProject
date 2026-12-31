import Foundation

/// Что входит в приложение. Stream (ветка stream) — читалка с озвучкой книг: библиотека, книги, перевод выделением,
/// закладки и заметки, чтение вслух (как в LexiStream, с 2026-12-16). Без обучения, аккаунта и ИИ-подсказок.
/// Код всего этого остаётся — он только спрятан.
///
/// Решает метка сборки READER_APP (SWIFT_ACTIVE_COMPILATION_CONDITIONS в настройках проекта): она стоит только
/// в ветке stream, в отладочной и выпускной сборке. В LexiStream (ветка lexistream-dev) метки нет — всё как было.
/// Обе сборки Stream берут Info.plist с фоновым звуком (книга читается и с заблокированным экраном). Имя и адреса — в AppBrand
nonisolated enum AppScope {
    static var isReaderApp: Bool {
        #if READER_APP
        true
        #else
        false
        #endif
    }

    /// Чтение книг вслух: нейроголоса, живой голос LibriVox, аудиокниги, запись глав, плеер. Есть в обоих
    /// приложениях: в Stream озвучку вернули 2026-12-16 (решение пользователя: «всю озвучку как в LexiStream»)
    static var hasVoice: Bool { true }
    /// Вход и синхронизация — синхронизации ещё нет, вход ничего не даёт
    static var hasAccount: Bool { !isReaderApp }
    /// Словарь из книги: 5000 частых слов книги с переводом — для обучения; переводить может ИИ на нашем сервере
    static var hasBookDictionary: Bool { !isReaderApp }
    /// Слова в свои словари («В словарь «книга»» в карточке слова), их карточки из поиска iPhone. В Stream словаря нет —
    /// собранные слова негде смотреть, а карточка слова отправляет сообщения об ошибках на наш сервер и грузит картинки
    static var hasWordLists: Bool { !isReaderApp }
    /// Карточка слова по нажатию (перевод, «Как читать», предложение). В Stream её нет (решение пользователя 2026-12-13):
    /// нажатие на слово ничего не открывает; перевести можно выделением — панель «Перевести / Google / Толкование»
    static var hasWordCard: Bool { !isReaderApp }
    /// Кот в домике в Библиотеке и Читалке (позже — вопросы по книге коту, через ИИ). В Stream его нет
    static var hasCat: Bool { !isReaderApp }
    /// Помощник по книге: читатель подключает свой ИИ (Claude, DeepSeek или другой) своим ключом. Пока только в Stream
    static var hasAssistant: Bool { isReaderApp }
    /// «Мой уровень» английского в Настройках. В Stream его нет (решение пользователя 2026-12-13)
    static var hasLevelInSettings: Bool { !isReaderApp }
    /// Уровень книги (A1–C2) на её странице и окно «Уровень книги». В Stream его нет (решение пользователя 2026-12-29)
    static var hasBookLevel: Bool { !isReaderApp }
    /// «Язык приложения» в Настройках: английский интерфейс есть только у Stream (у LexiStream каталога строк нет)
    static var hasLanguageSwitch: Bool { isReaderApp }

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
