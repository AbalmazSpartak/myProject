import SwiftUI
import SwiftData

extension BookReaderView {
    // MARK: - Подсветка под живой голос

    /// Разметка текущей главы записи; нет — запускаем её подготовку (только для скачанной главы)
    func loadLiveMarks() {
        guard playerVoice == .live, livePlayer.isCurrent(book.id), let section = livePlayer.currentSection,
              let audiobook = livePlayer.audiobook else {
            liveMarks = []
            return
        }
        if let saved = LiveAudioStore.alignment(book: book.id, section: section.number, audiobookID: audiobook.id,
                                                paragraphCount: book.paragraphCount) {
            liveMarks = saved.marks
        } else {
            liveMarks = []
            speech.stopFollowing()
            transcriber.prepare(book: book, section: section)
        }
        // Следующая глава записи — заранее, чтобы подсветка была готова к её началу
        if let index = audiobook.sections.firstIndex(where: { $0.number == section.number }), index + 1 < audiobook.sections.count {
            transcriber.prepare(book: book, section: audiobook.sections[index + 1])
        }
    }

    /// Слово, которое сейчас читает диктор, — подсветить; другая глава книги — перейти на неё
    func followRecording(at time: Double) {
        guard isLiveVoice, !liveMarks.isEmpty, !chapters.isEmpty, !speech.isPlaying else { return }
        guard let mark = LiveAlignment.mark(at: time, in: liveMarks),
              let index = chapterStarts.lastIndex(where: { $0 <= mark.paragraph }) else {
            speech.stopFollowing()
            return
        }
        glance = nil
        if index != chapterIndex {
            startParagraph = mark.paragraph - chapterStarts[index]
            chapterIndex = index
            book.position = mark.paragraph
            return
        }
        speech.follow(paragraph: mark.paragraph - chapterStarts[index], word: NSRange(location: mark.location, length: mark.length))
    }

    // MARK: - Какой голос сейчас: нейроголос или диктор

    /// Слушают диктора (запись LibriVox этой книги) — кнопка в шапке и мини-плеер управляют им, а не нейроголосом
    var isLiveVoice: Bool { playerVoice == .live && livePlayer.isCurrent(book.id) }
    var listeningIsPlaying: Bool { isLiveVoice ? livePlayer.isPlaying : speech.isPlaying }
    var listeningIsLoading: Bool { isLiveVoice ? livePlayer.isLoading : speech.isPreparing }
    /// Мини-плеер: диктор выбран — всегда (пауза и продолжение под рукой); нейроголос — пока он читает или на паузе
    var showsMiniPlayer: Bool {
        isLiveVoice || speech.isPlaying || speech.isPreparing || speech.paragraph != nil
    }
    var miniSpeed: Double { isLiveVoice ? Double(livePlayer.speed) : speechSpeed }

    func toggleListening() {
        if isLiveVoice {
            if !livePlayer.isPlaying { speech.pause() }
            livePlayer.togglePlay()
        } else {
            toggleReading()
        }
    }

    /// ▶️ — с абзаца вверху экрана; ⏸ — пауза; снова ▶️ — с того же слова
    func toggleReading() {
        if speech.isPlaying {
            speech.pause()
        } else if speech.paragraph != nil {
            speech.resume()
        } else if chapterStarts.indices.contains(chapterIndex), let chapter {
            let top = min(max(book.position - chapterStarts[chapterIndex], 0), max(chapter.paragraphs.count - 1, 0))
            // Пришли от диктора по разметке — с начала того предложения, где он остановился
            let offset = pendingStart?.paragraph == chapterStarts[chapterIndex] + top ? pendingStart?.offset ?? 0 : 0
            pendingStart = nil
            speech.start(from: top, offset: offset)
        }
    }

    /// Экран слушания: ⏮ ⏭ — соседняя глава; читает дальше, если до этого читал
    // MARK: - Смена голоса

    /// Другой нейроголос: читаем дальше с того же слова уже им
    func switchNeuralVoice(_ choice: String) {
        NeuralVoice.shared.setBookChoice(language, choice)
        // Новый голос сам не включается: пауза на том же слове, ▶️ — дальше новым голосом
        speech.voiceChanged()
        warmUpSpeech()
    }

    /// Голос Kokoro из «Главы → Озвучка» (Stream): голос по умолчанию — нейросетевой, книга читается дальше
    /// с того же слова уже этим голосом (если читалась — продолжает сама)
    func chooseKokoroVoice(_ id: Int) {
        let wasPlaying = speech.isPlaying || speech.isPreparing
        LiveAudioStore.setPrefersLive(false, book: book.id)
        switchNeuralVoice("kokoro:\(id)")
        if wasPlaying { speech.resume() }
    }

