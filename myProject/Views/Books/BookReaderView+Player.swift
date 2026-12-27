import SwiftUI

/// Плеер поверх читалки: что он показывает и что делают его кнопки — для нейроголоса и для записи диктора
extension BookReaderView {
    /// nil — книга ещё открывается
    var playerSource: PlayerSource? {
        guard let outline else { return nil }
        // Нейроголосу нужен текст; запись играет и без него — у книги из каталога он может быть ещё не скачан
        guard playerVoice == .live ? livePlayer.isCurrent(book.id) : outline.chapters.indices.contains(chapterIndex) else { return nil }
        let start = chapterStarts.indices.contains(chapterIndex) ? chapterStarts[chapterIndex] : 0
        let last = max((chapter?.paragraphs.count ?? 1) - 1, 0)
        return PlayerSource(book: book, language: language, outline: outline, chapter: chapterIndex, voice: playerVoice, speech: speech, live: livePlayer,
                            marks: liveMarks, recording: recording?.chapters, recordedChapter: liveChapter,
                            position: min(max(book.position - start, 0), last), picked: pendingSpot,
                            speechSpeed: speechSpeed, repeats: playerVoice == .live ? repeatsLive : speech.repeatsSentence,
                            bookmarks: Set(bookmarks.map(\.paragraph)), revision: contentVersion)
    }

    var playerActions: PlayerActions {
        PlayerActions(toggle: togglePlayer, listen: { listen(from: $0) }, seek: seekPlayer, step: stepPlayer, openChapter: openPlayerChapter,
                      goBack: returnTo, setRepeats: setRepeats, toggleBookmark: toggleVoiceBookmark, setSpeed: setPlayerSpeed, setSleep: setSleep,
                      chooseNeural: chooseNeural, chooseLive: switchToLive, pause: pauseVoices, close: closePlayer, showText: showText)
    }

    /// Место, с которого начнёт нейроголос, если оно в открытой главе
    var pendingSpot: PlayerSpot? {
        guard let pendingStart, let chapter, chapterStarts.indices.contains(chapterIndex) else { return nil }
        let paragraph = pendingStart.paragraph - chapterStarts[chapterIndex]
        return chapter.paragraphs.indices.contains(paragraph) ? PlayerSpot(paragraph: paragraph, offset: pendingStart.offset) : nil
    }

    // MARK: - ▶, фраза, ползунок, глава

    private func togglePlayer() {
        guard playerVoice == .live else {
            toggleReading()
            return
        }
        if livePlayer.isPlaying { livePlayer.pause() } else { playLive() }
    }

    private func playLive() {
        speech.pause()
        LiveAudioStore.setPrefersLive(true, book: book.id)
        livePlayer.resume()
    }

    private func pauseVoices() {
        speech.pause()
        livePlayer.pause()
    }

    /// Нажали на фразу — слушаем с неё
    private func listen(from spot: PlayerSpot) {
        guard playerVoice == .live else {
            moveVoice(to: spot, plays: true)
            return
        }
        guard chapterStarts.indices.contains(chapterIndex) else { return }
        let paragraph = chapterStarts[chapterIndex] + spot.paragraph
        if let time = LiveAlignment.time(paragraph: paragraph, location: spot.offset, in: liveMarks), !isBeforeRecording(paragraph) {
            seekLive(to: max(time - 0.2, 0))
        } else if !openNeighbour(paragraph: paragraph, location: spot.offset) {
            // В соседних главах записи этой фразы нет — ближайшее, что прочтёт диктор
            guard let first = liveMarks.first, isBeforeRecording(paragraph) else { return }
            seekLive(to: max(first.time - 0.2, 0))
        }
        playLive()
    }

    /// Абзац стоит до всего, что читает эта глава записи
    private func isBeforeRecording(_ paragraph: Int) -> Bool { liveMarks.first.map { paragraph < $0.paragraph } ?? false }

    /// Глава книги бывает поделена на две записи: фраза — в соседней, если её разметка готова
    private func openNeighbour(paragraph: Int, location: Int) -> Bool {
        guard let audiobook = livePlayer.audiobook, let index = audiobook.sections.firstIndex(where: { $0.number == livePlayer.section }) else { return false }
        for neighbour in [index + 1, index - 1] where audiobook.sections.indices.contains(neighbour) {
            guard let marks = LiveAudioStore.alignment(book: book.id, section: audiobook.sections[neighbour].number, audiobookID: audiobook.id,
                                                       paragraphCount: book.paragraphCount)?.marks,
                  let first = marks.first, first.paragraph <= paragraph,
                  let time = LiveAlignment.time(paragraph: paragraph, location: location, in: marks) else { continue }
            livePlayer.open(sectionAt: neighbour, time: max(time - 0.2, 0))
            return true
        }
        return false
    }

