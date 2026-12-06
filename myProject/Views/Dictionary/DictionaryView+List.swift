import SwiftUI
import SwiftData

extension DictionaryView {
    // MARK: - Список

    @ViewBuilder
    var wordsList: some View {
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
    var emptyState: some View {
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
