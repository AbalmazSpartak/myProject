import Foundation

/// Разметка говорящих для книги (тест многоголосой записи «по героям»): кто произносит каждую реплику и каким голосом.
/// Файл JSON в Application Support с именем speakers-*.json (кладётся на телефон с компьютера, без пересборки);
/// книга находится по названию. Нет файла — запись как раньше: все реплики одним голосом реплик
nonisolated struct SpeakerScript: Codable, Sendable {
    struct Line: Codable, Sendable {
        /// Глава, абзац и номер реплики в абзаце — как в книге приложения и у DialogueSpans
        let c: Int
        let p: Int
        let q: Int
        /// Кто говорит; «narrator» — голос рассказчика (подпись к картинке в кавычках, не речь)
        let s: String
        /// Начало реплики — проверка, что разметка совпала с текстом книги
        let t: String?
        /// Пол («m»/«f») — у героя без своего голоса
        let g: String?
    }

    /// Меняется при каждой новой разметке: запись с прежней разметкой хранится отдельно и не путается с новой
    let id: String
    let title: String
    /// Герой → голос Kokoro («Elizabeth» → «bf_emma»)
    let voices: [String: String]
    /// Голоса для героев без своего голоса, по полу
    let male: String?
    let female: String?
    let lines: [Line]

    static let narrator = "narrator"

    struct Key: Hashable {
        let chapter: Int
        let paragraph: Int
        let quote: Int
    }

    /// Реплики по месту в книге
    func index() -> [Key: Line] {
        Dictionary(lines.map { (Key(chapter: $0.c, paragraph: $0.p, quote: $0.q), $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Главы, для которых есть разметка
    var chapters: Set<Int> { Set(lines.map(\.c)) }

    /// Голос реплики по имени (Kokoro): свой голос героя, иначе по полу; nil — рассказчик или голос не задан
    func voiceName(for line: Line) -> String? {
        if line.s == Self.narrator { return nil }
        if let own = voices[line.s] { return own }
        switch line.g {
        case "m": return male
        case "f": return female
        default: return nil
        }
    }

    // MARK: - Файлы

    private static var folder: URL { URL.applicationSupportDirectory }

    /// Разметка для книги с этим названием; nil — разметки нет
    static func find(title: String) -> SpeakerScript? {
        let wanted = DialogueSpans.letters(title, limit: 200)
        guard !wanted.isEmpty,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return nil }
        for file in files where file.lastPathComponent.hasPrefix("speakers-") && file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let script = try? JSONDecoder().decode(SpeakerScript.self, from: data) else { continue }
            let name = DialogueSpans.letters(script.title, limit: 200)
            if !name.isEmpty, wanted.contains(name) { return script }
        }
        return nil
    }
}
