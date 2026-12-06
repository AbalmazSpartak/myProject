import SwiftUI
import SwiftData

/// «Выгрузить слова» из «Словаря»: какие слова (учу и знаю / открытый раздел) и формат (таблица CSV / Anki),
/// дальше — окно iOS «Поделиться»: сохранить в «Файлы», AirDrop, мессенджер, почта
struct WordExportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    /// «Этот раздел»: название с фильтрами, сколько слов и сами слова — читаются только при выгрузке
    let sectionTitle: String
    let sectionCount: Int
    let sectionWords: () -> [Word]

    private enum Scope { case studied, section }

    @State private var scope = Scope.studied
    @AppStorage("word_export_format") private var format = WordExport.Format.csv
    /// Слов «учу и знаю» во всех разделах
    @State private var studiedCount = 0
    @State private var isPreparing = false
    @State private var shared: SharedFile?
    @State private var message: String?

    private struct SharedFile: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private var count: Int { scope == .studied ? studiedCount : sectionCount }

    var body: some View {
        VStack(spacing: 0) {
            LXNavBar(title: "Выгрузка слов") {
                LXTextButton(title: "Закрыть", isMuted: true) { dismiss() }
            } trailing: {
                EmptyView()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    label("Какие слова")
                    LXGroup {
                        option(isOn: scope == .studied, title: "Учу и знаю",
                               detail: "\(RussianPlural.words(studiedCount)) · все разделы") { scope = .studied }
                        option(isOn: scope == .section, title: "Этот раздел",
                               detail: "\(sectionTitle) · \(RussianPlural.words(sectionCount))") { scope = .section }
                    }
                    label("Формат")
                    LXGroup {
                        option(isOn: format == .csv, title: WordExport.Format.csv.title,
                               detail: "Excel, Numbers, Google Таблицы: слово, перевод, транскрипция, пример, уровень, состояние") {
                            format = .csv
                        }
                        option(isOn: format == .anki, title: WordExport.Format.anki.title,
                               detail: "Колода «LexiStream»: слово → перевод, транскрипция и пример") { format = .anki }
                    }
                    LXButton(title: isPreparing ? "Готовлю файл…" : count > 0 ? "Выгрузить \(RussianPlural.words(count))" : "Нет слов",
                             systemImage: "square.and.arrow.up", isEnabled: count > 0 && !isPreparing, action: export)
                        .padding(.top, 20)
                    Text(hint)
                        .scaledFont(size: 13)
                        .foregroundStyle(Color.brandMuted)
                        .lineSpacing(2)
                        .padding(.horizontal, 4)
                        .padding(.top, 12)
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 24)
            }
        }
        .background(Color.brandBackground.ignoresSafeArea())
        .task {
            studiedCount = (try? modelContext.fetchCount(FetchDescriptor<Word>(predicate: #Predicate { $0.reps > 0 }))) ?? 0
            if studiedCount == 0, sectionCount > 0 { scope = .section }
        }
        .sheet(item: $shared) { file in
            ActivitySheet(url: file.url) { shared = nil }
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
        }
        .lxAlert("Выгрузка слов", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private var hint: String {
        if count == 0 {
            return scope == .studied
                ? "Здесь будут слова, которые вы начали повторять в карточках. Пока их нет — выберите «Этот раздел»."
                : "В открытом разделе нет слов."
        }
        return switch format {
        case .csv:
            "Файл можно сохранить в «Файлы», отправить на компьютер или в мессенджер. Пример — из книги, если слово добавлено из неё, иначе из словаря."
        case .anki:
            "В Anki на компьютере: «Файл» → «Импортировать» и выберите этот файл; на iPhone — откройте его в AnkiMobile. Прогресс повторений не переносится: в Anki слова начнут повторяться заново."
        }
    }

    private func label(_ text: String) -> some View {
        LXSectionLabel(text: text)
            .padding(.horizontal, 4)
            .padding(.top, 20)
            .padding(.bottom, 8)
    }

    private func option(isOn: Bool, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isOn ? "largecircle.fill.circle" : "circle")
                    .scaledFont(size: 22)
                    .foregroundStyle(isOn ? Color.brandTint : Color.brandMuted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .scaledFont(size: 16)
                        .foregroundStyle(Color.brandDark)
                    Text(detail)
                        .scaledFont(size: 13)
                        .foregroundStyle(Color.brandMuted)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// Слова — из базы, файл — во временную папку, дальше окно «Поделиться»
    private func export() {
        isPreparing = true
        let words = scope == .studied ? studiedWords() : sectionWords()
        let rows = words.map(WordExport.Row.init)
        let format = format
        Task {
            defer { isPreparing = false }
            do {
                shared = SharedFile(url: try await Task.detached(priority: .userInitiated) {
                    try Self.write(rows, format: format)
                }.value)
            } catch {
                message = "Не получилось подготовить файл: \(error.localizedDescription)"
            }
        }
    }

    private func studiedWords() -> [Word] {
        let descriptor = FetchDescriptor<Word>(predicate: #Predicate { $0.reps > 0 },
                                               sortBy: [SortDescriptor(\Word.english, comparator: .localizedStandard)])
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    /// Файл с понятным именем во временной папке приложения; прежние выгрузки удаляются
    private nonisolated static func write(_ rows: [WordExport.Row], format: WordExport.Format) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WordExport", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(WordExport.fileName(format: format))
        try WordExport.data(rows, format: format).write(to: url, options: .atomic)
        return url
    }
}

extension WordExport.Row {
    init(_ word: Word) {
        self.init(word: word.english,
                  translation: word.russian,
                  transcription: Word.bareTranscription(word.transcription),
                  partOfSpeech: word.russianPartOfSpeech,
                  example: word.shownExample,
                  exampleSource: word.showsBookExample ? word.bookExampleSource : "",
                  level: word.cefrLevel,
                  status: word.studyStatus.title,
                  lists: word.lists.map(\.name).sorted())
    }
}

/// Системное окно «Поделиться» для файла; закрыли или поделились — onFinish
private struct ActivitySheet: UIViewControllerRepresentable {
    let url: URL
    let onFinish: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onFinish() }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
