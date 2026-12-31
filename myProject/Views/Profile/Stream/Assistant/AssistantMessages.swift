import SwiftUI

// Из чего состоит разговор: вопрос читателя, ответ с местами книги, карточка заметки, ход работы, ошибка

/// Вопрос читателя — справа, на цветной подложке
struct AssistantQuestion: View {
    let text: String

    var body: some View {
        Text(text)
            .scaledFont(size: 16)
            .lineSpacing(2)
            .foregroundStyle(AppDesign.isSketch ? NewStyle.onYellow : Color.brandOnSoft)
            .padding(.horizontal, 15)
            .padding(.vertical, 10)
            .background(AppDesign.isSketch ? NewStyle.yellow : Color.brandAccent, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .sketchFrame(AppDesign.isSketch, radius: 20, shadow: NewStyle.yellowShadow, offset: 2)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .lxContextMenu { AssistantCopyButton(text: text) }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 60)
    }
}

/// Ответ помощника: абзацы и списки во всю ширину, без подложки
struct AssistantAnswerText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let lines = text.split(separator: "\n").map(String.init)
            ForEach(lines.indices, id: \.self) { AssistantParagraph(text: lines[$0]) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .lxContextMenu { AssistantCopyButton(text: text.replacingOccurrences(of: "**", with: "")) }
    }
}

/// Один абзац ответа. Отдельный экранный кусок: пока ответ пишется, меняется только последний
struct AssistantParagraph: View {
    let text: String

    var body: some View {
        if let item = Self.listItem(text) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text("•").foregroundStyle(Color.brandMuted).accessibilityHidden(true)
                line(item)
            }
        } else {
            line(text)
        }
    }

    private func line(_ text: String) -> some View {
        Text(Self.styled(text))
            .lineSpacing(4)
            .scaledFont(size: 16)
            .foregroundStyle(Color.brandDark)
            .fixedSize(horizontal: false, vertical: true)
    }

    private static func listItem(_ text: String) -> String? {
        let line = text.drop { $0 == " " }
        for mark in ["- ", "• ", "* "] where line.hasPrefix(mark) { return String(line.dropFirst(mark.count)) }
        return nil
    }

    /// **Жирный** и *курсив*; заголовки, которых просили не писать, — тоже жирным
    private static func styled(_ text: String) -> AttributedString {
        var text = text
        let level = text.prefix { $0 == "#" }.count
        if (1...6).contains(level), text.dropFirst(level).hasPrefix(" ") {
            text = "**" + text.dropFirst(level + 1).replacingOccurrences(of: "**", with: "") + "**"
        }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        guard var styled = try? AttributedString(markdown: text, options: options) else { return AttributedString(text) }
        // Адрес из ответа ИИ нажать нельзя: он мог прийти из текста книги
        for run in styled.runs where run.link != nil { styled[run.range].link = nil }
        return styled
    }
}

private struct AssistantCopyButton: View {
    let text: String

    var body: some View {
        Button {
            UIPasteboard.general.string = text
            Haptics.tap()
        } label: { Label("Скопировать", systemImage: "doc.on.doc") }
    }
}

/// Места книги под ответом: нажали — книга открывается там, место чтения не сдвигается
struct AssistantPlaces: View {
    let places: [AssistantTalk.Place]
    let onOpen: (AssistantTalk.Place) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        FlowLayout(spacing: 8, centered: false) {
            ForEach(places, id: \.self) { place in
                Button {
                    Haptics.tap()
                    onOpen(place)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "book").scaledFont(size: 12)
                        Text(place.title).scaledFont(size: 14, weight: .medium).lineLimit(1)
                        Image(systemName: "chevron.right").scaledFont(size: 10, weight: .semibold)
                    }
                    .foregroundStyle(SettingsStyle.accent)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 34)
                    .background(Color.cardBackground, in: Capsule())
                    .overlay { if !AppDesign.isSketch, colorScheme == .light { Capsule().strokeBorder(Color.brandBorder, lineWidth: 1) } }
                    .sketchFrame(AppDesign.isSketch, radius: 17, shadow: .clear, offset: 0)
                    // Пальцу нужно больше, чем видно
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .settingsButtonPlain()
                .accessibilityLabel(String(localized: "Открыть в книге: \(place.title)"))
                .accessibilityAddTraits(.isButton)
            }
        }
        .padding(.vertical, -3)
    }
}

/// «Добавить заметку?» — в книгу ничего не попадёт, пока читатель не согласится
struct AssistantProposalCard: View {
    let proposal: AssistantProposal
    let onAdd: () -> Void
    let onDecline: () -> Void

    private var isNote: Bool { proposal.kind == .note }

    var body: some View {
        switch proposal.state {
        case .waiting: card
        case .added: result(isNote ? String(localized: "Заметка добавлена") : String(localized: "Закладка поставлена"), icon: "checkmark.circle.fill")
        case .declined: result(isNote ? String(localized: "Заметка не добавлена") : String(localized: "Закладка не поставлена"), icon: "xmark.circle")
        }
    }

