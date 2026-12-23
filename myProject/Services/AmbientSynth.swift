import Foundation

// MARK: - Фоновые звуки читалки: дождь, гроза, море, ветер — создаются на лету из шума, без файлов.
// Всё здесь работает в аудиопотоке: без выделения памяти и без блокировок.
// Динамик iPhone почти не играет ниже 200 Гц — гром и прибой собраны не только из баса, иначе их не слышно

/// Какие фоновые звуки есть
nonisolated enum AmbientKind: String, CaseIterable, Identifiable, Sendable {
    case rain, storm, sea, wind
    var id: String { rawValue }
}

/// Случайные числа для звука: быстрые, без выделения памяти (xorshift64*)
nonisolated struct AmbientRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed }

    mutating func next() -> UInt64 {
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        return state &* 2_685_821_657_736_338_717
    }

    /// От 0 до 1
    mutating func unit() -> Float { Float(next() >> 40) * (1 / 16_777_216) }
    /// От −1 до 1
    mutating func white() -> Float { unit() * 2 - 1 }
    mutating func range(_ low: Float, _ high: Float) -> Float { low + (high - low) * unit() }
}

// MARK: - Фильтры

/// Однополюсный фильтр нижних частот: y += a·(x − y)
nonisolated struct AmbientLowPass {
    var y: Float = 0

    static func coefficient(cutoff: Float, rate: Float) -> Float { 1 - exp(-2 * .pi * cutoff / rate) }
    /// Сглаживание со временем τ секунд
    static func smoothing(seconds: Float, rate: Float) -> Float { 1 - exp(-1 / (seconds * rate)) }

    mutating func next(_ x: Float, _ a: Float) -> Float {
        y += a * (x - y)
        return y
    }
}

/// Розовый шум из белого (фильтр Пола Келлета): громкость падает к высоким частотам, как у дождя и прибоя
nonisolated struct AmbientPink {
    private var b0: Float = 0, b1: Float = 0, b2: Float = 0

    mutating func next(_ white: Float) -> Float {
        b0 = 0.99765 * b0 + white * 0.0990460
        b1 = 0.96300 * b1 + white * 0.2965164
        b2 = 0.57000 * b2 + white * 1.0526913
        return (b0 + b1 + b2 + white * 0.1848) * 0.25
    }
}

/// Коричневый шум: ещё глуше розового — гул грома и моря
nonisolated struct AmbientBrown {
    private var y: Float = 0

    mutating func next(_ white: Float) -> Float {
        y = (y + 0.02 * white) / 1.02
        return y * 3.5
    }
}

/// Полосовой фильтр (Чемберлин): f = 2·sin(π·частота/sr), damping — чем меньше, тем уже полоса
nonisolated struct AmbientBand {
    private var low: Float = 0, band: Float = 0

    static func frequency(_ hertz: Float, rate: Float) -> Float { 2 * sin(.pi * min(hertz, rate / 6) / rate) }

    mutating func next(_ x: Float, f: Float, damping: Float) -> Float {
        low += f * band
        let high = x - low - damping * band
        band += f * high
        return band
    }
}

/// Медленно бродящее значение: время от времени выбирает новую цель и плавно к ней идёт (порывы, нарастание дождя)
nonisolated struct AmbientDrift {
    private(set) var value: Float
    private var target: Float
    private var countdown = 0
    let low: Float, high: Float
    let hold: ClosedRange<Float>
    let smoothing: Float

    init(low: Float, high: Float, hold: ClosedRange<Float>, seconds: Float, rate: Float) {
        self.low = low
        self.high = high
        self.hold = hold
        value = (low + high) / 2
        target = value
        smoothing = AmbientLowPass.smoothing(seconds: seconds, rate: rate)
    }

    mutating func next(_ random: inout AmbientRandom, rate: Float) -> Float {
        if countdown <= 0 {
            target = random.range(low, high)
            countdown = Int(random.range(hold.lowerBound, hold.upperBound) * rate)
        }
        countdown -= 1
        value += (target - value) * smoothing
        return value
    }
}

