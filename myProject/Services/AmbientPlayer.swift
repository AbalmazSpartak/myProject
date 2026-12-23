import AVFoundation
import Observation

/// Фоновые звуки читалки: какие выбраны, громкость, таймер. Звук рисует AmbientMixer через AVAudioEngine.
/// Выбор и громкость запоминаются, но сами при открытии книги не включаются; закрыли книгу — пауза.
/// Пока читает голос — фон тише; звонок — пауза, после него звук продолжается
@MainActor @Observable
final class AmbientPlayer {
    static let shared = AmbientPlayer()
    static let soundsKey = "ambient_sounds"
    static let volumeKey = "ambient_volume"
    static let timerOptions = [15, 30, 60]
    /// Во сколько раз тише фон, пока читает голос
    private static let voiceDuck: Float = 0.35

    private(set) var selected: Set<AmbientKind>
    private(set) var isPlaying = false
    /// От 0,05 до 1; на слух громкость растёт ровнее, если брать квадрат
    var volume: Double {
        didSet {
            UserDefaults.standard.set(volume, forKey: Self.volumeKey)
            applyMaster()
        }
    }
    /// Таймер «выключить через»: сколько минут выбрано и когда выключится
    private(set) var timerMinutes: Int?
    private(set) var timerEnd: Date?
    /// Читает голос книги или диктор — фон тише
    var isVoiceSpeaking = false {
        didSet { if oldValue != isVoiceSpeaking { applyMaster() } }
    }

    @ObservationIgnored private let mixer = AmbientMixer()
    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var node: AVAudioSourceNode?
    @ObservationIgnored private var stopTask: Task<Void, Never>?
    @ObservationIgnored private var timerTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private init() {
        let defaults = UserDefaults.standard
        selected = Set((defaults.stringArray(forKey: Self.soundsKey) ?? []).compactMap(AmbientKind.init(rawValue:)))
        volume = defaults.object(forKey: Self.volumeKey) as? Double ?? 0.7
        observe()
    }

    /// Нажали плитку: звук включается или выключается; первый выбранный звук запускает игру
    func toggle(_ kind: AmbientKind) {
        if selected.contains(kind) { selected.remove(kind) } else { selected.insert(kind) }
        UserDefaults.standard.set(selected.map(\.rawValue).sorted(), forKey: Self.soundsKey)
        if selected.isEmpty {
            pause()
        } else if isPlaying {
            applyKinds()
        } else {
            play()
        }
    }

    func play() {
        guard !selected.isEmpty else { return }
        stopTask?.cancel()
        isPlaying = true
        applyMaster()
        applyKinds()
        startEngine()
    }

    /// Звук плавно затихает, через несколько секунд двигатель останавливается; таймер снимается
    func pause() {
        isPlaying = false
        timerTask?.cancel()
        timerTask = nil
        timerMinutes = nil
        timerEnd = nil
        applyKinds()
        stopTask?.cancel()
        stopTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, !Task.isCancelled, !self.isPlaying else { return }
            self.engine.stop()
        }
    }

    /// «Выключить через»: nil — без таймера. Выбранный таймер включает звук, если он стоял
    func setTimer(minutes: Int?) {
        timerTask?.cancel()
        timerTask = nil
        timerMinutes = minutes
        guard let minutes else {
            timerEnd = nil
            return
        }
        let seconds = Double(minutes) * 60
        timerEnd = Date.now.addingTimeInterval(seconds)
        if !isPlaying { play() }
        timerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            self.pause()
        }
    }

    private func applyKinds() {
        for kind in AmbientKind.allCases {
            mixer.setTarget(kind, isPlaying && selected.contains(kind) ? 1 : 0)
        }
    }

    private func applyMaster() {
        let level = Float(volume * volume)
        mixer.setMaster(isVoiceSpeaking ? level * Self.voiceDuck : level)
    }

    private func startEngine() {
        if node == nil {
            guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(AmbientMixer.rate), channels: 2) else { return }
            let node = Self.makeNode(mixer, format: format)
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            self.node = node
        }
        let session = AVAudioSession.sharedInstance()
        // Голос книги уже поставил «воспроизведение» — не трогаем; иначе ставим, чтобы звук шёл при выключенном экране
        if session.category != .playback { try? session.setCategory(.playback) }
        try? session.setActive(true)
        if !engine.isRunning { try? engine.start() }
    }

    /// Звук рисует аудиопоток — замыкание создаётся вне главного актора
    private nonisolated static func makeNode(_ mixer: AmbientMixer, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard buffers.count >= 2,
                  let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            mixer.render(frames: Int(frameCount), left: left, right: right)
            return noErr
        }
    }

    private func observe() {
        let center = NotificationCenter.default
        observers = [
            // Звонок или будильник остановил звук — после них продолжаем, если звук не выключали
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                guard type == AVAudioSession.InterruptionType.ended.rawValue else { return }
                MainActor.assumeIsolated {
                    guard let self, self.isPlaying else { return }
                    self.startEngine()
                }
            },
            // Наушники, колонка или настройки звука сменились — двигатель остановлен системой, запускаем снова
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isPlaying else { return }
                    self.startEngine()
                }
            },
        ]
    }
}
