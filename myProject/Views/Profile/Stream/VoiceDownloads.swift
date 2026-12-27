import SwiftData
import SwiftUI

/// Нейроголос, который можно скачать на iPhone. Скачали — книги на его языке дальше читает он
enum VoiceDownload: Hashable, Identifiable {
    /// 28 английских голосов на нейроядре
    case kokoro
    /// 11 из них на процессоре: меньше места, но звук проще
    case kokoroLight
    case piper(NeuralVoice.PiperVoice)

    var id: Self { self }

    enum State: Equatable {
        case missing
        /// Доля 0…1; nil — сколько осталось, неизвестно
        case working(Double?, isUnpacking: Bool)
        case ready
        case failed(String)
    }

    /// Какие голоса есть для языка; сначала тот, что советуем
    static func all(for language: String) -> [VoiceDownload] {
        let piper = NeuralVoice.PiperVoice.voices(for: language).map(VoiceDownload.piper)
        guard language == BookLanguage.english else { return piper }
        return KokoroML.isSupported ? [.kokoro] + piper + [.kokoroLight] : [.kokoroLight] + piper
    }

    /// Скачанные голоса: сначала английские, дальше по языкам
    static var installed: [VoiceDownload] {
        let voice = NeuralVoice.shared
        var list: [VoiceDownload] = []
        if KokoroML.shared.phase == .ready { list.append(.kokoro) }
        if voice.phase == .ready { list.append(.kokoroLight) }
        for code in VoiceLanguages.voiced where voice.piperPhase(code) == .ready {
            if let piper = NeuralVoice.installedPiper(language: code) { list.append(.piper(piper)) }
        }
        return list
    }

    var language: String {
        if case .piper(let voice) = self { voice.language } else { BookLanguage.english }
    }

    var state: State {
        switch self {
        case .kokoro:
            switch KokoroML.shared.phase {
            case .notDownloaded: .missing
            case .downloading: .working(nil, isUnpacking: false)
            case .ready: .ready
            case .failed(let message): .failed(message)
            }
        case .kokoroLight: Self.state(NeuralVoice.shared.phase)
        case .piper(let voice):
            // У языка один голос: загрузку и ошибку показывает тот, который качали
            if NeuralVoice.shared.piperPhase(voice.language) == .ready {
                NeuralVoice.installedPiper(language: voice.language) == voice ? .ready : .missing
            } else if NeuralVoice.shared.wantedPiper == voice {
                Self.state(NeuralVoice.shared.piperPhase(voice.language))
            } else {
                NeuralVoice.installedPiper(language: voice.language) == voice ? .ready : .missing
            }
        }
    }

    private static func state(_ phase: NeuralVoice.Phase) -> State {
        switch phase {
        case .notDownloaded: .missing
        case .downloading(let fraction): .working(fraction, isUnpacking: false)
        case .unpacking(let fraction): .working(fraction, isUnpacking: true)
        case .ready: .ready
        case .failed(let message): .failed(message)
        }
    }

    // MARK: - Подписи

    var title: String {
        switch self {
        case .kokoro: "Kokoro"
        case .kokoroLight: KokoroML.isSupported ? String(localized: "Лёгкая версия Kokoro") : "Kokoro"
        case .piper(let voice): voice.title
        }
    }

    /// Сколько займёт на iPhone
    var bytes: Int64 {
        switch self {
        case .kokoro: 440_000_000
        case .kokoroLight: 150_000_000
        case .piper: 75_000_000
        }
    }

    var detail: String {
        let size = BookAudioText.size(bytes)
        switch self {
        case .kokoro: return String(localized: "\(NeuralVoice.voices.count) голосов, чистый звук, \(size)")
        case .kokoroLight:
            return KokoroML.isSupported ? String(localized: "\(NeuralVoice.cpuVoiceCount) голосов, звук проще, \(size)")
                : String(localized: "\(NeuralVoice.cpuVoiceCount) голосов, \(size)")
        case .piper(let voice): return "\(voice.spokenDetail), \(size)"
        }
    }

    /// «28 голосов Kokoro», «Дмитрий» — в списке скачанных, рядом с языком
    var installedTitle: String {
        switch self {
        case .kokoro: String(localized: "\(NeuralVoice.voices.count) голосов Kokoro")
        case .kokoroLight, .piper: title
        }
    }

    // MARK: - Действия

