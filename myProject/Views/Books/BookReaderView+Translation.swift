import SwiftUI
import SwiftData
import UniformTypeIdentifiers

extension BookReaderView {
    // MARK: - Перевод книги

    func loadTranslation() {
        translationParagraphs = ParallelText.flatten(book.translationChapters)
        alignment = book.alignment
    }

    func updateChapterTranslations() {
        chapterTranslations = alignment.map {
            ParallelText.paragraphs(chapter: chapterIndex, alignment: $0, translation: translationParagraphs)
        } ?? []
    }

    /// Абзацы открытой страницы с переводом; до первого листания — несколько абзацев от места чтения
    var pageTranslationItems: [PageTranslationView.Item] {
        guard let chapter, chapterStarts.indices.contains(chapterIndex) else { return [] }
        let top = min(max(book.position - chapterStarts[chapterIndex], 0), max(chapter.paragraphs.count - 1, 0))
        let range = pageParagraphs.range ?? top...min(top + 2, chapter.paragraphs.count - 1)
        // Картинка (схема со скана) — не текст, переводить нечего
        return range.filter { chapter.paragraphs.indices.contains($0) && !BookFigure.isFigure(chapter.paragraphs[$0]) }.map { index in
            PageTranslationView.Item(id: index, original: chapter.paragraphs[index],
                                     translation: chapterTranslations.indices.contains(index) ? chapterTranslations[index] : nil)
        }
    }

    /// Файл перевода из «Файлов»: тот же разбор, что у книг; язык должен отличаться от языка книги
    func importTranslation(_ url: URL) async {
        isAligning = true
        defer { isAligning = false }
        guard let parsed = try? await Task.detached(priority: .userInitiated, operation: { try BookParser.parse(url) }).value else {
            translationError = String(localized: "Не получилось открыть файл. Подходят .epub без защиты, .fb2, .mobi, .azw3, .txt, .md и .html.")
            return
        }
        let translation = parsed.chapters
        guard BookLanguage.detect(translation) != language else {
            translationError = String(localized: "Похоже, это не перевод: язык файла тот же, что у книги.")
            return
        }
        let original = chapters
        // Английская книга и русский перевод — пары абзацев ищутся и по словарю базы, не только по длине
        let usesLexicon = isEnglish && BookLanguage.detect(translation) == "ru"
        let aligned = await Task.detached(priority: .userInitiated) {
            ParallelText.align(original, translation: translation, lexicon: usesLexicon ? AlignmentLexicon.bundled : nil)
        }.value
        book.translationData = try? JSONEncoder().encode(translation)
        book.alignmentData = try? JSONEncoder().encode(aligned)
        modelContext.saveReporting()
        loadTranslation()
        updateChapterTranslations()
        showsParallel = true
        translationVersion += 1
    }

    /// Перевод книги для выделенного или нажатого: предложения перевода абзаца. Абзац без своего перевода
    /// (переводчик слил его с предыдущим) — ищем у предыдущего, оба абзаца одним текстом
    func bookPassage(paragraph: Int, range: NSRange) -> BookPassage? {
        guard let chapter, chapter.paragraphs.indices.contains(paragraph), chapterTranslations.indices.contains(paragraph) else { return nil }
        var owner = paragraph
        while chapterTranslations[owner] == nil, owner > 0, paragraph - owner < 3 { owner -= 1 }
        guard let translation = chapterTranslations[owner] else { return nil }
        let original = chapter.paragraphs[owner...paragraph].joined(separator: " ")
        let shift = chapter.paragraphs[owner..<paragraph].reduce(0) { $0 + ($1 as NSString).length + 1 }
        return ParallelText.passage(original: original, selected: NSRange(location: range.location + shift, length: range.length),
                                    translation: translation, lexicon: isEnglish ? AlignmentLexicon.bundled : nil)
    }

    /// «Сдвинуть перевод» с этого абзаца до конца главы: +1 — здесь следующий абзац перевода, −1 — предыдущий
    func shiftTranslation(from paragraph: Int, by delta: Int) {
        guard let alignment else { return }
        let shifted = ParallelText.shift(alignment, chapter: chapterIndex, from: paragraph, by: delta,
                                         translationCount: translationParagraphs.count)
        book.alignmentData = try? JSONEncoder().encode(shifted)
        modelContext.saveReporting()
        self.alignment = shifted
        updateChapterTranslations()
        translationVersion += 1
    }

    func removeTranslation() {
        book.setTranslation(nil)
        modelContext.saveReporting()
        loadTranslation()
        updateChapterTranslations()
        translationVersion += 1
    }
}

/// Перевод встал не напротив своего абзаца — сдвинуть с этого места до конца главы
struct ShiftTranslationMenu: View {
    let onShift: (Int) -> Void

    var body: some View {
        Section("Перевод не тот? Сдвиг до конца главы") {
            Button { onShift(1) } label: {
                Label("Здесь следующий абзац перевода", systemImage: "arrow.down")
            }
            Button { onShift(-1) } label: {
                Label("Здесь предыдущий абзац перевода", systemImage: "arrow.up")
            }
        }
    }
}

/// Абзацы открытой страницы (режим страниц) — для «Перевод страницы» и закладки в шапке.
/// В отдельном объекте: листание перерисовывает только кнопку закладки, а не читалку
@Observable
final class PageParagraphs {
    var range: ClosedRange<Int>?
}

/// «Перевод страницы»: абзацы открытой страницы и их перевод
struct PageTranslationView: View {
    struct Item: Identifiable {
        let id: Int
        let original: String
        let translation: String?
    }

    let items: [Item]
    /// Абзац книги и сдвиг: +1 — здесь следующий абзац перевода, −1 — предыдущий
    let onShift: (Int, Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.original)
                                .scaledFont(size: 14, design: .serif)
                                .foregroundColor(Color.brandMuted)
                            HStack(alignment: .top) {
                                Text(item.translation ?? String(localized: "В переводе этот абзац объединён с соседним."))
                                    .scaledFont(size: 17, design: .serif)
                                    .foregroundColor(item.translation == nil ? Color.brandMuted : .brandDark)
                                    .italic(item.translation == nil)
                                Spacer(minLength: 4)
                                if item.translation != nil {
                                    LXMenu {
                                        ShiftTranslationMenu { onShift(item.id, $0) }
                                    } label: {
                                        Image(systemName: "arrow.up.arrow.down.circle")
                                            .scaledFont(size: 18)
                                            .foregroundColor(Color.brandMuted)
                                    }
                                    .accessibilityLabel("Сдвинуть перевод")
                                }
                            }
                        }
                    }
                }
                .padding(20)
            }
            .background(Color.brandBackground.ignoresSafeArea())
            .navigationTitle("Перевод страницы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }
}
