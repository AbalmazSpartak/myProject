import SwiftUI

/// Плеер живой озвучки LibriVox — того же вида, что плеер озвучки текста (ReaderPlayerView): сверху «вниз» и название книги,
/// обложка, крупно глава, «автор · читает …», голос, время, кнопки, панель «Скорость / Текст», главы
struct LiveAudioPlayerView: View {
    let book: Book
    /// С какой главы записи начать (переключились с нейроголоса); nil — где остановились
    var startSection: Int? = nil
    /// Доля главы, прочитанная нейроголосом: запись встаёт примерно на то же место
    var startFraction: Double? = nil
    /// Точная секунда (по разметке подсветки) — важнее доли
    var startTime: Double? = nil
    /// Сразу играть с startSection; после выбора голоса — нет, запись ждёт ▶️
    var autoplay = true
    /// Открыт из читалки: «Нейроголос» возвращает туда — глава текста и доля главы, прослушанная в записи
    var onNeural: ((Int, Double, LiveAlignment.Mark?) -> Void)? = nil
    /// Без главы — сразу играть с места, где остановились («Слушать» книгу, которую слушают живым голосом)
    var playsOnOpen = false
    /// Поверх читалки: «вниз» — закрыть плеер (выйти к странице книги или к тексту — решает читалка); nil — отдельный экран, «назад»
    var onClose: (() -> Void)? = nil
    /// Поверх читалки: «Текст» — показать текст книги
    var onText: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var readerChapter: Int?
    @State private var readerFraction = 0.0
    @State private var pendingRecording: LibriVox.Audiobook?

    @State private var player = LiveAudioPlayer.shared
    @State private var downloader = LiveAudioDownloader.shared
    @State private var scrubTime: Double?
    @State private var isShowingChapters = false

    private var isMine: Bool { player.isCurrent(book.id) }

    private var coverWidth: CGFloat { PadLayout.isPad ? 220 : 170 }

    @ViewBuilder
    private var cover: some View {
        if AppDesign.isSketch {
            NewCover(book: book, shadow: NewStyle.peach, offset: 6)
                .frame(width: coverWidth)
                .padding(.trailing, 6)
        } else {
            Color.clear
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .frame(width: coverWidth)
                .overlay { BookCover(data: book.coverData, title: book.title) }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 12, x: 0, y: 6)
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            background
            ScrollView {
                VStack(spacing: 22) {
                    topBar
                    cover
                    titleBlock
                    if isMine {
                        timeline
                        controls
                        highlightNote
                        if let error = player.errorText {
                            Text(error)
                                .scaledFont(size: 13)
                                .foregroundStyle(Color.statusLearning)
                                .multilineTextAlignment(.center)
                        }
                        tools
                    }
                    chapters
                    Text("Живой голос LibriVox: книгу читает человек-волонтёр. Запись — общественное достояние. Скачанные главы играют без интернета, остальные — онлайн.")
                        .scaledFont(size: 12)
                        .foregroundStyle(Color.brandMuted)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
                .frame(maxWidth: PadLayout.columnWidth)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color.brandBackground.ignoresSafeArea())
        // Плеер на своём фоне, не на странице: тон стекла — от темы
        .environment(\.glassPageTone, nil)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            // «Недавние» в «Аудио» — по последнему открытию, живой голос тоже считается
            book.lastOpenedAt = Date()
            player.open(book: book.id, title: book.title, cover: book.coverData, section: startSection, fraction: startFraction,
                        time: startTime, autoplay: autoplay, playsOnOpen: playsOnOpen)
        }
        .navigationDestination(item: $readerChapter) { chapter in
            BookReaderView(book: book, listensOnOpen: true, listenFromChapter: chapter, listenFromFraction: readerFraction)
                .toolbar(.hidden, for: .navigationBar)
        }
        .lxDialog(String(localized: "Сменить чтеца?"), isPresented: Binding(get: { pendingRecording != nil }, set: { if !$0 { pendingRecording = nil } }),
                            titleVisibility: .visible, presenting: pendingRecording) { audiobook in
            Button("Сменить и удалить скачанное", role: .destructive) { useRecording(audiobook) }
            Button("Отмена", role: .cancel) {}
        } message: { _ in
            Text("Скачанные главы нынешнего чтеца удалятся. Новый чтец играет онлайн, скачать его можно на странице книги.")
        }
    }

