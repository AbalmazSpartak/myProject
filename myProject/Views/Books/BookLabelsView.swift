import SwiftUI
import SwiftData

/// «Группа и теги» книги: группа — одна или никакой (как своя полка), тегов — сколько угодно.
/// Списки — из всех книг; снятый тег не пропадает из окна, пока оно открыто, — его можно поставить обратно
struct BookLabelsView: View {
    @Bindable var book: Book
    @Query private var books: [Book]
    @Environment(\.dismiss) private var dismiss
    /// Что было у всех книг, когда окно открылось, и что добавили в нём
    @State private var knownGroups: [String] = []
    @State private var knownTags: [String] = []
    @State private var isAddingGroup = false
    @State private var newGroup = ""
    @State private var newTag = ""

    private var groups: [String] { BookLabels.all(knownGroups + [book.groupName]) }
    private var tags: [String] { BookLabels.all(knownTags + book.tags) }

    var body: some View {
        NavigationStack {
            List {
                groupSection
                tagSection
            }
            .navigationTitle("Группа и теги")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        addTag()
                        dismiss()
                    }
                }
            }
            .alert("Новая группа", isPresented: $isAddingGroup) {
                TextField("Название", text: $newGroup)
                Button("Отмена", role: .cancel) {}
                Button("Добавить") { addGroup() }
            } message: {
                Text("Например, «Учёба», «Отпуск» или «Любимое»")
            }
            .onAppear {
                knownGroups = books.map(\.groupName)
                knownTags = books.flatMap(\.tags)
            }
        }
    }

    // MARK: - Группа

    private var groupSection: some View {
        Section {
            choiceRow(String(localized: "Без группы"), isOn: BookLabels.clean(book.groupName).isEmpty) { book.groupName = "" }
            ForEach(groups, id: \.self) { name in
                choiceRow(name, isOn: BookLabels.same(book.groupName, name)) { book.groupName = name }
            }
            Button {
                newGroup = ""
                isAddingGroup = true
            } label: {
                Label("Новая группа…", systemImage: "plus")
                    .foregroundStyle(Color.brandTint)
            }
            .buttonStyle(.borderless)
        } header: {
            Text("Группа")
        } footer: {
            Text("У книги одна группа — как своя полка. Группа без книг пропадает сама.")
        }
    }

    private func choiceRow(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .foregroundStyle(Color.brandDark)
                Spacer()
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.brandTint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func addGroup() {
        let name = BookLabels.clean(newGroup)
        guard !name.isEmpty else { return }
        let spelled = BookLabels.spelling(name, among: groups)
        knownGroups.append(spelled)
        book.groupName = spelled
    }

    // MARK: - Теги

    private var tagSection: some View {
        Section {
            if !tags.isEmpty {
                FlowLayout(spacing: 8, centered: false) {
                    ForEach(tags, id: \.self) { tagChip($0) }
                }
                .padding(.vertical, 6)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            }
            HStack {
                TextField("Новый тег", text: $newTag)
                    .submitLabel(.done)
                    .onSubmit(addTag)
                if !BookLabels.clean(newTag).isEmpty {
                    Button("Добавить", action: addTag)
                        .buttonStyle(.borderless)
                        .foregroundStyle(Color.brandTint)
                }
            }
        } header: {
            Text("Теги")
        } footer: {
            Text("Нажмите на тег, чтобы поставить или снять. В «Все книги» книги можно разложить по тегам: кнопка справа → «Теги».")
        }
    }

    private func tagChip(_ tag: String) -> some View {
        let isOn = book.tags.contains { BookLabels.same($0, tag) }
        return Button { book.tags = BookLabels.toggling(tag, in: book.tags) } label: {
            HStack(spacing: 4) {
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                }
                Text(tag)
                    .lineLimit(1)
            }
            .font(.subheadline.weight(isOn ? .semibold : .regular))
            .foregroundStyle(isOn ? Color.white : Color.brandDark)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(isOn ? Color.brandTint : Color.brandFill))
            .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func addTag() {
        let name = BookLabels.clean(newTag)
        guard !name.isEmpty else { return }
        let spelled = BookLabels.spelling(name, among: tags)
        knownTags.append(spelled)
        book.tags = BookLabels.adding(spelled, to: book.tags)
        newTag = ""
    }
}
