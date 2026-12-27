import SwiftData
import SwiftUI

/// Профиль → «Озвучка» в Stream: кто читает книги на каждом языке, с какой скоростью, и какие голоса скачаны
struct VoiceSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var neural = NeuralVoice.shared
    @State private var kokoro = KokoroML.shared
    @State private var preview = VoicePreview()
    @State private var code = VoiceLanguages.last
    /// Языки книг библиотеки — узнаются по их тексту в фоне
    @State private var bookLanguages = VoiceLanguages.ofBooks
    @State private var isChoosing = false
    @State private var isAdding = false

    @AppStorage(BookSpeed.key) private var speed = 1.0
    @AppStorage(NeuralVoice.wordHighlightKey) private var highlightsWords = true
    @AppStorage(KokoroML.preloadKey) private var preloads = true

    /// Сколько языков видно сразу, остальные — в «Ещё»
    private static let shownLanguages = 2

    var body: some View {
        SettingsPage(title: String(localized: "Озвучка")) {
            languages
            voiceCard.padding(.top, 14)
            options.padding(.top, 14)
            DownloadedVoices(title: String(localized: "Скачанные голоса")) { isAdding = true }
            SettingsNote(text: String(localized: "Если для языка нет голоса, книгу читает голос iPhone."))
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { HelpButton(topic: .neuralVoice, color: .brandDark) }
        }
        .sheet(isPresented: $isChoosing) {
            PlayerVoiceSheet(book: nil, language: code, onNeural: { neural.setBookChoice(code, $0) }, onPreview: { preview.stop() })
                .appThemedColorScheme()
        }
        .sheet(isPresented: $isAdding) {
            VoiceCatalogSheet(languages: VoiceLanguages.ordered(books: bookLanguages)).appThemedColorScheme()
        }
        .task {
            StorageMeter.shared.refresh(modelContext.container)
            await VoiceLanguages.refresh(in: modelContext.container)
            bookLanguages = VoiceLanguages.ofBooks
        }
        .onDisappear { preview.stop() }
        .onChange(of: code) { preview.stop() }
        .onChange(of: preloads) { _, isOn in if isOn { kokoro.preloadIfReading() } }
    }

    // MARK: - Язык

    private var languages: some View {
        let ordered = VoiceLanguages.ordered(books: bookLanguages)
        var shown = Array(ordered.prefix(Self.shownLanguages))
        // Выбрали язык из «Ещё» — он встаёт рядом с остальными
        if !shown.contains(code) { shown.append(code) }
        let rest = ordered.filter { !shown.contains($0) }
        return FlowLayout(spacing: 8, centered: false) {
            ForEach(shown, id: \.self) { item in
                Button {
                    guard item != code else { return }
                    Haptics.tap()
                    code = item
                } label: {
                    SettingsChipLabel(title: VoiceLanguages.title(item), isOn: item == code)
                }
                .settingsButtonPlain()
                .accessibilityAddTraits(item == code ? .isSelected : [])
            }
            if !rest.isEmpty {
                LXMenu {
                    ForEach(rest, id: \.self) { item in
                        Button(VoiceLanguages.title(item)) { code = item }
                    }
                } label: {
                    SettingsChipLabel(title: String(localized: "Ещё \(rest.count)"), hasMenu: true)
                }
                .accessibilityLabel(String(localized: "Другие языки"))
            }
        }
    }

    // MARK: - Голос и скорость

    private var voiceCard: some View {
        let name = BookVoiceName(language: code)
        return BookPanel(radius: SettingsStyle.radius) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    VoiceSampleButton(sample: name.sample, name: name.title, preview: preview)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name.title).scaledFont(size: 20, weight: .semibold).foregroundStyle(Color.brandDark)
                        Text(name.detail).scaledFont(size: 14).foregroundStyle(Color.brandMuted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    Button {
                        Haptics.tap()
                        preview.stop()
                        isChoosing = true
                    } label: {
                        Text("Сменить")
                            .scaledFont(size: 16, weight: .semibold)
                            .foregroundStyle(SettingsStyle.accent)
                            .padding(.horizontal, 4)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .settingsButtonPlain()
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel(String(localized: "Сменить голос"))
                }
                .padding(.leading, 16)
                .padding(.trailing, 14)
                .padding(.vertical, 16)
                if !name.isNeural, let offer = offer {
                    LXDivider().padding(.horizontal, SettingsStyle.inset)
                    VoiceDownloadRow(item: offer)
                }
                LXDivider().padding(.horizontal, SettingsStyle.inset)
                HStack(alignment: .firstTextBaseline) {
                    Text("Скорость").scaledFont(size: 16).foregroundStyle(Color.brandDark)
                    Spacer(minLength: 8)
                    Text("та же, что в плеере").scaledFont(size: 14).foregroundStyle(Color.brandMuted)
                }
                .padding(.horizontal, 16)
                .padding(.top, 13)
                .padding(.bottom, 9)
                SettingsSegments(options: BookSpeed.steps.map { ($0, ReaderSpeech.speedTitle($0)) }, selection: $speed, isInset: true)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 14)
            }
        }
    }

    /// Читает голос iPhone — сразу предложить лучший нейроголос этого языка
    private var offer: VoiceDownload? {
        let all = VoiceDownload.all(for: code)
        // Уже качают другой голос этого языка — видно его
        return all.first { if case .working = $0.state { true } else { false } }
            ?? (all.contains { $0.state == .ready } ? nil : all.first)
    }

    // MARK: - Ещё

    private var options: some View {
        SettingsGroup {
            SettingsToggle(label: SettingsLabel(title: String(localized: "Подсветка слов"),
                                                detail: highlightsWords ? String(localized: "по одному, вместе с голосом") : String(localized: "подсвечено всё предложение")),
                           isOn: $highlightsWords)
            if kokoro.isReady {
                SettingsToggle(label: SettingsLabel(title: String(localized: "Готовить голос заранее"),
                                                    detail: String(localized: "при запуске, чтобы книга зазвучала сразу")), isOn: $preloads)
            }
            // Замер при чтении: Kokoro на процессоре не успевал — книги читает другой голос
            if neural.phase == .ready, neural.kokoroTooSlow, !kokoro.isReady {
                Button {
                    Haptics.tap()
                    neural.resetKokoroCheck()
                } label: {
                    SettingsRow(label: SettingsLabel(title: String(localized: "Проверить Kokoro снова"),
                                                     detail: String(localized: "на этом iPhone он не успевал читать без пауз"), isAction: true)) {}
                }
                .settingsButton()
            }
        }
    }
}

