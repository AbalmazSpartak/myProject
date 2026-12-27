import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Готовый файл копии для окна «Куда сохранить»: iCloud Drive, Google Drive, на iPhone. Читается с диска, а не из памяти
struct BackupFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .zip] }
    let url: URL

    init(url: URL) { self.url = url }

    init(configuration: ReadConfiguration) throws { throw CocoaError(.featureUnsupported) }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { try FileWrapper(url: url) }
}

/// «Резервная копия»: когда была последняя, что в ней сохранится, создать и восстановить
struct BackupView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var books: [Book]
    @AppStorage(BackupHistory.dateKey) private var lastDate = 0.0
    @AppStorage(BackupHistory.sizeKey) private var lastSize = 0
    /// Вместе со страницами комиксов и сканов: они бывают на сотни мегабайт
    @AppStorage("backup_with_pages") private var withPages = true

    @State private var id = UUID()
    /// Экран уже открылся: окна, показанные во время перехода, iOS теряет
    @State private var isOpened = false
    @State private var marks = 0
    /// Сколько занимают страницы комиксов и сканов; 0 — таких книг нет
    @State private var pagesSize: Int64 = 0
    @State private var isExporting = false
    @State private var isImporting = false

    private var keeper: BackupKeeper { .shared }
    /// Этот экран сейчас на виду — окна показывает он
    private var isShown: Bool { isOpened && keeper.screen == id }

    var body: some View {
        SettingsPage(title: String(localized: "Резервная копия")) {
            last
            SettingsGroup(title: String(localized: "Что сохранится"),
                          note: String(localized: "Голоса и записанные главы в копию не входят: их можно скачать и записать снова."), hasIcons: true) {
                contents
            }
            buttons
            SettingsNote(text: String(localized: "Сохраните файл в iCloud Drive: книги вернутся, даже если телефон потеряется."))
                .padding(.top, 5)
        }
        .onAppear { keeper.appeared(id) }
        .task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            isOpened = true
            // Копия дособралась, пока экран был закрыт
            isExporting = isShown && keeper.ready != nil
        }
        // Книги добавили, или закончилось восстановление
        .task(id: "\(books.count)|\(keeper.work == nil)") { count() }
        .onChange(of: keeper.ready) { _, ready in isExporting = ready != nil && isShown }
        .fileExporter(isPresented: $isExporting, document: keeper.ready.map(BackupFileDocument.init), contentTypes: [keeper.ready?.pathExtension == "zip" ? .zip : .json],
                      defaultFilename: keeper.ready?.deletingPathExtension().lastPathComponent) { result in
            keeper.saved(result)
        } onCancellation: {
            keeper.forgetReady()
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json, .zip]) { result in
            if case .success(let url) = result { keeper.read(url) }
        }
        .lxAlert(String(localized: "Восстановить из копии?"), isPresented: Binding(get: { isShown && keeper.pending != nil }, set: { if !$0 { keeper.forgetPending() } })) {
            Button("Отмена", role: .cancel) {}
            Button("Восстановить", role: .destructive) { keeper.restore(context: modelContext) }
        } message: {
            if let file = keeper.pending?.file {
                Text("Копия от \(file.createdAt.formatted(date: .long, time: .shortened)): \(file.summary).\n\nКниги, пометки и настройки на iPhone заменятся данными из копии. На всякий случай нынешние данные сохранятся в «Файлах»: «На iPhone» → «\(AppBrand.name)».")
            }
        }
        .lxAlert(String(localized: "Резервная копия"), isPresented: Binding(get: { isShown && keeper.message != nil }, set: { if !$0 { keeper.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(keeper.message ?? "")
        }
    }

    // MARK: - Последняя копия

    private var last: some View {
        BookPanel(radius: SettingsStyle.radius) {
            VStack(alignment: .leading, spacing: 2) {
                if lastDate > 0 {
                    muted(String(localized: "Последняя копия"))
                    title(lastText)
                    muted(String(localized: "один файл, \(BookAudioText.size(Int64(lastSize)))"))
                } else {
                    title(String(localized: "Копии ещё нет"))
                    muted(String(localized: "Сейчас книги и пометки есть только на этом iPhone."))
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    /// «Сегодня, 21:04», «12 декабря, 21:04»; прошлый год — с годом
    private var lastText: String {
        let date = Date(timeIntervalSince1970: lastDate)
        var text = BookTime.date(date)
        // У сегодняшней и вчерашней время уже есть
        if !Calendar.current.isDateInToday(date), !Calendar.current.isDateInYesterday(date) {
            text += ", " + date.formatted(date: .omitted, time: .shortened)
        }
        return text.prefix(1).localizedUppercase + text.dropFirst()
    }

    private func title(_ text: String) -> some View {
        Text(text).scaledFont(size: 24, weight: .semibold).foregroundStyle(Color.brandDark)
    }

    private func muted(_ text: String) -> some View {
        Text(text).scaledFont(size: 14).foregroundStyle(Color.brandMuted)
    }

    // MARK: - Что сохранится

    @ViewBuilder
    private var contents: some View {
        SettingsRow(label: SettingsLabel(title: books.isEmpty ? String(localized: "Книги") : BookCounts.books(books.count), icon: "checkmark.circle",
                                         detail: String(localized: "место, где вы остановились, шрифты и картинки"))) {}
            .accessibilityElement(children: .combine)
        SettingsRow(label: SettingsLabel(title: marks > 0 ? BookCounts.marks(marks) : String(localized: "Пометки"), icon: "checkmark.circle",
                                         detail: String(localized: "закладки, заметки и рисунки"))) {}
            .accessibilityElement(children: .combine)
        if pagesSize > 0 {
            SettingsToggle(label: SettingsLabel(title: String(localized: "Страницы комиксов и сканов"), icon: withPages ? "checkmark.circle" : "circle",
                                                detail: withPages ? String(localized: "добавят к файлу \(BookAudioText.size(pagesSize))")
                                                    : String(localized: "не войдут: в копии останется только место в книге")),
                           isOn: $withPages)
        }
        SettingsRow(label: SettingsLabel(title: String(localized: "Настройки, профиль и статистика"), icon: "checkmark.circle",
                                         detail: String(localized: "имя, голоса, цвета, время чтения"))) {}
            .accessibilityElement(children: .combine)
    }

    private func count() {
        marks = books.reduce(0) { $0 + MarkItem.items(of: $1, filter: .all).count }
        pagesSize = books.compactMap(Backup.pagesFile).reduce(0) { $0 + StorageUsage.size(of: $1) }
    }

    // MARK: - Кнопки

    private var buttons: some View {
        VStack(spacing: 10) {
            SettingsBigButton(title: keeper.work == .making ? String(localized: "Готовлю копию…") : String(localized: "Создать копию"),
                              systemImage: "square.and.arrow.up", isMain: true, isBusy: keeper.work == .making) {
                keeper.make(context: modelContext, withPages: withPages)
            }
            SettingsBigButton(title: restoreTitle, systemImage: "arrow.counterclockwise", isBusy: keeper.work == .reading || keeper.work == .restoring) {
                isImporting = true
            }
        }
        .disabled(keeper.work != nil)
        .padding(.top, 18)
    }

    private var restoreTitle: String {
        switch keeper.work {
        case .reading: String(localized: "Читаю копию…")
        case .restoring: String(localized: "Восстанавливаю…")
        default: String(localized: "Восстановить из копии")
        }
    }
}