    func start() {
        switch self {
        case .kokoro: KokoroML.shared.download(thenUse: true)
        case .kokoroLight: NeuralVoice.shared.download(thenUse: true)
        case .piper(let voice): NeuralVoice.shared.downloadPiper(voice, thenUse: true)
        }
    }

    /// Загрузку Kokoro на нейроядре прервать нельзя: её ведёт сама библиотека
    var canCancel: Bool { self != .kokoro }

    /// Одна загрузка за раз: архивы распаковываются в общую папку
    var isBlocked: Bool { self != .kokoro && NeuralVoice.shared.isDownloading }

    func remove() {
        switch self {
        case .kokoro: KokoroML.shared.remove()
        case .kokoroLight: NeuralVoice.shared.remove()
        case .piper(let voice): NeuralVoice.shared.removePiper(language: voice.language)
        }
    }
}

// MARK: - Строка загрузки

/// Голос в списке «можно скачать»: какой он, сколько займёт; ход загрузки виден прямо здесь
struct VoiceDownloadRow: View {
    let item: VoiceDownload
    /// Нажали «Скачать»
    var onStart: () -> Void = {}

    var body: some View {
        switch item.state {
        case .missing:
            let isBlocked = item.isBlocked
            Button {
                Haptics.tap()
                onStart()
                item.start()
            } label: {
                SettingsRow(label: SettingsLabel(title: item.title, detail: item.detail)) {
                    Image(systemName: "arrow.down.circle")
                        .scaledFont(size: 22)
                        .foregroundStyle(SettingsStyle.accent)
                        .frame(width: 26)
                }
            }
            .settingsButton()
            .disabled(isBlocked)
            .opacity(isBlocked ? 0.45 : 1)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(String(localized: "Скачать голос"))
        case .working(let fraction, let isUnpacking):
            progress(fraction, isUnpacking: isUnpacking)
        case .ready:
            SettingsRow(label: SettingsLabel(title: item.title, detail: String(localized: "скачан"))) { SettingsCheck() }
                .accessibilityElement(children: .combine)
        case .failed(let message):
            SettingsRow(label: SettingsLabel(title: item.title, detail: message)) {
                Button("Ещё раз") {
                    onStart()
                    item.start()
                }
                .scaledFont(size: 16, weight: .semibold)
                .foregroundStyle(SettingsStyle.accent)
                .frame(minHeight: 44)
                .settingsButtonPlain()
            }
        }
    }

    private func progress(_ fraction: Double?, isUnpacking: Bool) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 10) {
                    Text(item.title).scaledFont(size: 16).foregroundStyle(Color.brandDark)
                    Spacer(minLength: 0)
                    if let fraction {
                        Text("\(Int(fraction * 100))%").scaledFont(size: 14).monospacedDigit().foregroundStyle(Color.brandMuted)
                    } else {
                        ProgressView()
                    }
                }
                if let fraction { BookProgressBar(value: fraction).accessibilityHidden(true) }
                Text(fraction == nil ? String(localized: "Скачиваю и готовлю, это несколько минут. Не закрывайте приложение")
                    : isUnpacking ? String(localized: "Распаковываю") : String(localized: "Скачиваю"))
                    .scaledFont(size: 14)
                    .foregroundStyle(Color.brandMuted)
            }
            if item.canCancel {
                Button {
                    Haptics.tap()
                    NeuralVoice.shared.cancelDownload()
                } label: {
                    Image(systemName: "xmark")
                        .scaledFont(size: 15, weight: .semibold)
                        .foregroundStyle(Color.brandMuted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .settingsButtonPlain()
                .padding(.trailing, -10)
                .accessibilityLabel("Отменить загрузку")
            }
        }
        .padding(.vertical, 4)
        .settingsRowPadding()
    }
}

// MARK: - Где скачивают

/// «Добавить голос»: все голоса по языкам, сначала языки ваших книг
struct VoiceCatalogSheet: View {
    let languages: [String]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsPage(title: String(localized: "Добавить голос")) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(languages.filter(VoiceLanguages.voiced.contains), id: \.self) { code in
                        SettingsGroup(title: VoiceLanguages.title(code)) {
                            ForEach(VoiceDownload.all(for: code)) { VoiceDownloadRow(item: $0) }
                        }
                    }
                }
                .padding(.top, -14)
                SettingsNote(text: String(localized: "Голоса читают без интернета. На один язык хранится один голос Piper: новый заменит прежний."))
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }.fontWeight(.semibold).foregroundStyle(SettingsStyle.accent)
                }
            }
        }
        .environment(\.isSettingsSheet, true)
    }
}

