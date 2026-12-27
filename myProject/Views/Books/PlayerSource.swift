import SwiftUI

/// Кто читает книгу в плеере: нейроголос по тексту или диктор в записи LibriVox
enum PlayerVoice { case neural, live }

/// Место, на которое можно вернуться после прыжка
struct PlayerPlace: Equatable {
    let voice: PlayerVoice
    /// С нуля: у нейроголоса — глава книги, у диктора — глава записи
    let chapter: Int
    let spot: PlayerSpot
    /// Секунда записи
    let time: Double
    /// Сколько прошло в главе — для «Вернуться на 9:40»
    let passed: Double
}

/// Что плеер знает о книге и голосе — одинаково для нейроголоса и для записи диктора.
/// Быстрое (читаемое слово, секунда записи) спрашивают только те части экрана, где оно видно: остальное на каждое слово не перерисовывается
struct PlayerSource {
    let book: Book
    let language: String
    let outline: BookOutline
    /// Открытая глава книги, с нуля
    let chapter: Int
    let voice: PlayerVoice
    let speech: ReaderSpeech
    let live: LiveAudioPlayer
    /// Когда диктор произносит каждое слово текста; пусто — разметки нет, живой текст под запись не показать
    let marks: [LiveAlignment.Mark]
    /// Названия глав записи
    let recording: RecordingChapters?
    /// Глава книги, которую читает эта глава записи: без разметки место диктора в тексте известно только примерно
    let recordedChapter: Int
    /// Место чтения книги — абзац открытой главы
    let position: Int
    /// Место, которое выбрали в плеере, пока голос с него не начал
    let picked: PlayerSpot?
    let speechSpeed: Double
    let repeats: Bool
    /// Абзацы книги с закладками
    let bookmarks: Set<Int>
    /// Меняется, когда из книги убрали начало: текст главы — другой
    let revision: Int

    var isLive: Bool { voice == .live }
    var speed: Double { isLive ? Double(live.speed) : speechSpeed }
    var isPlaying: Bool { isLive ? live.isPlaying : speech.isPlaying }

    /// Голос ещё не готов: Kokoro грузится в память (до ~25 с после установки новой версии), заранее готовятся первые фразы
    /// (плеер открыт), готовится первая фраза после ▶ — или загружается запись
    var isLoading: Bool {
        if isLive { return live.isLoading }
        if speech.isPreparing || speech.isWarming { return true }
        guard case .kokoroML = NeuralVoice.shared.bookVoice(language: language)?.engine else { return false }
        return KokoroML.shared.isBusy && !KokoroML.shared.isLoaded
    }

    // MARK: - Главы

    /// Текст открытой главы. Пусто — текст книги из каталога ещё не скачан: запись играет и без него
    var paragraphs: [String] { outline.chapters.indices.contains(chapter) ? outline.chapters[chapter].paragraphs : [] }

    /// Глава записи в её списке, с нуля
    var section: Int? { live.audiobook?.sections.firstIndex { $0.number == live.section } }

    /// Какая глава плеера открыта и сколько их всего
    var index: Int { isLive ? section ?? 0 : chapter }
    var count: Int { isLive ? live.audiobook?.sections.count ?? 0 : outline.chapters.count }

    /// Крупно: «The Flight», а у главы с одним номером — «Глава 4 из 17»
    var headline: String {
        if isLive { return recording.flatMap { $0.headlines.indices.contains(index) ? $0.headlines[index] : nil } ?? book.title }
        return outline.hasOwnName(chapter) ? outline.name(of: chapter) : outline.numberText(of: chapter) ?? outline.name(of: chapter)
    }

    /// Под ним: «Глава 4 из 17»; номер уже крупно или его нет — nil
    var subline: String? {
        if isLive { return recording.flatMap { $0.places.indices.contains(index) ? $0.places[index] : nil } }
        return outline.hasOwnName(chapter) ? outline.numberText(of: chapter) : nil
    }

    // MARK: - Место

    /// Есть что показать живым текстом: у нейроголоса — слова главы, у записи — готовая разметка
    var hasText: Bool {
        !(isLive && marks.isEmpty) && paragraphs.contains { !BookFigure.isFigure($0) }
    }