    /// Живой голос LibriVox: нейроголос — на паузу, плеер записи — с той же главы
    func switchToLive(_ audiobook: LibriVox.Audiobook) {
        let saved = LiveAudioStore.audiobook(book: book.id)
        if saved?.id != audiobook.id {
            let downloaded = saved.map { LiveAudioStore.downloadedCount(book: book.id, audiobook: $0) } ?? 0
            if downloaded > 0 {
                pendingLiveRecording = audiobook
                return
            }
            guard (try? LiveAudioPlayer.shared.replaceRecording(book: book.id, with: audiobook)) != nil else { return }
        }
        openLive(audiobook)
    }

    func openLive(_ audiobook: LibriVox.Audiobook) {
        speech.pause()
        liveFraction = nil
        if let chapter {
            liveSection = ChapterMatch.section(chapterTitle: chapter.title, chapterIndex: chapterIndex,
                                               chapterCount: chapters.count, sections: audiobook.sections)
            // Сколько главы уже прочитано: слово, на котором остановился голос, иначе абзац вверху экрана
            let start = chapterStarts.indices.contains(chapterIndex) ? chapterStarts[chapterIndex] : 0
            let paragraph = speech.paragraph ?? max(book.position - start, 0)
            let offset = speech.paragraph == nil ? 0 : speech.word?.location ?? 0
            liveFraction = AudioPlaceMatch.textFraction(paragraphs: chapter.paragraphs, paragraph: paragraph, offset: offset)
            // Есть разметка подсветки этой главы записи — точная секунда: начало предложения, где остановился нейроголос
            liveTime = nil
            if let section = liveSection, chapter.paragraphs.indices.contains(paragraph),
               let saved = LiveAudioStore.alignment(book: book.id, section: section, audiobookID: audiobook.id,
                                                    paragraphCount: book.paragraphCount) {
                let sentence = LiveAlignment.sentenceStart(chapter.paragraphs[paragraph], before: offset)
                liveTime = LiveAlignment.time(paragraph: start + paragraph, location: sentence, in: saved.marks).map { max($0 - 1, 0) }
            }
        }
        // Плеер записи — на месте плеера озвучки, не поверх текста
        LiveAudioStore.setPrefersLive(true, book: book.id)
        playerVoice = .live
        isShowingPlayer = true
    }

    /// Вернулись из живого голоса нейроголосом: та же глава, примерно то же место (по доле прослушанного),
    /// на абзац раньше. Сам голос не включается — ▶️ в плеере
    func resumeNeural(_ chapter: Int, fraction: Double, word: LiveAlignment.Mark?) {
        speech.stopFollowing()
        playerVoice = .neural
        isShowingPlayer = true
        // Есть разметка подсветки — точно то слово, где остановился диктор, с начала его предложения
        if let word, let index = chapterStarts.lastIndex(where: { $0 <= word.paragraph }), chapters.indices.contains(index) {
            let local = word.paragraph - chapterStarts[index]
            if chapters[index].paragraphs.indices.contains(local) {
                let offset = LiveAlignment.sentenceStart(chapters[index].paragraphs[local], before: word.location)
                open(word.paragraph)
                pendingStart = (word.paragraph, offset)
                warmUpSpeech()
                return
            }
        }
        guard chapters.indices.contains(chapter), chapterStarts.indices.contains(chapter) else { return }
        let local = AudioPlaceMatch.paragraph(fraction: fraction, paragraphs: chapters[chapter].paragraphs)
        open(chapterStarts[chapter] + local)
        warmUpSpeech()
    }

    func playerChapter(_ delta: Int) {
        let wasPlaying = speech.isPlaying || speech.isPreparing
        let target = chapterIndex + delta
        guard chapters.indices.contains(target) else { return }
        go(to: target)
        continuesReading = wasPlaying
    }

    /// Таймер сна: через время — пауза; «в конце главы» проверяет onChapterEnd
    func setSleep(_ option: SleepTimer) {
        sleepTask?.cancel()
        sleep = option
        sleepEndsAt = nil
        guard case .minutes(let minutes) = option else { return }
        sleepEndsAt = Date().addingTimeInterval(Double(minutes) * 60)
        sleepTask = Task {
            try? await Task.sleep(for: .seconds(minutes * 60))
            guard !Task.isCancelled else { return }
            speech.pause()
            sleep = .off
            sleepEndsAt = nil
        }
    }
}
