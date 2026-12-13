import SwiftUI
@preconcurrency import Translation

/// «В этом предложении» для выражения или выделенной фразы: Apple Intelligence (iPhone 15 Pro и новее, iOS 26)
/// поясняет по-английски, переводчик iOS переводит пояснение на язык перевода (TranslationTarget: в LexiStream — русский) — с пометкой «перевод iOS»
/// (по-русски модель не отвечает). Вид выражения модели не доверяем — он из базы. Где Apple Intelligence нет — пусто
struct PhraseExplanationView: View {
    let phrase: String
    let sentence: String
    /// Пауза перед вопросом к модели: пока тянут ручки выделения, модель зря не спрашиваем
    var delay: Duration = .zero

    @State private var english: String?
    @State private var russian: String?
    @State private var isLoading = false
    @State private var config: TranslationSession.Configuration?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if english != nil || isLoading {
                Label("В этом предложении · Apple Intelligence", systemImage: "apple.intelligence")
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundColor(Color.brandMuted)
            }
            if let english {
                Text(english)
                    .scaledFont(size: 16, design: .serif)
                    .italic()
                    .foregroundColor(.brandDark)
                    .textSelection(.enabled)
                if let russian {
                    Text(russian)
                        .scaledFont(size: 16, design: .serif)
                        .foregroundColor(.brandDark)
                        .textSelection(.enabled)
                    Text("перевод iOS")
                        .scaledFont(size: 11)
                        .foregroundColor(Color.brandMuted)
                }
            } else if isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Смотрю значение…")
                        .scaledFont(size: 14)
                        .foregroundColor(Color.brandMuted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: phrase + "|" + sentence) { await explain() }
        .translationTask(config) { session in
            guard let english, russian == nil,
                  let text = try? await session.translate(english).targetText else { return }
            russian = WordTranslator.cleaned(text)
        }
    }

    private func explain() async {
        english = nil
        russian = nil
        guard ContextMeaning.isAvailable else { return }
        if delay > .zero {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
        }
        isLoading = true
        defer { isLoading = false }
        guard let meaning = try? await ContextMeaning.meaning(ofPhrase: phrase, in: sentence), !Task.isCancelled else { return }
        english = meaning
        // В симуляторе переводчика iOS нет: его системное окно закрыло бы экран
        #if !targetEnvironment(simulator)
        // Язык телефона английский (Stream) — пояснение уже на нём, переводить нечего
        guard TranslationTarget.canTranslateEnglish else { return }
        if config == nil {
            config = TranslationSession.Configuration(source: Locale.Language(identifier: "en"),
                                                      target: TranslationTarget.language)
        } else {
            config?.invalidate()
        }
        #endif
    }
}
