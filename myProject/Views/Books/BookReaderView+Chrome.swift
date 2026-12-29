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

    /// Шапка: назад, карандаш (на страницах), закладка, редкое — в «Ещё». Всё остальное — четыре кнопки внизу.
    /// Названия главы нет: оно в тонкой строке, когда шапка спрятана
    @ViewBuilder
    var header: some View {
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

    /// Левая часть шапки: назад, ход добавления книги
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
        // Добавляется книга (файл из «Поделиться» или «Файлов»): ход — здесь, а не окном поверх текста
        if BookImportProgress.shared.isRunning {
            BookImportCapsule(color: style.text)
        }
    }

    /// Правая часть шапки: рисование, закладка, «Ещё»
    @ViewBuilder
    private var trailingButtons: some View {
        // Рисование — только на страницах: в прокрутке нет постоянных мест для рисунков
        if style.layout == .pages {
            Button(action: startDrawing) {
                headerIcon("pencil.tip.crop.circle")
            }
            .accessibilityLabel("Рисовать на странице")
        }
        ReaderBookmarkButton(color: style.text, current: { currentBookmark }, action: toggleBookmark)
        LXMenu {
            Button(action: newPageSketch) {
                Label("Рукописная заметка", systemImage: "pencil.and.scribble")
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
            ReaderQuickActionMenu()
        } label: {
            headerIcon("ellipsis.circle")
        }
        .accessibilityLabel("Ещё")
    }

    private func headerIcon(_ name: String) -> some View {
        Image(systemName: name)
            .scaledFont(size: 22)
            .foregroundColor(style.text)
            .frame(minWidth: 30, minHeight: 34)
            .contentShape(Rectangle())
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
    /// Шапка спрятана — тонкая строка с названием главы (выключается в «Вид» → «Страница»); нажатие возвращает шапку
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
        ReadingTime.shared.touched()
        // Над окном «Вид» видна книга — нажатие на неё закрывает окно
        if isShowingLook {
            isShowingLook = false
            return
        }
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

    // MARK: - Содержание

    /// Кнопка «Содержание»: главы, пометки, герои и поиск. Прошлый поиск остаётся, только если из него ушли смотреть найденное место
    private func openContents() {
        if !returnsToSearch { searchQuery = "" }
        returnsToSearch = false
        isShowingContents = true
    }

    /// «Найти» у выделенного — сразу найденное в книге
    func search(_ text: String) {
        searchQuery = text
        isShowingContents = true
    }

    var contents: some View {
        ReaderContentsSheet(book: book, chapters: chapters, numbering: numbering, currentChapter: chapterIndex,
                            position: max(book.furthest, book.position), isPaged: style.layout == .pages,
                            tab: $contentsTab, query: $searchQuery, names: $bookNames,
                            onChapter: { go(to: $0) },
                            onMark: { paragraph, location in pendingMarksAction = { open(paragraph, location: location) } },
                            onSketch: { id in pendingMarksAction = { openSketch(id) } },
                            onPlace: jump,
                            onResult: { result in
                                returnsToSearch = true
                                jump(to: result)
                            },
                            onPageSearch: { mark.pageQuery = $0 })
            .appThemedColorScheme()
    }

    // MARK: - Нижняя панель

    /// Место в книге и четыре кнопки: Содержание, Слушать, Режим, Вид (макет — design/stream-reader-menu)
    var bottomBar: some View {
        let total = max(book.paragraphCount, 1)
        let fraction = barDrag ?? min(Double(book.position) / Double(total), 1)
        return VStack(spacing: 10) {
            HStack(spacing: 12) {
                ScrubSlider(value: fraction, tint: style.text.opacity(0.7), onMove: { barDrag = $0 }) { value in
                    barDrag = nil
                    guard let value else { return }
                    glance = nil
                    open(min(Int(value * Double(total)), total - 1))
                }
                .accessibilityLabel("Место в книге")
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
            HStack(alignment: .top, spacing: 0) {
                Button(action: openContents) { barLabel("list.bullet", String(localized: "Содержание")) }
                    .buttonStyle(.plain)
                // Выпуск без озвучки (AppScope) — без кнопки
                if AppScope.hasVoice { listenButton }
                readingModeMenu
                Button { isShowingLook = true } label: { barLabel("textformat.size", String(localized: "Вид")) }
                    .buttonStyle(.plain)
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
                style.background.padding(.bottom, -Self.barTail)
                    .overlay(alignment: .top) { Rectangle().fill(style.text).frame(height: 1.5) }
            } else {
                style.background.padding(.bottom, -Self.barTail).shadow(color: .black.opacity(0.12), radius: 6, y: -2)
            }
        }
    }

    /// Фон нижней панели — до края экрана, под полоску «Домой»: ignoresSafeArea здесь не срабатывал,
    /// и в «Прокрутке» под панелью виднелась строка книги
    private static let barTail: CGFloat = 60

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

    /// «Слушать» — чтение начинается сразу, над панелью появляется мини-плеер (нажатие на него — плеер); «Стоп» убирает его
    private var listenButton: some View {
        let isOn = showsMiniPlayer
        return Button {
            if isOn { stopListening() } else { startListening() }
        } label: {
            barLabel(isOn ? "stop.circle.fill" : "play.circle.fill", isOn ? String(localized: "Стоп") : String(localized: "Слушать"),
                     size: 24, color: isOn && !AppDesign.isSketch ? Color.brandTint : nil)
        }
        .buttonStyle(.plain)
    }

    /// Кнопка нижней панели: значок и подпись под ним. Значки одной высоты — подписи в одну линию
    private func barLabel(_ icon: String, _ title: String, size: CGFloat = 21, color: Color? = nil) -> some View {
        VStack(spacing: 4) {
            // Место — по самому высокому значку (он растёт с крупным текстом iPhone), сам значок — посередине
            Image(systemName: "book.pages")
                .scaledFont(size: 21)
                .hidden()
                .frame(minHeight: 27)
                .overlay { Image(systemName: icon).scaledFont(size: size).fixedSize() }
            Text(title)
                .scaledFont(size: 12, weight: .medium)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                // Как у вкладок iPhone: иначе при крупном тексте «Вид» вырастает, а «Содержание» ужимается
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
        .foregroundColor(color ?? style.text.opacity(0.85))
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, minHeight: 46)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    /// Кнопка режима чтения: значок — текущий режим. Автопрокрутка — с открытой страницы, быстрое чтение — окно «с какого места»
    private var readingModeMenu: some View {
        LXMenu {
            LXMenuPicker(title: String(localized: "Режим"), selection: layoutBinding, options: ReaderLayout.allCases) { layout in
                Label(layout.title, systemImage: layout.icon)
            }
            Section {
                Button(action: startAutoScroll) {
                    Label("Автопрокрутка", systemImage: "play.square")
                }
                Button { isChoosingRSVP = true } label: {
                    Label("Быстрое чтение", systemImage: "hare")
                }
                Button { isShowingAmbient = true } label: {
                    Label("Фоновые звуки", systemImage: AmbientPlayer.shared.isPlaying ? "speaker.wave.2" : "cloud.rain")
                }
            }
        } label: {
            barLabel(style.layout.icon, String(localized: "Режим"))
        }
        // Меню открывается вверх: без этого iPhone поставил бы пункты в обратном порядке
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityValue(style.layout.title)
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
}

/// Закладка в шапке: одно нажатие ставит её на открытое место, второе снимает; закрашена — здесь уже есть закладка.
/// Отдельно от шапки: место на странице меняется при листании, и перерисовывается только кнопка
private struct ReaderBookmarkButton: View {
    let color: Color
    let current: () -> BookBookmark?
    let action: () -> Void

    var body: some View {
        let isOn = current() != nil
        Button(action: action) {
            Image(systemName: isOn ? "bookmark.fill" : "bookmark")
                .scaledFont(size: 21)
                .foregroundColor(color)
                .frame(minWidth: 30, minHeight: 34)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(isOn ? "Убрать закладку" : "Добавить закладку")
    }
}

/// Только что поставили закладку — несколько секунд под ней можно нажать «Добавить заметку»
struct ReaderBookmarkHint: View {
    let text: Color
    let background: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Добавить заметку", systemImage: "square.and.pencil")
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(background)
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
                .background(text.opacity(0.9), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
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
                // Плотное: полоска тонкая, строки книги под ней мешали бы читать подпись
                .glassSurface(.thick, in: Capsule(), tint: tint, tintIsDark: tintIsDark)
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
