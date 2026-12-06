import SwiftUI
import SwiftData

/// «Словарь» по дизайну LexiStream: чипы списка, папок и ошибок, поиск, состояния слов, список или таблица
struct DictionaryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) var modelContext

    @Query(sort: \Category.name) var categories: [Category]
    @Query(sort: \WordList.createdAt, order: .reverse) var lists: [WordList]
    /// Читаем только слова выбранного раздела, запросом к базе. Все слова (10 000+ с книгами) не читаем:
    /// на iPhone 12 это ~2 с подвисания при первом открытии «Словаря». И не через @Query — тот перечитывает
    /// при каждой перерисовке
    @State var filteredWords: [Word] = []
    /// Разделы с буквами и буквы загруженной части — считаем один раз при смене списка, а не на каждую перерисовку при прокрутке
    @State var wordSections: [AlphabetIndex.Section] = []
    @State var loadedLetters: Set<String> = []
    /// Список подгружается частями: «Общий» со словами из книг — тысячи слов (~0,8 с на iPhone 12 целиком)
    static let pageSize = 100
    @State var pagePredicate: Predicate<Word>?
    @State var hasMoreWords = false
    /// Список открыт с буквы из колонки (nil — с начала): грузим не весь раздел, а слова от этой буквы частями.
    /// Загрузка всего Oxford ради прыжка занимала на iPhone 12 1,2 с, и список от тысяч новых строк недорисовывал ячейки
    @State var windowLetter: String?
    /// Сколько слов загружено от начала окна вперёд и сколько — до его буквы (кнопкой «Показать слова раньше»)
    @State var forwardCount = 0
    @State var beforeCount = 0
    @State var hasMoreBefore = false
    /// Слова добавили или удалили, пока «Словарь» был под другой вкладкой, — перечитать при возвращении.
    /// Без этого список перечитывался при каждом переключении на вкладку
    @State var needsReload = true
    /// Вкладка «Словарь» живёт и под другими экранами — перечитывать базу на каждое сохранение стоит только на экране
    @State private var isOnScreen = false
    /// Первое чтение прошло — до него не показываем «пустой словарь»
    @State var hasLoaded = false
    @State var mistakeCount = 0
    /// Сколько слов в выбранном разделе (с учётом уровня) — число на чипе списка
    @State var totalCount = 0

    /// Колонка букв: видна при прокрутке и ещё 2 с после остановки. Своё состояние — чтобы показ и скрытие
    /// колонки не перерисовывали весь список
    @State var rail = AlphabetRailState()
    /// Подгрузка слов выше окна при прокрутке вверх: после вставки строк сверху список сдвигается, чтобы остаться на месте
    @State var earlier = EarlierLoad()
    /// Буквы раздела по запросам к базе — запоминаем, пока слова не менялись
    static var lettersCache: [Int: Set<String>] = [:]

    @State var filter: DictionaryFilter
    /// Где были до нынешнего раздела: свайп от левого края и повторное нажатие «С ошибками» возвращают назад
    @State private var history: [DictionaryFilter] = []
    @State private var isGoingBack = false
    /// Фильтры под поиском: состояние слова и уровень
    @State var statusFilter: WordStatus?
    @State var levelFilter: String?
    @AppStorage("dictionary_table_mode") var tableMode = false
    @AppStorage(AppMode.storageKey) var mode = AppMode.learning

    /// Последний открытый набор слов: «Словарь» открывается с него (просьба пользователя 2026-11-27 —
    /// раньше всегда открывался «Общий», где у многих почти нет слов)
    @AppStorage("dictionary_last_filter") var lastFilterKey = ""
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
    @State var foldersStart: FoldersStart?
    @State private var isShowingAddWord = false
    @State private var isShowingSearch = false
    @State var isShowingScan = false
    /// «Выгрузить слова» — таблица CSV или файл для Anki
    @State private var isShowingExport = false
    @State var wordToEdit: Word?
    /// Нажали на строку — карточка слова
    @State var wordToShow: Word?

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

    var header: some View {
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

}
