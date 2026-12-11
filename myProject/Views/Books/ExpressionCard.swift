import SwiftUI
import SwiftData

/// Выражение из базы, найденное вокруг слова в книге: «gave» в «he gave it up» → give up
struct BookExpression {
    /// Как в базе: give up
    let text: String
    /// Как в книге, вместе со словами в разрыве: gave it up
    let surface: String
    /// Вид из базы: фразовый глагол, устойчивое выражение
    let kind: String
    /// Где выражение в предложении
    let range: Range<String.Index>
    /// Строки базы — перевод и «В словарь»; подходящая по части речи — первой
    let words: [Word]

    /// До трёх значений через точку с запятой, без повторов
    var russian: String {
        var seen = Set<String>()
        return words.map(\.russian).filter { seen.insert($0.lowercased()).inserted }.prefix(3).joined(separator: "; ")
    }

    /// Найденное в предложении выражение со строками базы; в базе его нет — nil
    static func make(_ found: (phrase: PhrasePattern, range: Range<String.Index>), in sentence: String,
                     context: ModelContext) -> BookExpression? {
        let words = context.words(spelled: [found.phrase.text])
        guard !words.isEmpty else { return nil }
        let fitting = words.filter { $0.partOfSpeech == found.phrase.partOfSpeech }
        return BookExpression(text: fitting.first?.english ?? found.phrase.text, surface: String(sentence[found.range]),
                              kind: BookPhrases.kind(of: found.phrase.partOfSpeech), range: found.range,
                              words: fitting + words.filter { $0.partOfSpeech != found.phrase.partOfSpeech })
    }

    /// Предложение с выделенным выражением — пример для карточки
    func example(in sentence: String) -> String {
        (String(sentence[..<range.lowerBound]) + "<b>" + String(sentence[range]) + "</b>" + String(sentence[range.upperBound...]))
            .trimmingCharacters(in: .whitespaces)
    }
}

/// Окно слова: выражение, в которое входит нажатое слово, — первым, само слово под ним.
/// Перевод и вид — из базы; на iPhone с Apple Intelligence — ещё пояснение в этом предложении
struct ExpressionCard: View {
    let expression: BookExpression
    let sentence: String
    let isAdded: Bool
    let onAdd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Выражение · \(expression.kind)")
                if let level = expression.words.first?.cefrLevel {
                    Text(level).bold().foregroundColor(Color.brandTint)
                }
            }
            .scaledFont(size: 12, weight: .semibold)
            .foregroundColor(Color.brandMuted)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(expression.text)
                    .scaledFont(size: 24, weight: .semibold, design: .serif)
                    .foregroundColor(.brandDark)
                Button {
                    TextToSpeechManager.shared.speak(expression.surface)
                } label: {
                    Image(systemName: "speaker.wave.2")
                        .scaledFont(size: 16)
                }
                .tint(Color.brandTint)
                .accessibilityLabel("Озвучить выражение")
            }
            if expression.surface.caseInsensitiveCompare(expression.text) != .orderedSame {
                Text("В книге: «\(expression.surface)»")
                    .scaledFont(size: 13)
                    .foregroundColor(Color.brandMuted)
            }
            Text(expression.russian)
                .scaledFont(size: 20, design: .serif)
                .foregroundColor(.brandDark)
            if ContextMeaning.isAvailable {
                PhraseExplanationView(phrase: expression.surface, sentence: sentence)
                    .padding(.top, 4)
            }
            Button(action: onAdd) {
                Label(isAdded ? "Выражение в словаре книги" : "Выражение — в словарь книги",
                      systemImage: isAdded ? "checkmark.circle" : "plus.circle")
                    .scaledFont(size: 15, weight: .semibold)
            }
            .tint(Color.brandTint)
            .disabled(isAdded)
            .padding(.top, 2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lxPlate(radius: 18)
    }
}
