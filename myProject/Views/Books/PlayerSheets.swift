import SwiftUI

// Небольшие окна плеера: «Главы», «Скорость», «Таймер сна»

/// Таймер сна для чтения вслух: через время или в конце главы
enum SleepTimer: Hashable {
    case off
    case minutes(Int)
    case chapterEnd

    static let choices = [15, 30, 45, 60]

    var title: String {
        switch self {
        case .off: return String(localized: "Выключен")
        case .minutes(let minutes): return String(localized: "Через \(minutes) мин")
        case .chapterEnd: return String(localized: "В конце главы")
        }
    }

    /// Сколько минут голос ещё будет читать; chapterLeft — секунды до конца главы
    func minutesLeft(endsAt: Date?, chapterLeft: Double) -> Double {
        switch self {
        case .off: 0
        case .minutes: max((endsAt?.timeIntervalSinceNow ?? 0) / 60, 0).rounded(.up)
        case .chapterEnd: (chapterLeft / 60).rounded(.up)
        }
    }
}

// MARK: - Главы

/// Главы с временем на текущей скорости: у нейроголоса — главы книги, у записи — её главы. Нажатие — слушать эту главу
struct PlayerChaptersSheet: View {
    let source: PlayerSource
    let onSelect: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    /// Главы, которые играют без ожидания: записаны нейроголосом заранее или скачаны
    @State private var saved: Set<Int> = []

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: String(localized: "Главы")) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Время на скорости \(ReaderSpeech.speedTitle(source.speed))")
                    if !saved.isEmpty {
                        Label(source.isLive ? "скачана" : "записана заранее", systemImage: "arrow.down.circle.fill")
                    }
                }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<source.count, id: \.self) { row($0).id($0) }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 24)
                    .frame(maxWidth: PadLayout.columnWidth)
                    .frame(maxWidth: .infinity)
                }
                .onAppear { if source.index > 5 { proxy.scrollTo(source.index, anchor: .center) } }
            }
        }
        .background(Color.brandBackground.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .onAppear { saved = findSaved() }
    }

    private func row(_ index: Int) -> some View {
        let isCurrent = index == source.index
        let onCurrent = AppDesign.isSketch ? NewStyle.onYellow : Color.brandOnSoft
        return Button {
            if !isCurrent { onSelect(index) }
            dismiss()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Group {
                    if isCurrent {
                        Image(systemName: "waveform").scaledFont(size: 15)
                    } else {
                        Text(number(index).map(String.init) ?? "")
                    }
                }
                .monospacedDigit()
                .foregroundStyle(isCurrent ? onCurrent : Color.brandMuted)
                .frame(minWidth: 26)
                // Прослушанные главы — тише, чтобы сразу видеть, что впереди
                Text(name(index))
                    .scaledFont(size: 16, weight: isCurrent ? .semibold : .regular)
                    .foregroundStyle(isCurrent ? onCurrent : index < source.index ? Color.brandMuted : Color.brandDark)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                Spacer(minLength: 8)
                if saved.contains(index) {
                    Image(systemName: "arrow.down.circle.fill")
                        .scaledFont(size: 13)
                        .foregroundStyle(isCurrent ? onCurrent : Color.brandMuted)
                        .accessibilityLabel(source.isLive ? "скачана" : "записана заранее")
                }
                Text(time(index))
                    .scaledFont(size: 15)
                    .foregroundStyle(isCurrent ? onCurrent : Color.brandMuted)
                    .monospacedDigit()
                    .fixedSize()
            }
            .scaledFont(size: 16)
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(minHeight: isCurrent ? 52 : 45)
            .background {
                if isCurrent {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(AppDesign.isSketch ? NewStyle.yellow : Color.brandAccent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.sheet)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }

    private func number(_ index: Int) -> Int? {
        source.isLive ? source.recording?.numbers[index] ?? nil : source.outline.numbering.numbers[index]
    }

    private func name(_ index: Int) -> String {
        source.isLive ? source.recording?.names[index] ?? "" : source.outline.name(of: index)
    }

    private func time(_ index: Int) -> String {
        if index == source.index { return String(localized: "ещё \(PlayerClock.text(source.clock.chapterLeft))") }
        let seconds = source.isLive
            ? Double(source.live.audiobook?.sections[index].seconds ?? 0) / max(source.speed, 0.1)
            : BookTime.listening(characters: source.outline.characters(in: index), speed: source.speed) * 60
        return PlayerClock.text(seconds)
    }

    private func findSaved() -> Set<Int> {
        let book = source.book
        if source.isLive {
            let sections = source.live.audiobook?.sections ?? []
            return Set(sections.indices.filter { LiveAudioStore.isDownloaded(book: book.id, section: sections[$0].number) })
        }
        guard let voice = NeuralVoice.shared.bookVoice(language: source.language) else { return [] }
        let key = AudiobookStore.currentKey(voice, title: book.title)
        return Set(source.outline.chapters.indices.filter { AudiobookStore.hasChapter(book: book.id, key: key, index: $0) })
    }
}

// MARK: - Скорость

/// Скорость и сколько на ней осталось слушать — до конца главы и до конца книги
struct PlayerSpeedSheet: View {
    let source: PlayerSource
    let onSelect: (Double) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: String(localized: "Скорость"))
            VStack(spacing: 0) {
                line(speed: Text(verbatim: ""), chapter: String(localized: "до конца главы"), book: String(localized: "до конца книги"), isOn: false)
                    .scaledFont(size: 13)
                    .foregroundStyle(Color.brandMuted)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                BookPanel(radius: 20) {
                    VStack(spacing: 0) {
                        ForEach(ReaderSpeech.speeds, id: \.self) { row($0) }
                    }
                    .padding(4)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: PadLayout.columnWidth)
        }
        .fittedSheet()
        .background(Color.brandBackground.ignoresSafeArea())
        .presentationDragIndicator(.visible)
    }

    private func row(_ speed: Double) -> some View {
        let isOn = abs(source.speed - speed) < 0.001
        let clock = source.clock(speed: speed)
        return Button {
            Haptics.tap()
            onSelect(speed)
            dismiss()
        } label: {
            line(speed: Text(ReaderSpeech.speedTitle(speed)).fontWeight(.semibold), chapter: PlayerClock.text(clock.chapterLeft),
                 book: "≈ " + BookTime.text(minutes: clock.bookLeft / 60), isOn: isOn)
                .scaledFont(size: 16)
                .fontWeight(isOn ? .semibold : nil)
                .monospacedDigit()
                .foregroundStyle(!isOn ? Color.brandDark : AppDesign.isSketch ? NewStyle.onYellow : Color.brandOnSoft)
                .padding(.horizontal, 12)
                .frame(minHeight: 46)
                .background {
                    if isOn { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(AppDesign.isSketch ? NewStyle.yellow : Color.brandAccent) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.sheet)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ReaderSpeech.speedTitle(speed))
        .accessibilityValue(String(localized: "до конца главы \(PlayerClock.text(clock.chapterLeft))"))
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }

    /// Четыре столбца: скорость, глава, книга, галочка
    private func line(speed: Text, chapter: String, book: String, isOn: Bool) -> some View {
        HStack(spacing: 6) {
            speed.frame(width: typeSize >= .xxLarge ? 84 : 64, alignment: .leading)
            Text(chapter).frame(maxWidth: .infinity, alignment: .leading)
            Text(book).frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "checkmark").fontWeight(.semibold).opacity(isOn ? 1 : 0).accessibilityHidden(true)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

// MARK: - Таймер сна

/// Когда голос остановится сам: через 15–60 минут или в конце главы
struct PlayerSleepSheet: View {
    let source: PlayerSource
    let sleep: SleepTimer
    let endsAt: Date?
    let onSelect: (SleepTimer) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: String(localized: "Таймер сна")) {
                if sleep != .off { Text("Голос остановится через \(BookTime.text(minutes: minutesLeft)).") }
            }
            VStack(spacing: 10) {
                let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize.isAccessibilitySize ? 2 : 4)
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(SleepTimer.choices, id: \.self) { minutes in
                        option(.minutes(minutes)) {
                            VStack(spacing: 1) {
                                Text(verbatim: "\(minutes)").scaledFont(size: 19, weight: .semibold).monospacedDigit()
                                Text("мин").scaledFont(size: 13)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .accessibilityLabel(SleepTimer.minutes(minutes).title)
                    }
                }
                option(.chapterEnd) {
                    HStack {
                        Text("В конце главы").scaledFont(size: 16, weight: .semibold)
                        Spacer(minLength: 8)
                        Text("через \(PlayerClock.text(source.clock.chapterLeft))").scaledFont(size: 15).monospacedDigit()
                    }
                    .padding(.horizontal, 16)
                }
                if sleep != .off {
                    option(.off) {
                        Text("Выключить").scaledFont(size: 16, weight: .semibold).frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: PadLayout.columnWidth)
        }
        .fittedSheet()
        .background(Color.brandBackground.ignoresSafeArea())
        .presentationDragIndicator(.visible)
    }

    private var minutesLeft: Double { sleep.minutesLeft(endsAt: endsAt, chapterLeft: source.clock.chapterLeft) }

    private func option<Content: View>(_ value: SleepTimer, @ViewBuilder content: () -> Content) -> some View {
        let isOn = value == sleep && value != .off
        return Button {
            Haptics.tap()
            onSelect(value)
            dismiss()
        } label: {
            content()
                .foregroundStyle(!isOn ? Color.brandDark : AppDesign.isSketch ? NewStyle.onYellow : Color.brandOnSoft)
                .frame(minHeight: 56)
                .background(!isOn ? Color.brandFill : AppDesign.isSketch ? NewStyle.yellow : Color.brandAccent,
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .sketchFrame(AppDesign.isSketch, radius: 16, offset: 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.sheet)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}
