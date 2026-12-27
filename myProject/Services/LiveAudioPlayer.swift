import AVFoundation
import MediaPlayer
import Observation
import UIKit

/// Плеер живой озвучки: главы LibriVox по порядку (скачанные — с устройства, остальные — из интернета),
/// скорость, перемотка, экран блокировки и наушники. Один на приложение: уйти с экрана — книга продолжает играть
@MainActor @Observable
final class LiveAudioPlayer {
    static let shared = LiveAudioPlayer()

    private(set) var bookID: UUID?
    private(set) var bookTitle = ""
    private(set) var audiobook: LibriVox.Audiobook?
    /// Номер главы LibriVox, которая сейчас загружена в плеер
    private(set) var section: Int?
    private(set) var isPlaying = false { didSet { reportTime() } }
    private(set) var isLoading = false
    private(set) var time: Double = 0
    private(set) var duration: Double = 0
    /// Глава не включилась — что сказать
    private(set) var errorText: String?
    var speed: Float = UserDefaults.standard.object(forKey: "liveaudio_speed") as? Float ?? 1 {
        didSet {
            UserDefaults.standard.set(speed, forKey: "liveaudio_speed")
            player.defaultRate = speed
            if isPlaying { player.rate = speed }
            updateNowPlaying()
        }
    }

    /// Повтор фразы: от какой секунды до какой запись звучит по кругу; nil — обычное чтение
    private(set) var loop: ClosedRange<Double>?
    /// Глава доиграла сама; true — дальше не играть: следующая встаёт на паузе («Таймер сна → В конце главы»)
    @ObservationIgnored var onSectionEnd: (() -> Bool)?

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var loopObserver: Any?
    /// Пауза перед повтором: фраза уже прозвучала, запись ждёт
    private var loopPause: Task<Void, Never>?
    private var endObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    /// Звучит ли запись на самом деле: нажали ▶, но интернет ещё не отдал звук — нет
    private var soundObservation: NSKeyValueObservation?
    private var remoteTargets: [(MPRemoteCommand, Any)] = []
    private var artwork: MPMediaItemArtwork?
    private var lastSaved = Date.distantPast

    var currentSection: LibriVox.Section? {
        audiobook?.sections.first { $0.number == section }
    }

    func isCurrent(_ book: UUID) -> Bool { bookID == book }

    /// Открыть книгу на паузе: с места, где остановились, или с главы section — с её начала или с доли fraction
    /// (столько текста главы прочитал нейроголос). Звук — только по ▶. Уже открытую без главы не перезагружаем
    func open(book: UUID, title: String, cover: Data?, section: Int? = nil, fraction: Double? = nil, time exact: Double? = nil) {
        if bookID == book {
            guard let section, let target = audiobook?.sections.first(where: { $0.number == section }),
                  section != self.section || fraction != nil || exact != nil else { return }
            pause()
            load(target, at: exact ?? Self.startTime(fraction, in: target), autoplay: false)
            return
        }
        guard let audiobook = LiveAudioStore.audiobook(book: book), let first = audiobook.sections.first else { return }
        stop()
        bookID = book
        bookTitle = title
        self.audiobook = audiobook
        artwork = cover.flatMap(UIImage.init(data:)).map(Self.artwork(image:))
        let saved = LiveAudioStore.position(book: book)
        let wanted = section.flatMap { number in audiobook.sections.first { $0.number == number } }
        let start = wanted ?? saved.flatMap { position in audiobook.sections.first { $0.number == position.section } } ?? first
        let time = wanted == nil ? (saved?.section == start.number ? saved?.time ?? 0 : 0) : exact ?? Self.startTime(fraction, in: start)
        load(start, at: time, autoplay: false)
    }

    /// Другой чтец: прежняя запись и её скачанные главы удаляются, новая играет онлайн
    func replaceRecording(book: UUID, with audiobook: LibriVox.Audiobook) throws {
        if bookID == book { stop() }
        if LiveAudioDownloader.shared.isDownloading(book) { LiveAudioDownloader.shared.cancel() }
        LiveAudioStore.delete(book: book)
        try LiveAudioStore.save(audiobook, book: book)
    }

    /// Глава записи по порядку, с нуля: играло — играет дальше, пауза — остаётся паузой
    func open(sectionAt index: Int, time: Double = 0) {
        guard let sections = audiobook?.sections, sections.indices.contains(index) else { return }
        load(sections[index], at: time, autoplay: isPlaying)
    }

