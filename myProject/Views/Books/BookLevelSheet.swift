import SwiftUI

/// Пояснение к значку «Уровень B1» на странице книги: что значит уровень, «Для вас» (по своему уровню и словарю),
/// сколько новых слов на страницу встретит читатель каждого уровня, чем сложна грамматика и как считали
struct BookLevelSheet: View {
    @Environment(\.dismiss) private var dismiss
    let difficulty: BookDifficulty
    let dictionary: BookWordStatusSnapshot
    @AppStorage(BookPersonalFit.levelKey) private var readerLevel = ""

    var body: some View {
        VStack(spacing: 0) {
            LXNavBar(title: String(localized: "Уровень книги")) {
                LXTextButton(title: String(localized: "Закрыть"), isMuted: true) { dismiss() }
            } trailing: {
                EmptyView()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    sectionLabel(String(localized: "Для вас"))
                    BookPersonalSection(difficulty: difficulty, dictionary: dictionary)
                    sectionLabel(String(localized: "Новых слов на страницу по уровням"))
                    LXGroup {
                        ForEach(BookDifficulty.Level.allCases, id: \.self) { reader in
                            readerRow(reader)
                        }
                    }
                    note(String(localized: "Удобно, когда новых слов на странице не больше 20: их можно нажать — перевод появится сразу. Одно слово, которое повторяется, считается один раз."))
                    if !difficulty.grammarReasons.isEmpty {
                        sectionLabel(String(localized: "Грамматика"))
                        LXCard {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(difficulty.grammarReasons, id: \.self) { reason in
                                    Text("• " + reason.prefix(1).uppercased() + reason.dropFirst())
                                        .scaledFont(size: 15)
                                        .foregroundStyle(Color.brandDark)
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    sectionLabel(String(localized: "Как считали"))
                    note(String(localized: "Слова книги сравниваются с базой приложения: у каждого слова есть уровень от A1 до C1. Имена героев и мест не считаются. Всё считается на телефоне, без интернета."))
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 24)
            }
        }
        .background(Color.brandBackground.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    // MARK: - Части

    private var header: some View {
        LXCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(difficulty.label)
                    .scaledFont(size: 44, weight: .semibold, design: .serif)
                    .foregroundStyle(Color.brandDark)
                Text(meaning)
                    .scaledFont(size: 16)
                    .foregroundStyle(Color.brandDark)
                    .fixedSize(horizontal: false, vertical: true)
                if difficulty.harderGrammar {
                    Text("«+» — грамматика сложнее обычной для этого уровня.")
                        .scaledFont(size: 14)
                        .foregroundStyle(Color.brandMuted)
                }
                if let reason = difficulty.approximateReason {
                    Text("Оценка примерная: \(reason).")
                        .scaledFont(size: 14)
                        .foregroundStyle(Color.brandMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 8)
    }

    private func readerRow(_ reader: BookDifficulty.Level) -> some View {
        let perPage = difficulty.newWordsPerPage(for: reader)
        let fits = reader == difficulty.level
        return HStack(spacing: 12) {
            Text("Уровень \(reader.name)")
                .scaledFont(size: 16, weight: fits ? .semibold : .regular)
                .foregroundStyle(Color.brandDark)
            if fits { pill(String(localized: "подходит")) }
            if reader.name == readerLevel { pill(String(localized: "вы")) }
            Spacer(minLength: 8)
            Text(perPage < 1 ? "почти нет" : "≈ \(perPage)")
                .scaledFont(size: 16, weight: fits ? .semibold : .regular)
                .foregroundStyle(fits ? Color.brandDark : Color.brandMuted)
                .monospacedDigit()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }

    private func pill(_ text: String) -> some View {
        Text(text)
            .scaledFont(size: 12, weight: .semibold)
            .foregroundStyle(Color.brandOnSoft)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.brandAccent))
    }

    private func sectionLabel(_ text: String) -> some View {
        LXSectionLabel(text: text)
            .padding(.horizontal, 4)
            .padding(.top, 20)
            .padding(.bottom, 8)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .scaledFont(size: 13)
            .foregroundStyle(Color.brandMuted)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .padding(.top, 10)
    }

    /// Что значит уровень — простыми словами
    private var meaning: String {
        switch difficulty.level {
        case .a1: String(localized: "Очень простые слова — можно читать с самого начала.")
        case .a2: String(localized: "Простой текст: в основном частые, знакомые слова.")
        case .b1: String(localized: "Средний уровень: обычная живая речь, новые слова встречаются иногда.")
        case .b2: String(localized: "Выше среднего: богатый язык, новые слова встречаются часто.")
        case .c1: String(localized: "Продвинутый: много редких и книжных слов.")
        case nil: String(localized: "Сложнее нашей базы слов: много редких, старинных или диалектных слов. Трудные слова можно нажимать — перевод появится сразу.")
        }
    }
}
