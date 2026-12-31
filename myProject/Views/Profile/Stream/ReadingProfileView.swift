import SwiftData
import SwiftUI

/// Вкладка «Профиль» в Stream: кто читает, «Общее» (книга, которую читают, и все настройки), «Статистика» и «Помощник»
struct ReadingProfileView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [UserProfile]
    @Query(sort: \Book.addedAt, order: .reverse) private var books: [Book]

    @AppStorage("profile_section") private var section = ProfileSection.account
    @State private var screen: SettingsScreen?
    @State private var isEditing = false
    @State private var openedBook: Book?
    @State private var readerBook: Book?
    @State private var assistant = AssistantCenter.shared
    /// Книга, которую выбрали для разговора; nil — та, что читают сейчас
    @State private var chosenBook: UUID?
    @State private var openedPlace: AssistantPlace?
    /// Пишут вопрос помощнику: клавиатура занимает полэкрана, шапка уступает место разговору
    @State private var isTyping = false

    private var profile: UserProfile { profiles.first ?? UserProfile.ensureSingle(in: modelContext) }

    /// Книга, которую открывали последней
    private var currentBook: Book? {
        books.filter { $0.lastOpenedAt != nil }.max { ($0.lastOpenedAt ?? .distantPast) < ($1.lastOpenedAt ?? .distantPast) }
    }

    /// О каких книгах можно спросить помощника: с текстом, недавние первыми
    private var talkBooks: [Book] {
        books.filter { !$0.isComic && !$0.isTextPending }
            .sorted { ($0.lastOpenedAt ?? .distantPast, $0.addedAt) > ($1.lastOpenedAt ?? .distantPast, $1.addedAt) }
    }

    var body: some View {
        Group {
            if section == .assistant, assistant.service != nil, let book = talkBooks.first(where: { $0.id == chosenBook }) ?? talkBooks.first {
                chat(book)
            } else {
                page
            }
        }
        .background(Color.brandBackground.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear(perform: returnToSettings)
        // Открыли другую книгу — разговор снова о ней
        .onChange(of: currentBook?.id) { chosenBook = nil }
        .navigationDestination(item: $screen) { $0.destination }
        .navigationDestination(item: $openedBook) { book in
            BookDetailView(book: book).toolbar(.hidden, for: .tabBar)
        }
        .navigationDestination(item: $readerBook) { book in
            Group {
                if book.isComic { ComicReaderView(book: book) } else { BookReaderView(book: book) }
            }
            .toolbar(.hidden, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
        }
        .navigationDestination(item: $openedPlace) { place in
            BookReaderView(book: place.book, opensAt: BookPlace(paragraph: place.paragraph, range: assistant.range(of: place.paragraph, in: place.book), isGlance: true))
                .toolbar(.hidden, for: .navigationBar)
                .toolbar(.hidden, for: .tabBar)
        }
        .sheet(isPresented: $isEditing) {
            ProfileEditSheet(profile: profile).appThemedColorScheme()
        }
    }

    /// Разговор прокручивается сам, а шапка и поле вопроса стоят на месте
    private func chat(_ book: Book) -> some View {
        VStack(spacing: 0) {
            if !isTyping { header.padding(.horizontal, SettingsStyle.inset) }
            ProfileTabs(selection: $section).padding(.top, isTyping ? 0 : 10)
            AssistantChat(book: book, books: Array(talkBooks.prefix(20)), isTyping: $isTyping, onChoose: { chosenBook = $0.id },
                          onOpen: { openedPlace = AssistantPlace(book: book, paragraph: $0.paragraph) }, onSettings: { screen = .assistant(nil) })
                .id(book.id)
        }
        .padding(.top, 4)
        .frame(maxWidth: PadLayout.columnWidth)
        .frame(maxWidth: .infinity)
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header.padding(.horizontal, SettingsStyle.inset)
                ProfileTabs(selection: $section).padding(.top, 10)
                Group {
                    switch section {
                    case .account:
                        if let book = currentBook {
                            ReadingNowCard(book: book, onOpen: { openedBook = book }, onRead: { read(book) })
                                .padding(.top, 16)
                        }
                        SettingsList(open: { screen = $0 })
                    case .stats:
                        ReadingStatsView(books: books, onOpen: { openedBook = $0 })
                    case .assistant:
                        if assistant.service == nil { AssistantStart { screen = .assistant($0) } } else { AssistantNoBook() }
                    }
                }
                .padding(.horizontal, SettingsStyle.inset)
            }
            .padding(.top, 4)
            .padding(.bottom, 24)
            .frame(maxWidth: PadLayout.columnWidth)
            .frame(maxWidth: .infinity)
        }
    }

    /// Перестройка (стиль, цвета, шрифты) закрыла экраны — снова открыть тот, с которого её вызвали
    private func returnToSettings() {
        guard SettingsReturn.consume() else { return }
        let target: SettingsScreen? = if SettingsReturn.opensAppearance { .look } else if SettingsReturn.opensBackup { .backup } else { nil }
        SettingsReturn.opensAppearance = false
        SettingsReturn.opensBackup = false
        section = .account
        var now = Transaction()
        now.disablesAnimations = true
        withTransaction(now) { screen = target }
    }

    /// Текст книги ещё не скачан — её страница: там кнопка «Загрузить текст»
    private func read(_ book: Book) {
        if book.isTextPending { openedBook = book } else { readerBook = book }
    }

    /// Аватарка и имя открывают то же окно, что карандаш
    private var header: some View {
        HStack(spacing: 14) {
            Button { isEditing = true } label: {
                HStack(spacing: 14) {
                    ProfileAvatar(profile: profile, size: 46)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(profile.shownName)
                            .scaledFont(size: 20, weight: .semibold)
                            .foregroundStyle(Color.brandDark)
                            .lineLimit(2)
                        Text(LibraryCounts.summary(books))
                            .scaledFont(size: 14)
                            .foregroundStyle(Color.brandMuted)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Button {
                Haptics.tap()
                isEditing = true
            } label: {
                SettingsCircleLabel(systemImage: "pencil")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Имя и аватарка")
        }
        .frame(minHeight: 52)
        .padding(.leading, 4)
    }
}

/// Место из ответа помощника: заглянуть в книгу и вернуться к разговору
struct AssistantPlace: Hashable, Identifiable {
    let book: Book
    let paragraph: Int
    var id: Int { paragraph }
}

extension UserProfile {
    /// Имя в базе, пока своего не написали: оно от приложения с обучением и читателю не подходит
    static let unnamed = "Студент"

    /// Имя для показа: своё или «Читатель»
    var shownName: String {
        hasOwnName ? name : String(localized: "Читатель")
    }

    var hasOwnName: Bool { name != Self.unnamed && !name.trimmingCharacters(in: .whitespaces).isEmpty }
}

/// Аватарка кружком; своей нет — первая буква имени
struct ProfileAvatar: View {
    let profile: UserProfile
    let size: CGFloat

    var body: some View {
        Group {
            if let data = profile.avatarData, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Text(profile.shownName.prefix(1).uppercased())
                    .font(.system(size: size * 0.44, weight: .semibold, design: .serif))
                    .foregroundStyle(Color.brandOnSoft)
                    .frame(width: size, height: size)
                    .background(Color.brandAccent)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay { if AppDesign.isSketch { Circle().stroke(NewStyle.outline, lineWidth: 1.5) } }
        .accessibilityHidden(true)
    }
}

/// «Общее | Статистика | Помощник»
struct ProfileTabs: View {
    @Binding var selection: ProfileSection

    var body: some View {
        if AppDesign.isSketch {
            SketchTabs(items: ProfileSection.shown, title: \.title, selection: $selection)
                .padding(.horizontal, SettingsStyle.inset)
        } else {
            // Крупный текст: сначала вкладки ближе друг к другу, потом мельче — слова не ломаются
            ViewThatFits(in: .horizontal) {
                tabs(spacing: 26)
                tabs(spacing: 14)
                tabs(spacing: 14).minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22)
            .background(alignment: .bottom) { Rectangle().fill(Color.brandBorder).frame(height: 1) }
        }
    }

    private func tabs(spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ForEach(ProfileSection.shown) { section in
                let isOn = selection == section
                Button {
                    guard !isOn else { return }
                    Haptics.tap()
                    selection = section
                } label: {
                    Text(section.title)
                        .scaledFont(size: 16, weight: isOn ? .semibold : .regular)
                        .lineLimit(1)
                        .foregroundStyle(isOn ? Color.brandDark : Color.brandMuted)
                        .frame(minHeight: 44)
                        .overlay(alignment: .bottom) { if isOn { Rectangle().fill(Color.brandTint).frame(height: 2) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

/// «Сейчас читаю»: нажатие на карточку — страница книги, кнопка — сразу дальше читать
struct ReadingNowCard: View {
    let book: Book
    let onOpen: () -> Void
    let onRead: () -> Void

    /// Номер главы: текст книги разбирается в фоне, до того видны только проценты
    @State private var chapter: Int?

    var body: some View {
        BookPanel(radius: SettingsStyle.radius) {
            // Короткое название — кнопка справа, длинному нужна вся ширина: кнопка под ним
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    cover
                    VStack(alignment: .leading, spacing: 0) {
                        caption
                        title.lineLimit(1)
                        place.lineLimit(1)
                        bar
                    }
                    .frame(minWidth: 110, maxWidth: .infinity, alignment: .leading)
                    button
                }
                HStack(alignment: .center, spacing: 14) {
                    cover
                    VStack(alignment: .leading, spacing: 0) {
                        caption
                        title.lineLimit(2)
                        bar
                        HStack(spacing: 10) {
                            place.lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            button
                        }
                        .padding(.top, 6)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Страница книги", onOpen)
        .task(id: book.position) { await findChapter() }
    }

    private var cover: some View {
        BookCover(data: book.coverData, title: book.title, author: "")
            .frame(width: 54, height: 80)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay { if AppDesign.isSketch { RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(NewStyle.outline, lineWidth: 1.5) } }
            .accessibilityHidden(true)
    }

    private var caption: some View {
        Text("Сейчас читаю").scaledFont(size: 14).foregroundStyle(Color.brandMuted)
    }

    private var title: some View {
        Text(book.title)
            .scaledFont(size: 19, weight: .semibold, design: .serif)
            .foregroundStyle(Color.brandDark)
            .multilineTextAlignment(.leading)
    }

    private var place: some View {
        Text(placeText).scaledFont(size: 14).foregroundStyle(Color.brandMuted)
    }

    private var bar: some View {
        BookProgressBar(value: book.progress).padding(.top, 8).accessibilityHidden(true)
    }

    private var button: some View {
        BookPillButton(title: String(localized: "Продолжить"), action: onRead)
    }

    /// «43%, глава 7»; у комикса — «страница 12 из 40»
    private var placeText: String {
        if book.isComic { return String(localized: "страница \(min(book.position + 1, book.paragraphCount)) из \(book.paragraphCount)") }
        let percent = "\(Int((book.progress * 100).rounded()))%"
        return chapter.map { String(localized: "\(percent), глава \($0)") } ?? percent
    }

    private func findChapter() async {
        guard !book.isComic, !book.isTextPending else { return }
        let outline = await BookOutline.load(book.chaptersData)
        guard !Task.isCancelled, let place = outline.place(at: book.position), outline.numbering.numbers.indices.contains(place.chapter) else { return }
        chapter = outline.numbering.numbers[place.chapter]
    }
}