// MARK: - Дождь

/// Ровный шум дождя (розовый шум в полосе 400 Гц – 8 кГц, медленно нарастает и стихает) и отдельные капли:
/// короткий щелчок и у части — тихий «плинк» (затухающий тон 1–4 кГц), каждая в своём месте между ушами
nonisolated struct AmbientRain {
    private struct Drop {
        var envelope: Float = 0
        var decay: Float = 0
        var amplitude: Float = 0
        var pan: Float = 0.5
        // Затухающий тон: y = c·y1 − r²·y2
        var y1: Float = 0, y2: Float = 0, c: Float = 0, r2: Float = 0
    }

    let rate: Float
    private let dropChance: Float
    private let hissLevel: Float
    private let dropLevel: Float
    private var pinkL = AmbientPink(), pinkR = AmbientPink()
    private var topL = AmbientLowPass(), topR = AmbientLowPass()
    private var bottomL = AmbientLowPass(), bottomR = AmbientLowPass()
    private var clickL = AmbientLowPass(), clickR = AmbientLowPass()
    private var swell: AmbientDrift
    private var drops: [Drop]
    private let aTop: Float, aBottom: Float, aClick: Float

    /// heavy — ливень для грозы: капель больше, шум гуще
    init(rate: Float, heavy: Bool) {
        self.rate = rate
        dropChance = (heavy ? 85 : 45) / rate
        hissLevel = heavy ? 1.1 : 1
        dropLevel = heavy ? 1.1 : 1
        swell = AmbientDrift(low: heavy ? 0.8 : 0.75, high: heavy ? 1.2 : 1.1, hold: 3...7, seconds: 2.5, rate: rate)
        drops = Array(repeating: Drop(), count: 24)
        aTop = AmbientLowPass.coefficient(cutoff: 8000, rate: rate)
        aBottom = AmbientLowPass.coefficient(cutoff: 400, rate: rate)
        aClick = AmbientLowPass.coefficient(cutoff: 6000, rate: rate)
    }

    mutating func next(_ random: inout AmbientRandom) -> (Float, Float) {
        let level = swell.next(&random, rate: rate) * hissLevel
        let topLeft = topL.next(pinkL.next(random.white()), aTop)
        let topRight = topR.next(pinkR.next(random.white()), aTop)
        var left = (topLeft - bottomL.next(topLeft, aBottom)) * level
        var right = (topRight - bottomR.next(topRight, aBottom)) * level

        if random.unit() < dropChance * level, let free = drops.firstIndex(where: { $0.envelope < 0.001 }) {
            spawn(free, &random)
        }
        var clickLeft: Float = 0, clickRight: Float = 0
        for index in drops.indices where drops[index].envelope >= 0.001 {
            var drop = drops[index]
            let click = random.white() * drop.envelope * drop.amplitude
            let tone = drop.c * drop.y1 - drop.r2 * drop.y2
            drop.y2 = drop.y1
            drop.y1 = tone
            clickLeft += click * (1 - drop.pan)
            clickRight += click * drop.pan
            left += tone * (1 - drop.pan)
            right += tone * drop.pan
            drop.envelope *= drop.decay
            drops[index] = drop
        }
        left += clickL.next(clickLeft, aClick)
        right += clickR.next(clickRight, aClick)
        return (left, right)
    }

    private mutating func spawn(_ index: Int, _ random: inout AmbientRandom) {
        let size = random.unit()
        var drop = Drop()
        drop.envelope = 1
        drop.amplitude = (0.03 + 0.3 * size * size * size) * dropLevel
        drop.decay = exp(-1 / (random.range(0.002, 0.009) * rate))
        drop.pan = random.range(0.1, 0.9)
        if random.unit() < 0.3 {
            let w = 2 * Float.pi * random.range(1200, 4000) / rate
            let r = exp(-1 / (random.range(0.004, 0.014) * rate))
            drop.c = 2 * r * cos(w)
            drop.r2 = r * r
            drop.y1 = drop.amplitude * 0.5 * sin(w)
        }
        drops[index] = drop
    }
}

