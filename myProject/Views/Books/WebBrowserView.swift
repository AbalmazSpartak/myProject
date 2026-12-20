import SwiftUI
import SwiftData
import WebKit

/// Состояние встроенного браузера для SwiftUI: адрес, «назад/вперёд», загрузка, скачивание файлов книг, сборщик глав
@Observable
final class WebBrowser: NSObject, WKDownloadDelegate {
    @ObservationIgnored let reader = WebPageReader()
    var webView: WKWebView { reader.webView }

    private(set) var url: URL?
    private(set) var pageTitle = ""
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isLoading = false
    private(set) var progress = 0.0
    /// Скачивается файл книги — его имя
    private(set) var downloadingName: String?
    /// Скачанный файл книги: экран забирает его в библиотеку
    var downloaded: URL?
    /// Сообщение для человека: файл не книга, не скачался…
    var notice: String?
    /// Сборщик: сколько глав уже собрано и название последней
    private(set) var collectedCount = 0
    private(set) var collectedTitle = ""

    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var destinations: [ObjectIdentifier: URL] = [:]

    override init() {
        super.init()
        reader.decideResponse = { [weak self] response in self?.decide(response) ?? .allow }
        reader.onDownload = { [weak self] download in download.delegate = self }
        let view = reader.webView
        observations = [
            view.observe(\.url, options: [.new]) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            view.observe(\.title, options: [.new]) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            view.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            view.observe(\.canGoForward, options: [.new]) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            view.observe(\.isLoading, options: [.new]) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            view.observe(\.estimatedProgress, options: [.new]) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
        ]
    }

    private func sync() {
        if url != webView.url { url = webView.url }
        if pageTitle != (webView.title ?? "") { pageTitle = webView.title ?? "" }
        if canGoBack != webView.canGoBack { canGoBack = webView.canGoBack }
        if canGoForward != webView.canGoForward { canGoForward = webView.canGoForward }
        if isLoading != webView.isLoading { isLoading = webView.isLoading }
        if abs(progress - webView.estimatedProgress) > 0.01 || webView.estimatedProgress == 1 { progress = webView.estimatedProgress }
    }

    /// Адрес сайта — открыть, иначе — искать эти слова
    func go(_ input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        webView.load(URLRequest(url: WebAddress.url(from: text) ?? WebAddress.search(text)))
    }

    // MARK: - Файлы книг

    private func decide(_ navigation: WKNavigationResponse) -> WKNavigationResponsePolicy {
        guard navigation.isForMainFrame else { return .allow }
        let response = navigation.response
        let disposition = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")
        let name = response.suggestedFilename ?? response.url?.lastPathComponent
        if WebAddress.isBookDownload(mimeType: response.mimeType, fileName: name, disposition: disposition) { return .download }
        if !navigation.canShowMIMEType {
            notice = String(localized: "Этот файл — не книга. Приложение добавляет книги EPUB, FB2, MOBI, AZW3, PDF и комиксы CBZ.")
            return .cancel
        }
        return .allow
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        guard let fileExtension = WebAddress.bookFileExtension(fileName: suggestedFilename, mimeType: response.mimeType) else {
            notice = String(localized: "Этот файл — не книга. Приложение добавляет книги EPUB, FB2, MOBI, AZW3, PDF и комиксы CBZ.")
            return nil
        }
        var name = suggestedFilename.replacingOccurrences(of: "/", with: "-")
        if (name as NSString).pathExtension.lowercased() != fileExtension { name += ".\(fileExtension)" }
        let folder = FileManager.default.temporaryDirectory.appending(path: "WebDownloads/\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: name)
        destinations[ObjectIdentifier(download)] = file
        downloadingName = name
        return file
    }

    func downloadDidFinish(_ download: WKDownload) {
        downloadingName = nil
        downloaded = destinations.removeValue(forKey: ObjectIdentifier(download))
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloadingName = nil
        if let file = destinations.removeValue(forKey: ObjectIdentifier(download)) {
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        }
        notice = String(localized: "Файл не скачался. Проверьте интернет и попробуйте ещё раз.")
    }

    // MARK: - Сборщик глав

    /// Главы подряд, начиная с открытой страницы: текст страницы → глава, дальше — по ссылке «Следующая глава».
    /// Пауза между страницами — чтобы не нагружать сайт. Стоп (отмена задачи) оставляет собранное
    func collect(limit: Int) async -> (pages: [WebPage], stop: WebCollector.Stop) {
        guard let start = webView.url else { return ([], .failed) }
        var pages: [WebPage] = []
        var visited: Set<String> = [WebCollector.key(start)]
        collectedCount = 0
        collectedTitle = ""
        do {
            var page = try await reader.read(patience: 2)
            while true {
                visited.insert(WebCollector.key(page.url))
                if let stop = WebCollector.reject(page, after: pages) { return (pages, stop) }
                pages.append(page)
                collectedCount = pages.count
                collectedTitle = page.title
                switch WebCollector.next(after: page, start: start, visited: visited, count: pages.count, limit: limit) {
                case .failure(let stop):
                    return (pages, stop)
                case .success(let next):
                    visited.insert(WebCollector.key(next))
                    try await Task.sleep(for: .milliseconds(1500))
                    try await reader.load(next)
                    page = try await reader.read(patience: 5)
                }
            }
        } catch {
            return (pages, Task.isCancelled || error is CancellationError ? .stopped : .failed)
        }
    }
}

/// Окно WKWebView в SwiftUI
private struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// «Из веб-браузера»: свой браузер. Страницу — в книгу, главы подряд — сборщиком, ссылки на файлы книг — сразу в библиотеку.
/// Браузер создаётся один раз, когда экран открыт (WKWebView тяжёлый)
struct WebBrowserView: View {
    @State private var browser: WebBrowser?