// MARK: - Детали

/// Чип 44 pt: язык книг
struct SettingsChipLabel: View {
    let title: String
    var isOn = false
    var hasMenu = false

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 6) {
            Text(title).lineLimit(1)
            if hasMenu { Image(systemName: "chevron.down").scaledFont(size: 12, weight: .semibold) }
        }
        .scaledFont(size: 15, weight: isOn ? .semibold : .medium)
        .foregroundStyle(isOn ? (AppDesign.isSketch ? NewStyle.onYellow : Color.brandOnSoft) : Color.brandDark)
        .padding(.horizontal, 17)
        .frame(minHeight: 44)
        .background(isOn ? (AppDesign.isSketch ? NewStyle.yellow : Color.brandAccent) : Color.cardBackground, in: Capsule())
        .overlay { if !isOn, !AppDesign.isSketch, colorScheme == .light { Capsule().strokeBorder(Color.brandBorder, lineWidth: 1) } }
        .sketchFrame(AppDesign.isSketch, radius: 22, shadow: isOn ? NewStyle.yellowShadow : .clear, offset: 2)
        .contentShape(Capsule())
    }
}

/// Круглая кнопка «послушать голос»: пока фраза готовится — индикатор, звучит — «стоп»
struct VoiceSampleButton: View {
    let sample: VoicePreview.Sample
    let name: String
    let preview: VoicePreview

    var body: some View {
        let isActive = preview.active == sample
        Button {
            Haptics.tap()
            if isActive { preview.stop() } else { preview.play(sample) }
        } label: {
            Group {
                if isActive, !preview.isPlaying {
                    ProgressView().tint(color)
                } else {
                    Image(systemName: isActive ? "stop.fill" : "play.fill")
                        .scaledFont(size: 21)
                        .foregroundStyle(color)
                        // Треугольник «играть» по центру круга выглядит сдвинутым влево
                        .offset(x: isActive ? 0 : 2)
                }
            }
            .frame(width: 54, height: 54)
            .background(AppDesign.isSketch ? NewStyle.yellow : Color.brandButton, in: Circle())
            .sketchFrame(AppDesign.isSketch, radius: 27, shadow: NewStyle.yellowShadow, offset: 2)
            .contentShape(Circle())
        }
        .settingsButtonPlain()
        .accessibilityLabel(isActive ? String(localized: "Остановить") : String(localized: "Прослушать \(name)"))
    }

    private var color: Color { AppDesign.isSketch ? NewStyle.onYellow : .brandOnButton }
}
