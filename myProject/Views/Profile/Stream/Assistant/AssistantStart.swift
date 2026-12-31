import SwiftUI

/// Вкладка «Помощник», пока свой ИИ не подключён: что он умеет и какой сервис выбрать
struct AssistantStart: View {
    let onChoose: (AssistantService) -> Void

    @State private var showsHelp = false

    var body: some View {
        VStack(spacing: 0) {
            AssistantEmblem().padding(.top, 34)
            Text("Подключите свой ИИ")
                .scaledFont(size: 21, weight: .semibold)
                .foregroundStyle(Color.brandDark)
                .multilineTextAlignment(.center)
                .padding(.top, 18)
                .accessibilityAddTraits(.isHeader)
            Text(String(localized: "Он переведёт отрывок, объяснит фразу и напомнит, кто есть кто в книге. Платите вы своему сервису напрямую.").bindingShortWords)
                .scaledFont(size: 16)
                .lineSpacing(3)
                .foregroundStyle(Color.brandMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.top, 8)
            SettingsGroup {
                ForEach(AssistantService.allCases) { service in
                    SettingsLink(label: SettingsLabel(title: service == .other ? String(localized: "Другой сервис") : service.title, detail: Self.about(service))) {
                        onChoose(service)
                    }
                }
            }
            .padding(.top, 26)
            AssistantTextButton(title: String(localized: "Что такое ключ и где его взять")) { showsHelp = true }
                .padding(.top, 12)
        }
        .frame(maxWidth: .infinity)
        .sheet(isPresented: $showsHelp) { AssistantKeyHelp().appThemedColorScheme() }
    }

    private static func about(_ service: AssistantService) -> String {
        switch service {
        case .claude: String(localized: "модели Opus, Sonnet и Haiku")
        case .deepSeek: String(localized: "модели Flash и Pro, серверы в Китае")
        case .other: String(localized: "ChatGPT, OpenRouter, домашний компьютер")
        }
    }
}

/// Значок помощника в кружке
struct AssistantEmblem: View {
    var size: CGFloat = 72

    var body: some View {
        Image(systemName: "sparkles")
            .scaledFont(size: size * 0.42)
            .foregroundStyle(AppDesign.isSketch ? NewStyle.onYellow : Color.brandOnSoft)
            .frame(width: size, height: size)
            .background(AppDesign.isSketch ? NewStyle.yellow : Color.brandAccent, in: Circle())
            .overlay { if AppDesign.isSketch { Circle().stroke(NewStyle.outline, lineWidth: 1.5) } }
            .accessibilityHidden(true)
    }
}

/// Действие словами, без подложки
struct AssistantTextButton: View {
    let title: String
    var color: Color?
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Text(title)
                .scaledFont(size: 16, weight: .medium)
                .foregroundStyle(color ?? SettingsStyle.accent)
                .multilineTextAlignment(.center)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .settingsButtonPlain()
    }
}

/// Сервис подключён, а спрашивать не о чем: в библиотеке нет книги с текстом
struct AssistantNoBook: View {
    var body: some View {
        VStack(spacing: 0) {
            AssistantEmblem().padding(.top, 34)
            Text("Помощнику нужна книга")
                .scaledFont(size: 21, weight: .semibold)
                .foregroundStyle(Color.brandDark)
                .padding(.top, 18)
                .accessibilityAddTraits(.isHeader)
            Text(String(localized: "Добавьте книгу с текстом в «Библиотеке», и здесь можно будет спросить о ней. Комиксы и сканы из картинок помощник не читает.").bindingShortWords)
                .scaledFont(size: 16)
                .lineSpacing(3)
                .foregroundStyle(Color.brandMuted)
                .padding(.horizontal, 16)
                .padding(.top, 8)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}
