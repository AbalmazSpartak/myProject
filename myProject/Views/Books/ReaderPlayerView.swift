import SwiftUI

/// Плеер книги: живой текст с подсветкой слова или обложка, глава, время, кнопки и панель «Главы · Скорость · Таймер сна · В книгу».
/// Один для нейроголоса и для записи диктора. Лежит поверх читалки; ничего не прокручивается, кнопки всегда на одном месте.
/// Макет — design/stream-book-player
struct ReaderPlayerView: View {
    let book: Book
    /// nil — книга ещё открывается: видны только верх и обложка
    let source: PlayerSource?
    let sleep: SleepTimer
    let sleepEndsAt: Date?
    /// Поверх плеера — вопрос читалки: «Сменить чтеца?», «Убрать закладку?»
    let isAsking: Bool
    let actions: PlayerActions

    enum Window: String, Identifiable {
        case voice, chapters, speed, sleep
        var id: Self { self }
    }

    @AppStorage("player_shows_cover") private var showsCover = false
    @State private var pointer = PlayerPointer()
    @State private var window: Window?
    /// Что сделать, когда окно закроется: сменить чтеца (может спросить) или открыть загрузку голоса
    @State private var pendingAction: (() -> Void)?
    /// Откуда ушли — «Вернуться на 9:40»; прыгнули ещё раз — помним самое первое место
    @State private var left: PlayerPlace?
    @State private var jumps = 0
    @State private var look: PlayerTextLook?
    @State private var isDownloadingVoice = false

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize

