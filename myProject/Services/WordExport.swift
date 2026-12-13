import Foundation

/// Выгрузка своих слов в файл: таблица CSV (Excel, Numbers, Google Таблицы) или текстовый файл, который Anki импортирует сам
nonisolated enum WordExport {
    enum Format: String, CaseIterable, Identifiable, Sendable {
        case csv, anki

        var id: Self { self }

        var title: String {
            switch self {
            case .csv: String(localized: "Таблица CSV")
            case .anki: "Anki"
            }
        }

        var fileExtension: String {
            switch self {
            case .csv: "csv"
            case .anki: "txt"
            }
        }
    }

    /// Слово для выгрузки — уже без базы данных
    struct Row: Sendable, Equatable {
        var word: String
        var translation: String
        /// Без скобок и косых черт: ˈwʊdn
        var transcription: String
        /// По-русски коротко: прил., гл.
        var partOfSpeech: String
        /// Со словом в <b>…</b>, как примеры в базе
        var example: String
        /// Книга, откуда пример; пусто — словарный пример
        var exampleSource: String
        var level: String
        /// «Новое», «Учу», «Знаю»
        var status: String
        /// Свои словари, в которых слово (названия книг, сканов)
        var lists: [String]
    }

    /// Разделитель — точка с запятой: Excel с русскими настройками открывает такой файл по столбцам
    /// (с запятой всё попадает в один столбец); Numbers и Google Таблицы находят разделитель сами
    static let csvSeparator = ";"
    static let csvHeader = ["Слово", "Перевод", "Транскрипция", "Часть речи", "Пример", "Откуда пример", "Уровень", "Состояние", "Словари"]

    /// Готовый файл: CSV — с меткой UTF-8 в начале (без неё Excel показывает кириллицу «кракозябрами»)
    static func data(_ rows: [Row], format: Format) -> Data {
        switch format {
        case .csv: Data(("\u{FEFF}" + csv(rows)).utf8)
        case .anki: Data(anki(rows).utf8)
        }
    }

    // MARK: - CSV

    static func csv(_ rows: [Row]) -> String {
        var lines = [csvHeader.map(csvField).joined(separator: csvSeparator)]
        for row in rows {
            let fields = [row.word, row.translation, row.transcription, row.partOfSpeech, plain(row.example),
                          row.exampleSource, row.level, row.status, row.lists.joined(separator: "; ")]
            lines.append(fields.map(csvField).joined(separator: csvSeparator))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// Поле таблицы: в кавычках, если внутри разделитель, кавычка, перенос строки или пробел по краям; кавычки удваиваются
    static func csvField(_ value: String) -> String {
        let needsQuotes = value.contains(csvSeparator) || value.contains(",") || value.contains("\"")
            || value.contains("\n") || value.contains("\r") || value.first == " " || value.last == " "
        guard needsQuotes else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    // MARK: - Anki

    /// Текстовый файл для импорта в Anki (Файл → Импорт): строки-настройки сверху, дальше по заметке на строку —
    /// лицевая сторона, обратная, метки. Колода создаётся сама; тип заметки — обычный («Основной»)
    static func anki(_ rows: [Row], deck: String = "LexiStream") -> String {
        var lines = ["#separator:tab", "#html:true", "#deck:\(deck)", "#tags column:3"]
        for row in rows {
            lines.append([ankiFront(row), ankiBack(row), ankiTags(row)].map(ankiField).joined(separator: "\t"))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Лицевая сторона — слово
    static func ankiFront(_ row: Row) -> String {
        html(row.word)
    }

    /// Обратная: перевод; транскрипция и часть речи серым; пример со словом жирным; книга мелко
    static func ankiBack(_ row: Row) -> String {
        var parts = [html(row.translation)]
        let details = [row.transcription.isEmpty ? "" : "/\(row.transcription)/", row.partOfSpeech]
            .filter { !$0.isEmpty }.map(html).joined(separator: " · ")
        if !details.isEmpty { parts.append("<span style=\"color:#888\">\(details)</span>") }
        if !row.example.isEmpty {
            var example = "<br>" + exampleHTML(row.example)
            if !row.exampleSource.isEmpty {
                example += "<br><span style=\"color:#888;font-size:85%\">— \(html(row.exampleSource))</span>"
            }
            parts.append(example)
        }
        return parts.joined(separator: "<br>")
    }

    /// Метки через пробел, в метке пробелов нет: LexiStream B1 учу
    static func ankiTags(_ row: Row) -> String {
        ["LexiStream", row.level, row.status.lowercased()]
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "_") }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Поле Anki — всегда в кавычках (иначе поле, начатое с кавычки, сбивает разбор), без табуляций и переносов внутри
    static func ankiField(_ value: String) -> String {
        let flat = value.replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        return "\"" + flat.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    // MARK: - Текст

    /// Пример без разметки: <b>wooden</b> → wooden
    static func plain(_ example: String) -> String {
        example.replacingOccurrences(of: "<b>", with: "").replacingOccurrences(of: "</b>", with: "")
    }

    /// Пример для Anki: знаки HTML обезврежены, выделение слова <b>…</b> оставлено
    static func exampleHTML(_ example: String) -> String {
        html(example).replacingOccurrences(of: "&lt;b&gt;", with: "<b>").replacingOccurrences(of: "&lt;/b&gt;", with: "</b>")
    }

    static func html(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// LexiStream-слова-2026-12-04.csv, LexiStream-Anki-2026-12-04.txt
    static func fileName(format: Format, date: Date = Date()) -> String {
        let day = date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        return format == .csv ? "LexiStream-слова-\(day).csv" : "LexiStream-Anki-\(day).txt"
    }
}