    func togglePlay() { isPlaying ? pause() : resume() }

    func resume() {
        guard player.currentItem != nil else { return }
        setUpSession()
        setUpRemoteCommands()
        player.playImmediately(atRate: speed)
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        guard isPlaying else { return }
        player.pause()
        isPlaying = false
        savePosition()
        updateNowPlaying()
    }

    /// Фраза по кругу; nil — читать дальше. Ставят и заново, когда перешли к другой фразе
    func setLoop(_ range: ClosedRange<Double>?) {
        guard range != loop else { return }
        if let loopObserver { player.removeTimeObserver(loopObserver) }
        loopObserver = nil
        let isWaiting = loopPause != nil
        loopPause?.cancel()
        loopPause = nil
        loop = range
        // Повтор выключили в паузе между повторами — читаем дальше
        if isWaiting, isPlaying { player.playImmediately(atRate: speed) }
        guard let range else { return }
        let end = NSValue(time: CMTime(seconds: range.upperBound, preferredTimescale: 600))
        loopObserver = player.addBoundaryTimeObserver(forTimes: [end], queue: .main) { [weak self] in
            MainActor.assumeIsolated { self?.phraseEnded() }
        }
    }

    /// Фраза прозвучала — короткая пауза, чтобы успеть повторить вслух, и снова с её начала
    private func phraseEnded() {
        guard let loop, isPlaying, loopPause == nil else { return }
        player.pause()
        loopPause = Task {
            try? await Task.sleep(for: .seconds(ReaderSpeech.repeatPause))
            guard !Task.isCancelled else { return }
            loopPause = nil
            seek(to: loop.lowerBound)
            if isPlaying { player.playImmediately(atRate: speed) }
        }
    }

    func skip(_ seconds: Double) {
        seek(to: min(max(time + seconds, 0), max(duration - 1, 0)))
    }

    func seek(to seconds: Double) {
        time = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        savePosition()
        updateNowPlaying()
    }

    func nextSection() {
        guard let sections = audiobook?.sections, let index = sections.firstIndex(where: { $0.number == section }),
              index + 1 < sections.count else { return }
        load(sections[index + 1], at: 0, autoplay: isPlaying)
    }

    /// В начале главы — к предыдущей, иначе — к началу этой
    func previousSection() {
        guard let sections = audiobook?.sections, let index = sections.firstIndex(where: { $0.number == section }) else { return }
        if time > 5 || index == 0 {
            seek(to: 0)
        } else {
            load(sections[index - 1], at: 0, autoplay: isPlaying)
        }
    }

