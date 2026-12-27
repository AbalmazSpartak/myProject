import SwiftData
import SwiftUI

/// Вкладка «Профиль» в Stream: кто читает, «Общее» (книга, которую читают, и все настройки) и «Статистика»
struct ReadingProfileView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [UserProfile]
    @Query(sort: \Book.addedAt, order: .reverse) private var books: [Book]

    @AppStorage("profile_section") private var section = ProfileSection.account
    @State private var screen: SettingsScreen?
    @State private var isEditing = false
    @State private var openedBook: Book?
    @State private var readerBook: Book?

    private var profile: UserProfile { profiles.first ?? UserProfile.ensureSingle(in: modelContext) }

    /// Книга, которую открывали последней
    private var currentBook: Book? {
        books.filter { $0.lastOpenedAt != nil }.max { ($0.lastOpenedAt ?? .distantPast) < ($1.lastOpenedAt ?? .distantPast) }
    }

    var body: some View {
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
                    }
                }
                .padding(.horizontal, SettingsStyle.inset)
            }
            .padding(.top, 4)
            .padding(.bottom, 24)
            .frame(maxWidth: PadLayout.columnWidth)
            .frame(maxWidth: .infinity)
        }
        .background(Color.brandBackground.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear(perform: returnToSettings)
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
        .sheet(isPresented: $isEditing) {
            ProfileEditSheet(profile: profile).appThemedColorScheme()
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

/// «Общее | Статистика»
struct ProfileTabs: View {
    @Binding var selection: ProfileSection

    var body: some View {
        if AppDesign.isSketch {
            SketchTabs(items: ProfileSection.allCases, title: \.title, selection: $selection)
                .padding(.horizontal, SettingsStyle.inset)
        } else {
            HStack(spacing: 26) {
                ForEach(ProfileSection.allCases) { section in
                    let isOn = selection == section
                    Button {
                        guard !isOn else { return }
                        Haptics.tap()
                        selection = section
                    } label: {
                        Text(section.title)
                            .scaledFont(size: 16, weight: isOn ? .semibold : .regular)
                            .foregroundStyle(isOn ? Color.brandDark : Color.brandMuted)
                            .frame(minHeight: 44)
                            .overlay(alignment: .bottom) { if isOn { Rectangle().fill(Color.brandTint).frame(height: 2) } }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 22)
            .background(alignment: .bottom) { Rectangle().fill(Color.brandBorder).frame(height: 1) }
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
