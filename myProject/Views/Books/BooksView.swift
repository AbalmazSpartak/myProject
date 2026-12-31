import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// «Книги»: библиотека — книги из «Файлов» и из каталога Project Gutenberg; нажатие открывает страницу книги, оттуда — читалка
struct BooksView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Book.addedAt, order: .reverse) private var books: [Book]
    @Query private var profiles: [UserProfile]
    /// Главный экран режима «Чтение»: вместо «‹ Обзор» — Настройки
    var isHome = false
    /// Внутри нижней панели «Чтения»: настройки открываются из «Профиля», шестерёнки здесь нет
    var hasTabBar = false
    /// Раздел зафиксирован (отдельная вкладка «Аудио»): плашка разделов скрыта
    var fixedTab: LibraryTab? = nil
    /// Перейти на вкладку «Подписки» нижней панели; без панели «Подписки» — раздел здесь же
    var openSubscriptions: (() -> Void)? = nil

    @AppStorage(AppDesign.storageKey) private var design = AppDesign.classic.rawValue
    @State private var openedBook: Book?
    /// Книга из раздела «Аудио»: страница книги, поверх — плеер
    @State private var listenBook: Book?
    /// «Читать» и «Плеер» в «Моих книгах»: сразу читалка или плеер, без страницы книги
    @State private var readerBook: Book?
    @State private var playerBook: Book?
    @State private var isImporting = false
    @State private var isShowingCatalog = false
    @State private var isShowingTextImport = false
    @State private var isShowingOPDS = false
    @State private var isShowingFeed = false
    @State private var isShowingBrowser = false
    @State private var errorMessage: String?
    /// Файл похож на книгу из библиотеки — ждёт решения человека
    @State private var pendingImport: PendingBookImport?
    @State private var bookToDelete: Book?
    @State private var isShowingSettings = false
    @State private var searchText = ""
    /// Главная библиотека: поле поиска открывается кружком с лупой в шапке
    @State private var isSearchShown = false
    @FocusState private var isSearchFocused: Bool
    /// «Мои книги» прокручены — под шапкой линия
    @State private var isMineScrolled = false
    @AppStorage("books_tab") private var tab: LibraryTab = .mine
    @AppStorage(CatHouseView.enabledKey) private var showsCat = true
    /// Порядок «Все книги» (группы и признаки); пусто — из прежней настройки «books_sort»
    @AppStorage("books_order") private var orderText = ""
    @AppStorage("books_sort") private var legacySort: String?

    /// Разделы плашки: при нижней панели «Чтения» у «Подписок» своя вкладка — здесь их не повторяем
    /// В Stream озвучки нет — нет и «Аудиокниг» (AppScope)
    private var tabs: [LibraryTab] {
        LibraryTab.allCases.filter { !(hasTabBar && $0 == .subscriptions) && (AppScope.hasVoice || $0 != .audio) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            if let fixedTab {
                Group {
                    switch fixedTab {
                    case .mine: libraryHome
                    case .audio: AudioLibraryView(books: books) { listenBook = $0 }
                    case .subscriptions: subscriptions
                    }
                }
                .frame(maxHeight: .infinity)
            } else {
            // Вкладки — и в пустой библиотеке: сразу видно, где будут книги и откуда их взять.
            // На главной библиотеке разделы — крупные слова в самой шапке (libraryHeader), плашки нет
            if isHome {
            } else if design == AppDesign.sketch.rawValue {
                // Отступы как у сетки книг (20), снизу — просвет, чтобы обложки не подходили вплотную к вкладкам
                SketchTabs(items: tabs, title: \.title, selection: $tab)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 14)
            } else {
                Picker("Раздел", selection: $tab.animation()) {
                    ForEach(tabs) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 12)
            }

            // Разделы листаются и свайпом, плашка переключается вместе с ними
            TabView(selection: $tab) {
                Group {
                    libraryHome
                        .tag(LibraryTab.mine)
                    if tabs.contains(.audio) {
                        AudioLibraryView(books: books) { listenBook = $0 }
                            .tag(LibraryTab.audio)
                    }
                    if tabs.contains(.subscriptions) {
                        subscriptions
                            .tag(LibraryTab.subscriptions)
                    }
                }
                .background {
                    // В «Изучении» библиотека открыта с «Обзора» — свайп от левого края должен вести назад
                    if !isHome { BackSwipePriority() }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            // Раздела нет в плашке, а запомнен он — открываем «Мои книги»
            .onAppear { if !tabs.contains(tab) { tab = .mine } }
            }
        }
        .background(Color.brandBackground.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) { if AppScope.hasVoice { AudiobookRecordingBar() } }
        // Кот в домике — в «Моих книгах», справа внизу над нижней панелью
        .overlay(alignment: .bottomTrailing) {
            if AppScope.hasCat, showsCat, (fixedTab ?? tab) == .mine {
                CatHouseView(width: 104)
                    .padding(.trailing, 6)
            }
        }
        .bookImportPrompts(pending: $pendingImport, books: books, onAdded: { openedBook = $0 }, onOpenExisting: { openedBook = $0 })
        .navigationDestination(item: $openedBook) { book in
            BookDetailView(book: book)
                .toolbar(.hidden, for: .tabBar)
        }
        .navigationDestination(item: $listenBook) { book in
            BookDetailView(book: book, startsListening: true)
                .toolbar(.hidden, for: .tabBar)
        }
        .navigationDestination(item: $readerBook) { book in
            Group {
                if book.isComic {
                    ComicReaderView(book: book)
                } else {
                    BookReaderView(book: book)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
        }
        .navigationDestination(item: $playerBook) { book in
            BookReaderView(book: book, listensOnOpen: true)
                .toolbar(.hidden, for: .navigationBar)
                .toolbar(.hidden, for: .tabBar)
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: UTType.readableBookFiles) { result in
            if case .success(let url) = result {
                Task { await importBook(url) }
            }
        }
        .sheet(isPresented: $isShowingSettings) {
            SettingsView(profile: profiles.first ?? UserProfile.ensureSingle(in: modelContext))
                .appThemedColorScheme()
        }
        .sheet(isPresented: $isShowingCatalog) {
            GutenbergCatalogView()
                .appThemedColorScheme()
        }
        .sheet(isPresented: $isShowingTextImport) {
            TextImportView()
                .appThemedColorScheme()
        }
        .sheet(isPresented: $isShowingOPDS) {
            OPDSCatalogsView()
                .appThemedColorScheme()
        }
        .sheet(isPresented: $isShowingFeed) {
            FeedImportView()
                .appThemedColorScheme()
        }
        .fullScreenCover(isPresented: $isShowingBrowser) {
            WebBrowserView()
                .appThemedColorScheme()
        }
        .lxAlert(String(localized: "Не получилось"), isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .lxAlert(String(localized: "Удалить книгу?"), isPresented: Binding(get: { bookToDelete != nil }, set: { if !$0 { bookToDelete = nil } })) {
            Button("Отмена", role: .cancel) {}
            Button("Удалить", role: .destructive) {
                if let bookToDelete {
                    DailyReminder.forgetBook(bookToDelete.title)
                    LiveAudioDownloader.shared.discard(bookToDelete.id)
                    AudiobookRecorder.shared.discard(bookToDelete.id)
                    BookFontStore.delete(book: bookToDelete.id)
                    ComicStore.delete(book: bookToDelete.id)
                    BookFigureStore.delete(book: bookToDelete.id)
                    AssistantCenter.shared.forget(book: bookToDelete.id)
                    modelContext.delete(bookToDelete)
                }
                modelContext.saveReporting()
            }
        } message: {
            Text(AppScope.isReaderApp
                 ? String(localized: "Закладки, заметки и скачанная озвучка этой книги тоже удалятся.")
                 : String(localized: "Словарь из этой книги и добавленные слова останутся."))
        }
    }

    private var order: Binding<LibraryOrder> {
        Binding(get: { LibraryOrder.decode(orderText) ?? .legacy(legacySort) }, set: { orderText = $0.encoded })
    }

    /// Книги в выбранном порядке; books уже идут от новых добавленных к старым — при полном равенстве порядок остаётся таким
    private var sortedBooks: [Book] {
        order.wrappedValue.sorted(books) { LibraryOrder.Item($0) }
    }

    /// «Мои книги» по варианту C: «Продолжить чтение» и полки; при запросе — найденное карточками
    private var libraryHome: some View {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return LibraryHomeView(
            books: sortedBooks,
            results: filtered(sortedBooks),
            isSearching: !books.isEmpty && !Self.normalized(searchText).isEmpty,
            query: query,
            order: order,
            search: searchField,
            onOpen: { openedBook = $0 },
            // Текст ещё не скачан — страница книги: там кнопка «Загрузить текст»
            onRead: { if $0.isTextPending { openedBook = $0 } else { readerBook = $0 } },
            onListen: { if $0.isTextPending { openedBook = $0 } else { playerBook = $0 } },
            onAdd: {
                if let openSubscriptions { openSubscriptions() } else { withAnimation { tab = .subscriptions } }
            },
            onDelete: { bookToDelete = $0 },
            onSearchAudio: { tab = .audio },
            // На главной поле поиска — под шапкой, по кружку с лупой
            showsSearch: !isHome,
            isScrolled: $isMineScrolled
        )
        // Под концом списка — место для домика кота, он не закрывает последние книги и сортировку
        .contentMargins(.bottom, AppScope.hasCat && showsCat ? 96 : 0, for: .scrollContent)
    }

    /// Поле поиска книг; порядок выбирается в чипе у «Все книги»
    private var searchField: some View { searchBox }

    private var searchBox: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(Color.brandMuted)
            TextField("Поиск книг", text: $searchText)
                .focused($isSearchFocused)
                .scaledFont(size: 16)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(Color.brandMuted)
                }
                .accessibilityLabel("Очистить поиск")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .sketchFrame(design == AppDesign.sketch.rawValue)
    }

    /// Книги, у которых название, подзаголовок, автор, серия, группа или тег содержат запрос
    private func filtered(_ items: [Book]) -> [Book] {
        let query = Self.normalized(searchText)
        guard !query.isEmpty else { return items }
        return items.filter { book in
            ([book.title, book.subtitle, book.author, book.series, book.groupName] + book.tags).contains { Self.normalized($0).contains(query) }
        }
    }

    /// Без регистра, ё как е, ’ как '
    private static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "ё", with: "е")
            .replacingOccurrences(of: "’", with: "'")
    }

    /// Все способы добавить книгу: свой файл — первым и заметнее остальных, дальше текст, каталоги, лента и браузер
    private var subscriptions: some View {
        ScrollView {
            VStack(spacing: 14) {
                AddBookCard { isImporting = true }
                subscriptionRow(icon: "doc.on.clipboard.fill", title: String(localized: "Из вставленного текста"),
                                subtitle: String(localized: "Текст из буфера обмена или набранный — в книгу")) { isShowingTextImport = true }
                subscriptionRow(icon: "books.vertical.fill", title: String(localized: "Каталог бесплатных книг"),
                                subtitle: String(localized: "Классика на английском — бесплатно")) { isShowingCatalog = true }
                subscriptionRow(icon: "building.columns.fill", title: String(localized: "Каталоги OPDS"),
                                subtitle: String(localized: "Библиотеки по адресу: Project Gutenberg, домашняя Calibre и другие")) { isShowingOPDS = true }
                subscriptionRow(icon: "dot.radiowaves.up.forward", title: String(localized: "Лента RSS"),
                                subtitle: String(localized: "Записи блога или сайта — главами книги")) { isShowingFeed = true }
                subscriptionRow(icon: "globe", title: String(localized: "Веб-браузер"),
                                subtitle: String(localized: "Страница или главы с сайта — в книгу, файлы книг — в библиотеку")) { isShowingBrowser = true }
            }
            .padding(20)
        }
    }

    private func subscriptionRow(icon: String, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 26))
                    .foregroundColor(Color.brandTint)
                    .frame(width: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .scaledFont(size: 17, weight: .semibold)
                        .foregroundColor(.brandDark)
                    Text(subtitle)
                        .scaledFont(size: 14)
                        .foregroundColor(Color.brandMuted)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .foregroundColor(Color.brandMuted)
            }
            .padding(16)
            .background(Color.brandTint.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Шапка

    @ViewBuilder
    private var header: some View {
        if isHome && fixedTab == nil { libraryHeader } else { titleHeader }
    }

    /// Линия под шапкой, когда «Мои книги» прокручены. Высота и размер слов при этом не меняются: раньше шапка сжималась,
    /// список от этого сдвигался, шапка снова росла — у самого верха экран дёргался
    private var showsHeaderLine: Bool { tab == .mine && isMineScrolled }

    /// Главная библиотека (вариант B холста «Шапка Библиотеки»): разделы крупными словами — они же заголовок, справа поиск и «?»
    private var libraryHeader: some View {
        let canSearch = tab == .mine && !books.isEmpty
        return VStack(spacing: 8) {
            HStack(spacing: 4) {
                HStack(spacing: 16) {
                    ForEach(tabs) { sectionWord($0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // В «Аудиокнигах» своё поле поиска — кружок прячем, но место оставляем, чтобы слова не прыгали
                Button {
                    if isSearchShown {
                        closeSearch()
                    } else {
                        isSearchShown = true
                        isSearchFocused = true
                    }
                } label: {
                    HeaderCircleLabel {
                        Image(systemName: isSearchShown ? "xmark" : "magnifyingglass")
                            .scaledFont(size: 16, weight: .semibold)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isSearchShown ? "Закрыть поиск" : "Поиск книг")
                .opacity(canSearch ? 1 : 0)
                .disabled(!canSearch)
                .accessibilityHidden(!canSearch)
                HelpButton(topic: .books, isCircled: true)
            }
            .frame(height: 52)

            if isSearchShown && tab == .mine {
                searchBox
                    .padding(.trailing, 4)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .background(Color.brandBackground)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.brandMuted.opacity(0.3)).frame(height: 1).opacity(showsHeaderLine ? 1 : 0)
        }
        .animation(.easeInOut(duration: 0.2), value: showsHeaderLine)
        .animation(.easeInOut(duration: 0.2), value: isSearchShown)
        .onChange(of: tab) { _, new in
            if new != .mine && isSearchShown { closeSearch() }
        }
    }

    private func closeSearch() {
        searchText = ""
        isSearchFocused = false
        isSearchShown = false
    }

    /// Раздел в шапке: выбранный — тёмный с жёлтым мазком маркера («Скетч») или с линией акцента (классический)
    private func sectionWord(_ item: LibraryTab) -> some View {
        let isOn = tab == item
        let isSketch = design == AppDesign.sketch.rawValue
        return Button {
            guard !isOn else { return }
            Haptics.tap()
            withAnimation { tab = item }
        } label: {
            Text(item.title)
                .scaledFont(size: 25, weight: .semibold, design: isSketch ? .rounded : .serif)
                .foregroundStyle(isOn ? Color.brandDark : Color.brandMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 2)
                .background(alignment: .bottom) {
                    if isOn {
                        if isSketch {
                            RoughRoundedRect(radius: 3, seed: 31)
                                .fill(NewStyle.yellow)
                                .frame(height: 6)
                                .rotationEffect(.degrees(-1.4))
                                .offset(y: -3)
                        } else {
                            Capsule()
                                .fill(Color.brandTint)
                                .frame(height: 3)
                                .offset(y: 4)
                        }
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }

    /// Подписки и библиотека, открытая с «Обзора»: заголовок, «?» и «‹ Обзор»
    private var titleHeader: some View {
        HStack {
            if !isHome {
                Button(action: { dismiss() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text("Обзор")
                    }
                    .scaledFont(size: 17, weight: .semibold)
                    .foregroundColor(.brandDark)
                }
            }
            Spacer()
            HStack(spacing: 16) {
                HelpButton(topic: .books)
                if !hasTabBar {
                    Button { isShowingSettings = true } label: {
                        Image(systemName: "gearshape.fill")
                            .scaledFont(size: 20)
                            .foregroundColor(.brandDark)
                    }
                    .accessibilityLabel("Настройки")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .frame(minHeight: isHome ? 52 : nil)
        .overlay {
            if isHome {
                // Крупный заголовок слева, как в дизайне LexiStream
                HStack {
                    Text(fixedTab?.title ?? String(localized: "Библиотека"))
                        .scaledFont(size: design == AppDesign.sketch.rawValue ? 38 : 34, weight: .semibold, design: design == AppDesign.sketch.rawValue ? .rounded : .serif)
                        .foregroundColor(.brandDark)
                        .padding(.leading, 20)
                    Spacer()
                }
                .padding(.top, 8)
                .allowsHitTesting(false)
            } else {
                Text("Книги")
                    .scaledFont(size: 20, weight: .bold)
                    .foregroundColor(.brandDark)
                    .padding(.top, 8)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Загрузка из «Файлов»

    private func importBook(_ url: URL) async {
        // Скан без текста — спросим: страницы как фото или распознать текст
        guard let mode = await ScanImportChoice.ask(url) else { return }
        // Ход — капсулой (BookImportProgress): над нижней панелью, в шапке читалки у ▶ или вверху экрана
        let progress = BookImportProgress.shared
        progress.begin()
        defer { progress.end() }
        do {
            let report = progress.report
            let parsed = try await Task.detached(priority: .userInitiated) {
                try BookImport.parse(url, asPages: mode == .pages, progress: report)
            }.value
            // Дубль или другое издание — спросим; новая книга добавляется сразу
            if let book = await BookImportCheck.add(parsed, books: books, context: modelContext, pending: $pendingImport) {
                openedBook = book
            }
        } catch {
            errorMessage = BookImport.message(for: error)
        }
    }
}

/// «Добавить книгу» — первая карточка «Подписок»: файл из «Файлов». Залита цветом кнопок, в «Скетче» — жёлтая с контуром
private struct AddBookCard: View {
    let action: () -> Void
    @AppStorage(AppDesign.storageKey) private var design = AppDesign.classic.rawValue

    private var isSketch: Bool { design == AppDesign.sketch.rawValue }

    var body: some View {
        Button(action: action) {
            if isSketch {
                content.newCard(radius: 14, fill: NewStyle.yellow, shadow: NewStyle.yellowShadow, offset: 4)
            } else {
                content.background(Color.brandButton, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .buttonStyle(.plain)
    }

    private var content: some View {
        HStack(spacing: 14) {
            Image(systemName: "plus")
                .font(.system(size: 26, weight: .semibold))
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text("Добавить книгу")
                    .scaledFont(size: 19, weight: .semibold)
                Text("Файл EPUB, FB2, MOBI, PDF и другие")
                    .scaledFont(size: 14)
            }
            .multilineTextAlignment(.leading)
            Spacer()
        }
        .foregroundStyle(isSketch ? NewStyle.onYellow : Color.brandOnButton)
        .padding(.horizontal, 16)
        .padding(.vertical, 20)
        .contentShape(Rectangle())
    }
}

/// Разделы библиотеки на плашке
enum LibraryTab: String, CaseIterable, Identifiable {
    case mine, audio, subscriptions

    var id: Self { self }

    var title: String {
        switch self {
        case .mine: String(localized: "Мои книги")
        case .audio: String(localized: "Аудиокниги")
        case .subscriptions: String(localized: "Подписки")
        }
    }
}

/// Листание разделов не перехватывает свайп от левого края: сначала iOS проверяет, не «назад» ли это
private struct BackSwipePriority: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { Probe() }
    func updateUIView(_ uiView: UIView, context: Context) {}

    private final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            // Иерархия страниц собирается чуть позже — связываем жесты на следующем шаге
            Task { @MainActor [weak self] in self?.connect() }
        }

        private func connect() {
            var view = superview
            while let current = view, !((current as? UIScrollView)?.isPagingEnabled ?? false) { view = current.superview }
            var responder: UIResponder? = self
            while let current = responder, !(current is UIViewController) { responder = current.next }
            guard let pager = view as? UIScrollView,
                  let back = (responder as? UIViewController)?.navigationController?.interactivePopGestureRecognizer else { return }
            pager.panGestureRecognizer.require(toFail: back)
        }
    }
}

/// Пустой раздел: значок, заголовок и пояснение
struct TabPlaceholder: View {
    let icon: String
    var title: String?
    let text: String

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 40))
                .foregroundColor(Color.brandTint.opacity(0.6))
            if let title {
                Text(title)
                    .scaledFont(size: 20, weight: .bold)
                    .foregroundColor(.brandDark)
                    .multilineTextAlignment(.center)
            }
            Text(text)
                .scaledFont(size: 16)
                .foregroundColor(Color.brandMuted)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(.horizontal, 36)
        .frame(maxWidth: .infinity)
    }
}

/// Обложка, автор и сколько прочитано
struct BookCard: View {
    let book: Book
    let action: () -> Void
    @AppStorage(AppDesign.storageKey) private var design = AppDesign.classic.rawValue

    var body: some View {
        if design == AppDesign.sketch.rawValue {
            sketch
        } else {
            classic
        }
    }

    /// «Скетч»: контур и жёлтая смещённая тень, полоска прогресса с контуром
    private var sketch: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                NewCover(book: book, shadow: NewStyle.yellow, offset: 5)
                    .padding(.trailing, 5)
                if !book.author.isEmpty {
                    Text(book.author)
                        .scaledFont(size: 15, design: .rounded)
                        .tracking(0.3)
                        .foregroundColor(Color.brandMuted)
                        .lineLimit(1)
                }
                SketchProgress(value: book.progress)
            }
        }
        .buttonStyle(.plain)
    }

    private var classic: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                // Пропорция книги 2:3 — карточка растёт с шириной колонки, а не режет обложку
                Color.clear
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .overlay { BookCover(data: book.coverData, title: book.title) }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .shadow(color: .black.opacity(0.12), radius: 6, x: 0, y: 3)
                // Название — на обложке, под ней только автор
                if !book.author.isEmpty {
                    Text(book.author)
                        .scaledFont(size: 13)
                        .foregroundColor(Color.brandMuted)
                        .lineLimit(1)
                }
                ProgressView(value: book.progress)
                    .tint(Color.brandTint)
            }
        }
        .buttonStyle(.plain)
    }
}

/// Обложка книги; без картинки — цветная плашка с названием
struct BookCover: View {
    let data: Data?
    let title: String
    /// Автор — только для «Скетча»: на макете он мелкими буквами внизу обложки
    var author: String = ""

    /// Заливка и цвет текста пяти обложек макета «Скетча»; выбор по названию — у книги всегда одна и та же
    private static let sketchCovers: [(fill: Color, text: Color)] = [
        (Color(hex: 0xB8AFA0), Color(hex: 0x1E1E1C)),
        (Color(hex: 0x3E4A3A), .white),
        (Color(hex: 0x7B4433), .white),
        (Color(hex: 0x5A6E8C), .white),
        (Color(hex: 0xE2EFDC), Color(hex: 0x1E1E1C))
    ]

    var body: some View {
        if let data, let image = CoverCache.image(data) {
            // Обложка целиком; поля другой пропорции — размытая копия, без обрезки
            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 18)
                    .opacity(0.6)
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            }
        } else if AppDesign.isSketch {
            let look = Self.sketchCovers[Int(StableSeed.of(title) % UInt64(Self.sketchCovers.count))]
            ZStack(alignment: .topLeading) {
                look.fill
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .scaledFont(size: 19, weight: .bold, design: .serif)
                        .lineSpacing(1)
                        .multilineTextAlignment(.leading)
                        .minimumScaleFactor(0.6)
                    Spacer(minLength: 8)
                    if !author.isEmpty {
                        Text(author.uppercased())
                            .scaledFont(size: 9)
                            .tracking(1.2)
                            .lineLimit(2)
                    }
                }
                .foregroundStyle(look.text)
                .padding(.horizontal, 12)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        } else {
            ZStack {
                LinearGradient(colors: [Color.brandTint.opacity(0.75), Color.brandTint.opacity(0.45)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Text(title)
                    .scaledFont(size: 17, weight: .semibold, design: .serif)
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(12)
            }
        }
    }
}
