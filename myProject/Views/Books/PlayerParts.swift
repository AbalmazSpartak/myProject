import SwiftUI

// Части плеера: переключатель «Текст | Обложка», живой текст с подсказками, время, кнопки

/// «Текст | Обложка»: выбор запоминается
struct PlayerModeSwitch: View {
    @Binding var showsCover: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            segment(String(localized: "Текст"), isOn: !showsCover) { showsCover = false }
            segment(String(localized: "Обложка"), isOn: showsCover) { showsCover = true }
        }
        .padding(.horizontal, 3)
        .background {
            Capsule().fill(AppDesign.isSketch ? Color.cardBackground : Color.brandDark.opacity(0.11))
                .overlay { if AppDesign.isSketch { Capsule().stroke(NewStyle.outline, style: NewStyle.stroke) } }
                .frame(height: 34)
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Что показать")
    }

    private func segment(_ title: String, isOn: Bool, select: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { select() }
        } label: {
            Text(title)
                .scaledFont(size: 14, weight: isOn ? .semibold : .medium)
                .foregroundStyle(isOn && AppDesign.isSketch ? NewStyle.onYellow : Color.brandDark)
                .padding(.horizontal, 14)
                .frame(minWidth: 94, minHeight: 28)
                .background {
                    if isOn {
                        Capsule().fill(AppDesign.isSketch ? NewStyle.yellow : scheme == .dark ? Color.brandDark.opacity(0.27) : Color.cardBackground)
                            .shadow(color: .black.opacity(AppDesign.isSketch || scheme == .dark ? 0 : 0.14), radius: 2, y: 1)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Текст, обложка, подсказка

/// Середина плеера: живой текст или обложка, под ними — подсказка, поверх — «Вернуться»
struct PlayerStage: View {
    let source: PlayerSource
    let pointer: PlayerPointer
    let look: PlayerTextLook
    let showsCover: Bool
    /// Поля экрана: текст занимает и их, поля у него свои
    let sideMargin: CGFloat
    let left: PlayerPlace?
    let onTap: (PlayerSpot) -> Void
    let onReturn: () -> Void

    /// Голос готовится дольше двух секунд — говорим об этом; короткие ожидания видно по кружку на ▶
    @State private var isSlow = false
    @State private var downloader = LiveAudioDownloader.shared
    @State private var transcriber = LiveTranscriber.shared

    var body: some View {
        let tip = PlayerTip.current(source, isSlow: isSlow, downloader: downloader, transcriber: transcriber)
        VStack(spacing: 0) {
            Group {
                if showsCover {
                    cover
                } else {
                    PlayerTextBox(source: source, pointer: pointer, look: look, fade: tip == nil ? 90 : 60, onTap: onTap)
                        .padding(.horizontal, -sideMargin)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let tip {
                PlayerTipLine(tip: tip) { downloader.start(book: source.book.id) }
                    .padding(.top, 10)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            if let left {
                PlayerReturnButton(source: source, place: left, action: onReturn)
                    .padding(.bottom, tip == nil ? 2 : 66)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: tip == nil)
        .task(id: source.isLoading) {
            isSlow = false
            guard source.isLoading else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { isSlow = true }
        }
    }

    private var cover: some View {
        Group {
            if AppDesign.isSketch {
                NewCover(book: source.book, shadow: NewStyle.peach, offset: 6).padding(.trailing, 6)
            } else {
                Color.clear
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .overlay { BookCover(data: source.book.coverData, title: source.book.title) }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
            }
        }
        .frame(maxHeight: 332)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .accessibilityHidden(true)
    }
}

/// Живой текст: только он перерисовывается на каждое слово
private struct PlayerTextBox: View {
    let source: PlayerSource
    let pointer: PlayerPointer
    let look: PlayerTextLook
    let fade: CGFloat
    let onTap: (PlayerSpot) -> Void

    var body: some View {
        // Двигают ползунок — текст показывает, куда он встанет
        let target = pointer.fraction.flatMap { source.spot(at: $0) }
        let spot = target ?? source.spot
        PlayerLiveText(chapter: "\(source.book.id)-\(source.chapter)-\(source.revision)", paragraphs: source.paragraphs, look: look, spot: spot,
                       marked: target == nil ? source.marked : source.phrase(at: spot), repeated: source.repeats && target == nil ? source.phrase(at: spot) : nil,
                       isPlaying: source.isPlaying, isScrubbing: target != nil, step: pointer.step, fade: fade, onTap: onTap)
    }
}

/// Строка над главой: голос готовится, запись можно скачать, подсветка готовится, что-то не вышло
enum PlayerTip: Equatable {
    /// isFirst — голос ещё загружается в память: первый раз после установки это долго
    case preparing(isFirst: Bool)
    case download
    case downloading(done: Int, total: Int)
    /// Скачивание прервалось — можно повторить
    case interrupted
    /// Подсветка готовится: проценты
    case marking(Int)
    case note(String, isWarning: Bool)

    static func current(_ source: PlayerSource, isSlow: Bool, downloader: LiveAudioDownloader, transcriber: LiveTranscriber) -> PlayerTip? {
        guard source.isLive else {
            // Голос сменился сам (Kokoro не успевает) — читалка говорит об этом, но под плеером её не видно
            if let notice = source.speech.notice { return .note(notice, isWarning: true) }
            return isSlow ? .preparing(isFirst: KokoroML.shared.isBusy && !KokoroML.shared.isLoaded) : nil
        }
        let book = source.book.id, section = source.live.section
        if let error = source.live.errorText { return .note(error, isWarning: true) }
        if let job = downloader.job, job.book == book { return .downloading(done: job.done, total: job.total) }
        if downloader.failure?.book == book { return .interrupted }
        if source.book.isTextPending { return .note(String(localized: "Живой текст появится, когда загрузится текст книги."), isWarning: false) }
        guard source.marks.isEmpty, let section else { return nil }
        if transcriber.isWorking(book: book, section: section) { return .marking(Int(transcriber.progress * 100)) }
        if let reason = transcriber.unavailable { return .note(reason, isWarning: false) }
        if transcriber.hasFailed(book: book, section: section) {
            return .note(String(localized: "Не получилось подготовить подсветку для этой главы."), isWarning: false)
        }
        return LiveAudioStore.isDownloaded(book: book, section: section) ? nil : .download
    }
}

private struct PlayerTipLine: View {
    let tip: PlayerTip
    let onDownload: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            switch tip {
            case .preparing(let isFirst):
                ProgressView()
                text(isFirst ? String(localized: "Готовлю голос. В первый раз это до 25 секунд, пока можно читать.") : String(localized: "Готовлю голос…"))
            case .download:
                text(String(localized: "Живой текст — для скачанных глав"))
                button(String(localized: "Скачать главы"))
            case .downloading(let done, let total):
                ProgressView()
                text(String(localized: "Скачиваю: \(BookCounts.chapters(done, of: total)). Не закрывайте приложение"))
            case .interrupted:
                text(String(localized: "Скачивание прервалось, проверьте интернет"))
                button(String(localized: "Ещё раз"))
            case .marking(let percent):
                ProgressView()
                text(String(localized: "Готовлю живой текст — один раз для этой главы"))
                Text(verbatim: "\(percent)%")
                    .scaledFont(size: 15, weight: .semibold)
                    .monospacedDigit()
                    .foregroundStyle(Color.brandDark)
            case .note(let note, let isWarning):
                Image(systemName: isWarning ? "exclamationmark.circle" : "info.circle")
                    .scaledFont(size: 17)
                    .foregroundStyle(isWarning ? Color.statusLearning : Color.brandMuted)
                text(note)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(Color.brandFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private func button(_ title: String) -> some View {
        Button(title, action: onDownload)
            .scaledFont(size: 15, weight: .semibold)
            .foregroundStyle(AppDesign.isSketch ? Color.brandDark : Color.brandTint)
            .buttonStyle(.plain)
            .frame(minHeight: 32)
            .fixedSize(horizontal: true, vertical: false)
    }

    private func text(_ value: String) -> some View {
        Text(value)
            .scaledFont(size: 15)
            .foregroundStyle(Color.brandDark)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// «Вернуться на 9:40» — 10 секунд после прыжка по книге. Лежит поверх текста: кнопки под ним не сдвигаются
private struct PlayerReturnButton: View {
    let source: PlayerSource
    let place: PlayerPlace
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "arrow.uturn.backward").scaledFont(size: 15, weight: .semibold)
                Text(title).scaledFont(size: 15, weight: .semibold).monospacedDigit().lineLimit(1)
            }
            .foregroundStyle(AppDesign.isSketch ? Color.brandDark : Color.brandTint)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modifier(PlayerPlate(shape: Capsule(), radius: 22, level: .thick, shadow: NewStyle.peach))
    }

    private var title: String {
        let time = PlayerClock.text(place.passed)
        guard place.chapter != source.index else { return String(localized: "Вернуться на \(time)") }
        let number = source.isLive ? source.recording?.numbers[safe: place.chapter] ?? nil : source.outline.numbering.numbers[safe: place.chapter] ?? nil
        guard let number else { return String(localized: "Вернуться обратно, \(time)") }
        return String(localized: "Вернуться: глава \(number), \(time)")
    }
}

// MARK: - Время

/// Ползунок главы и время: сколько прошло, сколько осталось в главе и в книге — на выбранной скорости
struct PlayerTimeline: View {
    let source: PlayerSource
    let pointer: PlayerPointer
    let onSeek: (Double) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let clock = pointer.fraction.map { source.clock(at: $0) } ?? source.clock
        VStack(spacing: 0) {
            ScrubSlider(value: clock.fraction, tint: AppDesign.isSketch ? Color.brandDark : Color.brandTint, onMove: { pointer.fraction = $0 }) { fraction in
                if let fraction { onSeek(fraction) }
                pointer.fraction = nil
            }
            .frame(height: 30)
            .accessibilityLabel("Место в главе")
            .accessibilityValue("\(PlayerClock.text(clock.passed)), \(left(clock))")
            VStack(spacing: 3) {
                line(Text(PlayerClock.text(clock.passed)).fontWeight(.semibold).foregroundStyle(Color.brandDark),
                     String(localized: "до конца главы"), PlayerClock.text(clock.chapterLeft))
                line(Text("\(source.percent(clock, at: pointer.fraction))% книги").foregroundStyle(Color.brandMuted),
                     String(localized: "до конца книги"), "≈ " + BookTime.text(minutes: clock.bookLeft / 60))
            }
            .scaledFont(size: 13)
            .monospacedDigit()
            .accessibilityElement(children: .combine)
        }
    }

    private func line(_ start: Text, _ caption: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            start
            Spacer(minLength: 0)
            Text("\(Text(caption).foregroundStyle(Color.brandMuted)) \(Text(value).fontWeight(.semibold).foregroundStyle(Color.brandDark))")
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }

    private func left(_ clock: PlayerClock) -> String {
        String(localized: "до конца главы \(PlayerClock.text(clock.chapterLeft))")
    }
}

// MARK: - Кнопки

/// Повтор, назад, ▶, вперёд, закладка. Крупный текст: здесь только шаги и ▶, остальное — в панели ниже
struct PlayerButtons: View {
    let source: PlayerSource
    let pointer: PlayerPointer
    let isLarge: Bool
    let isSmall: Bool
    let actions: PlayerActions

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if !isLarge { PlayerRepeatButton(source: source, onChange: actions.setRepeats).frame(width: isSmall ? 58 : 62) }
            step(-1).frame(width: isLarge ? nil : isSmall ? 72 : 78).frame(maxWidth: isLarge ? .infinity : nil)
            play.frame(maxWidth: .infinity)
            step(1).frame(width: isLarge ? nil : isSmall ? 72 : 78).frame(maxWidth: isLarge ? .infinity : nil)
            if !isLarge { PlayerBookmarkButton(source: source, onTap: actions.toggleBookmark).frame(width: isSmall ? 58 : 62) }
        }
        .buttonStyle(.plain)
    }

    private func step(_ delta: Int) -> some View {
        let isBack = delta < 0
        return Button {
            Haptics.tap()
            pointer.step += 1
            actions.step(delta)
        } label: {
            if source.isLive {
                PlayerButtonLabel(title: isBack ? String(localized: "Назад") : String(localized: "Вперёд")) {
                    Image(systemName: isBack ? "gobackward.15" : "goforward.30").scaledFont(size: 28)
                }
            } else {
                PlayerButtonLabel(title: isBack ? String(localized: "Фраза назад") : String(localized: "Фраза вперёд")) {
                    ZStack {
                        Image(systemName: isBack ? "gobackward" : "goforward").scaledFont(size: 28)
                        Image(systemName: "quote.opening").scaledFont(size: 10, weight: .semibold).offset(y: 2)
                    }
                }
            }
        }
        .accessibilityLabel(source.isLive ? (isBack ? String(localized: "Назад на 15 секунд") : String(localized: "Вперёд на 30 секунд"))
                                          : (isBack ? String(localized: "Фраза назад") : String(localized: "Фраза вперёд")))
    }

    private var play: some View {
        let isLoading = source.isLoading
        return Button(action: actions.toggle) {
            ZStack {
                if isLoading {
                    Circle().fill(Color.brandFill)
                        .overlay { if AppDesign.isSketch { Circle().stroke(Color.brandMuted, style: NewStyle.stroke) } }
                    ProgressView().controlSize(.large).tint(Color.brandDark)
                } else {
                    if AppDesign.isSketch {
                        Circle().fill(NewStyle.yellow)
                            .overlay(Circle().stroke(NewStyle.outline, style: NewStyle.stroke))
                            .background(Circle().fill(NewStyle.yellowShadow).offset(x: 3, y: 3))
                    } else {
                        Circle().fill(Color.brandButton)
                    }
                    Image(systemName: source.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 33))
                        .foregroundStyle(AppDesign.isSketch ? NewStyle.onYellow : Color.brandOnButton)
                        .offset(x: source.isPlaying ? 0 : 2)
                }
            }
            .frame(width: 78, height: 78)
            .contentShape(Circle())
        }
        .disabled(isLoading)
        .animation(.easeInOut(duration: 0.2), value: isLoading)
        .accessibilityLabel(isLoading ? (source.isLive ? "Запись загружается" : "Голос загружается") : source.isPlaying ? "Пауза" : "Слушать")
    }
}

/// Кнопка ряда ▶: значок и подпись в две строки
private struct PlayerButtonLabel<Icon: View>: View {
    let title: String
    var isOn = false
    @ViewBuilder let icon: Icon

    var body: some View {
        VStack(spacing: 5) {
            icon.frame(height: 38)
            // «Фраза назад» и «Фраза вперёд» — обе в две строки, а не одна в строку вплотную к ▶
            Text(title)
                .scaledFont(size: 12, weight: .medium)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 64)
        }
        .foregroundStyle(isOn ? (AppDesign.isSketch ? Color.brandDark : Color.brandTint) : Color.brandDark)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}

/// «Повтор фразы»: фраза звучит по кругу, пока не выключат. У записи без разметки фразы не известны — кнопки нет, место пустое
struct PlayerRepeatButton: View {
    let source: PlayerSource
    /// В панели (крупный текст), а не в ряду ▶
    var isCell = false
    let onChange: (Bool) -> Void

    var body: some View {
        if source.isLive, !source.hasText {
            Color.clear.frame(height: 1)
        } else {
            Button {
                Haptics.tap()
                onChange(!source.repeats)
            } label: {
                if isCell {
                    PlayerCell(icon: "repeat.1", title: String(localized: "Повтор фразы"), isOn: source.repeats)
                } else {
                    PlayerButtonLabel(title: String(localized: "Повтор фразы"), isOn: source.repeats) {
                        Image(systemName: "repeat.1").scaledFont(size: 23, weight: source.repeats ? .semibold : .regular)
                    }
                }
            }
            .accessibilityLabel("Повтор фразы")
            .accessibilityValue(source.repeats ? "включён" : "выключен")
        }
    }
}

/// «Закладка здесь»: второе нажатие снимает. Текста книги нет — закладку ставить не на что
struct PlayerBookmarkButton: View {
    let source: PlayerSource
    var isCell = false
    let onTap: () -> Void

    var body: some View {
        let isOn = source.isBookmarked
        Button(action: onTap) {
            if isCell {
                PlayerCell(icon: isOn ? "bookmark.fill" : "bookmark", title: String(localized: "Закладка"), isOn: isOn)
            } else {
                PlayerButtonLabel(title: String(localized: "Закладка здесь"), isOn: isOn) {
                    Image(systemName: isOn ? "bookmark.fill" : "bookmark").scaledFont(size: 23)
                }
            }
        }
        .disabled(source.bookParagraph == nil)
        .opacity(source.bookParagraph == nil ? 0.4 : 1)
        .accessibilityLabel("Закладка здесь")
        .accessibilityValue(isOn ? "стоит" : "не стоит")
    }
}

/// Кнопка нижней панели: значок (или число — у скорости) и подпись
struct PlayerCell: View {
    var icon: String?
    var value: String?
    let title: String
    var isOn = false

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let icon {
                    Image(systemName: icon).scaledFont(size: 20)
                } else if let value {
                    Text(value).scaledFont(size: 17, weight: .semibold).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .frame(minHeight: 26)
            Text(title)
                .scaledFont(size: 12, weight: .medium)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(isOn ? (AppDesign.isSketch ? Color.brandDark : Color.brandTint) : Color.brandDark)
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, minHeight: 52)
        .contentShape(Rectangle())
    }
}

/// «Таймер сна»: включён — вместо луны видно, сколько минут осталось
struct PlayerSleepButton: View {
    let source: PlayerSource
    let sleep: SleepTimer
    let endsAt: Date?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if sleep == .off {
                PlayerCell(icon: "moon.zzz", title: String(localized: "Таймер сна"))
            } else {
                TimelineView(.periodic(from: .now, by: 5)) { _ in
                    VStack(spacing: 4) {
                        Text(BookTime.text(minutes: minutes))
                            .scaledFont(size: 14, weight: .semibold)
                            .monospacedDigit()
                            .foregroundStyle(AppDesign.isSketch ? NewStyle.onYellow : Color.brandOnSoft)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.horizontal, 9)
                            .frame(minHeight: 26)
                            .background(AppDesign.isSketch ? NewStyle.yellow : Color.brandAccent, in: Capsule())
                        Text("Таймер сна")
                            .scaledFont(size: 12, weight: .medium)
                            .foregroundStyle(Color.brandDark)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .contentShape(Rectangle())
                }
            }
        }
        .accessibilityLabel("Таймер сна")
        .accessibilityValue(sleep == .off ? SleepTimer.off.title : String(localized: "ещё \(BookTime.text(minutes: minutes))"))
    }

    private var minutes: Double { sleep.minutesLeft(endsAt: endsAt, chapterLeft: source.clock.chapterLeft) }
}