// MARK: - Гром

/// Далёкий гром раз в 20–60 секунд: треск в начале (фильтр открыт до 1,5–3 кГц и за секунду закрывается до 250 Гц)
/// и долгие перекаты — громкость неровно дрожит. Ближний — громче и резче, дальний — тише и мягче
nonisolated struct AmbientThunder {
    let rate: Float
    private var countdown: Int
    private var time = -1
    private var amplitude: Float = 0, attack: Float = 0.2, decay: Float = 2, cutoffStart: Float = 1500
    private var pinkL = AmbientPink(), pinkR = AmbientPink()
    private var brownL = AmbientBrown(), brownR = AmbientBrown()
    private var firstL = AmbientLowPass(), secondL = AmbientLowPass()
    private var firstR = AmbientLowPass(), secondR = AmbientLowPass()
    private var roll: AmbientDrift
    private var a: Float = 0

    init(rate: Float, firstIn seconds: Float) {
        self.rate = rate
        countdown = Int(seconds * rate)
        roll = AmbientDrift(low: 0.25, high: 1, hold: 0.06...0.35, seconds: 0.08, rate: rate)
    }

    mutating func next(_ random: inout AmbientRandom) -> (Float, Float) {
        guard time >= 0 else {
            countdown -= 1
            if countdown <= 0 { start(&random) }
            return (0, 0)
        }
        let seconds = Float(time) / rate
        if time % 32 == 0 {
            let cutoff = 250 + (cutoffStart - 250) * exp(-seconds / 0.7)
            a = AmbientLowPass.coefficient(cutoff: cutoff, rate: rate)
        }
        let envelope = amplitude * (1 - exp(-seconds / attack)) * exp(-seconds / decay) * roll.next(&random, rate: rate)
        let sourceL = pinkL.next(random.white()) * 0.8 + brownL.next(random.white()) * 0.7
        let sourceR = pinkR.next(random.white()) * 0.8 + brownR.next(random.white()) * 0.7
        let left = secondL.next(firstL.next(sourceL, a), a) * envelope
        let right = secondR.next(firstR.next(sourceR, a), a) * envelope
        time += 1
        if seconds > attack + decay * 5 {
            time = -1
            countdown = Int(random.range(20, 60) * rate)
        }
        return (left, right)
    }

    private mutating func start(_ random: inout AmbientRandom) {
        let near = random.unit()
        amplitude = 2.6 + 3.4 * near
        attack = 0.5 - 0.42 * near
        decay = random.range(1.6, 3.2)
        cutoffStart = 1200 + 1800 * near
        time = 0
    }
}

// MARK: - Море