    /// Где голос: читаемое слово, иначе — место, с которого он начнёт
    var spot: PlayerSpot {
        if let paragraph = speech.paragraph {
            if let word = speech.word { return PlayerSpot(paragraph: paragraph, offset: word.location) }
            return picked?.paragraph == paragraph ? picked! : PlayerSpot(paragraph: paragraph)
        }
        // Диктор ещё не дошёл до текста («This is a LibriVox recording…») — начало того, что он прочтёт
        if isLive, let first = marks.first { return spot(of: first) ?? PlayerSpot(paragraph: 0) }
        return picked ?? PlayerSpot(paragraph: position)
    }

    /// Место слова записи в открытой главе; nil — оно в другой главе
    private func spot(of mark: LiveAlignment.Mark) -> PlayerSpot? {
        guard outline.starts.indices.contains(chapter) else { return nil }
        let local = mark.paragraph - outline.starts[chapter]
        return paragraphs.indices.contains(local) ? PlayerSpot(paragraph: local, offset: mark.location) : nil
    }

    /// Что подсветить: слово, которое звучит, а пока голос готовится — фразу, с которой он начнёт
    var marked: NSRange? {
        if speech.paragraph != nil, let word = speech.word { return word }
        guard !isLive, let picked, picked == spot else { return nil }
        return phrase(at: picked)
    }

    /// Фраза (предложение), в которой стоит место, — символы её абзаца
    func phrase(at spot: PlayerSpot) -> NSRange? {
        guard paragraphs.indices.contains(spot.paragraph) else { return nil }
        return SentenceStep.range(starts: phraseStarts(spot.paragraph), at: spot.offset, in: paragraphs[spot.paragraph])
    }

    /// Где в абзаце начинается каждая фраза — как их делит голос
    func phraseStarts(_ paragraph: Int) -> [Int] {
        paragraphs.indices.contains(paragraph) ? PlayerPhrases.starts(in: paragraphs[paragraph], language: language) : []
    }

    /// С какого символа голос начнёт фразу, в которой стоит место
    func phraseStart(_ spot: PlayerSpot) -> PlayerSpot {
        guard paragraphs.indices.contains(spot.paragraph) else { return spot }
        let phrase = SentenceStep.tapped(paragraph: spot.paragraph, location: spot.offset, starts: phraseStarts(spot.paragraph), in: paragraphs[spot.paragraph])
        return PlayerSpot(paragraph: spot.paragraph, offset: phrase?.offset ?? 0)
    }

    /// Место для доли главы (ползунок); nil — у записи там нет разметки
    func spot(at fraction: Double) -> PlayerSpot? {
        guard isLive else { return phraseStart(outline.spot(in: chapter, fraction: fraction)) }
        return LiveAlignment.mark(at: fraction * live.duration, in: marks).flatMap(spot(of:))
    }

    /// Абзац книги под голосом — для закладки. У записи без разметки — примерно, по доле её главы; текста нет (или вместо него заглушка) — nil
    var bookParagraph: Int? {
        guard !book.isTextPending else { return nil }
        guard isLive, marks.isEmpty else {
            return paragraphs.isEmpty ? nil : outline.starts[chapter] + min(max(spot.paragraph, 0), paragraphs.count - 1)
        }
        guard outline.chapters.indices.contains(recordedChapter) else { return nil }
        let text = outline.chapters[recordedChapter].paragraphs
        return outline.starts[recordedChapter] + AudioPlaceMatch.paragraph(fraction: live.listenedFraction, paragraphs: text)
    }

    var isBookmarked: Bool { bookParagraph.map(bookmarks.contains) ?? false }

    // MARK: - Время

    var clock: PlayerClock { isLive ? recordingClock(at: live.time) : clock(at: spot) }

    func clock(at fraction: Double) -> PlayerClock {
        isLive ? recordingClock(at: fraction * live.duration) : clock(at: outline.spot(in: chapter, fraction: fraction))
    }

    /// То же место на другой скорости — для окна «Скорость»
    func clock(speed: Double) -> PlayerClock {
        isLive ? recordingClock(at: live.time, speed: speed) : PlayerClock(outline: outline, chapter: chapter, spot: spot, speed: speed)
    }

