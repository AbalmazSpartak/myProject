import SwiftUI
import SwiftData
import PencilKit
import UniformTypeIdentifiers

/// Слово, на которое нажали в книге, и предложение вокруг него
struct TappedWord: Identifiable {
    let id = UUID()
    let word: String
    let sentence: String
    /// Где слово в предложении — для словарной формы
    let range: Range<String.Index>
    /// То же место в переводе книги, если перевод добавлен
    var passage: BookPassage?
    /// Абзац главы и начало слова в нём (UTF-16) — для «Читать вслух отсюда»
    var paragraph = 0
    var location = 0
    /// Пример для карточки: разумный кусок абзаца вокруг слова (BookExample); читатель может его расширить
    var example: BookExample.Draft?
}

/// Заглянули в другое место книги — к пометке, герою, найденному: где остановились до этого. Ушли, не перелистнув, — вернуть как было
struct Glance {
    private let position: Int
    private let furthest: Int
    private let date: Date?
    /// Приложение свернули: место, которое смотрели
    private var seen: Int?

    init(from book: Book) {
        position = book.position
        furthest = book.furthest
        date = book.lastOpenedAt
    }

    func restore(_ book: Book) {
        book.position = position
        book.furthest = furthest
        book.lastOpenedAt = date
    }

    /// Свернули приложение — iPhone может закрыть его насовсем: в книге уже прежнее место. Вернулись — снова то, которое смотрели
    mutating func appIsActive(_ isActive: Bool, _ book: Book) {
        if isActive {
            if let seen { book.position = seen }
            seen = nil
        } else if seen == nil {
            seen = book.position
            restore(book)
        }
    }
}

/// Читалка: глава прокручивается, нажатие на слово — перевод; место чтения запоминается
struct BookReaderView: View {
    @Environment(\.dismiss) var dismiss
    @Environment(\.modelContext) var modelContext
    @Bindable var book: Book
    /// Открыта кнопкой «Слушать»: сразу плеер, голос прогревается, звук — по ▶️
    var listensOnOpen = false
    /// «Слушать с этой главы»: книга открывается с начала этой главы (номер с нуля)
    var listenFromChapter: Int?
    /// С какого места главы listenFromChapter (доля текста, пришла из записи LibriVox); nil — с начала главы
    var listenFromFraction: Double?
    /// Открыть плеер живого голоса (из «Аудио» или со страницы книги), а не озвучку текста
    var opensLive = false
    /// Открыть текст на этом месте: главу, пометку, героя или найденное поиском на странице книги
    var opensAt: BookPlace?
    @State private var didSetUpListening = false
    @State var livePlayer = LiveAudioPlayer.shared
    @State var transcriber = LiveTranscriber.shared
    @State private var liveDownloader = LiveAudioDownloader.shared
    /// Разметка главы записи, которую сейчас слушают: когда чтец произносит каждое слово текста
    @State var liveMarks: [LiveAlignment.Mark] = []
    /// Экран слушания поверх читалки; таймер сна
    @State var isShowingPlayer = false
    /// Высота нижнего слоя (мини-плеер и нижняя панель): на столько панель выделения поднимается над ним
    @State private var bottomOverlayHeight: CGFloat = 0
    /// Высоты мини-плеера и нижней строки по отдельности (последние ненулевые): отступ прокрутки от них не прыгает, когда строка прячется
    @State private var miniPlayerHeight: CGFloat = 0
    @State private var bottomBarHeight: CGFloat = 0
    /// Выделен текст (панель выделения на экране) — кот прячется
    @State private var isSelectingText = false
    /// Перешли в следующую главу — кот радуется
    @State private var catCelebrate = 0
    @AppStorage(CatHouseView.enabledKey) private var showsCat = true
    @State var sleep = SleepTimer.off
    @State var sleepEndsAt: Date?
    @State var sleepTask: Task<Void, Never>?
    /// Нижняя панель: пока двигают ползунок книги — его значение
    @State var barDrag: Double?
    @Environment(\.colorScheme) var systemScheme

    @State var chapters: [BookChapter] = []
    /// Картинки книги (схемы и таблицы со сканов PDF) и та, что открыта крупно
    @State var figures = ReaderFigures.none
    @State var openedFigure: ReaderFigureItem?
    /// Номера глав для показа в шапке и оглавлении (считаются один раз на набор глав)
    @State var numbering = ChapterNumbering(titles: [])
    /// Заглянули в другое место со страницы книги; nil — читают отсюда (перелистнули, слушают)
    @State var glance: Glance?
    @Environment(\.scenePhase) private var scenePhase
    /// С какого абзаца книги начинается каждая глава
    @State var chapterStarts: [Int] = []
    @State var chapterIndex = 0
    /// Живой голос LibriVox из меню «Голос»: открыт ли его плеер и с какой главы записи
    /// Какой плеер поверх читалки: озвучка текста или запись LibriVox — меняется на месте при выборе голоса
    @State var playerVoice = PlayerVoice.neural
    enum PlayerVoice { case neural, live }
    /// Вошли «Слушать»: «вниз» в плеере — сразу к странице книги; после «Текст» — просто скрыть плеер
    @State private var closesToBook = false
    @State var liveSection: Int?
    /// Доля главы, прочитанная нейроголосом, — запись встаёт примерно туда же
    @State var liveFraction: Double?
    /// Точная секунда записи по разметке подсветки (начало предложения, где остановился нейроголос); nil — по доле
    @State var liveTime: Double?
    /// С какого символа начать нейроголос в абзаце (пришли от диктора по разметке — с начала предложения)
    @State var pendingStart: (paragraph: Int, offset: Int)?
    /// Другой чтец, а у нынешнего есть скачанные главы — спрашиваем
    @State var pendingLiveRecording: LibriVox.Audiobook?
    /// Абзац, с которого открыть главу
    @State var startParagraph = 0
    /// Главы, где каждое слово — ссылка на перевод, и их страницы. Готовятся один раз, соседние — заранее:
    /// разбор на каждой перерисовке давал рывки при прокрутке, а при переходе в другую главу была загрузка
    @State private var chapterCache = ReaderChapterCache()
    /// Растёт, когда открытая глава собрана (или пересобрана), — по нему читалка перерисовывается
    @State private var linkedVersion = 0
    /// Статусы слов в тексте устарели (закрыли карточку слова) — глава пересобирается, а на экране пока прежняя
    @State private var statusVersion = 0
    /// Глава, открытая листанием назад, — открывается на последней странице
    @State private var opensAtEndOf: Int?
    /// Читалку закрывают (кнопкой или свайпом от края) — тема уже приложения
    @State var isLeaving = false
    @State private var tappedWord: TappedWord?
    /// Не английская книга: нажатие на слово — толкование из словаря iPhone
    @State private var definedWord: DefinedWord?
    /// Язык книги — определяется при открытии
    @State var language = BookLanguage.english
    @State var isShowingContents = false
    /// Окно «Главы» открыли из плеера — в нём переключатель «Главы | Озвучка» (PlayerVoicesView)
    @State var contentsFromPlayer = false
    @State var contentsTab = ReaderContentsTab.chapters
    /// Что сделать, когда окно «Главы» закроется (живой голос: плеер записи и вопрос «Сменить чтеца?» — после окна)
    @State var pendingContentsAction: (() -> Void)?
    /// Заметка к выделенному месту: фраза уже выбрана, ждём описание
    struct NoteDraft { let text: String; let paragraph: Int; let range: NSRange }
    /// Рукописная заметка: новая (id новый) или сохранённая; абзац — от начала книги
    struct SketchDraft: Identifiable {
        var id = UUID()
        let paragraph: Int
        let location: Int
        let quote: String
        var drawing: Data?
        var isSaved = false
    }
    @State var notes: [BookNote] = []
    @State var noteDraft: NoteDraft?
    @State var noteText = ""
    @State var noteColor = NoteColor.yellow
    /// Рисунки поверх текста и рукописные заметки книги
    @State var bookInk = BookInk()
    /// Рисование на страницах: инструменты, «Отменить» / «Повторить»
    @State var inkController = InkController()
    /// Открытый лист рукописной заметки
    @State var sketchDraft: SketchDraft?
    /// «Скрыть рисунки» из меню: страницы без рисунков и значков рукописных заметок
    @AppStorage("ink_hidden") var inkHidden = false
    /// «Закладки и заметки»: переход к месту или открыть лист — после того, как шторка закрылась
    @State private var pendingMarksAction: (() -> Void)?
    /// «Меню чтения» — лист снизу; что открывает другой экран, делается после его закрытия
    @State var isShowingMenu = false
    @State var pendingMenuAction: (() -> Void)?
    @State var isShowingDictionary = false
    @State var isShowingAppearance = false
    @State var isShowingSettings = false
    @State var isShowingSearch = false
    /// «Герои и места»: имена по всей книге считаются один раз при первом открытии
    @State var isShowingNames = false
    @State var bookNames: [BookName]?
    /// Из шторки имён — «все места»: поиск открывается, когда шторка закрылась
    @State private var pendingSearch: String?
    /// Запрос поиска остаётся до закрытия книги — снова открыли поиск, а там прежние результаты
    @State var searchQuery = ""
    /// Место, найденное поиском, — подсвечено несколько секунд
    @State var mark = ReaderMark()

