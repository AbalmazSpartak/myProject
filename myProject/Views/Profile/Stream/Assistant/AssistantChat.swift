import SwiftUI

/// Разговор с помощником о книге: сверху книга, внизу — подсказки и поле вопроса
struct AssistantChat: View {
    let book: Book
    /// Книги, о которых можно спросить: недавние первыми
    let books: [Book]
    /// Открыта клавиатура: шапке профиля не место
    @Binding var isTyping: Bool
    let onChoose: (Book) -> Void
    let onOpen: (AssistantTalk.Place) -> Void
    let onSettings: () -> Void

    @State private var talk: AssistantTalk
    @State private var known = ""
    @State private var canTranslate = false
    @State private var asksReset = false
    @FocusState private var isFocused: Bool
    @AppStorage(AssistantSettings.spoilersKey) private var allowsSpoilers = false

    /// За чем едет экран: за ответом, пока вопрос не поднимется к верху, или за концом разговора — когда выезжает клавиатура.
    /// Тронули пальцем — больше не едет
    private enum Follow { case nothing, answer, end }
    @State private var follow = Follow.nothing
    @State private var scroll = ScrollPosition()
    @State private var frame = Frame()
    @State private var turnHeight: CGFloat = 0

    private struct Frame: Equatable {
        var content: CGFloat = 0
        /// Видимая часть: без поля вопроса и клавиатуры
        var visible: CGFloat = 0
    }

    init(book: Book, books: [Book], isTyping: Binding<Bool>, onChoose: @escaping (Book) -> Void,
         onOpen: @escaping (AssistantTalk.Place) -> Void, onSettings: @escaping () -> Void) {
        self.book = book
        self.books = books
        _isTyping = isTyping
        self.onChoose = onChoose
        self.onOpen = onOpen
        self.onSettings = onSettings
        _talk = State(initialValue: AssistantCenter.shared.talk(about: book.id))
    }

    var body: some View {
        VStack(spacing: 0) {
            bookLine
            conversation
        }
        .task(id: Known(position: book.position, furthest: book.furthest, isAll: allowsSpoilers, answer: talk.knownAnswer(upTo: book.furthest))) { await findKnown() }
        .onChange(of: isFocused) { _, isOn in
            if isOn { follow = .end }
            withAnimation(.easeOut(duration: 0.2)) { isTyping = isOn }
        }
        .onDisappear { isTyping = false }
        .lxAlert(String(localized: "Начать новый разговор?"), isPresented: $asksReset) {
            Button("Отмена", role: .cancel) {}
            Button("Начать новый", role: .destructive) { talk.reset() }
        } message: {
            Text("Прошлый разговор об этой книге удалится.")
        }
    }

    // MARK: - Книга

    private struct Known: Equatable {
        let position: Int
        let furthest: Int
        let isAll: Bool
        let answer: Bool?
    }