    private func seekLive(to time: Double) {
        livePlayer.seek(to: time)
        loopLivePhrase(at: time + 0.4)
    }

    /// Ползунок отпустили: голос читал — продолжает оттуда, на паузе — ждёт ▶ на новом месте
    private func seekPlayer(_ fraction: Double) {
        if playerVoice == .live {
            seekLive(to: min(fraction * livePlayer.duration, max(livePlayer.duration - 1, 0)))
        } else if let spot = playerSource?.spot(at: fraction) {
            moveVoice(to: spot, plays: isReading)
        }
    }

    /// Нейроголос читает — или начнёт, как только соберётся следующая глава
    private var isReading: Bool { speech.isPlaying || speech.isPreparing || continuesReading }

    /// Нейроголос — на другое место открытой главы
    private func moveVoice(to spot: PlayerSpot, plays: Bool) {
        guard chapterStarts.indices.contains(chapterIndex) else { return }
        let paragraph = chapterStarts[chapterIndex] + spot.paragraph
        if plays, speech.isLoaded(book: book.id, chapter: chapterIndex) {
            pendingStart = (paragraph, spot.offset)
            speech.read(from: spot.paragraph, at: spot.offset)
            return
        }
        glance = nil
        open(paragraph)
        pendingStart = (paragraph, spot.offset)
        rememberVoicePlace()
        // Глава ещё собирается — голос начнёт сам, как только она готова
        if plays { continuesReading = true } else { warmUpSpeech() }
    }

    /// −1 и 1: фраза назад и вперёд; у записи — 15 секунд назад и 30 вперёд
    private func stepPlayer(_ delta: Int) {
        if playerVoice == .live {
            livePlayer.skip(delta < 0 ? -15 : 30)
            loopLivePhrase(at: livePlayer.time)
            return
        }
        if speech.paragraph != nil {
            if delta < 0 { speech.previousSentence() } else { speech.nextSentence() }
            return
        }
        // Голос ещё не начинал — соседняя фраза от места, где он начнёт
        guard let source = playerSource else { return }
        let from = source.spot
        let target = delta < 0
            ? SentenceStep.previous(paragraph: from.paragraph, location: from.offset, starts: source.phraseStarts)
            : SentenceStep.next(paragraph: from.paragraph, location: from.offset, paragraphCount: source.paragraphs.count, starts: source.phraseStarts)
        if let target { moveVoice(to: PlayerSpot(paragraph: target.paragraph, offset: target.offset), plays: true) }
    }

    /// Глава из плеера: читал — читает её, на паузе — ждёт ▶
    private func openPlayerChapter(_ index: Int) {
        if playerVoice == .live {
            livePlayer.open(sectionAt: index)
            return
        }
        guard index != chapterIndex, chapters.indices.contains(index) else { return }
        let wasReading = isReading
        go(to: index)
        rememberVoicePlace()
        continuesReading = wasReading
    }

    /// «Вернуться на 9:40»
    private func returnTo(_ place: PlayerPlace) {
        guard place.voice == playerVoice else { return }
        if playerVoice == .live {
            if place.chapter == playerSource?.index {
                seekLive(to: place.time)
            } else {
                livePlayer.open(sectionAt: place.chapter, time: place.time)
            }
            return
        }
        guard chapters.indices.contains(place.chapter) else { return }
        let plays = isReading
        if place.chapter != chapterIndex {
            // Глава откроется на этой фразе, голос начнёт с неё, когда глава будет готова
            open(chapterStarts[place.chapter] + place.spot.paragraph)
            pendingStart = (chapterStarts[place.chapter] + place.spot.paragraph, place.spot.offset)
            rememberVoicePlace()
            continuesReading = plays
        } else {
            moveVoice(to: place.spot, plays: plays)
        }
    }

    private func setPlayerSpeed(_ speed: Double) {
        if playerVoice == .live { livePlayer.speed = Float(speed) } else { speechSpeed = speed }
    }

    // MARK: - Повтор фразы

