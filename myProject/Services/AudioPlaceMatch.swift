import Foundation

/// Место в главе при смене голоса: озвучка текста (нейроголос) ↔ запись LibriVox.
/// Запись к тексту не привязана, поэтому место — по доле: прочитано 40% текста главы → 40% записи, и обратно.
/// Точность — пара абзацев (чтецы читают с разной скоростью), поэтому начинаем чуть раньше расчётного места
nonisolated enum AudioPlaceMatch {
    /// Вступление в начале каждой главы LibriVox («This is a LibriVox recording…»): в тексте его нет
    static let introSeconds = 20.0
    /// Запас назад в записи — чтобы не пропустить начало фразы
    static let rewindSeconds = 10.0
    /// Почти начало главы — начинаем с самого начала
    private static let startThreshold = 0.02

    /// Доля прочитанного текста главы: абзац и символ в нём
    static func textFraction(paragraphs: [String], paragraph: Int, offset: Int = 0) -> Double {
        let lengths = paragraphs.map { Double(($0 as NSString).length) }
        let total = lengths.reduce(0, +)
        guard total > 0, paragraph > 0 || offset > 0 else { return 0 }
        let before = lengths.prefix(max(0, min(paragraph, lengths.count))).reduce(0, +)
        let inside = lengths.indices.contains(paragraph) ? min(Double(max(offset, 0)), lengths[paragraph]) : 0
        return min(max((before + inside) / total, 0), 1)
    }

    /// Секунда записи главы длиной seconds для доли текста: после вступления, с запасом назад
    static func recordingTime(fraction: Double, seconds: Double) -> Double {
        guard fraction > startThreshold, seconds > 0 else { return 0 }
        let intro = min(introSeconds, seconds * 0.05)
        let time = intro + min(fraction, 1) * (seconds - intro) - rewindSeconds
        return min(max(time, 0), max(seconds - 1, 0))
    }

    /// Доля текста для секунды записи: вступление не считается
    static func recordingFraction(time: Double, seconds: Double) -> Double {
        guard seconds > 0 else { return 0 }
        let intro = min(introSeconds, seconds * 0.05)
        return min(max((time - intro) / max(seconds - intro, 1), 0), 1)
    }

    /// Абзац главы для доли текста — на абзац раньше расчётного, чтобы ничего не пропустить
    static func paragraph(fraction: Double, paragraphs: [String]) -> Int {
        guard fraction > startThreshold, !paragraphs.isEmpty else { return 0 }
        let lengths = paragraphs.map { Double(($0 as NSString).length) }
        let target = min(fraction, 1) * lengths.reduce(0, +)
        var passed = 0.0
        var index = 0
        while index < lengths.count - 1, passed + lengths[index] <= target {
            passed += lengths[index]
            index += 1
        }
        return max(index - 1, 0)
    }
}