    var body: some View {
        Group {
            if let browser {
                WebBrowserScreen(browser: browser)
            } else {
                Color.brandBackground.ignoresSafeArea()
            }
        }
        .task {
            if browser == nil { browser = WebBrowser() }
        }
    }
}

private struct WebBrowserScreen: View {
    @Bindable var browser: WebBrowser
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var books: [Book]
    @State private var address = ""
    @FocusState private var isAddressFocused: Bool
    @State private var pendingImport: PendingBookImport?
    @State private var setup: CollectSetup?
    @State private var collecting: Task<Void, Never>?
    @State private var isBusy = false
    @State private var message: BrowserMessage?

    private var isCollecting: Bool { collecting != nil }

    var body: some View {
        VStack(spacing: 0) {
            addressBar
            ZStack {
                WebViewHost(webView: browser.webView)
                    .allowsHitTesting(!isCollecting)
                if browser.url == nil && !browser.isLoading { startPage }
            }
            bottomBar
        }
        .background(Color.brandBackground.ignoresSafeArea())
        .onChange(of: browser.url) { _, url in
            if !isAddressFocused { address = url?.absoluteString ?? "" }
        }
        .onChange(of: browser.downloaded) { _, file in
            guard let file else { return }
            browser.downloaded = nil
            Task { await addDownloaded(file) }
        }
        .onChange(of: browser.notice) { _, notice in
            guard let notice else { return }
            browser.notice = nil
            message = BrowserMessage(isError: true, text: notice)
        }
        .onAppear { isAddressFocused = true }
        .sheet(item: $setup) { setup in
            CollectSetupSheet(setup: setup) { title, limit in
                self.setup = nil
                startCollecting(title: title, limit: limit)
            }
            .presentationDetents([.medium, .large])
            .appThemedColorScheme()
        }
        .bookImportPrompts(pending: $pendingImport, books: books, onAdded: { message = .added($0) }, onOpenExisting: { _ in dismiss() })
        .lxAlert(message?.title ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message?.text ?? "")
        }
    }

    // MARK: - Адрес

