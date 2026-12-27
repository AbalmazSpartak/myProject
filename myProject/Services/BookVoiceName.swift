import Foundation
import SwiftData

/// Голос, которым сейчас читаются книги на языке, — словами: имя, какой он и чем дать его послушать.
/// Правила те же, что у NeuralVoice.bookVoice, но выбор здесь не запоминается: можно спрашивать при отрисовке
struct BookVoiceName: Equatable {
    let title: String
    let detail: String
    let sample: VoicePreview.Sample
    /// Нейроголос, а не голос iPhone
    let isNeural: Bool

    init(language: String) {
        let code = NeuralVoice.languageCode(language), voice = NeuralVoice.shared
        let choice = voice.bookChoice(code)
        if code == BookLanguage.english, choice.hasPrefix("kokoro:"), KokoroML.shared.isReady || (voice.phase == .ready && !voice.kokoroTooSlow) {
            let chosen = Int(choice.dropFirst(7)) ?? voice.selectedVoice
            // У Kokoro на процессоре голосов меньше: вместо недостающих читает похожий
            let id = KokoroML.shared.isReady ? chosen : NeuralVoice.cpuSpeaker(chosen)
            let item = NeuralVoice.voices.indices.contains(id) ? NeuralVoice.voices[id] : NeuralVoice.voices[1]
            title = item.id == 0 ? "Kokoro" : item.name
            detail = item.spokenDetail
            sample = .kokoro(item.id)
            isNeural = true
        } else if voice.piperPhase(code) == .ready, let piper = NeuralVoice.installedPiper(language: code),
                  choice == "piper:\(piper.rawValue)" || choice.hasPrefix("kokoro:") {
            title = piper.title
            detail = piper.spokenDetail
            sample = .piper(piper)
            isNeural = true
        } else {
            title = String(localized: "Голос iPhone")
            detail = String(localized: "проще, работает сразу")
            sample = .system(code)
            isNeural = false
        }
    }
}

extension NeuralVoice.PiperVoice {
    /// «женский, американский»; про голос ничего не известно — чей он
    var spokenDetail: String {
        switch self {
        case .dmitri, .denis, .darkman, .mc_speech, .thorsten, .davefx, .faber, .cadu, .ronnie, .jirka: String(localized: "мужской")
        case .gosia: String(localized: "женский")
        case .kristin: String(localized: "женский") + ", " + String(localized: "американский")
        case .cori: String(localized: "женский") + ", " + String(localized: "британский")
        case .joe, .norman: String(localized: "мужской") + ", " + String(localized: "американский")
        case .ukrainian_tts, .pim: String(localized: "голос Piper")
        }
    }
}

/// Языки «Озвучки»: сначала те, на которых есть книги
enum VoiceLanguages {
    /// Для них есть нейроголоса
    static var voiced: [String] { NeuralVoice.PiperVoice.languages.map(\.code) }

    static func title(_ code: String) -> String {
        AppLanguage.displayLocale.localizedString(forLanguageCode: code)?.capitalized ?? code
    }

    /// Язык последней открытой книги
    static var last: String {
        NeuralVoice.languageCode(UserDefaults.standard.string(forKey: KokoroML.lastBookLanguageKey) ?? BookLanguage.english)
    }

    /// Языки в порядке показа: те, что у книг, потом английский, язык телефона и остальные с голосами
    static func ordered(books: [String]) -> [String] {
        let phone = AppLanguage.phoneLanguages.map(NeuralVoice.languageCode).filter(voiced.contains)
        var seen = Set<String>()
        return (books + [last, BookLanguage.english] + phone + voiced).filter { seen.insert($0).inserted }
    }

    // MARK: - Языки книг

    /// Язык каждой книги по её тексту: узнаётся один раз за запуск
    private static var known: [UUID: String] = [:]
    /// Языки книг, чаще встречающиеся — первыми; пока не узнали — пусто
    static var ofBooks: [String] {
        Dictionary(known.values.map { ($0, 1) }, uniquingKeysWith: +).sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
    }

    static func refresh(in container: ModelContainer) async {
        let before = known
        known = await Task.detached(priority: .utility) { detect(in: container, known: before) }.value
    }

    private nonisolated static func detect(in container: ModelContainer, known: [UUID: String]) -> [UUID: String] {
        let ids = ((try? ModelContext(container).fetch(FetchDescriptor<Book>())) ?? []).map(\.id)
        var languages: [UUID: String] = [:]
        for id in ids {
            var descriptor = FetchDescriptor<Book>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            // Каждая книга — своим контекстом: её текст на мегабайты сразу освобождается
            guard let book = try? ModelContext(container).fetch(descriptor).first, !book.isComic else { continue }
            if !book.language.isEmpty {
                languages[id] = NeuralVoice.languageCode(book.language)
            } else if let found = known[id] {
                languages[id] = found
            } else if let chapters = try? JSONDecoder().decode([BookChapter].self, from: book.chaptersData), !chapters.isEmpty {
                languages[id] = NeuralVoice.languageCode(BookLanguage.detect(chapters))
            }
        }
        return languages
    }
}