    /// Перевод книги, добавленный пользователем: абзацы подряд и какие из них под каким абзацем книги
    @State var translationParagraphs: [String] = []
    @State var alignment: BookAlignment?
    /// Перевод абзацев открытой главы; nil — у абзаца своего перевода нет
    @State var chapterTranslations: [String?] = []
    /// Перевод заменили — глава собирается заново
    @State var translationVersion = 0
    @AppStorage(ReaderSettings.parallelKey) var showsParallel = true
    @State var isImportingTranslation = false
    @State var isAligning = false
    @State var translationError: String?
    @State var isConfirmingTranslationRemoval = false
    @State var isShowingPageTranslation = false
    /// Абзацы открытой страницы — для «Перевод страницы»; в объекте, а не в @State: листание не перерисовывает читалку
    @State var pageParagraphs = PageParagraphs()

    /// Закладки: абзацы от начала книги
    @State var bookmarks: [BookBookmark] = []
    @State var isShowingBookmarks = false
    @State var isAddingBookmark = false
    @State var bookmarkNote = ""
    /// «Начать книгу с этого места»: подтверждение; версия растёт, когда начало убрали, — глава собирается заново
    @State private var isConfirmingTrim = false
    @State var contentVersion = 0
    /// Шапка спрятана: при чтении — тонкая строка с названием главы
    @State var isChromeHidden = false

    /// Оформление — снимок настроек: обновляется после шторки «Оформление»
    @State var style = ReaderStyle.current()
    @State var recorder = AudiobookRecorder.shared
    /// Чтение вслух
    @State var speech = ReaderSpeech()
    /// Глава дочитана вслух — следующую начать читать, как только она готова
    @State var continuesReading = false
    /// Автопрокрутка: капсула внизу, страницы листаются сами, экран не гаснет
    @State var autoScroll = ReaderAutoScroll()
    /// Панель «Фоновые звуки» открыта
    @State var isShowingAmbient = false
    /// Окно «Начать чтение RSVP» (быстрое чтение) открыто
    @State var isChoosingRSVP = false
    @AppStorage(ReaderSpeech.speedKey) var speechSpeed = 1.0

    nonisolated static let wordScheme = "wlword"

    var isEnglish: Bool { language == BookLanguage.english }

    /// Нижний отступ прокрутки: строка и плеер (если виден) — всегда, спрятана строка сейчас или нет
    private var scrollBottomInset: CGFloat {
        let playerShown = !isShowingPlayer && (speech.isPlaying || speech.isPreparing || speech.paragraph != nil)
        return bottomBarHeight + (playerShown ? miniPlayerHeight : 0)
    }

    var chapter: BookChapter? {
        chapters.indices.contains(chapterIndex) ? chapters[chapterIndex] : nil
    }

    /// Открытая глава со ссылками на слова; nil — ещё собирается
    private var linkedParagraphs: [AttributedString]? {
        _ = linkedVersion
        return chapterCache.linked(chapterIndex)
    }

    /// Страницы открытой главы, если уже поделены, и с какой начать
    private var readyPages: (pages: [[ReaderPaginator.Segment]], page: Int, key: String)? {
        let key = chapterCache.pagesKey
        guard let pages = chapterCache.pages(chapterIndex, key: key), !pages.isEmpty else { return nil }
        if opensAtEndOf == chapterIndex { return (pages, pages.count - 1, key) }
        let place = chapterStarts.indices.contains(chapterIndex) ? book.position - chapterStarts[chapterIndex] : startParagraph
        return (pages, ReaderPagedText.startPage(in: pages, paragraph: place), key)
    }