    private func clock(at spot: PlayerSpot) -> PlayerClock {
        PlayerClock(outline: outline, chapter: chapter, spot: spot, speed: speed)
    }

    private func recordingClock(at time: Double, speed: Double? = nil) -> PlayerClock {
        PlayerClock(sections: live.audiobook?.sections.map { Double($0.seconds) } ?? [], index: index, time: time, duration: live.duration, speed: speed ?? self.speed)
    }

    /// «24%» — как на странице книги, по абзацам; у записи без разметки — по её секундам
    func percent(_ clock: PlayerClock, at fraction: Double?) -> Int {
        var share = clock.bookFraction
        if isLive, !marks.isEmpty, outline.paragraphCount > 0 {
            let shown = fraction.flatMap { spot(at: $0) } ?? spot
            share = Double(outline.starts[chapter] + shown.paragraph) / Double(outline.paragraphCount)
        }
        return Int((share * 100).rounded())
    }

    var place: PlayerPlace {
        PlayerPlace(voice: voice, chapter: index, spot: spot, time: isLive ? live.time : 0, passed: clock.passed)
    }

    // MARK: - Кто читает

    /// Имя голоса для кнопки вверху: «Читает Bella», «Geoffrey Venin», «Читают 5 чтецов»; isShort — крупный текст: «Bella», «5 чтецов»
    func voiceName(isShort: Bool) -> String {
        if isLive {
            guard let audiobook = live.audiobook else { return String(localized: "Живой голос") }
            return isShort && audiobook.readers.count > 1 ? String(localized: "Чтецов: \(audiobook.readers.count)") : audiobook.readerName
        }
        guard let voice = NeuralVoice.shared.bookVoice(language: language) else {
            return isShort ? String(localized: "Голос iPhone") : String(localized: "Читает голос iPhone")
        }
        let name = NeuralVoice.name(of: voice)
        return isShort ? name : String(localized: "Читает \(name)")
    }
}

/// Начала фраз абзаца. Их спрашивают на каждое слово — абзац, который звучит, помним
enum PlayerPhrases {
    private static var last: (text: String, language: String, starts: [Int])?

    static func starts(in text: String, language: String) -> [Int] {
        if let last, last.language == language, last.text == text { return last.starts }
        let starts = SpokenText.pieces(of: text, from: 0, language: language).map { $0.starts[0] }
        last = (text, language, starts)
        return starts
    }
}

/// Что умеет плеер; делает всё читалка — ей видны и голос, и книга
struct PlayerActions {
    /// ▶ и ⏸
    let toggle: () -> Void
    /// Слушать с этой фразы открытой главы
    let listen: (PlayerSpot) -> Void
    /// Ползунок отпустили: доля главы 0…1
    let seek: (Double) -> Void
    /// −1 и 1: фраза назад и вперёд, у записи — 15 секунд назад и 30 вперёд
    let step: (Int) -> Void
    /// Глава из списка плеера, с нуля
    let openChapter: (Int) -> Void
    let goBack: (PlayerPlace) -> Void
    let setRepeats: (Bool) -> Void
    let toggleBookmark: () -> Void
    let setSpeed: (Double) -> Void
    let setSleep: (SleepTimer) -> Void
    /// Нейроголос: выбор как в «Озвучке» — «kokoro:1», «piper:…», «system»
    let chooseNeural: (String) -> Void
    let chooseLive: (LibriVox.Audiobook) -> Void
    /// Пробуют другой голос — книга на паузу, чтобы они не звучали вместе
    let pause: () -> Void
    /// Стрелка вниз: читалка решает — к странице книги (вошли послушать) или к тексту
    let close: () -> Void
    /// «В книгу» — к тексту на этом месте
    let showText: () -> Void
}

/// Ползунок главы под пальцем: доля, пока его двигают. Отдельным объектом — чтобы вслед за пальцем перерисовывались только время и текст
@Observable
final class PlayerPointer {
    var fraction: Double?
    /// Растёт, когда место выбрал человек: живой текст сразу идёт к нему
    var step = 0
}
