import SwiftUI
import SwiftData
import PencilKit

extension BookReaderView {
    // MARK: - Шапка

    /// «2. The Pool of Tears» вместо «CHAPTER II. The Pool of Tears»
    private var chapterHeadline: String {
        guard let chapter else { return book.title }
        return numbering.listTitle(for: chapterIndex, title: chapter.title)
    }

    /// Шапка: назад, чтение вслух, рисование, остальное — в «…». Названия главы нет: оно в тонкой строке, когда шапка спрятана
    @ViewBuilder
    var header: some View {
        // Без названия главы: оглавление — в «Меню»
        if AppDesign.isGlass {
            glassButtonsBar
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
        } else {
            buttonsBar
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
    }

    private var buttonsBar: some View {
        HStack(spacing: 14) {
            leadingButtons
            Spacer()
            trailingButtons
        }
    }

    /// «Стекло»: те же кнопки — двумя тонкими стеклянными капсулами, тон стекла — от страницы книги
    private var glassButtonsBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 14) { leadingButtons }
                .padding(.horizontal, 14)
                .frame(height: 40)
                .glassSurface(.thin, in: Capsule(), tint: style.background, tintIsDark: pageIsDark)
            Spacer()
            HStack(spacing: 16) { trailingButtons }
                .padding(.horizontal, 14)
                .frame(height: 40)
                .glassSurface(.thin, in: Capsule(), tint: style.background, tintIsDark: pageIsDark)
        }
    }

    /// Тёмная ли страница книги (тема читалки); nil — как тема приложения. По ней выбирается материал стекла
    var pageIsDark: Bool? {
        style.colorScheme.map { $0 == .dark }
    }

    /// Левая часть шапки: назад, чтение вслух, ход добавления книги
    @ViewBuilder
    private var leadingButtons: some View {
        Button(action: leave) {
            Image(systemName: "chevron.left")
                .scaledFont(size: 20, weight: .semibold)
                .foregroundColor(style.text)
                .frame(width: 30, height: 34, alignment: .leading)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Книги")
        // Выпуск-читалка (AppScope): чтения вслух нет
        if AppScope.hasVoice {
            Button(action: toggleListening) {
                if listeningIsLoading {
                    // Голос готовит фразу или грузится запись — нажатие ставит на паузу, как обычно
                    ProgressView()
                        .tint(style.text)
                        .frame(width: 26, height: 26)
                } else {
                    Image(systemName: listeningIsPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .scaledFont(size: 24)
                        .foregroundColor(style.text)
                }
            }
            .accessibilityLabel(listeningIsPlaying ? "Пауза" : "Слушать")
        }
        // Добавляется книга (файл из «Поделиться» или «Файлов»): ход — здесь, у ▶, а не окном поверх текста
        if BookImportProgress.shared.isRunning {
            BookImportCapsule(color: style.text)
        }
    }

    /// Правая часть шапки: быстрое действие, рисование, режим чтения, «…»
    @ViewBuilder
    private var trailingButtons: some View {
        // Выделил и отпустил палец — сразу выбранное действие, без меню выделения
        ReaderQuickActionButton(color: style.text)
        // Рисование — только на страницах: в прокрутке нет постоянных мест для рисунков
        if style.layout == .pages {
            Button(action: startDrawing) {
                Image(systemName: "pencil.tip.crop.circle")
                    .scaledFont(size: 22)
                    .foregroundColor(style.text)
            }
            .accessibilityLabel("Рисовать на странице")
        }
        readingModeMenu
        LXMenu {
            if AppScope.hasVoice {
                Button { isShowingPlayer = true } label: {
                    Label("Плеер", systemImage: "headphones")
                }
            }
            Button { isShowingNames = true } label: {
                Label("Герои и места", systemImage: "person.2")
            }
            if let current = currentBookmark {
                Button(role: .destructive) { removeBookmark(current) } label: {
                    Label("Убрать закладку", systemImage: "bookmark.slash")
                }
            } else {
                Button {
                    bookmarkNote = ""
                    isAddingBookmark = true
                } label: {
                    Label("Добавить закладку", systemImage: "bookmark")
                }
            }
            Button { isShowingBookmarks = true } label: {
                Label("Закладки и заметки", systemImage: "list.bullet.rectangle")
            }
            Button(action: newPageSketch) {
                Label("Новая рукописная заметка", systemImage: "pencil.and.scribble")
            }
            if style.layout == .pages, !bookInk.isEmpty {
                Button { inkHidden.toggle() } label: {
                    Label(inkHidden ? "Показать рисунки" : "Скрыть рисунки", systemImage: inkHidden ? "eye" : "eye.slash")
                }
            }
            if isEnglish, AppScope.hasBookDictionary, AppMode.tapTranslationEnabled {
                Button { isShowingDictionary = true } label: {
                    Label("Словарь из книги", systemImage: "text.book.closed")
                }
            }
            translationMenu
            if !AppScope.hasVoice {
            } else if AppDesign.isSketch {
                Section("Скорость чтения вслух") {
                    LXMenuPicker(title: "Скорость чтения вслух", selection: $speechSpeed, options: ReaderSpeech.speeds) { speed in
                        Text(speed == 1 ? "Обычная" : "\(speed.formatted(.number.locale(AppLanguage.displayLocale)))×")
                    }
                }
            } else {
                Picker(selection: $speechSpeed) {
                    ForEach(ReaderSpeech.speeds, id: \.self) { speed in
                        Text(speed == 1 ? "Обычная" : "\(speed.formatted(.number.locale(AppLanguage.displayLocale)))×").tag(speed)
                    }
                } label: {
                    Label("Скорость чтения вслух", systemImage: "speedometer")
                }
                .pickerStyle(.menu)
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .scaledFont(size: 22)
                .foregroundColor(style.text)
        }
        .accessibilityLabel("Ещё")
    }

    @ViewBuilder
    private var translationMenu: some View {
        if alignment != nil {
            if style.layout == .pages {
                Button { isShowingPageTranslation = true } label: {
                    Label("Перевод страницы", systemImage: "translate")
                }
            } else {
                Toggle(isOn: $showsParallel) {
                    Label("Перевод под абзацами", systemImage: "translate")
                }
            }
            Button { isImportingTranslation = true } label: {
                Label("Заменить перевод…", systemImage: "arrow.triangle.2.circlepath")
            }
            Button(role: .destructive) { isConfirmingTranslationRemoval = true } label: {
                Label("Убрать перевод", systemImage: "trash")
            }
        } else {
            Button { isImportingTranslation = true } label: {
                Label("Добавить перевод книги…", systemImage: "doc.badge.plus")
            }
        }
    }

    /// Высота места под шапку
    static let barHeight: CGFloat = 50
    /// «Оформление» и «Настройки»: открываются на треть экрана, тянутся до 70% и во весь экран
    static let panelDetents: Set<PresentationDetent> = [.fraction(0.36), panelBrowseDetent, .large]
    /// До этой высоты книга над окном видна и листается — правки сразу на странице
    static let panelBrowseDetent = PresentationDetent.fraction(0.7)

    /// Шапка спрятана — тонкая строка с названием главы (выключается в Настройках → Макет); нажатие возвращает шапку
    var compactTitle: some View {
        Text(style.page.showsChapterTitle ? chapterHeadline : "")
            .scaledFont(size: AppDesign.isSketch ? 14 : 12, weight: .medium, design: AppDesign.isSketch ? .rounded : .default)
            .foregroundColor(style.text.opacity(0.5))
            .lineLimit(1)
            .padding(.horizontal, 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { setChromeHidden(false) }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Показать меню")
    }

    func toggleChrome() {
        setChromeHidden(!isChromeHidden)
    }

    func setChromeHidden(_ hidden: Bool) {
        // Пока идёт автопрокрутка, шапки нет — внизу её капсула; выключили (✕) — шапка снова по нажатию
        guard hidden != isChromeHidden, hidden || !autoScroll.isOn else { return }
        withAnimation(.easeInOut(duration: 0.2)) { isChromeHidden = hidden }
    }

    // MARK: - Текст главы

    var chapterNavigation: some View {
        HStack {
            if chapterIndex > 0 {
                Button { go(to: chapterIndex - 1) } label: {
                    Label("Назад", systemImage: "chevron.left")
                }
                .foregroundColor(style.text)
            }
            Spacer()
            if chapterIndex + 1 < chapters.count {
                Button { go(to: chapterIndex + 1) } label: {
                    HStack(spacing: 4) {
                        Text("Следующая глава")
                        Image(systemName: "chevron.right")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.brandButton)
                .foregroundStyle(Color.brandOnButton)
                .tint(Color.brandTint)
            } else {
                Text("Конец книги")
                    .foregroundColor(style.text.opacity(0.6))
            }
        }
        .scaledFont(size: 16, weight: .semibold)
    }

    // MARK: - Меню чтения

    var readerMenu: some View {
        ReaderMenuSheet(
            bookTitle: book.title,
            chapterTitles: chapters.indices.map { numbering.listTitle(for: $0, title: chapters[$0].title) },
            currentChapter: chapterIndex,
            isNight: isNight,
            hasBookmark: currentBookmark != nil,
            onStyleChange: { style = .current(book: book.id) },
            onSearch: { query in
                pendingMenuAction = { searchQuery = query; isShowingSearch = true }
                isShowingMenu = false
            },
            onChapter: { index in
                go(to: index)
                isShowingMenu = false
            },
            onAllChapters: {
                pendingMenuAction = { isShowingContents = true }
                isShowingMenu = false
            },
            onToggleDayNight: { toggleDayNight() },
            onBookmark: {
                if let current = currentBookmark {
                    removeBookmark(current)
                } else {
                    pendingMenuAction = { bookmarkNote = ""; isAddingBookmark = true }
                }
                isShowingMenu = false
            },
            onBookmarks: {
                pendingMenuAction = { isShowingBookmarks = true }
                isShowingMenu = false
            }
        )
        .appThemedColorScheme()
    }

    // MARK: - Оглавление

    var contents: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Из плеера — ещё и «Озвучка»: голос по умолчанию, голоса Kokoro, живой голос (Stream)
                if contentsFromPlayer, AppScope.hasVoice {
                    Picker("Раздел", selection: $contentsTab) {
                        Text("Главы").tag(ReaderContentsTab.chapters)
                        Text("Озвучка").tag(ReaderContentsTab.voices)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
                if contentsFromPlayer, contentsTab == .voices {
                    PlayerVoicesView(book: book, language: language,
                                     onKokoro: chooseKokoroVoice,
                                     onPreferNeural: { LiveAudioStore.setPrefersLive(false, book: book.id) },
                                     onLive: { audiobook in
                                         pendingContentsAction = { switchToLive(audiobook) }
                                         isShowingContents = false
                                     },
                                     onPreview: { if speech.isPlaying { speech.pause() } })
                } else if AppDesign.isSketch {
                    sketchContents
                } else {
                    classicContents
                }
            }
            .background(Color.brandBackground.ignoresSafeArea())
            .navigationTitle(contentsFromPlayer && contentsTab == .voices ? "Озвучка" : "Оглавление")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") { isShowingContents = false }
                        .fontWeight(.bold)
                }
            }
        }
        .appThemedColorScheme()
    }

    private var classicContents: some View {
        List(chapters.indices, id: \.self) { index in
            Button {
                go(to: index)
                isShowingContents = false
            } label: {
                HStack {
                    Text(numbering.listTitle(for: index, title: chapters[index].title))
                        .foregroundColor(.brandDark)
                        .lineLimit(2)
                    Spacer()
                    if index == chapterIndex {
                        Image(systemName: "bookmark.fill")
                            .foregroundColor(Color.brandTint)
                    }
                }
            }
            .lxRowPlate()
        }
        .brandListBackground()
    }

    /// «Скетч»: главы одной группой с контуром, текущая — жёлтой плашкой
    private var sketchContents: some View {
        ScrollView {
            LXGroup {
                ForEach(chapters.indices, id: \.self) { index in
                    let isCurrent = index == chapterIndex
                    Button {
                        go(to: index)
                        isShowingContents = false
                    } label: {
                        HStack(spacing: 10) {
                            Text(numbering.listTitle(for: index, title: chapters[index].title))
                                .scaledFont(size: 16, weight: isCurrent ? .bold : .regular, design: .serif)
                                .foregroundStyle(Color.brandDark)
                                .multilineTextAlignment(.leading)
                                .lineLimit(2)
                            Spacer(minLength: 8)
                            if isCurrent {
                                Image(systemName: "bookmark.fill").scaledFont(size: 13).foregroundStyle(Color.brandDark)
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        .background(isCurrent ? NewStyle.yellow.opacity(0.55) : Color.clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .background(Color.brandBackground.ignoresSafeArea())
    }
    // MARK: - Нижняя панель

    /// Прогресс по всей книге и быстрые кнопки: тема, оглавление, поиск, закладки
    var bottomBar: some View {
        let total = max(book.paragraphCount, 1)
        let fraction = barDrag ?? min(Double(book.position) / Double(total), 1)
        return VStack(spacing: 10) {
            HStack(spacing: 12) {
                Slider(value: Binding(get: { fraction }, set: { barDrag = $0 }), in: 0...1) { editing in
                    if !editing, let value = barDrag {
                        barDrag = nil
                        glance = nil
                        open(min(Int(value * Double(total)), total - 1))
                    }
                }
                .tint(style.text.opacity(0.7))
                Text("\(Int((fraction * 100).rounded()))%")
                    .scaledFont(size: 13, weight: .medium)
                    .monospacedDigit()
                    .foregroundColor(style.text.opacity(0.7))
                    .frame(width: 40, alignment: .trailing)
                // Идёт запись озвучки этой книги — её прогресс на той же строке
                if recorder.isRecording(book.id), let job = recorder.job {
                    HStack(spacing: 3) {
                        Image(systemName: "waveform")
                        Text("\(Int((job.fraction * 100).rounded()))%")
                            .monospacedDigit()
                    }
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundColor(style.text)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(style.text.opacity(0.12)))
                    .accessibilityLabel("Запись озвучки \(Int((job.fraction * 100).rounded())) процентов")
                }
            }
            HStack(spacing: 0) {
                // Поиск, закладки и оглавление — в «Меню»
                barButton("list.bullet", String(localized: "Меню")) { isShowingMenu = true }
                // Без подписи: яркость, тема, шрифт и листание — окно «Оформление» на треть экрана
                Button { isShowingAppearance = true } label: {
                    Image(systemName: "sun.max")
                        .scaledFont(size: 24)
                        .foregroundColor(style.text.opacity(0.85))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Оформление")
                // Настройки чтения по вкладкам; пока одна — «Шрифт»
                Button { isShowingSettings = true } label: {
                    Image(systemName: "gearshape")
                        .scaledFont(size: 24)
                        .foregroundColor(style.text.opacity(0.85))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Настройки")
            }
        }
        .padding(.horizontal, AppDesign.isGlass ? 18 : 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .modifier(GlassBottomBar(isOn: AppDesign.isGlass, tint: style.background, tintIsDark: pageIsDark))
        .background {
            if AppDesign.isGlass {
                // «Стекло»: подложка — у самой панели (GlassBottomBar), страница под ней видна
                EmptyView()
            } else if AppDesign.isSketch {
                // «Скетч»: вместо тени — тонкая линия сверху
                style.background.ignoresSafeArea(edges: .bottom)
                    .overlay(alignment: .top) { Rectangle().fill(style.text).frame(height: 1.5) }
            } else {
                style.background.shadow(color: .black.opacity(0.12), radius: 6, y: -2).ignoresSafeArea(edges: .bottom)
            }
        }
    }

    /// Мини-плеер по холсту: кнопка паузы, полоса прогресса главы с подписью, скорость. Нажатие на полосу — полный плеер
    var miniPlayer: some View {
        let count = max(chapter?.paragraphs.count ?? 1, 1)
        let fraction = isLiveVoice
            ? (livePlayer.duration > 0 ? min(livePlayer.time / livePlayer.duration, 1) : 0)
            : min(Double(speech.paragraph ?? 0) / Double(count), 1)
        return HStack(spacing: 12) {
            Button(action: toggleListening) {
                Group {
                    if listeningIsLoading {
                        ProgressView().tint(Color.brandOnButton)
                    } else {
                        Image(systemName: listeningIsPlaying ? "pause.fill" : "play.fill")
                            .scaledFont(size: 18)
                            .foregroundStyle(AppDesign.isSketch ? NewStyle.onYellow : Color.brandOnButton)
                    }
                }
                .frame(width: 44, height: 44)
                .background(Circle().fill(AppDesign.isSketch ? NewStyle.yellow : Color.brandButton))
                .overlay { if AppDesign.isSketch { Circle().stroke(NewStyle.outline, style: NewStyle.stroke) } }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(listeningIsPlaying ? "Пауза" : "Слушать")
            Button { isShowingPlayer = true } label: {
                VStack(alignment: .leading, spacing: 5) {
                    if AppDesign.isSketch {
                        SketchProgress(value: fraction)
                    } else {
                        ProgressView(value: fraction)
                            .tint(Color.brandButton)
                    }
                    Text(isLiveVoice ? "Живой голос · \(livePlayer.currentSection?.title ?? chapterHeadline)" : "Озвучка · \(chapterHeadline)")
                        .scaledFont(size: 11)
                        .foregroundStyle(Color.brandMuted)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Открыть плеер")
            Text(miniSpeed == 1 ? "1×" : "\(miniSpeed.formatted(.number.locale(AppLanguage.displayLocale)))×")
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(Color.brandOnSoft)
        }
        .modifier(GlassMiniPlayer(isOn: AppDesign.isGlass, tint: style.background, tintIsDark: pageIsDark))
    }

    private func barButton(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .scaledFont(size: 20)
                Text(title)
                    .scaledFont(size: 12)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundColor(style.text.opacity(0.85))
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Кнопка режима чтения: значок — текущий режим. Страницы и прокрутка — то же, что в «Оформлении»;
    /// автопрокрутка — с открытой страницы, быстрое чтение — окно «с какого места»; абзац — пока серый, «Скоро»
    private var readingModeMenu: some View {
        LXMenu {
            LXMenuPicker(title: String(localized: "Режим чтения"), selection: layoutBinding, options: ReaderLayout.allCases) { layout in
                Label(layout.title, systemImage: layout.icon)
            }
            Section {
                Button(action: startAutoScroll) {
                    Label("Автопрокрутка", systemImage: "play.square")
                }
                comingSoon("Режим абзаца", icon: "text.alignleft")
                Button { isChoosingRSVP = true } label: {
                    Label("Режим быстрого чтения", systemImage: "hare")
                }
            }
            Section {
                Button { isShowingAmbient = true } label: {
                    Label("Фоновые звуки", systemImage: AmbientPlayer.shared.isPlaying ? "speaker.wave.2" : "cloud.rain")
                }
            }
        } label: {
            Image(systemName: style.layout.icon)
                .scaledFont(size: 21)
                .foregroundColor(style.text)
        }
        .accessibilityLabel("Режим чтения")
    }

    /// Автопрокрутка с открытой страницы: голос и рисование останавливаются, шапка прячется
    func startAutoScroll() {
        finishDrawing()
        if speech.isPlaying || speech.paragraph != nil { speech.stop() }
        if livePlayer.isPlaying { livePlayer.pause() }
        setChromeHidden(true)
        autoScroll.start()
    }

    /// Абзац главы, с которого открыта страница, — «С текущей страницы» в быстром чтении
    var rsvpPageParagraph: Int {
        chapterStarts.indices.contains(chapterIndex) ? max(book.position - chapterStarts[chapterIndex], 0) : 0
    }

    /// Быстрое чтение открывается — в читалке тишина: голос, диктор, автопрокрутка и рисование останавливаются
    func prepareRSVP() {
        finishDrawing()
        speech.stop()
        autoScroll.stop()
        if livePlayer.isPlaying { livePlayer.pause() }
    }

    private func comingSoon(_ title: LocalizedStringKey, icon: String) -> some View {
        Button {} label: {
            Label {
                Text(title)
                Text("Скоро")
            } icon: {
                Image(systemName: icon)
            }
        }
        .disabled(true)
    }

    private var layoutBinding: Binding<ReaderLayout> {
        Binding(
            get: { style.layout },
            set: { layout in
                UserDefaults.standard.set(layout.rawValue, forKey: ReaderSettings.layoutKey)
                style = .current(book: book.id)
            }
        )
    }

    var isNight: Bool { (style.colorScheme ?? systemScheme) == .dark }

    /// День и ночь перестраивают главу только при включённой подсветке правил: цвета подсветки зависят от темы, а сам текст — нет
    var themeSwitchID: String { style.phonics == nil && !style.showsStatus ? "" : String(isNight) }

    /// «Ночь» ↔ «День» (из окна «Меню»): тёмная тема — «Ночь», светлая — «Бумага»; прочие настройки оформления остаются
    private func toggleDayNight() {
        let next: ReaderTheme = isNight ? .paper : .night
        UserDefaults.standard.set(next.rawValue, forKey: ReaderSettings.themeKey)
        style = .current(book: book.id)
    }
}

/// Мини-плеер: в «Стекле» — плавающая капсула тона страницы, иначе полоса во всю ширину
private struct GlassMiniPlayer: ViewModifier {
    let isOn: Bool
    let tint: Color
    let tintIsDark: Bool?

    @ViewBuilder
    func body(content: Content) -> some View {
        if isOn {
            content
                .padding(.leading, 7)
                .padding(.trailing, 18)
                .padding(.vertical, 7)
                .glassSurface(.regular, in: Capsule(), tint: tint, tintIsDark: tintIsDark)
                .frame(maxWidth: 600)
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
        } else {
            content
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(Color.brandFill)
                .overlay(alignment: .top) { LXDivider() }
        }
    }
}

/// «Стекло»: нижняя строка читалки — плавающая стеклянная панель над страницей (тон — от страницы книги),
/// с отступом от краёв экрана; на iPad не шире колонки. В других оформлениях — без изменений
private struct GlassBottomBar: ViewModifier {
    let isOn: Bool
    let tint: Color
    let tintIsDark: Bool?

    func body(content: Content) -> some View {
        if isOn {
            content
                .glassSurface(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous), tint: tint, tintIsDark: tintIsDark)
                .frame(maxWidth: 600)
                .padding(.horizontal, 10)
                .padding(.bottom, 2)
        } else {
            content
        }
    }
}