/// Волны: каждая 7–12 секунд — шум нарастает и светлеет к удару (фильтр до 3,5 кГц), потом откатывается шипением;
/// между волнами — ровный далёкий прибой. Сила и место волны между ушами каждый раз свои
nonisolated struct AmbientSea {
    let rate: Float
    private var phase: Float = 0
    private var step: Float
    private var peak: Float = 0.8
    private var pan: Float = 0.5
    private var pinkL = AmbientPink(), pinkR = AmbientPink()
    private var brownL = AmbientBrown(), brownR = AmbientBrown()
    private var washL = AmbientLowPass(), washR = AmbientLowPass()
    private var surfL = AmbientLowPass(), surfR = AmbientLowPass()
    private var a: Float = 0
    private var count = 0
    private let aSurf: Float

    init(rate: Float) {
        self.rate = rate
        step = 1 / (9 * rate)
        phase = 0.5
        aSurf = AmbientLowPass.coefficient(cutoff: 700, rate: rate)
    }

    mutating func next(_ random: inout AmbientRandom) -> (Float, Float) {
        phase += step
        if phase >= 1 {
            phase -= 1
            step = 1 / (random.range(7, 12) * rate)
            peak = random.range(0.55, 1)
            pan = random.range(0.35, 0.65)
        }
        let floor: Float = 0.1
        let wave = phase < 0.32 ? (phase / 0.32) * (phase / 0.32) : exp(-(phase - 0.32) / 0.2)
        let envelope = floor + (1 - floor) * wave * peak
        if count % 32 == 0 {
            a = AmbientLowPass.coefficient(cutoff: 350 + 3200 * wave * peak, rate: rate)
        }
        count &+= 1
        let sourceL = pinkL.next(random.white()) + brownL.next(random.white()) * 0.5
        let sourceR = pinkR.next(random.white()) + brownR.next(random.white()) * 0.5
        let distantL = surfL.next(sourceL, aSurf) * 0.22
        let distantR = surfR.next(sourceR, aSurf) * 0.22
        let left = washL.next(sourceL, a) * envelope * (1.3 - pan) + distantL
        let right = washR.next(sourceR, a) * envelope * (0.3 + pan) + distantR
        return (left, right)
    }
}

// MARK: - Ветер

/// Ветер: шум в полосе, которая ходит от 220 до 920 Гц вместе с силой порыва (новый порыв каждые 2–7 секунд,
/// нарастает за пару секунд), лёгкое дрожание и тихий свист в сильных порывах
nonisolated struct AmbientWind {
    let rate: Float
    private var gust: AmbientDrift
    private var flutter: AmbientDrift
    private var pinkL = AmbientPink(), pinkR = AmbientPink()
    private var bandL = AmbientBand(), bandR = AmbientBand()
    private var whistleL = AmbientBand(), whistleR = AmbientBand()
    private var f: Float = 0, fWhistle: Float = 0
    private var count = 0

    init(rate: Float) {
        self.rate = rate
        gust = AmbientDrift(low: 0.12, high: 1, hold: 2...7, seconds: 1.8, rate: rate)
        flutter = AmbientDrift(low: 0.8, high: 1.15, hold: 0.08...0.4, seconds: 0.12, rate: rate)
    }

    mutating func next(_ random: inout AmbientRandom) -> (Float, Float) {
        let strength = gust.next(&random, rate: rate)
        if count % 32 == 0 {
            f = AmbientBand.frequency(220 + 700 * strength, rate: rate)
            fWhistle = AmbientBand.frequency((220 + 700 * strength) * 2.4, rate: rate)
        }
        count &+= 1
        let amplitude = (0.1 + 0.9 * strength) * flutter.next(&random, rate: rate)
        let whistle = 0.1 * strength * strength
        let noiseL = pinkL.next(random.white())
        let noiseR = pinkR.next(random.white())
        let left = (bandL.next(noiseL, f: f, damping: 0.8) + whistleL.next(noiseL, f: fWhistle, damping: 0.12) * whistle) * amplitude
        let right = (bandR.next(noiseR, f: f, damping: 0.8) + whistleR.next(noiseR, f: fWhistle, damping: 0.12) * whistle) * amplitude
        return (left, right)
    }
}

// MARK: - Смеситель

