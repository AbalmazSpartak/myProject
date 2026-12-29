import SwiftUI
import SwiftData

extension BookReaderView {
    // MARK: - Подсветка под живой голос

    /// Разметка текущей главы записи; нет — запускаем её подготовку (только для скачанной главы)
    func loadLiveMarks() {
        guard playerVoice == .live, livePlayer.isCurrent(book.id), let section = livePlayer.currentSection,
              let audiobook = livePlayer.audiobook, let index = audiobook.sections.firstIndex(where: { $0.number == section.number }) else {
            liveMarks = []
            return
        }
        if recording?.id != audiobook.id { recording = (audiobook.id, RecordingChapters(titles: audiobook.sections.map(\.title))) }
        liveChapter = ChapterMatch.chapter(section: section, sectionIndex: index, sectionCount: audiobook.sections.count, titles: chapters.map(\.title))
        if let saved = LiveAudioStore.alignment(book: book.id, section: section.number, audiobookID: audiobook.id,
                                                paragraphCount: book.paragraphCount) {
            liveMarks = saved.marks
            // Диктор на паузе — секунда записи не меняется, а текст уже должен показать его место
            followRecording(at: livePlayer.time)
        } else {
            liveMarks = []
            speech.stopFollowing()
            transcriber.prepare(book: book, section: section)
        }
        // Следующая глава записи — заранее, чтобы подсветка была готова к её началу
        if index + 1 < audiobook.sections.count {
            transcriber.prepare(book: book, section: audiobook.sections[index + 1])
        }
    }

    /// Слово, которое сейчас читает диктор, — подсветить; другая глава книги — перейти на неё
    func followRecording(at time: Double) {
        guard isLiveVoice, !chapters.isEmpty, !speech.isPlaying else { return }
        // Вступление чтеца («This is a LibriVox recording…»): в тексте его нет — открыта глава, но слова ещё не подсвечены
        let mark = LiveAlignment.mark(at: time, in: liveMarks)
        guard let target = mark ?? liveMarks.first, let index = chapterStarts.lastIndex(where: { $0 <= target.paragraph }) else { return }
        if livePlayer.isPlaying {
            if glance != nil { glance = nil }
        } else if glance == nil {
            // Диктор молчит: текст только показывает его место. Уйдут, не послушав, — место чтения прежнее
            glance = Glance(from: book)
        }
        if index != chapterIndex {
            startParagraph = target.paragraph - chapterStarts[index]
            chapterIndex = index
            book.position = target.paragraph
        }
        guard let mark else {
            speech.stopFollowing()
            return
        }
        speech.follow(paragraph: mark.paragraph - chapterStarts[index], word: NSRange(location: mark.location, length: mark.length))
        // Повтор включён, а запись перемотали (кнопкой, с экрана блокировки) — по кругу теперь фраза на новом месте
        if repeatsLive, let loop = livePlayer.loop, time < loop.lowerBound - 0.5 || time > loop.upperBound + 0.5 { loopLivePhrase(at: time) }
    }

    // MARK: - Какой голос сейчас: нейроголос или диктор

    /// Слушают диктора (запись LibriVox этой книги) — «Слушать» и мини-плеер управляют им, а не нейроголосом
    var isLiveVoice: Bool { playerVoice == .live && livePlayer.isCurrent(book.id) }
    var listeningIsPlaying: Bool { isLiveVoice ? livePlayer.isPlaying : speech.isPlaying }
    var listeningIsLoading: Bool { isLiveVoice ? livePlayer.isLoading : speech.isPreparing }
    /// Мини-плеер: диктор выбран — пока его не остановили кнопкой «Стоп»; нейроголос — пока он читает или на паузе
    var showsMiniPlayer: Bool {
        isLiveVoice ? !isLiveStopped : speech.isPlaying || speech.isPreparing || speech.paragraph != nil
    }
    var miniSpeed: Double { isLiveVoice ? Double(livePlayer.speed) : speechSpeed }

    /// «Слушать» внизу: чтение вслух — сразу, без окна плеера
    func startListening() {
        Haptics.tap()
        isLiveStopped = false
        toggleListening()
    }

