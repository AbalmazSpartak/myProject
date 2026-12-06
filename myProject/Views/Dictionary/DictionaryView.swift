import SwiftUI
import SwiftData

enum DictionaryFilter: Hashable {
    case general
    case category(Category)
    case list(WordList)
    case mistakes
    /// Встроенные слова из списков Oxford 3000/5000; level — один уровень или все
    case oxford(level: String?)
    /// Встроенные слова не из Oxford: фразовые глаголы, выражения, предметы
    case extra
}

extension DictionaryFilter {
    /// Строка для запоминания набора между запусками
    var storageKey: String {
        switch self {
        case .general: "general"
        case .mistakes: "mistakes"
        case .extra: "extra"
        case .oxford(let level): "oxford:\(level ?? "")"
        case .category(let category): "category:\(category.id.uuidString)"
        case .list(let list): "list:\(list.id.uuidString)"
        }
    }
}

/// С какого места открыть «Папки»
enum FoldersStart: Identifiable {
    case root, topics

    var id: Self { self }
}

/// «Словарь» по дизайну LexiStream: чипы списка, папок и ошибок, поиск, состояния слов, список или таблица
struct DictionaryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \Category.name) private var categories: [Category]
    @Query(sort: \WordList.createdAt, order: .reverse) private var lists: [WordList]
    /// Читаем только слова выбранного раздела, запросом к базе. Все слова (10 000+ с книгами) не читаем:
    /// на iPhone 12 это ~2 с подвисания при первом открытии «Словаря». И не через @Query — тот перечитывает
    /// при каждой перерисовке
    @State private var filteredWords: [Word] = []
    /// Разделы с буквами и буквы загруженной части — считаем один раз при смене списка, а не на каждую перерисовку при прокрутке
    @State private var wordSections: [AlphabetIndex.Section] = []
    @State private var loadedLetters: Set<String> = []
    /// Список подгружается частями: «Общий» со словами из книг — тысячи слов (~0,8 с на iPhone 12 целиком)
    private static let pageSize = 100
    @State private var pagePredicate: Predicate<Word>?
    @State private var hasMoreWords = false
    /// Список открыт с буквы из колонки (nil — с начала): грузим не весь раздел, а слова от этой буквы частями.
    /// Загрузка всего Oxford ради прыжка занимала на iPhone 12 1,2 с, и список от тысяч новых строк недорисовывал ячейки
    @State private var windowLetter: String?
    /// Сколько слов загружено от начала окна вперёд и сколько — до его буквы (кнопкой «Показать слова раньше»)
    @State private var forwardCount = 0
    @State private var beforeCount = 0
    @State private var hasMoreBefore = false
    /// Слова добавили или удалили, пока «Словарь» был под другой вкладкой, — перечитать при возвращении.
    /// Без этого список перечитывался при каждом переключении на вкладку
    @State private var needsReload = true
    /// Вкладка «Словарь» живёт и под другими экранами — перечитывать базу на каждое сохранение стоит только на экране
    @State private var isOnScreen = false
    /// Первое чтение прошло — до него не показываем «пустой словарь»
    @State private var hasLoaded = false
    @State private var mistakeCount = 0
    /// Сколько слов в выбранном разделе (с учётом уровня) — число на чипе списка
    @State private var totalCount = 0

    /// Колонка букв: видна при прокрутке и ещё 2 с после остановки. Своё состояние — чтобы показ и скрытие
    /// колонки не перерисовывали весь список
    @State private var rail = AlphabetRailState()
    /// Подгрузка слов выше окна при прокрутке вверх: после вставки строк сверху список сдвигается, чтобы остаться на месте
    @State private var earlier = EarlierLoad()
    /// Буквы раздела по запросам к базе — запоминаем, пока слова не менялись
    private static var lettersCache: [Int: Set<String>] = [:]

    @State private var filter: DictionaryFilter
    /// Где были до нынешнего раздела: свайп от левого края и повторное нажатие «С ошибками» возвращают назад
    @State private var history: [DictionaryFilter] = []
    @State private var isGoingBack = false
    /// Фильтры под поиском: состояние слова и уровень
    @State private var statusFilter: WordStatus?
    @State private var levelFilter: String?
    @AppStorage("dictionary_table_mode") private var tableMode = false
    @AppStorage(AppMode.storageKey) private var mode = AppMode.learning

    /// Последний открытый набор слов: «Словарь» открывается с него (просьба пользователя 2026-11-27 —
    /// раньше всегда открывался «Общий», где у многих почти нет слов)
    @AppStorage("dictionary_last_filter") private var lastFilterKey = ""
    private let restoresLastFilter: Bool
    @State private var didRestoreFilter = false
    /// Набор восстановлен при открытии — это не переход, в историю «назад» его не пишем
    @State private var skipFilterChange = false

    /// `initialFilter` — открыть сразу нужную подборку (например, из «Подборок сообщества»); не задан — последний набор
    /// Во вкладке «Словарь» возвращаться некуда; из подборки на «Обзоре» — кнопка «Обзор»
    private let showsBackButton: Bool
    private let backTitle: String

    init(initialFilter: DictionaryFilter? = nil, showsBackButton: Bool = true, backTitle: String = "Обзор") {
        _filter = State(initialValue: initialFilter ?? .general)
        restoresLastFilter = initialFilter == nil
        self.showsBackButton = showsBackButton
        self.backTitle = backTitle
    }

    /// Открытые «Папки»: с начала или сразу на «Темах»
    @State private var foldersStart: FoldersStart?
    @State private var isShowingAddWord = false
    @State private var isShowingSearch = false
    @State private var isShowingScan = false
    /// «Выгрузить слова» — таблица CSV или файл для Anki
    @State private var isShowingExport = false
    @State private var wordToEdit: Word?
    /// Нажали на строку — карточка слова
    @State private var wordToShow: Word?

    // MARK: - Чтение слов

    private func reloadWords() {
        mistakeCount = DictionaryCounts.mistakes(in: modelContext)
        refilter(keepingLoaded: true)
    }

    /// Условие выбранного раздела
    private func scopePredicate() -> Predicate<Word> {
        switch filter {
        case .general:
            return #Predicate<Word> { $0.category == nil }
        case .category(let category):
            let catID = category.id
            return #Predicate<Word> { $0.category?.id == catID }
        case .list(let list):
            let listID = list.id
            return #Predicate<Word> { word in word.lists.contains { $0.id == listID } }
        case .mistakes:
            return #Predicate<Word> { $0.isMistake }
        case .oxford(let level):
            let oxford = StudyScope.oxfordTag
            if let level {
                return #Predicate<Word> { !$0.isCustom && $0.tags == oxford && $0.cefrLevel == level }
            }
            return #Predicate<Word> { !$0.isCustom && $0.tags == oxford }
        case .extra:
            let oxford = StudyScope.oxfordTag
            return #Predicate<Word> { !$0.isCustom && $0.tags != oxford }
        }
    }

    /// Условие раздела с фильтром уровня (без фильтра состояния)
    private func sectionPredicate() -> Predicate<Word> {
        var base = scopePredicate()
        if let level = levelFilter {
            base = StudyWords.all(base, #Predicate<Word> { $0.cefrLevel == level })
        }
        return base
    }

    /// Первая часть слов раздела; при перечитывании — столько, сколько уже было загружено, чтобы список не прыгал
    private func refilter(keepingLoaded: Bool = false) {
        let base = sectionPredicate()
        totalCount = StudyWords.count(base, in: modelContext)

        if statusFilter == .learning || statusFilter == .known {
            // Состояние FSRS в запросе к базе не сравнить — берём начатые слова раздела (их сотни, а не тысячи)
            // и отбираем по состоянию
            let started = StudyWords.all(base, #Predicate<Word> { $0.reps > 0 })
            let target = statusFilter
            pagePredicate = nil
            windowLetter = nil
            hasMoreBefore = false
            setWords(words(matching: started).filter { $0.studyStatus == target })
            hasMoreWords = false
        } else {
            var predicate = base
            if statusFilter == .new {
                predicate = StudyWords.all(base, #Predicate<Word> { $0.reps == 0 })
            }
            // Новый раздел или фильтр — с начала; перечитывание после сохранения — то же окно и столько же слов
            if !keepingLoaded { windowLetter = nil }
            let limit = keepingLoaded ? max(Self.pageSize, forwardCount) : Self.pageSize
            pagePredicate = predicate
            let forward = words(matching: forwardPredicate(predicate), limit: limit)
            var before: [Word] = []
            if keepingLoaded, let letter = windowLetter, beforeCount > 0 {
                before = words(matching: StudyWords.all(predicate, Self.beforeLetter(letter)), limit: beforeCount, reverse: true).reversed()
            }
            forwardCount = forward.count
            beforeCount = before.count
            hasMoreWords = forward.count == limit
            hasMoreBefore = windowLetter.map { StudyWords.count(StudyWords.all(predicate, Self.beforeLetter($0)), in: modelContext) > before.count } ?? false
            setWords(before + forward)
        }
        loadSectionLetters()
        needsReload = false
        hasLoaded = true
    }

    /// Сохранение затронуло слова (в том числе правку написания) — буквы разделов могли поменяться
    private static func touchesWords(_ notification: Notification) -> Bool {
        [ModelContext.NotificationKey.insertedIdentifiers, .deletedIdentifiers, .updatedIdentifiers].contains { key in
            let ids = notification.userInfo?[key.rawValue] as? [PersistentIdentifier] ?? []
            return ids.contains { $0.entityName == "Word" }
        }
    }

    /// Сохранение добавило или удалило слова — список раздела под другой вкладкой устарел
    private static func addsOrRemovesWords(_ notification: Notification) -> Bool {
        [ModelContext.NotificationKey.insertedIdentifiers, .deletedIdentifiers].contains { key in
            let ids = notification.userInfo?[key.rawValue] as? [PersistentIdentifier] ?? []
            return ids.contains { $0.entityName == "Word" }
        }
    }

    /// Следующая часть — когда долистали до конца загруженного
    private func loadMoreWords() {
        guard hasMoreWords, let pagePredicate else { return }
        let next = words(matching: forwardPredicate(pagePredicate), limit: Self.pageSize, offset: forwardCount)
        forwardCount += next.count
        setWords(filteredWords + next)
        hasMoreWords = next.count == Self.pageSize
    }

    /// Предыдущая сотня слов перед загруженными — при прокрутке вверх или кнопкой «Показать слова раньше»
    private func loadEarlierWords() {
        guard hasMoreBefore, let pagePredicate, let letter = windowLetter else { return }
        let earlier = Array(words(matching: StudyWords.all(pagePredicate, Self.beforeLetter(letter)),
                                  limit: Self.pageSize, offset: beforeCount, reverse: true).reversed())
        beforeCount += earlier.count
        hasMoreBefore = earlier.count == Self.pageSize
        setWords(earlier + filteredWords)
    }

    /// Листают вверх и подошли к началу загруженных слов — подгрузить сотню раньше. Строки встают над видимыми,
    /// поэтому после вставки список сдвигается на прибавку высоты: на экране остаются те же слова
    private func earlierScroll(old: ListScroll, new: ListScroll) {
        if let base = earlier.heightBeforeLoad {
            guard new.height != base else { return }
            earlier.heightBeforeLoad = nil
            earlier.scrollView?.contentOffset.y += new.height - base
            return
        }
        guard hasMoreBefore, windowLetter != nil, pagePredicate != nil, !rail.isJumping, new.offset < old.offset, new.offset < Self.earlierTrigger else { return }
        earlier.heightBeforeLoad = new.height
        loadEarlierWords()
    }

    /// За сколько точек до верха списка начинать подгрузку (шапка с фильтрами ~300 pt)
    private static let earlierTrigger: CGFloat = 700

    /// Открыть список с буквы: только слова от неё и дальше, первая сотня
    private func openWindow(at letter: String) {
        guard let pagePredicate else { return }
        windowLetter = letter
        earlier.heightBeforeLoad = nil
        let forward = words(matching: forwardPredicate(pagePredicate), limit: Self.pageSize)
        forwardCount = forward.count
        beforeCount = 0
        hasMoreWords = forward.count == Self.pageSize
        hasMoreBefore = StudyWords.count(StudyWords.all(pagePredicate, Self.beforeLetter(letter)), in: modelContext) > 0
        setWords(forward)
    }

    private func forwardPredicate(_ base: Predicate<Word>) -> Predicate<Word> {
        guard let windowLetter else { return base }
        return StudyWords.all(base, Self.fromLetter(windowLetter))
    }

    /// Слова от буквы и дальше. Сравнение строк в базе побайтовое: заглавные (A–Z) идут раньше строчных (a–z),
    /// поэтому два диапазона. Слова не с латинской буквы (é…) в окно не попадают — они видны при просмотре с начала
    private static func fromLetter(_ letter: String) -> Predicate<Word> {
        let lower = letter.lowercased()
        return #Predicate<Word> { ($0.english >= lower && $0.english < "{") || ($0.english >= letter && $0.english < "a") }
    }

    /// Слова раньше буквы (цифры, знаки, буквы до неё в обоих регистрах)
    private static func beforeLetter(_ letter: String) -> Predicate<Word> {
        let lower = letter.lowercased()
        return #Predicate<Word> { $0.english < letter || ($0.english >= "a" && $0.english < lower) }
    }

    /// Весь раздел уже в списке — других букв в базе нет
    private var listIsComplete: Bool { windowLetter == nil && !hasMoreWords }

    private func setWords(_ words: [Word]) {
        filteredWords = words
        wordSections = AlphabetIndex.sections(for: words)
        loadedLetters = Set(wordSections.map(\.letter))
    }

    // MARK: - Колонка букв

    /// Колонка нужна только списку «По алфавиту» (в таблице разделов нет)
    private var showsRail: Bool { !tableMode && !filteredWords.isEmpty }

    /// Буквы, на которые есть слова во всём разделе. Пока список подгружается частями — считаем в базе, в фоне:
    /// 26 подсчётов «слова на букву», без чтения самих слов. Раньше читали тысячи слов на главном потоке при первой прокрутке
    private func loadSectionLetters() {
        rail.allLetters = nil
        guard !listIsComplete, let pagePredicate else { return }
        var hasher = Hasher()
        hasher.combine(filter)
        hasher.combine(statusFilter)
        hasher.combine(levelFilter)
        let key = hasher.finalize()
        if let cached = Self.lettersCache[key] {
            rail.allLetters = cached
            return
        }
        let checks = AlphabetIndex.letters.map { letter in
            let lower = letter.lowercased()
            return (letter, StudyWords.all(pagePredicate, #Predicate<Word> { $0.english.starts(with: lower) || $0.english.starts(with: letter) }))
        }
        let container = modelContext.container
        let state = rail
        state.lettersTask?.cancel()
        state.lettersTask = Task {
            let found = await Task.detached(priority: .userInitiated) { () -> Set<String>? in
                let context = ModelContext(container)
                var result: Set<String> = []
                for (letter, predicate) in checks {
                    guard let count = try? context.fetchCount(FetchDescriptor(predicate: predicate)) else { return nil }
                    if count > 0 { result.insert(letter) }
                }
                return result
            }.value
            guard !Task.isCancelled, let found else { return }
            Self.lettersCache[key] = found
            state.allLetters = found
        }
    }

    /// Прыжок к букве по нажатию в колонке. Буква уже загружена с начала — просто прокрутка; иначе список
    /// открывается с этой буквы (сотня слов, а не весь раздел). Нажатия подряд склеиваются: не чаще раза в 150 мс
    private func jump(to letter: String, proxy: ScrollViewProxy) {
        rail.pendingLetter = letter
        guard !rail.isJumping else { return }
        rail.isJumping = true
        Task {
            while let next = rail.pendingLetter {
                rail.pendingLetter = nil
                if !isLoadedFromStart(next) {
                    openWindow(at: next)
                    // Список принимает новые строки (их сотня) — дать ему кадр-другой до прокрутки
                    try? await Task.sleep(for: .milliseconds(80))
                }
                scrollToSection(next, proxy: proxy)
                try? await Task.sleep(for: .milliseconds(150))
            }
            rail.isJumping = false
        }
    }

    /// Раздел буквы загружен с самого начала: перед ним есть другой раздел или раньше слов нет совсем
    private func isLoadedFromStart(_ letter: String) -> Bool {
        guard let index = wordSections.firstIndex(where: { $0.letter == letter }) else { return pagePredicate == nil }
        return index > 0 || !hasMoreBefore
    }

    /// К первому слову раздела: строки списка прыгают надёжно, а заголовок раздела прилипает над ним
    private func scrollToSection(_ letter: String, proxy: ScrollViewProxy) {
        guard let first = wordSections.first(where: { $0.letter == letter })?.words.first else { return }
        proxy.scrollTo(first.id, anchor: .top)
    }

    /// Слова по запросу, по алфавиту без учёта регистра
    private func words(matching predicate: Predicate<Word>, limit: Int? = nil, offset: Int = 0, reverse: Bool = false) -> [Word] {
        var descriptor = FetchDescriptor(predicate: predicate,
                                         sortBy: [SortDescriptor(\Word.english, comparator: .localizedStandard, order: reverse ? .reverse : .forward)])
        descriptor.fetchLimit = limit
        descriptor.fetchOffset = offset
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    // MARK: - Выгрузка

    /// Открытый раздел для выгрузки: полное название и фильтры — «Pride and Prejudice · B1 · Учу»
    private var exportSectionTitle: String {
        var parts: [String] = []
        if case .list(let list) = filter { parts.append(list.name) } else { parts.append(filterTitle) }
        if let levelFilter { parts.append(levelFilter) }
        if let statusFilter { parts.append(statusFilter.title) }
        return parts.joined(separator: " · ")
    }

    /// Сколько слов в открытом разделе с фильтрами — как в списке на экране
    private var exportSectionCount: Int {
        switch statusFilter {
        // «Учу» и «Знаю» список загружает целиком
        case .learning, .known: filteredWords.count
        case .new: StudyWords.count(StudyWords.all(sectionPredicate(), #Predicate<Word> { $0.reps == 0 }), in: modelContext)
        case nil: totalCount
        }
    }

    /// Все слова открытого раздела с фильтрами, по алфавиту — без частей, как на экране
    private func sectionWordsForExport() -> [Word] {
        let base = sectionPredicate()
        switch statusFilter {
        case .learning, .known:
            let target = statusFilter
            return words(matching: StudyWords.all(base, #Predicate<Word> { $0.reps > 0 })).filter { $0.studyStatus == target }
        case .new:
            return words(matching: StudyWords.all(base, #Predicate<Word> { $0.reps == 0 }))
        case nil:
            return words(matching: base)
        }
    }

    // MARK: - Последний набор

    /// Запомненный набор; папку или словарь, которых больше нет, не восстанавливаем — откроется «Общий»
    private func rememberedFilter() -> DictionaryFilter? {
        let parts = lastFilterKey.split(separator: ":", maxSplits: 1).map(String.init)
        let value = parts.count > 1 ? parts[1] : ""
        switch parts.first {
        case "mistakes": return .mistakes
        case "extra": return .extra
        case "oxford": return .oxford(level: value.isEmpty ? nil : value)
        case "category":
            guard let id = UUID(uuidString: value) else { return nil }
            return categories.first { $0.id == id }.map(DictionaryFilter.category)
        case "list":
            guard let id = UUID(uuidString: value) else { return nil }
            return lists.first { $0.id == id }.map(DictionaryFilter.list)
        default: return nil
        }
    }

    // MARK: - Названия

    /// Длинное название словаря (книги) — первые 20 символов и «...»: «Adventures of Huckle...»
    static func shortName(_ name: String, limit: Int = 20) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard trimmed.count > limit else { return trimmed }
        return trimmed.prefix(limit).trimmingCharacters(in: .whitespaces) + "..."
    }

    private var filterTitle: String {
        switch filter {
        case .general: "Общий"
        case .category(let category): category.name
        case .list(let list): Self.shortName(list.name)
        case .mistakes: "С ошибками"
        case .oxford(let level): level.map { "Oxford · \($0)" } ?? "Oxford 5000"
        case .extra: "Дополнения"
        }
    }

    /// Новое слово попадает в открытую папку или словарь; из остальных разделов — в «Общий»
    private var addTargetName: String {
        if case .list(let list) = filter { return list.name }
        return currentCategoryForNewWord?.name ?? "Общий"
    }

    private var currentCategoryForNewWord: Category? {
        if case .category(let category) = filter { return category }
        return nil
    }

    private var currentListForNewWord: WordList? {
        if case .list(let list) = filter { return list }
        return nil
    }

    /// Папки пользователя — без тем встроенной базы
    private var userFolders: [Category] {
        let names = DataPreloader.bundledTopicNames
        return categories.filter { !names.contains($0.name) }
    }

    /// Совсем пустой «Общий»: показываем приглашение вместо списка
    private var showsEmptyState: Bool {
        hasLoaded && filteredWords.isEmpty && filter == .general && statusFilter == nil && levelFilter == nil
    }

    // MARK: - Экран

    var body: some View {
        VStack(spacing: 0) {
            header
            if showsEmptyState {
                emptyState
            } else {
                // Стандартный список iOS, а не ScrollView с ленивым стеком: тот на 10 000+ словах тормозил и от быстрых
                // прыжков по колонке букв оставлял пустой экран. List строит только видимые строки и надёжно прыгает
                ScrollViewReader { proxy in
                    List {
                        controls
                            .background(EnclosingScrollView { earlier.scrollView = $0 })
                            .lxListRow()
                        wordsList
                        Color.clear.frame(height: 24).lxListRow()
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .environment(\.defaultMinListRowHeight, 0)
                    .environment(\.defaultMinListHeaderHeight, 0)
                    // Колонка букв — по движению списка: фазы прокрутки (onScrollPhaseChange) List не сообщает,
                    // а смещение — да (проверено на симуляторе)
                    .onScrollGeometryChange(for: ListScroll.self, of: {
                        ListScroll(offset: $0.contentOffset.y, height: $0.contentSize.height)
                    }) { old, new in
                        if showsRail, abs(new.offset - old.offset) >= 1 { rail.scrolled() }
                        earlierScroll(old: old, new: new)
                    }
                    .overlay(alignment: .trailing) {
                        if showsRail {
                            AlphabetRailOverlay(state: rail, loadedLetters: loadedLetters, isComplete: listIsComplete) {
                                jump(to: $0, proxy: proxy)
                            }
                            .padding(.vertical, 56)
                        }
                    }
                }
            }
        }
        .background(Color.brandBackground.ignoresSafeArea())
        .onAppear {
            isOnScreen = true
            if restoresLastFilter, !didRestoreFilter {
                didRestoreFilter = true
                if let remembered = rememberedFilter(), remembered != filter {
                    skipFilterChange = true
                    filter = remembered
                    needsReload = true
                }
            }
            // Ответы в тренировках меняют ошибки — их число и раздел «Ошибки» обновляем всегда, остальное — если менялся состав
            if needsReload || filter == .mistakes {
                reloadWords()
            } else {
                mistakeCount = DictionaryCounts.mistakes(in: modelContext)
            }
        }
        .onDisappear { isOnScreen = false }
        .onChange(of: filter) { old, new in
            lastFilterKey = new.storageKey
            if skipFilterChange {
                skipFilterChange = false
                return
            }
            if isGoingBack {
                isGoingBack = false
            } else {
                history.append(old)
                if history.count > 20 { history.removeFirst() }
            }
            refilter()
        }
        .overlay(alignment: .leading) {
            if !history.isEmpty { backEdge }
        }
        // Есть куда вернуться в словаре — свайп от края листает разделы, а не закрывает экран
        .swipeBackDisabled(when: !history.isEmpty)
        .onChange(of: statusFilter) { _, _ in refilter() }
        .onChange(of: levelFilter) { _, _ in refilter() }
        // Любое сохранение (правка, скан, удаление темы со словами) — перечитываем, чтобы не показать удалённые слова.
        // Не на экране — не перечитываем: тренировки сохраняют каждый ответ. Вернутся на «Словарь» — onAppear перечитает
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { notification in
            if Self.touchesWords(notification) { Self.lettersCache.removeAll() }
            if isOnScreen {
                reloadWords()
            } else if Self.addsOrRemovesWords(notification) {
                needsReload = true
            }
        }
        .sheet(item: $foldersStart) { start in
            FoldersView(filter: $filter, startsOnTopics: start == .topics)
                .appThemedColorScheme()
        }
        .sheet(isPresented: $isShowingAddWord, onDismiss: { modelContext.saveReporting() }) {
            AddWordView(category: currentCategoryForNewWord, list: currentListForNewWord, targetName: addTargetName)
                .appThemedColorScheme()
        }
        // Правка могла сменить тему или написание — сохраняем, список перечитается
        .sheet(item: $wordToEdit, onDismiss: { modelContext.saveReporting() }) { word in
            EditWordView(word: word)
                .appThemedColorScheme()
        }
        .sheet(item: $wordToShow, onDismiss: { modelContext.saveReporting() }) { word in
            WordDetailView(word: word)
                .appThemedColorScheme()
        }
        .sheet(isPresented: $isShowingSearch, onDismiss: { modelContext.saveReporting() }) {
            WordSearchView()
                .appThemedColorScheme()
        }
        .sheet(isPresented: $isShowingExport) {
            WordExportSheet(sectionTitle: exportSectionTitle, sectionCount: exportSectionCount) { sectionWordsForExport() }
                .appThemedColorScheme()
        }
        .fullScreenCover(isPresented: $isShowingScan) {
            TextScanView { list in
                filter = .list(list)
            }
        }
    }

    /// Полоска у левого края: свайп вправо — к прежнему разделу
    private var backEdge: some View {
        Color.clear
            .frame(width: 16)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 15)
                    .onEnded { value in
                        if value.translation.width > 60, abs(value.translation.height) < value.translation.width {
                            goBack()
                        }
                    }
            )
    }

    private func goBack() {
        guard let previous = history.popLast() else { return }
        Haptics.tap()
        isGoingBack = true
        withAnimation(.easeInOut(duration: 0.2)) { filter = previous }
    }

    private var header: some View {
        HStack(spacing: 4) {
            if showsBackButton {
                LXBackButton(label: backTitle) { dismiss() }
            }
            Text("Словарь")
                .lxScreenTitle()
                .foregroundStyle(Color.brandDark)
            Spacer(minLength: 8)
            Button { tableMode.toggle() } label: {
                LXIconLabel(systemImage: tableMode ? "list.bullet" : "tablecells",
                            label: tableMode ? "Режим ленты" : "Режим таблицы")
            }
            .buttonStyle(.plain)
            Button { isShowingExport = true } label: {
                LXIconLabel(systemImage: "square.and.arrow.up", label: "Выгрузить слова")
            }
            .buttonStyle(.plain)
            LXMenu {
                Button { isShowingAddWord = true } label: { Label("Добавить слово", systemImage: "plus") }
                Button { isShowingScan = true } label: { Label("Слова из текста", systemImage: "text.viewfinder") }
            } label: {
                LXIconLabel(systemImage: "plus", label: "Добавить", isSoft: true)
            }
        }
        .padding(.leading, showsBackButton ? 8 : 16)
        .padding(.trailing, 8)
        .frame(minHeight: 52)
    }

    /// Чипы списка, папок и ошибок, поиск, состояния слов и заголовок списка
    private var controls: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    LXMenu {
                        quickPickMenu
                    } label: {
                        LXChipLabel(title: filterTitle, detail: "· \(totalCount.formatted())", isOn: true, chevron: true)
                    }
                    .frame(maxWidth: 190)
                    .padding(.vertical, 4)
                    LXChip(title: "Папки", systemImage: "folder") { foldersStart = .root }
                    LXChip(title: "С ошибками", systemImage: "flag", isOn: filter == .mistakes) {
                        if filter != .mistakes {
                            filter = .mistakes
                        } else if !history.isEmpty {
                            goBack()
                        } else {
                            filter = .general
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.top, 2)

            Button { isShowingSearch = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").scaledFont(size: 17)
                    Text("Искать в словаре").scaledFont(size: 16)
                    Spacer()
                }
                .foregroundStyle(Color.brandMuted)
                .padding(.horizontal, 14)
                .frame(height: 48)
                .lxFill(radius: 14)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .accessibilityLabel("Искать в словаре")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    LXChip(title: "Все", isOn: statusFilter == nil) { statusFilter = nil }
                    ForEach(WordStatus.allCases) { status in
                        LXChip(title: status.title, status: status, isOn: statusFilter == status) {
                            statusFilter = statusFilter == status ? nil : status
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.top, 8)

            HStack {
                LXSectionLabel(text: "По алфавиту")
                Spacer()
                levelMenu
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .frame(minHeight: 44)
        }
    }

    /// Быстрый выбор списка; полный перечень — в «Папках»
    @ViewBuilder
    private var quickPickMenu: some View {
        pickButton("Общий", systemImage: "book.closed", item: .general)
        pickButton("Слова с ошибками (\(mistakeCount))", systemImage: "flag", item: .mistakes)
        if !lists.isEmpty || !userFolders.isEmpty {
            Divider()
            ForEach(lists.prefix(6)) { list in
                pickButton(Self.shortName(list.name), systemImage: "text.book.closed", item: .list(list))
            }
            ForEach(userFolders.prefix(6)) { folder in
                pickButton(folder.name, systemImage: "folder", item: .category(folder))
            }
        }
        Divider()
        pickButton("Oxford 5000", systemImage: "books.vertical", item: .oxford(level: nil))
        pickButton("Дополнения", systemImage: "books.vertical", item: .extra)
        Button { foldersStart = .topics } label: { Label("Темы…", systemImage: "square.grid.2x2") }
        Button { foldersStart = .root } label: { Label("Все папки…", systemImage: "folder.badge.gearshape") }
    }

    private func pickButton(_ title: String, systemImage: String, item: DictionaryFilter) -> some View {
        Button { filter = item } label: {
            Label(title, systemImage: filter == item ? "checkmark" : systemImage)
        }
    }

    /// Уровень слов: A1–C2 или один
    private var levelMenu: some View {
        LXMenu {
            levelButton("Все уровни", level: nil)
            ForEach(CEFRLevel.allCases, id: \.rawValue) { level in
                levelButton(level.rawValue, level: level.rawValue)
            }
        } label: {
            HStack(spacing: 4) {
                Text(levelFilter ?? "A1–C2")
                Image(systemName: "line.3.horizontal.decrease")
            }
            .scaledFont(size: 13, weight: .medium)
            .foregroundStyle(levelFilter == nil ? Color.brandMuted : Color.brandTint)
            .frame(minHeight: 44)
        }
        .accessibilityLabel("Уровень слов")
    }

    private func levelButton(_ title: String, level: String?) -> some View {
        Button { levelFilter = level } label: {
            if levelFilter == level {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    // MARK: - Список

    @ViewBuilder
    private var wordsList: some View {
        if filteredWords.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: filter == .mistakes ? "checkmark.circle" : "tray")
                    .scaledFont(size: 40)
                    .foregroundStyle(filter == .mistakes ? Color.statusKnown : Color.brandMuted)
                Text(filter == .mistakes ? "Слов с ошибками нет" : "В этом разделе пока нет слов")
                    .scaledFont(size: 15, weight: .medium)
                    .foregroundStyle(Color.brandMuted)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 48)
            .lxListRow()
        } else if tableMode {
            LXTableHeader().lxListRow()
            if hasMoreBefore { earlierButton }
            ForEach(filteredWords) { word in wordRow(word) }
        } else {
            if hasMoreBefore { earlierButton }
            // Разделы с буквами; заголовок буквы прилипает к верху, как в «Контактах».
            // Справа у строк 30 pt, чтобы колонка букв не закрывала уровень и состояние
            ForEach(wordSections) { section in
                Section {
                    ForEach(section.words) { word in wordRow(word) }
                } header: {
                    AlphabetSectionHeader(letter: section.letter)
                        .listRowInsets(EdgeInsets())
                }
                .listSectionSeparator(.hidden)
            }
        }
    }

    /// Список открыт с буквы из колонки — слова до неё подгружаются по кнопке
    private var earlierButton: some View {
        Button(action: loadEarlierWords) {
            Label("Показать слова раньше", systemImage: "arrow.up")
                .scaledFont(size: 15, weight: .medium)
                .foregroundStyle(Color.brandTint)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lxListRow()
    }

    private func wordRow(_ word: Word) -> some View {
        Group {
            if tableMode { LXTableRow(word: word) } else { LXWordRow(word: word, trailingInset: 30) }
        }
        .onTapGesture { wordToShow = word }
        .lxContextMenu {
            Button { wordToEdit = word } label: { Label("Изменить", systemImage: "pencil") }
            // Открыт свой словарь — слово можно убрать из него, не удаляя совсем
            if case .list(let list) = filter {
                Button(role: .destructive) {
                    word.lists.removeAll { $0.id == list.id }
                    modelContext.saveReporting()
                } label: { Label("Удалить из словаря", systemImage: "minus.circle") }
            }
        }
        .onAppear {
            // Не менять список прямо во время показа ячейки — со следующего шага
            if word.id == filteredWords.last?.id { Task { loadMoreWords() } }
        }
        .lxListRow()
    }

    /// Пустой словарь: приглашение читать, выбрать слова по уровню или сфотографировать текст
    private var emptyState: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                OpenBookIllustration()
                    .frame(width: 160, height: 120)
                Text("Здесь появятся ваши слова")
                    .scaledFont(size: 28, weight: .medium, design: .serif)
                    .foregroundStyle(Color.brandDark)
                    .multilineTextAlignment(.center)
                    .padding(.top, 20)
                Text("Читайте книгу и касайтесь незнакомых слов. Каждое сохранится сюда вместе с примером и названием книги.")
                    .scaledFont(size: 15)
                    .foregroundStyle(Color.brandMuted)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .padding(.top, 10)
            }
            .padding(.horizontal, 32)
            Spacer(minLength: 0)
            VStack(spacing: 8) {
                LXButton(title: "Открыть читалку", systemImage: "book.closed") { mode = .reading }
                LXButton(title: "Выбрать слова по уровню", style: .soft) { foldersStart = .root }
                LXButton(title: "Сканировать текст", systemImage: "text.viewfinder", style: .text) { isShowingScan = true }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }
}

/// Раскрытая книга с закладкой — картинка пустого словаря (холст «Словарь»)
struct OpenBookIllustration: View {
    var body: some View {
        ZStack {
            Self.book.fill(Color.brandAccent)
            Self.book.stroke(Color.brandTint, style: Self.style)
            Self.spine.stroke(Color.brandTint, style: Self.style)
            Self.lines.stroke(Color.brandTint, style: Self.style)
            Self.bookmark.stroke(Color.statusLearning, style: Self.style)
        }
        .accessibilityLabel("Раскрытая книга")
    }

    private static let style = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)

    private static var book: Path {
        var p = Path()
        p.move(to: CGPoint(x: 80, y: 28))
        p.addCurve(to: CGPoint(x: 18, y: 20), control1: CGPoint(x: 64, y: 16), control2: CGPoint(x: 38, y: 14))
        p.addLine(to: CGPoint(x: 18, y: 94))
        p.addCurve(to: CGPoint(x: 80, y: 102), control1: CGPoint(x: 38, y: 88), control2: CGPoint(x: 64, y: 90))
        p.addCurve(to: CGPoint(x: 142, y: 94), control1: CGPoint(x: 96, y: 90), control2: CGPoint(x: 122, y: 88))
        p.addLine(to: CGPoint(x: 142, y: 20))
        p.addCurve(to: CGPoint(x: 80, y: 28), control1: CGPoint(x: 122, y: 14), control2: CGPoint(x: 96, y: 16))
        p.closeSubpath()
        return p
    }

    private static var spine: Path {
        var p = Path()
        p.move(to: CGPoint(x: 80, y: 28))
        p.addLine(to: CGPoint(x: 80, y: 102))
        return p
    }

    private static var lines: Path {
        var p = Path()
        for (start, end, c1, c2) in [
            (CGPoint(x: 34, y: 40), CGPoint(x: 66, y: 43), CGPoint(x: 44, y: 38), CGPoint(x: 56, y: 39)),
            (CGPoint(x: 34, y: 54), CGPoint(x: 66, y: 57), CGPoint(x: 44, y: 52), CGPoint(x: 56, y: 53)),
            (CGPoint(x: 94, y: 43), CGPoint(x: 126, y: 40), CGPoint(x: 104, y: 39), CGPoint(x: 116, y: 38)),
            (CGPoint(x: 94, y: 57), CGPoint(x: 126, y: 54), CGPoint(x: 104, y: 53), CGPoint(x: 116, y: 52))
        ] {
            p.move(to: start)
            p.addCurve(to: end, control1: c1, control2: c2)
        }
        return p
    }

    private static var bookmark: Path {
        var p = Path()
        p.move(to: CGPoint(x: 112, y: 14))
        p.addLine(to: CGPoint(x: 112, y: 36))
        p.addLine(to: CGPoint(x: 120, y: 30))
        p.addLine(to: CGPoint(x: 128, y: 36))
        p.addLine(to: CGPoint(x: 128, y: 16))
        return p
    }
}

private extension View {
    /// Строка списка без системных отступов, линий и фона — вид как у прежнего списка
    func lxListRow() -> some View {
        listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

/// Смещение и высота содержимого списка — для подгрузки слов выше
private struct ListScroll: Equatable {
    var offset: CGFloat
    var height: CGFloat
}

/// Высота списка перед подгрузкой слов выше (nil — подгрузки нет). Класс, а не @State-значение: прокрутка меняет его
/// каждый кадр, и экран от этого не должен перерисовываться
private final class EarlierLoad {
    var heightBeforeLoad: CGFloat?
    weak var scrollView: UIScrollView?
}

/// Прокрутка UIKit под стандартным List: только через неё можно сдвинуть список на точное число точек
/// (ScrollPosition.scrollTo(y:) на List не действует — проверено на симуляторе)
private struct EnclosingScrollView: UIViewRepresentable {
    let found: (UIScrollView) -> Void

    func makeUIView(context: Context) -> Finder {
        let view = Finder()
        view.found = found
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Finder, context: Context) { view.found = found }

    final class Finder: UIView {
        var found: ((UIScrollView) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            var view = superview
            while let current = view, !(current is UIScrollView) { view = current.superview }
            if let scrollView = view as? UIScrollView { found?(scrollView) }
        }
    }
}
