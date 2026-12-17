import SwiftUI

/// «Порядок книг» для «Все книги»: группы и признаки сортировки. Признаки перетаскиваются за ≡ (что выше — то главнее),
/// стрелка меняет направление. Окно, а не меню: в системном меню строки не перетащить
struct LibraryOrderView: View {
    @Binding var order: LibraryOrder
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(LibraryOrder.Grouping.allCases) { grouping in
                        Button { order.grouping = grouping } label: {
                            HStack {
                                Text(grouping.title)
                                    .foregroundStyle(Color.brandDark)
                                Spacer()
                                if order.grouping == grouping {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Color.brandTint)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityAddTraits(order.grouping == grouping ? .isSelected : [])
                    }
                } header: {
                    Text("Группировать по")
                }

                Section {
                    ForEach(order.rules) { rule in
                        ruleRow(rule)
                    }
                    .onMove { order.rules.move(fromOffsets: $0, toOffset: $1) }
                } header: {
                    Text("Сортировать по")
                } footer: {
                    Text("Перетащите строку за ≡: что выше — то главнее, нижние решают, когда у верхних одинаково. Стрелка меняет направление.")
                }

                if order != .standard {
                    Section {
                        Button("Как было вначале") { order = .standard }
                            .buttonStyle(.borderless)
                    }
                }
            }
            // Ручки ≡ видны сразу, без кнопки «Изменить»
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Порядок книг")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }

    private func ruleRow(_ rule: LibraryOrder.Rule) -> some View {
        let isMain = rule.key == order.main.key
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.key.title)
                    .fontWeight(isMain ? .semibold : .regular)
                    .foregroundStyle(Color.brandDark)
                Text(rule.key.direction(ascending: rule.ascending))
                    .font(.footnote)
                    .foregroundStyle(Color.brandMuted)
            }
            Spacer()
            Button { order.toggle(rule.key) } label: {
                Image(systemName: rule.ascending ? "arrow.up" : "arrow.down")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.brandTint)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Направление: \(rule.key.direction(ascending: rule.ascending))")
        }
    }
}