/// Все звуки вместе: у каждого своя громкость, она плавно идёт к цели (звук появляется и затихает за пару секунд),
/// общая громкость — тоже плавно. Цели ставит главный поток, render зовёт аудиопоток
nonisolated final class AmbientMixer: @unchecked Sendable {
    static let rate: Float = 48_000
    /// Громкость каждого звука при полной громкости — примерно одинаковая (подобрано по среднему уровню, около −18 дБ)
    static let rainLevel: Float = 0.55, stormLevel: Float = 0.5, seaLevel: Float = 0.68, windLevel: Float = 1.1
    /// Немного левого канала в правый и наоборот: в наушниках шум не звучит «внутри головы»
    static let crossFeed: Float = 0.25

    private var random: AmbientRandom
    private var rain: AmbientRain
    private var downpour: AmbientRain
    private var thunder: AmbientThunder
    private var sea: AmbientSea
    private var wind: AmbientWind
    /// Цели (пишет главный поток) и текущие громкости (только аудиопоток): дождь, гроза, море, ветер, общая
    private let targets = UnsafeMutablePointer<Float>.allocate(capacity: 5)
    private let gains = UnsafeMutablePointer<Float>.allocate(capacity: 5)
    private let kindSmoothing = AmbientLowPass.smoothing(seconds: 0.8, rate: AmbientMixer.rate)
    private let masterSmoothing = AmbientLowPass.smoothing(seconds: 0.25, rate: AmbientMixer.rate)

    init(seed: UInt64 = UInt64(Date().timeIntervalSince1970 * 1000)) {
        let rate = Self.rate
        random = AmbientRandom(seed: seed)
        rain = AmbientRain(rate: rate, heavy: false)
        downpour = AmbientRain(rate: rate, heavy: true)
        thunder = AmbientThunder(rate: rate, firstIn: 8)
        sea = AmbientSea(rate: rate)
        wind = AmbientWind(rate: rate)
        targets.initialize(repeating: 0, count: 5)
        gains.initialize(repeating: 0, count: 5)
    }

    deinit {
        targets.deallocate()
        gains.deallocate()
    }

    private static func slot(_ kind: AmbientKind) -> Int {
        switch kind {
        case .rain: 0
        case .storm: 1
        case .sea: 2
        case .wind: 3
        }
    }

    func setTarget(_ kind: AmbientKind, _ value: Float) { targets[Self.slot(kind)] = value }
    func setMaster(_ value: Float) { targets[4] = value }
    /// Все звуки затихли — двигатель можно останавливать
    var isSilent: Bool { (0..<4).allSatisfy { gains[$0] < 0.0005 && targets[$0] == 0 } }

    func render(frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        let rainLevel = Self.rainLevel, stormLevel = Self.stormLevel, seaLevel = Self.seaLevel, windLevel = Self.windLevel
        let cross = Self.crossFeed
        for frame in 0..<frames {
            for index in 0..<4 { gains[index] += (targets[index] - gains[index]) * kindSmoothing }
            gains[4] += (targets[4] - gains[4]) * masterSmoothing
            var l: Float = 0, r: Float = 0
            if gains[0] > 0.0005 || targets[0] > 0 {
                let (a, b) = rain.next(&random)
                l += a * gains[0] * rainLevel
                r += b * gains[0] * rainLevel
            }
            if gains[1] > 0.0005 || targets[1] > 0 {
                let (a, b) = downpour.next(&random)
                let (c, d) = thunder.next(&random)
                l += (a + c) * gains[1] * stormLevel
                r += (b + d) * gains[1] * stormLevel
            }
            if gains[2] > 0.0005 || targets[2] > 0 {
                let (a, b) = sea.next(&random)
                l += a * gains[2] * seaLevel
                r += b * gains[2] * seaLevel
            }
            if gains[3] > 0.0005 || targets[3] > 0 {
                let (a, b) = wind.next(&random)
                l += a * gains[3] * windLevel
                r += b * gains[3] * windLevel
            }
            left[frame] = Self.softClip((l + r * cross) * gains[4])
            right[frame] = Self.softClip((r + l * cross) * gains[4])
        }
    }

    /// Выше 0,7 — мягкое скругление, чтобы гром или несколько звуков вместе не хрипели
    static func softClip(_ x: Float) -> Float {
        let magnitude = abs(x)
        guard magnitude > 0.7 else { return x }
        let rounded = 0.7 + 0.3 * tanh((magnitude - 0.7) / 0.3)
        return x < 0 ? -rounded : rounded
    }
}
