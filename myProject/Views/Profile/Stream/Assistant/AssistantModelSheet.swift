import SwiftUI

/// Выбор модели у «Другого» сервиса: список прислал сам сервис, у OpenRouter в нём сотни имён — поэтому с поиском
struct AssistantModelSheet: View {
    let models: [String]
    let selected: String?
    let onChoose: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var isSearching: Bool

    private var shown: [String] {
        let words = query.lowercased().split(separator: " ")
        return models.filter { name in words.allSatisfy { name.lowercased().contains($0) } }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: String(localized: "Модель")) { EmptyView() }
                .padding(.horizontal, 20)
                .padding(.top, 20)
            if models.count > 8 {
                AssistantField(systemImage: "magnifyingglass") {
                    TextField("Поиск", text: $query)
                        .focused($isSearching)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
                .padding(.horizontal, SettingsStyle.inset)
                .padding(.top, 10)
            }
            ScrollView {
                BookPanel(radius: SettingsStyle.radius) {
                    LazyVStack(spacing: 0) {
                        ForEach(shown, id: \.self) { name in
                            if name != shown.first { LXDivider().padding(.leading, SettingsStyle.inset).padding(.trailing, 14) }
                            AssistantChoiceRow(title: name, isOn: name == selected) {
                                onChoose(name)
                                dismiss()
                            }
                        }
                        if shown.isEmpty {
                            SettingsRow(label: SettingsLabel(title: String(localized: "Ничего не нашлось"))) {}
                        }
                    }
                }
                .padding(.horizontal, SettingsStyle.inset)
                .padding(.vertical, 14)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .background(Color.brandBackground.ignoresSafeArea())
        .presentationDragIndicator(.visible)
    }
}

/// Строка с галочкой у выбранного
struct AssistantChoiceRow: View {
    let title: String
    var detail: String?
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            SettingsRow(label: SettingsLabel(title: title, detail: detail)) {
                if isOn {
                    Image(systemName: "checkmark")
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(SettingsStyle.accent)
                        .accessibilityHidden(true)
                }
            }
        }
        .settingsButton()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}

/// Поле ввода капсулой
struct AssistantField<Content: View>: View {
    var systemImage: String?
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 10) {
            if let systemImage { Image(systemName: systemImage).scaledFont(size: 16).foregroundStyle(Color.brandMuted).accessibilityHidden(true) }
            content.scaledFont(size: 16).foregroundStyle(Color.brandDark)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 46)
        .background(Color.brandFill, in: Capsule())
        .sketchFrame(AppDesign.isSketch, radius: 23, shadow: .clear, offset: 0)
    }
}
