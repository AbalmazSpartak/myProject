import SwiftUI

/// «Что такое ключ и где его взять»
struct AssistantKeyHelp: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: String(localized: "Ключ для помощника")) { EmptyView() }
                .padding(.horizontal, 20)
                .padding(.top, 20)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SettingsGroup {
                        paragraphs([
                            String(localized: "Ключ — длинная строка вроде пароля. По ней сервис узнаёт вас и списывает деньги за вопросы с вашего счёта."),
                            String(localized: "Подписка Claude Pro или ChatGPT Plus ключа не даёт: у ключей отдельный счёт, его пополняют на сайте."),
                            String(localized: "Никому не показывайте ключ. На сайте сервиса можно поставить предел трат, а ключ в любой момент удалить."),
                        ])
                    }
                    service(.claude, steps: [
                        String(localized: "Войдите на platform.claude.com и пополните счёт в разделе Billing."),
                        String(localized: "В разделе API keys нажмите Create key и скопируйте ключ: он показывается один раз."),
                        String(localized: "Вставьте его в Stream."),
                    ])
                    service(.deepSeek, steps: [
                        String(localized: "Войдите на platform.deepseek.com и пополните счёт в разделе Top up."),
                        String(localized: "В разделе API keys создайте ключ и скопируйте его."),
                        String(localized: "Вставьте его в Stream."),
                    ])
                    SettingsGroup(title: String(localized: "Другой сервис")) {
                        paragraphs([
                            String(localized: "Подойдёт сервис, который понимает формат OpenAI: сам OpenAI, OpenRouter и многие другие. Нужны его адрес и ключ."),
                            String(localized: "Модель на своём компьютере, например в Ollama или LM Studio: ключ не нужен, адрес вида 192.168.1.5:11434/v1. Компьютер и iPhone должны быть в одной сети Wi-Fi."),
                            String(localized: "Модель должна уметь пользоваться инструментами (tools), иначе она не сможет заглянуть в книгу."),
                        ])
                    }
                }
                .padding(.horizontal, SettingsStyle.inset)
                .padding(.bottom, 32)
            }
        }
        .background(Color.brandBackground.ignoresSafeArea())
        .presentationDragIndicator(.visible)
    }

    private func paragraphs(_ texts: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(texts, id: \.self) { text in
                Text(text.bindingShortWords).fixedSize(horizontal: false, vertical: true)
            }
        }
        .scaledFont(size: 15)
        .lineSpacing(2)
        .foregroundStyle(Color.brandDark)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(SettingsStyle.inset)
    }

    private func service(_ service: AssistantService, steps: [String]) -> some View {
        SettingsGroup(title: service.title) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(steps.indices, id: \.self) { index in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(index + 1).").foregroundStyle(Color.brandMuted).monospacedDigit()
                        Text(steps[index].bindingShortWords).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .scaledFont(size: 15)
            .lineSpacing(2)
            .foregroundStyle(Color.brandDark)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(SettingsStyle.inset)
            if let page = service.keyPage {
                SettingsLink(label: SettingsLabel(title: String(localized: "Открыть сайт"), isAction: true), isExternal: true) { openURL(page) }
            }
        }
    }
}