    private var addressBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 36, height: 36)
                }
                .disabled(isCollecting)
                .accessibilityLabel("Закрыть")
                HStack(spacing: 6) {
                    Image(systemName: browser.url?.scheme == "https" ? "lock.fill" : "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.brandMuted)
                    TextField("Адрес сайта или поиск", text: $address)
                        .focused($isAddressFocused)
                        .keyboardType(.webSearch)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit { browser.go(address) }
                        .disabled(isCollecting)
                    if isAddressFocused && !address.isEmpty {
                        Button { address = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Color.brandMuted)
                        }
                        .accessibilityLabel("Стереть")
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 38)
                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Button {
                    if browser.isLoading { browser.webView.stopLoading() } else { browser.webView.reload() }
                } label: {
                    Image(systemName: browser.isLoading ? "xmark.circle" : "arrow.clockwise")
                        .font(.system(size: 17))
                        .frame(width: 36, height: 36)
                }
                .disabled(browser.url == nil || isCollecting)
                .accessibilityLabel(browser.isLoading ? "Остановить" : "Обновить")
            }
            .foregroundStyle(Color.brandTint)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            ProgressView(value: browser.progress)
                .progressViewStyle(.linear)
                .tint(Color.brandTint)
                .frame(height: 2)
                .opacity(browser.isLoading ? 1 : 0)
        }
    }

    private var startPage: some View {
        VStack(spacing: 14) {
            Image(systemName: "globe")
                .font(.system(size: 44))
                .foregroundStyle(Color.brandTint)
            Text("Книги с сайтов")
                .scaledFont(size: 20, weight: .semibold)
                .foregroundStyle(Color.brandDark)
            VStack(alignment: .leading, spacing: 10) {
                hint("doc.text", String(localized: "Откройте статью или главу и нажмите «В книгу» — текст страницы станет книгой, без меню и рекламы."))
                hint("square.stack.3d.down.right", String(localized: "Книга по главам на разных страницах — «В книгу» → «Собрать главы подряд»: приложение само пройдёт по ссылкам «Следующая глава»."))
                hint("arrow.down.circle", String(localized: "Ссылка на файл книги (EPUB, FB2, MOBI, PDF…) скачивает книгу сразу в библиотеку."))
            }
        }
        .padding(28)
        .frame(maxWidth: 460, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
        .background(Color.brandBackground)
        .onTapGesture { isAddressFocused = false }
    }

    private func hint(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(Color.brandTint)
                .frame(width: 22)
            Text(text)
                .scaledFont(size: 15)
                .foregroundStyle(Color.brandMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Нижняя панель

    @ViewBuilder
    private var bottomBar: some View {
        if isCollecting {
            HStack(spacing: 12) {
                ProgressView()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Собрано глав: \(browser.collectedCount)")
                        .scaledFont(size: 15, weight: .semibold)
                        .foregroundStyle(Color.brandDark)
                    Text(browser.collectedTitle.isEmpty ? String(localized: "Читаю страницу…") : browser.collectedTitle)
                        .scaledFont(size: 13)
                        .foregroundStyle(Color.brandMuted)
                        .lineLimit(1)
                }
                Spacer()
                Button("Стоп") { collecting?.cancel() }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(Color.brandTint)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.cardBackground)
        } else {
            HStack(spacing: 4) {
                Button { browser.webView.goBack() } label: {
                    Image(systemName: "chevron.backward").frame(width: 44, height: 44)
                }
                .disabled(!browser.canGoBack)
                .accessibilityLabel("Назад")
                Button { browser.webView.goForward() } label: {
                    Image(systemName: "chevron.forward").frame(width: 44, height: 44)
                }
                .disabled(!browser.canGoForward)
                .accessibilityLabel("Вперёд")
                Spacer()
                if let name = browser.downloadingName {
                    ProgressView()
                    Text(name)
                        .scaledFont(size: 13)
                        .foregroundStyle(Color.brandMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                }
                Menu {
                    Button { Task { await addPage() } } label: {
                        Label("Только эта страница", systemImage: "doc.text")
                    }
                    Button { Task { await prepareCollecting() } } label: {
                        Label("Собрать главы подряд…", systemImage: "square.stack.3d.down.right")
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isBusy { ProgressView().controlSize(.small) } else { Image(systemName: "plus") }
                        Text("В книгу")
                    }
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 38)
                    .background(Color.brandTint, in: Capsule())
                }
                .disabled(browser.url == nil || isBusy)
                .opacity(browser.url == nil ? 0.4 : 1)
            }
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(Color.brandTint)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color.cardBackground)
        }
    }

    // MARK: - В книгу

    private func addPage() async {
        isBusy = true
        defer { isBusy = false }
        do {
            let page = try await browser.reader.read()
            let parsed = try WebBook.book(page: page, title: "")
            if let book = await BookImportCheck.add(parsed, books: books, context: modelContext, pending: $pendingImport) {
                message = .added(book)
            }
        } catch {
            message = BrowserMessage(isError: true, text: String(localized: "На этой странице не нашлось текста для книги."))
        }
    }

    private func prepareCollecting() async {
        isBusy = true
        defer { isBusy = false }
        guard let page = try? await browser.reader.read(patience: 1) else {
            message = BrowserMessage(isError: true, text: String(localized: "Страница ещё не открылась. Подождите немного и попробуйте снова."))
            return
        }
        setup = CollectSetup(title: WebBook.bookTitle(windowTitle: browser.pageTitle, chapterTitle: page.title), chapterTitle: page.title, next: page.next)
    }

    private func startCollecting(title: String, limit: Int) {
        collecting = Task {
            let result = await browser.collect(limit: limit)
            collecting = nil
            await finishCollecting(result.pages, stop: result.stop, title: title)
        }
    }

    private func finishCollecting(_ pages: [WebPage], stop: WebCollector.Stop, title: String) async {
        guard !pages.isEmpty else {
            if stop != .stopped { message = BrowserMessage(isError: true, text: Self.message(for: stop, count: 0)) }
            return
        }
        do {
            let name = title.isEmpty ? (pages[0].title.isEmpty ? browser.pageTitle : pages[0].title) : title
            let parsed = try WebBook.book(pages: pages, title: name)
            if let book = await BookImportCheck.add(parsed, books: books, context: modelContext, pending: $pendingImport) {
                message = .added(book, note: Self.message(for: stop, count: pages.count))
            }
        } catch {
            message = BrowserMessage(isError: true, text: String(localized: "На собранных страницах не нашлось текста для книги."))
        }
    }

    private func addDownloaded(_ file: URL) async {
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        guard let mode = await ScanImportChoice.ask(file) else { return }
        do {
            let parsed = try await Task.detached(priority: .userInitiated) { try BookImport.parse(file, asPages: mode == .pages) }.value
            if let book = await BookImportCheck.add(parsed, books: books, context: modelContext, pending: $pendingImport) {
                message = .added(book)
            }
        } catch {
            message = BrowserMessage(isError: true, text: BookImport.message(for: error))
        }
    }

    static func message(for stop: WebCollector.Stop, count: Int) -> String {
        switch stop {
        case .limit: String(localized: "Собрано столько глав, сколько вы указали. Чтобы собрать дальше, откройте следующую главу и запустите сборщик снова.")
        case .noNext: count <= 1
            ? String(localized: "На странице не нашлась ссылка «Следующая глава» — в книге одна эта страница.")
            : String(localized: "Дальше ссылки «Следующая глава» нет — похоже, это последняя глава.")
        case .otherSite: String(localized: "Ссылка «дальше» ведёт на другой сайт — сборщик остановился.")
        case .loop: String(localized: "Ссылка «дальше» ведёт на страницу, которая уже есть в книге, — сборщик остановился.")
        case .empty: count == 0
            ? String(localized: "На этой странице не нашлось текста для книги.")
            : String(localized: "Следующая страница без текста — сборщик остановился.")
        case .repeated: String(localized: "Следующая страница повторяет прошлую — сборщик остановился.")
        case .short: String(localized: "Следующая страница намного короче глав — похоже, это оглавление или конец книги. Сборщик остановился.")
        case .failed: String(localized: "Следующая страница не открылась — собранное сохранено.")
        case .stopped: String(localized: "Сборщик остановлен — собранное сохранено.")
        }
    }
}