    private var bookLine: some View {
        HStack(spacing: 4) {
            LXMenu {
                ForEach(books) { item in
                    Button { onChoose(item) } label: {
                        if item.id == book.id { Label(item.title, systemImage: "checkmark") } else { Text(item.title) }
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    BookCover(data: book.coverData, title: book.title, author: "")
                        .frame(width: 26, height: 38)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(book.title).scaledFont(size: 17, weight: .semibold, design: .serif).foregroundStyle(Color.brandDark).lineLimit(1)
                            if books.count > 1 { Image(systemName: "chevron.down").scaledFont(size: 11, weight: .semibold).foregroundStyle(Color.brandMuted) }
                        }
                        Text(known.isEmpty ? " " : known).scaledFont(size: 13).foregroundStyle(Color.brandMuted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Не disabled: строка с книгой побледнела бы, а она нужна и без выбора
            .allowsHitTesting(books.count > 1)
            .accessibilityLabel(String(localized: "Книга: \(book.title)"))
            .accessibilityValue(known)
            .accessibilityRemoveTraits(books.count > 1 ? [] : .isButton)
            Button {
                Haptics.tap()
                asksReset = true
            } label: {
                Image(systemName: "square.and.pencil")
                    .scaledFont(size: 18)
                    .foregroundStyle(talk.messages.isEmpty ? Color.brandMuted.opacity(0.5) : SettingsStyle.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(talk.messages.isEmpty)
            .accessibilityLabel("Новый разговор")
        }
        .padding(.leading, 20)
        .padding(.trailing, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.brandBorder).frame(height: 1) }
    }

    /// До какой главы помощник знает книгу и нужен ли перевод
    private func findKnown() async {
        let outline = await AssistantCenter.shared.outline(of: book)
        guard !Task.isCancelled else { return }
        let language = book.language.isEmpty ? outline.language : book.language
        canTranslate = language != TranslationTarget.code
        let reached = AssistantCenter.shared.reached(book, in: outline, talk: talk)
        let percent = outline.percent(at: reached)
        known = if allowsSpoilers {
            String(localized: "знаю всю книгу")
        } else if reached == 0 {
            String(localized: "знаю только первую страницу")
        } else if outline.chapters.count > 1, let place = outline.place(at: reached), let number = outline.numbering.numbers[place.chapter] {
            String(localized: "знаю книгу до главы \(number), \(percent)%")
        } else {
            String(localized: "знаю книгу до вашего места, \(percent)%")
        }
    }

    // MARK: - Разговор

    /// Последний вопрос с ответом держим отдельно: по его высоте решаем, ехать ли дальше
    private var lastTurn: Int { talk.messages.lastIndex { $0.author == .reader } ?? talk.messages.count }

    private var conversation: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if talk.messages.isEmpty { greeting }
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(talk.messages[..<lastTurn]) { message($0) }
                }
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(talk.messages[lastTurn...]) { message($0) }
                    current
                }
                .padding(.top, lastTurn > 0 && lastTurn < talk.messages.count ? 18 : 0)
                // Поле — внутри: прокрутка к концу ответа оставляет воздух над полем вопроса
                .padding(.bottom, 16)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    turnHeight = height
                    move()
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollPosition($scroll)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .scrollDismissesKeyboard(.interactively)
        .onScrollPhaseChange { _, phase in if phase == .interacting { follow = .nothing } }
        .onScrollGeometryChange(for: Frame.self) {
            Frame(content: $0.contentSize.height, visible: $0.containerSize.height - $0.contentInsets.top - $0.contentInsets.bottom)
        } action: { _, new in
            frame = new
            move()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { AssistantInput(talk: talk, canTranslate: canTranslate, isFocused: $isFocused, onAsk: ask) }
    }

    /// Последний вопрос с ответом стоит в самом конце, поэтому его начало — на его высоту выше конца.
    /// Едем за ответом не дальше этого начала: иначе оно уезжает из-под глаз
    private func move() {
        guard follow != .nothing, frame.content > 0 else { return }
        let end = frame.content - frame.visible
        let target = follow == .answer ? min(end, frame.content - turnHeight) : end
        scroll.scrollTo(y: max(target, 0))
    }

    @ViewBuilder
    private func message(_ message: AssistantTalk.Message) -> some View {
        switch message.author {
        case .reader:
            AssistantQuestion(text: message.text)
        case .helper:
            VStack(alignment: .leading, spacing: 12) {
                if !message.text.isEmpty { AssistantAnswerText(text: message.text) }
                if !message.places.isEmpty { AssistantPlaces(places: message.places, onOpen: onOpen) }
                ForEach(message.proposals) { proposal in
                    AssistantProposalCard(proposal: proposal) {
                        AssistantCenter.shared.add(proposal, to: book, talk: talk)
                    } onDecline: {
                        talk.settle(proposal, as: .declined)
                    }
                }
            }
        }
    }

    /// Ответ, который ещё пишется, или почему его нет
    @ViewBuilder
    private var current: some View {
        let draft = AssistantAnswer.text(talk.draft, isWriting: true)
        if !draft.isEmpty { AssistantAnswerText(text: draft) }
        switch talk.status {
        case .thinking, .using: AssistantProgress(status: talk.status)
        case .writing: if draft.isEmpty { AssistantProgress(status: .thinking) }
        case .placing(let near, let far): AssistantPlaceCard(near: near, far: far) { talk.decide($0) }
        case .asking(let cost): AssistantCostCard(cost: cost) { talk.decide($0) }
        case .failed(let error): AssistantFailure(error: error, onRetry: retry, onSettings: onSettings)
        case .idle: if talk.isUnanswered { AssistantFailure(error: nil, onRetry: retry, onSettings: onSettings) }
        }
    }

    private var greeting: some View {
        VStack(spacing: 0) {
            AssistantEmblem(size: 60)
            Text((allowsSpoilers ? String(localized: "Спросите о герое, фразе или главе. Помощник смотрит в текст книги.")
                  : String(localized: "Спросите о герое, фразе или главе. Помощник смотрит в текст книги и не рассказывает, что будет дальше.")).bindingShortWords)
                .scaledFont(size: 16)
                .lineSpacing(3)
                .foregroundStyle(Color.brandMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 16)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.top, 24)
    }

    // MARK: - Вопрос

    private func ask(_ question: String) {
        isFocused = false
        follow = .answer
        let book = book
        talk.ask(question) { try await AssistantCenter.shared.setup(for: book, talk: talk) }
    }

    private func retry() {
        follow = .answer
        let book = book
        talk.retry { try await AssistantCenter.shared.setup(for: book, talk: talk) }
    }
}

/// Подсказки, поле вопроса и круглая кнопка: отправить или остановить
struct AssistantInput: View {
    @Bindable var talk: AssistantTalk
    let canTranslate: Bool
    var isFocused: FocusState<Bool>.Binding
    let onAsk: (String) -> Void

    private var isEmpty: Bool { talk.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 10) {
            if !talk.isBusy, isEmpty { suggestions }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Спросите о книге", text: $talk.question, axis: .vertical)
                    .lineLimit(1...5)
                    .scaledFont(size: 16)
                    .foregroundStyle(Color.brandDark)
                    .focused(isFocused)
                    .padding(.vertical, 13)
                button.padding(.bottom, 2)
            }
            .padding(.leading, 18)
            .padding(.trailing, 4)
            .frame(minHeight: 48)
            .glassOr(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous)) {
                $0.background(Color.brandFill, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay { if !AppDesign.isSketch { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.brandBorder, lineWidth: 1) } }
                    .sketchFrame(AppDesign.isSketch, radius: 24, offset: 2)
            }
            .padding(.horizontal, SettingsStyle.inset)
        }
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background { backdrop }
    }

    /// Разговор под полем не просвечивает. В «Стекле» он сходит на нет, а не обрывается.
    /// Системное размывание (safeAreaBar) не подошло: пока ответ пишется, его нет
    private var backdrop: some View {
        VStack(spacing: 0) {
            if AppDesign.isGlass {
                LinearGradient(colors: [Color.brandBackground.opacity(0), Color.brandBackground], startPoint: .top, endPoint: .bottom).frame(height: 26)
            }
            Color.brandBackground
        }
        .padding(.top, AppDesign.isGlass ? -16 : 0)
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
    }

    private var button: some View {
        let isOff = !talk.isBusy && isEmpty
        return Button {
            Haptics.tap()
            if talk.isBusy {
                talk.stop()
            } else {
                let question = talk.question
                talk.question = ""
                onAsk(question)
            }
        } label: {
            Image(systemName: talk.isBusy ? "stop.fill" : "arrow.up")
                .scaledFont(size: talk.isBusy ? 14 : 16, weight: .bold)
                .foregroundStyle(isOff ? Color.brandMuted : AppDesign.isSketch ? NewStyle.onYellow : Color.brandOnButton)
                .frame(width: 34, height: 34)
                .background(isOff ? Color.brandMuted.opacity(0.18) : AppDesign.isSketch ? NewStyle.yellow : Color.brandButton, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isOff)
        .accessibilityLabel(talk.isBusy ? String(localized: "Остановить ответ") : String(localized: "Отправить вопрос"))
    }

    private var suggestions: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                suggestion(String(localized: "Перескажи главу"))
                suggestion(String(localized: "Кто есть кто"))
                suggestion(canTranslate ? String(localized: "Переведи страницу") : String(localized: "Объясни страницу"))
            }
            .padding(.horizontal, SettingsStyle.inset)
            .padding(.vertical, 3)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private func suggestion(_ text: String) -> some View {
        Button {
            Haptics.tap()
            onAsk(text)
        } label: {
            Text(text)
                .scaledFont(size: 15)
                .foregroundStyle(Color.brandDark)
                .padding(.horizontal, 14)
                .frame(minHeight: 38)
                .glassOr(.thin, in: Capsule()) {
                    $0.background(AppDesign.isSketch ? Color.cardBackground : Color.brandFill, in: Capsule())
                        .sketchFrame(AppDesign.isSketch, radius: 19, shadow: .clear, offset: 0)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
