import Foundation

/// Звук нескольких предложений, сказанных одним куском, — обратно по предложениям.
/// Запись главы и чтение вслух Kokoro на нейроядре озвучивают подряд идущие предложения одного говорящего вместе:
/// так интонация как в живой речи (отдельное «Oh dear!» модель говорит смазанно и растянуто, с секундой тишины вокруг),
/// а хранят, играют и подсвечивают их по одному (pieces). Kokoro на процессоре делит свои большие куски по длине текста (split)
nonisolated enum SpeechCut {
    /// Звук одного вызова голоса — по предложениям texts: границы по началам слов модели (нет их — по длине текста),
    /// тишина модели по краям срезана (между предложениями внутри остаётся пауза самой модели), всплеск перед первым
    /// словом заглушён (quietOnset). starts — начала слов от начала своего куска; nil — модель их не дала или не совпало число слов
    static func pieces(_ samples: [Float], rate: Double, words: [Double]?, texts: [String]) -> [(samples: [Float], starts: [Double]?)] {
        let perPiece = wordStarts(words, wordCounts: texts.map(wordCount))
        let ranges = bounds(samples, rate: rate, words: perPiece, weights: texts.map { $0.count + 5 })
        return ranges.indices.map { index in
            let range = trimmed(ranges[index], in: samples, rate: rate, lead: index == 0, tail: index == ranges.count - 1)
            var part = Array(samples[range])
            let shift = Double(range.lowerBound) / rate
            // Слово в конце фразы модель иногда почти не говорит («We must have a» — «a» после конца звука):
            // его начало — не дальше конца куска, подсветка не уходит в следующий
            let length = Double(part.count) / rate
            let starts = perPiece.map { $0[index].map { min(max($0 - shift, 0), length) } }
            if let first = starts?.first { quietOnset(&part, rate: rate, firstWord: first) }
            return (part, starts)
        }
    }

    /// Громкость (окно 10 мс) всплеска перед первым словом; речь после выравнивания (ReaderSpeech.leveled) ~0,1–0,2
    static let burst: Float = 0.05

    /// Модель, начиная не с начала предложения («said Alice» после реплики, «DRINK ME» посреди слов автора), часто говорит
    /// перед первым словом короткий лишний звук — Whisper слышит «he said Alice», «that DRINK ME». Есть громкий звук раньше,
    /// чем за 0,1 с до первого слова (firstWord — секунды от начала part), — всё до самого тихого места между −0,1 и −0,02 с
    /// от слова глушится, дальше плавный вход 10 мс. Речь нарастает плавно, без всплеска, — не трогаем: иначе срезается
    /// начало слова (резали всегда — «I» стало «thy»). Проверено Whisper'ом на главе 1 «Alice» (2026-12-13):
    /// лишних слов на смене голоса 16 → 1, ошибок распознавания 60 → 39 из 2166 слов
    static func quietOnset(_ part: inout [Float], rate: Double, firstWord: Double) {
        let window = max(Int(rate * 0.01), 2)
        let from = max(Int((firstWord - 0.10) * rate), 0)
        let to = min(max(Int((firstWord - 0.02) * rate), 0), part.count)
        guard to - from >= window, loudest(part, from: 0, to: from, window: window) >= burst,
              let cut = quietest(part, from: from, to: to, window: window) else { return }
        let fade = min(window, part.count - cut)
        for index in 0..<cut { part[index] = 0 }
        for index in 0..<fade { part[cut + index] *= Float(index) / Float(fade) }
    }

    /// Громкость самого громкого окна между from и to; места нет — 0
    private static func loudest(_ samples: [Float], from: Int, to: Int, window: Int) -> Float {
        var loudest: Float = 0
        for position in stride(from: from, through: to - window, by: max(window / 2, 1)) {
            var energy: Float = 0
            for index in position..<(position + window) { energy += samples[index] * samples[index] }
            loudest = max(loudest, (energy / Float(window)).squareRoot())
        }
        return loudest
    }

    /// Подряд идущие куски одного говорящего — вместе, пока текст через пробел не длиннее limit
    /// (Kokoro на нейроядре: память растёт с длиной фразы, см. ReaderSpeech.limited)
    static func groups<Speaker: Equatable>(_ items: [(length: Int, speaker: Speaker)], limit: Int) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var start = 0
        var length = 0
        for (index, item) in items.enumerated() {
            if index > start, item.speaker != items[start].speaker || length + 1 + item.length > limit {
                result.append(start..<index)
                start = index
                length = 0
            }
            length += (index > start ? 1 : 0) + item.length
        }
        if start < items.count { result.append(start..<items.count) }
        return result
    }

    /// Слова текста — так же, как их считает подсветка: буквы и цифры, с апострофом и дефисом внутри
    static let wordPattern = try! NSRegularExpression(pattern: #"[\p{L}\p{N}]+(?:['’\-][\p{L}\p{N}]+)*"#)

    static func wordCount(_ text: String) -> Int {
        wordPattern.numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }

    /// Начала слов модели (секунды от начала общего звука) — по предложениям; nil — число слов не совпало с текстом
    /// (число цифрами, сокращение) или в предложении нет слов: тогда границы по длине текста
    static func wordStarts(_ starts: [Double]?, wordCounts: [Int]) -> [[Double]]? {
        guard let starts, !wordCounts.contains(0), wordCounts.reduce(0, +) == starts.count else { return nil }
        var result: [[Double]] = []
        var index = 0
        for count in wordCounts {
            result.append(Array(starts[index..<(index + count)]))
            index += count
        }
        return result
    }

    /// Границы предложений в звуке. Есть начала слов — граница в самом тихом месте между последним словом
    /// одного предложения (не раньше 0,08 с от его начала) и первым словом следующего; нет — по длине текста (weights)
    static func bounds(_ samples: [Float], rate: Double, words: [[Double]]?, weights: [Int]) -> [Range<Int>] {
        guard let words, words.count == weights.count else { return split(samples, rate: rate, weights: weights) }
        guard words.count > 1 else { return [0..<samples.count] }
        let window = max(Int(rate * 0.01), 2)
        var cuts = [0]
        for index in 0..<(words.count - 1) {
            guard let last = words[index].last, let next = words[index + 1].first else { return split(samples, rate: rate, weights: weights) }
            let lower = cuts[cuts.count - 1]
            let to = min(max(Int(next * rate), lower + 1), samples.count)
            let from = min(max(Int((last + 0.08) * rate), lower + 1), to)
            cuts.append(quietest(samples, from: from, to: to, window: window) ?? to)
        }
        cuts.append(samples.count)
        return zip(cuts, cuts.dropFirst()).map { $0..<$1 }
    }

    /// По длине текста (weights), подогнанные к самому тихому месту рядом (±0,6 с)
    static func split(_ samples: [Float], rate: Double, weights: [Int]) -> [Range<Int>] {
        let total = weights.reduce(0, +)
        guard weights.count > 1, total > 0 else { return [0..<samples.count] }
        let window = max(Int(rate * 0.02), 2)
        let radius = Int(rate * 0.6)
        var bounds = [0]
        var sum = 0
        for weight in weights.dropLast() {
            sum += weight
            let estimate = Int(Double(samples.count) * Double(sum) / Double(total))
            let lower = bounds[bounds.count - 1]
            let from = max(lower + window, estimate - radius)
            let to = min(samples.count - window, estimate + radius)
            bounds.append(quietest(samples, from: from, to: to, window: window) ?? min(max(estimate, lower), samples.count))
        }
        bounds.append(samples.count)
        return zip(bounds, bounds.dropFirst()).map { $0..<$1 }
    }

    /// Середина самого тихого окна между from и to; nil — места нет
    private static func quietest(_ samples: [Float], from: Int, to: Int, window: Int) -> Int? {
        guard from < to, to - from >= window else { return nil }
        var best: Int?
        var quietest = Float.infinity
        for position in stride(from: from, through: to - window, by: max(window / 2, 1)) {
            var energy: Float = 0
            for index in position..<(position + window) { energy += samples[index] * samples[index] }
            if energy < quietest {
                quietest = energy
                best = position + window / 2
            }
        }
        return best
    }

    /// Сколько тишины оставить перед речью и после неё (затухание); остальные паузы задаёт плеер
    static let leadMargin = 0.05
    static let tailMargin = 0.15
    /// Тише этого (громкость окна 5 мс, звук уже выровнен: речь ~0,1) — тишина
    static let silence: Float = 0.003

    /// Кусок без лишней тишины по краям: lead — в начале, tail — в конце. Совсем без речи — как есть
    static func trimmed(_ range: Range<Int>, in samples: [Float], rate: Double, lead: Bool, tail: Bool) -> Range<Int> {
        let window = max(Int(rate * 0.005), 1)
        func loud(_ position: Int) -> Bool {
            let end = min(position + window, range.upperBound)
            guard end > position else { return false }
            var energy: Float = 0
            for index in position..<end { energy += samples[index] * samples[index] }
            return (energy / Float(end - position)).squareRoot() > silence
        }
        guard let first = stride(from: range.lowerBound, to: range.upperBound, by: window).first(where: loud),
              let last = stride(from: range.upperBound - window, through: range.lowerBound, by: -window).first(where: loud)
        else { return range }
        let lower = lead ? max(range.lowerBound, first - Int(rate * leadMargin)) : range.lowerBound
        let upper = tail ? min(range.upperBound, last + window + Int(rate * tailMargin)) : range.upperBound
        return lower < upper ? lower..<upper : range
    }
}