    private func result(_ text: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(proposal.state == .added ? SettingsStyle.accent : Color.brandMuted)
            Text(text).foregroundStyle(Color.brandMuted)
        }
        .scaledFont(size: 15)
        .accessibilityElement(children: .combine)
    }

    private var card: some View {
        BookPanel(radius: SettingsStyle.radius) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: isNote ? "square.and.pencil" : "bookmark").foregroundStyle(SettingsStyle.accent).accessibilityHidden(true)
                    Text(isNote ? String(localized: "Добавить заметку?") : String(localized: "Поставить закладку?")).foregroundStyle(Color.brandDark)
                }
                .scaledFont(size: 16, weight: .semibold)
                if !isNote, let place = proposal.place {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(place).scaledFont(size: 16).foregroundStyle(Color.brandDark)
                        if !proposal.text.isEmpty { Text(proposal.text).scaledFont(size: 14).foregroundStyle(Color.brandMuted) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else if !proposal.quote.isEmpty || !proposal.text.isEmpty {
                    HStack(spacing: 10) {
                        if isNote { Capsule().fill(NewStyle.yellow).frame(width: 3) }
                        VStack(alignment: .leading, spacing: 4) {
                            if !proposal.quote.isEmpty {
                                Text(proposal.quote).scaledFont(size: 17, design: .serif).foregroundStyle(Color.brandDark).lineLimit(5)
                            }
                            if !proposal.text.isEmpty {
                                Text(proposal.text).scaledFont(size: 14).foregroundStyle(Color.brandMuted)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                AssistantAnswerButtons(yes: String(localized: "Добавить"), no: String(localized: "Не надо"), onYes: onAdd, onNo: onDecline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(SettingsStyle.inset)
        }
        .accessibilityElement(children: .contain)
    }
}

/// «До какого места рассказывать?» — книгу открывали дальше, чем читают сейчас, и лишнее можно выдать
struct AssistantPlaceCard: View {
    let near: String
    let far: String
    /// true — прочитано до дальнего места
    let onDecide: (Bool) -> Void

    var body: some View {
        BookPanel(radius: SettingsStyle.radius) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("До какого места рассказывать?").scaledFont(size: 16, weight: .semibold).foregroundStyle(Color.brandDark)
                    Text(String(localized: "Вы остановились здесь: \(near). Но книгу открывали и дальше: \(far). Чтобы не выдать лишнего, помощник спрашивает.").bindingShortWords)
                        .scaledFont(size: 15)
                        .foregroundStyle(Color.brandMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                AssistantAnswerButtons(yes: String(localized: "Где остановился"), no: String(localized: "Прочитано дальше"),
                                       onYes: { onDecide(false) }, onNo: { onDecide(true) })
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(SettingsStyle.inset)
        }
        .accessibilityElement(children: .contain)
    }
}

/// «Это обойдётся примерно в 15 центов»
struct AssistantCostCard: View {
    let cost: Double
    let onDecide: (Bool) -> Void

    var body: some View {
        BookPanel(radius: SettingsStyle.radius) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Продолжить?").scaledFont(size: 16, weight: .semibold).foregroundStyle(Color.brandDark)
                    Text(String(localized: "Для ответа нужно много текста. Это обойдётся примерно в \(Self.price(cost)).").bindingShortWords)
                        .scaledFont(size: 15)
                        .foregroundStyle(Color.brandMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                AssistantAnswerButtons(yes: String(localized: "Продолжить"), no: String(localized: "Не надо"), onYes: { onDecide(true) }, onNo: { onDecide(false) })
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(SettingsStyle.inset)
        }
        .accessibilityElement(children: .contain)
    }

    private static func price(_ cost: Double) -> String {
        cost.formatted(.currency(code: "USD").presentation(.narrow))
    }
}

/// Две кнопки рядом; крупному тексту не хватило места — одна под другой
struct AssistantAnswerButtons: View {
    let yes: String
    let no: String
    let onYes: () -> Void
    let onNo: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { buttons }
            VStack(spacing: 10) { buttons }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        button(yes, isMain: true, action: onYes)
        button(no, isMain: false, action: onNo)
    }

    private func button(_ title: String, isMain: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Text(title)
                .scaledFont(size: 16, weight: isMain ? .semibold : .medium)
                .foregroundStyle(isMain ? (AppDesign.isSketch ? NewStyle.onYellow : Color.brandOnButton) : Color.brandDark)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(isMain ? (AppDesign.isSketch ? NewStyle.yellow : Color.brandButton) : Color.brandFill, in: Capsule())
                .sketchFrame(AppDesign.isSketch, radius: 22, shadow: isMain ? NewStyle.yellowShadow : .clear, offset: 2)
                .contentShape(Capsule())
        }
        .settingsButtonPlain()
    }
}

/// Что помощник делает сейчас
struct AssistantProgress: View {
    let status: AssistantTalk.Status

    var body: some View {
        HStack(spacing: 9) {
            ProgressView().controlSize(.small)
            Text(text).scaledFont(size: 15).foregroundStyle(Color.brandMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var text: String {
        guard case .using(let tool) = status else { return String(localized: "Думает…") }
        return switch tool {
        case "search_book": String(localized: "Ищет в книге…")
        case "read_passage": String(localized: "Читает книгу…")
        case "find_names": String(localized: "Вспоминает героев…")
        case "table_of_contents": String(localized: "Смотрит содержание…")
        case "list_marks": String(localized: "Смотрит ваши пометки…")
        case "add_note": String(localized: "Готовит заметку…")
        case "add_bookmark": String(localized: "Готовит закладку…")
        default: String(localized: "Думает…")
        }
    }
}

/// Ответа нет: почему и что сделать
struct AssistantFailure: View {
    /// nil — остановили сами или приложение закрылось
    let error: AssistantError?
    let onRetry: () -> Void
    let onSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if error != nil { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).accessibilityHidden(true) }
                Text((error?.text ?? String(localized: "Ответа нет: вопрос остановлен.")).bindingShortWords)
                    .foregroundStyle(Color.brandMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .scaledFont(size: 15)
            HStack(spacing: 10) {
                BookPillButton(title: String(localized: "Повторить"), systemImage: "arrow.clockwise", action: onRetry)
                if needsSettings { BookPillButton(title: String(localized: "Настройки"), action: onSettings) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var needsSettings: Bool {
        switch error {
        case .badKey, .noMoney, .forbidden, .unknownModel: true
        default: false
        }
    }
}