/// Нейроголос для языка книги ещё не скачан: сразу его загрузка, а не путь по настройкам
struct BookVoiceDownload: View {
    let language: String?

    var body: some View {
        let code = NeuralVoice.languageCode(language ?? BookLanguage.english)
        let voices = VoiceDownload.all(for: code)
        SettingsPage(title: String(localized: "Скачать голос")) {
            if voices.isEmpty {
                SettingsNote(text: String(localized: "Для этого языка нейроголосов пока нет: книгу читает голос iPhone."))
            } else {
                SettingsGroup(title: VoiceLanguages.title(code),
                              note: String(localized: "Скачается — и книгу будет читать этот голос. Интернет для чтения не нужен.")) {
                    ForEach(voices) { VoiceDownloadRow(item: $0) }
                }
                .padding(.top, -14)
            }
        }
        .environment(\.isSettingsSheet, true)
        .onAppear { NeuralVoice.shared.forgetSystemFallback(code) }
    }
}

// MARK: - Скачанные голоса

/// «Скачанные голоса»: язык, какой голос и сколько занимает; корзина освобождает место.
/// Стоит в «Озвучке» и в «Месте на iPhone»
struct DownloadedVoices: View {
    var title: String?
    /// Последней строкой — «Добавить голос»
    var onAdd: (() -> Void)?

    @Environment(\.modelContext) private var modelContext
    @State private var removing: VoiceDownload?

    private var installed: [VoiceDownload] { VoiceDownload.installed }

    var body: some View {
        let voices = installed
        SettingsGroup(title: title) {
            ForEach(voices) { voice in
                SettingsRow(label: SettingsLabel(title: VoiceLanguages.title(voice.language), detail: "\(voice.installedTitle), \(BookAudioText.size(bytes(voice)))")) {
                    SettingsTrash(title: String(localized: "Удалить \(voice.installedTitle)")) { removing = voice }
                }
            }
            if let onAdd {
                Button {
                    Haptics.tap()
                    onAdd()
                } label: {
                    SettingsRow(label: SettingsLabel(title: String(localized: "Добавить голос"), isAction: true)) {
                        Image(systemName: "plus").scaledFont(size: 18, weight: .medium).foregroundStyle(SettingsStyle.accent).frame(width: 24)
                    }
                }
                .settingsButton()
            }
        }
        .onChange(of: voices) { StorageMeter.shared.refresh(modelContext.container) }
        .lxAlert(String(localized: "Удалить голос?"), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Отмена", role: .cancel) {}
            Button("Удалить", role: .destructive) {
                removing?.remove()
                removing = nil
            }
        } message: {
            if let removing { Text(message(removing)) }
        }
    }

    /// Точный размер — когда файлы посчитаны, до того — обычный для этого голоса
    private func bytes(_ voice: VoiceDownload) -> Int64 {
        let kind: StorageUsage.Voice.Kind = switch voice {
        case .kokoro: .kokoro
        case .kokoroLight: .kokoroLight
        case .piper(let piper): .piper(language: piper.language)
        }
        return StorageMeter.shared.usage?.voices.first { $0.kind == kind }?.bytes ?? voice.bytes
    }

    private func message(_ voice: VoiceDownload) -> String {
        let size = BookAudioText.size(bytes(voice))
        // Читает не он — для книг ничего не изменится
        let isReading: Bool = switch (voice, BookVoiceName(language: voice.language).sample) {
        case (.kokoro, .kokoro): true
        case (.kokoroLight, .kokoro): !KokoroML.shared.isReady
        case (.piper(let one), .piper(let other)): one == other
        default: false
        }
        guard isReading else { return String(localized: "Освободится \(size). Книги сейчас читает другой голос, для них ничего не изменится.") }
        // Дальше читает другой скачанный голос этого языка (NeuralVoice.kokoroRemoved, removePiper)
        if let next = installed.first(where: { $0 != voice && $0.language == voice.language && !($0 == .kokoroLight && NeuralVoice.shared.kokoroTooSlow) }) {
            return String(localized: "Освободится \(size). Книги на этом языке будет читать \(next == .kokoroLight ? "Kokoro" : next.title). Скачать можно снова.")
        }
        return String(localized: "Освободится \(size). Книги на этом языке будет читать голос iPhone, пока не выберете другой. Скачать можно снова.")
    }
}
