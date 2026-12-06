import SwiftUI
import SwiftData

extension DictionaryView {
    // MARK: - Чтение слов

    func reloadWords() {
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
    func sectionPredicate() -> Predicate<Word> {
        var base = scopePredicate()
        if let level = levelFilter {
            base = StudyWords.all(base, #Predicate<Word> { $0.cefrLevel == level })
        }
        return base
    }

    /// Первая часть слов раздела; при перечитывании — столько, сколько уже было загружено, чтобы список не прыгал
    func refilter(keepingLoaded: Bool = false) {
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
    static func touchesWords(_ notification: Notification) -> Bool {
        [ModelContext.NotificationKey.insertedIdentifiers, .deletedIdentifiers, .updatedIdentifiers].contains { key in
            let ids = notification.userInfo?[key.rawValue] as? [PersistentIdentifier] ?? []
            return ids.contains { $0.entityName == "Word" }
        }
    }

    /// Сохранение добавило или удалило слова — список раздела под другой вкладкой устарел
    static func addsOrRemovesWords(_ notification: Notification) -> Bool {
        [ModelContext.NotificationKey.insertedIdentifiers, .deletedIdentifiers].contains { key in
            let ids = notification.userInfo?[key.rawValue] as? [PersistentIdentifier] ?? []
            return ids.contains { $0.entityName == "Word" }
        }
    }

    /// Следующая часть — когда долистали до конца загруженного
    func loadMoreWords() {
        guard hasMoreWords, let pagePredicate else { return }
        let next = words(matching: forwardPredicate(pagePredicate), limit: Self.pageSize, offset: forwardCount)
        forwardCount += next.count
        setWords(filteredWords + next)
        hasMoreWords = next.count == Self.pageSize
    }

    /// Предыдущая сотня слов перед загруженными — при прокрутке вверх или кнопкой «Показать слова раньше»
    func loadEarlierWords() {
        guard hasMoreBefore, let pagePredicate, let letter = windowLetter else { return }
        let earlier = Array(words(matching: StudyWords.all(pagePredicate, Self.beforeLetter(letter)),
                                  limit: Self.pageSize, offset: beforeCount, reverse: true).reversed())
        beforeCount += earlier.count
        hasMoreBefore = earlier.count == Self.pageSize
        setWords(earlier + filteredWords)
    }

    /// Листают вверх и подошли к началу загруженных слов — подгрузить сотню раньше. Строки встают над видимыми,
    /// поэтому после вставки список сдвигается на прибавку высоты: на экране остаются те же слова
    func earlierScroll(old: ListScroll, new: ListScroll) {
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
    func openWindow(at letter: String) {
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
    var listIsComplete: Bool { windowLetter == nil && !hasMoreWords }

    private func setWords(_ words: [Word]) {
        filteredWords = words
        wordSections = AlphabetIndex.sections(for: words)
        loadedLetters = Set(wordSections.map(\.letter))
    }

    // MARK: - Последний набор

    /// Запомненный набор; папку или словарь, которых больше нет, не восстанавливаем — откроется «Общий»
    func rememberedFilter() -> DictionaryFilter? {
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
}
