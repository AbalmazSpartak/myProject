import SwiftUI
import SwiftData

/// Страница каталога OPDS: какой каталог (для логина) и какая лента
struct OPDSPage: Hashable {
    let catalog: OPDSCatalog
    let url: URL
    let title: String
}

/// «Каталоги OPDS»: список каталогов (свои и Project Gutenberg), разделы, поиск, скачивание книги в библиотеку
struct OPDSCatalogsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var catalogs = OPDSCatalogStore.load()
    @State private var editing: OPDSCatalog?
    @State private var isAdding = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(catalogs) { catalog in
                        NavigationLink(value: OPDSPage(catalog: catalog, url: catalog.url, title: catalog.name)) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(catalog.name)
                                    .scaledFont(size: 16, weight: .semibold)
                                    .foregroundStyle(Color.brandDark)
                                Text(catalog.url.host() ?? catalog.url.absoluteString)
                                    .scaledFont(size: 13)
                                    .foregroundStyle(Color.brandMuted)
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) { remove(catalog) } label: { Label("Удалить", systemImage: "trash") }
                            Button { editing = catalog } label: { Label("Изменить", systemImage: "pencil") }
                        }
                        .contextMenu {
                            Button { editing = catalog } label: { Label("Изменить", systemImage: "pencil") }
                            Button(role: .destructive) { remove(catalog) } label: { Label("Удалить", systemImage: "trash") }
                        }
                    }
                } footer: {
                    Text("OPDS — открытый формат онлайн-библиотек. Адрес каталога обычно есть на сайте библиотеки (ищите «OPDS»). Домашняя библиотека Calibre — адрес вида http://192.168.1.5:8080/opds.")
                }
                if catalogs.isEmpty {
                    Button { catalogs = OPDSCatalogStore.presets; OPDSCatalogStore.save(catalogs) } label: {
                        Label("Вернуть Project Gutenberg", systemImage: "arrow.uturn.backward")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.brandBackground)
            .navigationTitle("Каталоги OPDS")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: OPDSPage.self) { OPDSFeedView(page: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { isAdding = true } label: { Label("Добавить каталог", systemImage: "plus") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") { dismiss() }
                }
            }
            .sheet(isPresented: $isAdding) {
                OPDSCatalogEditor(catalog: nil) { save($0) }
                    .appThemedColorScheme()
            }
            .sheet(item: $editing) { catalog in
                OPDSCatalogEditor(catalog: catalog) { save($0) }
                    .appThemedColorScheme()
            }
        }
    }

    private func save(_ catalog: OPDSCatalog) {
        if let index = catalogs.firstIndex(where: { $0.id == catalog.id }) { catalogs[index] = catalog } else { catalogs.append(catalog) }
        OPDSCatalogStore.save(catalogs)
    }

    private func remove(_ catalog: OPDSCatalog) {
        catalogs.removeAll { $0.id == catalog.id }
        OPDSCatalogStore.setPassword(nil, for: catalog)
        OPDSCatalogStore.save(catalogs)
    }
}

/// Добавить или изменить каталог: адрес проверяется — по нему должна открыться лента OPDS
private struct OPDSCatalogEditor: View {
    let catalog: OPDSCatalog?
    let onSave: (OPDSCatalog) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isChecking = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Адрес каталога", text: $address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Название (необязательно)", text: $name)
                } footer: {
                    if let error { Text(error).foregroundStyle(.red) }
                }
                Section {
                    TextField("Логин", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Пароль", text: $password)
                } header: {
                    Text("Вход, если каталог его просит")
                } footer: {
                    Text("Пароль хранится в связке ключей iPhone.")
                }
            }
            .navigationTitle(catalog == nil ? "Новый каталог" : "Каталог")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isChecking { ProgressView() } else {
                        Button("Сохранить") { Task { await check() } }
                            .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .onAppear {
                guard let catalog else { return }
                name = catalog.name
                address = catalog.url.absoluteString
                username = catalog.username
                password = OPDSCatalogStore.password(for: catalog) ?? ""
            }
        }
    }

    /// Адрес без «https://» — дописываем; лента должна открыться, её заголовок — название по умолчанию
    private func check() async {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), url.host() != nil else {
            error = String(localized: "Это не похоже на адрес. Пример: https://www.gutenberg.org/ebooks.opds/")
            return
        }
        isChecking = true
        defer { isChecking = false }
        var draft = catalog ?? OPDSCatalog(name: "", url: url)
        draft.url = url
        draft.username = username.trimmingCharacters(in: .whitespaces)
        OPDSCatalogStore.setPassword(password, for: draft)
        do {
            let feed = try await OPDS.feed(url, catalog: draft)
            let typed = name.trimmingCharacters(in: .whitespaces)
            draft.name = typed.isEmpty ? (feed.title.isEmpty ? (url.host() ?? text) : feed.title) : typed
            onSave(draft)
            dismiss()
        } catch {
            if catalog == nil { OPDSCatalogStore.setPassword(nil, for: draft) }
            self.error = OPDSFeedView.message(for: error)
        }
    }
}