    private func setRepeats(_ isOn: Bool) {
        guard playerVoice == .live else {
            speech.setRepeatsSentence(isOn)
            return
        }
        repeatsLive = isOn
        if isOn { loopLivePhrase(at: livePlayer.time) } else { livePlayer.setLoop(nil) }
    }

    /// По кругу — фраза, которую диктор читает в эту секунду
    func loopLivePhrase(at time: Double) {
        guard repeatsLive, playerVoice == .live, let mark = LiveAlignment.mark(at: time, in: liveMarks) ?? liveMarks.first,
              let index = chapterStarts.lastIndex(where: { $0 <= mark.paragraph }), chapters.indices.contains(index) else { return }
        let local = mark.paragraph - chapterStarts[index]
        guard chapters[index].paragraphs.indices.contains(local) else { return }
        let text = chapters[index].paragraphs[local]
        let phrase = SentenceStep.range(starts: PlayerPhrases.starts(in: text, language: language), at: mark.location, in: text)
        livePlayer.setLoop(phrase.flatMap { LiveAlignment.seconds(of: $0, paragraph: mark.paragraph, in: liveMarks) })
    }

    // MARK: - Закладка

    /// «Закладка здесь» — на абзаце, который читает голос; второе нажатие снимает её. Закладку с заметкой — только после вопроса
    private func toggleVoiceBookmark() {
        guard let paragraph = playerSource?.bookParagraph else { return }
        Haptics.tap()
        let here = bookmarks.filter { $0.paragraph == paragraph }
        if let noted = here.first(where: { !$0.note.isEmpty }) {
            pendingBookmark = noted
        } else if here.isEmpty {
            bookmarks.append(BookBookmark(paragraph: paragraph, note: ""))
            saveBookmarks()
        } else {
            bookmarks.removeAll { $0.paragraph == paragraph }
            saveBookmarks()
        }
    }

    // MARK: - Смена голоса

    /// Нейроголос из окна «Голос»: читал другой нейроголос — книга читается дальше новым с того же слова;
    /// читал диктор — плеер озвучки встаёт на его место и ждёт ▶
    private func chooseNeural(_ choice: String) {
        guard playerVoice == .live else {
            let wasPlaying = speech.isPlaying || speech.isPreparing
            switchNeuralVoice(choice)
            if wasPlaying { speech.resume() }
            return
        }
        let place = listeningPlace
        livePlayer.pause()
        NeuralVoice.shared.setBookChoice(language, choice)
        LiveAudioStore.setPrefersLive(false, book: book.id)
        resumeNeural(at: place)
    }
}

/// Место под голосом — для другого голоса или другого чтеца
struct ListeningPlace {
    /// Глава: у нейроголоса — книги, у записи — её собственная; по названию и номеру ищем такую же у нового голоса
    let title: String
    let index: Int
    let count: Int
    /// Доля главы, уже прочитанная
    let fraction: Double
    /// Начало фразы, на которой остановились: абзац от начала книги и символ в нём; nil — у записи нет разметки
    var exact: (paragraph: Int, offset: Int)?
}

/// Вопросы плеера и слежение за записью: отдельно от читалки, чтобы её body не разрастался и не считался заново
/// четыре раза в секунду вслед за временем записи
struct ReaderPlayerHost: ViewModifier {
    let livePlayer: LiveAudioPlayer
    let onTime: (Double) -> Void
    @Binding var bookmark: BookBookmark?
    let onRemoveBookmark: (BookBookmark) -> Void

    func body(content: Content) -> some View {
        content
            .background { RecordingWatcher(player: livePlayer, onTime: onTime) }
            .lxDialog(String(localized: "Убрать закладку?"), isPresented: Binding(get: { bookmark != nil }, set: { if !$0 { bookmark = nil } }),
                      titleVisibility: .visible, presenting: bookmark) { bookmark in
                Button("Убрать", role: .destructive) { onRemoveBookmark(bookmark) }
                Button("Отмена", role: .cancel) {}
            } message: { bookmark in
                Text("Вместе с ней удалится заметка: «\(bookmark.note)».")
            }
    }
}

private struct RecordingWatcher: View {
    let player: LiveAudioPlayer
    let onTime: (Double) -> Void

    var body: some View {
        Color.clear
            .onChange(of: player.time) { _, time in onTime(time) }
            .accessibilityHidden(true)
    }
}
