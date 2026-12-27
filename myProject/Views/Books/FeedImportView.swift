import SwiftUI
import SwiftData

/// «Лента RSS»: лента блога, журнала или сайта с главами → книга, записи — главы от старых к новым.
/// В ленте часто только начало записи — тогда полный текст берётся со страниц записей (скрытый браузер)
struct FeedImportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var books: [Book]
    @State private var address = ""
    @State private var feed: WebFeed?
    @State private var title = ""
    @State private var fullText = false
    @State private var isLoading = false
    @State private var isBuilding = false
    @State private var progress: FeedProgress?
    @State private var stopRequested = false
    @State private var pageReader: WebPageReader?
    @State private var pendingImport: PendingBookImport?
    @State private var errorMessage: String?
    @FocusState private var isAddressFocused: Bool

    private struct FeedProgress: Equatable {
        var done: Int
        var total: Int
    }

    private var items: [WebFeed.Item] { feed?.chronological ?? [] }

    var body: some View {
        NavigationStack {
            Form {
                addressSection
                if let feed { feedSections(feed) }
            }
            .disabled(isBuilding)
            .navigationTitle("Лента RSS")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                        .disabled(isBuilding)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Добавить") { Task { await build() } }
                        .disabled(feed == nil || items.isEmpty || isBuilding)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if isBuilding { buildingBar }
            }
            .background {
                // Страницы записей грузятся здесь, невидимо
                if let pageReader { HiddenWebView(reader: pageReader).frame(width: 1, height: 1) }
            }
            .bookImportPrompts(pending: $pendingImport, books: books, onAdded: { _ in dismiss() }, onOpenExisting: { _ in dismiss() })
            .lxAlert(String(localized: "Не получилось"), isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .onAppear { if feed == nil { isAddressFocused = true } }
        }
        .interactiveDismissDisabled(isBuilding)
    }

    private var addressSection: some View {
        Section {
            HStack {
                TextField("Адрес ленты или сайта", text: $address)
                    .focused($isAddressFocused)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { Task { await loadFeed() } }
                if isLoading {
                    ProgressView()
                } else {
                    Button("Найти") { Task { await loadFeed() } }
                        .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        } footer: {
            Text("Например, example.com/feed. Подойдёт и адрес самого сайта — приложение найдёт ленту, если сайт её указывает.")
        }
    }

    @ViewBuilder
    private func feedSections(_ feed: WebFeed) -> some View {
        Section {
            TextField("Название книги", text: $title)
            Toggle("Полный текст со страниц записей", isOn: $fullText)
        } header: {
            Text("Книга")
        } footer: {
            Text(fullText
                 ? "Короткие записи приложение откроет на сайте и возьмёт текст целиком — это дольше: по паре секунд на запись."
                 : "Текст — как в ленте. Если в ней только начало записей, включите полный текст.")
        }
        Section {
            ForEach(Array(items.prefix(200).enumerated()), id: \.offset) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1)")
                        .scaledFont(size: 13)
                        .foregroundStyle(Color.brandMuted)
                        .frame(minWidth: 22, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title.isEmpty ? String(localized: "Без названия") : item.title)
                            .scaledFont(size: 15)
                            .foregroundStyle(Color.brandDark)
                            .lineLimit(2)
                        if let date = item.date {
                            Text(date, format: .dateTime.day().month().year())
                                .scaledFont(size: 12)
                                .foregroundStyle(Color.brandMuted)
                        }
                    }
                }
            }
            if items.count > 200 {
                Text("И ещё \(items.count - 200)")
                    .foregroundStyle(Color.brandMuted)
            }
        } header: {
            Text("Записи: \(items.count) — от старых к новым")
        } footer: {
            Text("В ленте обычно только последние записи сайта — столько глав и будет в книге.")
        }
    }

    private var buildingBar: some View {
        HStack(spacing: 12) {
            ProgressView()
            if let progress {
                Text("Беру полный текст: \(progress.done) из \(progress.total)")
                    .scaledFont(size: 15)
                    .foregroundStyle(Color.brandDark)
                Spacer()
                Button("Стоп") { stopRequested = true }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .disabled(stopRequested)
            } else {
                Text("Собираю книгу…")
                    .scaledFont(size: 15)
                    .foregroundStyle(Color.brandDark)
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.cardBackground)
    }

    // MARK: - Загрузка

    private func loadFeed() async {
        let input = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !isLoading else { return }
        isAddressFocused = false
        isLoading = true
        defer { isLoading = false }
        do {
            let found = try await WebFeed.load(input)
            guard !found.feed.items.isEmpty else {
                errorMessage = String(localized: "Лента нашлась, но в ней нет записей.")
                return
            }
            feed = found.feed
            address = found.url.absoluteString
            title = found.feed.title
            fullText = found.feed.mostlyShort
        } catch {
            errorMessage = Self.message(for: error)
        }
    }

    private func build() async {
        guard let feed else { return }
        isBuilding = true
        stopRequested = false
        defer {
            isBuilding = false
            progress = nil
            pageReader = nil
        }
        let items = feed.chronological
        var pages: [URL: [String]] = [:]
        let targets = fullText ? items.filter(\.isShort).compactMap(\.link) : []
        if !targets.isEmpty {
            let reader = WebPageReader()
            pageReader = reader
            for (index, link) in targets.enumerated() where !stopRequested {
                progress = FeedProgress(done: index, total: targets.count)
                if let page = try? await loadPage(link, with: reader), page.hasText { pages[link] = page.paragraphs }
                // Пауза между страницами — чтобы не нагружать сайт
                if index < targets.count - 1, !stopRequested { try? await Task.sleep(for: .seconds(1)) }
            }
            progress = nil
        }
        do {
            let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let parsed = try await Task.detached(priority: .userInitiated) { try WebFeed.book(feed, title: name, items: items, pages: pages) }.value
            if await BookImportCheck.add(parsed, books: books, context: modelContext, pending: $pendingImport) != nil {
                dismiss()
            }
        } catch {
            errorMessage = String(localized: "В записях ленты нет текста — добавлять нечего.")
        }
    }

    private func loadPage(_ link: URL, with reader: WebPageReader) async throws -> WebPage {
        try await reader.load(link, timeout: .seconds(25))
        return try await reader.read(patience: 3)
    }

    static func message(for error: Error) -> String {
        switch error {
        case WebFeed.Failure.badAddress:
            String(localized: "Это не похоже на адрес сайта. Пример: example.com/feed")
        case WebFeed.Failure.notFeed:
            String(localized: "По этому адресу нет ленты RSS или Atom, и страница на неё не ссылается. Поищите на сайте ссылку «RSS» или значок ленты.")
        case WebFeed.Failure.http(let code):
            String(localized: "Сайт ответил ошибкой \(code). Проверьте адрес или попробуйте позже.")
        case WebFeed.Failure.insecure:
            String(localized: "Лента открывается только без шифрования (http). Откройте сайт во встроенном браузере («Подписки» → «Веб-браузер») и добавьте записи оттуда.")
        default:
            String(localized: "Не удалось открыть адрес. Проверьте интернет и адрес ленты.")
        }
    }
}
