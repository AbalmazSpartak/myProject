import Foundation

/// Скорость, с которой голос читает книги, — одна на все книги, в Stream её меняют только в плеере.
/// До 2026-12-28 их было две — бегунок в настройках и число в плеере, — и они перемножались
nonisolated enum BookSpeed {
    static let key = "reader_speech_speed"
    /// 0,5 и 0,6 — для начинающих. Нейроголос ниже 1× говорит в обычном темпе, замедляется готовый звук (ReaderSpeech)
    static let steps: [Double] = [0.5, 0.6, 0.75, 1, 1.25, 1.5]

    /// Прежний бегунок «Скорость чтения» из настроек
    static let oldRateKey = "book_speech_rate"
    private static let mergedKey = "book_speed_merged"
    private static let oldRecordingKey = "book_speed_old_recordings"

    /// С какой скоростью говорил голос в главах, записанных при прежнем бегунке: он менял и записи
    static var oldRecordingSpeed: Double { UserDefaults.standard.object(forKey: oldRecordingKey) as? Double ?? 1 }

    static var current: Double { UserDefaults.standard.object(forKey: key) as? Double ?? 1 }

    /// Ближайшая из шести скоростей: «во сколько раз быстрее», а не разница
    static func nearest(to speed: Double) -> Double {
        guard speed > 0 else { return 1 }
        return steps.min { abs(log($0 / speed)) < abs(log($1 / speed)) } ?? 1
    }

    /// Прежние две скорости — в одну: книга звучит так же, как звучала. wordsRate — скорость слов: пока бегунок книг не трогали,
    /// книга шла за ней; factor — во сколько раз бегунок ускорял голос
    static func mergeOldSettings(_ defaults: UserDefaults = .standard, wordsRate: Double?, factor: (Double) -> Double) {
        let wasMerged = defaults.bool(forKey: mergedKey)
        let rate = defaults.object(forKey: oldRateKey) as? Double ?? (wasMerged ? nil : wordsRate)
        let speed = defaults.object(forKey: key) as? Double
        // Уже одна скорость, а бегунок вернула старая резервная копия — он действует, только если своей скорости ещё нет
        if let rate, !wasMerged || speed == nil {
            defaults.set(nearest(to: factor(rate) * (speed ?? 1)), forKey: key)
        }
        if let rate, !wasMerged { defaults.set(factor(rate), forKey: oldRecordingKey) }
        defaults.removeObject(forKey: oldRateKey)
        defaults.set(true, forKey: mergedKey)
    }
}
