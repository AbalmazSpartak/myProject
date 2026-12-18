import SwiftUI
import SwiftData

/// Страница книги: обложка, название, автор, сколько прочитано, «Читать» и «Слушать».
/// Открывается нажатием на книгу в библиотеке; читалка — следующим шагом
struct BookDetailView: View {
    @Bindable var book: Book
    /// Открыта кнопкой «Слушать» из раздела «Аудио»: сразу открыть плеер (звук — по ▶️)
    var startsListening = false

    @AppStorage(AppMode.storageKey) private var mode = AppMode.learning
    @Query private var lists: [WordList]
    @State private var isReviewingBookWords = false
    @State private var details: Details?
    /// Уровень английской книги (A1–C2); считается в фоне после details, хранится в Caches
    @State private var difficulty: BookDifficulty?
    @State private var isShowingLevel = false
    /// «Для вас»: оценка по «Моему уровню» и словарю; словарь перечитывается после читалки и карточек
    @Environment(\.modelContext) private var modelContext
    @AppStorage(BookPersonalFit.levelKey) private var readerLevel = ""
    @State private var dictionary = BookWordStatusSnapshot(statuses: [:])
    @State private var personal: BookPersonalFit?
    @AppStorage(AppDesign.storageKey) private var design = AppDesign.classic.rawValue
    @State private var isReading = false
    @State private var listensOnOpen = false
    @State private var isShowingDictionary = false
    @State private var recorder = AudiobookRecorder.shared
    @State private var recordedChapters = 0
    @State private var recordedSet: Set<Int> = []
    /// Начатые, но не дописанные главы: запись продолжится с того же места
    @State private var startedSet: Set<Int> = []
    @State private var listenChapter: Int?
    @State private var audioSize: Int64 = 0
    @State private var isConfirmingDelete = false
    @State private var isShowingChapters = false
    @State private var isShowingLabels = false
    @State private var isEditing = false
    @State private var isSummaryExpanded = false
    @AppStorage(NeuralVoice.multiVoiceKey) private var multiVoice = false
    @AppStorage(NeuralVoice.dialogueVoiceKey) private var dialogueVoiceID = -1
    /// Разметка говорящих для этой книги (тест «голоса по героям»); nil — нет
    @State private var speakerScript: SpeakerScript?
    @State private var didAutoListen = false
    @State private var isLoadingText = false
    @State private var textError: String?

    /// Что нужно разобрать из текста книги: делается один раз, в фоне
    private struct Details {
        let chapters: Int
        let words: Int
        let wordsRead: Int
        let language: String
        let titles: [String]
        /// Сколько глав на самом деле: без титула и содержания
        var realChapters: Int { ChapterNumbering(titles: titles).count }
    }

    /// Язык книги: выбранный в «Изменить книгу», иначе определённый по тексту; nil — текст ещё разбирается
    private var bookLanguage: String? {
        book.language.isEmpty ? details?.language : book.language
    }

    private func language(_ details: Details) -> String {
        book.language.isEmpty ? details.language : book.language
    }

    /// Средняя скорость чтения про себя, слов в минуту
    private static let wordsPerMinute = 220.0

    private var coverWidth: CGFloat { PadLayout.isPad ? 200 : 168 }