    /// Книга удалена или закрыта: тишина, экран блокировки очищается
    func stop() {
        savePosition()
        setLoop(nil)
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        statusObservation = nil
        for (command, target) in remoteTargets { command.removeTarget(target) }
        remoteTargets = []
        if bookID != nil { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
        isPlaying = false
        bookID = nil
        audiobook = nil
        section = nil
        time = 0
        duration = 0
    }

    /// Секунда в главе записи для доли текста; без доли — начало главы
    private static func startTime(_ fraction: Double?, in section: LibriVox.Section) -> Double {
        fraction.map { AudioPlaceMatch.recordingTime(fraction: $0, seconds: Double(section.seconds)) } ?? 0
    }

    /// Доля главы, прослушанная в записи (без вступления чтеца), — с этого места продолжит нейроголос
    var listenedFraction: Double {
        AudioPlaceMatch.recordingFraction(time: time, seconds: duration > 0 ? duration : Double(currentSection?.seconds ?? 0))
    }

    // MARK: - Загрузка главы

    private func load(_ target: LibriVox.Section, at start: Double, autoplay: Bool) {
        guard let bookID else { return }
        savePosition()
        setLoop(nil)
        let local = LiveAudioStore.file(book: bookID, section: target.number)
        let url = FileManager.default.fileExists(atPath: local.path) ? local : target.url
        let item = Self.item(url)
        errorText = nil
        section = target.number
        time = start
        duration = Double(target.seconds)
        isLoading = true
        player.replaceCurrentItem(with: item)
        player.defaultRate = speed
        if start > 0 { player.seek(to: CMTime(seconds: start, preferredTimescale: 600)) }
        savePosition()
        observe(item)
        if autoplay { resume() } else { updateNowPlaying() }
    }

    /// Глава записи — с телефона или из интернета
    static func item(_ url: URL) -> AVPlayerItem {
        AVPlayerItem(asset: AVURLAsset(url: url, options: [AVURLAssetHTTPUserAgentKey: "LexiStream/1.0 (iOS)"]))
    }

    private func observe(_ item: AVPlayerItem) {
        if timeObserver == nil {
            timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] current in
                MainActor.assumeIsolated { self?.tick(current.seconds) }
            }
        }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.finishedSection() }
        }
        statusObservation = Self.watchStatus(item) { [weak self] status, seconds, error in
            Task { @MainActor in self?.statusChanged(status, seconds: seconds, error: error) }
        }
    }

    /// Время чтения голосом идёт, пока запись звучит; пауза между повторами фразы — тоже слушают
    private func reportTime() {
        if soundObservation == nil, isPlaying {
            soundObservation = Self.watchSound(player) { [weak self] in
                Task { @MainActor in self?.reportTime() }
            }
        }
        let isHeard = isPlaying && (player.timeControlStatus == .playing || loopPause != nil)
        ReadingTime.shared.setVoice(self, book: isHeard ? bookID : nil, title: bookTitle)
    }

    private nonisolated static func watchSound(_ player: AVPlayer, _ handler: @escaping @Sendable () -> Void) -> NSKeyValueObservation {
        player.observe(\.timeControlStatus, options: [.new]) { _, _ in handler() }
    }

    /// KVO зовёт замыкание из своего потока: оно не должно быть «главнопоточным», иначе Swift 6 роняет приложение
    private nonisolated static func watchStatus(_ item: AVPlayerItem,
                                                _ handler: @escaping @Sendable (AVPlayerItem.Status, Double, String?) -> Void) -> NSKeyValueObservation {
        item.observe(\.status, options: [.initial, .new]) { item, _ in
            handler(item.status, item.duration.seconds, item.error?.localizedDescription)
        }
    }

    private func statusChanged(_ status: AVPlayerItem.Status, seconds: Double, error: String?) {
        guard status != .unknown else { return }
        isLoading = false
        if status == .failed {
            isPlaying = false
            errorText = error.map { String(localized: "Не получилось включить главу: \($0)") } ?? String(localized: "Не получилось включить главу.")
        } else {
            errorText = nil
            if seconds.isFinite, seconds > 0 { duration = seconds }
        }
        updateNowPlaying()
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite, !isLoading || isPlaying else { return }
        time = seconds
        if Date().timeIntervalSince(lastSaved) > 5 { savePosition() }
    }

    /// Глава доиграла — следующая; книга кончилась — стоп, в следующий раз с начала последней главы
    private func finishedSection() {
        guard let sections = audiobook?.sections, let index = sections.firstIndex(where: { $0.number == section }) else { return }
        let stops = onSectionEnd?() ?? false
        if index + 1 < sections.count {
            if stops { isPlaying = false }
            load(sections[index + 1], at: 0, autoplay: !stops)
        } else {
            isPlaying = false
            time = 0
            savePosition()
            updateNowPlaying()
        }
    }

    private func savePosition() {
        guard let bookID, let section else { return }
        lastSaved = Date()
        LiveAudioStore.savePosition(book: bookID, section: section, time: time)
    }

    // MARK: - Система

    private func setUpSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    private func setUpRemoteCommands() {
        guard remoteTargets.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor (MPRemoteCommandEvent) -> Void) {
            let target = command.addTarget { event in
                MainActor.assumeIsolated { action(event) }
                return .success
            }
            remoteTargets.append((command, target))
        }
        add(center.playCommand) { [weak self] _ in self?.resume() }
        add(center.pauseCommand) { [weak self] _ in self?.pause() }
        add(center.togglePlayPauseCommand) { [weak self] _ in self?.togglePlay() }
        add(center.nextTrackCommand) { [weak self] _ in self?.nextSection() }
        add(center.previousTrackCommand) { [weak self] _ in self?.previousSection() }
        add(center.changePlaybackPositionCommand) { [weak self] event in
            if let event = event as? MPChangePlaybackPositionCommandEvent { self?.seek(to: event.positionTime) }
        }
    }

    private func updateNowPlaying() {
        guard bookID != nil else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: currentSection?.title ?? bookTitle,
            MPMediaItemPropertyArtist: audiobook?.author ?? "",
            MPMediaItemPropertyAlbumTitle: bookTitle,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(speed) : 0.0,
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// Картинку система просит из своего потока — замыкание не должно быть привязано к главному
    private nonisolated static func artwork(image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
