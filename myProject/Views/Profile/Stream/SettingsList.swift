import SwiftData
import SwiftUI

/// Экраны, которые открываются из списка настроек
enum SettingsScreen: Hashable, Identifiable {
    case look, voice, backup, storage
    /// Подключение ИИ; открыли с вкладки «Помощник» — сразу выбранный там сервис
    case assistant(AssistantService?)
    #if DEBUG
    case developer
    #endif

    var id: Self { self }

    @ViewBuilder
    var destination: some View {
        switch self {
        case .look: LookSettingsView()
        case .voice: VoiceSettingsView()
        case .backup: BackupView()
        case .storage: StorageView()
        case .assistant(let service): AssistantConnectionView(service: service)
        #if DEBUG
        case .developer: DeveloperView().toolbar(.hidden, for: .tabBar)
        #endif
        }
    }
}

/// Все настройки одним списком в «Профиле», выбранное видно сразу
struct SettingsList: View {
    let open: (SettingsScreen) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @AppStorage("app_theme") private var theme = "system"
    @AppStorage(AppDesign.storageKey) private var design = AppDesign.classic.rawValue
    @AppStorage(KokoroML.lastBookLanguageKey) private var bookLanguage = BookLanguage.english
    @AppStorage(LaunchScreen.storageKey) private var launchScreen = LaunchScreen.home
    @AppStorage(AppLanguage.storageKey) private var appLanguage = ""
    @AppStorage(DailyReminder.enabledKey) private var reminderEnabled = false
    @AppStorage(DailyReminder.timeKey) private var reminderTime = DailyReminder.defaultTime
    @AppStorage(BackupHistory.dateKey) private var backupDate = 0.0

    @State private var asksRestart = false
    /// Уведомления запрещены — подсказываем, где их включить
    @State private var notificationsDenied = false
    @State private var choosesTime = false
    @State private var showsHelp = false

