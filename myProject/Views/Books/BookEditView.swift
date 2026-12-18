import SwiftUI
import SwiftData
import PhotosUI
import UniformTypeIdentifiers

/// «Изменить книгу»: обложка, название, автор, подзаголовок, серия, издание, язык, темы, описание.
/// Правки копятся в черновике и пишутся в книгу по «Сохранить». Поиск в Open Library заполняет поля без замка
struct BookEditView: View {
    @Bindable var book: Book

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var draft: BookEditDraft
    /// Как было при открытии окна — для «Сбросить изменения»
    @State private var original: BookEditDraft
    /// Язык по тексту книги — подпись у «Авто»
    @State private var detectedLanguage: String?
    @State private var coverItem: PhotosPickerItem?
    @State private var isImportingCover = false
    @State private var isShowingLabels = false
    @State private var isConfirmingDiscard = false
    @State private var isSearching = false
    @State private var candidates: [OpenLibrary.Candidate] = []
    @State private var isShowingResults = false
    /// Что сделал поиск: «Из Open Library: … Изменено: …»
    @State private var searchNote: String?
    @State private var errorMessage: String?

    init(book: Book) {
        self.book = book
        let draft = BookEditDraft(book)
        _draft = State(initialValue: draft)
        _original = State(initialValue: draft)
    }