    var body: some View {
        session
        // Глава готовится, когда главы загружены и при каждой смене главы
        .task(id: "\(chapters.count)-\(chapterIndex)-\(style.phonicsID)-\(themeSwitchID)-\(contentVersion)-\(statusVersion)") { await prepareChapter() }
        .sheet(item: $tappedWord, onDismiss: {
            // Слово могли добавить в словарь или отметить «Знаю» — статусы в тексте обновляем, текст при этом не пропадает
            if style.showsStatus { statusVersion += 1 }
        }) { tapped in
            WordLookupView(tapped: tapped, bookTitle: book.title, onReadFromHere: AppScope.hasVoice ? {
                tappedWord = nil
                speech.start(from: tapped.paragraph, offset: tapped.location)
            } : nil)
                .presentationDetents([.medium, .large])
                .appThemedColorScheme()
        }
        .sheet(item: $definedWord) { defined in
            SystemDefinitionView(term: defined.term)
                .ignoresSafeArea()
        }
        .fullScreenCover(item: $openedFigure) { ReaderFigureViewer(url: $0.url) }
        .sheet(isPresented: $isShowingContents, onDismiss: {
            contentsFromPlayer = false
            contentsTab = .chapters
            let action = pendingContentsAction
            pendingContentsAction = nil
            action?()
        }) { contents }
        .sheet(isPresented: $isShowingMenu, onDismiss: {
            let action = pendingMenuAction
            pendingMenuAction = nil
            action?()
        }) { readerMenu }
        .overlay {
            // Один слой для обоих плееров: выезжает и уезжает целиком, а смена голоса меняет плеер внутри без анимации —
            // текст книги под ним не мелькает. Пока книга не загрузилась — просто фон
            if isShowingPlayer {
                ZStack {
                    Color.brandBackground.ignoresSafeArea()
                    if playerVoice == .live {
                        LiveAudioPlayerView(book: book, startSection: liveSection, startFraction: liveFraction, startTime: liveTime, autoplay: false,
                                            onNeural: resumeNeural, onClose: closePlayer, onText: showText)
                            .transition(.identity)
                            // Место — только при первом показе после смены голоса: плеер, открытый снова, не перескакивает
                            .onAppear {
                                Task { @MainActor in
                                    liveSection = nil
                                    liveFraction = nil
                                    liveTime = nil
                                }
                            }
                    } else if let chapter {
                        ReaderPlayerView(book: book, chapterTitle: numbering.name(for: chapterIndex, title: chapter.title),
                                         chapterLabel: numbering.label(for: chapterIndex, title: chapter.title),
                                         chapterNumber: chapterIndex + 1, chapterCount: chapters.count,
                                         paragraphs: chapter.paragraphs, speech: speech, speed: $speechSpeed,
                                         sleep: sleep, sleepEndsAt: sleepEndsAt, onSleep: setSleep, onToggle: toggleReading,
                                         onSeek: { speech.start(from: $0) }, onChapter: playerChapter(_:),
                                         onChapters: {
                                             contentsFromPlayer = true
                                             isShowingContents = true
                                         }, onClose: closePlayer, onText: showText,
                                         language: language, onNeuralVoice: switchNeuralVoice, onLiveVoice: switchToLive)
                            .transition(.identity)
                    }
                }
                .transition(.move(edge: .bottom))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: isShowingPlayer)
        .lxDialog(String(localized: "Сменить чтеца?"), isPresented: Binding(get: { pendingLiveRecording != nil }, set: { if !$0 { pendingLiveRecording = nil } }),
                            titleVisibility: .visible, presenting: pendingLiveRecording) { audiobook in
            Button("Сменить и удалить скачанное", role: .destructive) {
                if (try? LiveAudioPlayer.shared.replaceRecording(book: book.id, with: audiobook)) != nil { openLive(audiobook) }
            }
            Button("Отмена", role: .cancel) {}
        } message: { _ in
            Text("Скачанные главы нынешнего чтеца удалятся. Новый чтец играет онлайн, скачать его можно на странице книги.")
        }
        // Нижняя панель — вместе с шапкой; поверх страницы, не сдвигая текст
        .overlay(alignment: .bottom) {
            if !isShowingPlayer, !chapters.isEmpty {
                VStack(spacing: 0) {
                    // Озвучка идёт — мини-плеер над нижней панелью: пауза, прогресс главы, скорость
                    if showsMiniPlayer {
                        miniPlayer
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if $0 > 0 { miniPlayerHeight = $0 } }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    if !isChromeHidden, !inkController.isDrawing {
                        bottomBar
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if $0 > 0 { bottomBarHeight = $0 } }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottomOverlayHeight = $0 }
            } else {
                Color.clear.frame(width: 0, height: 0)
                    .onAppear { bottomOverlayHeight = 0 }
            }
        }
        // Кот в домике: справа внизу, над нижней панелью и мини-плеером
        .overlay(alignment: .bottomTrailing) {
            if AppScope.hasCat, showsCat, !chapters.isEmpty {
                CatHouseView(width: 80, celebrate: catCelebrate,
                             isTucked: isShowingPlayer || isSelectingText || inkController.isDrawing)
                    .padding(.trailing, 4)
                    .padding(.bottom, bottomOverlayHeight)
                    .animation(.easeInOut(duration: 0.25), value: bottomOverlayHeight)
            }
        }
        .onChange(of: chapterIndex) { old, new in
            if new == old + 1 { catCelebrate += 1 }
        }
        // Автопрокрутка — капсула над нижней строкой страницы и над мини-плеером
        .modifier(ReaderAutoScrollHost(autoScroll: autoScroll, color: style.text, isHidden: isShowingPlayer,
                                       bottom: max(style.layout == .pages ? style.page.bottom : 12, bottomOverlayHeight) + 6,
                                       isVoicePlaying: speech.isPlaying || livePlayer.isPlaying))
        // Фоновые звуки: панель из меню «Режим чтения»; под голос — тише
        .modifier(ReaderAmbientHost(isShowing: $isShowingAmbient, isVoicePlaying: speech.isPlaying || livePlayer.isPlaying))
        // Быстрое чтение: окно «с какого места», потом экран со словами
        .modifier(ReaderRSVPHost(isChoosing: $isChoosingRSVP, book: book, chapters: chapters, numbering: numbering, chapterIndex: chapterIndex,
                                 pageParagraph: rsvpPageParagraph, style: style, figures: figures, language: speech.language,
                                 onOpen: prepareRSVP))
        .overlay(alignment: .bottom) {
            if !mark.pageQuery.isEmpty {
                Button { mark.pageQuery = "" } label: {
                    Label("Подсвечено: «\(mark.pageQuery)»", systemImage: "xmark.circle.fill")
                        .scaledFont(size: 13, weight: .medium)
                        .foregroundColor(style.text)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(style.text.opacity(0.14)))
                }
                .padding(.bottom, isChromeHidden ? 44 : 150)
            }
        }
        .sheet(isPresented: $isShowingNames, onDismiss: {
            if let query = pendingSearch {
                pendingSearch = nil
                searchQuery = query
                isShowingSearch = true
            }
        }) {
            BookNamesView(chapters: chapters, position: max(book.furthest, book.position), names: $bookNames,
                          onSelect: { mention in
                              jump(to: BookSearchResult(id: 0, chapter: mention.chapter, paragraph: mention.paragraph,
                                                        range: mention.range, snippet: AttributedString()))
                          },
                          onSearch: { query in
                              pendingSearch = query
                              isShowingNames = false
                          })
                .appThemedColorScheme()
        }
        .sheet(isPresented: $isShowingSearch) {
            BookSearchView(chapters: chapters, query: $searchQuery, isPaged: style.layout == .pages, onSelect: jump,
                           onPageSearch: { mark.pageQuery = $0 })
                .appThemedColorScheme()
        }
        .sheet(isPresented: $isShowingAppearance, onDismiss: { style = .current(book: book.id) }) {
            ReaderAppearanceSheet(onChange: { style = .current(book: book.id) })
                .presentationDetents(Self.panelDetents)
                .presentationBackgroundInteraction(.enabled(upThrough: Self.panelBrowseDetent))
                .presentationContentInteraction(.scrolls)
                .appThemedColorScheme()
        }
        .sheet(isPresented: $isShowingSettings, onDismiss: { style = .current(book: book.id) }) {
            ReaderSettingsSheet(onChange: { style = .current(book: book.id) })
                .presentationDetents(Self.panelDetents)
                .presentationBackgroundInteraction(.enabled(upThrough: Self.panelBrowseDetent))
                .presentationContentInteraction(.scrolls)
                .presentationDragIndicator(.visible)
                .appThemedColorScheme()
        }
        .sheet(isPresented: $isShowingDictionary) {
            BookDictionaryView(book: book)
                .appThemedColorScheme()
        }
        .sheet(isPresented: $isShowingBookmarks, onDismiss: {
            // В шторке могли удалить или поправить отметки — читалка берёт их из книги заново
            bookmarks = book.bookmarks
            notes = book.notes
            bookInk = book.ink
            let action = pendingMarksAction
            pendingMarksAction = nil
            action?()
        }) {
            BookMarksSheet(book: book, chapters: chapters,
                           onOpen: { paragraph, location in pendingMarksAction = { open(paragraph, location: location) } },
                           onOpenSketch: { id in pendingMarksAction = { openSketch(id) } })
                .appThemedColorScheme()
        }
        .sheet(item: $sketchDraft, onDismiss: {
            let action = pendingMarksAction
            pendingMarksAction = nil
            action?()
        }) { draft in
            SketchEditorSheet(quote: draft.quote, initial: draft.drawing, place: sketchPlace(draft.paragraph),
                              onSave: { saveSketch(draft, drawing: $0) },
                              onDelete: draft.isSaved ? { deleteSketch(draft.id) } : nil,
                              onGoTo: draft.isSaved ? { pendingMarksAction = { open(draft.paragraph, location: draft.location) } } : nil)
                .appThemedColorScheme()
        }
        // Перешли на прокрутку — рисование только на страницах
        .onChange(of: style.layout == .pages) { _, isPages in if !isPages { finishDrawing() } }
        .sheet(isPresented: Binding(get: { noteDraft != nil }, set: { if !$0 { noteDraft = nil } })) {
            NoteEditorSheet(title: String(localized: "Заметка"), quote: noteDraft?.text ?? "", text: $noteText, color: $noteColor, onSave: saveNote)
                .appThemedColorScheme()
        }
        .lxAlert(String(localized: "Закладка"), isPresented: $isAddingBookmark) {
            TextField("Заметка (можно пусто)", text: $bookmarkNote)
            Button("Отмена", role: .cancel) {}
            Button("Добавить", action: addBookmark)
        } message: {
            Text("На этом месте книги. Заметка — например, «вернуться сюда».")
        }
        .sheet(isPresented: $isShowingPageTranslation) {
            PageTranslationView(items: pageTranslationItems, onShift: shiftTranslation)
                .presentationDetents([.medium, .large])
                .appThemedColorScheme()
        }
        .fileImporter(isPresented: $isImportingTranslation, allowedContentTypes: UTType.bookFiles) { result in
            if case .success(let url) = result {
                Task { await importTranslation(url) }
            }
        }
        .overlay {
            if isAligning {
                ProgressView("Сопоставляю перевод…")
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .lxAlert(String(localized: "Не получилось"), isPresented: Binding(get: { translationError != nil }, set: { if !$0 { translationError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(translationError ?? "")
        }
        .lxAlert(String(localized: "Начать книгу с этого места?"), isPresented: $isConfirmingTrim) {
            Button("Отмена", role: .cancel) {}
            Button("Убрать начало", role: .destructive, action: trimBeforeCurrentPosition)
        } message: {
            Text("Всё, что стоит до открытой страницы (абзацев: \(book.position)) — обложка, оглавление, служебные строки, — будет убрано из книги. Вернуть можно, добавив книгу заново.")
        }
        .lxAlert(String(localized: "Убрать перевод?"), isPresented: $isConfirmingTranslationRemoval) {
            Button("Отмена", role: .cancel) {}
            Button("Убрать", role: .destructive, action: removeTranslation)
        } message: {
            Text("Книга останется, исчезнет только перевод. Его можно добавить снова.")
        }
        // «Стекло»: панели читалки (выделение, перевод, автопрокрутка) берут тон стекла от страницы книги
        .environment(\.glassPageTone, AppDesign.isGlass ? GlassPageTone(color: style.background, isDark: pageIsDark) : nil)
    }

    /// Страница книги и её жизнь: открытие, место чтения, голос, закрытие.
    /// Окна, плеер и панели — в body, шапка и текст — в page: одним выражением это слишком долго для компилятора
    private var session: some View {
        page
        // Шрифт книги (EPUB) знает только читалка этой книги — подставляем его до первой разбивки на страницы
        .onAppear { style = .current(book: book.id) }
        .onAppear(perform: setUpListening)
        // Ход добавления книги читалка показывает в своей шапке, у ▶ — общая капсула вверху экрана прячется
        .bookImportHost()
        .task {
            // Выражения базы для окна слова разбираются заранее, в фоне: первое нажатие на слово их уже не ждёт
            Task.detached(priority: .utility) { _ = BookPhrases.bundled.count }
            await open()
            speech.onChapterEnd = {
                // Таймер сна «в конце главы» — дальше не читаем
                if sleep == .chapterEnd {
                    setSleep(.off)
                    speech.stop()
                    return
                }
                guard chapterIndex + 1 < chapters.count else { speech.stop(); return }
                continuesReading = true
                startParagraph = 0
                chapterIndex += 1
                book.position = chapterStarts[chapterIndex]
                book.furthest = max(book.furthest, book.position)
            }
        }
        // Диктор читает — подсветка слова в тексте, текст листается за ним (и переходит на следующую главу вместе с записью)
        .onChange(of: livePlayer.time) { _, time in followRecording(at: time) }
        .onChange(of: livePlayer.section) { _, _ in loadLiveMarks() }
        .onChange(of: transcriber.finished) { _, _ in loadLiveMarks() }
        // Глава докачалась, пока её слушают, — готовим подсветку
        .onChange(of: liveDownloader.job?.done) { _, _ in loadLiveMarks() }
        .onChange(of: playerVoice) { _, voice in
            if voice == .live { loadLiveMarks() } else { liveMarks = [] }
        }
        // Место чтения — по абзацу, который читает голос: под плеером текст не виден и прокруткой место не запоминается
        .onChange(of: speech.paragraph) { _, _ in rememberSpeechPlace() }
        .onDisappear {
            // «Вы остановились здесь» на странице книги — когда закрыли, а не когда открыли
            book.lastOpenedAt = Date()
            // Вышли из книги посреди рисования — нарисованное сохраняем
            if inkController.isDrawing {
                inkController.flush()
                inkController.isDrawing = false
            }
            sleepTask?.cancel()
            // Вышли из плеера или посреди чтения вслух — место озвучки; на паузе в тексте место уже по прокрутке
            if isShowingPlayer || speech.isPlaying { rememberSpeechPlace() }
            // Со страницы книги только заглянули в другое место — читать дальше оттуда, где остановились
            glance?.restore(book)
            speech.stop()
            if autoScroll.isRunning { UIApplication.shared.isIdleTimerDisabled = false }
            autoScroll.stop()
            // Фоновые звуки играют только в книге
            if AmbientPlayer.shared.isPlaying { AmbientPlayer.shared.pause() }
            // Вышли из книги — диктор тоже замолкает, как и нейроголос: звука, которым нечем управлять, не остаётся
            if livePlayer.isCurrent(book.id) { livePlayer.pause() }
        }
        .onChange(of: scenePhase) { _, phase in
            guard glance != nil, phase != .inactive else { return }
            glance?.appIsActive(phase == .active, book)
            // Сразу на диск: закрытое в фоне приложение само уже не сохранит
            if phase == .background { modelContext.saveReporting() }
        }
        .onChange(of: speechSpeed) { _, _ in
            speech.speedChanged()
            warmUpSpeech()
        }
        // Открыли плеер — первые фразы готовятся заранее
        .onChange(of: isShowingPlayer) { _, shown in if shown { warmUpSpeech() } }
        // Голос сменился сам (Kokoro не успевает) — коротко говорим об этом
        .overlay(alignment: .bottom) {
            if let notice = speech.notice {
                Text(notice)
                    .scaledFont(size: 14)
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 20)
                    .padding(.bottom, 40)
                    .onTapGesture { speech.notice = nil }
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut, value: speech.notice)
        .task(id: speech.notice) {
            guard speech.notice != nil else { return }
            try? await Task.sleep(for: .seconds(6))
            speech.notice = nil
        }
    }

    /// Шапка и текст главы
    private var page: some View {
        VStack(spacing: 0) {
            // Место под шапку — всегда одной высоты: свёрнута она или нет, текст не перекрывается и страница не прыгает
            ZStack {
                if inkController.isDrawing {
                    InkDrawingHeader(controller: inkController, textColor: style.text, onDone: finishDrawing)
                        .transition(.opacity)
                } else if isChromeHidden {
                    compactTitle
                        .transition(.opacity)
                } else {
                    header
                        .transition(.opacity)
                }
            }
            .frame(height: Self.barHeight)
            if AppDesign.isSketch {
                // «Скетч»: линия под шапкой потолще и в цвет текста страницы — как линия над нижней панелью
                Rectangle().fill(style.text.opacity(isChromeHidden ? 0 : 0.55)).frame(height: NewStyle.lineWidth)
            } else {
                // «Стекло»: у капсул шапки свой край — линии нет, но место под неё то же, текст не сдвигается
                Divider().opacity(isChromeHidden || AppDesign.isGlass ? 0 : 0.4)
            }
            if let linkedParagraphs, style.layout == .pages, let chapter {
                ReaderPagedText(
                    chapterID: chapterIndex,
                    paragraphs: linkedParagraphs,
                    plainParagraphs: chapter.paragraphs,
                    readerFont: style.typeface,
                    fontSize: style.fontSize,
                    textColor: style.text,
                    lineSpacing: style.lineSpacing,
                    paragraphStyle: style.paragraph,
                    pageSetup: style.page,
                    bookFraction: { paragraph in
                        guard book.paragraphCount > 0, chapterStarts.indices.contains(chapterIndex) else { return 0 }
                        return min(1, Double(chapterStarts[chapterIndex] + paragraph) / Double(book.paragraphCount))
                    },
                    startParagraph: startParagraph,
                    hasPrevious: chapterIndex > 0,
                    hasNext: chapterIndex + 1 < chapters.count,
                    curl: style.pageTurn == .curl,
                    animated: style.pageTurn != .instant,
                    background: style.background,
                    speech: speech,
                    mark: mark,
                    bookTitle: book.title,
                    language: language,
                    onVisible: rememberVisiblePlace,
                    onPageParagraphs: { pageParagraphs.range = $0 },
                    passage: bookPassage,
                    bookmarked: chapterBookmarks,
                    onBackgroundTap: toggleChrome,
                    onPageTurn: {
                        glance = nil
                        setChromeHidden(true)
                    },
                    onTap: handleTap,
                    onSelectionStart: { setChromeHidden(true) },
                    onSelectionChange: { isSelectingText = $0 },
                    onNote: { text, paragraph, range in
                        guard chapterStarts.indices.contains(chapterIndex) else { return }
                        noteText = ""
                        noteColor = .last
                        noteDraft = NoteDraft(text: text, paragraph: chapterStarts[chapterIndex] + paragraph, range: range)
                    },
                    onHighlight: { text, paragraph, range, color, style in
                        applyHighlight(text: text, paragraph: paragraph, range: range, color: color, style: style)
                    },
                    onRemoveHighlight: { removeHighlight(paragraph: $0, range: $1) },
                    onSearch: { query in
                        searchQuery = query
                        isShowingSearch = true
                    },
                    noted: chapterNotedRanges,
                    onPrevious: { go(to: chapterIndex - 1, atEnd: true) },
                    onNext: { go(to: chapterIndex + 1) },
                    bottomInset: bottomOverlayHeight,
                    ink: inkHidden ? [] : chapterInk,
                    sketches: inkHidden ? [] : chapterSketches,
                    isDrawing: inkController.isDrawing,
                    inkController: inkController,
                    onInkChange: replaceInk,
                    onSketch: { text, paragraph, range in newSketch(text: text, paragraph: paragraph, location: range.location) },
                    onOpenSketch: openSketch,
                    chapterCache: chapterCache,
                    linkedVersion: linkedVersion,
                    startsAtEnd: opensAtEndOf == chapterIndex,
                    plainChapter: { chapters.indices.contains($0) ? chapters[$0].paragraphs : nil },
                    figures: figures,
                    onFigure: openFigure,
                    autoScroll: autoScroll,
                    pages: readyPages?.pages ?? [],
                    page: readyPages?.page ?? 0,
                    paginatedKey: readyPages?.key ?? ""
                )
                .equatable()
                .id("\(chapterIndex)-\(style.phonicsID)-\(themeSwitchID)-\(contentVersion)")
            } else if let linkedParagraphs {
                ReaderChapterText(
                    chapterID: chapterIndex,
                    paragraphs: linkedParagraphs,
                    font: style.typeface.font(size: style.fontSize),
                    textColor: style.text,
                    lineSpacing: style.lineSpacing,
                    startParagraph: startParagraph,
                    speech: speech,
                    mark: mark,
                    translations: showsParallel ? chapterTranslations : [],
                    translationFont: style.typeface.font(size: style.fontSize * 0.86),
                    onShiftTranslation: shiftTranslation,
                    bookmarked: chapterBookmarks,
                    onScrollDirection: { setChromeHidden($0) },
                    onVisible: {
                        glance = nil
                        rememberVisiblePlace($0)
                    },
                    onTap: handleTap,
                    plainParagraphs: chapter?.paragraphs ?? [],
                    uiFont: style.typeface.uiFont(size: style.fontSize),
                    paragraphStyle: style.paragraph,
                    bookTitle: book.title,
                    language: language,
                    passage: bookPassage,
                    onSelectionStart: {
                        isSelectingText = true
                        setChromeHidden(true)
                    },
                    onSelectionEnd: {
                        isSelectingText = false
                        setChromeHidden(false)
                    },
                    onNote: { text, paragraph, range in
                        guard chapterStarts.indices.contains(chapterIndex) else { return }
                        noteText = ""
                        noteColor = .last
                        noteDraft = NoteDraft(text: text, paragraph: chapterStarts[chapterIndex] + paragraph, range: range)
                    },
                    onSketch: { text, paragraph, range in newSketch(text: text, paragraph: paragraph, location: range.location) },
                    onHighlight: { text, paragraph, range, color, style in
                        applyHighlight(text: text, paragraph: paragraph, range: range, color: color, style: style)
                    },
                    onRemoveHighlight: { removeHighlight(paragraph: $0, range: $1) },
                    onSearch: { query in
                        searchQuery = query
                        isShowingSearch = true
                    },
                    noted: chapterNotedRanges,
                    bottomInset: scrollBottomInset,
                    panelInset: scrollBottomInset - bottomBarHeight,
                    figures: figures,
                    background: style.background,
                    onFigure: openFigure,
                    autoScroll: autoScroll,
                    onAutoScrollEnd: {
                        if chapterIndex + 1 < chapters.count { go(to: chapterIndex + 1) } else { autoScroll.stop() }
                    }
                ) {
                    chapterNavigation
                }
                .equatable()
                .id("\(chapterIndex)-\(style.phonicsID)-\(themeSwitchID)-\(showsParallel)-\(translationVersion)-\(contentVersion)-\(linkedVersion)")
            } else {
                Spacer()
                ProgressView()
                Spacer()
            }
        }
        .background(style.background.ignoresSafeArea())
        // Тёмная тема книги — светлые часы и батарея в статус-баре.
        // Тема задаётся всему окну и снимается только после ухода читалки с экрана, поэтому при выходе
        // сразу ставим тему приложения: страница книги и библиотека выезжают уже в своей теме, без перерисовки
        .preferredColorScheme(isLeaving ? AppTheme.colorScheme : style.colorScheme)
        .background(BackSwipeWatcher(onBegin: { isLeaving = true }, onCancel: { isLeaving = false }))
        .readableColumn(PadLayout.readerWidth)
    }

    // MARK: - Логика

    /// Нажатие на картинку в тексте — она крупно, с увеличением пальцами
    func openFigure(_ id: Int) {
        guard let url = figures.url(id) else { return }
        openedFigure = ReaderFigureItem(id: id, url: url)
    }

    /// Главы разбираются из сохранённого JSON; открываем там, где остановились
    func open() async {
        guard chapters.isEmpty else { return }
        // JSON большой книги разбирается в фоне: экран не замирает при открытии
        let data = book.chaptersData
        let bookID = book.id
        let decoded = await Task.detached(priority: .userInitiated) { () -> ([BookChapter], String, [Int: BookFigureInfo], ChapterNumbering) in
            let list = (try? JSONDecoder().decode([BookChapter].self, from: data)) ?? []
            return (list, BookLanguage.detect(list), BookFigureStore.info(book: bookID), ChapterNumbering(chapters: list))
        }.value
        guard chapters.isEmpty else { return }
        // Картинки — раньше глав: первые страницы делятся уже с ними
        figures = decoded.2.isEmpty ? .none : ReaderFigures(book: bookID, info: decoded.2)
        chapters = decoded.0
        numbering = decoded.3
        // Язык, выбранный в «Изменить книгу», важнее определённого по тексту
        language = book.language.isEmpty ? decoded.1 : book.language
        speech.language = isEnglish ? nil : language
        // Запуск в режиме «Чтение» загрузит Kokoro заранее, только если последняя книга английская
        UserDefaults.standard.set(language, forKey: KokoroML.lastBookLanguageKey)
        speech.preloadVoice()
        // Слова при нажатии озвучивает модель на процессоре — загружаем её сейчас, а не при первом нажатии
        if isEnglish { NeuralVoice.shared.warmUpForWords() }
        var start = 0
        chapterStarts = chapters.map { chapter in
            defer { start += chapter.paragraphs.count }
            return start
        }
        loadTranslation()
        bookmarks = book.bookmarks
        notes = book.notes
        bookInk = book.ink
        if let target = listenFromChapter, chapterStarts.indices.contains(target) {
            let local = listenFromFraction.map { AudioPlaceMatch.paragraph(fraction: $0, paragraphs: chapters[target].paragraphs) } ?? 0
            book.position = chapterStarts[target] + local
        }
        // «Слушать» нейроголосом — всегда с места, где голос остановился, даже если потом листали дальше глазами
        if listensOnOpen, AppScope.hasVoice, listenFromChapter == nil, !opensLive, !LiveAudioStore.prefersLive(book: book.id),
           let place = Self.speechPlace(book: book.id), place < chapterStarts.last.map({ $0 + (chapters.last?.paragraphs.count ?? 0) }) ?? 0 {
            book.position = place
        }
        // Выбрали место на странице книги — открываем его, а не то, где остановились
        if let opensAt {
            if opensAt.isGlance { glance = Glance(from: book) }
            book.position = min(max(opensAt.paragraph, 0), max(start - 1, 0))
        }
        let position = book.position
        chapterIndex = chapterStarts.lastIndex { $0 <= position } ?? 0
        startParagraph = position - (chapterStarts.indices.contains(chapterIndex) ? chapterStarts[chapterIndex] : 0)
        if let opensAt { mark.show(paragraph: startParagraph, range: opensAt.range) }
        book.lastOpenedAt = Date()
        DailyReminder.rememberBook(book.title)
    }

    /// Вошли послушать: плеер — сразу, до загрузки книги (текст не мелькает). Живой голос — если открыли его
    /// («Аудио», карточка «Живой голос») или книгу в прошлый раз слушали им («Слушать» — с места, где остановились)
    private func setUpListening() {
        // Выпуск-читалка (AppScope): озвучки нет — «Слушать» из виджета или Siri просто открывает книгу
        guard listensOnOpen, AppScope.hasVoice, !didSetUpListening else { return }
        didSetUpListening = true
        if opensLive {
            playerVoice = .live
        } else if listenFromChapter == nil, LiveAudioStore.prefersLive(book: book.id) {
            // Книгу слушали диктором — его плеер на месте, где остановились; играет по ▶️
            playerVoice = .live
        }
        closesToBook = true
        isShowingPlayer = true
    }

    /// Верхний видимый абзац — место чтения (прямо в книгу: у читалки нет состояния, которое менялось бы при прокрутке).
    /// Пока голос читает, место — его: текст листается за голосом, и сверху виден ещё хвост прошлого абзаца — место уезжало на абзац выше.
    /// На паузе листают сами — место снова по тексту.
    /// Под плеером текст не виден — его «верхний абзац» тоже не место: при «Слушать» страница открывается с начала той,
    /// где лежит абзац, и место отъезжало к её первому абзацу ещё до ▶️
    private func rememberVisiblePlace(_ paragraph: Int) {
        // Перелистнули — глава, открытая с конца, дальше открывается по месту чтения
        opensAtEndOf = nil
        guard chapterStarts.indices.contains(chapterIndex), !isShowingPlayer else { return }
        if speech.isPlaying || speech.isPreparing, speech.isLoaded(book: book.id, chapter: chapterIndex) { return }
        book.position = chapterStarts[chapterIndex] + paragraph
        book.furthest = max(book.furthest, book.position)
    }

    /// Абзац, который читает (или где остановился) нейроголос этой главы, — место книги и отдельно место голоса:
    /// «Слушать» продолжит с него, даже если потом листали дальше («Продолжить» — с места по тексту)
    private func rememberSpeechPlace() {
        guard let paragraph = speech.paragraph, speech.isLoaded(book: book.id, chapter: chapterIndex),
              chapterStarts.indices.contains(chapterIndex) else { return }
        glance = nil
        book.position = chapterStarts[chapterIndex] + paragraph
        book.furthest = max(book.furthest, book.position)
        UserDefaults.standard.set(book.position, forKey: Self.speechPlaceKey(book.id))
    }

    private static func speechPlaceKey(_ book: UUID) -> String { "speech_place_\(book.uuidString)" }

    /// Где нейроголос остановился в этой книге (номер абзаца книги); nil — книгу ещё не слушали
    static func speechPlace(book: UUID) -> Int? {
        UserDefaults.standard.object(forKey: speechPlaceKey(book)) as? Int
    }

    /// Закрыть читалку: сначала тема приложения, на следующем шаге — уход с экрана,
    /// чтобы экран под читалкой выехал уже в своей теме
    func leave() {
        isLeaving = true
        DispatchQueue.main.async { dismiss() }
    }

    /// «Вниз» в плеере: вошли послушать — сразу к странице книги; иначе — к тексту
    private func closePlayer() {
        if closesToBook {
            leave()
        } else {
            isShowingPlayer = false
        }
    }

    /// «Текст» в плеере: текст книги; дальше «вниз» в плеере — снова к тексту
    private func showText() {
        closesToBook = false
        isShowingPlayer = false
    }

    /// Подсветка правил чтения и статусы слов для всей главы — в фоне, один раз. Красить нечего — абзацы как есть.
    /// В страницах глава видна сразу простым текстом: страницы делятся по нему, а цвета подставятся, когда будут готовы.
    /// Соседние главы готовятся следом, тоже в фоне: переход в них — без загрузки
    private func prepareChapter() async {
        guard let chapter else { return }
        // Глава собирается заново и при смене подсветки — открываем её там же, где читали
        if chapterStarts.indices.contains(chapterIndex) {
            startParagraph = min(max(book.position - chapterStarts[chapterIndex], 0), max(chapter.paragraphs.count - 1, 0))
        }
        updateChapterTranslations()
        pageParagraphs.range = nil
        let key = "\(style.phonicsID)-\(themeSwitchID)"
        chapterCache.prepare(key: key, contentVersion: contentVersion)
        // Статусы слов сменились — открытая глава остаётся на экране, пока собирается новая; соседние — заново
        let statusChanged = chapterCache.linkedStatus != statusVersion
        if statusChanged {
            chapterCache.linkedStatus = statusVersion
            chapterCache.dropLinked(except: chapterIndex)
        }
        // Правила чтения — английские: в книге на другом языке не подсвечиваем
        let english = isEnglish
        let phonics = english ? style.phonics : nil
        let palette = style.phonicsPalette(isDark: isNight)
        let showsStatus = english && style.showsStatus
        let decorates = phonics != nil || showsStatus
        func link(_ paragraphs: [String], statuses: BookWordStatusSnapshot?, priority: TaskPriority) async -> [AttributedString] {
            await Task.detached(priority: priority) {
                var cache: [String: ReadingRules.Highlight?] = [:]
                return paragraphs.map {
                    Self.linked($0, english: english, phonics: phonics, palette: palette, statuses: statuses, cache: &cache)
                }
            }.value
        }
        // Статусы слов из словаря — в фоне (слов могут быть тысячи) и один раз, пока статусы не сменились
        func readStatuses() async -> BookWordStatusSnapshot? {
            guard showsStatus else { return nil }
            let version = statusVersion
            if let cached = chapterCache.statuses, chapterCache.statusesVersion == version { return cached }
            // Слово только что добавили в карточке — сохраняем, чтобы фоновое чтение его увидело
            if modelContext.hasChanges { try? modelContext.save() }
            let snapshot = await BookWordStatusSnapshot.make(container: modelContext.container)
            chapterCache.statuses = snapshot
            chapterCache.statusesVersion = version
            return snapshot
        }
        let index = chapterIndex
        var speechStarted = false
        func startSpeech() {
            speechStarted = true
            speech.load(paragraphs: chapter.paragraphs, chapterTitle: numbering.name(for: index, title: chapter.title), bookTitle: book.title,
                        author: book.author, cover: book.coverData, bookID: book.id, chapter: index)
            if continuesReading {
                continuesReading = false
                speech.start(from: 0)
            } else {
                // Вошли послушать — голос только прогревается: модель в память, первые фразы — заранее; звук — по ▶️
                warmUpSpeech()
            }
        }
        if statusChanged || chapterCache.needsLinking(index) {
            // Страницы — простой текст сразу, деление на страницы начинается, не дожидаясь цветов.
            // В прокрутке ждём цвета: там глава при замене строится заново и прокрутка прыгнула бы
            if decorates, style.layout == .pages, chapterCache.linked(index) == nil {
                var paragraphs = chapter.paragraphs.map { AttributedString($0) }
                chapterCache.setLinked(paragraphs, chapter: index, key: key, isPlain: true)
                linkedVersion += 1
                startSpeech()
                // Сначала — абзацы открытой страницы: её цвета видны почти сразу (большая глава красится секунды)
                let visible = PageSegments.visibleParagraphs(lengths: chapter.paragraphs.map { ($0 as NSString).length },
                                                             from: startParagraph, atEnd: opensAtEndOf == index)
                let statuses = await readStatuses()
                paragraphs.replaceSubrange(visible, with: await link(Array(chapter.paragraphs[visible]), statuses: statuses, priority: .userInitiated))
                chapterCache.setLinked(paragraphs, chapter: index, key: key, isPlain: true)
                linkedVersion += 1
            }
            let statuses = await readStatuses()
            chapterCache.setLinked(await link(chapter.paragraphs, statuses: statuses, priority: .userInitiated), chapter: index, key: key)
            linkedVersion += 1
            // Пока собирали, перешли в другую главу — она готовится своей задачей
            guard !Task.isCancelled else { return }
        }
        if !speechStarted { startSpeech() }
        chapterCache.keep(around: index)
        for neighbor in [index + 1, index - 1] where chapters.indices.contains(neighbor) {
            guard chapterCache.needsLinking(neighbor) else { continue }
            let statuses = await readStatuses()
            chapterCache.setLinked(await link(chapters[neighbor].paragraphs, statuses: statuses, priority: .utility), chapter: neighbor, key: key)
            guard !Task.isCancelled else { return }
        }
    }

    /// Плеер нейроголоса открыт, чтение не идёт — тихо готовим первые фразы с места чтения, чтобы ▶️ начал сразу
    func warmUpSpeech() {
        guard isShowingPlayer, playerVoice == .neural, !speech.isPlaying, speech.paragraph == nil,
              speech.isLoaded(book: book.id, chapter: chapterIndex),
              chapterStarts.indices.contains(chapterIndex), let chapter, !chapter.paragraphs.isEmpty else { return }
        let top = min(max(book.position - chapterStarts[chapterIndex], 0), chapter.paragraphs.count - 1)
        let offset = pendingStart?.paragraph == chapterStarts[chapterIndex] + top ? pendingStart?.offset ?? 0 : 0
        speech.prepareStart(from: top, offset: offset)
    }

    /// atEnd — листают назад с первой страницы: предыдущая глава открывается на последней странице
    func go(to index: Int, atEnd: Bool = false) {
        guard chapters.indices.contains(index) else { return }
        glance = nil
        speech.stop()
        mark.clear()
        startParagraph = atEnd ? max(chapters[index].paragraphs.count - 1, 0) : 0
        opensAtEndOf = atEnd ? index : nil
        chapterIndex = index
        book.position = chapterStarts[index] + startParagraph
    }

    /// Переход к найденному: другая глава открывается на этом абзаце, в открытой — прокрутка или листание к месту
    func jump(to result: BookSearchResult) {
        guard chapters.indices.contains(result.chapter), chapterStarts.indices.contains(result.chapter) else { return }
        speech.stop()
        mark.show(paragraph: result.paragraph, range: result.range)
        book.position = chapterStarts[result.chapter] + result.paragraph
        if result.chapter != chapterIndex {
            startParagraph = result.paragraph
            chapterIndex = result.chapter
        }
    }

    /// wlword://w/<абзац>/<начало>/<длина> — в UTF-16, как NSRange
    private func handleTap(_ url: URL) {
        guard url.scheme == Self.wordScheme, let chapter else { return }
        let parts = url.pathComponents.compactMap(Int.init)
        guard parts.count == 3, chapter.paragraphs.indices.contains(parts[0]) else { return }
        // Строка оглавления в начале книги — переход в главу, а не карточка слова
        if let target = contentsEntry(chapter.paragraphs[parts[0]]) {
            go(to: target)
            return
        }
        // Stream: карточки слова нет — нажатие на слово ничего не открывает (AppScope)
        guard AppScope.hasWordCard else { return }
        // «Перевод по нажатию» выключен в «Оформлении» читалки — нажатие на слово ничего не делает
        guard AppMode.tapTranslationEnabled || url.query == "card=1" else { return }
        // Перевод слова — чтение вслух на паузу, продолжится кнопкой ▶️
        speech.pause()
        let paragraph = chapter.paragraphs[parts[0]]
        guard let range = Range(NSRange(location: parts[1], length: parts[2]), in: paragraph) else { return }
        let sentenceRange = Self.sentence(containing: range, in: paragraph)
        let sentence = String(paragraph[sentenceRange])
        let offset = paragraph.distance(from: sentenceRange.lowerBound, to: range.lowerBound)
        let start = sentence.index(sentence.startIndex, offsetBy: offset)
        let end = sentence.index(start, offsetBy: paragraph.distance(from: range.lowerBound, to: range.upperBound))
        guard isEnglish else {
            definedWord = DefinedWord(term: String(paragraph[range]))
            return
        }
        tappedWord = TappedWord(word: String(paragraph[range]), sentence: sentence, range: start..<end,
                                passage: bookPassage(paragraph: parts[0], range: NSRange(location: parts[1], length: parts[2])),
                                paragraph: parts[0], location: parts[1],
                                example: BookExample.Draft(paragraph: paragraph, word: range))
    }

    /// Строка оглавления в тексте («CHAPTER I. Jonathan Harker’s Journal») → глава, куда она ведёт:
    /// название совпадает с названием главы или у обоих одинаковое «CHAPTER <номер>»
    private func contentsEntry(_ text: String) -> Int? {
        guard text.count <= 120 else { return nil }
        let key = Self.contentsKey(text)
        guard key.count >= 3 else { return nil }
        let head = Self.chapterHead(text)
        return chapters.indices.first { index in
            guard index != chapterIndex else { return false }
            let title = chapters[index].title
            if Self.contentsKey(title) == key { return true }
            if let head, Self.chapterHead(title) == head { return true }
            return false
        }
    }

    /// Только буквы и цифры в нижнем регистре: кавычки и точки в оглавлении и в заголовке главы могут различаться
    private static func contentsKey(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// «CHAPTER XIV. …» → «chapter xiv»
    private static func chapterHead(_ text: String) -> String? {
        guard let match = text.firstMatch(of: /(?i)^\s*(chapter|глава)\s+([ivxlcdm]+|\d+)\b/) else { return nil }
        return "\(match.1.lowercased()) \(match.2.lowercased())"
    }

    static func sentence(containing range: Range<String.Index>, in text: String) -> Range<String.Index> {
        var result = text.startIndex..<text.endIndex
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .bySentences) { _, sentenceRange, _, stop in
            if sentenceRange.contains(range.lowerBound) {
                result = sentenceRange
                stop = true
            }
        }
        return result
    }

    /// Абзац с подсветкой правил чтения и статусами слов: в английской книге — английские слова, в другой — слова любых букв.
    /// Ссылок у слов нет: нажатие на слово читалка разбирает сама по раскладке текста.
    /// phonics: nil — без подсветки, иначе что подсвечивать; cache — разбор слов главы
    /// Выражения для слов главы собираются один раз, а не на каждый абзац
    nonisolated(unsafe) private static let englishWordRegex = try? NSRegularExpression(pattern: "[A-Za-z]+(?:['’-][A-Za-z]+)*")
    nonisolated(unsafe) private static let anyWordRegex = try? NSRegularExpression(pattern: "\\p{L}+(?:['’-]\\p{L}+)*")

    nonisolated static func linked(_ text: String, english: Bool = true, phonics: Set<PhonicsOption>? = nil,
                                   palette: PhonicsPalette = .make(.paper), statuses: BookWordStatusSnapshot? = nil,
                                   cache: inout [String: ReadingRules.Highlight?]) -> AttributedString {
        // Красить нечего — абзац как есть, без разбора на слова
        guard phonics != nil || statuses?.isEmpty == false else { return AttributedString(text) }
        let ns = text as NSString
        guard let regex = english ? Self.englishWordRegex : Self.anyWordRegex else { return AttributedString(text) }
        let showsColloquial = english && phonics?.contains(.colloquial) == true
        // Кавычки ‘…’ в абзаце — ’ после слова скорее закрывает цитату, чем глотает звук
        let singleQuotes = showsColloquial && text.contains("‘")
        var result = AttributedString()
        var last = 0
        // Словарные формы абзаца считаем, только если есть что красить
        let statuses = statuses?.isEmpty == false ? statuses : nil
        let lemmas = statuses == nil ? [:] : BookWordStatusSnapshot.lemmas(in: text)
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let range = match.range
            if range.location > last {
                result += AttributedString(ns.substring(with: NSRange(location: last, length: range.location - last)))
            }
            var word = AttributedString(ns.substring(with: range))
            if let phonics {
                decorate(&word, ns.substring(with: range), options: phonics, palette: palette, cache: &cache)
            }
            if let statuses, let status = statuses.status(surface: ns.substring(with: range), lemma: lemmas[range.location]) {
                if AppDesign.isSketch {
                    // «Скетч»: цвет текста не меняем (читается так же), слово подчёркнуто маркером
                    word.backgroundColor = Color(hex: status == .learning ? palette.sketchLearningFill : palette.sketchLearnedFill)
                } else {
                    word.foregroundColor = Color(hex: status == .learning ? palette.learning : palette.learned)
                }
            }
            if showsColloquial {
                let before = range.location > 0 ? ns.substring(with: NSRange(location: range.location - 1, length: 1)).first : nil
                let end = NSMaxRange(range)
                let after = ns.substring(with: NSRange(location: end, length: min(2, ns.length - end)))
                if ColloquialForms.form(ns.substring(with: range), before: before, after: after, singleQuotes: singleQuotes) != nil {
                    // Разговорная форма: штрих-точка под словом и курсив (вариант C холста)
                    let line = Color(hex: palette.colloquial.ink)
                    word.underlineStyle = Text.LineStyle(pattern: .dashDot, color: line)
                    word.inlinePresentationIntent = .emphasized
                    word[PhonicsLineKey.self] = PhonicsLine(pattern: 3, color: palette.colloquial.ink)
                }
            }
            result += word
            last = range.location + range.length
        }
        if last < ns.length {
            result += AttributedString(ns.substring(from: last))
        }
        return result
    }
}

extension BookReaderView {
    /// Подсветка правил чтения в слове (вариант C холста «Подсветка правил чтения»): заливка у исключений, немой e и окончаний,
    /// линии разного вида у пар гласных, гласной + r и пар согласных, немые буквы перечёркнуты. Слова через дефис разбираются по частям
    nonisolated static func decorate(_ word: inout AttributedString, _ text: String, options: Set<PhonicsOption>,
                                     palette: PhonicsPalette, cache: inout [String: ReadingRules.Highlight?]) {
        // Только заливка, без полужирного: полужирное слово шире, а страницы делятся по простому тексту —
        // строки переносились бы иначе, и низ страницы залезал на номер, а нажатия попадали в соседнее слово
        func fill(_ target: Range<AttributedString.Index>, _ entry: PhonicsPalette.Entry) {
            word[target].backgroundColor = Color(hex: entry.fill)
        }
        func line(_ target: Range<AttributedString.Index>, _ entry: PhonicsPalette.Entry, pattern: Int) {
            let color = Color(hex: entry.ink)
            let style: Text.LineStyle.Pattern = [.solid, .dash, .dot, .dashDot][pattern]
            word[target].underlineStyle = Text.LineStyle(pattern: style, color: color)
            word[target][PhonicsLineKey.self] = PhonicsLine(pattern: pattern, color: entry.ink)
        }
        var offset = 0
        for part in text.split(separator: "-", omittingEmptySubsequences: false) {
            let piece = String(part)
            defer { offset += (piece as NSString).length + 1 }
            // Кэш — на одну главу с одними галочками
            let key = piece.lowercased()
            let highlight: ReadingRules.Highlight?
            if let cached = cache[key] {
                highlight = cached
            } else {
                highlight = ReadingRules.highlight(piece, options: options)
                cache[key] = highlight
            }
            guard let highlight else { continue }
            func range(_ local: NSRange) -> Range<AttributedString.Index>? {
                Range(NSRange(location: local.location + offset, length: local.length), in: word)
            }
            for span in highlight.spans {
                guard let target = range(span.range) else { continue }
                if span.irregular {
                    fill(target, palette.exception)
                    continue
                }
                switch span.kind {
                case .vowelTeam: line(target, palette.vowelPair, pattern: 0)
                case .rVowel: line(target, palette.rControlled, pattern: 1)
                case .consonantPair: line(target, palette.consonantPair, pattern: 2)
                case .magicE: fill(target, palette.magicE)
                case .ending: fill(target, palette.ending)
                case .silent, .plain: break
                }
            }
            for silent in highlight.silent {
                guard let target = range(silent) else { continue }
                let color = Color(hex: palette.silent)
                word[target].foregroundColor = color
                word[target].strikethroughStyle = Text.LineStyle(pattern: .solid, color: color)
                word[target][PhonicsLineKey.self] = PhonicsLine(pattern: 0, color: palette.silent, strike: true)
            }
            // Слово-исключение целиком: заливка
            if highlight.isException, let target = range(NSRange(location: 0, length: (piece as NSString).length)) {
                fill(target, palette.exception)
            }
        }
    }
}
