import Foundation

/// Ползунок «Прозрачность стекла» (Профиль → «Оформление», только в «Стекле»): 0 — самое прозрачное, 1 — самое плотное.
/// Середина — стекло как до ползунка. На прозрачном краю остаётся немного тона: без него чёрные надписи пропадают над чёрной обложкой
nonisolated enum GlassDensity {
    static let storageKey = "glass_density"
    static let standard = 0.5
    static let step = 0.1

    /// Значение ползунка ровно на шкале и в пределах 0…1
    static func snapped(_ density: Double) -> Double {
        guard density.isFinite else { return standard }
        return min(max((density / step).rounded() / (1 / step).rounded(), 0), 1)
    }

    /// iOS 26+: на этом делении и левее — прозрачный вариант стекла Apple (`Glass.clear`), правее — обычный
    static let clearLimit = 0.2

    /// Доля тона для положения ползунка: края и середина заданы, между ними — ровно
    static func amount(_ density: Double, clearest: Double, standard middle: Double, densest: Double) -> Double {
        let value = snapped(density)
        if value == standard { return middle }
        if value < standard { return clearest + (middle - clearest) * value / standard }
        return middle + (densest - middle) * (value - standard) / (1 - standard)
    }
}