    /// «Стоп»: голос замолкает, мини-плеер уходит. «Слушать» потом начнёт нейроголосом с открытого места, а диктор — со своего
    func stopListening() {
        Haptics.tap()
        continuesReading = false
        if sleep != .off { setSleep(.off) }
        speech.stop()
        guard isLiveVoice else { return }
        livePlayer.pause()
        isLiveStopped = true
    }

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
        } else if !speech.isLoaded(book: book.id, chapter: chapterIndex) {
            // Глава ещё собирается — чтение начнётся, как только она готова
            continuesReading = true
        } else {
            let place = voiceStart
            speech.start(from: place.paragraph, offset: place.offset)
        }
    }

    /// Откуда начнёт нейроголос: с выбранной фразы (или с той, где остановился диктор), иначе — с места чтения
    var voiceStart: PlayerSpot {
        guard chapterStarts.indices.contains(chapterIndex), let chapter else { return PlayerSpot(paragraph: 0) }
        let top = min(max(book.position - chapterStarts[chapterIndex], 0), max(chapter.paragraphs.count - 1, 0))
        return pendingSpot?.paragraph == top ? pendingSpot ?? PlayerSpot(paragraph: top) : PlayerSpot(paragraph: top)
    }

    // MARK: - Смена голоса

    /// Другой нейроголос: читаем дальше с того же слова уже им
    func switchNeuralVoice(_ choice: String) {
        NeuralVoice.shared.setBookChoice(language, choice)
        // Новый голос сам не включается: пауза на том же слове, ▶️ — дальше новым голосом
        speech.voiceChanged()
        warmUpSpeech()
    }

    /// Живой голос LibriVox: нейроголос — на паузу, запись — с того же места
    func switchToLive(_ audiobook: LibriVox.Audiobook) {
        let saved = LiveAudioStore.audiobook(book: book.id)
        if playerVoice == .live, saved?.id == audiobook.id { return }
        if let saved, saved.id != audiobook.id, LiveAudioStore.downloadedCount(book: book.id, audiobook: saved) > 0 {
            pendingLiveRecording = audiobook
            return
        }
        useRecording(audiobook)
    }

    /// Книгу читает эта запись. Записи другого чтеца и всего скачанного у неё больше нет, а место в книге остаётся
    func useRecording(_ audiobook: LibriVox.Audiobook) {
        let place = listeningPlace
        speech.pause()
        if LiveAudioStore.audiobook(book: book.id)?.id != audiobook.id {
            guard (try? livePlayer.replaceRecording(book: book.id, with: audiobook)) != nil else {
                // Не сохранилась (нет места на телефоне): прежней записи тоже уже нет — читает нейроголос
                if playerVoice == .live { resumeNeural(at: place) }
                return
            }
        }
        let section = place.flatMap {
            ChapterMatch.section(chapterTitle: $0.title, chapterIndex: $0.index, chapterCount: $0.count, sections: audiobook.sections)
        }
        // Есть разметка подсветки этой главы записи — точная секунда: начало фразы, где остановился прежний голос
        var time: Double?
        if let section, let exact = place?.exact,
           let marks = LiveAudioStore.alignment(book: book.id, section: section, audiobookID: audiobook.id, paragraphCount: book.paragraphCount)?.marks {
            time = LiveAlignment.time(paragraph: exact.paragraph, location: exact.offset, in: marks).map { max($0 - 1, 0) }
        }
        LiveAudioStore.setPrefersLive(true, book: book.id)
        playerVoice = .live
        livePlayer.open(book: book.id, title: book.title, cover: book.coverData, section: section, fraction: place?.fraction, time: time)
        isShowingPlayer = true
        loadLiveMarks()
    }

    /// Плеер озвучки — на месте, где остановился диктор. Сам голос не включается — ▶️ в плеере
    func resumeNeural(at place: ListeningPlace?) {
        speech.stopFollowing()
        playerVoice = .neural
        isShowingPlayer = true
        if let exact = place?.exact {
            open(exact.paragraph)
            pendingStart = exact
        } else if let place, chapters.indices.contains(liveChapter), chapterStarts.indices.contains(liveChapter) {
            // Разметки нет — примерно то же место по доле прослушанного, на абзац раньше
            open(chapterStarts[liveChapter] + AudioPlaceMatch.paragraph(fraction: place.fraction, paragraphs: chapters[liveChapter].paragraphs))
        }
        warmUpSpeech()
    }

    /// Где сейчас голос — с этого места продолжит другой
    var listeningPlace: ListeningPlace? {
        guard playerVoice == .live else {
            guard chapterStarts.indices.contains(chapterIndex) else { return nil }
            let start = voiceStart
            let paragraph = speech.paragraph ?? start.paragraph
            return textPlace(chapterStarts[chapterIndex] + paragraph, offset: speech.paragraph == nil ? start.offset : speech.word?.location ?? 0)
        }
        // Есть разметка подсветки — точное слово, на котором остановился диктор
        if let mark = LiveAlignment.mark(at: livePlayer.time, in: liveMarks), let place = textPlace(mark.paragraph, offset: mark.location) { return place }
        guard let sections = livePlayer.audiobook?.sections, let index = sections.firstIndex(where: { $0.number == livePlayer.section }) else { return nil }
        return ListeningPlace(title: sections[index].title, index: index, count: sections.count, fraction: livePlayer.listenedFraction)
    }

    private func textPlace(_ paragraph: Int, offset: Int) -> ListeningPlace? {
        guard let index = chapterStarts.lastIndex(where: { $0 <= paragraph }), chapters.indices.contains(index) else { return nil }
        let chapter = chapters[index], local = paragraph - chapterStarts[index]
        guard chapter.paragraphs.indices.contains(local) else { return nil }
        // Новый голос начинает фразу целиком, а не с середины
        let sentence = LiveAlignment.sentenceStart(chapter.paragraphs[local], before: offset)
        return ListeningPlace(title: chapter.title, index: index, count: chapters.count,
                              fraction: AudioPlaceMatch.textFraction(paragraphs: chapter.paragraphs, paragraph: local, offset: offset),
                              exact: (paragraph, sentence))
    }

    // MARK: - Таймер сна

    /// Через время — пауза; «в конце главы» нейроголос останавливает onChapterEnd, запись — onSectionEnd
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
            livePlayer.pause()
            sleep = .off
            sleepEndsAt = nil
        }
    }
}