/// Лента каталога: разделы — переходы дальше, книги — с кнопкой «Скачать» (лучший формат; другие — долгим нажатием)
struct OPDSFeedView: View {
    let page: OPDSPage
    @Environment(\.modelContext) private var modelContext
    @Query private var books: [Book]
    @State private var feed: OPDS.Feed?
    @State private var entries: [OPDS.Entry] = []
    @State private var next: URL?
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var query = ""
    @State private var searchTemplate: String?
    /// Показаны результаты поиска; пустой запрос — обратно к ленте
    @State private var isSearchResult = false
    @State private var downloading: Set<String> = []
    @State private var added: Set<String> = []
    @State private var pendingImport: PendingBookImport?
    @State private var errorMessage: String?

    private var canSearch: Bool { page.catalog.searchTemplate != nil || feed?.searchTemplate != nil || feed?.searchDescription != nil }

    var body: some View {
        List {
            if let loadError, entries.isEmpty {
                VStack(spacing: 10) {
                    Text(loadError)
                        .scaledFont(size: 15)
                        .foregroundStyle(Color.brandMuted)
                        .multilineTextAlignment(.center)
                    Button("Повторить") { Task { await load(page.url, replacing: true) } }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            } else if !isLoading, feed != nil, entries.isEmpty {
                Text(isSearchResult ? "Ничего не нашлось" : "Здесь пусто")
                    .foregroundStyle(Color.brandMuted)
                    .listRowBackground(Color.clear)
            }
            ForEach(entries) { entry in
                if entry.isPublication {
                    publicationRow(entry)
                } else if let url = entry.navigation {
                    NavigationLink(value: OPDSPage(catalog: page.catalog, url: url, title: entry.title)) { sectionRow(entry) }
                } else {
                    // Ни раздела, ни файла, который открывает приложение (например, книга только для покупки)
                    sectionRow(entry).opacity(0.5)
                }
            }
            if let next {
                HStack {
                    Spacer()
                    if isLoading { ProgressView() } else { Button("Загрузить ещё") { Task { await load(next, replacing: false) } } }
                    Spacer()
                }
                .onAppear { if !isLoading { Task { await load(next, replacing: false) } } }
            } else if isLoading {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.brandBackground)
        .navigationTitle(page.title)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(OPDSSearchable(isOn: canSearch, query: $query, onSubmit: { Task { await search() } }))
        .onChange(of: query) { _, text in
            if text.isEmpty, isSearchResult { Task { await load(page.url, replacing: true) } }
        }
        .task { if feed == nil { await load(page.url, replacing: true) } }
        .bookImportPrompts(pending: $pendingImport, books: books, onAdded: { _ in }, onOpenExisting: { _ in })
        .lxAlert(String(localized: "Не получилось"), isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: - Строки

    private func sectionRow(_ entry: OPDS.Entry) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "folder")
                .foregroundStyle(Color.brandTint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .scaledFont(size: 16)
                    .foregroundStyle(Color.brandDark)
                if !entry.summary.isEmpty {
                    Text(entry.summary)
                        .scaledFont(size: 13)
                        .foregroundStyle(Color.brandMuted)
                        .lineLimit(2)
                }
            }
        }
    }

    private func publicationRow(_ entry: OPDS.Entry) -> some View {
        HStack(alignment: .top, spacing: 12) {
            thumbnail(entry)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title)
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(Color.brandDark)
                if !entry.author.isEmpty {
                    Text(entry.author)
                        .scaledFont(size: 14)
                        .foregroundStyle(Color.brandMuted)
                }
                if !entry.summary.isEmpty {
                    Text(entry.summary.replacingOccurrences(of: "\n", with: " "))
                        .scaledFont(size: 13)
                        .foregroundStyle(Color.brandMuted)
                        .lineLimit(3)
                }
            }
            Spacer(minLength: 4)
            downloadControl(entry)
        }
        .padding(.vertical, 4)
    }

    private func thumbnail(_ entry: OPDS.Entry) -> some View {
        // Значки data: у Gutenberg одинаковые и крошечные — вместо них просто книга
        let url = entry.thumbnail.flatMap { $0.scheme == "data" ? nil : $0 }
        return AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Image(systemName: "book.closed").foregroundStyle(Color.brandMuted)
        }
        .frame(width: 44, height: 66)
        .background(Color.brandFill, in: RoundedRectangle(cornerRadius: 4))
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    @ViewBuilder
    private func downloadControl(_ entry: OPDS.Entry) -> some View {
        if downloading.contains(entry.id) {
            ProgressView().frame(width: 44, height: 44)
        } else if added.contains(entry.id) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 24))
                .foregroundStyle(Color.brandTint)
                .frame(width: 44, height: 44)
                .accessibilityLabel("Добавлена")
        } else if let best = entry.acquisitions.first {
            Menu {
                ForEach(entry.acquisitions, id: \.self) { link in
                    Button(label(link)) { Task { await download(entry, link) } }
                }
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 24))
                    Text(OPDS.formatName(OPDS.fileExtension(forType: best.type) ?? ""))
                        .scaledFont(size: 10, weight: .semibold)
                }
                .foregroundStyle(Color.brandTint)
                .frame(minWidth: 44, minHeight: 44)
            } primaryAction: {
                Task { await download(entry, best) }
            }
            .accessibilityLabel("Скачать")
        }
    }

    private func label(_ link: OPDS.Link) -> String {
        let format = OPDS.formatName(OPDS.fileExtension(forType: link.type) ?? "")
        return link.title.isEmpty ? format : "\(format) — \(link.title)"
    }

    // MARK: - Загрузка

    private func load(_ url: URL, replacing: Bool) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let loaded = try await OPDS.feed(url, catalog: page.catalog)
            if replacing {
                feed = feed ?? loaded
                entries = loaded.entries
                isSearchResult = url != page.url
            } else {
                let known = Set(entries.map(\.id))
                entries += loaded.entries.filter { !known.contains($0.id) }
            }
            next = loaded.next
            loadError = nil
        } catch {
            if replacing || entries.isEmpty { loadError = Self.message(for: error) }
            next = nil
        }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        if searchTemplate == nil {
            searchTemplate = page.catalog.searchTemplate ?? feed?.searchTemplate
            if searchTemplate == nil, let description = feed?.searchDescription {
                searchTemplate = await OPDS.searchTemplate(description, catalog: page.catalog)
            }
        }
        guard let template = searchTemplate, let url = OPDS.searchURL(template: template, query: text, relativeTo: page.url) else {
            errorMessage = String(localized: "Этот каталог не умеет искать.")
            return
        }
        isSearchResult = true
        await load(url, replacing: true)
        isSearchResult = true
    }

    private func download(_ entry: OPDS.Entry, _ link: OPDS.Link) async {
        downloading.insert(entry.id)
        defer { downloading.remove(entry.id) }
        do {
            let file = try await OPDS.download(link, title: entry.title, catalog: page.catalog)
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            guard let mode = await ScanImportChoice.ask(file) else { return }
            var parsed = try await Task.detached(priority: .userInitiated) { try BookImport.parse(file, asPages: mode == .pages) }.value
            // У файла бывает своё «Unknown» — из каталога название и автор точнее
            if parsed.author.isEmpty { parsed.author = entry.author }
            // Описание из каталога — если в самом файле его нет
            if parsed.metadata.summary.isEmpty { parsed.metadata.summary = BookMetadata.summary(fromHTML: entry.summary) }
            if await BookImportCheck.add(parsed, books: books, context: modelContext, pending: $pendingImport) != nil {
                added.insert(entry.id)
            }
        } catch {
            errorMessage = error is OPDS.Failure ? Self.message(for: error) : BookImport.message(for: error)
        }
    }

    static func message(for error: Error) -> String {
        switch error {
        case OPDS.Failure.needsLogin:
            String(localized: "Каталог просит войти. Укажите логин и пароль: «Изменить» в списке каталогов.")
        case OPDS.Failure.http(let code):
            String(localized: "Каталог ответил ошибкой \(code). Попробуйте позже.")
        case OPDS.Failure.notCatalog:
            String(localized: "По этому адресу нет каталога OPDS. Проверьте адрес: обычно он кончается на /opds или .opds.")
        case OPDS.Failure.opds2:
            String(localized: "Это каталог нового формата OPDS 2 — его приложение пока не открывает.")
        case OPDS.Failure.unsupportedFile:
            String(localized: "Каталог отдал файл, который приложение не открывает.")
        default:
            String(localized: "Каталог не отвечает. Проверьте интернет и адрес.")
        }
    }
}

/// Поиск — только у каталогов, которые умеют искать
private struct OPDSSearchable: ViewModifier {
    let isOn: Bool
    @Binding var query: String
    let onSubmit: () -> Void

    func body(content: Content) -> some View {
        if isOn {
            content
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Поиск в каталоге")
                .onSubmit(of: .search, onSubmit)
        } else {
            content
        }
    }
}
