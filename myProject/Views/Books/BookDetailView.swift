import SwiftUI
import SwiftData
import PencilKit

/// Место в книге: абзац от её начала и слова в нём — они подсветятся на несколько секунд
nonisolated struct BookPlace: Hashable, Sendable {
    let paragraph: Int
    var range = NSRange(location: 0, length: 0)
    /// Только посмотреть — пометку, героя, найденное: ушли, не перелистнув, — «Вы остановились здесь» остаётся прежним
    var isGlance = false
}

/// Как открыть книгу с её страницы: текст или плеер; с места чтения, с главы или с найденного места
struct BookOpening: Hashable {
    enum Mode { case text, player, livePlayer }
    var mode = Mode.text
    /// Слушать с начала этой главы (номер с нуля)
    var chapter: Int?
    /// Открыть текст на этом месте
    var place: BookPlace?
}

/// Страница книги: обложка и название, «Вы остановились здесь», главы, пометки, герои и поиск; ниже — описание, озвучка,
/// сведения. «Продолжить» и «Плеер» — всегда внизу. Макет — design/stream-book-player (вариант Б).
/// Открывается нажатием на книгу в библиотеке; читалка — следующим шагом
struct BookDetailView: View {
    @Bindable var book: Book
    /// Открыта кнопкой «Слушать» из раздела «Аудио»: сразу открыть плеер (звук — по ▶️)
    let startsListening: Bool

    private enum Sheet: Identifiable {
        case edit, labels, level, dictionary, chapters, marks, names, search, audio, voice
        var id: Self { self }
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(BookPersonalFit.levelKey) private var readerLevel = ""
    @AppStorage(ReaderSpeech.speedKey) private var speed = 1.0
    @Query private var lists: [WordList]

    /// Главы, слова и язык книги: разбираются один раз, в фоне; nil — ещё разбираются
    @State private var outline: BookOutline?
    @State private var audio: BookAudio
    /// Уровень английской книги (A1–C2); считается в фоне, хранится в Caches
    @State private var difficulty: BookDifficulty?
    /// «Для вас»: оценка по «Моему уровню» и словарю; словарь перечитывается после читалки и карточек
    @State private var dictionary = BookWordStatusSnapshot(statuses: [:])
    @State private var personal: BookPersonalFit?
    /// Сколько закладок, заметок и рисунков в книге
    @State private var marks = 0
    @State private var isLoadingText = false
    @State private var textError: String?

    /// Читалка или плеер поверх страницы
    @State private var opening: BookOpening?
    @State private var didAutoListen = false
    @State private var sheet: Sheet?
    /// Что открыть, когда окно закроется: книгу на выбранном месте или следующее окно
    @State private var pendingAction: (() -> Void)?
    /// Имена по всей книге — считаются при первом открытии «Героев»
    @State private var names: [BookName]?
    /// Запрос поиска остаётся, пока открыта страница
    @State private var query = ""
    /// Открытая рукописная заметка
    @State private var sketch: BookSketch?
    @State private var isReviewingBookWords = false
    /// Название ушло под шапку при прокрутке — показываем его в шапке
    @State private var showsTitle = false
    /// Невысокий экран: обложка и цитата короче, чтобы место чтения и кнопки были видны сразу
    @State private var isShort = false

    init(book: Book, startsListening: Bool = false) {
        self.book = book
        self.startsListening = startsListening
        _audio = State(initialValue: BookAudio(book: book))
    }

