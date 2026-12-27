import SwiftUI
import SwiftData

/// Новые цвета применяются перестройкой всего приложения: отметка «вернуться» — после неё снова открыты «Профиль» и Настройки
enum SettingsReturn {
    static var isPending = false
    /// Перестройку вызвал экран «Оформление» — после Настроек открыть и его
    static var opensAppearance = false
    /// …а в нём — «Шрифты» (перестройку вызвал выбор шрифтов)
    static var opensFonts = false
    /// Stream: …или «Свои цвета», и какую часть «Оформления» показать; перестройку после восстановления вызвала «Резервная копия»
    static var opensColors = false
    static var lookPart: LookSettingsView.Part?
    static var opensBackup = false

    /// Профиль появился — открыть Настройки, если их закрыла перестройка
    static func consume() -> Bool {
        defer { isPending = false }
        return isPending
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    
    @Bindable var profile: UserProfile
    
    @AppStorage(AppMode.storageKey) private var mode = AppMode.learning
    @AppStorage(AppMode.askKey) private var asksMode = false
    @AppStorage(AppMode.readerOnlyKey) private var readerOnly = false
    @AppStorage(AppMode.learningOnlyKey) private var learningOnly = false
    @AppStorage(BookPersonalFit.levelKey) private var readerLevel = ""
    @AppStorage(AppLanguage.storageKey) private var appLanguage = ""
    @AppStorage(LaunchScreen.storageKey) private var launchScreen = LaunchScreen.home
    @State private var askRestart = false
    /// После перестройки из «Оформления» — сразу открыть его снова
    @State private var showAppearance = false
    @State private var showDeveloper = false

    @AppStorage(DailyReminder.enabledKey) private var reminderEnabled = false
    @AppStorage(DailyReminder.timeKey) private var reminderTime = DailyReminder.defaultTime
    /// Пользователь запретил уведомления — подсказываем, где их включить
    @State private var notificationsDenied = false

    /// Заголовок раздела по холсту: мелкие прописные, приглушённые
    static func header(_ text: String) -> some View {
        Text(text.uppercased())
            .tracking(0.5)
            .scaledFont(size: 12, weight: .semibold)
            .foregroundStyle(Color.brandMuted)
            .textCase(nil)
    }

    /// Строка-ссылка со значком основного цвета
    private func link(_ title: String, systemImage: String) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(Color.brandTint)
        }
    }

    /// Обучение: перевод, подход, словари, перевод слов из книг — на отдельном экране
    @ViewBuilder
    private var learningLink: some View {
        Section {
            NavigationLink {
                LearningSettingsView()
            } label: {
                link(String(localized: "Обучение"), systemImage: "graduationcap")
            }
        } footer: {
            Text("Раздел, где вы настраиваете занятия: направление перевода, размер подхода, словари, перевод слов из книг.")
                .textSelection(.enabled)
        }
    }

    /// Озвучка и нейросетевой голос — на отдельном экране
    @ViewBuilder
    private var speechLink: some View {
        Section {
            NavigationLink {
                SpeechSettingsView(mode: mode)
            } label: {
                link(String(localized: "Озвучка"), systemImage: "speaker.wave.2")
            }
        } footer: {
            Text("Раздел, где вы настраиваете, как приложение произносит слова и читает книги вслух.")
                .textSelection(.enabled)
        }
    }

    /// Как пользуюсь: читаю и учу слова / только читаю / только учу
    private enum Usage: String, CaseIterable, Identifiable {
        case both, reader, learning
        var id: String { rawValue }
        var title: String {
            switch self {
            case .both: String(localized: "Читаю и учу")
            case .reader: String(localized: "Читаю")
            case .learning: String(localized: "Учу")
            }
        }
    }

    private var usage: Binding<Usage> {
        Binding(
            get: { readerOnly ? .reader : (learningOnly ? .learning : .both) },
            set: { value in
                // «Обучение» ↔ читалка — приложение перестраивается целиком; после этого снова открыть Настройки.
                // Без перестройки («Учу» ↔ «Читаю и учу») отметку не ставим — иначе Настройки откроются сами позже
                let before = AppMode.current
                let after: AppMode = value == .reader ? .reading : (value == .learning ? .learning : mode)
                if before != after { SettingsReturn.isPending = true }
                readerOnly = value == .reader
                learningOnly = value == .learning
                if value == .reader { mode = .reading }
                if value == .learning { mode = .learning }
            }
        )
    }

    /// Выбор режима приложения
    @ViewBuilder
    private var modeSection: some View {
        Section {
            if AppDesign.isSketch {
                SketchTabs(items: Usage.allCases, title: \.title, selection: usage)
            } else {
                Picker("Как пользуюсь", selection: usage) {
                    ForEach(Usage.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            if !readerOnly && !learningOnly {
                Toggle("Спрашивать при запуске", isOn: $asksMode)
            }
        } header: {
            Self.header(String(localized: "Режим"))
        } footer: {
            Text(readerOnly
                 ? "Приложение работает как читалка: библиотека, аудио и закладки. Обучение и переключатель режимов скрыты, слова и прогресс сохраняются."
                 : learningOnly
                 ? "Слова, практика и словарь, без читалки и переключателя режимов. Книги и закладки сохраняются."
                 : asksMode
                 ? "При каждом запуске приложение спросит, как вы хотите пользоваться."
                 : "Читалка и обучение вместе: режимы переключаются сверху.")
                .textSelection(.enabled)
        }
    }

    /// Что открыть при запуске: библиотеку или книгу, которую читаете (LaunchScreen). Только в «Чтении»
    private var launchSection: some View {
        Section {
            Picker("Открывать", selection: $launchScreen) {
                ForEach(LaunchScreen.allCases) { Text($0.title).tag($0) }
            }
        } header: {
            Self.header(String(localized: "При запуске"))
        } footer: {
            Text("Книга — та, что в «Библиотеке» в «Продолжить чтение»: откроется там, где вы остановились, а закроете — будет библиотека. Срабатывает, когда приложение запускается заново; из фона оно и так возвращается туда, где вы были.")
                .textSelection(.enabled)
        }
    }

    /// Язык интерфейса: действует со следующего запуска (как выбор языка приложения в Настройках iPhone)
    private var languageSection: some View {
        Section {
            Picker("Язык приложения", selection: Binding(get: { appLanguage }, set: { code in
                AppLanguage.set(code)
                appLanguage = code
                askRestart = AppLanguage.needsRestart
            })) {
                Text("Как в системе").tag("")
                ForEach(AppLanguage.choices, id: \.code) { choice in
                    Text(verbatim: choice.title).tag(choice.code)
                }
            }
        } header: {
            Self.header(String(localized: "Язык"))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if AppLanguage.needsRestart {
                    Text("Язык сменится после перезапуска: закройте приложение (смахните его вверх в списке открытых приложений) и откройте снова.")
                        .foregroundStyle(Color.brandTint)
                }
                Text("Слова в книгах переводятся на язык телефона, какой бы язык приложения ни был выбран.")
            }
            .textSelection(.enabled)
        }
    }

    /// Мой уровень английского: по нему книги показывают, сколько слов знакомо («Для вас» на странице книги)
    private var levelSection: some View {
        Section {
            Picker("Мой уровень", selection: $readerLevel) {
                Text("Не знаю").tag("")
                ForEach(BookDifficulty.Level.allCases, id: \.self) { level in
                    Text(level.title).tag(level.name)
                }
            }
        } header: {
            Self.header(String(localized: "Английский"))
        } footer: {
            Text("По нему английские книги показывают, сколько слов вам знакомо и сколько новых на страницу. Не уверены — выберите примерно: уровень можно поменять в любой момент.")
                .textSelection(.enabled)
        }
    }

    /// Стиль, тема, цвета, книги, «Обзор» — на отдельном экране
    private var appearanceLink: some View {
        Section {
            NavigationLink {
                AppearanceSettingsView()
            } label: {
                link(String(localized: "Оформление"), systemImage: "paintpalette")
            }
        } footer: {
            Text("Стиль «Классика» или «Скетч», тема, цвета и шрифты приложения, шрифт и страница в книгах.")
                .textSelection(.enabled)
        }
    }

    var body: some View {
        NavigationStack {
            LXForm {
                Group {
                    // Оформление сверху; дальше в каждом режиме свой порядок: «Изучение» — озвучка, «Чтение» — режим
                    appearanceLink
                    // Stream (AppScope): режим всегда «Читаю» — раздела режима нет; озвучка есть (с 2026-12-16)
                    if AppScope.isReaderApp {
                        speechLink
                    } else if mode == .learning {
                        speechLink
                        modeSection
                    } else {
                        modeSection
                        speechLink
                    }

                    if mode == .reading { launchSection }

                    if AppScope.hasLanguageSwitch { languageSection }

                    if AppScope.hasLevelInSettings { levelSection }

                    // Обучение — на отдельном экране, как «Озвучка»; только в «Изучении»
                    if mode == .learning { learningLink }

                    // Напоминание
                    Section {
                        Toggle(mode == .learning ? "Напоминать заниматься" : "Напоминать о чтении",
                               isOn: Binding(get: { reminderEnabled }, set: setReminder))
                        if reminderEnabled {
                            DatePicker("Время", selection: reminderDate, displayedComponents: .hourAndMinute)
                        }
                    } header: {
                        Self.header(String(localized: "Напоминание"))
                    } footer: {
                        Text(notificationsDenied
                             ? "Уведомления запрещены — включите их в Настройках iPhone → \(AppBrand.name) → Уведомления."
                             : mode == .learning
                             ? "Раз в день, без спешки и счётчиков — просто повод уделить словам пару минут."
                             : "Раз в день, без спешки — просто повод почитать пару страниц.")
                            .textSelection(.enabled)
                    }

                    // Аккаунт — пока без синхронизации; в Stream его нет
                    if AppScope.hasAccount {
                    Section {
                        NavigationLink {
                            AccountView()
                        } label: {
                            HStack {
                                link(String(localized: "Аккаунт"), systemImage: "person.crop.circle")
                                Spacer()
                                Text(Account.shared.email ?? String(localized: "Войти")).foregroundColor(Color.brandMuted)
                            }
                        }
                    }
                    }

                    // Резервная копия
                    BackupSection()
                    #if DEBUG
                    Section {
                        NavigationLink("🛠️ Раздел разработчика") {
                            DeveloperView()
                        }
                    }
                    #endif
                }
                // Строки — тёплого цвета карточек, а не системного серого
                .listRowBackground(Color.cardBackground)
            }
            .brandListBackground()
            .tint(Color.brandTint)
            .listRowSeparatorTint(AppDesign.isSketch ? NewStyle.outline.opacity(0.25) : Color.brandBorder)
            .navigationTitle("Настройки")
            .lxAlert(String(localized: "Перезапустите приложение"), isPresented: $askRestart) {
                Button("Понятно") {}
            } message: {
                Text("Язык сменится, когда вы закроете приложение (смахните его вверх в списке открытых приложений) и откроете снова.")
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $showAppearance) { AppearanceSettingsView() }
            #if DEBUG
            .navigationDestination(isPresented: $showDeveloper) { DeveloperView() }
            #endif
            .onAppear {
                if SettingsReturn.opensAppearance {
                    SettingsReturn.opensAppearance = false
                    showAppearance = true
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Настройки")
                        .scaledFont(size: AppDesign.isSketch ? 24 : 20, weight: .semibold, design: AppDesign.isSketch ? .rounded : .serif)
                        .foregroundStyle(Color.brandDark)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(AppDesign.isSketch ? Color.brandDark : Color.brandTint)
                }
            }
        }
    }

    // MARK: - Напоминание

    private func setReminder(_ isOn: Bool) {
        guard isOn else {
            reminderEnabled = false
            DailyReminder.cancel()
            return
        }
        Task {
            if await DailyReminder.requestAuthorization() {
                notificationsDenied = false
                reminderEnabled = true
                DailyReminder.schedule(at: reminderTime)
            } else {
                notificationsDenied = true
                reminderEnabled = false
            }
        }
    }

    /// Время напоминания для DatePicker; при смене — переставляем уведомления
    private var reminderDate: Binding<Date> {
        Binding(
            get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(TimeInterval(reminderTime)) },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                reminderTime = (parts.hour ?? 19) * 3600 + (parts.minute ?? 0) * 60
                DailyReminder.schedule(at: reminderTime)
            }
        )
    }
}