    private var isStarted: Bool { book.position > 0 }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                cover
                VStack(spacing: 0) {
                    titleBlock
                    if book.isTextPending { pendingTextCard.padding(.top, 14) }
                    chips.padding(.top, 14)
                    actions.padding(.top, 18)
                    if book.isComic {
                        // Комикс — картинки без текста: ни слов, ни озвучки, ни словаря
                        VStack(spacing: 0) {
                            row(String(localized: "Страниц"), "\(book.paragraphCount)")
                            editionRows
                        }
                        .padding(.top, 14)
                    } else {
                        bookWordsCard.padding(.top, 14)
                        aboutRows.padding(.top, 14)
                        // Выпуск-читалка (AppScope): без озвучки и без словаря из книги
                        if AppScope.hasVoice {
                            LiveAudioCard(book: book).padding(.top, 18)
                            audiobookCard.padding(.top, 18)
                        }
                        if AppScope.hasBookDictionary, AppMode.tapTranslationEnabled { dictionaryButton.padding(.top, 12) }
                    }
                    if !book.summary.isEmpty { summaryBlock.padding(.top, 22) }
                    if !book.subjects.isEmpty { subjectsBlock.padding(.top, 18) }
                }
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 40)
                .frame(maxWidth: PadLayout.columnWidth)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color.brandBackground.ignoresSafeArea())
        // Читалка в дневной теме делает светлым весь стек; страница книги держит тему приложения сама
        .appThemedColorScheme()
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Изменить") { isEditing = true }
                    .accessibilityHint("Название, автор, обложка, серия, описание и другие сведения о книге")
            }
        }
        .sheet(isPresented: $isEditing) {
            BookEditView(book: book)
                .appThemedColorScheme()
        }
        .navigationDestination(isPresented: $isReading) {
            if book.isComic {
                ComicReaderView(book: book)
                    .toolbar(.hidden, for: .navigationBar)
            } else {
                BookReaderView(book: book, listensOnOpen: listensOnOpen, listenFromChapter: listenChapter)
                    .toolbar(.hidden, for: .navigationBar)
            }
        }
        .fullScreenCover(isPresented: $isReviewingBookWords) {
            if let bookList {
                FlashcardsView(filter: .list(bookList))
                    .appThemedColorScheme()
            }
        }
        .sheet(isPresented: $isShowingDictionary) {
            BookDictionaryView(book: book)
                .appThemedColorScheme()
        }
        .sheet(isPresented: $isShowingLabels) {
            BookLabelsView(book: book)
                .presentationDetents([.medium, .large])
                .appThemedColorScheme()
        }
        .sheet(isPresented: $isShowingLevel) {
            if let difficulty {
                BookLevelSheet(difficulty: difficulty, dictionary: dictionary)
                    .appThemedColorScheme()
            }
        }
        .task {
            // У комикса нет текста: разбирать нечего
            guard !book.isComic else { return }
            // Книга без текста (Gutenberg не отвечал) — пробуем скачать текст молча
            if book.isTextPending { await loadText(silently: true) }
            await loadDetails()
            // Один раз: после возврата из читалки страница не должна открыть её снова
            if startsListening, AppScope.hasVoice, !didAutoListen {
                didAutoListen = true
                listensOnOpen = true
                listenChapter = nil
                isReading = true
            }
            await loadDifficulty()
            await refreshPersonal()
        }
        .onChange(of: readerLevel) { _, _ in updatePersonal() }
        // Язык поменяли в «Изменить книгу»: уровень считается только у английских книг
        .onChange(of: book.language) { _, _ in
            difficulty = nil
            personal = nil
            Task {
                await loadDifficulty()
                await refreshPersonal()
            }
        }
        // Слова могли выучить в читалке или в карточках книги — пересчитать «Для вас»
        .onChange(of: isReading) { _, reading in if !reading { Task { await refreshPersonal() } } }
        .onChange(of: isReviewingBookWords) { _, reviewing in if !reviewing { Task { await refreshPersonal() } } }
    }

    // MARK: - Обложка (по холсту «Страница книги»: по центру, без размытого фона)

    @ViewBuilder
    private var cover: some View {
        if design == AppDesign.sketch.rawValue {
            NewCover(book: book)
                .frame(width: coverWidth)
                .padding(.top, 8)
                .padding(.trailing, 6)
        } else { classicCover }
    }

    private var classicCover: some View {
        Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .frame(width: coverWidth)
            .overlay { BookCover(data: book.coverData, title: book.title) }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 12, x: 0, y: 8)
            .padding(.top, 8)
    }

    // MARK: - Название и кнопки

    private var titleBlock: some View {
        VStack(spacing: 4) {
            Text(book.title)
                .scaledFont(size: 28, weight: .semibold, design: .serif)
                .foregroundStyle(Color.brandDark)
                .multilineTextAlignment(.center)
            if !book.subtitle.isEmpty {
                Text(book.subtitle)
                    .scaledFont(size: 17, design: .serif)
                    .foregroundStyle(Color.brandDark.opacity(0.8))
                    .multilineTextAlignment(.center)
            }
            if !book.author.isEmpty {
                Text(book.author)
                    .scaledFont(size: 14)
                    .foregroundStyle(Color.brandMuted)
            }
            if let seriesLine {
                Text(seriesLine)
                    .scaledFont(size: 13)
                    .foregroundStyle(Color.brandMuted)
                    .multilineTextAlignment(.center)
            }
        }
    }

    /// «Хроники Нарнии · книга 2 из 7»
    private var seriesLine: String? {
        let series = book.series
        guard !series.isEmpty else { return nil }
        let number = BookMetadata.numberText(book.seriesIndex)
        if number.isEmpty { return String(localized: "Серия: \(series)") }
        if let total = book.seriesTotal { return String(localized: "\(series) · книга \(number) из \(total)") }
        return String(localized: "\(series) · книга \(number)")
    }

    /// Язык, сколько прочитано, формат файла, сколько читать осталось
    private var chips: some View {
        FlowLayout(spacing: 8) {
            if let bookLanguage {
                chip(Self.languageName(bookLanguage), isSoft: true)
            }
            if let difficulty {
                Button { isShowingLevel = true } label: {
                    chip(String(localized: "Уровень ") + (difficulty.isApproximate ? "≈ " : "") + difficulty.label, isSoft: true)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Что значит уровень и как его считали")
            }
            if let personal {
                Button { isShowingLevel = true } label: {
                    chip(String(localized: "Для вас: ") + personal.verdict.title.lowercased(), isSoft: true)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Сколько слов книги вам знакомо")
            }
            chip(String(localized: "Прочитано \(Int((book.progress * 100).rounded()))%"), isSoft: false)
            if !book.format.isEmpty {
                chip(book.format, isSoft: false)
            }
            if let details {
                chip(remainingText(details), isSoft: false)
            }
            labelChips
        }
        .frame(maxWidth: .infinity)
    }

    /// Своя группа и теги книги; нажатие — окно «Группа и теги». Нет ни того ни другого — чип «＋ Группа и теги»
    @ViewBuilder
    private var labelChips: some View {
        let group = BookLabels.clean(book.groupName)
        let tags = BookLabels.all(book.tags)
        if group.isEmpty && tags.isEmpty {
            labelChip(String(localized: "Группа и теги"), systemImage: "plus")
                .accessibilityLabel("Добавить группу и теги")
        } else {
            if !group.isEmpty {
                labelChip(group, systemImage: "folder")
                    .accessibilityLabel("Группа: \(group)")
            }
            ForEach(tags, id: \.self) { tag in
                labelChip(tag, systemImage: "tag")
                    .accessibilityLabel("Тег: \(tag)")
            }
        }
    }

    private func labelChip(_ text: String, systemImage: String) -> some View {
        Button { isShowingLabels = true } label: {
            chip(text, isSoft: false, systemImage: systemImage)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Поменять группу и теги книги")
    }

    @ViewBuilder
    private func chip(_ text: String, isSoft: Bool, systemImage: String? = nil) -> some View {
        if design == AppDesign.sketch.rawValue {
            chipText(text, systemImage: systemImage)
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(Color.brandDark)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(isSoft ? NewStyle.pastels[1] : Color.cardBackground))
                .overlay(Capsule().stroke(NewStyle.outline, lineWidth: NewStyle.lineWidth))
        } else { classicChip(text, isSoft: isSoft, systemImage: systemImage) }
    }

    private func chipText(_ text: String, systemImage: String?) -> some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text).lineLimit(1)
        }
    }

    private func classicChip(_ text: String, isSoft: Bool, systemImage: String? = nil) -> some View {
        chipText(text, systemImage: systemImage)
            .scaledFont(size: 12, weight: isSoft ? .semibold : .regular)
            .foregroundStyle(isSoft ? Color.brandOnSoft : Color.brandMuted)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(isSoft ? Color.brandAccent : Color.brandFill))
    }

    private var actions: some View {
        if design == AppDesign.sketch.rawValue {
            return AnyView(modernActions)
        }
        return AnyView(classicActions)
    }

    private var modernActions: some View {
        HStack(spacing: 12) {
            Button {
                listensOnOpen = false
                listenChapter = nil
                isReading = true
            } label: {
                NewButtonLabel(title: isStarted ? String(localized: "Продолжить") : String(localized: "Читать"), systemImage: "book.closed", isMain: true)
            }
            if AppScope.hasVoice, !book.isComic {
                Button {
                    listensOnOpen = true
                    listenChapter = nil
                    isReading = true
                } label: {
                    NewButtonLabel(title: String(localized: "Слушать"), systemImage: "headphones")
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.trailing, 3)
    }

    private var classicActions: some View {
        HStack(spacing: 12) {
            Button {
                listensOnOpen = false
                listenChapter = nil
                isReading = true
            } label: {
                Label(isStarted ? "Продолжить" : "Читать", systemImage: "book.closed")
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(Color.brandOnButton)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.brandButton))
            }
            if AppScope.hasVoice, !book.isComic {
                Button {
                    listensOnOpen = true
                    listenChapter = nil
                    isReading = true
                } label: {
                    Label("Слушать", systemImage: "headphones")
                        .scaledFont(size: 16, weight: .semibold)
                        // Значок и слово — одним цветом вместе с рамкой кнопки
                        .foregroundStyle(Color.brandButton)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.cardBackground))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.brandButton, lineWidth: 1.5))
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Текст ещё не скачан

    private var pendingTextCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Текст книги ещё не скачан: Project Gutenberg не отвечал. Живой голос уже можно слушать.")
                .scaledFont(size: 14)
                .foregroundStyle(Color.brandDark)
            if let textError {
                Text(textError)
                    .scaledFont(size: 13)
                    .foregroundStyle(Color.statusLearning)
            }
            if isLoadingText {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                LXButton(title: String(localized: "Загрузить текст"), systemImage: "arrow.down.circle", style: .soft) {
                    Task { await loadText(silently: false) }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.brandBorder, lineWidth: 1))
    }

    private func loadText(silently: Bool) async {
        isLoadingText = true
        defer { isLoadingText = false }
        do {
            try await book.loadPendingText()
            textError = nil
            // Пересчитать главы и слова уже по настоящему тексту
            details = nil
            difficulty = nil
            await loadDetails()
            await loadDifficulty()
            updatePersonal()
        } catch {
            if !silently { textError = GutenbergCatalog.failureText(error, action: String(localized: "Загрузить текст")) }
        }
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
            VStack(alignment: .leading, spacing: 10) {
                LXSectionLabel(text: String(localized: "Слова из этой книги"))
                Text(DictionaryCounts.words(words.count))
                    .scaledFont(size: 22, weight: .medium, design: .serif)
                    .foregroundStyle(Color.brandDark)
                Text(due > 0 ? "Пора повторить: \(due)" : (fresh > 0 ? "Новых, ещё не начатых: \(fresh)" : "Всё повторено, можно освежить"))
                    .scaledFont(size: 14)
                    .foregroundStyle(Color.brandMuted)
                LXButton(title: String(localized: "Повторить слова книги"), systemImage: "rectangle.stack", style: .soft) {
                    isReviewingBookWords = true
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.brandBorder, lineWidth: 1))
        }
    }

    // MARK: - О книге

    /// Строки со справкой, как на холсте: слева название, справа значение, между ними тонкие линии
    private var aboutRows: some View {
        VStack(spacing: 0) {
            if let details {
                row(String(localized: "Язык"), Self.languageName(language(details)))
                LXDivider()
                row(String(localized: "Глав"), "\(details.realChapters)")
                LXDivider()
                row(String(localized: "Слов в книге"), details.words.formatted())
                LXDivider()
                row(String(localized: "Всего читать"), duration(minutes: Double(details.words) / Self.wordsPerMinute))
                editionRows
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Издатель, дата издания, ISBN — те, что известны
    @ViewBuilder
    private var editionRows: some View {
        let rows = [(String(localized: "Издатель"), book.publisher), (String(localized: "Издано"), book.published),
                    (String(localized: "ISBN"), book.isbn)].filter { !$0.1.isEmpty }
        ForEach(rows, id: \.0) { title, value in
            LXDivider()
            row(title, value)
        }
    }

    /// Описание: пять строк, «Ещё» — целиком
    private var summaryBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            LXSectionLabel(text: String(localized: "Описание"))
            Text(book.summary)
                .scaledFont(size: 15)
                .foregroundStyle(Color.brandDark)
                .lineLimit(isSummaryExpanded ? nil : 5)
                .frame(maxWidth: .infinity, alignment: .leading)
            if book.summary.count > 260 || book.summary.contains("\n") {
                Button(isSummaryExpanded ? String(localized: "Свернуть") : String(localized: "Ещё")) {
                    withAnimation(.easeInOut(duration: 0.2)) { isSummaryExpanded.toggle() }
                }
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(AppDesign.isSketch ? Color.brandDark : Color.brandTint)
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var subjectsBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            LXSectionLabel(text: String(localized: "Темы"))
            FlowLayout(spacing: 8, centered: false) {
                ForEach(book.subjects, id: \.self) { chip($0, isSoft: false) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Color.brandDark)
            Spacer()
            Text(value).foregroundStyle(Color.brandMuted)
        }
        .scaledFont(size: 14)
        .padding(.vertical, 13)
    }

    private var dictionaryButton: some View {
        LXButton(title: String(localized: "Слова из книги"), systemImage: "text.book.closed", style: .soft) { isShowingDictionary = true }
    }

    // MARK: - Озвучка

    /// Голос, которым сейчас читается книга; nil — нейросетевого нет, записать нечего
    private var audiobookVoice: NeuralVoice.BookVoice? {
        bookLanguage.flatMap { NeuralVoice.shared.bookVoice(language: $0) }
    }

    /// Ключ записи: у многоголосой — вместе с голосом реплик (это отдельная запись)
    private var audiobookKey: String? {
        audiobookVoice.map { AudiobookStore.currentKey($0, title: book.title) }
    }

    /// Голос рассказчика среди голосов Kokoro; nil — многоголосой записи нет (Piper)
    private var narratorKokoroID: Int? { audiobookVoice.flatMap(NeuralVoice.kokoroID) }

    /// «Голоса по героям (тест): размечены главы 0–3. Mr. Bennet — George, …»
    private func castDescription(_ script: SpeakerScript) -> String {
        let chapters = script.chapters.sorted()
        let range = chapters.count > 1 ? String(localized: "главы \(chapters.first ?? 0)–\(chapters.last ?? 0)") : String(localized: "глава \(chapters.first ?? 0)")
        let heroes = script.voices.sorted { $0.key < $1.key }.map { hero, voice in
            let name = voice.split(separator: "_").last.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? voice
            return "\(hero) — \(name)"
        }
        return String(localized: "Голоса по героям (тест): размечены \(range) (номера с нуля). ") + heroes.joined(separator: ", ")
            + String(localized: ". Реплики без разметки читает голос реплик.")
    }

    /// Голоса для реплик: у Kokoro на нейроядре — все 28, на процессоре — 11, которые у него есть
    private var dialogueChoices: [NeuralVoice.Voice] {
        if case .kokoroML = audiobookVoice?.engine { return NeuralVoice.voices }
        return NeuralVoice.cpuVoices
    }

    /// Голос реплик: выбранный или подобранный к рассказчику
    private func dialogueVoice(narrator: Int) -> NeuralVoice.Voice {
        let id = NeuralVoice.voices.indices.contains(dialogueVoiceID) && dialogueVoiceID != narrator
            ? dialogueVoiceID : NeuralVoice.dialogueVoiceID(narrator: narrator)
        // Kokoro на процессоре вместо голоса только нейроядра читает похожий из своих 11 — показываем тот, что звучит
        let heard = dialogueChoices.contains { $0.id == id } ? id : NeuralVoice.cpuSpeaker(id)
        return NeuralVoice.voices[heard]
    }

    /// «Реплики героев — другим голосом» и выбор этого голоса; только у Kokoro
    @ViewBuilder
    private var multiVoiceControls: some View {
        if let narrator = narratorKokoroID {
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: $multiVoice) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Многоголосая озвучка")
                            .scaledFont(size: 15, weight: .semibold)
                            .foregroundColor(.brandDark)
                        Text("Реплики героев читают другие голоса")
                            .scaledFont(size: 13)
                            .foregroundColor(Color.brandMuted)
                    }
                }
                .tint(.brandTint)
                .frame(minHeight: 44)
                if multiVoice {
                    let current = dialogueVoice(narrator: narrator)
                    LXMenu {
                        ForEach(dialogueChoices.filter { $0.id != narrator }) { voice in
                            Button { dialogueVoiceID = voice.id } label: {
                                if voice.id == current.id {
                                    Label(voice.title, systemImage: "checkmark")
                                } else {
                                    Text(voice.title)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("Голос реплик: \(current.name)")
                            Image(systemName: "chevron.up.chevron.down")
                                .scaledFont(size: 11, weight: .semibold)
                        }
                        .scaledFont(size: 15, weight: .medium)
                        .foregroundColor(.brandTint)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    Text("Текст в кавычках читает второй голос. Это отдельная запись: обычная остаётся, а главы без многоголосой записи читаются как раньше.")
                        .scaledFont(size: 13)
                        .foregroundColor(Color.brandMuted)
                    if let speakerScript {
                        Text(castDescription(speakerScript))
                            .scaledFont(size: 13)
                            .foregroundColor(.brandDark)
                    }
                }
            }
        }
    }

    private var audiobookCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            LXSectionLabel(text: String(localized: "Озвучка"))
            if let details {
                if recorder.isRecording(book.id), let job = recorder.job {
                    ProgressView(value: job.fraction)
                        .tint(.brandTint)
                    Text(String(localized: "Записываю: \(job.chapterText.lowercased()) · \(Int(job.fraction * 100))%") + (job.remainingText.map { String(localized: " · осталось \($0)") } ?? "") + String(localized: ". Не закрывайте приложение, экран не погаснет."))
                        .scaledFont(size: 13)
                        .foregroundColor(Color.brandMuted)
                    audiobookButton(String(localized: "Остановить"), systemImage: "stop.circle") { recorder.cancel() }
                    chaptersList(details)
                } else if audiobookVoice == nil {
                    Text("Нужен нейросетевой голос: Настройки → Озвучка → Нейросетевой голос. Записанная озвучка читается им же.")
                        .scaledFont(size: 13)
                        .foregroundColor(Color.brandMuted)
                } else {
                    let complete = recordedChapters >= details.chapters && details.chapters > 0
                    Text(audiobookStatus(details, complete: complete))
                        .scaledFont(size: 14)
                        .foregroundColor(.brandDark)
                    if let failure = recorder.failure, failure.bookID == book.id {
                        Text(failure.text)
                            .scaledFont(size: 13)
                            .foregroundStyle(Color.statusLearning)
                    }
                    multiVoiceControls
                    if !complete {
                        audiobookButton(recordedChapters == 0 && startedSet.isEmpty ? String(localized: "Записать озвучку") : String(localized: "Продолжить запись"), systemImage: "arrow.down.circle") {
                            recorder.start(bookID: book.id, title: book.title, chaptersData: book.chaptersData, language: language(details))
                        }
                    }
                    if audioSize > 0 {
                        audiobookButton(String(localized: "Удалить озвучку"), systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                    }
                    chaptersList(details)
                    Text("Книга читается записью без ожидания, подсветка предложений и скорость работают как обычно. Если сменить голос в «Озвучке», запись нужно сделать заново.")
                        .scaledFont(size: 13)
                        .foregroundColor(Color.brandMuted)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.brandBorder, lineWidth: 1))
        .lxDialog(String(localized: "Удалить озвучку этой книги?"), isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                AudiobookStore.delete(book: book.id)
                refreshAudiobook()
            }
        }
        .onChange(of: recorder.job?.chapter) { _, _ in refreshAudiobook() }
        .onChange(of: recorder.job == nil) { _, _ in refreshAudiobook() }
        .onChange(of: details?.chapters) { _, _ in refreshAudiobook() }
        // Многоголосая запись — другая запись: список записанных глав меняется
        .onChange(of: multiVoice) { _, _ in refreshAudiobook() }
        .onChange(of: dialogueVoiceID) { _, _ in refreshAudiobook() }
    }

    /// Главы: у записанной справа ▶ (слушать с этой главы), у незаписанной — ⬇ (записать её)
    private func chaptersList(_ details: Details) -> some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { isShowingChapters.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Text("Главы: записано \(recordedChapters) из \(details.chapters)")
                        .scaledFont(size: 15, weight: .semibold)
                        .foregroundColor(.brandDark)
                    Spacer()
                    // Та же колонка и ширина, что у значков ▶ и ⬇ в строках глав
                    Image(systemName: "chevron.right")
                        .scaledFont(size: 14, weight: .semibold)
                        .foregroundColor(.brandTint)
                        .rotationEffect(.degrees(isShowingChapters ? 90 : 0))
                        .frame(width: 32, height: 32)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Главы")
            .accessibilityValue(isShowingChapters ? "развёрнут" : "свёрнут")
            if isShowingChapters {
                Divider()
                // Номера считаются один раз на весь список, а не на каждую строку
                let numbering = ChapterNumbering(titles: details.titles)
                ForEach(Array(details.titles.enumerated()), id: \.offset) { index, title in
                    chapterRow(index, title: title, numbering: numbering, details: details)
                    if index < details.titles.count - 1 { Divider() }
                }
            }
        }
    }

    @ViewBuilder
    private func chapterRow(_ index: Int, title: String, numbering: ChapterNumbering, details: Details) -> some View {
        let isRecorded = recordedSet.contains(index)
        let isRecordingThis = recorder.isRecording(book.id) && recorder.job?.chapter == index
        let isBusy = recorder.job != nil
        Button {
            if isRecorded {
                listensOnOpen = true
                listenChapter = index
                isReading = true
            } else if !isBusy, audiobookVoice != nil {
                recorder.start(bookID: book.id, title: book.title, chaptersData: book.chaptersData,
                               language: language(details), only: [index])
            }
        } label: {
            HStack(spacing: 10) {
                Text(numbering.listTitle(for: index, title: title))
                    .lineLimit(1)
                    .foregroundColor(.brandDark)
                Spacer()
                // Многоголосая озвучка включена — записанные главы записаны ею (обычные в этом режиме не отмечаются как записанные)
                if isRecorded, multiVoice, narratorKokoroID != nil {
                    Text("многоголосая")
                        .scaledFont(size: 11, weight: .semibold)
                        .foregroundStyle(Color.brandMuted)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.brandFill, in: Capsule())
                        .fixedSize()
                }
                if !isRecorded, !isRecordingThis, startedSet.contains(index) {
                    Text("начата")
                        .scaledFont(size: 11, weight: .semibold)
                        .foregroundStyle(Color.brandMuted)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.brandFill, in: Capsule())
                        .fixedSize()
                }
                // Одна ширина и один размер: значки ▶ и ⬇ стоят ровно друг под другом
                Group {
                    if isRecordingThis {
                        ProgressView()
                    } else {
                        Image(systemName: isRecorded ? "play.circle" : "arrow.down.circle")
                            .scaledFont(size: 22)
                            .foregroundColor(isRecorded || !isBusy ? .brandTint : Color.brandMuted.opacity(0.5))
                    }
                }
                .frame(width: 32, height: 32)
            }
            .scaledFont(size: 15)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isRecorded && (isBusy || audiobookVoice == nil))
        .accessibilityLabel(isRecorded ? String(localized: "Слушать с главы \(index + 1): \(title)") + (multiVoice && narratorKokoroID != nil ? String(localized: ", многоголосая") : "")
                                       : (startedSet.contains(index) ? String(localized: "Продолжить запись главы") : String(localized: "Записать главу")) + " \(index + 1): \(title)")
    }

    private func audiobookStatus(_ details: Details, complete: Bool) -> String {
        let megabytes = ByteCountFormatter.string(fromByteCount: audioSize, countStyle: .file)
        if complete { return String(localized: "Записано: все \(details.chapters) глав · \(megabytes)") }
        if recordedChapters > 0 { return String(localized: "Записано \(recordedChapters) из \(details.chapters) глав · \(megabytes)") }
        // ~150 слов в минуту речи
        let estimate = Double(details.words) / 150 * AudiobookStore.megabytesPerMinute
        let dialogue = multiVoice ? narratorKokoroID.map { String(localized: ", реплики — \(dialogueVoice(narrator: $0).name)") } ?? "" : ""
        return String(localized: "Не записана. Размер около \(Int(estimate.rounded())) МБ, запись идёт, пока приложение открыто. Голос: \(NeuralVoice.shared.bookVoiceTitle(language(details)))\(dialogue).")
    }

    private func audiobookButton(_ title: String, systemImage: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            Label(title, systemImage: systemImage)
                .scaledFont(size: 16, weight: .semibold)
                .foregroundColor(role == .destructive ? Color.statusLearning : .brandTint)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.brandFill))
        }
        .buttonStyle(.plain)
    }

    private func refreshAudiobook() {
        speakerScript = multiVoice && narratorKokoroID != nil ? SpeakerScript.find(title: book.title) : nil
        guard let details, let key = audiobookKey else {
            recordedChapters = 0
            recordedSet = []
            startedSet = []
            audioSize = AudiobookStore.size(book: book.id)
            return
        }
        recordedSet = Set((0..<details.chapters).filter { AudiobookStore.hasChapter(book: book.id, key: key, index: $0) })
        recordedChapters = recordedSet.count
        startedSet = Set((0..<details.chapters).filter { !recordedSet.contains($0) && AudiobookStore.hasDraft(book: book.id, key: key, index: $0) })
        audioSize = AudiobookStore.size(book: book.id)
    }

    // MARK: - Данные

    private func loadDetails() async {
        guard details == nil else { return }
        let data = book.chaptersData, position = book.position
        details = await Task.detached(priority: .userInitiated) {
            let chapters = (try? JSONDecoder().decode([BookChapter].self, from: data)) ?? []
            var words = 0, wordsRead = 0, index = 0
            for chapter in chapters {
                for paragraph in chapter.paragraphs {
                    let count = paragraph.split(whereSeparator: \.isWhitespace).count
                    words += count
                    if index < position { wordsRead += count }
                    index += 1
                }
            }
            let titles = chapters.enumerated().map { index, chapter -> String in
                let title = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
                return title.isEmpty ? String(localized: "Глава \(index + 1)") : title
            }
            return Details(chapters: chapters.count, words: words, wordsRead: wordsRead, language: BookLanguage.detect(chapters), titles: titles)
        }.value
    }

    /// Уровень английской книги: из сохранённого или подсчётом в фоне (секунда-две на толстой книге)
    private func loadDifficulty() async {
        guard difficulty == nil, bookLanguage == BookLanguage.english else { return }
        let data = book.chaptersData
        let key = BookDifficulty.cacheKey(book: book.id, textSize: data.count)
        difficulty = await Task.detached(priority: .utility) {
            if let cached = BookDifficulty.cached(key) { return cached }
            guard let lexicon = BookDifficulty.Lexicon.bundled,
                  let chapters = try? JSONDecoder().decode([BookChapter].self, from: data),
                  let result = BookDifficulty.analyze(chapters, lexicon: lexicon) else { return nil }
            BookDifficulty.store(result, key: key)
            return result
        }.value
    }

    /// Перечитать словарь (в фоне) и пересчитать «Для вас»
    private func refreshPersonal() async {
        guard difficulty != nil else { return }
        dictionary = await BookWordStatusSnapshot.make(container: modelContext.container)
        updatePersonal()
    }

    private func updatePersonal() {
        personal = difficulty?.personalFit(level: BookDifficulty.Level(name: readerLevel), dictionary: dictionary)
    }

    private func remainingText(_ details: Details) -> String {
        let left = Double(max(details.words - details.wordsRead, 0)) / Self.wordsPerMinute
        return left < 1 ? String(localized: "Дочитана") : String(localized: "Осталось ≈ \(duration(minutes: left))")
    }

    private func duration(minutes: Double) -> String {
        let total = Int(minutes.rounded())
        let hours = total / 60, rest = total % 60
        if hours == 0 { return String(localized: "\(max(rest, 1)) мин") }
        return rest == 0 ? String(localized: "\(hours) ч") : String(localized: "\(hours) ч \(rest) мин")
    }

    private static func languageName(_ code: String) -> String {
        AppLanguage.displayLocale.localizedString(forLanguageCode: code)?.capitalized ?? code
    }
}