    private var isLarge: Bool { typeSize >= .xxLarge }
    private var isStarted: Bool { book.position > 0 }
    /// Книгу ещё не открывали: сначала о чём она, потом — с чего начинается
    private var isNew: Bool { !isStarted && !book.isComic && !book.isTextPending }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                BookPageHeader(book: book, difficulty: difficulty, personal: personal, isLarge: isLarge, isShort: isShort) { sheet = .level }
                main
                details
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 28)
            .frame(maxWidth: PadLayout.columnWidth)
            .frame(maxWidth: .infinity)
        }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 96 } action: { _, isScrolled in
            withAnimation(.easeInOut(duration: 0.2)) { showsTitle = isScrolled }
        }
        .onGeometryChange(for: Bool.self) { $0.size.height < 625 } action: { isShort = $0 }
        .background(Color.brandBackground.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) { actionBar }
        // Читалка в дневной теме делает светлым весь стек; страница книги держит тему приложения сама
        .appThemedColorScheme()
        .toolbar(.visible, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .modifier(BookAudioUpdates(audio: audio))
        .navigationDestination(item: $opening) { destination($0) }
        .sheet(item: $sheet, onDismiss: runPending) { content(of: $0).appThemedColorScheme() }
        .sheet(item: $sketch, onDismiss: runPending) { sketch in
            SketchEditorSheet(quote: sketch.quote, initial: sketch.drawing, place: place(of: sketch),
                              onSave: { save(sketch, drawing: $0) },
                              onDelete: { save(sketch, drawing: nil) },
                              onGoTo: { pendingAction = { read(at: BookPlace(paragraph: sketch.paragraph, range: NSRange(location: sketch.location, length: 0), isGlance: true)) } })
                .appThemedColorScheme()
        }
        .fullScreenCover(isPresented: $isReviewingBookWords) {
            if let bookList {
                FlashcardsView(filter: .list(bookList))
                    .appThemedColorScheme()
            }
        }
        .task { await load() }
        .onAppear(perform: countMarks)
        .onChange(of: readerLevel) { _, _ in updatePersonal() }
        // Язык поменяли в «Изменить сведения»: уровень считается только у английских книг, у озвучки — другой голос
        .onChange(of: book.language) { _, _ in
            difficulty = nil
            personal = nil
            audio.refreshNeural()
            Task { await refreshLevel() }
        }
        // Вернулись из читалки: слова могли выучить, начало книги — убрать, пометки — добавить
        .onChange(of: opening == nil) { _, isBack in
            guard isBack else { return }
            countMarks()
            audio.refreshNeural()
            audio.refreshLive()
            Task {
                await loadOutline()
                await refreshLevel()
            }
        }
        .onChange(of: isReviewingBookWords) { _, isReviewing in if !isReviewing { Task { await refreshLevel() } } }
    }

    // MARK: - Верх страницы

    /// Место чтения, начало новой книги или «текст ещё не скачан»; под ним — плитки
    @ViewBuilder
    private var main: some View {
        if book.isComic {
            if isStarted { ComicPlaceCard(book: book).padding(.top, 16) }
        } else if book.isTextPending {
            BookPendingCard(isLoading: isLoadingText, error: textError) { Task { await loadText(silently: false) } }
                .padding(.top, 16)
        } else {
            if isNew {
                if !book.summary.isEmpty { BookAboutText(text: book.summary).padding(.top, 18) }
                BookBeginningCard(outline: outline, speed: AppScope.hasVoice ? speed : nil).padding(.top, 16)
            } else {
                BookPlaceCard(book: book, outline: outline, phraseLines: isShort ? 2 : isLarge ? 4 : 3).padding(.top, 16)
            }
            BookPageTiles(chapters: outline?.numbering.count, marks: marks, isLarge: isLarge) { tile in
                sheet = switch tile {
                case .chapters: .chapters
                case .marks: .marks
                case .names: .names
                case .search: .search
                }
            }
            .padding(.top, 12)
        }
    }

    @ViewBuilder
    private var details: some View {
        Group {
            if !book.isComic, !book.isTextPending {
                bookWordsCard
                // Выпуск-читалка (AppScope): словаря из книги нет
                if AppScope.hasBookDictionary, AppMode.tapTranslationEnabled {
                    LXButton(title: String(localized: "Слова из книги"), systemImage: "text.book.closed", style: .soft) { sheet = .dictionary }
                }
            }
            if !book.summary.isEmpty, !isNew {
                BookSection(title: String(localized: "О книге")) { BookAboutText(text: book.summary) }
            }
            if AppScope.hasVoice, !book.isComic {
                BookAudioSection(audio: audio, onOpen: { sheet = .audio }, onLive: { opening = BookOpening(mode: .livePlayer) },
                                 onVoice: { sheet = .voice })
            }
            if !facts.isEmpty {
                BookSection(title: String(localized: "Сведения")) { BookFactsCard(facts: facts) }
            }
            BookSection(title: String(localized: "Группа и теги")) {
                BookLabelChips(group: BookLabels.clean(book.groupName), tags: BookLabels.all(book.tags)) { sheet = .labels }
            }
            if !book.subjects.isEmpty {
                BookSection(title: String(localized: "Темы")) {
                    Text(BookSubjects.tidy(book.subjects).joined(separator: " · "))
                        .scaledFont(size: 15)
                        .lineSpacing(3)
                        .foregroundStyle(Color.brandMuted)
                }
            }
        }
        .padding(.top, 26)
    }

    // MARK: - Шапка и низ

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Text(book.title)
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(Color.brandDark)
                .lineLimit(1)
                .opacity(showsTitle ? 1 : 0)
                .accessibilityHidden(!showsTitle)
        }
        ToolbarItem(placement: .topBarTrailing) {
            LXMenu {
                Button { sheet = .edit } label: { Label("Изменить сведения", systemImage: "pencil") }
                Button { sheet = .labels } label: { Label("Группа и теги", systemImage: "tag") }
            } label: {
                Image(systemName: "ellipsis")
                    .accessibilityLabel("Ещё")
            }
        }
    }

    private var actionBar: some View {
        let read = BookActionBar.Action(title: isStarted ? String(localized: "Продолжить") : String(localized: "Читать"), icon: "book.closed") {
            opening = BookOpening()
        }
        let listen = BookActionBar.Action(title: String(localized: "Плеер"), icon: "headphones") {
            // Текста ещё нет, а запись есть — слушать можно только её
            opening = BookOpening(mode: book.isTextPending && audio.keepLive() ? .livePlayer : .player)
        }
        if book.isTextPending, AppScope.hasVoice { return BookActionBar(main: listen) }
        return BookActionBar(main: read, second: AppScope.hasVoice && !book.isComic ? listen : nil)
    }

    // MARK: - Окна и переходы

    @ViewBuilder
    private func destination(_ opening: BookOpening) -> some View {
        if book.isComic {
            ComicReaderView(book: book)
                .toolbar(.hidden, for: .navigationBar)
        } else {
            BookReaderView(book: book, listensOnOpen: opening.mode != .text, listenFromChapter: opening.chapter,
                           opensLive: opening.mode == .livePlayer, opensAt: opening.place)
                .toolbar(.hidden, for: .navigationBar)
        }
    }

    @ViewBuilder
    private func content(of sheet: Sheet) -> some View {
        switch sheet {
        case .edit:
            BookEditView(book: book)
        case .labels:
            BookLabelsView(book: book)
                .presentationDetents([.medium, .large])
        case .level:
            if let difficulty { BookLevelSheet(difficulty: difficulty, dictionary: dictionary) }
        case .dictionary:
            BookDictionaryView(book: book)
        case .chapters:
            if let outline {
                let current = isStarted ? outline.place(at: book.position) : nil
                BookChaptersSheet(outline: outline, place: current, recorded: audio.recorded) { chapter in
                    let place = chapter == current?.chapter ? nil : BookPlace(paragraph: outline.starts[chapter])
                    pendingAction = { read(at: place) }
                }
            }
        case .marks:
            BookMarksSheet(book: book, chapters: outline?.chapters ?? [],
                           onOpen: { paragraph, location in
                               pendingAction = { read(at: BookPlace(paragraph: paragraph, range: NSRange(location: location, length: 0), isGlance: true)) }
                           },
                           onOpenSketch: { id in pendingAction = { sketch = book.ink.sketches.first { $0.id == id } } })
        case .names:
            BookNamesView(chapters: outline?.chapters ?? [], position: max(book.furthest, book.position), names: $names,
                          onSelect: { mention in pendingAction = { read(chapter: mention.chapter, paragraph: mention.paragraph, range: mention.range) } },
                          onSearch: { name in
                              query = name
                              pendingAction = { self.sheet = .search }
                              self.sheet = nil
                          })
        case .search:
            BookSearchView(chapters: outline?.chapters ?? [], query: $query,
                           onSelect: { found in pendingAction = { read(chapter: found.chapter, paragraph: found.paragraph, range: found.range) } })
        case .audio:
            BookAudioSheet(audio: audio,
                           onListen: { chapter in pendingAction = { opening = BookOpening(mode: .player, chapter: chapter) } },
                           onLive: { pendingAction = { opening = BookOpening(mode: .livePlayer) } })
        case .voice:
            NavigationStack {
                BookVoiceDownload(language: audio.language)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Готово") { self.sheet = nil }
                        }
                    }
            }
        }
    }

    /// Окно закрылось: открыть то, что в нём выбрали
    private func runPending() {
        countMarks()
        let action = pendingAction
        pendingAction = nil
        action?()
    }

    /// Открыть текст на этом месте; nil — где остановились
    private func read(at place: BookPlace?) {
        opening = BookOpening(place: place)
    }

    /// Герой или найденное: глава, абзац в ней и само слово
    private func read(chapter: Int, paragraph: Int, range: NSRange) {
        guard let outline, outline.starts.indices.contains(chapter) else { return }
        read(at: BookPlace(paragraph: outline.starts[chapter] + paragraph, range: range, isGlance: true))
    }

    // MARK: - Рукописные заметки

    /// Название главы — над фразой в листе заметки
    private func place(of sketch: BookSketch) -> String {
        outline.flatMap { outline in outline.place(at: sketch.paragraph).map { outline.name(of: $0.chapter) } } ?? ""
    }

    private func save(_ sketch: BookSketch, drawing: PKDrawing?) {
        book.updateSketch(sketch.id, drawing: drawing)
        modelContext.saveReporting()
    }

    private func countMarks() {
        marks = MarkItem.items(of: book, filter: .all).count
    }

    // MARK: - Слова из книги

    /// Словарь с названием книги: слова, которые взяли в словарь при чтении
    private var bookList: WordList? {
        let name = book.title.trimmingCharacters(in: .whitespaces)
        return lists.first { $0.name.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Мягкий мост от чтения к учёбе: слова, взятые из этой книги, — повторить в любой момент, без счётчиков и сроков
    @ViewBuilder
    private var bookWordsCard: some View {
        if let bookList, !bookList.words.isEmpty, !AppMode.isReaderOnly {
            let now = Date()
            let words = bookList.words
            let due = words.filter { $0.state != .new && $0.dueDate <= now }.count
            let fresh = words.filter { $0.state == .new }.count
            BookSection(title: String(localized: "Слова из этой книги")) {
                BookPageCard {
                    Text(DictionaryCounts.words(words.count))
                        .scaledFont(size: 22, weight: .medium, design: .serif)
                        .foregroundStyle(Color.brandDark)
                    Text(due > 0 ? "Пора повторить: \(due)" : (fresh > 0 ? "Новых, ещё не начатых: \(fresh)" : "Всё повторено, можно освежить"))
                        .scaledFont(size: 14)
                        .foregroundStyle(Color.brandMuted)
                        .padding(.top, 4)
                    LXButton(title: String(localized: "Повторить слова книги"), systemImage: "rectangle.stack", style: .soft) {
                        isReviewingBookWords = true
                    }
                    .padding(.top, 12)
                }
            }
        }
    }

    // MARK: - Сведения

    private var facts: [BookFactsCard.Fact] {
        var facts: [BookFactsCard.Fact] = []
        func add(_ title: String, _ value: String?) {
            if let value, !value.isEmpty { facts.append(.init(title: title, value: value)) }
        }
        let locale = AppLanguage.displayLocale
        if book.isComic {
            // Комикс — картинки без текста: ни слов, ни времени чтения
            add(String(localized: "Страниц"), book.paragraphCount.formatted(.number.locale(locale)))
        } else if !book.isTextPending, let outline {
            add(String(localized: "Язык"), locale.localizedString(forLanguageCode: audio.language ?? outline.language)?.capitalized)
            add(String(localized: "Слов в книге"), outline.words.formatted(.number.locale(locale)))
            // У новой книги время уже стоит в карточке «Начинается так»
            if !isNew {
                add(String(localized: "Прочитать глазами"), "≈ \(BookTime.text(minutes: BookTime.reading(words: outline.words)))")
                if AppScope.hasVoice {
                    add(String(localized: "Прослушать на \(ReaderSpeech.speedTitle(speed))"),
                        "≈ \(BookTime.text(minutes: BookTime.listening(characters: outline.characters, speed: speed)))")
                }
            }
        }
        add(String(localized: "Издатель"), book.publisher)
        let published = BookTime.published(book.published, locale: locale)
        // У книг Project Gutenberg это дата файла, а не книги: «Питер Пэн» вышел не в 2008-м
        let isFileDate = book.gutenbergID != nil || book.identifier.contains("gutenberg.org")
        if !isFileDate { add(String(localized: "Издано"), published) }
        add(String(localized: "ISBN"), book.isbn)
        add(String(localized: "Файл"), [book.format, isFileDate ? published : ""].filter { !$0.isEmpty }.joined(separator: ", "))
        return facts
    }

    // MARK: - Данные

    private func load() async {
        if AppScope.hasVoice, !book.isComic { Task { await audio.loadLive() } }
        // У комикса нет текста: разбирать нечего
        guard !book.isComic else { return }
        // Книга без текста (Gutenberg не отвечал) — пробуем скачать текст молча
        if book.isTextPending { await loadText(silently: true) }
        await loadOutline()
        // Один раз: после возврата из читалки страница не должна открыть её снова
        if startsListening, AppScope.hasVoice, !didAutoListen {
            didAutoListen = true
            opening = BookOpening(mode: .player)
        }
        await refreshLevel()
    }

    /// Разобрать текст книги; снова — если его поменяли в читалке («Начать книгу с этого места»)
    private func loadOutline() async {
        guard outline?.paragraphCount != book.paragraphCount || outline == nil else { return }
        let loaded = await BookOutline.load(book.chaptersData)
        outline = loaded
        audio.outline = loaded
        names = nil
    }

    private func loadText(silently: Bool) async {
        isLoadingText = true
        defer { isLoadingText = false }
        do {
            try await book.loadPendingText()
            textError = nil
            // Пересчитать главы и слова уже по настоящему тексту
            outline = nil
            difficulty = nil
            await loadOutline()
            await refreshLevel()
        } catch {
            if !silently { textError = GutenbergCatalog.failureText(error, action: String(localized: "Загрузить текст")) }
        }
    }

    /// Уровень книги и оценка «для вас»: словарь перечитывается в фоне
    private func refreshLevel() async {
        await loadDifficulty()
        guard difficulty != nil else { return }
        dictionary = await BookWordStatusSnapshot.make(container: modelContext.container)
        updatePersonal()
    }

    /// Уровень английской книги: из сохранённого или подсчётом в фоне (секунда-две на толстой книге)
    private func loadDifficulty() async {
        guard difficulty == nil, audio.language == BookLanguage.english, let outline else { return }
        let key = BookDifficulty.cacheKey(book: book.id, textSize: book.chaptersData.count)
        difficulty = await Task.detached(priority: .utility) {
            if let cached = BookDifficulty.cached(key) { return cached }
            guard let lexicon = BookDifficulty.Lexicon.bundled,
                  let result = BookDifficulty.analyze(outline.chapters, lexicon: lexicon) else { return nil }
            BookDifficulty.store(result, key: key)
            return result
        }.value
    }

    private func updatePersonal() {
        personal = difficulty?.personalFit(level: BookDifficulty.Level(name: readerLevel), dictionary: dictionary)
    }
}
