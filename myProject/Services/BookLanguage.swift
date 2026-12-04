import Foundation
import NaturalLanguage

/// Язык книги — по кусочкам связного текста из начала, трети и двух третей книги:
/// перевод, подсветка правил чтения и голос — только для английского
nonisolated enum BookLanguage {
    static let english = "en"

    /// Код языка («en», «ru»…); не распознался — считаем английским, как было до режимов
    static func detect(_ chapters: [BookChapter]) -> String {
        let all = chapters.flatMap(\.paragraphs)
        guard !all.isEmpty else { return english }
        // Только связный текст — абзацы от 8 слов со строчными буквами. Титульный лист, перечень глав римскими цифрами
        // и список иллюстраций в начале книги выбор не сбивают («Гордость и предубеждение» выходила венгерской,
        // русская книга в PDF — казахской). Таких абзацев почти нет (языки без строчных букв) — берём все
        let prose = all.filter { paragraph in
            paragraph.split(whereSeparator: \.isWhitespace).count(where: { $0.contains(where: \.isLowercase) }) >= 8
        }
        let paragraphs = prose.count >= 10 ? prose : all
        // По ~2000 знаков из трёх мест книги: одно место (длинное начало) не забивает всю выборку
        var sample = ""
        for start in [0, paragraphs.count / 3, paragraphs.count * 2 / 3] {
            var taken = 0
            for paragraph in paragraphs[start...] {
                guard taken < 2000 else { break }
                sample += paragraph + "\n"
                taken += paragraph.count
            }
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        return recognizer.dominantLanguage?.rawValue ?? english
    }
}
