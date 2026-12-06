import SwiftUI
import SwiftData

extension DictionaryView {
    // MARK: - Колонка букв

    /// Колонка нужна только списку «По алфавиту» (в таблице разделов нет)
    var showsRail: Bool { !tableMode && !filteredWords.isEmpty }

    /// Буквы, на которые есть слова во всём разделе. Пока список подгружается частями — считаем в базе, в фоне:
    /// 26 подсчётов «слова на букву», без чтения самих слов. Раньше читали тысячи слов на главном потоке при первой прокрутке
    func loadSectionLetters() {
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
    func jump(to letter: String, proxy: ScrollViewProxy) {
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
    func words(matching predicate: Predicate<Word>, limit: Int? = nil, offset: Int = 0, reverse: Bool = false) -> [Word] {
        var descriptor = FetchDescriptor(predicate: predicate,
                                         sortBy: [SortDescriptor(\Word.english, comparator: .localizedStandard, order: reverse ? .reverse : .forward)])
        descriptor.fetchLimit = limit
        descriptor.fetchOffset = offset
        return (try? modelContext.fetch(descriptor)) ?? []
    }
}