    /// Страница на нашем сервере, которую требует App Store: что приложение хранит и отправляет
    private static let privacyPolicy = URL(string: "https://stream-site.abalmazspartak.workers.dev/privacy")!

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            main
            about
        }
        .onAppear { StorageMeter.shared.refresh(modelContext.container) }
        .lxAlert(String(localized: "Перезапустите приложение"), isPresented: $asksRestart) {
            Button("Понятно") {}
        } message: {
            Text("Язык сменится, когда вы закроете приложение (смахните его вверх в списке открытых приложений) и откроете снова.")
        }
        .sheet(isPresented: $showsHelp) {
            NavigationStack {
                HelpTopic.books.destination
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Готово") { showsHelp = false }.fontWeight(.semibold)
                        }
                    }
            }
            .appThemedColorScheme()
        }
    }

    private var main: some View {
        SettingsGroup(title: String(localized: "Настройки"), hasIcons: true) {
            SettingsLink(label: SettingsLabel(title: String(localized: "Оформление"), icon: "paintpalette", value: lookText)) { open(.look) }
            SettingsLink(label: SettingsLabel(title: String(localized: "Озвучка"), icon: "speaker.wave.2", value: voiceText)) { open(.voice) }
            if AppScope.hasAssistant {
                SettingsLink(label: SettingsLabel(title: String(localized: "Помощник"), icon: "sparkles", value: AssistantCenter.shared.summary)) { open(.assistant(nil)) }
            }
            reminder
            SettingsMenu(title: String(localized: "При запуске"), icon: "house", value: launchScreen.shortTitle,
                         selection: $launchScreen, options: LaunchScreen.allCases) { Text($0.shortTitle) }
            language
            SettingsLink(label: SettingsLabel(title: String(localized: "Резервная копия"), icon: "square.and.arrow.up", value: backupText)) { open(.backup) }
            SettingsLink(label: SettingsLabel(title: String(localized: "Место на iPhone"), icon: "internaldrive", value: storageText)) { open(.storage) }
        }
    }

    private var about: some View {
        SettingsGroup(title: String(localized: "О приложении"), hasIcons: true) {
            SettingsLink(label: SettingsLabel(title: String(localized: "Справка"), icon: "questionmark.circle")) { showsHelp = true }
            SettingsLink(label: SettingsLabel(title: String(localized: "Политика конфиденциальности"), icon: "lock"), isExternal: true) {
                openURL(Self.privacyPolicy)
            }
            SettingsRow(label: SettingsLabel(title: String(localized: "Версия"), icon: "info.circle",
                                             value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")) {}
                .accessibilityElement(children: .combine)
            #if DEBUG
            SettingsLink(label: SettingsLabel(title: String(localized: "Раздел разработчика"), icon: "hammer")) { open(.developer) }
            #endif
        }
    }

    // MARK: - Что выбрано

    /// «Стекло, тёмная»
    private var lookText: String {
        let name = (AppDesign(rawValue: design) ?? .classic).title
        let shade = switch theme {
        case "light": String(localized: "светлая")
        case "dark": String(localized: "тёмная")
        default: String(localized: "как в системе")
        }
        return "\(name), \(shade)"
    }

    /// «Nicole» — голос книг на языке последней книги
    private var voiceText: String {
        BookVoiceName(language: bookLanguage).title
    }

    private var backupText: String {
        backupDate > 0 ? BookTime.date(Date(timeIntervalSince1970: backupDate)) : String(localized: "ещё нет")
    }

    private var storageText: String {
        StorageMeter.shared.usage.map { BookAudioText.size($0.total) } ?? "…"
    }

    // MARK: - Язык

    private var language: some View {
        SettingsMenu(title: String(localized: "Язык"), icon: "globe",
                     detail: AppLanguage.needsRestart ? String(localized: "сменится после перезапуска") : nil,
                     value: languageTitle(appLanguage),
                     selection: Binding(get: { appLanguage }, set: { code in
                         AppLanguage.set(code)
                         appLanguage = code
                         asksRestart = AppLanguage.needsRestart
                     }),
                     options: [""] + AppLanguage.choices.map(\.code)) { Text(languageTitle($0)) }
    }

    private func languageTitle(_ code: String) -> String {
        AppLanguage.choices.first { $0.code == code }?.title ?? String(localized: "Как в системе")
    }

    // MARK: - Напоминание

    /// Нажали на строку — выбор времени, справа — включить и выключить
    private var reminder: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    guard reminderEnabled else { return setReminder(true) }
                    Haptics.tap()
                    withAnimation(.easeInOut(duration: 0.2)) { choosesTime.toggle() }
                } label: {
                    SettingsLabel(title: String(localized: "Напоминание"), icon: "bell", detail: reminderText)
                        .contentShape(Rectangle())
                }
                .settingsButtonPlain()
                .accessibilityHint(reminderEnabled ? String(localized: "Выбрать время") : "")
                Toggle("Напоминание", isOn: Binding(get: { reminderEnabled }, set: setReminder))
                    .labelsHidden()
                    .tint(SettingsStyle.toggle)
            }
            .settingsRowPadding()
            if choosesTime, reminderEnabled {
                DatePicker("Время", selection: reminderDate, displayedComponents: .hourAndMinute)
                    // Не обрезать: спрятанные края колеса всё равно ловят касания, и нажатие на соседнюю строку крутило бы время
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
            }
            if notificationsDenied {
                Button {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                } label: {
                    Text("Уведомления запрещены. Включить в Настройках iPhone")
                        .scaledFont(size: 14, weight: .medium)
                        .foregroundStyle(SettingsStyle.accent)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.leading, SettingsStyle.iconInset)
                        .padding(.trailing, 14)
                        .contentShape(Rectangle())
                }
                .settingsButtonPlain()
            }
        }
    }

    private var reminderText: String {
        guard reminderEnabled else { return String(localized: "выключено") }
        return String(localized: "каждый день в \(reminderDate.wrappedValue.formatted(date: .omitted, time: .shortened))")
    }

    private func setReminder(_ isOn: Bool) {
        guard isOn else {
            reminderEnabled = false
            choosesTime = false
            DailyReminder.cancel()
            return
        }
        Task {
            let isAllowed = await DailyReminder.requestAuthorization()
            notificationsDenied = !isAllowed
            reminderEnabled = isAllowed
            if isAllowed { DailyReminder.schedule(at: reminderTime) }
        }
    }

    /// Время хранится секундами от полуночи; сменили — уведомления переставляются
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