    var body: some View {
        GeometryReader { screen in
            let sizes = PlayerSizes(height: screen.size.height, isLarge: typeSize >= .xxLarge, isWide: isWide)
            Group {
                if isWide {
                    wide(sizes)
                        .padding(.bottom, screen.safeAreaInsets.bottom > 0 ? 0 : sizes.bottom)
                } else if typeSize.isAccessibilitySize {
                    tall(sizes)
                } else {
                    column(sizes)
                        .padding(.bottom, screen.safeAreaInsets.bottom > 0 ? -8 : sizes.bottom)
                }
            }
            .padding(.top, sizes.top)
            .padding(.horizontal, sizes.side)
            .frame(maxWidth: PadLayout.columnWidth + (isWide ? 200 : 0))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background { PlayerBackground(book: book) }
        // Плеер на своём фоне, не на странице: тон стекла — от темы
        .environment(\.glassPageTone, nil)
        .onAppear { look = .current(book: book.id) }
        .sheet(item: $window, onDismiss: {
            let action = pendingAction
            pendingAction = nil
            action?()
        }) { window in
            if let source { sheet(window, source).appThemedColorScheme() }
        }
        .sheet(isPresented: $isDownloadingVoice) {
            NavigationStack {
                BookVoiceDownload(language: source?.language)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { isDownloadingVoice = false } } }
            }
            .appThemedColorScheme()
        }
        // Под плеером страницы не видно — VoiceOver туда тоже не заходит. Но пока открыто окно или вопрос, главные — они:
        // на iOS 18 плеер иначе закрывал от VoiceOver и окна «Скорость» и «Таймер сна»
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(window == nil && !isDownloadingVoice && !isAsking ? .isModal : [])
        // Вернуться можно, пока помнится, откуда ушли; сменился голос — уже нельзя
        .task(id: jumps) {
            guard left != nil else { return }
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            withAnimation { left = nil }
        }
        .onChange(of: source?.voice) { _, _ in left = nil }
    }

    // MARK: - Раскладка

    /// iPhone на боку
    private var isWide: Bool { verticalSize == .compact }

    /// Обычный экран: текст занимает всё свободное место, под ним всё неподвижно
    private func column(_ sizes: PlayerSizes) -> some View {
        VStack(spacing: 0) {
            topBar
            if let source {
                stage(source, sizes).frame(maxHeight: .infinity)
                // Сначала место кнопкам: иначе стек делит экран поровну и крупные подписи обрезаются до «Фраза…»
                controls(source, sizes).layoutPriority(1)
            } else {
                loading
            }
        }
    }

    /// Очень крупный текст: кнопки во весь экран не помещаются — экран прокручивается
    private func tall(_ sizes: PlayerSizes) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                topBar
                if let source {
                    stage(source, sizes).frame(height: 300)
                    controls(source, sizes)
                } else {
                    loading
                }
            }
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    /// iPhone на боку: слева текст, справа управление
    private func wide(_ sizes: PlayerSizes) -> some View {
        VStack(spacing: 0) {
            topBar
            if let source {
                HStack(alignment: .top, spacing: 24) {
                    stage(source, sizes).frame(maxHeight: .infinity)
                    // Прокручивается только крупный текст; остальное помещается целиком, и тень панели не обрезается
                    ScrollView { controls(source, sizes).padding(.horizontal, 8).padding(.bottom, 8) }
                        .scrollIndicators(.hidden)
                        .scrollBounceBehavior(.basedOnSize)
                        .scrollClipDisabled(!sizes.isLarge)
                        .frame(maxWidth: 380)
                }
                .padding(.top, 6)
            } else {
                loading
            }
        }
    }

    private var loading: some View {
        ProgressView()
            .controlSize(.large)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Верх

    private var topBar: some View {
        HStack(spacing: 10) {
            Button(action: actions.close) {
                Image(systemName: "chevron.down")
                    .scaledFont(size: 19, weight: .semibold)
                    .foregroundStyle(Color.brandDark)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .modifier(PlayerPlate(shape: Circle(), radius: 22))
            .accessibilityLabel("Скрыть плеер")
            VStack(alignment: .leading, spacing: 1) {
                Text(book.title)
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(Color.brandDark)
                if !book.author.isEmpty {
                    Text(book.author)
                        .scaledFont(size: 13)
                        .foregroundStyle(Color.brandMuted)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if let source {
                // На боку переключателю место здесь: над текстом он отнял бы строку
                if isWide, source.hasText, !typeSize.isAccessibilitySize { PlayerModeSwitch(showsCover: $showsCover) }
                voiceButton(source)
            }
        }
        .padding(.horizontal, -4)
    }

    private func voiceButton(_ source: PlayerSource) -> some View {
        let isShort = typeSize >= .xxLarge
        let color = AppDesign.isSketch ? Color.brandDark : Color.brandTint
        return Button { window = .voice } label: {
            HStack(spacing: 6) {
                Image(systemName: source.isLive ? "person.wave.2" : "waveform").scaledFont(size: 16)
                Text(source.voiceName(isShort: isShort))
                    .scaledFont(size: 15, weight: .semibold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Image(systemName: "chevron.down").scaledFont(size: 11, weight: .bold)
            }
            .foregroundStyle(color)
            .padding(.horizontal, 13)
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modifier(PlayerPlate(shape: Capsule(), radius: 22))
        // Имя чтеца длинное — названию книги тоже остаётся место
        .frame(maxWidth: 212, alignment: .trailing)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel("Голос")
        .accessibilityValue(source.voiceName(isShort: false))
    }

    // MARK: - Текст или обложка

    private func stage(_ source: PlayerSource, _ sizes: PlayerSizes) -> some View {
        VStack(spacing: 0) {
            if source.hasText, !isWide {
                PlayerModeSwitch(showsCover: $showsCover)
            }
            PlayerStage(source: source, pointer: pointer, look: look ?? .current(book: book.id), showsCover: showsCover || !source.hasText,
                        sideMargin: sizes.side, left: left, onTap: { spot in
                            jump(source) { actions.listen(source.phraseStart(spot)) }
                        }, onReturn: {
                            guard let place = left else { return }
                            withAnimation { left = nil }
                            pointer.step += 1
                            actions.goBack(place)
                        })
        }
    }

    // MARK: - Управление

    private func controls(_ source: PlayerSource, _ sizes: PlayerSizes) -> some View {
        VStack(spacing: 0) {
            chapterRow(source, sizes)
                .padding(.top, 10)
                .padding(.horizontal, -6)
            PlayerTimeline(source: source, pointer: pointer) { fraction in
                jump(source) { actions.seek(fraction) }
            }
            .padding(.top, sizes.isSmall ? 2 : 8)
            PlayerButtons(source: source, pointer: pointer, isLarge: sizes.isLarge, isSmall: sizes.isSmall, actions: actions)
                .padding(.top, sizes.isSmall ? 9 : 14)
                .padding(.horizontal, -6)
            panel(source, sizes)
                .padding(.top, sizes.isSmall ? 9 : 14)
                .padding(.horizontal, -8)
        }
    }

    private func chapterRow(_ source: PlayerSource, _ sizes: PlayerSizes) -> some View {
        HStack(spacing: 6) {
            chapterButton("chevron.left", String(localized: "Предыдущая глава"), isEnabled: source.index > 0) { source.index - 1 }
            VStack(spacing: 2) {
                Text(source.headline)
                    .scaledFont(size: sizes.isSmall ? 21 : 24, weight: .semibold, design: .serif)
                    .foregroundStyle(Color.brandDark)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                if let subline = source.subline {
                    Text(subline)
                        .scaledFont(size: 14)
                        .foregroundStyle(Color.brandMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            chapterButton("chevron.right", String(localized: "Следующая глава"), isEnabled: source.index + 1 < source.count) { source.index + 1 }
        }
    }

    private func chapterButton(_ icon: String, _ label: String, isEnabled: Bool, target: @escaping () -> Int) -> some View {
        Button {
            Haptics.tap()
            if let source { jump(source) { actions.openChapter(target()) } }
        } label: {
            Image(systemName: icon)
                .scaledFont(size: 15, weight: .semibold)
                .foregroundStyle(isEnabled ? Color.brandDark : Color.brandMuted.opacity(0.5))
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.brandFill))
                .overlay { if AppDesign.isSketch { Circle().stroke(NewStyle.outline.opacity(isEnabled ? 1 : 0.3), style: NewStyle.stroke) } }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }

    /// Прыжок по книге: запоминаем, откуда ушли. Шаги на фразу сюда не входят — их вернуть одним нажатием и так легко
    private func jump(_ source: PlayerSource, _ action: () -> Void) {
        let place = left ?? source.place
        pointer.step += 1
        action()
        jumps += 1
        withAnimation { left = place }
    }

    // MARK: - Панель

    private func panel(_ source: PlayerSource, _ sizes: PlayerSizes) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: sizes.isLarge ? 3 : 4)
        return LazyVGrid(columns: columns, spacing: sizes.isLarge ? 6 : 0) {
            Button { window = .chapters } label: { PlayerCell(icon: "list.bullet", title: String(localized: "Главы")) }
            Button { window = .speed } label: {
                PlayerCell(value: ReaderSpeech.speedTitle(source.speed), title: String(localized: "Скорость"))
            }
            .accessibilityLabel("Скорость")
            .accessibilityValue(ReaderSpeech.speedTitle(source.speed))
            PlayerSleepButton(source: source, sleep: sleep, endsAt: sleepEndsAt) { window = .sleep }
            if sizes.isLarge {
                // Крупный текст: в ряду с ▶ остаются только шаги, повтор и закладка — здесь
                PlayerRepeatButton(source: source, isCell: true, onChange: actions.setRepeats)
                PlayerBookmarkButton(source: source, isCell: true, onTap: actions.toggleBookmark)
            }
            Button(action: actions.showText) { PlayerCell(icon: "text.book.closed", title: String(localized: "В книгу")) }
        }
        .buttonStyle(.plain)
        .padding(.top, 9)
        .padding(.horizontal, 6)
        .padding(.bottom, 8)
        .modifier(PlayerPlate(shape: RoundedRectangle(cornerRadius: 28, style: .continuous), radius: 28, level: .regular, shadow: NewStyle.blue))
    }

    // MARK: - Окна

    @ViewBuilder
    private func sheet(_ window: Window, _ source: PlayerSource) -> some View {
        switch window {
        case .chapters:
            PlayerChaptersSheet(source: source) { index in jump(source) { actions.openChapter(index) } }
        case .speed:
            PlayerSpeedSheet(source: source, onSelect: actions.setSpeed)
        case .sleep:
            PlayerSleepSheet(source: source, sleep: sleep, endsAt: sleepEndsAt, onSelect: actions.setSleep)
        case .voice:
            PlayerVoiceSheet(book: book, language: source.language, isLive: source.isLive, onNeural: actions.chooseNeural,
                             onLive: { audiobook in
                                 // Плеер записи и вопрос «Сменить чтеца?» — когда окно закроется
                                 pendingAction = { actions.chooseLive(audiobook) }
                                 self.window = nil
                             },
                             onDownload: {
                                 pendingAction = { isDownloadingVoice = true }
                                 self.window = nil
                             },
                             onPreview: actions.pause)
        }
    }
}

/// Отступы: на маленьком iPhone всё плотнее, чтобы на живой текст осталось несколько строк
struct PlayerSizes {
    let isSmall: Bool
    /// Крупный текст: подписи длиннее — кнопки в два ряда
    let isLarge: Bool
    /// iPhone на боку: сверху нет полосы с часами — отступ нужен свой
    let isWide: Bool

    init(height: CGFloat, isLarge: Bool, isWide: Bool) {
        isSmall = height < 700
        self.isLarge = isLarge
        self.isWide = isWide
    }

    var top: CGFloat { isWide ? 10 : isSmall ? 2 : 4 }
    var side: CGFloat { isSmall ? 16 : 20 }
    /// Снизу, если там нет полоски «домой»
    var bottom: CGFloat { 10 }
}

/// Размытая обложка за плеером: сверху видна, к середине уходит в фон. «Скетч» плоский — без неё
private struct PlayerBackground: View {
    let book: Book
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if AppDesign.isSketch {
                Color.clear
            } else if let data = book.coverData, let image = CoverCache.image(data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 40)
                    .opacity(scheme == .dark ? 0.34 : 0.16)
            } else {
                Color.brandTint.opacity(scheme == .dark ? 0.2 : 0.12)
            }
        }
        .frame(height: 560)
        .clipped()
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black.opacity(0.75), location: 0.45), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.brandBackground)
        .ignoresSafeArea()
    }
}

/// Подложка кнопок и панели: «Стекло» — стекло, «Классический» — плашка, «Скетч» — плашка с контуром
struct PlayerPlate<S: InsettableShape>: ViewModifier {
    let shape: S
    let radius: CGFloat
    var level = GlassLevel.thin
    /// «Скетч»: цветная тень; nil — без неё
    var shadow: Color?

    func body(content: Content) -> some View {
        content.glassOr(level, in: shape) { view in
            view.background(Color.cardBackground, in: shape)
                .overlay { if !AppDesign.isSketch { shape.strokeBorder(Color.brandBorder.opacity(0.7), lineWidth: 1) } }
                .sketchFrame(AppDesign.isSketch, radius: radius, shadow: shadow ?? .clear, offset: shadow == nil ? 0 : 3)
        }
    }
}