    private var isChanged: Bool { draft != original }
    private var canSave: Bool { !BookMetadata.line(draft.title).isEmpty && !draft.hasBadSeriesNumbers }
    private var canSearch: Bool { !BookMetadata.line(draft.title).isEmpty || BookMetadata.isbn(from: draft.isbn) != nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    coverSection
                    field(String(localized: "Название"), text: $draft.title, lock: .title, isRequired: true)
                    field(String(localized: "Подзаголовок"), text: $draft.subtitle, lock: .subtitle)
                    field(String(localized: "Автор"), text: $draft.author, lock: .author)
                    seriesFields
                    field(String(localized: "Издатель"), text: $draft.publisher, lock: .publisher)
                    field(String(localized: "Дата издания"), text: $draft.published, prompt: String(localized: "Например, 1865 или 2008-06-27"),
                          lock: .published, keyboard: .numbersAndPunctuation)
                    field(String(localized: "ISBN"), text: $draft.isbn, prompt: "9780141439761", lock: .isbn, keyboard: .numbersAndPunctuation)
                    field(String(localized: "Номер в источнике"), text: $draft.identifier, prompt: String(localized: "Адрес или номер книги"))
                    if !book.isComic { languageField }
                    field(String(localized: "Темы"), text: $draft.subjects, prompt: String(localized: "Через запятую"), lock: .subjects)
                    summaryField
                    labelsRow
                    onlineSection
                    if isChanged {
                        LXButton(title: String(localized: "Сбросить изменения"), systemImage: "arrow.uturn.backward", style: .outline) {
                            draft = original
                            searchNote = nil
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: PadLayout.columnWidth)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.brandBackground.ignoresSafeArea())
            .navigationTitle("Изменить")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") {
                        if isChanged { isConfirmingDiscard = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить", action: save)
                        .fontWeight(.semibold)
                        .disabled(!canSave || !isChanged)
                }
            }
            // Смахнуть окно с несохранёнными правками нельзя — только «Отмена» с вопросом
            .interactiveDismissDisabled(isChanged)
            .lxDialog(String(localized: "Не сохранять изменения?"), isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                Button(String(localized: "Не сохранять"), role: .destructive) { dismiss() }
                Button(String(localized: "Продолжить правку"), role: .cancel) {}
            }
            .lxAlert(String(localized: "Не получилось"), isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .sheet(isPresented: $isShowingLabels) {
                BookLabelsView(book: book)
                    .presentationDetents([.medium, .large])
                    .appThemedColorScheme()
            }
            .sheet(isPresented: $isShowingResults) {
                BookMetadataSearchView(candidates: candidates) { candidate in
                    Task { await fill(from: candidate) }
                }
                .appThemedColorScheme()
            }
            .fileImporter(isPresented: $isImportingCover, allowedContentTypes: [.image]) { result in
                guard case .success(let url) = result else { return }
                Task { await useCover(from: url) }
            }
            .onChange(of: coverItem) { _, item in
                guard let item else { return }
                Task { await useCover(from: item) }
            }
            .task { await detectLanguage() }
        }
    }

    // MARK: - Обложка

    private var coverSection: some View {
        HStack(alignment: .top, spacing: 16) {
            Color.clear
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .frame(width: 110)
                .overlay { BookCover(data: draft.cover, title: draft.title) }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .sketchFrame(AppDesign.isSketch, radius: 6, shadow: NewStyle.peach, offset: 4)
                .padding(.trailing, AppDesign.isSketch ? 4 : 0)
            VStack(alignment: .leading, spacing: 2) {
                LXSectionLabel(text: String(localized: "Обложка"))
                    .padding(.bottom, 4)
                // Подпись PhotosPicker — Sendable-замыкание: без вызова методов окна (главный поток), как в «Другом издании»
                PhotosPicker(selection: $coverItem, matching: .images) {
                    Label("Из фото", systemImage: "photo")
                        .scaledFont(size: 15, weight: .semibold)
                        .foregroundStyle(AppDesign.isSketch ? Color.brandDark : Color.brandTint)
                        .frame(minHeight: 40, alignment: .leading)
                        .contentShape(Rectangle())
                }
                Button { isImportingCover = true } label: { coverAction("Из файлов", systemImage: "folder") }
                if draft.cover != nil {
                    Button { draft.cover = nil } label: { coverAction("Убрать обложку", systemImage: "trash", isDestructive: true) }
                }
                Button { toggleLock(.cover) } label: {
                    let isLocked = draft.locked.contains(.cover)
                    coverAction(isLocked ? "Под замком" : "Без замка", systemImage: isLocked ? "lock.fill" : "lock.open")
                }
                .accessibilityHint("Поиск в интернете не меняет обложку под замком")
            }
            .buttonStyle(.plain)
        }
    }

    private func coverAction(_ title: LocalizedStringKey, systemImage: String, isDestructive: Bool = false) -> some View {
        Label(title, systemImage: systemImage)
            .scaledFont(size: 15, weight: .semibold)
            .foregroundStyle(isDestructive ? Color.red : (AppDesign.isSketch ? Color.brandDark : Color.brandTint))
            .frame(minHeight: 40, alignment: .leading)
            .contentShape(Rectangle())
    }

    private func useCover(from item: PhotosPickerItem) async {
        defer { coverItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            errorMessage = String(localized: "Не удалось открыть эту картинку.")
            return
        }
        await setCover(data)
    }

    private func useCover(from url: URL) async {
        let data = await Task.detached(priority: .userInitiated) { () -> Data? in
            let isAccessing = url.startAccessingSecurityScopedResource()
            defer { if isAccessing { url.stopAccessingSecurityScopedResource() } }
            return try? Data(contentsOf: url)
        }.value
        guard let data else {
            errorMessage = String(localized: "Не удалось открыть эту картинку.")
            return
        }
        await setCover(data)
    }

    /// Обложка уменьшается до 900 точек (JPEG): снимок с камеры весит мегабайты, а показывается маленьким
    private func setCover(_ data: Data) async {
        let prepared = await Task.detached(priority: .userInitiated) { ComicBook.cover(from: data) }.value
        guard let prepared else {
            errorMessage = String(localized: "Не удалось открыть эту картинку.")
            return
        }
        draft.cover = prepared
    }

    // MARK: - Поля

    private func field(_ label: String, text: Binding<String>, prompt: String? = nil, lock: BookMetadata.Field? = nil,
                       isRequired: Bool = false, keyboard: UIKeyboardType = .default) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            LXSectionLabel(text: isRequired ? label + " *" : label)
            HStack(spacing: 4) {
                TextField(prompt ?? label, text: text)
                    .keyboardType(keyboard)
                    .autocorrectionDisabled(keyboard != .default)
                    .scaledFont(size: 16)
                    .foregroundStyle(Color.brandDark)
                if let lock { lockButton(lock) }
            }
            .padding(.leading, 14)
            .padding(.trailing, lock == nil ? 14 : 2)
            .frame(minHeight: 48)
            .lxPlate(radius: 12)
        }
    }

    private func lockButton(_ field: BookMetadata.Field) -> some View {
        let isLocked = draft.locked.contains(field)
        return Button { toggleLock(field) } label: {
            Image(systemName: isLocked ? "lock.fill" : "lock.open")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isLocked ? Color.brandTint : Color.brandMuted)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isLocked ? String(localized: "Под замком") : String(localized: "Без замка"))
        .accessibilityHint("Поиск в интернете не меняет поле под замком")
    }

    private func toggleLock(_ field: BookMetadata.Field) {
        if draft.locked.contains(field) { draft.locked.remove(field) } else { draft.locked.insert(field) }
    }

    private var seriesFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            field(String(localized: "Серия"), text: $draft.series, prompt: String(localized: "Название серии"))
            HStack(spacing: 12) {
                field(String(localized: "Номер в серии"), text: $draft.seriesIndex, prompt: "1", keyboard: .decimalPad)
                field(String(localized: "Всего в серии"), text: $draft.seriesTotal, prompt: "7", keyboard: .numberPad)
            }
            if draft.hasBadSeriesNumbers {
                Text("Номер и «всего в серии» — числа, например 2 или 2.5.")
                    .scaledFont(size: 12)
                    .foregroundStyle(Color.red)
            }
        }
    }

    private var summaryField: some View {
        VStack(alignment: .leading, spacing: 6) {
            LXSectionLabel(text: String(localized: "Описание"))
            HStack(alignment: .top, spacing: 4) {
                TextField(String(localized: "Описание книги"), text: $draft.summary, axis: .vertical)
                    .lineLimit(4...14)
                    .scaledFont(size: 16)
                    .foregroundStyle(Color.brandDark)
                    .padding(.vertical, 13)
                lockButton(.summary)
            }
            .padding(.leading, 14)
            .padding(.trailing, 2)
            .lxPlate(radius: 12)
        }
    }

    // MARK: - Язык

    private static let languageCodes = ["en", "ru", "uk", "be", "de", "fr", "es", "it", "pt", "nl", "pl", "cs",
                                        "sv", "no", "da", "fi", "hu", "tr", "el", "he", "ar", "zh", "ja", "ko"]

    private var languageCodes: [String] {
        let extra = [draft.language, detectedLanguage ?? ""].filter { !$0.isEmpty && !Self.languageCodes.contains($0) }
        return Self.languageCodes + Array(Set(extra)).sorted()
    }

    private var autoLanguageTitle: String {
        detectedLanguage.map { String(localized: "Авто (\(Self.languageName($0)))") } ?? String(localized: "Авто")
    }

    private var languageField: some View {
        VStack(alignment: .leading, spacing: 6) {
            LXSectionLabel(text: String(localized: "Язык"))
            Menu {
                Picker(String(localized: "Язык"), selection: $draft.language) {
                    Text(autoLanguageTitle).tag("")
                    ForEach(languageCodes, id: \.self) { code in
                        Text(Self.languageName(code)).tag(code)
                    }
                }
            } label: {
                HStack {
                    Text(draft.language.isEmpty ? autoLanguageTitle : Self.languageName(draft.language))
                        .foregroundStyle(Color.brandDark)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .foregroundStyle(Color.brandMuted)
                }
                .scaledFont(size: 16)
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
                .lxPlate(radius: 12)
            }
            Text("По языку выбираются голос для чтения вслух и перевод слов. «Авто» — язык определяется по тексту книги.")
                .scaledFont(size: 12)
                .foregroundStyle(Color.brandMuted)
        }
    }

    static func languageName(_ code: String) -> String {
        AppLanguage.displayLocale.localizedString(forLanguageCode: code)?.capitalized ?? code
    }

    private func detectLanguage() async {
        guard !book.isComic else { return }
        let data = book.chaptersData
        detectedLanguage = await Task.detached(priority: .utility) {
            BookLanguage.detect((try? JSONDecoder().decode([BookChapter].self, from: data)) ?? [])
        }.value
    }

    // MARK: - Группа и теги

    private var labelsSummary: String {
        let parts = [BookLabels.clean(book.groupName)].filter { !$0.isEmpty } + BookLabels.all(book.tags)
        return parts.isEmpty ? String(localized: "Нет — добавить") : parts.joined(separator: " · ")
    }

    private var labelsRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            LXSectionLabel(text: String(localized: "Группа и теги"))
            Button { isShowingLabels = true } label: {
                HStack {
                    Text(labelsSummary)
                        .foregroundStyle(Color.brandDark)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(Color.brandMuted)
                }
                .scaledFont(size: 16)
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
                .lxPlate(radius: 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Из интернета

    private var onlineSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            LXSectionLabel(text: String(localized: "Из интернета"))
            Text("Сведения и обложку найдём в Open Library — бесплатной базе книг — по ISBN или по названию и автору. Поля под замком не изменятся.")
                .scaledFont(size: 13)
                .foregroundStyle(Color.brandMuted)
            if let searchNote {
                Text(searchNote)
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Color.brandDark)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.brandFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            LXButton(title: isSearching ? String(localized: "Ищем…") : String(localized: "Заполнить автоматически"),
                     systemImage: "wand.and.stars", style: .soft, isEnabled: canSearch && !isSearching) {
                Task { await autoFill() }
            }
            LXButton(title: String(localized: "Выбрать из найденного…"), systemImage: "magnifyingglass", style: .outline,
                     isEnabled: canSearch && !isSearching) {
                Task { await findCandidates() }
            }
            HStack {
                Button { draft.locked = Set(BookMetadata.Field.allCases) } label: { Label("Закрыть все замки", systemImage: "lock.fill") }
                Spacer()
                Button { draft.locked = [] } label: { Label("Открыть все", systemImage: "lock.open") }
            }
            .scaledFont(size: 14, weight: .semibold)
            .foregroundStyle(AppDesign.isSketch ? Color.brandDark : Color.brandTint)
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
    }

    /// Первое найденное — сразу в поля
    private func autoFill() async {
        isSearching = true
        defer { isSearching = false }
        do {
            let found = try await OpenLibrary.search(title: draft.title, author: draft.author, isbn: draft.isbn)
            guard let best = found.first else {
                searchNote = String(localized: "В Open Library ничего не нашлось. Проверьте название или впишите ISBN.")
                return
            }
            try await apply(best)
        } catch {
            errorMessage = OpenLibrary.failureText(error)
        }
    }

    /// Список найденного — человек выбирает издание сам
    private func findCandidates() async {
        isSearching = true
        defer { isSearching = false }
        do {
            candidates = try await OpenLibrary.search(title: draft.title, author: draft.author, isbn: draft.isbn)
            if candidates.isEmpty {
                searchNote = String(localized: "В Open Library ничего не нашлось. Проверьте название или впишите ISBN.")
            } else {
                isShowingResults = true
            }
        } catch {
            errorMessage = OpenLibrary.failureText(error)
        }
    }

    private func fill(from candidate: OpenLibrary.Candidate) async {
        isSearching = true
        defer { isSearching = false }
        do {
            try await apply(candidate)
        } catch {
            errorMessage = OpenLibrary.failureText(error)
        }
    }

    private func apply(_ candidate: OpenLibrary.Candidate) async throws {
        let result = try await OpenLibrary.details(candidate)
        let changed = draft.apply(result)
        let names = changed.map(BookEditDraft.name).joined(separator: ", ")
        searchNote = changed.isEmpty
            ? String(localized: "Нашлась «\(candidate.title)», но нового для полей без замка в ней нет.")
            : String(localized: "Из Open Library: «\(candidate.title)». Изменено: \(names). Проверьте и нажмите «Сохранить»; не то — «Сбросить изменения».")
    }

    // MARK: - Сохранить

    private func save() {
        book.title = BookMetadata.line(draft.title)
        book.author = BookMetadata.line(draft.author)
        // Обложку (большие данные во внешнем файле) переписываем, только если её поменяли
        if draft.cover != original.cover { book.coverData = draft.cover }
        book.metadata = draft.metadata
        book.language = draft.language
        book.lockedFields = BookMetadata.Field.allCases.filter(draft.locked.contains).map(\.rawValue)
        modelContext.saveReporting()
        dismiss()
    }
}