    // MARK: - Верх

    /// Размытая обложка сверху, как у плеера озвучки текста
    private var background: some View {
        Group {
            if AppDesign.isSketch {
                Color.clear
            } else if let data = book.coverData, let image = CoverCache.image(data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 30)
                    .opacity(0.5)
            } else {
                Color.brandTint.opacity(0.3)
            }
        }
        // «Стекло»: размытая обложка выше, чтобы панели лежали на ней
        .frame(height: AppDesign.isGlass ? 560 : 300)
        .clipped()
        .mask(LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom))
        .frame(maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
    }

    /// «Вниз» поверх читалки, «назад» отдельным экраном; рядом — название книги
    private var topBar: some View {
        HStack {
            Button { if let onClose { onClose() } else { dismiss() } } label: {
                Image(systemName: onClose == nil ? "chevron.left" : "chevron.down")
                    .scaledFont(size: 20, weight: .semibold)
                    .foregroundColor(.brandDark)
                    .frame(width: 40, height: 40, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(onClose == nil ? "Назад" : "Скрыть плеер")
            Text(book.title)
                .scaledFont(size: 17, weight: .semibold)
                .foregroundColor(.brandDark)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
    }

    /// Крупно — глава записи, ниже — «автор · читает …», под ними выбор голоса
    private var titleBlock: some View {
        VStack(spacing: 4) {
            Text(player.currentSection?.title ?? book.title)
                .scaledFont(size: 22, weight: .semibold, design: .serif)
                .foregroundStyle(Color.brandDark)
                .multilineTextAlignment(.center)
                .lineLimit(3)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .scaledFont(size: 14)
                    .foregroundStyle(Color.brandMuted)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            if let audiobook = player.audiobook, isMine {
                BookVoiceMenu(book: book, language: BookLanguage.english, current: .live(audiobook.id),
                              onNeural: switchToNeural, onLive: switchRecording)
                    .padding(.top, 4)
            }
        }
    }

    // MARK: - Смена голоса

    /// Нейроголос: живой голос — на паузу, читалка открывается на той же главе, примерно на том же месте; ждёт ▶️
    private func switchToNeural(_ choice: String) {
        NeuralVoice.shared.setBookChoice(BookLanguage.english, choice)
        player.pause()
        let fraction = player.listenedFraction
        // Есть разметка подсветки — точное слово, на котором остановился диктор
        var word: LiveAlignment.Mark?
        if let audiobook = player.audiobook, let section = player.section,
           let saved = LiveAudioStore.alignment(book: book.id, section: section, audiobookID: audiobook.id,
                                                paragraphCount: book.paragraphCount) {
            word = LiveAlignment.mark(at: player.time, in: saved.marks)
        }
        let titles = book.chapters.enumerated().map { $1.title.isEmpty ? String(localized: "Глава \($0 + 1)") : $1.title }
        var chapter = 0
        if let sections = player.audiobook?.sections, let index = sections.firstIndex(where: { $0.number == player.section }) {
            chapter = ChapterMatch.chapter(section: sections[index], sectionIndex: index, sectionCount: sections.count, titles: titles)
        }
        LiveAudioStore.setPrefersLive(false, book: book.id)
        if let onNeural {
            // Хозяин (читалка) сам меняет плеер на месте
            onNeural(chapter, fraction, word)
        } else {
            readerFraction = fraction
            readerChapter = chapter
        }
    }

    private func switchRecording(_ audiobook: LibriVox.Audiobook) {
        guard audiobook.id != player.audiobook?.id else { return }
        let downloaded = player.audiobook.map { LiveAudioStore.downloadedCount(book: book.id, audiobook: $0) } ?? 0
        if downloaded > 0 { pendingRecording = audiobook } else { useRecording(audiobook) }
    }

    /// Новый чтец — с той же главы книги, если она у него есть
    private func useRecording(_ audiobook: LibriVox.Audiobook) {
        let title = player.currentSection?.title ?? ""
        let index = player.audiobook?.sections.firstIndex { $0.number == player.section } ?? 0
        let count = player.audiobook?.sections.count ?? 1
        guard (try? player.replaceRecording(book: book.id, with: audiobook)) != nil else { return }
        let section = ChapterMatch.section(chapterTitle: title, chapterIndex: index, chapterCount: count, sections: audiobook.sections)
        // Другой чтец выбран — сам не включается
        player.open(book: book.id, title: book.title, cover: book.coverData, section: section, autoplay: false)
    }

    private var subtitle: String {
        let reader = player.currentSection?.reader ?? ""
        let author = book.author.trimmingCharacters(in: .whitespacesAndNewlines)
        return [author, reader.isEmpty ? "" : String(localized: "читает \(reader)")].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: - Время и кнопки

    private var timeline: some View {
        VStack(spacing: 2) {
            Slider(value: Binding(get: { scrubTime ?? player.time }, set: { scrubTime = $0 }),
                   in: 0...max(player.duration, 1)) { editing in
                if !editing, let scrubTime {
                    player.seek(to: scrubTime)
                    self.scrubTime = nil
                }
            }
            .tint(AppDesign.isSketch ? Color.brandDark : Color.brandTint)
            HStack {
                Text(Self.clock(scrubTime ?? player.time))
                Spacer()
                Text(Self.clock(player.duration))
            }
            .scaledFont(size: 13)
            .monospacedDigit()
            .foregroundStyle(Color.brandMuted)
        }
    }

    /// Как у плеера озвучки текста; вместо «абзац назад/вперёд» — 15 и 30 секунд записи
    private var controls: some View {
        HStack(spacing: 18) {
            control("backward.end.fill", label: String(localized: "Предыдущая глава")) { player.previousSection() }
            control("gobackward.15", label: String(localized: "Назад на 15 секунд")) { player.skip(-15) }
            Button {
                if !player.isPlaying { LiveAudioStore.setPrefersLive(true, book: book.id) }
                player.togglePlay()
            } label: {
                ZStack {
                    if player.isLoading {
                        // Запись загружается — кнопка серая и не нажимается
                        Circle().fill(Color.brandMuted.opacity(0.3))
                            .overlay { if AppDesign.isSketch { Circle().stroke(Color.brandMuted, style: NewStyle.stroke) } }
                    } else if AppDesign.isSketch {
                        Circle().fill(NewStyle.yellow)
                            .overlay(Circle().stroke(NewStyle.outline, style: NewStyle.stroke))
                            .background(Circle().fill(NewStyle.yellowShadow).offset(x: 3, y: 3))
                    } else {
                        Circle().fill(Color.brandButton)
                    }
                    if player.isLoading {
                        ProgressView().tint(Color.brandDark)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .scaledFont(size: 28)
                            .foregroundColor(AppDesign.isSketch ? NewStyle.onYellow : .brandOnTint)
                    }
                }
                .frame(width: 68, height: 68)
            }
            .disabled(player.isLoading)
            .animation(.easeInOut(duration: 0.2), value: player.isLoading)
            .accessibilityLabel(player.isLoading ? "Запись загружается" : player.isPlaying ? "Пауза" : "Слушать")
            control("goforward.30", label: String(localized: "Вперёд на 30 секунд")) { player.skip(30) }
            control("forward.end.fill", label: String(localized: "Следующая глава")) { player.nextSection() }
        }
        .buttonStyle(.plain)
    }

    private func control(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .scaledFont(size: 20)
                .foregroundColor(.brandDark)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    /// Подсветка текста под запись: готовится (один раз на скачанную главу) или почему её нет
    @ViewBuilder
    private var highlightNote: some View {
        let section = player.section
        let note: String? = if LiveTranscriber.shared.isWorking(book: book.id, section: section) {
            String(localized: "Готовлю подсветку текста — один раз для этой главы… \(Int(LiveTranscriber.shared.progress * 100))%")
        } else if let reason = LiveTranscriber.shared.unavailable {
            reason
        } else if LiveTranscriber.shared.hasFailed(book: book.id, section: section) {
            String(localized: "Не получилось подготовить подсветку для этой главы.")
        } else if let section, !LiveAudioStore.isDownloaded(book: book.id, section: section) {
            String(localized: "Подсветка текста — для скачанных глав")
        } else {
            nil
        }
        if let note {
            VStack(spacing: 6) {
                Text(note)
                    .scaledFont(size: 13)
                    .foregroundStyle(Color.brandMuted)
                    .multilineTextAlignment(.center)
                // Глава не скачана — скачать запись прямо отсюда (подсветка готовится для скачанных)
                if let job = downloader.job, job.book == book.id {
                    Text("Скачиваю: \(job.done) из \(job.total) глав…")
                        .scaledFont(size: 13)
                        .foregroundStyle(Color.brandMuted)
                } else if let section, !LiveAudioStore.isDownloaded(book: book.id, section: section) {
                    Button { downloader.start(book: book.id) } label: {
                        Label("Скачать главы", systemImage: "arrow.down.circle")
                            .scaledFont(size: 14, weight: .semibold)
                            .foregroundStyle(Color.brandTint)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, -10)
        }
    }

    // MARK: - Скорость, текст

    /// Панель как у плеера озвучки текста: скорость, «Текст» (поверх читалки)
    private var tools: some View {
        HStack(spacing: 0) {
            LXMenu {
                LXMenuPicker(title: String(localized: "Скорость"), selection: $player.speed, options: LiveAudioPlayer.speeds) { Text(Self.speedTitle($0)) }
            } label: {
                tool("speedometer", Self.speedTitle(player.speed))
            }
            if let onText {
                Button(action: onText) {
                    tool("text.book.closed", String(localized: "Текст"))
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 12)
        .glassOr(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous)) {
            $0.background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.cardBackground))
                .sketchFrame(AppDesign.isSketch, radius: 14, shadow: NewStyle.blue, offset: 3)
        }
    }

    private func tool(_ icon: String, _ title: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .scaledFont(size: 20)
            Text(title)
                .scaledFont(size: 13)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundColor(.brandDark)
        .frame(maxWidth: .infinity)
    }

    private static func speedTitle(_ value: Float) -> String {
        value == 1 ? "1×" : "\(Double(value).formatted(.number.locale(AppLanguage.displayLocale)))×"
    }

    // MARK: - Главы

    @ViewBuilder
    private var chapters: some View {
        if let audiobook = player.audiobook, isMine {
            VStack(spacing: 0) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { isShowingChapters.toggle() }
                } label: {
                    HStack {
                        Text("Главы: \(audiobook.sections.count)")
                            .scaledFont(size: 15, weight: .semibold)
                            .foregroundStyle(Color.brandDark)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .scaledFont(size: 14, weight: .semibold)
                            .foregroundStyle(Color.brandTint)
                            .rotationEffect(.degrees(isShowingChapters ? 90 : 0))
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if isShowingChapters {
                    ForEach(audiobook.sections) { section in
                        Divider()
                        chapterRow(section)
                    }
                }
            }
            .padding(.horizontal, 16)
            .lxPlate(radius: 16)
        }
    }

    private func chapterRow(_ section: LibriVox.Section) -> some View {
        let isCurrent = player.section == section.number
        // Чтение job.done — чтобы значок обновлялся по ходу загрузки
        _ = downloader.job?.done
        let isLocal = LiveAudioStore.isDownloaded(book: book.id, section: section.number)
        return Button { player.play(section: section.number) } label: {
            HStack(spacing: 10) {
                Text(section.title)
                    .lineLimit(1)
                    .foregroundStyle(isCurrent && !AppDesign.isSketch ? Color.brandTint : Color.brandDark)
                    .fontWeight(isCurrent ? .semibold : .regular)
                Spacer()
                Text(LibriVox.durationText(section.seconds))
                    .foregroundStyle(Color.brandMuted)
                Image(systemName: isLocal ? "checkmark.circle" : "icloud")
                    .foregroundStyle(Color.brandMuted)
                    .accessibilityLabel(isLocal ? "Скачана" : "Онлайн")
            }
            .scaledFont(size: 15)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    static func clock(_ seconds: Double) -> String {
        let total = Int(seconds.isFinite ? seconds : 0)
        let hours = total / 3600, minutes = total % 3600 / 60, rest = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}
