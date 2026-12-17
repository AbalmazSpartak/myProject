import SwiftUI
import SwiftData

/// «Из вставленного текста»: текст из буфера или набранный — книга, как из .txt (главы — по строкам «Глава …» или частями)
struct TextImportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var books: [Book]
    @State private var title = ""
    @State private var text = ""
    @State private var pendingImport: PendingBookImport?
    @State private var errorMessage: String?
    @State private var isAdding = false
    @FocusState private var isEditing: Bool

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Название (необязательно)", text: $title)
                    .textFieldStyle(.roundedBorder)
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $text)
                        .focused($isEditing)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.brandBorder, lineWidth: 1))
                    if text.isEmpty {
                        Text("Вставьте или наберите текст. Абзацы — через пустую строку, главы — строками «Глава 1», «Chapter 2»…")
                            .scaledFont(size: 15)
                            .foregroundStyle(Color.brandMuted)
                            .padding(16)
                            .allowsHitTesting(false)
                    }
                }
                HStack {
                    // Системная кнопка «Вставить»: без вопроса «Разрешить вставку?»
                    PasteButton(payloadType: String.self) { strings in
                        text = strings.joined(separator: "\n\n")
                    }
                    .buttonBorderShape(.capsule)
                    Spacer()
                    if !trimmed.isEmpty {
                        Text(DictionaryCounts.words(trimmed.split(whereSeparator: \.isWhitespace).count))
                            .scaledFont(size: 13)
                            .foregroundStyle(Color.brandMuted)
                    }
                }
            }
            .padding(16)
            .background(Color.brandBackground.ignoresSafeArea())
            .navigationTitle("Текст")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Добавить") { Task { await add() } }
                        .disabled(trimmed.isEmpty || isAdding)
                }
            }
            .bookImportPrompts(pending: $pendingImport, books: books, onAdded: { _ in dismiss() }, onOpenExisting: { _ in dismiss() })
            .lxAlert(String(localized: "Не получилось"), isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func add() async {
        isAdding = true
        defer { isAdding = false }
        let source = trimmed
        let name = title.trimmingCharacters(in: .whitespaces).isEmpty ? Self.suggestedTitle(source) : title.trimmingCharacters(in: .whitespaces)
        do {
            let parsed = try await Task.detached(priority: .userInitiated) {
                try BookParser.parse(Data(source.utf8), fileExtension: "txt", fileName: name)
            }.value
            if await BookImportCheck.add(parsed, books: books, context: modelContext, pending: $pendingImport) != nil {
                dismiss()
            }
        } catch {
            errorMessage = String(localized: "В тексте нет слов — добавлять нечего.")
        }
    }

    /// Название без подсказки: первая строка текста, не длиннее 60 знаков
    static func suggestedTitle(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !line.isEmpty else { return String(localized: "Текст") }
        return line.count > 60 ? String(line.prefix(57)).trimmingCharacters(in: .whitespaces) + "…" : line
    }
}