/// Сообщение браузера: книга добавлена или что-то не вышло
private struct BrowserMessage {
    var isError: Bool
    var text: String

    var title: String { isError ? String(localized: "Не получилось") : String(localized: "Книга добавлена") }

    static func added(_ book: Book, note: String? = nil) -> BrowserMessage {
        let text = String(localized: "«\(book.title)» — в «Моих книгах».")
        return BrowserMessage(isError: false, text: note.map { text + "\n\n" + $0 } ?? text)
    }
}

/// Перед сборкой: что нашли на странице
private struct CollectSetup: Identifiable {
    let id = UUID()
    var title: String
    var chapterTitle: String
    var next: URL?
}

private struct CollectSetupSheet: View {
    let setup: CollectSetup
    let onStart: (String, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var limit = 100

    private static let limits = [10, 25, 50, 100, 250, 500, 1000]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Название книги", text: $title)
                } header: {
                    Text("Название")
                }
                Section {
                    Picker("Глав — не больше", selection: $limit) {
                        ForEach(Self.limits, id: \.self) { Text("\($0)").tag($0) }
                    }
                } footer: {
                    Text("Между главами — пауза в полторы секунды, чтобы не нагружать сайт: сотня глав собирается минут за пять–десять. «Стоп» оставит уже собранное.")
                }
                Section {
                    if !setup.chapterTitle.isEmpty {
                        LabeledContent("Первая глава", value: setup.chapterTitle)
                    }
                    if let next = setup.next {
                        LabeledContent("Следующая") {
                            Text(next.host().map { $0 + next.path() } ?? next.absoluteString)
                                .lineLimit(2)
                                .truncationMode(.middle)
                        }
                    } else {
                        Label("Ссылка «Следующая глава» не нашлась — в книгу попадёт только эта страница.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Color.brandMuted)
                    }
                } header: {
                    Text("На странице")
                }
            }
            .navigationTitle("Собрать главы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Собрать") { onStart(title.trimmingCharacters(in: .whitespaces), limit) }
                }
            }
            .onAppear { title = setup.title }
        }
    }
}
