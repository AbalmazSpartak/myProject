import SwiftUI

// Разделы справки. Новый раздел — новый case, его экран в destination и HelpButton(topic:) в шапке раздела
enum HelpTopic: String, CaseIterable, Identifiable {
    case profile
    case flashcards
    case quiz
    case cloze
    case inputCards
    case dictionary
    case tetris
    case race
    case community
    case books
    case polyglot
    case schulte
    case speak
    case neuralVoice

    var id: String { rawValue }

    var title: String {
        switch self {
        case .profile: return "Мой профиль"
        case .flashcards: return "Карточки для запоминания"
        case .quiz: return "Викторина"
        case .cloze: return "Слово в контексте"
        case .inputCards: return "Карточки ввода"
        case .dictionary: return "Словарь"
        case .tetris: return "Тетрис слов"
        case .race: return "Гонка слов"
        case .community: return "Сообщество"
        case .books: return "Книги"
        case .polyglot: return "Step by Step"
        case .schulte: return "Таблицы Шульте"
        case .speak: return "Произнеси"
        case .neuralVoice: return "Нейросетевой голос"
        }
    }

    var icon: String {
        switch self {
        case .profile: return "person.fill"
        case .flashcards: return "brain.head.profile"
        case .quiz: return "checkmark.seal.fill"
        case .cloze: return "text.insert"
        case .inputCards: return "keyboard.fill"
        case .dictionary: return "book.fill"
        case .tetris: return "gamecontroller.fill"
        case .race: return "car.fill"
        case .community: return "person.3.fill"
        case .books: return "books.vertical.fill"
        case .polyglot: return "character.bubble.fill"
        case .schulte: return "square.grid.3x3.fill"
        case .speak: return "mic.fill"
        case .neuralVoice: return "waveform"
        }
    }

    var color: Color {
        switch self {
        case .profile: return Color.brandTint
        case .flashcards: return Color.brandTint
        case .quiz: return .purple
        case .cloze: return .pink
        case .inputCards: return Color.brandTint
        case .dictionary: return Color.brandTint
        case .tetris: return Color.brandTint
        case .race: return .green
        case .community: return Color.brandTint
        case .books: return Color.brandTint
        case .polyglot: return .red
        case .schulte: return Color.brandTint
        case .speak: return Color.brandTint
        case .neuralVoice: return .mint
        }
    }

    @ViewBuilder
    var destination: some View {
        switch self {
        case .profile: ProfileHelpView()
        case .flashcards: FlashcardsHelpView()
        case .quiz: QuizHelpView()
        case .cloze: ClozeHelpView()
        case .inputCards: InputCardsHelpView()
        case .dictionary: DictionaryHelpView()
        case .tetris: TetrisHelpView()
        case .race: RaceHelpView()
        case .community: CommunityHelpView()
        case .books: BooksHelpView()
        case .polyglot: PolyglotHelpView()
        case .schulte: SchulteHelpView()
        case .speak: SpeakHelpView()
        case .neuralVoice: if AppScope.isReaderApp { VoiceHelpView() } else { NeuralVoiceHelpView() }
        }
    }
}

/// Кнопка «?» в шапке раздела — открывает справку этого раздела
struct HelpButton: View {
    let topic: HelpTopic
    /// Цвет значка; nil — свой у каждой темы
    var color: Color?
    /// Например, поставить игру на паузу, пока открыта справка
    var onOpen: (() -> Void)? = nil
    /// «?» в кружке — как в шапке Библиотеки (вариант B)
    var isCircled = false
    @State private var isShowing = false

    var body: some View {
        Button {
            onOpen?()
            isShowing = true
        } label: {
            if isCircled {
                HeaderCircleLabel {
                    Text("?").scaledFont(size: 19, weight: .semibold, design: .rounded)
                }
            } else {
                Image(systemName: "questionmark.circle")
                    .scaledFont(size: 20, weight: .semibold)
                    .foregroundColor(color ?? topic.color)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Справка")
        .sheet(isPresented: $isShowing) {
            NavigationStack {
                topic.destination
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Готово") { isShowing = false }
                                .fontWeight(.bold)
                        }
                    }
            }
        }
    }
}

struct HelpView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // Открывается переходом из меню: навигация общая, своя не нужна
        ScrollView {
            VStack(spacing: 14) {
                ForEach(HelpTopic.allCases) { topic in
                    NavigationLink {
                        topic.destination
                    } label: {
                        HelpTopicRow(topic: topic)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
        }
        .background(Color.brandBackground.ignoresSafeArea())
        .navigationTitle("Справка")
        .navigationBarTitleDisplayMode(.inline)
        // Меню прячет полосу навигации, а справке нужны заголовок и своя кнопка «Меню»
        .toolbar(.visible, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: { dismiss() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text("Обзор")
                    }
                    .scaledFont(size: 17, weight: .semibold)
                }
            }
        }
    }
}

private struct HelpTopicRow: View {
    let topic: HelpTopic

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(topic.color.opacity(0.12))
                    .frame(width: 40, height: 40)
                Image(systemName: topic.icon)
                    .foregroundColor(topic.color)
                    .scaledFont(size: 18)
            }

            Text(topic.title)
                .scaledFont(size: 17, weight: .bold, design: .rounded)
                .foregroundColor(.brandDark)

            Spacer()

            Image(systemName: "chevron.right")
                .scaledFont(size: 14, weight: .semibold)
                .foregroundColor(Color.brandMuted)
        }
        .padding(16)
        .background(Color.cardBackground)
        .cornerRadius(20)
        .shadow(color: Color.black.opacity(0.04), radius: 8, x: 0, y: 4)
    }
}
