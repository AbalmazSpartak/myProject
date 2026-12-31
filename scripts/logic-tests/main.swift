import AVFoundation
import CoreGraphics
import CoreText
import Foundation
import SwiftData

// Тесты логики без экрана: запускаются на компьютере (scripts/run_tests.sh), телефон не нужен.
// Каждая проверка — expect(условие, «что проверяем»); в конце — итог и код выхода.

var passed = 0
var failures: [String] = []

func expect(_ condition: Bool, _ name: String, file: StaticString = #file, line: UInt = #line) {
    if condition { passed += 1 } else { failures.append("\(name) (строка \(line))") }
}

func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ name: String, line: UInt = #line) {
    if actual == expected { passed += 1 } else { failures.append("\(name): получено \(actual), ожидалось \(expected) (строка \(line))") }
}

// MARK: - Склонение

expectEqual(RussianPlural.words(1), "1 слово", "1 слово")
expectEqual(RussianPlural.words(2), "2 слова", "2 слова")
expectEqual(RussianPlural.words(5), "5 слов", "5 слов")
expectEqual(RussianPlural.words(11), "11 слов", "11 слов, не «11 слово»")
expectEqual(RussianPlural.words(21), "21 слово", "21 слово")
expectEqual(RussianPlural.words(112), "112 слов", "112 слов")
expectEqual(RussianPlural.cards(1), "1 карточку", "1 карточку")
expectEqual(RussianPlural.cards(3), "3 карточки", "3 карточки")
expectEqual(RussianPlural.cards(12), "12 карточек", "12 карточек")
expectEqual(RussianPlural.cards(0), "0 карточек", "0 карточек")

// MARK: - Режимы приложения

func setFlags(reader: Bool, learning: Bool, mode: String?) {
    let defaults = UserDefaults.standard
    defaults.set(reader, forKey: AppMode.readerOnlyKey)
    defaults.set(learning, forKey: AppMode.learningOnlyKey)
    if let mode { defaults.set(mode, forKey: AppMode.storageKey) } else { defaults.removeObject(forKey: AppMode.storageKey) }
}
setFlags(reader: true, learning: false, mode: "learning")
expect(AppMode.current == .reading, "«Читаем»: всегда читалка, даже если режим был learning")
setFlags(reader: false, learning: true, mode: "reading")
expect(AppMode.current == .learning, "«Учим английский»: всегда обучение")
setFlags(reader: false, learning: false, mode: "reading")
expect(AppMode.current == .reading, "«Читаем и учим»: берётся выбранный режим")
setFlags(reader: false, learning: false, mode: nil)
expect(AppMode.current == .learning, "режим не задан: обучение по умолчанию")
setFlags(reader: true, learning: true, mode: nil)
expect(AppMode.current == .reading, "оба флага сразу: читалка важнее")
setFlags(reader: false, learning: false, mode: nil)

UserDefaults.standard.removeObject(forKey: AppMode.tapTranslationKey)
expect(AppMode.tapTranslationEnabled, "перевод по нажатию включён по умолчанию")
UserDefaults.standard.set(false, forKey: AppMode.tapTranslationKey)
expect(!AppMode.tapTranslationEnabled, "перевод по нажатию можно выключить")
UserDefaults.standard.removeObject(forKey: AppMode.tapTranslationKey)

// MARK: - Транскрипция из словаря

let sample = """
[{"word":"ensnare","phonetics":[
 {"text":"/ɛnˈsnɛə/","audio":""},
 {"text":"/ɛnˈsnɛ(ə)ɹ/","audio":"https://x/en-us.mp3"},
 {"text":"/ɪnˈsneə/","audio":"https://x/en-uk.mp3"}]}]
""".data(using: .utf8)!
expectEqual(TranscriptionLookup.parse(sample) ?? "", "ɪnˈsneə", "британская запись (метка uk) важнее остальных")
let neutral = #"[{"phonetics":[{"text":"/ˈɡlumi/","audio":""},{"text":"/ˈɡluːmi/","audio":"x-us.mp3"}]}]"#.data(using: .utf8)!
expectEqual(TranscriptionLookup.parse(neutral) ?? "", "ˈɡlumi", "без метки uk — запись без метки раньше американской")
let usOnly = #"[{"phonetics":[{"text":"/ˈkjʊəɹɪɒsɪti/","audio":"c-us.mp3"}]}]"#.data(using: .utf8)!
expectEqual(TranscriptionLookup.parse(usOnly) ?? "", "ˈkjʊərɪɒsɪti", "только американская — берём её, знаки как в базе (ɹ → r)")
expect(TranscriptionLookup.parse(#"[{"phonetics":[]}]"#.data(using: .utf8)!) == nil, "нет транскрипции — nil")
expect(TranscriptionLookup.parse(Data("не json".utf8)) == nil, "мусор вместо ответа — nil")
expect(TranscriptionLookup.isLookupable("ensnare"), "слово ищем")
expect(TranscriptionLookup.isLookupable("well-known"), "слово с дефисом ищем")
expect(!TranscriptionLookup.isLookupable("two words"), "фразу с пробелом не ищем")
expect(!TranscriptionLookup.isLookupable("слово"), "русское слово не ищем")
expect(!TranscriptionLookup.isLookupable("a"), "одну букву не ищем")

// MARK: - PDF: страницы → абзацы

let page1 = """
Chapter One
It was a bright cold day in April, and the clocks were striking
thirteen. Winston Smith, his chin nuzzled into his breast in an
effort to escape the vile wind, slipped quickly through the glass
doors of Victory Mansions.
12
The hallway smelled of boiled cabbage and old rag mats. At one end
of it a coloured poster, too large for indoor display, had been tacked
to the wall. It depicted simply an enormous face.
"""
let page2 = """
The face of a man of about forty-five, with a heavy black mous-
tache and ruggedly handsome features.
"""
let paragraphs = PDFBook.paragraphs(from: [page1, page2])
expectEqual(paragraphs.count, 4, "абзацы: заголовок отдельно + три абзаца")
expectEqual(paragraphs.first ?? "", "Chapter One", "короткая строка без точки — заголовок отдельным абзацем")
expect(paragraphs.contains { $0.contains("striking thirteen") }, "строки одного абзаца склеены пробелом")
expect(!paragraphs.contains { $0 == "12" }, "номер страницы отброшен")
expect(paragraphs.contains { $0.contains("moustache") }, "перенос слова по слогам склеен (mous- tache → moustache)")
expect(paragraphs.allSatisfy { !$0.hasPrefix(" ") && !$0.contains("  ") }, "в абзацах нет лишних пробелов")
expect(PDFBook.paragraphs(from: ["", "  \n \n"]).isEmpty, "пустые страницы дают пустой список")
// Колонка одной длинной строкой (так отдают текст некоторые двухколоночные PDF)
let sentence = "The morning sun climbed slowly over the hills and the farmers were already at work in the fields. "
let longColumn = String(repeating: sentence, count: 14)
let longParagraphs = PDFBook.paragraphs(from: [longColumn])
expect(longParagraphs.count >= 3, "длинная строка колонки делится на несколько абзацев")
expect(longParagraphs.allSatisfy { $0.count <= 600 }, "абзацы из длинной строки не длиннее ~600 знаков")
expect(longParagraphs.allSatisfy { $0.hasSuffix(".") }, "куски длинной строки кончаются на границе предложения")
// Правая колонка обычными короткими строками после длинной левой: остаётся одним абзацем, а не разваливается построчно
let rightColumn = ["When spring finally arrived, it came all at once.", "The snow melted in a single week, and the", "meadows filled with flowers that no one had", "seen for years."].joined(separator: "\n")
let mixed = PDFBook.paragraphs(from: [longColumn + "\n" + rightColumn])
expectEqual(mixed.count, longParagraphs.count + 1, "строки правой колонки после длинной левой склеены в один абзац")

// Колонтитул вверху каждой страницы (и с номером страницы внизу) убирается; строка с одной страницы остаётся
let headerPages = (1...6).map { ["Джордж Оруэлл: «Скотный двор»", "Текст страницы \($0) про ферму.", "\($0) Скотный двор"] }
    + [["Особая строка", "Текст последней страницы."]]
let noHeaders = PDFBook.withoutRunningLines(headerPages)
expect(noHeaders.allSatisfy { !$0.contains("Джордж Оруэлл: «Скотный двор»") }, "колонтитул сверху убран со всех страниц")
expect(noHeaders.allSatisfy { !$0.contains { $0.hasSuffix("Скотный двор") } }, "колонтитул снизу с номером страницы убран")
expectEqual(noHeaders[0], ["Текст страницы 1 про ферму."], "текст страницы остался")
expectEqual(noHeaders[6].first ?? "", "Особая строка", "строка с одной страницы — не колонтитул")

// Оглавление PDF: главы внутри папки, несколько пунктов на одной странице, глава с середины страницы
let outline = [
    PDFBook.OutlineItem(title: "Обложка", page: 0),
    PDFBook.OutlineItem(title: "Джордж Оруэлл", page: 1),
    PDFBook.OutlineItem(title: "Скотный двор", page: 1, children: [
        PDFBook.OutlineItem(title: "Глава I", page: 1),
        PDFBook.OutlineItem(title: "Глава II", page: 2),
    ]),
]
let outlinePages = [
    "Джордж Оруэлл\nСкотный двор\nПеревод с английского.",
    "Джордж Оруэлл\nСкотный двор\nГлава I\nМистер Джонс закрыл курятник.",
    "Вся ферма погрузилась в сон.\nГлава II\nЧерез три дня майор умер.",
]
let outlineBook = PDFBook.outlineChapters(outline, pageTexts: outlinePages)
expectEqual(outlineBook.map(\.title), ["Обложка", "Глава I", "Глава II"], "главы из папки оглавления, пустые пункты пропущены")
expect(outlineBook.count == 3 && outlineBook[1].paragraphs.joined(separator: " ").contains("погрузилась в сон"),
       "конец главы на странице следующей остаётся в своей главе")
expectEqual(outlineBook.last?.paragraphs.first ?? "", "Через три дня майор умер.", "глава начинается после строки с названием")

// «Глава VII» после длинной строки (абзац не кончился по длине) — всё равно отдельный абзац
let gluedPage = ["так легко остановить. Помните, товарищи, что мы не можем медлить, мы должны беречь каждый",
                 "день! Вперед, товарищи! Да здравствует мельница! Да здравствует скотский хутор!",
                 "Глава VII",
                 "Зима была жестокой. Штормовые ветра следовали за дождем и снегом, а затем ударили морозы,",
                 "и так продолжалось всю зиму."].joined(separator: "\n")
expect(PDFBook.paragraphs(from: [gluedPage]).contains("Глава VII"), "строка «Глава VII» не приклеивается к прошлому абзацу")

// Сканы PDF: картинки в тексте (схемы и таблицы — абзацем из одного знака BookFigure)
expectEqual(BookFigure.id(of: BookFigure.marker(7)) ?? -1, 7, "знак картинки → номер и обратно")
expect(BookFigure.id(of: "a") == nil && !BookFigure.isFigure(BookFigure.marker(3) + "x"), "обычный текст — не картинка")
// Абзац, прерванный схемой: схема с подписью сверху и источником снизу встаёт после абзаца
let figureLine = [BookFigure.marker(0), "Рисунок 1. Схема", "Источник: отчёт"].joined(separator: PDFFigures.partSeparator)
let figurePage = ["Это начало абзаца, которое идёт до самого конца строки и дальше", figureLine,
                  "продолжается на следующей строке после схемы."].joined(separator: "\n")
expectEqual(PDFBook.paragraphs(from: [figurePage]),
            ["Это начало абзаца, которое идёт до самого конца строки и дальше продолжается на следующей строке после схемы.",
             "Рисунок 1. Схема", BookFigure.marker(0), "Источник: отчёт"], "схема — после абзаца, подпись над ней, источник под ней")
// Схема на странице: рамка с линией внутри между строками текста — одна картинка, подпись «Рисунок…» над ней — подпись
var inkCells = [UInt8](repeating: 0, count: 300 * 400)
func inkRect(_ rows: ClosedRange<Int>, _ columns: ClosedRange<Int>) {
    for row in rows { for column in columns { inkCells[row * 300 + column] = 200 } }
}
inkRect(160...162, 60...240); inkRect(238...240, 60...240); inkRect(160...240, 60...62); inkRect(160...240, 238...240)
for step in 0...70 { inkRect((165 + step)...(165 + step), (70 + step * 2)...(72 + step * 2)) }
var scanLines: [PDFFigures.Line] = []
for index in 0..<8 {
    let top = 0.95 - Double(index) * 0.02
    scanLines.append(PDFFigures.Line(text: "Обычная строка текста книги номер \(index), длинная, во всю ширину страницы",
                                     box: CGRect(x: 0.1, y: top - 0.015, width: 0.8, height: 0.015)))
    inkRect(Int((1 - top) * 400)...Int((1 - top + 0.012) * 400), 30...270)
}
scanLines.append(PDFFigures.Line(text: "Рисунок 1. Схема оценки", box: CGRect(x: 0.3, y: 0.612, width: 0.4, height: 0.015)))
let scanRegions = PDFFigures.regions(lines: scanLines, ink: PDFFigures.InkGrid(columns: 300, rows: 400, dark: inkCells))
expectEqual(scanRegions.count, 1, "рамка со схемой — одна картинка")
if let region = scanRegions.first {
    expect(region.box.contains(CGPoint(x: 0.5, y: 0.5)) && region.box.width >= 0.55 && region.box.maxY < 0.75,
           "картинка — по рамке, без строк текста над ней")
    expectEqual(region.above, [8], "«Рисунок 1…» над схемой — её подпись")
}
// Рисунок в рамке, открытой справа: подписи и числа внутри не режут его на куски — вся рамка одна картинка
var framedCells = [UInt8](repeating: 0, count: 300 * 400)
func framedRect(_ rows: ClosedRange<Int>, _ columns: ClosedRange<Int>) {
    for row in rows { for column in columns { framedCells[row * 300 + column] = 200 } }
}
framedRect(100...101, 20...290); framedRect(300...301, 20...290); framedRect(100...301, 20...21)
var framedLines: [PDFFigures.Line] = []
for (index, top) in [0.72, 0.6, 0.48, 0.36].enumerated() {
    let x = 0.1 + Double(index) * 0.2
    framedLines.append(PDFFigures.Line(text: "Подпись \(index)", box: CGRect(x: x, y: top - 0.015, width: 0.15, height: 0.015)))
    framedRect(Int((1 - top) * 400)...Int((1 - top + 0.012) * 400), Int(x * 300)...Int((x + 0.15) * 300))
    framedRect(Int((1 - top + 0.03) * 400)...Int((1 - top + 0.08) * 400), Int(x * 300)...Int((x + 0.04) * 300))
}
let framedRegions = PDFFigures.regions(lines: framedLines, ink: PDFFigures.InkGrid(columns: 300, rows: 400, dark: framedCells))
expectEqual(framedRegions.count, 1, "рисунок в рамке — одна картинка")
if let region = framedRegions.first {
    expect(region.box.minX < 0.1 && region.box.maxX > 0.9 && region.box.minY < 0.27 && region.box.maxY > 0.72, "картинка — во всю рамку")
}
// Колонка мелкого текста (предметный указатель): первые буквы строк одна под другой — не линия рамки
var columnCells = [UInt8](repeating: 0, count: 300 * 400)
var columnLines: [PDFFigures.Line] = []
for index in 0..<40 {
    let row = 40 + index * 3
    for r in row...(row + 1) { for column in 30...(80 + (index * 7) % 40) { columnCells[r * 300 + column] = 200 } }
    columnLines.append(PDFFigures.Line(text: "Акции \(index), 15", box: CGRect(x: 0.1, y: 1 - Double(row + 2) / 400, width: 0.2, height: 0.005)))
}
for index in 0..<8 { for column in 30...250 { columnCells[(40 + index * 15) * 300 + column] = 200 } }
expect(PDFFigures.frames(PDFFigures.InkGrid(columns: 300, rows: 400, dark: columnCells)).isEmpty, "край колонки текста — не рамка")

// Закладки скана «002.bmp» на каждой странице — не оглавление; настоящие — остаются
let junkOutline = (2...31).map { PDFBook.OutlineItem(title: "0\($0).bmp", page: $0 - 2) }
expect(PDFBook.usefulOutline(junkOutline, pageCount: 30).isEmpty, "закладки «002.bmp» — не оглавление")
let scanPages = (1...30).map { PDFBook.OutlineItem(title: "Scan \($0)", page: $0 - 1) }
expect(PDFBook.usefulOutline(scanPages, pageCount: 30).isEmpty, "«Scan 1», «Scan 2»… на каждой странице — не оглавление")
let realOutline = [PDFBook.OutlineItem(title: "001.bmp", page: 0, children: [PDFBook.OutlineItem(title: "Глава 1. Начало", page: 2)])]
expectEqual(PDFBook.usefulOutline(realOutline, pageCount: 30).map(\.title), ["Глава 1. Начало"], "под «001.bmp» — настоящая глава")

// Заголовки глав со скана
expectEqual(PDFBook.fixedHeading("ТЛАВА З"), "ГЛАВА 3", "«ТЛАВА З» → «ГЛАВА 3»")
expectEqual(PDFBook.fixedHeading("ІАВА 1"), "ГЛАВА 1", "«ІАВА 1» (так читает iPhone) → «ГЛАВА 1»")
expectEqual(PDFBook.fixedHeading("Глава в которой"), "Глава в которой", "обычная строка не меняется")
expectEqual(PDFBook.withJoinedTitles(["ГЛАВА 1", "Почему", "стоит ценить", "СТОИМОСТЬ?", "Эта книга повествует о том, как оценивать стоимость компаний."]),
            ["ГЛАВА 1", "", "Почему стоит ценить СТОИМОСТЬ?", "", "Эта книга повествует о том, как оценивать стоимость компаний."],
            "крупное название по строке на слово — одной строкой")
let titled = PDFBook.withTitleFromFirstParagraph(BookChapter(title: "ГЛАВА 1", paragraphs: ["Почему стоит ценить СТОИМОСТЬ?", "Текст главы."]))
expectEqual(titled.title, "Глава 1. Почему стоит ценить стоимость?", "«ГЛАВА 1» + название первым абзацем → одно название")
expectEqual(titled.paragraphs, ["Текст главы."], "название ушло из текста")
expectEqual(PDFBook.sentenceCase("ОЦЕНКА КОМПАНИЙ В США"), "Оценка компаний в США", "заглавные — строчными, кроме коротких сокращений")
expectEqual(PDFBook.sentenceCase("ЧАСТЬ II. ОЦЕНКА"), "Часть II. оценка", "римский номер остаётся заглавными")
// Оглавление: строки «Глава …» в нём не начинают глав
let contentsLines = ["Содержание", "Глава 1. Начало 11", "Глава 2. Середина 25", "Глава 3. Конец 60"]
expect(PDFBook.isContentsPage(contentsLines), "три строки «Глава …» — страница оглавления")
expect(PDFBook.withoutContentsHeadings(contentsLines).dropFirst().allSatisfy { !BookParser.isHeading($0) },
       "строки оглавления не похожи на начало главы")
expect(!PDFBook.isContentsPage(["Глава 1", "Текст главы, обычная строка."]), "начало главы — не оглавление")
// Оглавление скана: номер страницы Vision читает отдельной строкой у правого края — страница узнаётся по виду,
// пункт с переносом — одной строкой, без точек, номеров и шапки «viii Содержание»
func scanLine(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat = 0.05, height: CGFloat = 0.015) -> PDFFigures.Line {
    PDFFigures.Line(text: text, box: CGRect(x: x, y: y, width: width, height: height))
}
let contentsScan: [PDFFigures.Line] = [
    scanLine("viii Содержание", x: 0.8, y: 0.97),
    scanLine("Глава 9. Анализ результатов", x: 0.002, y: 0.93), scanLine("180", x: 0.95, y: 0.93),
    scanLine("ДРУГИЕ ПОДХОДЫ ..", x: 0.04, y: 0.90), scanLine(".176", x: 0.95, y: 0.90),
    scanLine("Использование реальных, вместо номинальных,", x: 0.084, y: 0.87),
    scanLine("денежных потоков и ставок", x: 0.116, y: 0.85), scanLine(". 177", x: 0.95, y: 0.85),
    scanLine("Покрытие процента ...", x: 0.08, y: 0.82), scanLine("... 199", x: 0.94, y: 0.82),
    scanLine("Норма инвестирования", x: 0.08, y: 0.79), scanLine("201", x: 0.95, y: 0.79),
    scanLine("Коэффициент выплат", x: 0.08, y: 0.76), scanLine("—", x: 0.97, y: 0.76),
    scanLine("Медицинское обеспечение", x: 0.08, y: 0.73),
    scanLine("Капитализация расходов", x: 0.08, y: 0.70), scanLine("203", x: 0.95, y: 0.70),
    scanLine("РЕЗЮМЕ.", x: 0.04, y: 0.67), scanLine("205", x: 0.95, y: 0.67),
    scanLine("Глава 10. Затраты на капитал", x: 0.002, y: 0.62), scanLine("228", x: 0.95, y: 0.62),
]
expect(PDFBook.isContentsLayout(contentsScan), "номера у правого края и ряды точек — страница оглавления")
expectEqual(PDFBook.contentsText(contentsScan).components(separatedBy: "\n\n"),
            ["Глава 9. Анализ результатов", "ДРУГИЕ ПОДХОДЫ", "Использование реальных, вместо номинальных, денежных потоков и ставок",
             "Покрытие процента", "Норма инвестирования", "Коэффициент выплат", "Медицинское обеспечение", "Капитализация расходов",
             "РЕЗЮМЕ", "Глава 10. Затраты на капитал"].map { PDFBook.contentsMark + $0 },
            "оглавление скана — пунктами, перенос склеен, без точек, номеров и шапки")
let titledContents = [scanLine("Содержание", x: 0.35, y: 0.96, width: 0.3, height: 0.034)] + contentsScan.dropFirst()
expectEqual(PDFBook.contentsText(titledContents).components(separatedBy: "\n\n").first ?? "", PDFBook.contentsMark + "Содержание",
            "крупное «Содержание» посередине — заголовок, остаётся")
let tableScan = (0..<10).flatMap { row -> [PDFFigures.Line] in
    let y = 0.9 - CGFloat(row) * 0.03
    return [scanLine("Компания \(row)", x: 0.05, y: y), scanLine("\(row * 7)", x: 0.5, y: y), scanLine("\(row * 3)", x: 0.95, y: y)]
}
expect(!PDFBook.isContentsLayout(tableScan), "таблица с числами в нескольких столбцах — не оглавление")
expect(!PDFBook.isContentsLayout([scanLine("Обычный текст страницы.", x: 0.05, y: 0.9), scanLine("17", x: 0.95, y: 0.97)]),
       "страница текста с номером — не оглавление")
// Строки «Глава 1», «Глава 2» из оглавления не перекраивают книгу (общая чистка глав видит их только без знака)
let contentsPage = (["Глава 1. Начало"] + (1...5).map { "Раздел \($0)" } + ["Глава 2. Конец"] + (6...10).map { "Раздел \($0)" })
    .map { PDFBook.contentsMark + $0 }.joined(separator: "\n\n")
let chapterText = "Это обычный текст главы, в нём много слов и длинные строки, как на странице книги.\nИ вторая строка того же абзаца тоже длинная, до конца."
let contentsBook = (try? PDFBook.bookChapters(pageTexts: [contentsPage, "ГЛАВА 1\nНачало\n" + chapterText, chapterText, "ГЛАВА 2\nКонец\n" + chapterText],
                                              outline: [], pageCount: 4, title: "Книга", author: "")) ?? []
expectEqual(contentsBook.map(\.title).suffix(2), ["Глава 1. Начало", "Глава 2. Конец"], "главы — по настоящим заголовкам, не по оглавлению")
expect(contentsBook.first?.paragraphs.contains("Раздел 5") == true, "оглавление осталось в начале книги")
expect(!contentsBook.flatMap(\.paragraphs).contains { $0.contains(PDFBook.contentsMark) }, "знак оглавления снят")
// Скан «как фото»: PDF из одних картинок — скан, с текстом — нет; страницы — номерами, сам PDF — копией к книге
func makePDF(_ name: String, pages: Int, text: String?) -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(name)-\(UUID().uuidString).pdf")
    var box = CGRect(x: 0, y: 0, width: 200, height: 300)
    let context = CGContext(url as CFURL, mediaBox: &box, nil)!
    for _ in 0..<pages {
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(gray: 0.3, alpha: 1))
        context.fill(CGRect(x: 20, y: 20, width: 160, height: 260))
        if let text {
            let font = CTFontCreateWithName("Helvetica" as CFString, 14, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
            context.textPosition = CGPoint(x: 30, y: 150)
            CTLineDraw(line, context)
        }
        context.endPDFPage()
    }
    context.closePDF()
    return url
}
let scanFile = makePDF("Скан", pages: 3, text: nil)
let textFile = makePDF("Текст", pages: 2, text: "Обычный текст страницы")
expect(PDFBook.isScan(scanFile), "PDF из одних картинок — скан")
expect(!PDFBook.isScan(textFile), "PDF с текстом — не скан")
if let pagesBook = try? PDFBook.parsePages(scanFile) {
    expectEqual(pagesBook.chapters.flatMap(\.paragraphs), ["1", "2", "3"], "скан «как фото» — страницы номерами")
    expectEqual(pagesBook.format, ComicStore.scanFormat, "формат «как фото» — книга листается как комикс")
    expect(pagesBook.comicArchive.map { FileManager.default.fileExists(atPath: $0.path) } == true, "копия PDF для книги")
    expectEqual(pagesBook.comicArchive?.pathExtension, "pdf", "копия — PDF (ComicStore кладёт её отдельно от комиксов)")
    if let copy = pagesBook.comicArchive {
        let image = ScanPDF(url: copy)?.image(page: 2, maxPixel: 600)
        expectEqual(image.map { [$0.width, $0.height] }, [400, 600], "страница картинкой — по большей стороне")
        expect(ScanPDF(url: copy)?.image(page: 4, maxPixel: 600) == nil, "страницы за концом нет")
        try? FileManager.default.removeItem(at: copy)
    }
} else {
    expect(false, "скан «как фото» разобрался")
}
try? FileManager.default.removeItem(at: scanFile)
try? FileManager.default.removeItem(at: textFile)
// «Приложение» вверху страницы — новая глава с названием из строк ниже; «Предметный / указатель» — тоже
let appendixPage = PDFBook.withJoinedTitles(["ПРИЛОЖЕНИЕ", "Еще о модели", "приведенной стоимости", "В главе 8 мы описали модель скорректированной приведенной стоимости."])
let appendixBook = PDFBook.withMarkedHeadings([BookChapter(title: "Глава 22", paragraphs: ["Текст главы."] + PDFBook.paragraphs(from: [appendixPage.joined(separator: "\n")]))])
expectEqual(appendixBook.map(\.title), ["Глава 22", "ПРИЛОЖЕНИЕ"], "«ПРИЛОЖЕНИЕ» вверху страницы — новая глава")
expectEqual(appendixBook.last.map { PDFBook.withTitleFromFirstParagraph($0).title } ?? "", "Приложение. Еще о модели приведенной стоимости",
            "название приложения — из строк под ним")
let indexPage = PDFBook.withJoinedTitles(["Предметный", "указатель", "Акции 15", "Активы 23"])
expectEqual(indexPage.first ?? "", PDFBook.headingMark + "Предметный указатель", "«Предметный / указатель» — одна строка, начало главы")
expectEqual(Array(indexPage.dropFirst()), ["Акции 15", "Активы 23"], "строки указателя не склеиваются в название")
// «Глава 21» дважды, первая не по порядку — строка оглавления, уходит в прошлую главу; главы заново в каждой части — не трогает
let repeated = PDFBook.withoutRepeatedChapters(["Вступление", "Глава 21. Банки", "Глава 1", "Глава 2", "Глава 21. Банки"].map {
    BookChapter(title: $0, paragraphs: ["Текст."])
})
expectEqual(repeated.map(\.title), ["Вступление", "Глава 1", "Глава 2", "Глава 21. Банки"], "лишняя «Глава 21» из оглавления — не глава")
expectEqual(repeated.first?.paragraphs ?? [], ["Текст.", "Глава 21. Банки", "Текст."], "её текст остался в прошлой главе")
let restarted = ["Глава 1", "Глава 2", "Глава 1", "Глава 2"].map { BookChapter(title: $0, paragraphs: ["Текст."]) }
expectEqual(PDFBook.withoutRepeatedChapters(restarted).count, 4, "главы заново в каждой части остаются")
// «ЧАСТЬ 1: …» посреди главы (разделы примера) — в ту же главу; «ЧАСТЬ ВТОРАЯ» перед главой — часть книги
func sectionBook(_ items: [(String, Int)]) -> [BookChapter] {
    items.map { title, count in
        BookChapter(title: title, paragraphs: (0..<count).map { "\(title): абзац \($0). " + String(repeating: "Обычный текст главы, длинный абзац. ", count: 4) })
    }
}
let sections = PDFBook.withSectionsInChapters(sectionBook([("Вступление", 3), ("ЧАСТЬ ПЕРВАЯ", 3), ("ГЛАВА 2", 2),
    ("ЧАСТЬ 1: ОБЩАЯ ХАРАКТЕРИСТИКА", 5), ("ЧАСТЬ 2: РАЛЬФ — РЕОРГАНИЗАТОР", 30), ("ГЛАВА 3", 2), ("ЧАСТЬ ВТОРАЯ", 3), ("ГЛАВА 4", 2)]))
expectEqual(sections.map(\.title), ["Вступление", "ЧАСТЬ ПЕРВАЯ", "ГЛАВА 2", "ГЛАВА 3", "ЧАСТЬ ВТОРАЯ", "ГЛАВА 4"],
            "разделы «Часть 1/2» внутри главы — не главы, части книги перед главами остаются")
expectEqual(sections[2].paragraphs.count, 2 + 1 + 5 + 1 + 30, "текст разделов — в главе, их названия — абзацами")
expect(sections[2].paragraphs.contains("ЧАСТЬ 1: ОБЩАЯ ХАРАКТЕРИСТИКА"), "название раздела осталось в тексте")
let partsOnly = sectionBook([("Часть первая", 40), ("Часть вторая", 40)])
expectEqual(PDFBook.withSectionsInChapters(partsOnly).count, 2, "книга из одних частей — без изменений")
let partsWithChapters = sectionBook([("Часть 1", 2), ("Глава 1", 40), ("Глава 2", 40), ("Часть 2", 2), ("Глава 3", 40)])
expectEqual(PDFBook.withSectionsInChapters(partsWithChapters).count, 5, "части перед главами остаются")
let partContents = [BookChapter(title: "Глава 13", paragraphs: ["Текст."]),
                    BookChapter(title: "Часть третья", paragraphs: ["Оглавление третьей части"] + (14...40).flatMap { ["ГЛАВА \($0)", "Название главы \($0) 337"] }),
                    BookChapter(title: "Глава 14", paragraphs: ["Текст."])]
expectEqual(PDFBook.withSectionsInChapters(partContents).count, 3, "часть с длинным оглавлением (короткие строки) — часть книги")
// Сноска внизу страницы скана (за большим промежутком, мельче шрифт — больше букв на ту же ширину) — отдельным абзацем
// после абзаца, который она прервала, а не посреди него
func pageLine(_ text: String, y: CGFloat, width: CGFloat = 0.95, height: CGFloat = 0.018) -> PDFFigures.Line {
    PDFFigures.Line(text: text, box: CGRect(x: 0.03, y: y - height / 2, width: width, height: height))
}
func filledLine(_ start: String, _ length: Int, end: String = "") -> String {
    var text = start
    while text.count + end.count < length { text += " слово" }
    return String(text.prefix(length - end.count)) + end
}
let bodyLines = (0..<30).map { pageLine(filledLine("Строка \($0) абзаца", 66), y: 0.9 - CGFloat($0) * 0.021) }
let notePage = bodyLines + [
    pageLine(filledLine("Последняя строка", 66, end: " абзац продол-"), y: 0.27),
    pageLine(filledLine("Особая благодарность соавтору этой главы", 84), y: 0.2, width: 0.97, height: 0.014),
    pageLine(filledLine("за помощь", 60, end: "."), y: 0.182, width: 0.69, height: 0.014),
    pageLine("105", y: 0.02, width: 0.05)
]
let notePageText = PDFFigures.pageText(lines: notePage, regions: [], ids: [])
expect(notePageText.components(separatedBy: "\n").last?.hasPrefix(PDFFigures.footnoteMark + "Особая благодарность") == true,
       "мелкий блок внизу страницы — сноска, одной строкой в конце страницы")
let noteParagraphs = PDFBook.paragraphs(from: [notePageText, "жается на следующей странице и кончается здесь."])
expectEqual(noteParagraphs.count, 2, "абзац и сноска")
expect(noteParagraphs.first?.hasSuffix("абзац продолжается на следующей странице и кончается здесь.") == true, "сноска не рвёт абзац")
expect(noteParagraphs.last?.hasPrefix("Особая благодарность") == true && noteParagraphs.last?.hasSuffix(".") == true,
       "сноска — после абзаца, обе её строки")
// Сноска с номером: хватит и промежутка поменьше; тем же шрифтом, если текст над ней оборвался на полуслове
let numberedNote = PDFFigures.pageText(lines: bodyLines + [
    pageLine(filledLine("Последняя строка кончает предложение", 66, end: "."), y: 0.27),
    pageLine(filledLine("1 Подробное описание моделей см. в главе 8", 84), y: 0.23, width: 0.97, height: 0.014)
], regions: [], ids: [])
expect(numberedNote.hasSuffix(PDFFigures.footnoteMark + filledLine("1 Подробное описание моделей см. в главе 8", 84)), "сноска «1 …»")
let sameFontNote = PDFFigures.pageText(lines: bodyLines + [
    pageLine(filledLine("Последняя строка", 66, end: " абзац продол-"), y: 0.27),
    pageLine(filledLine("Мы выражаем благодарность соавтору", 66), y: 0.2)
], regions: [], ids: [])
expect(sameFontNote.contains(PDFFigures.footnoteMark + "Мы выражаем"), "блок тем же шрифтом после оборванной строки — сноска")
// Большой промежуток после конца предложения — граница абзаца (заголовок внизу страницы не клеится к прошлому абзацу);
// заголовок с текстом под ним — не сноска; со строчной буквы — фраза продолжается
let sectionPage = PDFFigures.pageText(lines: bodyLines + [
    pageLine(filledLine("Последняя строка раздела", 66, end: "."), y: 0.27),
    pageLine("Новый раздел", y: 0.2, width: 0.3),
    pageLine(filledLine("Текст нового раздела", 66), y: 0.179),
    pageLine(filledLine("и его вторая строка", 66, end: "."), y: 0.158)
], regions: [], ids: [])
expect(!sectionPage.contains(PDFFigures.footnoteMark), "заголовок с текстом внизу страницы — не сноска")
let sectionParagraphs = PDFBook.paragraphs(from: [sectionPage])
expectEqual(sectionParagraphs.count, 3, "абзац, заголовок, абзац")
expectEqual(sectionParagraphs.count > 1 ? sectionParagraphs[1] : "", "Новый раздел", "заголовок после промежутка — отдельно")
let lowercasePage = PDFFigures.pageText(lines: bodyLines.prefix(10) + [
    pageLine(filledLine("Строка кончается, как на рис", 66, end: "."), y: 0.69),
    pageLine(filledLine("и фраза продолжается", 66), y: 0.6)
], regions: [], ids: [])
expect(!lowercasePage.contains("\n\n"), "со строчной буквы после промежутка — без границы абзаца")
let bigTypePage = PDFFigures.pageText(lines: [pageLine("Создание стоимости.", y: 0.85, width: 0.6, height: 0.05)] + (0..<10).map {
    pageLine(filledLine("Строка \($0) текста", 66), y: 0.7 - CGFloat($0) * 0.021)
}, regions: [], ids: [])
expect(!bigTypePage.contains("\n\n"), "крупный шрифт названия — промежуток после него не граница абзаца")
// Пункт «• …» — новый абзац; «• 57» — номер страницы; «•» после переноса — мусор распознавания
let bulletParagraphs = PDFBook.paragraphs(from: [[
    filledLine("Для этого компании нужно ответить на вопросы", 66, end: ":"),
    "• Как нам выработать набор нормативов, которые содействовали бы",
    "достижению нашей цели?",
    "• Как нам согласовать наши управленческие процессы с задачей",
    "• 57",
    "создания стои-",
    "•мости?"
].joined(separator: "\n")])
expectEqual(bulletParagraphs.count, 3, "вступление и два пункта")
expectEqual(bulletParagraphs.last ?? "", "• Как нам согласовать наши управленческие процессы с задачей создания стоимости?",
            "пункт с переносом — целиком, без номера страницы и лишнего значка")
// Буквица: крупное пятно краски у левого края на две строки, верх — вровень с первой строкой; рядом — две строки текста.
// Её уменьшенная копия встаёт вплотную перед первой буквой строки, высотой с заглавную
func capPage(capRows: Range<Int>, besideLines: Int) -> (PDFDropCap.Gray, [PDFFigures.Line]) {
    var pixels = [UInt8](repeating: 255, count: 1000 * 1000)
    func paint(_ rows: Range<Int>, _ columns: Range<Int>) {
        for row in rows { for column in columns { pixels[row * 1000 + column] = 0 } }
    }
    paint(capRows, 100..<140)
    var lines: [PDFFigures.Line] = []
    for index in 0..<8 {
        let mid = 0.9 - CGFloat(index) * 0.03, beside = index < besideLines
        let left = beside ? 0.16 : 0.1
        lines.append(PDFFigures.Line(text: "Строка \(index)", box: CGRect(x: left, y: mid - 0.01, width: 0.9 - left, height: 0.02)))
        // строчные буквы: от верха «о» до строки, как у набора
        let baseline = Int((1 - mid + 0.006) * 1000)
        for letter in 0..<20 { paint((baseline - 12)..<baseline, (Int(left * 1000) + letter * 16)..<(Int(left * 1000) + letter * 16 + 10)) }
    }
    return (PDFDropCap.Gray(width: 1000, height: 1000, pixels: pixels), lines)
}
let (capGray, capLines) = capPage(capRows: 92..<140, besideLines: 2)
let foundCap = PDFDropCap.find(capGray, lines: capLines)
expect(foundCap.map { abs($0.box.minX - 0.1) < 0.002 && abs($0.box.width - 0.04) < 0.002 } == true, "буквица на две строки — найдена")
if let foundCap, let rect = PDFDropCap.place(foundCap, in: capGray) {
    // буквица 48 точек на две строки с шагом 30: заглавная — 48 − 30 = 18 точек, верх — вровень с буквицей
    expect(rect.maxX < 160 && rect.maxX > 155 && abs(rect.height - 18) < 1 && rect.minY == 92,
           "уменьшенная буквица — вплотную перед строкой, высотой с заглавную")
} else {
    expect(false, "место для уменьшенной буквицы")
}
// После распознавания заново: «Э та» — одно слово, «В главе» — два
func recognizedAgain(_ first: String) -> String {
    guard let image = capGray.image() else { return "" }
    let again = PDFDropCap.fixed(image: image, lines: capLines) { _ in
        [PDFFigures.Line(text: first, box: CGRect(x: 0.14, y: 0.89, width: 0.76, height: 0.02))] + Array(capLines.dropFirst())
    }
    return again?.first?.text ?? ""
}
expectEqual(recognizedAgain("Э та книга повествует"), "Эта книга повествует", "буквица — к остатку слова")
expectEqual(recognizedAgain("В главе 1 мы говорили"), "В главе 1 мы говорили", "буквица-предлог остаётся словом")
expectEqual(recognizedAgain("Вглаве 1 мы говорили"), PDFDropCap.mark + "Вглаве 1 мы говорили", "слитное «Вглаве» — решит словарь книги")
// Буквица-цифра: Vision читает её сам («1 октября»), страница не распознаётся заново
let digitLines = [PDFFigures.Line(text: "1 октября 1974 г. газета", box: CGRect(x: 0.1, y: 0.89, width: 0.8, height: 0.02))] + Array(capLines.dropFirst())
expect(capGray.image().flatMap { image in PDFDropCap.fixed(image: image, lines: digitLines) { _ in [] } } == nil, "буквица-цифра — без второго распознавания")
let spacedCaps = PDFDropCap.withSpacedDropCaps([PDFDropCap.mark + "Вглаве 1 мы говорили\nо стоимости.", "В этой главе и в главе 2.",
                                                PDFDropCap.mark + "Вопрос стоит так.", "опрос показал, что вопрос важен."])
expectEqual(spacedCaps, ["В главе 1 мы говорили\nо стоимости.", "В этой главе и в главе 2.", "Вопрос стоит так.", "опрос показал, что вопрос важен."],
            "«Вглаве» → «В главе», «Вопрос» остаётся (слово есть в книге)")
// Заголовок крупным шрифтом у левого края: рядом с большой буквой — одна (высокая) строка, текст — ниже
let titleLines = [PDFFigures.Line(text: "Создание стоимости", box: CGRect(x: 0.1, y: 0.86, width: 0.6, height: 0.052))]
    + (0..<8).map { PDFFigures.Line(text: "Строка \($0)", box: CGRect(x: 0.1, y: 0.79 - CGFloat($0) * 0.03, width: 0.8, height: 0.02)) }
var titlePixels = [UInt8](repeating: 255, count: 1000 * 1000)
for row in 92..<140 { for column in 100..<140 { titlePixels[row * 1000 + column] = 0 } }
for letter in 0..<12 { for row in 92..<140 { for column in (160 + letter * 50)..<(190 + letter * 50) { titlePixels[row * 1000 + column] = 0 } } }
for line in 0..<8 {
    let baseline = Int((1 - (0.79 - CGFloat(line) * 0.03 + 0.01) + 0.006) * 1000)
    for letter in 0..<40 { for row in (baseline - 12)..<baseline { for column in (100 + letter * 20)..<(110 + letter * 20) { titlePixels[row * 1000 + column] = 0 } } }
}
expect(PDFDropCap.find(PDFDropCap.Gray(width: 1000, height: 1000, pixels: titlePixels), lines: titleLines) == nil,
       "крупная буква заголовка с одной строкой рядом — не буквица")
expect(PDFDropCap.find(capPage(capRows: 92..<500, besideLines: 2).0, lines: capLines) == nil, "высокое пятно у края (рамка, линейка) — не буквица")
expect(PDFDropCap.find(capPage(capRows: 92..<110, besideLines: 2).0, lines: capLines) == nil, "пятно в одну строку — обычная буква")
// Язык книги для распознавания — по буквам
expect(PDFBook.alphabets("Большинство компаний, McKinsey").cyrillic == 19 && PDFBook.alphabets("Большинство компаний, McKinsey").latin == 8,
       "буквы кириллицы и латиницы считаются отдельно")
// Название под «ГЛАВА 6» через пустую строку (большой промежуток) — всё равно одной строкой
expectEqual(PDFBook.withJoinedTitles(["ГЛАВА 6", "", "Создание", "стоимости", "", "Большинство компаний ставит перед собой задачу."])
    .filter { !$0.isEmpty }, ["ГЛАВА 6", "Создание стоимости", "Большинство компаний ставит перед собой задачу."],
            "название главы через пустую строку")

// FB2 одним разделом: главы — подзаголовки «Глава …», под ними подзаголовок заглавными; имена из книги — с большой
let oneSection = """
<?xml version="1.0" encoding="utf-8"?>
<FictionBook><description><title-info><book-title>Том</book-title></title-info></description><body><section>
<p>Новый перевод.</p>
<subtitle>Глава первая</subtitle><subtitle>ТОМ ИГРАЕТ</subtitle><p>Тетя Полли позвала Тома. Бекки смеялась.</p>
<subtitle>Глава вторая</subtitle><subtitle>ТОМ ЗНАКОМИТСЯ С БЕККИ</subtitle><p>Наступила суббота. Бекки пришла, и Том тоже.</p>
</section></body></FictionBook>
"""
do {
    let book = try BookParser.parseFB2(Data(oneSection.utf8), fallbackTitle: "Том")
    expectEqual(book.chapters.map(\.title), ["Вступление", "Глава первая. Том играет", "Глава вторая. Том знакомится с Бекки"],
                "FB2 одним разделом делится по «Глава …», имя «Бекки» с большой")
    expectEqual(book.chapters.last?.paragraphs ?? [], ["Наступила суббота. Бекки пришла, и Том тоже."], "подзаголовок не остаётся абзацем")
    expectEqual(book.format, "FB2", "формат FB2")
} catch { failures.append("FB2 одним разделом упал: \(error)") }
// Нумерация: составные номера «двадцать первая», вступление без номера, название без «Глава …»
expectEqual(ParallelText.chapterNumber("Глава двадцать первая. Красноречие"), 21, "«двадцать первая» — 21")
expectEqual(ParallelText.chapterNumber("Глава тридцать пятая"), 35, "«тридцать пятая» — 35")
expectEqual(ParallelText.chapterNumber("Глава двадцатая"), 20, "«двадцатая» — 20")
let tomTitles = ["Вступление", "Глава первая. Том играет", "Глава двадцать первая. Красноречие — и позолоченный купол учителя"]
let tomNumbers = ChapterNumbering(titles: tomTitles)
expectEqual(tomTitles.indices.map { tomNumbers.listTitle(for: $0, title: tomTitles[$0]) },
            ["Вступление", "1. Том играет", "2. Красноречие — и позолоченный купол учителя"], "оглавление: вступление без номера, главы одним видом")
expectEqual(BookParser.subtitle("“ВЫХОДИТЕ! НАШЛИСЬ!”"), "“Выходите! Нашлись!”", "заглавная после кавычки и в каждом предложении")

// Подзаголовок главы большими буквами — часть названия
expectEqual(BookParser.subtitle("ВЕЛИКОЛЕПНЫЙ МАЛЯР"), "Великолепный маляр", "подзаголовок заглавными → название")
expect(BookParser.subtitle("IV") == nil, "римский номер — не подзаголовок")
expect(BookParser.subtitle("Обычный абзац текста.") == nil, "обычный абзац — не подзаголовок")
do {
    let book = try BookParser.parseText(Data("Глава первая\n\nТекст первой главы.\n\nГлава вторая\n\nВЕЛИКОЛЕПНЫЙ МАЛЯР\n\nНаступила суббота.".utf8), title: "Том")
    expectEqual(book.chapters.map(\.title), ["Глава первая", "Глава вторая. Великолепный маляр"], "«Глава вторая» + подзаголовок в названии")
    expectEqual(book.chapters.last?.paragraphs ?? [], ["Наступила суббота."], "подзаголовок не остаётся абзацем")
} catch { failures.append("parseText с подзаголовком упал: \(error)") }

// MARK: - Текст и FB2: разбор книги

let headed = """
Chapter I

First paragraph of the first chapter.

Second paragraph of the first chapter.

Chapter II

Only paragraph of the second chapter.
"""
do {
    let book = try BookParser.parseText(Data(headed.utf8), title: "Test")
    expectEqual(book.chapters.count, 2, "txt с «Chapter»: две главы")
    expectEqual(book.chapters.first?.paragraphs.count ?? 0, 2, "в первой главе два абзаца")
    expectEqual(book.chapters.first?.title ?? "", "Chapter I", "название главы взято из строки Chapter")
} catch { failures.append("parseText с главами упал: \(error)") }

let flat = (1...320).map { "Paragraph number \($0) is here." }.joined(separator: "\n\n")
do {
    let book = try BookParser.parseText(Data(flat.utf8), title: "Flat")
    expectEqual(book.chapters.count, 3, "txt без глав: 320 абзацев → 3 части по 150")
    expect(book.chapters.first?.title.hasPrefix("Часть") == true, "части названы «Часть N»")
} catch { failures.append("parseText без глав упал: \(error)") }

let fb2 = """
<?xml version="1.0" encoding="utf-8"?>
<FictionBook><description><title-info>
<author><first-name>Lewis</first-name><last-name>Carroll</last-name></author>
<book-title>Alice</book-title></title-info></description>
<body>
<section><title><p>Down the Rabbit-Hole</p></title><p>Alice was beginning to get very tired.</p><p>She peeped into the book.</p></section>
<section><title><p>The Pool of Tears</p></title><p>Curiouser and curiouser!</p></section>
</body></FictionBook>
"""
do {
    let book = try BookParser.parseFB2(Data(fb2.utf8), fallbackTitle: "Файл")
    expectEqual(book.title, "Alice", "fb2: название книги")
    expect(book.author.contains("Carroll"), "fb2: автор")
    expectEqual(book.chapters.count, 2, "fb2: две главы")
    expectEqual(book.chapters.first?.title ?? "", "Down the Rabbit-Hole", "fb2: название главы")
    expectEqual(book.chapters.first?.paragraphs.count ?? 0, 2, "fb2: два абзаца в первой главе")
} catch { failures.append("parseFB2 упал: \(error)") }

// MARK: - Книга в архиве ZIP

/// Простой ZIP без сжатия (method 0); flags — флаги файла (1 — зашифрован). Контрольные суммы ZipArchive не проверяет
func makeZip(_ files: [(name: String, data: Data)], flags: UInt16 = 0, method: UInt16 = 0) -> Data {
    func le16(_ value: Int) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF)] }
    func le32(_ value: Int) -> [UInt8] { le16(value & 0xFFFF) + le16(value >> 16 & 0xFFFF) }
    var local: [UInt8] = [], central: [UInt8] = []
    for file in files {
        let name = [UInt8](file.name.utf8), size = file.data.count, offset = local.count
        local += le32(0x0403_4b50) + le16(20) + le16(Int(flags)) + le16(Int(method)) + le32(0) + le32(0)
            + le32(size) + le32(size) + le16(name.count) + le16(0) + name + [UInt8](file.data)
        central += le32(0x0201_4b50) + le16(20) + le16(20) + le16(Int(flags)) + le16(Int(method)) + le32(0) + le32(0)
            + le32(size) + le32(size) + le16(name.count) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0) + le32(offset) + name
    }
    let end = le32(0x0605_4b50) + le16(0) + le16(0) + le16(files.count) + le16(files.count)
        + le32(central.count) + le32(local.count) + le16(0)
    return Data(local + central + end)
}

func archiveError(_ zip: Data) -> BookParser.ParseError? {
    do { _ = try BookParser.parse(zip, fileExtension: "zip", fileName: "Архив"); return nil } catch { return error as? BookParser.ParseError }
}

do {
    let book = try BookParser.parse(makeZip([("Alice.fb2", Data(fb2.utf8))]), fileExtension: "zip", fileName: "Alice.fb2")
    expectEqual(book.chapters.count, 2, "zip: FB2 из архива открывается")
    let text = Data("Chapter 1\n\nIt was a bright cold day.\n\nChapter 2\n\nThe clocks were striking.".utf8)
    let txt = try BookParser.parse(makeZip([("__MACOSX/._story.txt", Data("мусор".utf8)), ("story.txt", text)]), fileExtension: "zip", fileName: "story.txt")
    expectEqual(txt.title, "story", "zip: TXT из архива, название — имя архива без .txt")
    expect(txt.chapters.first?.paragraphs.first?.contains("bright") == true, "zip: служебные файлы macOS пропущены")
    let both = try BookArchive.book(in: makeZip([("a.txt", text), ("b.fb2", Data(fb2.utf8))]))
    expectEqual(both.fileExtension, "fb2", "zip: из нескольких книг сначала FB2")
    expectEqual(try BookArchive.book(in: makeZip([("scan.pdf", Data("%PDF".utf8))])).fileExtension, "pdf", "zip: PDF найден (откроет PDFBook)")
} catch { failures.append("книга в zip упала: \(error)") }

if case .noBookInArchive(let kinds)? = archiveError(makeZip([("a.jpg", Data([1])), ("b.JPG", Data([2])), ("c.docx", Data([3]))])) {
    expectEqual(kinds, [".jpg", ".docx"], "zip без книги: перечислены типы файлов внутри без повторов")
} else { failures.append("zip без книги: нет ошибки noBookInArchive") }
if case .noBookInArchive(let kinds)? = archiveError(makeZip([("folder/", Data())])) {
    expect(kinds.isEmpty, "пустой zip: список типов пуст")
} else { failures.append("пустой zip: нет ошибки noBookInArchive") }
if case .brokenArchive? = archiveError(Data("это не архив".utf8)) { passed += 1 } else { failures.append("не-архив: нет ошибки brokenArchive") }
if case .lockedArchive? = archiveError(makeZip([("a.fb2", Data(fb2.utf8))], flags: 1)) { passed += 1 } else { failures.append("zip с паролем: нет ошибки lockedArchive") }
if case .lockedArchive? = archiveError(makeZip([("a.fb2", Data(fb2.utf8))], method: 9)) { passed += 1 } else { failures.append("zip с Deflate64: нет ошибки lockedArchive") }

// MARK: - HTML и Markdown одним файлом

let htmlBook = """
<html><head><meta charset="utf-8"><title>The Project Gutenberg eBook of Alice's Adventures, by Lewis Carroll</title>
<style>p { color: red }</style></head><body>
<h1>Alice's Adventures</h1><p>Front matter text.</p>
<h2>CHAPTER I. Down the Rabbit-Hole</h2><p>Alice was beginning to get very tired &mdash; of sitting.</p><p>She peeped into the book.</p>
<h2>CHAPTER II. The Pool of Tears</h2><p>Curiouser and curiouser!</p>
<h2>CHAPTER III. A Caucus-Race</h2><p>They were indeed a queer-looking party.</p>
</body></html>
"""
do {
    let book = try BookParser.parse(Data(htmlBook.utf8), fileExtension: "html", fileName: "file")
    expectEqual(book.title, "Alice's Adventures", "html: название из <title> без «The Project Gutenberg eBook of»")
    expectEqual(book.author, "Lewis Carroll", "html: автор из <title> после «, by»")
    expectEqual(book.format, "HTML", "html: формат")
    expectEqual(book.chapters.map(\.title).suffix(3), ["CHAPTER I. Down the Rabbit-Hole", "CHAPTER II. The Pool of Tears", "CHAPTER III. A Caucus-Race"],
                "html: главы по <h2>")
    expect(book.chapters.contains { $0.paragraphs.contains("Alice was beginning to get very tired — of sitting.") }, "html: текст с сущностями")
    expect(!book.chapters.flatMap(\.paragraphs).contains { $0.contains("color") }, "html: стили не попали в текст")
    let koi = Data([0x3C, 0x6D, 0x65, 0x74, 0x61, 0x20]) + Data("charset=koi8-r><p>".utf8) + Data([0xF0, 0xD2, 0xC9, 0xD7, 0xC5, 0xD4]) + Data("</p>".utf8)
    expect(BookParser.htmlString(koi).contains("Привет"), "html: кодировка KOI8-R из <meta charset> (lib.ru)")
} catch { failures.append("parseHTML упал: \(error)") }

let markdownBook = """
---
title: "Моя книга"
author: Автор Авторов
---
# Лишний заголовок

## Глава первая

Это **жирный** и _курсив_, а вот [ссылка](https://example.com) и ![картинка](a.png).
Вторая строка того же абзаца.

- Пункт один
- Пункт `два`

## Глава вторая

> Цитата из книги.

***

Последний абзац.
"""
do {
    let book = try BookParser.parse(Data(markdownBook.utf8), fileExtension: "md", fileName: "file")
    expectEqual(book.title, "Моя книга", "md: название из шапки YAML")
    expectEqual(book.author, "Автор Авторов", "md: автор из шапки YAML")
    expectEqual(book.chapters.map(\.title).suffix(2), ["Глава первая", "Глава вторая"], "md: главы по «##»")
    let first = book.chapters.first { $0.title == "Глава первая" }?.paragraphs ?? []
    expectEqual(first.first ?? "", "Это жирный и курсив, а вот ссылка и . Вторая строка того же абзаца.", "md: разметка убрана, строки абзаца склеены")
    expectEqual(Array(first.dropFirst()), ["Пункт один", "Пункт два"], "md: пункты списка — свои абзацы")
    expectEqual(book.chapters.last?.paragraphs ?? [], ["Цитата из книги.", "Последний абзац."], "md: цитата без «>», черта не абзац")
    let plain = try BookParser.parse(Data("# Заметки\n\nПервый абзац.\n\nВторой абзац.".utf8), fileExtension: "md", fileName: "Файл")
    expectEqual(plain.chapters.count, 1, "md: без повторяющихся заголовков — одна часть")
    expectEqual(MarkdownText.inline("snake_case_name и 2*3*4"), "snake_case_name и 2*3*4", "md: подчёркивания внутри слов и звёздочки в числах не трогаем")
} catch { failures.append("parseMarkdown упал: \(error)") }

// MARK: - Kindle: MOBI

expectEqual(String(decoding: MOBIBook.palmDOC([0x61, 0x62, 0x63, 0x80, 0x18, 0xF8, 0x02, 0xC3, 0xA9]), as: UTF8.self), "abcabc xé",
            "palmDOC: ссылка назад, пробел с буквой, байты как есть")
expectEqual(String(decoding: MOBIBook.palmDOC([0x61, 0x80, 0x0A]), as: UTF8.self), "aaaaaa", "palmDOC: копия, перекрывающая саму себя")
expectEqual(MOBIBook.trailingSize(Array("hello".utf8 + [0x00, 0x00, 0x83])[...], flags: 2), 3, "mobi: хвост записи с длиной")
expectEqual(MOBIBook.trailingSize(Array("hi".utf8 + [0x00, 0x00, 0x00, 0x83])[...], flags: 3), 4, "mobi: хвост записи и хвост многобайтной буквы")

/// MOBI из HTML: PalmDOC без ссылок назад (байты 0x80+ — через «1 байт как есть»), к каждой записи — хвост в 1 байт (флаг 2)
func makeMOBI(_ html: String, title: String, author: String, encryption: UInt16 = 0) -> Data {
    func be16(_ value: Int) -> [UInt8] { [UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)] }
    func be32(_ value: Int) -> [UInt8] { be16(value >> 16 & 0xFFFF) + be16(value & 0xFFFF) }
    let text = [UInt8](html.utf8)
    let chunks = stride(from: 0, to: text.count, by: 4096).map { Array(text[$0..<min($0 + 4096, text.count)]) }
    let textRecords: [[UInt8]] = chunks.map { chunk in chunk.flatMap { byte -> [UInt8] in byte >= 0x80 || (0x01...0x08).contains(byte) ? [0x01, byte] : [byte] } + [0x81] }
    let exthRecords = [(100, author), (503, title)].map { be32($0.0) + be32(8 + $0.1.utf8.count) + [UInt8]($0.1.utf8) }
    let exth = Array("EXTH".utf8) + be32(12 + exthRecords.joined().count) + be32(exthRecords.count) + exthRecords.joined()
    var mobi = [UInt8](repeating: 0, count: 232)
    func put(_ bytes: [UInt8], at offset: Int) { mobi.replaceSubrange((offset - 16)..<(offset - 16 + bytes.count), with: bytes) }
    put(Array("MOBI".utf8), at: 16); put(be32(232), at: 20); put(be32(2), at: 24); put(be32(65001), at: 28); put(be32(6), at: 36)
    put(be32(248 + exth.count), at: 84); put(be32(title.utf8.count), at: 88); put(be32(-1 & 0xFFFF_FFFF), at: 108)
    put(be32(0x40), at: 128); put(be16(2), at: 0xF2)
    let record0 = be16(2) + be16(0) + be32(text.count) + be16(chunks.count) + be16(4096) + be16(Int(encryption)) + be16(0)
        + mobi + exth + [UInt8](title.utf8) + [0, 0]
    let records: [[UInt8]] = [record0] + textRecords
    var palm = [UInt8](repeating: 0, count: 78)
    palm.replaceSubrange(60..<68, with: Array("BOOKMOBI".utf8))
    palm.replaceSubrange(76..<78, with: be16(records.count))
    var offset = 78 + records.count * 8
    for (index, record) in records.enumerated() {
        palm += be32(offset) + [0] + [0, 0, UInt8(index)]
        offset += record.count
    }
    return Data(palm + records.joined())
}

let mobiHTML = "<html><head><guide></guide></head><body><p align=\"center\"><font size=\"7\">Пример книги</font></p><mbp:pagebreak/>"
    + "<p><font size=\"7\">Глава 1</font><br></br><font size=\"7\">Начало</font></p><p>Первый абзац главы.</p>"
    + String(repeating: "<p>Длинный текст, чтобы книга заняла несколько записей по четыре килобайта.</p>", count: 120)
    + "<mbp:pagebreak/><p><font size=\"7\">Глава 2</font></p><p>Последний абзац.</p></body></html>"
do {
    let book = try BookParser.parse(makeMOBI(mobiHTML, title: "Пример книги", author: "Автор"), fileExtension: "mobi", fileName: "file")
    expectEqual(book.title, "Пример книги", "mobi: название из EXTH")
    expectEqual(book.author, "Автор", "mobi: автор из EXTH")
    expectEqual(book.format, "MOBI", "mobi: формат")
    expectEqual(book.chapters.map(\.title).suffix(2), ["Глава 1. Начало", "Глава 2"], "mobi: главы по <mbp:pagebreak>, заголовок из крупного шрифта")
    expectEqual(book.chapters.last?.paragraphs.last ?? "", "Последний абзац.", "mobi: текст после нескольких записей цел (хвосты записей отрезаны)")
} catch { failures.append("parse MOBI упал: \(error)") }
do {
    _ = try BookParser.parse(makeMOBI(mobiHTML, title: "T", author: "A", encryption: 2), fileExtension: "azw", fileName: "file")
    failures.append("mobi с DRM открылся")
} catch MOBIBook.Failure.drm { passed += 1 } catch { failures.append("mobi с DRM: не та ошибка \(error)") }

// MARK: - Комикс (CBZ)

/// PNG нужного размера — страница комикса для теста
func makePNG(width: Int, height: Int) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let output = NSMutableData()
    let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return output as Data
}

do {
    let page = makePNG(width: 1200, height: 1800)
    let comicInfo = "<ComicInfo><Series>Приключения</Series><Number>3</Number><Writer>Автор Комиксов</Writer></ComicInfo>"
    let cbz = makeZip([("Comic/10.png", page), ("Comic/2.png", page), ("Comic/1.png", page), ("__MACOSX/Comic/._1.png", Data([1])),
                       ("ComicInfo.xml", Data(comicInfo.utf8)), ("Comic/", Data())])
    let file = FileManager.default.temporaryDirectory.appending(path: "logic-test-\(UUID().uuidString).cbz")
    try cbz.write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let comic = try ComicBook.parse(archiveAt: file, fileName: "file")
    expectEqual(comic.format, "CBZ", "cbz: формат")
    expectEqual(comic.chapters.first?.paragraphs ?? [], ["Comic/1.png", "Comic/2.png", "Comic/10.png"], "cbz: страницы по порядку номеров, без служебных файлов")
    expectEqual(comic.title, "Приключения #3", "cbz: название — серия и номер из ComicInfo.xml")
    expectEqual(comic.author, "Автор Комиксов", "cbz: автор из ComicInfo.xml")
    let cover = comic.cover.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    expectEqual(cover.map { max($0.width, $0.height) } ?? 0, 900, "cbz: обложка — первая страница, уменьшенная до 900 точек")
    expectEqual(ComicBook.details(nil, fileName: "Мой комикс").title, "Мой комикс", "cbz: без ComicInfo — имя файла")
    if case .emptyComic? = { () -> BookParser.ParseError? in
        let empty = FileManager.default.temporaryDirectory.appending(path: "logic-test-\(UUID().uuidString).cbz")
        try? makeZip([("readme.txt", Data("нет картинок".utf8))]).write(to: empty)
        defer { try? FileManager.default.removeItem(at: empty) }
        do { _ = try ComicBook.parse(archiveAt: empty, fileName: "x"); return nil } catch { return error as? BookParser.ParseError }
    }() { passed += 1 } else { failures.append("cbz без картинок: нет ошибки emptyComic") }
} catch { failures.append("комикс упал: \(error)") }

// MARK: - Каталоги OPDS

let opdsFeed = """
<?xml version="1.0" encoding="utf-8"?>
<feed xmlns="http://www.w3.org/2005/Atom" xmlns:dc="http://purl.org/dc/terms/">
<title>Домашняя библиотека</title>
<link rel="next" type="application/atom+xml;profile=opds-catalog" href="?page=2"/>
<link rel="search" type="application/opensearchdescription+xml" href="/opds/search.xml"/>
<entry><title>По авторам</title><id>authors</id><content type="text">Все авторы</content>
<link rel="subsection" type="application/atom+xml;profile=opds-catalog;kind=navigation" href="/opds/authors"/></entry>
<entry><title>Война и мир</title><id>book-1</id><dc:creator>Лев Толстой</dc:creator>
<content type="html">&lt;p&gt;Роман-эпопея&lt;/p&gt;</content>
<link rel="http://opds-spec.org/acquisition/buy" type="application/epub+zip" href="/buy/1"/>
<link rel="http://opds-spec.org/acquisition" type="application/pdf" href="/get/1.pdf"/>
<link rel="http://opds-spec.org/acquisition" type="application/x-fictionbook+xml" href="/get/1.fb2"/>
<link rel="http://opds-spec.org/acquisition" type="application/x-cbr" href="/get/1.cbr"/>
<link rel="http://opds-spec.org/image/thumbnail" type="image/jpeg" href="/covers/1.jpg"/></entry>
</feed>
"""
if let feed = OPDS.parse(Data(opdsFeed.utf8), base: URL(string: "http://192.168.1.5:8080/opds")!) {
    expectEqual(feed.title, "Домашняя библиотека", "opds: название ленты")
    expectEqual(feed.next?.absoluteString ?? "", "http://192.168.1.5:8080/opds?page=2", "opds: следующая страница — относительная ссылка")
    expectEqual(feed.searchDescription?.absoluteString ?? "", "http://192.168.1.5:8080/opds/search.xml", "opds: описание поиска")
    expectEqual(feed.entries.count, 2, "opds: две записи")
    expectEqual(feed.entries.first?.navigation?.absoluteString ?? "", "http://192.168.1.5:8080/opds/authors", "opds: раздел ведёт на ленту")
    expect(feed.entries.first?.isPublication == false, "opds: раздел — не книга")
    let book = feed.entries.last
    expectEqual(book?.author ?? "", "Лев Толстой", "opds: автор из dc:creator")
    expectEqual(book?.summary ?? "", "Роман-эпопея", "opds: описание из HTML без тегов")
    expectEqual(book?.acquisitions.map { OPDS.fileExtension(forType: $0.type) ?? "?" } ?? [], ["fb2", "pdf"],
                "opds: файлы — FB2 раньше PDF, без «купить» и без CBR, которого приложение не открывает")
    expectEqual(book?.thumbnail?.absoluteString ?? "", "http://192.168.1.5:8080/covers/1.jpg", "opds: обложка")
} else { failures.append("opds: лента не разобралась") }
expect(OPDS.parse(Data("<html><body>не каталог</body></html>".utf8), base: URL(string: "https://example.com")!) == nil, "opds: страница сайта — не лента")
let osd = """
<OpenSearchDescription xmlns="http://a9.com/-/spec/opensearch/1.1/">
<Url type="text/html" template="https://example.com/search?q={searchTerms}"/>
<Url type="application/atom+xml;profile=opds-catalog" template="https://example.com/opds/search?q={searchTerms}&amp;page={startPage?}"/>
</OpenSearchDescription>
"""
let template = OPDS.searchTemplate(fromDescription: Data(osd.utf8)) ?? ""
expectEqual(template, "https://example.com/opds/search?q={searchTerms}&page={startPage?}", "opds: шаблон поиска — тот, что для Atom")
expectEqual(OPDS.searchURL(template: template, query: "war & peace")?.absoluteString ?? "", "https://example.com/opds/search?q=war%20%26%20peace&page=",
            "opds: запрос в адресе, необязательное — пусто")
expectEqual(OPDS.fileExtension(forType: "application/epub+zip; charset=binary"), "epub", "opds: тип с параметрами")
expectEqual(OPDS.fileExtension(forType: "application/x-mobi8-ebook"), "azw3", "opds: AZW3")
let htmlWithCatalog = Data("<html><head><link rel=\"alternate\" type=\"application/atom+xml;profile=opds-catalog\" href=\"/opds\"></head></html>".utf8)
expectEqual(OPDS.catalogLink(inHTML: htmlWithCatalog, base: URL(string: "https://lib.example.org/")!)?.absoluteString ?? "", "https://lib.example.org/opds",
            "opds: ссылка на каталог со страницы сайта")

// MARK: - Ленты RSS/Atom и книги с сайтов

let rss = """
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:atom="http://www.w3.org/2005/Atom">
<channel>
  <title>Блог о книгах</title>
  <link>https://blog.example.com/</link>
  <atom:link href="https://blog.example.com/feed" rel="self" type="application/rss+xml"/>
  <item>
    <title>Вторая запись</title>
    <link>https://blog.example.com/2</link>
    <pubDate>Tue, 10 Jun 2025 04:00:00 GMT</pubDate>
    <dc:creator>Анна</dc:creator>
    <description>Коротко о второй…</description>
    <content:encoded><![CDATA[<p>Первый абзац второй записи, достаточно длинный.</p><p>Второй абзац.</p>]]></content:encoded>
  </item>
  <item>
    <title>Первая запись</title>
    <guid>https://blog.example.com/1</guid>
    <pubDate>Mon, 9 Jun 2025 10:30:00 +0300</pubDate>
    <author>anna@example.com (Анна)</author>
    <description>&lt;p&gt;Только начало первой записи…&lt;/p&gt;</description>
  </item>
</channel>
</rss>
"""
do {
    let feed = try WebFeed.parse(Data(rss.utf8), base: URL(string: "https://blog.example.com/feed"))
    expectEqual(feed.title, "Блог о книгах", "rss: название ленты")
    expectEqual(feed.link?.absoluteString, "https://blog.example.com/", "rss: адрес сайта (atom:link rel=self не берётся)")
    expectEqual(feed.items.map(\.title), ["Вторая запись", "Первая запись"], "rss: записи по порядку ленты")
    expectEqual(feed.chronological.map(\.title), ["Первая запись", "Вторая запись"], "rss: от старых к новым по датам")
    expectEqual(feed.items[1].link?.absoluteString, "https://blog.example.com/1", "rss: адрес записи из guid")
    expectEqual(feed.items.map(\.author), ["Анна", "Анна"], "rss: автор из dc:creator и «почта (Имя)»")
    expect(feed.items[0].html.contains("Второй абзац"), "rss: полный текст из content:encoded, не description")
    expect(feed.items[1].isShort && feed.mostlyShort, "rss: короткие записи — предложить полный текст")
    let book = try WebFeed.book(feed, title: "", items: feed.chronological,
                                pages: [URL(string: "https://blog.example.com/1")!: ["Первая запись", "Полный текст первой записи со страницы."]])
    expectEqual(book.title, "Блог о книгах", "rss: книга — название ленты")
    expectEqual(book.author, "Анна", "rss: автор книги — единственный автор записей")
    expectEqual(book.format, "RSS", "rss: формат книги")
    expectEqual(book.chapters.map(\.title), ["Первая запись", "Вторая запись"], "rss: записи — главы")
    expectEqual(book.chapters.first?.paragraphs, ["Полный текст первой записи со страницы."], "rss: текст со страницы, заголовок не повторяется")
} catch {
    expect(false, "rss: лента не разобралась — \(error)")
}

let atom = """
<?xml version="1.0" encoding="utf-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <title type="text">Atom Novel</title>
  <link href="https://novel.example.org/"/>
  <link rel="self" href="https://novel.example.org/atom.xml"/>
  <author><name>Jane Writer</name></author>
  <entry>
    <title>Chapter 2</title>
    <link rel="alternate" href="/ch/2"/>
    <updated>2025-03-02T10:00:00Z</updated>
    <content type="xhtml"><div xmlns="http://www.w3.org/1999/xhtml"><p>Second <b>chapter</b> text &amp; more.</p></div></content>
  </entry>
  <entry>
    <title>Chapter 1</title>
    <link href="https://novel.example.org/ch/1"/>
    <published>2025-03-01T10:00:00.000+01:00</published>
    <updated>2025-03-05T10:00:00Z</updated>
    <summary>Plain summary.

Second paragraph.</summary>
  </entry>
</feed>
"""
do {
    let feed = try WebFeed.parse(Data(atom.utf8), base: URL(string: "https://novel.example.org/atom.xml"))
    expectEqual(feed.title, "Atom Novel", "atom: название")
    expectEqual(feed.author, "Jane Writer", "atom: автор ленты")
    expectEqual(feed.link?.absoluteString, "https://novel.example.org/", "atom: ссылка без rel — alternate")
    expectEqual(feed.items.map { $0.link?.absoluteString ?? "" }, ["https://novel.example.org/ch/2", "https://novel.example.org/ch/1"], "atom: адреса записей, относительный — от адреса ленты")
    expectEqual(feed.chronological.map(\.title), ["Chapter 1", "Chapter 2"], "atom: published важнее updated")
    expectEqual(HTMLText.paragraphs(feed.items[0].html), ["Second chapter text & more."], "atom: content xhtml собран обратно в HTML")
    expectEqual(HTMLText.paragraphs(feed.items[1].html), ["Plain summary.", "Second paragraph."], "atom: summary текстом — абзацы")
} catch {
    expect(false, "atom: лента не разобралась — \(error)")
}

let rdf = """
<?xml version="1.0"?>
<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#" xmlns="http://purl.org/rss/1.0/">
  <channel rdf:about="https://old.example.com/"><title>Старый сайт</title><link>https://old.example.com/</link></channel>
  <item rdf:about="https://old.example.com/a"><title>Новая</title><link>https://old.example.com/b</link><description>Текст Б</description></item>
  <item rdf:about="https://old.example.com/b"><title>Старая</title><link>https://old.example.com/a</link><description>Текст А</description></item>
</rdf:RDF>
"""
if let feed = try? WebFeed.parse(Data(rdf.utf8), base: nil) {
    expectEqual(feed.title, "Старый сайт", "rdf: название канала")
    expectEqual(feed.chronological.map(\.title), ["Старая", "Новая"], "rdf: без дат — обратный порядок ленты")
} else {
    expect(false, "rdf: RSS 1.0 не разобралась")
}
expect((try? WebFeed.parse(Data("<html><body><p>сайт</p></body></html>".utf8), base: nil)) == nil, "лента: страница сайта — не лента")

let page = """
<html><head><title>Сайт</title>
<link rel="alternate" type="application/rss+xml" title="RSS" href="/feed.xml">
<link rel="alternate" type="application/atom+xml" href="https://example.com/atom">
<link rel="alternate" hreflang="en" href="/en/">
<link rel="stylesheet" href="/s.css"></head></html>
"""
expectEqual(WebFeed.feedLinks(inHTML: page, base: URL(string: "https://example.com/blog/")!).map(\.absoluteString),
            ["https://example.com/feed.xml", "https://example.com/atom"], "лента: ссылки на ленту в <link rel=alternate>")
expectEqual(WebFeed.commonFeedURLs(for: URL(string: "https://example.com/blog?x=1")!).first?.absoluteString, "https://example.com/feed",
            "лента: частые адреса — от корня сайта")

expectEqual(WebAddress.url(from: "example.com/feed")?.absoluteString, "https://example.com/feed", "адрес: без схемы — https")
expectEqual(WebAddress.url(from: "http://192.168.1.5:8080/")?.absoluteString, "http://192.168.1.5:8080/", "адрес: http остаётся")
expectEqual(WebAddress.url(from: "feed://blog.example.com/rss")?.absoluteString, "https://blog.example.com/rss", "адрес: feed://")
expectEqual(WebAddress.url(from: "feed:https://blog.example.com/rss")?.absoluteString, "https://blog.example.com/rss", "адрес: feed:https://")
expect(WebAddress.url(from: "война и мир") == nil && WebAddress.url(from: "толстой") == nil, "адрес: слова — это поиск")
expectEqual(WebAddress.search("war and peace").absoluteString, "https://duckduckgo.com/?q=war%20and%20peace", "адрес: поиск в DuckDuckGo")
expect(WebAddress.isBookDownload(mimeType: "application/epub+zip", fileName: "x", disposition: nil), "скачивание: EPUB по типу")
expect(WebAddress.isBookDownload(mimeType: "application/pdf", fileName: "a.pdf", disposition: nil), "скачивание: PDF — в библиотеку")
expect(!WebAddress.isBookDownload(mimeType: "text/html", fileName: "a.html", disposition: nil), "скачивание: страница — показать")
expect(WebAddress.isBookDownload(mimeType: "application/octet-stream", fileName: "book.fb2.zip", disposition: "attachment; filename=book.fb2.zip"), "скачивание: fb2.zip как файл")
expect(!WebAddress.isBookDownload(mimeType: "application/zip", fileName: "photos", disposition: nil), "скачивание: ZIP без имени книги — не книга")
expect(!WebAddress.isBookDownload(mimeType: "application/octet-stream", fileName: "setup.exe", disposition: "attachment"), "скачивание: чужой файл — не книга")
expectEqual(WebAddress.bookFileExtension(fileName: "download", mimeType: "application/x-mobipocket-ebook"), "mobi", "скачивание: расширение по типу")

func webPage(_ url: String, _ title: String, _ paragraphs: [String], next: String? = nil) -> WebPage {
    WebPage(url: URL(string: url)!, title: title, contentHTML: ([title] + paragraphs).map { "<p>\($0)</p>" }.joined(), next: next.flatMap(URL.init(string:)))
}
let longText = String(repeating: "Очень длинный абзац главы. ", count: 40)
let ch1 = webPage("https://novel.example.com/n/1", "Глава 1", [longText], next: "https://novel.example.com/n/2")
let ch2 = webPage("https://novel.example.com/n/2", "Глава 2", [longText + "Другое."], next: "https://www.novel.example.com/n/1#top")
let start = URL(string: "https://novel.example.com/n/1")!
var visited: Set<String> = [WebCollector.key(start)]
expect(WebCollector.reject(ch1, after: []) == nil, "сборщик: первая глава берётся")
if case .success(let next) = WebCollector.next(after: ch1, start: start, visited: visited, count: 1, limit: 10) {
    expectEqual(next.absoluteString, "https://novel.example.com/n/2", "сборщик: дальше — по ссылке «следующая»")
} else { expect(false, "сборщик: ссылка «следующая» не взята") }
visited.insert(WebCollector.key(ch2.url))
expect(WebCollector.next(after: ch2, start: start, visited: visited, count: 2, limit: 10) == .failure(.loop), "сборщик: по кругу — стоп (www и #якорь не важны)")
expect(WebCollector.next(after: ch1, start: start, visited: [], count: 10, limit: 10) == .failure(.limit), "сборщик: предел глав")
let away = webPage("https://novel.example.com/n/3", "Глава 3", [longText], next: "https://ads.other.net/x")
expect(WebCollector.next(after: away, start: start, visited: visited, count: 3, limit: 10) == .failure(.otherSite), "сборщик: чужой сайт — стоп")
expect(WebCollector.sameSite(URL(string: "https://m.novel.example.com/a")!, start), "сборщик: m. и www. — тот же сайт")
expect(WebCollector.reject(webPage("https://novel.example.com/n/2", "Глава 2", [longText]), after: [ch1]) == .repeated, "сборщик: тот же текст — стоп")
expect(WebCollector.reject(webPage("https://novel.example.com/index", "Оглавление", ["Глава 1", "Глава 2"]), after: [ch1, ch2]) == .short, "сборщик: короткая страница после глав — стоп")
expect(WebCollector.reject(webPage("https://novel.example.com/x", "", []), after: [ch1]) == .empty, "сборщик: пустая страница — стоп")
do {
    let book = try WebBook.book(pages: [ch1, ch2], title: "Роман")
    expectEqual(book.chapters.map(\.title), ["Глава 1", "Глава 2"], "сайт: страницы — главы")
    expectEqual(book.chapters.first?.paragraphs.count, 1, "сайт: заголовок главы не повторяется абзацем")
    expectEqual(book.format, "WEB", "сайт: формат книги")
    let article = WebPage(url: URL(string: "https://example.com/a")!, title: "Статья", author: "Автор",
                          contentHTML: "<h1>Статья</h1><p>Вступление.</p><h2>Часть первая</h2><p>Текст один.</p><h2>Часть вторая</h2><p>Текст два.</p>", next: nil)
    let single = try WebBook.book(page: article, title: "")
    expectEqual(single.title, "Статья", "сайт: одна страница — название из заголовка")
    expectEqual(single.author, "Автор", "сайт: автор из <meta name=author>")
    expectEqual(single.chapters.map(\.title), ["Статья", "Часть первая", "Часть вторая"], "сайт: статья делится по своим заголовкам")
} catch {
    expect(false, "сайт: книга не собралась — \(error)")
}
expectEqual(WebBook.chapterTitles(["The Time Machine/Chapter 14", "The Time Machine/Chapter 15"]), ["Chapter 14", "Chapter 15"], "сайт: общее начало названий глав убрано")
expectEqual(WebBook.chapterTitles(["Роман - Глава 1 - Сайт", "Роман - Глава 2. Встреча - Сайт"]), ["Глава 1", "Глава 2. Встреча"], "сайт: общие начало и конец убраны")
expectEqual(WebBook.chapterTitles(["Сайт", "Сайт"]), ["", ""], "сайт: одинаковые названия — нумерация")
expectEqual(WebBook.chapterTitles(["Пролог", "Глава 1"]), ["Пролог", "Глава 1"], "сайт: разные названия не трогаем")
expectEqual(WebBook.bookTitle(windowTitle: "The Time Machine (Heinemann text)/Chapter 14 - Wikisource, the free online library", chapterTitle: "The Time Machine (Heinemann text)/Chapter 14"),
            "The Time Machine (Heinemann text)", "сайт: название книги — без главы и сайта (Wikisource)")
expectEqual(WebBook.bookTitle(windowTitle: "1. Good Morning Brother | Mother of Learning | Royal Road", chapterTitle: "1. Good Morning Brother"),
            "Mother of Learning", "сайт: название книги — без главы (номер в начале)")
expectEqual(WebBook.bookTitle(windowTitle: "Роман — Глава 1 — Сайт", chapterTitle: "Глава 1"), "Роман", "сайт: название книги — первая часть не про главу")

// MARK: - Порядок книг в «Все книги»

func libraryItem(_ title: String, _ author: String = "", format: String = "EPUB", added: Int = 0, opened: Int? = nil,
                 length: Int = 100, progress: Double = 0) -> LibraryOrder.Item {
    LibraryOrder.Item(title: title, author: author, format: format, added: Date(timeIntervalSince1970: Double(added)),
                      opened: opened.map { Date(timeIntervalSince1970: Double($0)) }, length: length, progress: progress)
}
let shelfItems = [
    libraryItem("Бесы", "Достоевский", added: 1, opened: 10, length: 900, progress: 0.5),
    libraryItem("alice", "Carroll", format: "FB2", added: 3, length: 200),
    libraryItem("Анна Каренина", "толстой", added: 2, opened: 30, length: 1000, progress: 1),
    libraryItem("Война и мир", "Толстой", format: "WEB", added: 4, opened: 20, length: 3000, progress: 0.1),
    libraryItem("Без автора", "", format: "", added: 5, length: 50),
]
func titles(_ order: LibraryOrder) -> [String] { order.sorted(shelfItems) { $0 }.map(\.title) }
expectEqual(titles(.standard), ["Анна Каренина", "Война и мир", "Бесы", "Без автора", "alice"],
            "порядок: вначале — последнее чтение, неоткрытые в конце (новые добавленные первыми)")
var byTitle = LibraryOrder.make(first: .title)
expectEqual(titles(byTitle), ["alice", "Анна Каренина", "Без автора", "Бесы", "Война и мир"], "порядок: название А → Я")
byTitle.toggle(.title)
expectEqual(titles(byTitle), ["Война и мир", "Бесы", "Без автора", "Анна Каренина", "alice"], "порядок: название Я → А")
let byAuthor = LibraryOrder(grouping: .none, rules: [.init(key: .author, ascending: false), .init(key: .length, ascending: true)])
expectEqual(titles(byAuthor), ["Анна Каренина", "Война и мир", "Бесы", "alice", "Без автора"],
            "порядок: второй признак решает при равных первых; без автора — в конце и при Я → А")
var unopenedLast = LibraryOrder.make(first: .opened)
unopenedLast.toggle(.opened)
expectEqual(titles(unopenedLast).suffix(2), ["Без автора", "alice"], "порядок: неоткрытые в конце и при «сначала давние»")
expectEqual(titles(.make(first: .remaining)).first, "Анна Каренина", "порядок: «осталось читать» — дочитанная первой")
expectEqual(LibraryOrder.legacy("title").main.key, .title, "порядок: прежняя настройка «По алфавиту» сохраняется")
expectEqual(LibraryOrder.legacy(nil), .standard, "порядок: без прежней настройки — последнее чтение")
let saved = #"{"grouping":"author","rules":[{"key":"title","ascending":false},{"key":"title","ascending":true}]}"#
if let restored = LibraryOrder.decode(saved) {
    expect(restored.grouping == .author && restored.main == .init(key: .title, ascending: false), "порядок: сохранённый читается")
    expectEqual(restored.rules.count, LibraryOrder.Key.allCases.count, "порядок: повтор убран, новые признаки дописаны")
} else {
    expect(false, "порядок: сохранённый не прочитался")
}
expectEqual(LibraryOrder.decode(LibraryOrder.standard.encoded), .standard, "порядок: сохранить и прочитать — то же")
var grouped = LibraryOrder.make(first: .title, grouping: .author)
let authorGroups = grouped.groups(grouped.sorted(shelfItems) { $0 }) { $0 }
expectEqual(authorGroups.map(\.title), ["Carroll", "Достоевский", "толстой", "Без автора"], "группы: авторы по алфавиту, без автора — в конце")
expectEqual(authorGroups[2].values.map(\.title), ["Анна Каренина", "Война и мир"], "группы: «толстой» и «Толстой» — один автор")
grouped.grouping = .status
expectEqual(grouped.groups(shelfItems) { $0 }.map(\.title), ["Читаю", "Не начаты", "Прочитаны"], "группы: статусы по порядку")
grouped.grouping = .format
expectEqual(grouped.groups(shelfItems) { $0 }.map(\.title), ["EPUB", "FB2", "Сайты", "Другое"], "группы: форматы, сайт — «Сайты», пустой — «Другое»")
expectEqual(LibraryOrder.standard.groups(shelfItems) { $0 }.first?.values.count, 5, "группы: без групп — все книги вместе")

// Свои группы и теги
var labeled = shelfItems
labeled[0].group = "Учёба"; labeled[0].tags = ["классика", "перечитать"]
labeled[1].group = "отпуск"; labeled[1].tags = ["Сказка"]
labeled[2].group = "учёба"; labeled[2].tags = ["Классика", "классика"]
labeled[3].tags = ["перечитать"]
var byGroup = LibraryOrder.make(first: .title, grouping: .group)
let ownGroups = byGroup.groups(byGroup.sorted(labeled) { $0 }) { $0 }
expectEqual(ownGroups.map(\.title), ["отпуск", "учёба", "Без группы"], "группы: свои — по алфавиту, «Без группы» в конце; подпись — как у первой книги")
expectEqual(ownGroups[1].values.map(\.title), ["Анна Каренина", "Бесы"], "группы: «Учёба» и «учёба» — одна группа, книги в порядке сортировки")
byGroup.grouping = .tag
let tagGroups = byGroup.groups(byGroup.sorted(labeled) { $0 }) { $0 }
expectEqual(tagGroups.map(\.title), ["Классика", "перечитать", "Сказка", "Без тегов"], "теги: по алфавиту, «Без тегов» в конце")
expectEqual(tagGroups[0].values.map(\.title), ["Анна Каренина", "Бесы"], "теги: повтор тега у книги — книга в разделе один раз")
expectEqual(tagGroups[1].values.map(\.title), ["Бесы", "Война и мир"], "теги: книга с двумя тегами — в двух разделах")
expectEqual(tagGroups[3].values.map(\.title), ["Без автора"], "теги: книги без тегов — в «Без тегов»")
byTitle.toggle(.title)
expectEqual(LibraryOrder(grouping: .group, rules: byTitle.rules).groups(labeled) { $0 }.first?.title, "отпуск",
            "группы: свои по алфавиту и при названии Я → А")
expectEqual(BookLabels.clean("  любимое   из детства "), "любимое из детства", "теги: лишние пробелы убраны")
expectEqual(BookLabels.clean(String(repeating: "а", count: 60)).count, BookLabels.maxLength, "теги: не длиннее \(BookLabels.maxLength) знаков")
expectEqual(BookLabels.adding("Фэнтези", to: ["фэнтези"]), ["фэнтези"], "теги: тот же тег в другом регистре не добавляется")
expectEqual(BookLabels.adding("  ", to: ["a"]), ["a"], "теги: пустой не добавляется")
expectEqual(BookLabels.toggling("B2", in: ["b2", "сказка"]), ["сказка"], "теги: нажатие на поставленный тег снимает его")
expectEqual(BookLabels.toggling("B2", in: ["сказка"]), ["сказка", "B2"], "теги: нажатие на тег ставит его")
expectEqual(BookLabels.all(["Учёба", "", "отпуск", "учёба ", "Любимое"]), ["Любимое", "отпуск", "Учёба"], "группы: список без повторов и пустых, по алфавиту")
expectEqual(BookLabels.spelling("ФЭНТЕЗИ", among: ["Фэнтези"]), "Фэнтези", "теги: новое имя пишется как уже существующее")
expect(!BookLabels.same("все", "всё"), "теги: «все» и «всё» — разные")

// MARK: - Закладки и заметки в книге

let parsed = ParsedBook(title: "T", author: "A", cover: nil, chapters: [BookChapter(title: "C", paragraphs: ["p"])])
let book = Book(parsed)
book.notes = [BookNote(paragraph: 9, text: "later", note: "b", location: 4, length: 5),
              BookNote(paragraph: 2, text: "earlier", note: "", location: 0, length: 7)]
expectEqual(book.notes.map(\.paragraph), [2, 9], "заметки хранятся по порядку в книге")
expectEqual(book.notes.last?.location ?? -1, 4, "место заметки в абзаце сохраняется")
expectEqual(book.notes.last?.length ?? -1, 5, "длина выделения сохраняется")
book.bookmarks = [BookBookmark(paragraph: 7, note: "x"), BookBookmark(paragraph: 3)]
expectEqual(book.bookmarks.map(\.paragraph), [3, 7], "закладки по порядку в книге")
book.notes = []
expect(book.notesData == nil, "пустой список заметок — поле очищено")
let oldNote = #"{"id":"11111111-1111-1111-1111-111111111111","paragraph":4,"text":"t","note":"","created":0}"#
expect((try? JSONDecoder().decode(BookNote.self, from: Data(oldNote.utf8)))?.location == nil, "заметка без места (старая) читается, подсветки у неё нет")

// MARK: - Порядок слов книги

func word(_ english: String, state: FSRSState, due: Date) -> Word {
    let item = Word(english: english, russian: "x", example: "<b>\(english)</b>", cefrLevel: "B1", partOfSpeech: "n.", isCustom: true)
    item.state = state
    item.dueDate = due
    return item
}
let now = Date()
let ordered = BookWordOrder.ordered([
    word("later", state: .review, due: now.addingTimeInterval(86_400)),
    word("fresh", state: .new, due: now),
    word("overdue2", state: .review, due: now.addingTimeInterval(-100)),
    word("overdue1", state: .learning, due: now.addingTimeInterval(-5_000)),
], now: now).map(\.english)
expectEqual(Array(ordered.prefix(2)), ["overdue1", "overdue2"], "сначала слова, которым пора: самые давние раньше")
expectEqual(ordered[2], "fresh", "потом новые")
expectEqual(ordered[3], "later", "в конце остальные")
expectEqual(BookWordOrder.ordered([]).count, 0, "пустая книга — пустой список")

// MARK: - Палитра подсветки правил чтения

for set in PhonicsPalette.Variant.allCases {
    let palette = PhonicsPalette.make(set)
    // Текст темы на заливках категорий читается: контраст не ниже 4,5
    for (index, entry) in PhonicsPalette.entries(palette).enumerated() {
        expect(PhonicsPalette.contrast(palette.text, entry.fill) >= 4.5, "\(set): текст на заливке категории \(index) контраст ≥ 4,5")
        // Линия или текст категории видны на фоне темы (≥ 3)
        expect(PhonicsPalette.contrast(palette.background, entry.ink) >= 3.0, "\(set): цвет категории \(index) виден на фоне, контраст ≥ 3")
    }
    expect(PhonicsPalette.contrast(palette.background, palette.silent) >= 4.5, "\(set): немые буквы читаются на фоне, контраст ≥ 4,5")
    // Статусы слов: цвет «учу» и «выучено» виден на фоне темы, они различаются, и читаются поверх заливок правил
    expect(PhonicsPalette.contrast(palette.background, palette.learning) >= 4.5, "\(set): цвет «учу» на фоне, контраст ≥ 4,5")
    expect(PhonicsPalette.contrast(palette.background, palette.learned) >= 4.5, "\(set): цвет «выучено» на фоне, контраст ≥ 4,5")
    expect(palette.learning != palette.learned, "\(set): «учу» и «выучено» разного цвета")
    for (index, entry) in PhonicsPalette.entries(palette).enumerated() {
        expect(PhonicsPalette.contrast(entry.fill, palette.learning) >= 3.0, "\(set): «учу» читается на заливке категории \(index), контраст ≥ 3")
        expect(PhonicsPalette.contrast(entry.fill, palette.learned) >= 3.0, "\(set): «выучено» читается на заливке категории \(index), контраст ≥ 3")
    }
    // Цвета категорий в теме не совпадают
    let inks = PhonicsPalette.entries(palette).map(\.ink)
    expectEqual(Set(inks).count, inks.count, "\(set): у категорий разные цвета")
}

// MARK: - Куски абзацев на странице (быстрый поиск против прямого перебора)

func naivePieces(starts: [Int], lengths: [Int], chars: NSRange) -> [PageSegments.Piece] {
    starts.indices.compactMap { index in
        let from = max(chars.location, starts[index]), to = min(NSMaxRange(chars), starts[index] + lengths[index])
        return to > from ? PageSegments.Piece(paragraph: index, location: from - starts[index], length: to - from) : nil
    }
}
var generator = SystemRandomNumberGenerator()
var pieceMismatches = 0
for _ in 0..<400 {
    let count = Int.random(in: 1...40, using: &generator)
    let lengths = (0..<count).map { _ in Int.random(in: 0...60, using: &generator) }
    var starts: [Int] = []
    var offset = 0
    for length in lengths { starts.append(offset); offset += length + 1 }
    let location = Int.random(in: 0...max(offset - 1, 0), using: &generator)
    let chars = NSRange(location: location, length: Int.random(in: 1...max(offset - location, 1), using: &generator))
    if PageSegments.pieces(starts: starts, lengths: lengths, chars: chars) != naivePieces(starts: starts, lengths: lengths, chars: chars) { pieceMismatches += 1 }
}
expectEqual(pieceMismatches, 0, "быстрый поиск кусков страницы даёт то же, что полный перебор (400 случайных глав)")
expect(PageSegments.pieces(starts: [], lengths: [], chars: NSRange(location: 0, length: 5)).isEmpty, "нет абзацев — нет кусков")

// MARK: - Перенос базы: версия 1 → 2 (группа и теги книг)

do {
    let folder = FileManager.default.temporaryDirectory.appending(path: "schema-migration-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "default.store")
    do {
        // База, какой её оставила прошлая версия приложения
        let old = try ModelContainer(for: Schema(versionedSchema: SchemaV1.self), configurations: ModelConfiguration(url: url))
        let context = ModelContext(old)
        let book = SchemaV1.Book()
        book.title = "Old book"
        book.author = "Author"
        book.paragraphCount = 7
        book.position = 3
        book.format = "EPUB"
        context.insert(book)
        let word = SchemaV1.Word()
        word.english = "old"
        word.reps = 4
        context.insert(word)
        try context.save()
    }
    let migrated = try AppGroup.container(url: url)
    let context = ModelContext(migrated)
    let books = try context.fetch(FetchDescriptor<Book>())
    expectEqual(books.map(\.title), ["Old book"], "перенос базы 1 → 2: книга на месте")
    expectEqual(books.first.map { "\($0.author) \($0.paragraphCount) \($0.position) \($0.format)" } ?? "", "Author 7 3 EPUB",
                "перенос базы 1 → 2: поля книги сохранились")
    expect(books.first?.groupName == "" && books.first?.tags == [], "перенос базы 1 → 2: у старой книги нет группы и тегов")
    expectEqual(try context.fetch(FetchDescriptor<Word>()).first?.reps ?? -1, 4, "перенос базы 1 → 2: прогресс слова сохранился")
    books.first?.groupName = "Учёба"
    books.first?.tags = ["классика"]
    try context.save()
    let reread = try ModelContext(AppGroup.container(url: url)).fetch(FetchDescriptor<Book>()).first
    expect(reread?.groupName == "Учёба" && reread?.tags == ["классика"], "перенос базы 1 → 2: группа и теги записываются")
} catch { failures.append("перенос базы 1 → 2: \(error)") }

// MARK: - Поиск слова запросом по написанию

do {
    let container = try ModelContainer(for: AppGroup.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let context = ModelContext(container)
    for (english, pos) in [("run", "v."), ("run", "n."), ("April", "n."), ("AI", "n."), ("other", "det.")] {
        context.insert(Word(english: english, russian: "x", example: "<b>\(english)</b>", cefrLevel: "A1", partOfSpeech: pos, isCustom: false))
    }
    try context.save()
    expectEqual(context.words(spelled: ["run"]).count, 2, "слово с двумя частями речи находится обеими строками")
    expectEqual(context.words(spelled: ["Run"]).count, 2, "регистр не важен (Run → run)")
    expectEqual(context.words(spelled: ["april"]).first?.english ?? "", "April", "april → April")
    expectEqual(context.words(spelled: ["ai"]).first?.english ?? "", "AI", "ai → AI")
    expectEqual(context.words(spelled: ["ran", "run"]).count, 2, "несколько написаний сразу (форма и словарная)")
    expect(context.words(spelled: ["zzzz"]).isEmpty, "нет слова — пусто")
} catch { failures.append("поиск слова запросом: \(error)") }

// MARK: - Статусы слов в книге

do {
    let container = try ModelContainer(for: AppGroup.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let context = ModelContext(container)
    let walk = Word(english: "walk", russian: "ходить", example: "<b>walk</b>", cefrLevel: "A1", partOfSpeech: "v.", isCustom: false)
    let known = Word(english: "house", russian: "дом", example: "<b>house</b>", cefrLevel: "A1", partOfSpeech: "n.", isCustom: false)
    let untouched = Word(english: "table", russian: "стол", example: "<b>table</b>", cefrLevel: "A1", partOfSpeech: "n.", isCustom: false)
    let own = Word(english: "gizmo", russian: "штуковина", example: "<b>gizmo</b>", cefrLevel: "C1", partOfSpeech: "n.", isCustom: true)
    for word in [walk, known, untouched, own] { context.insert(word) }
    walk.reps = 1; walk.state = .learning
    known.reps = 3; known.state = .review
    try context.save()
    let snapshot = BookWordStatusSnapshot.make(in: context)
    expect(snapshot.status(surface: "walk", lemma: nil) == .learning, "слово в процессе изучения — «учу»")
    expect(snapshot.status(surface: "House", lemma: nil) == .learned, "слово в повторении — «выучено», регистр не важен")
    expect(snapshot.status(surface: "gizmo", lemma: nil) == .learning, "своё слово без прогресса — «учу»")
    expect(snapshot.status(surface: "table", lemma: nil) == nil, "слово базы без прогресса и словарей — без статуса")
    expect(snapshot.status(surface: "walked", lemma: "walk") == .learning, "форма слова находится по словарной форме")
    expect(snapshot.status(surface: "unknownword", lemma: "unknownword") == nil, "незнакомое слово — без статуса")
    for (form, base) in [("walked", "walk"), ("dogs", "dog"), ("stopped", "stop"), ("studies", "study"), ("making", "make"), ("liked", "like"), ("boxes", "box"), ("carried", "carry")] {
        expect(BookWordStatusSnapshot.baseCandidates(of: form).contains(base), "по окончанию \(form) → \(base)")
    }
    let lemmas = BookWordStatusSnapshot.lemmas(in: "She walked home.")
    expectEqual(lemmas[4] ?? "", "walk", "теггер приводит walked к walk по месту слова в абзаце")
} catch { failures.append("статусы слов: \(error)") }

// MARK: - Дубль или другое издание

do {
    func para(_ i: Int) -> String { "Это достаточно длинный абзац номер \(i) про старый дом и собаку у реки, чтобы пройти порог длины." }
    let original = [BookChapter(title: "1", paragraphs: (0..<40).map(para))]
    let sameWithNoise = [BookChapter(title: "Глава I", paragraphs: ["***", "Заголовок"] + (0..<40).map { para($0).uppercased() + "  " })]
    let otherEdition = [BookChapter(title: "1", paragraphs: (0..<40).map { $0 % 3 == 0 ? "Совсем другой абзац \($0), в нём переведено иначе и сказано по-другому слово в слово." : para($0) })]
    let different = [BookChapter(title: "1", paragraphs: (0..<40).map { "Другая книга и её содержание, абзац \($0), про море, корабли и ветер над волнами." })]
    let a = BookDuplicates.fingerprint(original)
    expectEqual(a.count, 40, "короткие строки вроде *** и заголовков в отпечаток не входят")
    expect(BookDuplicates.similarity(a, BookDuplicates.fingerprint(sameWithNoise)) >= 0.97, "та же книга с другим регистром, пробелами и заголовками — дубль")
    let editionScore = BookDuplicates.similarity(a, BookDuplicates.fingerprint(otherEdition))
    expect(editionScore >= 0.5 && editionScore < 0.97, "часть абзацев другая — другое издание (\(editionScore))")
    expect(BookDuplicates.similarity(a, BookDuplicates.fingerprint(different)) < 0.05, "другая книга — почти нет общего")
    expect(BookDuplicates.verdict(similarity: 0.99, sameTitle: false) == .duplicate, "99% общего — дубль, даже с другим названием")
    expect(BookDuplicates.verdict(similarity: 0.2, sameTitle: true) == .edition, "то же название, но текст другой — другое издание")
    expect(BookDuplicates.verdict(similarity: 0.2, sameTitle: false) == .none, "ничего общего — не дубль")
    // Поиск среди книг библиотеки
    func candidate(_ title: String, _ chapters: [BookChapter]) -> BookDuplicates.Candidate {
        BookDuplicates.Candidate(title: title, author: "", paragraphCount: chapters.reduce(0) { $0 + $1.paragraphs.count },
                                 chaptersData: (try? JSONEncoder().encode(chapters)) ?? Data())
    }
    let library = [candidate("Другая", different), candidate("Дом у реки", original)]
    let found = BookDuplicates.find(ParsedBook(title: "дом у реки!", author: "", cover: nil, chapters: sameWithNoise), among: library)
    expectEqual(found?.index ?? -1, 1, "поиск находит нужную книгу среди нескольких")
    expect(found?.verdict == .duplicate, "и называет её дублем")
    let edition = BookDuplicates.find(ParsedBook(title: "Дом у реки", author: "", cover: nil, chapters: otherEdition), among: library)
    expect(edition?.verdict == .edition, "другое издание того же названия находится как издание")
    expect(BookDuplicates.find(ParsedBook(title: "Новая", author: "", cover: nil, chapters: [BookChapter(title: "1", paragraphs: ["Совсем новый текст про космос и звёзды, которого нет ни у одной книги в списке."])]), among: library) == nil,
           "новая книга без пары — nil")
}

// MARK: - Главы по строкам-заголовкам (EPUB Gutenberg, разрезанный по размеру)

do {
    // Как «A Christmas Carol»: титул, оглавление «STAVE I…V» и Stave One в одном файле, Stave Two и Three — в другом
    let body = (1...6).map { "Marley was dead: to begin with, paragraph \($0)." }
    let carol = [
        BookChapter(title: "The Project Gutenberg eBook of A Christmas Carol",
                    paragraphs: ["A CHRISTMAS CAROL", "CONTENTS", "STAVE I", "MARLEY’S GHOST", "STAVE II", "THE FIRST OF THE THREE SPIRITS",
                                 "STAVE III", "THE SECOND OF THE THREE SPIRITS", "STAVE ONE.", "MARLEY’S GHOST."] + body),
        BookChapter(title: "STAVE TWO.", paragraphs: ["STAVE TWO.", "THE FIRST OF THE THREE SPIRITS."] + body
                    + ["STAVE THREE.", "THE SECOND OF THE THREE SPIRITS."] + body),
    ]
    let regrouped = BookCleanup.regroupedByHeadings(carol)
    expectEqual(regrouped.map(\.title), ["Вступление", "STAVE ONE. Marley’s ghost", "STAVE TWO. The first of the three spirits",
                                         "STAVE THREE. The second of the three spirits"], "главы по строкам STAVE, оглавление не в счёт")
    expectEqual(regrouped.flatMap(\.paragraphs), carol.flatMap(\.paragraphs), "абзацы те же — места чтения и заметки не сдвигаются")
    let numbering = ChapterNumbering(titles: regrouped.map(\.title))
    expectEqual(numbering.label(for: 1, title: regrouped[1].title), "Глава 1 из 3 · Marley’s ghost", "Stave считается главой")
    // Главы уже начинаются со своих заголовков — ничего не меняется
    let normal = [BookChapter(title: "CHAPTER I.", paragraphs: ["CHAPTER I.", "Down the Rabbit-Hole"] + body),
                  BookChapter(title: "CHAPTER II.", paragraphs: ["CHAPTER II.", "The Pool of Tears"] + body)]
    expectEqual(BookCleanup.regroupedByHeadings(normal).map(\.title), ["CHAPTER I.", "CHAPTER II."], "обычная книга не перестраивается")
    expectEqual(BookCleanup.headingNumber("STAVE FIVE."), 5, "STAVE FIVE. → 5")
    expectEqual(BookCleanup.headingNumber("Chapter the First"), 1, "Chapter the First → 1")
    expect(BookCleanup.headingNumber("IV.") == nil, "голый номер — не заголовок со словом")
}

// MARK: - Место при смене голоса (нейроголос ↔ LibriVox)

do {
    let ten = Array(repeating: String(repeating: "a", count: 100), count: 10)   // 10 абзацев по 100 символов
    expectEqual(AudioPlaceMatch.textFraction(paragraphs: ten, paragraph: 4, offset: 50), 0.45, "4,5 абзаца из 10 — 45% текста")
    expectEqual(AudioPlaceMatch.textFraction(paragraphs: ten, paragraph: 0), 0.0, "начало главы — 0")
    // Запись 1000 с: вступление 20 с, 45% → 20 + 0,45·980 − 10 = 451 с
    expectEqual(AudioPlaceMatch.recordingTime(fraction: 0.45, seconds: 1000), 451.0, "доля текста → секунда записи с запасом назад")
    expectEqual(AudioPlaceMatch.recordingTime(fraction: 0.01, seconds: 1000), 0.0, "почти начало — с начала записи")
    expect(abs(AudioPlaceMatch.recordingFraction(time: 461, seconds: 1000) - 0.45) < 0.0001, "секунда записи → доля без вступления")
    expectEqual(AudioPlaceMatch.recordingFraction(time: 10, seconds: 1000), 0.0, "во время вступления — начало главы")
    // 45% → пятый абзац (индекс 4), на абзац раньше — индекс 3
    expectEqual(AudioPlaceMatch.paragraph(fraction: 0.45, paragraphs: ten), 3, "доля → абзац, на абзац раньше")
    expectEqual(AudioPlaceMatch.paragraph(fraction: 1, paragraphs: ten), 8, "конец записи → предпоследний абзац")
    expectEqual(AudioPlaceMatch.paragraph(fraction: 0.01, paragraphs: ten), 0, "начало записи → первый абзац")
}

// MARK: - Подсветка под живой голос: слова записи ↔ текст

do {
    let paragraphs = ["STAVE ONE.", "Marley was dead: to begin with. There is no doubt whatever about that.",
                      "Scrooge knew he was dead? Of course he did. How could it be otherwise?"]
    // Как у распознавания: вступление чтеца, ошибка («save» вместо «stave»), слово «Scrooge's» разбито, одно слово пропущено
    let said = "this is a librivox recording save one marley was dead to begin with there is no doubt whatever about that "
        + "scrooge knew he was dead of course he did how could be otherwise"
    let heard = said.split(separator: " ").enumerated().map { LiveAlignment.Heard(word: String($1), time: Double($0)) }
    let result = LiveAlignment.alignDetailed(heard: heard, paragraphs: paragraphs, firstParagraph: 10)
    expect(result.matched >= 25, "почти все слова текста нашлись в записи (\(result.matched) из \(result.words))")
    let marley = result.marks.first { $0.paragraph == 11 && $0.location == 0 }
    expectEqual(marley?.time, 7.0, "«Marley» — на своём времени, вступление чтеца не сдвигает")
    let it = result.marks.first { $0.paragraph == 12 && (paragraphs[2] as NSString).substring(with: NSRange(location: $0.location, length: $0.length)) == "it" }
    expect(it != nil && it!.time > 30 && it!.time < 31, "пропущенное распознаванием слово — время между соседями")
    expect(zip(result.marks, result.marks.dropFirst()).allSatisfy { $0.time <= $1.time }, "время слов не идёт назад")
    expectEqual(LiveAlignment.mark(at: 7.5, in: result.marks)?.paragraph, 11, "на 7,5 с — абзац с «Marley was dead»")
    expect(LiveAlignment.mark(at: 1, in: result.marks) == nil, "во время вступления подсветки нет")
}

// MARK: - Смена голоса по разметке подсветки: точное место

do {
    let text = "Marley was dead: to begin with. There is no doubt whatever about that. “Bah!” said Scrooge."
    let ns = text as NSString
    expectEqual(LiveAlignment.sentenceStart(text, before: ns.range(of: "doubt").location), ns.range(of: "There").location,
                "слово «doubt» → начало предложения «There is…»")
    expectEqual(LiveAlignment.sentenceStart(text, before: ns.range(of: "said").location), ns.range(of: "“Bah").location,
                "«“Bah!” said Scrooge» — одно предложение: начало с открывающей кавычки")
    expectEqual(LiveAlignment.sentenceStart(text, before: 7), 0, "первое предложение — с начала абзаца")
    let marks = [LiveAlignment.Mark(paragraph: 5, location: 0, length: 6, time: 10),
                 LiveAlignment.Mark(paragraph: 5, location: 7, length: 3, time: 10.5),
                 LiveAlignment.Mark(paragraph: 6, location: 0, length: 5, time: 20)]
    expectEqual(LiveAlignment.time(paragraph: 5, location: 7, in: marks), 10.5, "место в тексте → секунда записи")
    expectEqual(LiveAlignment.time(paragraph: 5, location: 50, in: marks), 20.0, "место после последнего слова абзаца → следующий абзац")
    expect(LiveAlignment.time(paragraph: 9, location: 0, in: marks) == nil, "места нет в разметке — nil, остаётся расчёт по доле")

    // Повтор фразы у диктора: от её первого слова до первого слова следующей
    let first = LiveAlignment.seconds(of: NSRange(location: 0, length: 12), paragraph: 5, in: marks)
    expect(first.map { abs($0.lowerBound - 9.85) < 1e-6 && abs($0.upperBound - 19.85) < 1e-6 } ?? false, "повтор: фраза — до первого слова следующей")
    let word = LiveAlignment.seconds(of: NSRange(location: 7, length: 3), paragraph: 5, in: marks)
    expect(word.map { abs($0.lowerBound - 10.35) < 1e-6 } ?? false, "повтор: фраза с середины абзаца")
    let last = LiveAlignment.seconds(of: NSRange(location: 0, length: 5), paragraph: 6, in: marks)
    expect(last.map { abs($0.lowerBound - 19.85) < 1e-6 && abs($0.upperBound - 21.2) < 1e-6 } ?? false, "повтор: дальше ничего не размечено — слово звучит около секунды")
    expect(LiveAlignment.seconds(of: NSRange(location: 20, length: 9), paragraph: 5, in: marks) == nil, "повтор: фразы в разметке нет")
    let quick = [LiveAlignment.Mark(paragraph: 1, location: 0, length: 2, time: 0.05), LiveAlignment.Mark(paragraph: 1, location: 3, length: 2, time: 0.2)]
    expect(LiveAlignment.seconds(of: NSRange(location: 0, length: 2), paragraph: 1, in: quick) == 0...0.4, "повтор: не раньше начала записи и не короче 0,4 с")
}

// MARK: - Медленное слово: замедление готового звука без смены высоты (хрип на 0,75×)

do {
    expectEqual(WordStretch.modelSpeed(for: 0.75), 1, "слово на 0,75× — модель на обычной скорости")
    expectEqual(WordStretch.modelSpeed(for: 1.25), 1.25, "быстрее обычного — модель сама")
    let late = [Float](repeating: 0.0005, count: 8_000) + [Float](repeating: 0.2, count: 100)
    expectEqual(WordStretch.withoutLeadingSilence(late).count, 1_540, "тишина в начале срезана, 60 мс осталось")
    expectEqual(WordStretch.withoutLeadingSilence(Array(late.suffix(200))).count, 200, "короткое начало не трогаем")
    expectEqual(WordStretch.withoutLeadingSilence([0, 0, 0]).count, 3, "одна тишина — как есть")
    let rate = 24_000.0
    // 1 с тона 200 Гц + 0,3 с тишины, как у слова от модели
    let tone = (0..<24_000).map { Float(0.3 * sin(2 * Double.pi * 200 * Double($0) / rate)) }
    let samples = tone + [Float](repeating: 0, count: 7_200)
    if let slowed = WordStretch.slowedDown(samples, rate: 0.75) {
        let seconds = Double(slowed.count) / rate
        expect(seconds > 1.6 && seconds < 1.95, "длина после замедления 0,75×: \(String(format: "%.2f", seconds)) с (ждём ~1,73)")
        // Высота: переходы через ноль в середине звука — 200 Гц, а не 150
        let middle = Array(slowed[12_000..<24_000])
        let crossings = zip(middle, middle.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
        let hertz = Double(crossings) / 2 / 0.5
        expect(abs(hertz - 200) < 15, "высота голоса после замедления: \(Int(hertz)) Гц (ждём 200)")
        let loudness = sqrt(middle.map { $0 * $0 }.reduce(0, +) / Float(middle.count))
        expect(loudness > 0.15, "громкость после замедления не упала: \(loudness)")
    } else {
        expect(false, "замедление звука не сработало")
    }
    // Сильное замедление (0,3×): длина ~3,33 с, высота та же
    if let slow = WordStretch.slowedDown(samples, rate: 0.3) {
        let seconds = Double(slow.count) / rate
        expect(seconds > 4.1 && seconds < 4.6, "длина после замедления 0,3×: \(String(format: "%.2f", seconds)) с (ждём ~4,33)")
        let middle = Array(slow[24_000..<48_000])
        let crossings = zip(middle, middle.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
        let hertz = Double(crossings) / 2 / 1.0
        expect(abs(hertz - 200) < 15, "высота голоса на 0,3×: \(Int(hertz)) Гц (ждём 200)")
    } else {
        expect(false, "замедление 0,3× не сработало")
    }
    expect(WordStretch.slowedDown(samples, rate: 1) == nil, "обычная скорость — замедлять нечего")
}

// MARK: - Сокращения с n't: «Don't» — «не», а не «делать» (do)

for (tapped, lemma) in [("Don't", "don't"), ("didn’t", "didn't"), ("couldn't", "couldn't"), ("isn't", "isn't"),
                        ("mustn't", "mustn't"), ("can't", "can't"), ("won't", "won't"), ("shan't", "shall")] {
    expectEqual(TextWordExtractor.contractionLemma(tapped), lemma, "«\(tapped)» распознаётся целиком")
}
expect(TextWordExtractor.contractionLemma("do") == nil, "обычное «do» — не сокращение")
expect(TextWordExtractor.contractionLemma("ain't") == nil, "ain't пока не трогаем")

// MARK: - «Как читать»: выражения по словам и запасной разбор без ложных «ч» и «з»

do {
    // Без знаков ударения: «фё́:ст» → «фё:ст»
    func plain(_ word: String) -> String? {
        ReadingRules.reading(for: word).map { ReadingRules.russian($0.phones).replacingOccurrences(of: "\u{301}", with: "") }
    }
    expect(ReadingRules.reading(for: "first")?.isGuess == false, "словарь произношения загружен (cmudict.txt рядом с тестами)")
    expectEqual(PronunciationDictionary.shared.phones(for: "a") ?? [], ["AH0"], "словарь: первая строка")
    expectEqual(PronunciationDictionary.shared.phones(for: "zywicki") ?? [], ["Z", "IH0", "W", "IH1", "K", "IY0"], "словарь: последняя строка")
    expectEqual(PronunciationDictionary.shared.phones(for: "Knight") ?? [], ["N", "AY1", "T"], "словарь: слово из середины, регистр не важен")
    expect(PronunciationDictionary.shared.phones(for: "zzzzzz") == nil, "словарь: слова нет — nil")
    // «At first» читается по словам, а не как «atfirst»
    expectEqual(plain("at"), "эт", "at → эт")
    expectEqual(plain("first"), "фё:ст", "first → фё:ст")
    expectEqual(plain("front"), "франт", "front → франт")
    expectEqual(plain("nature"), "нэйчэ", "nature из словаря → нэйчэ")
    expectEqual(plain("talk"), "то:к", "talk из словаря → то:к")
    // Слова нет в словаре — запасной разбор: «t» и «s» без своего контекста не становятся «ч» и «з»
    if let guess = ReadingRules.reading(for: "atfirst") {
        let text = ReadingRules.russian(guess.phones)
        expect(guess.isGuess, "atfirst нет в словаре — разбор по правилам")
        expect(!text.contains("ч") && !text.contains("з"), "запасной разбор atfirst без «ч» и «з»: \(text)")
    } else {
        expect(false, "atfirst не разобрано")
    }
}

// MARK: - Язык книги: длинное начало (титульный лист, главы римскими цифрами) не сбивает определение

do {
    let englishProse = [
        "It is a truth universally acknowledged, that a single man in possession of a good fortune must be in want of a wife.",
        "However little known the feelings or views of such a man may be on his first entering a neighbourhood, this truth is so well fixed in the minds of the surrounding families.",
        "Mr. Bennet was so odd a mixture of quick parts, sarcastic humour, reserve, and caprice, that the experience of three-and-twenty years had been insufficient to make his wife understand his character.",
        "Elizabeth Bennet had been obliged, by the scarcity of gentlemen, to sit down for two dances; and during part of that time Mr. Darcy had been standing near enough for her to overhear a conversation.",
    ]
    // Как у иллюстрированной «Гордости и предубеждения»: длинное начало без связного текста — раньше выходило «hu»/«pl»
    let numerals = "Chapter: " + (1...61).map { number in
        let romans = ["", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX"]
        let tens = ["", "X", "XX", "XXX", "XL", "L", "LX"]
        return tens[number / 10] + romans[number % 10] + "."
    }.joined(separator: ", ")
    let frontMatter = ["PREFACE.", "List of Illustrations.", numerals, "[Colophon: GEORGE ALLEN PUBLISHER 156 CHARING CROSS ROAD LONDON]",
                       "PRIDE.", "and", "PREJUDICE", "by", "George Saintsbury", "Hugh Thomson", "Ruskin", "House. 156. Charing"]
    let book = [BookChapter(title: "Front", paragraphs: Array(repeating: frontMatter, count: 8).flatMap { $0 }),
                BookChapter(title: "CHAPTER I.", paragraphs: Array(repeating: englishProse, count: 6).flatMap { $0 })]
    expectEqual(BookLanguage.detect(book), "en", "длинное начало из римских цифр и титульного листа — книга всё равно английская")

    let russianProse = [
        "Мистер Джонс, владелец Барской фермы, запер на ночь курятники, но был слишком пьян, чтобы не забыть про лазы.",
        "Как только в спальне погас свет, по всем службам фермы началось шевеление и хлопанье крыльев.",
        "Днём прошёл слух, что старому Майору, призовому хряку средней белой породы, приснился странный сон.",
    ]
    let russian = [BookChapter(title: "Глава 1", paragraphs: ["ГЛАВА I", "1945"] + Array(repeating: russianProse, count: 6).flatMap { $0 })]
    expectEqual(BookLanguage.detect(russian), "ru", "русская книга — русский")
}

// MARK: - Многоголосая запись: реплики в кавычках — другим голосом

do {
    /// Как SpokenText: кавычки не читаются, апостроф внутри слова остаётся; starts — место каждого знака в абзаце
    func spoken(_ paragraph: String) -> (units: [UInt16], starts: [Int]) {
        let source = Array(paragraph.utf16)
        let quotes = try! NSRegularExpression(pattern: #"[“”„«»"]|(?<!\p{L})['‘’]|['‘’](?!\p{L})"#)
        let removed = Set(quotes.matches(in: paragraph, range: NSRange(location: 0, length: source.count)).map(\.range.location))
        var units: [UInt16] = []
        var starts: [Int] = []
        for (index, unit) in source.enumerated() where !removed.contains(index) {
            units.append(unit)
            starts.append(index)
        }
        return (units, starts)
    }
    /// Абзац — куски «Р: реплика» и «А: слова автора»
    func voiced(_ paragraph: String, style: DialogueSpans.Style? = nil) -> [String] {
        let spans = DialogueSpans.ranges(in: paragraph, style: style ?? DialogueSpans.style(of: [paragraph]))
        let text = spoken(paragraph)
        return DialogueSpans.parts(units: text.units, starts: text.starts, spans: spans).map { part in
            (part.span != nil ? "Р: " : "А: ") + String(utf16CodeUnits: Array(text.units[part.range]), count: part.range.count)
        }
    }
    /// Номера реплик у кусков абзаца (nil — слова автора) — по ним разметка говорящих находит голос героя
    func quoteNumbers(_ paragraph: String) -> [Int?] {
        let spans = DialogueSpans.ranges(in: paragraph, style: .double)
        let text = spoken(paragraph)
        return DialogueSpans.parts(units: text.units, starts: text.starts, spans: spans).map(\.span)
    }

    expectEqual(quoteNumbers("“My dear Mr. Bennet,” replied his wife, “how can you be so tiresome?”"), [0, nil, 1],
                "реплика разорвана словами автора — номера 0 и 1")
    expectEqual(quoteNumbers("“Yes.” “No.”"), [0, 1], "две реплики подряд — разные номера")
    expectEqual(DialogueSpans.letters("“My dear Mr. Bennet,”"), "mydearmrbennet", "сверка реплики с разметкой — только буквы")

    expectEqual(voiced("“I’m tired,” said Harry. “Let’s go home.”"), ["Р: I’m tired,", "А: said Harry.", "Р: Let’s go home."],
                "реплика — слова автора — реплика, апостроф внутри слова не мешает")
    expectEqual(voiced("\"Run!\" he shouted. \"Now!\""), ["Р: Run!", "А: he shouted.", "Р: Now!"], "прямые кавычки \"…\"")
    expectEqual(voiced("‘Come here’, she said. ‘Don’t be silly.’"), ["Р: Come here", "А: she said.", "Р: Don’t be silly."],
                "британские ‘…’: запятая после кавычки не начинает слова автора, don’t — не конец реплики")
    expectEqual(voiced("‘I saw ’em at the inn,’ he said.", style: .single), ["Р: I saw em at the inn,", "А: he said."],
                "’em внутри реплики её не закрывает")
    expectEqual(voiced("‘He said “stop” to me,’ she whispered.", style: .single), ["Р: He said stop to me,", "А: she whispered."],
                "кавычки внутри британской реплики — та же реплика")
    expectEqual(voiced("She called out, “Wait for me!”"), ["А: She called out,", "Р: Wait for me!"], "реплика после запятой")
    expectEqual(voiced("“It was a long night. We walked for hours"), ["Р: It was a long night. We walked for hours"],
                "кавычка не закрыта — реплика до конца абзаца (речь в несколько абзацев)")
    expect(DialogueSpans.ranges(in: "The so-called “expert” left early.", style: .double).isEmpty,
           "короткие кавычки посреди фразы — не реплика (so-called “expert”)")
    expect(DialogueSpans.ranges(in: "She read “The Raven” aloud.", style: .double).isEmpty, "название в кавычках — не реплика")
    expect(DialogueSpans.ranges(in: "He didn’t know. It was ’em again, the boys’ dogs.", style: .single).isEmpty,
           "апострофы без реплик — ничего не найдено")
    expectEqual(voiced("No dialogue here at all."), ["А: No dialogue here at all."], "без кавычек — весь абзац рассказчику")
    expectEqual(DialogueSpans.style(of: ["“Hello,” he said.", "“Yes.”", "It’s fine."]), .double, "глава с “…” — двойные кавычки")
    expectEqual(DialogueSpans.style(of: ["‘Hello,’ he said.", "‘Yes,’ she said, ‘I know “that”.’", "It’s fine."]), .single,
                "глава с ‘…’ — одинарные кавычки, даже если внутри бывают “…”")
}

// MARK: - Пример из книги: разумный кусок текста вокруг слова (6–25 слов)

do {
    func example(_ paragraph: String, _ word: String, occurrence: Int = 0) -> String {
        var from = paragraph.startIndex
        var found: Range<String.Index>?
        for _ in 0...occurrence {
            found = paragraph.range(of: word, range: from..<paragraph.endIndex)
            if let found { from = found.upperBound }
        }
        guard let found else { return "слово не найдено" }
        return BookExample.make(paragraph: paragraph, word: found)
    }
    func words(_ text: String) -> Int {
        BookExample.wordCount(Substring(text.replacingOccurrences(of: "<b>", with: "").replacingOccurrences(of: "</b>", with: "")))
    }

    // Обычное предложение — целиком, только оно
    let normal = "The night was cold. She opened the old wooden door and stepped into the garden. Nobody saw her."
    expectEqual(example(normal, "wooden"), "She opened the old <b>wooden</b> door and stepped into the garden.",
                "пример: обычное предложение берётся целиком, без соседних")

    // Короткое — с предыдущим предложением
    let short = "“Will you come with me tonight?” He nodded. Then they left."
    expectEqual(example(short, "nodded"), "“Will you come with me tonight?” He <b>nodded</b>.",
                "пример: короткое предложение дополняется предыдущим")
    // Короткое в начале абзаца — со следующим
    let shortFirst = "He nodded. She smiled and walked slowly towards the station."
    expectEqual(example(shortFirst, "nodded"), "He <b>nodded</b>. She smiled and walked slowly towards the station.",
                "пример: короткое первое предложение дополняется следующим")

    // Длинное — по запятым и тире вокруг слова, с «…»
    let long = "It was on the dark side of twilight when we got to Bistritz, which is a very interesting old place, being practically on the frontier — for the Borgo Pass leads from it into Bukovina — it has had a very stormy existence, and it certainly shows marks of it."
    let cut = example(long, "frontier")
    expect(cut.contains("<b>frontier</b>"), "пример: в обрезанном длинном предложении есть слово")
    expect(words(cut) <= BookExample.maxWords && words(cut) >= BookExample.minWords, "пример: длинное обрезано до 6–25 слов (\(words(cut)))")
    expect(cut.hasPrefix("…") && cut.hasSuffix("…"), "пример: обрезка с двух сторон отмечена «…»: \(cut)")
    expect(!cut.hasPrefix("…,") && !cut.contains("— …") && !cut.hasSuffix(",…") && !cut.hasSuffix("—…"),
           "пример: у края обрезки нет запятых и тире: \(cut)")
    expect(cut.contains("practically on the <b>frontier</b>"), "пример: соседние слова части со словом сохранены")

    // Слово в конце длинного предложения: обрезанный кусок — около 15 слов, а не до 25 (весь текст слева)
    let preface = "In the first place, the book (it may be barely necessary to remind the reader) was in its first shape written very early, somewhere about 1796, when Miss Austen was barely twenty-one; though it was revised and finished at Chawton some fifteen years later, and was not published till 1813, only four years before her death. I do not know whether it matters."
    expectEqual(example(preface, "only"), "…and was not published till 1813, <b>only</b> four years before her death.",
                "пример: обрезанный кусок добирается соседними частями только до ~15 слов")
    // Часть со словом совсем короткая, а соседняя длинная — короткую всё же дополняем (до 25)
    let tiny = "Long ago in a small village far away from the sea and the mountains there lived a poor old fisherman with his wife, the cat, and a little dog."
    let t = example(tiny, "cat")
    expect(words(t) >= BookExample.minWords && words(t) <= BookExample.maxWords, "пример: короткая часть дополнена до 6–25 слов (\(words(t))): \(t)")

    // Длинное без запятых — по fallbackSide слов с каждой стороны
    let noCommas = (1...40).map { "w\($0)" }.joined(separator: " ") + " target " + (41...80).map { "w\($0)" }.joined(separator: " ") + "."
    let window = example(noCommas, "target")
    expectEqual(words(window), 2 * BookExample.fallbackSide + 1, "пример: без запятых — по \(BookExample.fallbackSide) слов с каждой стороны")
    expect(window.hasPrefix("…w34 ") && window.hasSuffix("w47…"), "пример: окно вокруг слова: \(window)")

    // Чистка: мягкие переносы и переводы строк
    let soft = "She was ex\u{00AD}tremely tired after the long\njourney home that night."
    expectEqual(example(soft, "tired"), "She was extremely <b>tired</b> after the long journey home that night.",
                "пример: мягкие переносы и переводы строк убраны")

    // Кавычка без пары после обрезки — убирается
    let quoted = "“I have travelled a great deal, through many strange and distant countries, across deserts and mountains, and I have never once seen anything so beautiful as this quiet valley,” he said."
    let q = example(quoted, "valley")
    expect(!q.contains("“") || q.contains("”"), "пример: открывающая кавычка без пары убрана: \(q)")
    expect(q.contains("<b>valley</b>"), "пример: слово на месте после чистки кавычек")

    // Реплика с тире в начале
    expectEqual(example("— Yes, I remember that old house very well, he answered.", "remember"),
                "Yes, I <b>remember</b> that old house very well, he answered.", "пример: тире реплики в начале убрано")

    // Второе вхождение слова — выделяется именно оно
    let twice = "The dog saw another dog near the river and barked loudly at it."
    expectEqual(example(twice, "dog", occurrence: 1), "The dog saw another <b>dog</b> near the river and barked loudly at it.",
                "пример: выделено именно нажатое вхождение слова")

    // Сокращения «Mr.» и инициалы не делят предложение
    let austen = "“My dear Mr. Bennet,” said his lady to him one day, “have you heard that Netherfield Park is let at last?” Mr. Bennet replied that he had not."
    expectEqual(example(austen, "Netherfield"),
                "“My dear Mr. Bennet,” said his lady to him one day, “have you heard that <b>Netherfield</b> Park is let at last?”",
                "пример: «Mr.» — не конец предложения")
    expectEqual(example(austen, "replied"), "Mr. Bennet <b>replied</b> that he had not.", "пример: предложение после «?» начинается с «Mr.»")
    expectEqual(example("The book was written by J. R. R. Tolkien in England many years ago.", "England"),
                "The book was written by J. R. R. Tolkien in <b>England</b> many years ago.", "пример: инициалы не делят предложение")

    // Фраза из нескольких слов
    expectEqual(example(normal, "stepped into"), "She opened the old wooden door and <b>stepped into</b> the garden.",
                "пример: фраза выделяется целиком")

    // Читатель расширяет пример перед добавлением
    func draft(_ paragraph: String, _ word: String) -> BookExample.Draft? {
        paragraph.range(of: word).flatMap { BookExample.Draft(paragraph: paragraph, word: $0) }
    }
    if var d = draft(preface, "only") {
        expectEqual(d.text, example(preface, "only"), "расширение: начальный вариант — как у автоматического примера")
        expect(!d.isChanged, "расширение: сначала ничего не изменено")
        d.extend(.start)
        expectEqual(d.text, "…though it was revised and finished at Chawton some fifteen years later, and was not published till 1813, <b>only</b> four years before her death.",
                    "расширение: «ещё в начале» — до предыдущей запятой или точки с запятой")
        expect(d.isChanged, "расширение: изменение замечено")
        d.extend(.end)
        expect(d.text.hasSuffix("before her death. I do not know whether it matters."),
               "расширение: «ещё в конце» за концом предложения — следующее предложение, без «…»: \(d.text)")
        expect(!d.canExtend(.end), "расширение: в конце абзаца дальше некуда")
        while d.canExtend(.start) { d.extend(.start) }
        expect(d.text.hasPrefix("In the first place, the book (it may be"), "расширение: до начала абзаца, без «…»: \(d.text.prefix(50))")
        d.reset()
        expectEqual(d.text, example(preface, "only"), "расширение: «Как было» возвращает автоматический вариант")
    } else {
        expect(false, "расширение: черновик примера не создан")
    }
    if var d = draft(normal, "wooden") {
        d.extend(.start)
        expectEqual(d.text, "The night was cold. She opened the old <b>wooden</b> door and stepped into the garden.",
                    "расширение: у целого предложения «ещё в начале» — предыдущее предложение")
        d.extend(.end)
        expect(d.text.hasSuffix("the garden. Nobody saw her."), "расширение: и следующее предложение: \(d.text)")
    }
    if let d = draft("He opened the old wooden door and stepped into the garden.", "wooden") {
        expect(!d.canExtend(.start) && !d.canExtend(.end), "расширение: абзац из одного предложения — расширять некуда")
    }
}

// MARK: - Шаг по предложениям в чтении вслух

do {
    // Абзацы главы: начала предложений; абзац 1 — «* * *» без слов, абзац 3 начинается с кавычки реплики (первое слово на символе 1)
    let starts: [[Int]] = [[0, 20, 45], [], [0], [1, 30]]
    let at: (Int) -> [Int] = { starts.indices.contains($0) ? starts[$0] : [] }
    typealias T = SentenceStep.Target

    expectEqual(SentenceStep.index(in: [0, 20, 45], at: 25), 1, "шаг: символ 25 — во втором предложении")
    expectEqual(SentenceStep.index(in: [1, 30], at: 0), 0, "шаг: до первого слова (кавычка) — первое предложение")
    expect(SentenceStep.index(in: [], at: 0) == nil, "шаг: абзац без слов — предложений нет")

    expectEqual(SentenceStep.next(paragraph: 0, location: 25, paragraphCount: 4, starts: at), T(paragraph: 0, start: 45, offset: 45),
                "шаг вперёд: следующее предложение того же абзаца")
    expectEqual(SentenceStep.next(paragraph: 0, location: 50, paragraphCount: 4, starts: at), T(paragraph: 2, start: 0, offset: 0),
                "шаг вперёд: из последнего предложения — в следующий абзац со словами, «* * *» пропущен")
    expectEqual(SentenceStep.next(paragraph: 2, location: 0, paragraphCount: 4, starts: at), T(paragraph: 3, start: 1, offset: 0),
                "шаг вперёд: реплика — голос с начала абзаца, звук ищется по первому слову")
    expect(SentenceStep.next(paragraph: 3, location: 35, paragraphCount: 4, starts: at) == nil,
           "шаг вперёд: последнее предложение главы — дальше нет (следующая глава)")

    expectEqual(SentenceStep.previous(paragraph: 0, location: 50, starts: at), T(paragraph: 0, start: 20, offset: 20),
                "шаг назад: предыдущее предложение того же абзаца")
    expectEqual(SentenceStep.previous(paragraph: 2, location: 0, starts: at), T(paragraph: 0, start: 45, offset: 45),
                "шаг назад: из первого предложения — последнее предложение прошлого абзаца со словами")
    expectEqual(SentenceStep.previous(paragraph: 0, location: 3, starts: at), T(paragraph: 0, start: 0, offset: 0),
                "шаг назад: первое предложение главы — оно же с начала")

    expectEqual(SentenceStep.back(paragraph: 0, location: 30, elapsed: 3, repeating: false, starts: at), T(paragraph: 0, start: 20, offset: 20),
                "◀: звучит 3 с — то же предложение сначала")
    expectEqual(SentenceStep.back(paragraph: 0, location: 30, elapsed: 1, repeating: false, starts: at), T(paragraph: 0, start: 0, offset: 0),
                "◀: только началось — предыдущее")
    expectEqual(SentenceStep.back(paragraph: 0, location: 30, elapsed: 3, repeating: true, starts: at), T(paragraph: 0, start: 0, offset: 0),
                "◀ при повторе: всегда предыдущее")
    // Длинное предложение голос читает несколькими кусками: второй кусок (символ 30) — то же предложение
    expectEqual(SentenceStep.current(paragraph: 0, location: 30, starts: at), T(paragraph: 0, start: 20, offset: 20),
                "шаг: кусок посреди длинного предложения — начало предложения")
}

// MARK: - Выгрузка своих слов: таблица CSV и файл для Anki

do {
    let wooden = WordExport.Row(word: "wooden", translation: "деревянный", transcription: "ˈwʊdn", partOfSpeech: "прил.",
                                example: "She opened the old <b>wooden</b> door; \"Come in,\" she said.",
                                exampleSource: "Pride and Prejudice", level: "B1", status: "Учу", lists: ["Pride and Prejudice", "Скан 1"])
    let plainRow = WordExport.Row(word: "cat", translation: "кошка", transcription: "", partOfSpeech: "", example: "",
                                  exampleSource: "", level: "A1", status: "Новое", lists: [])

    expectEqual(WordExport.csvField("кошка"), "кошка", "CSV: простое поле без кавычек")
    expectEqual(WordExport.csvField("лук; репчатый"), "\"лук; репчатый\"", "CSV: точка с запятой — поле в кавычках")
    expectEqual(WordExport.csvField("лук, репчатый"), "\"лук, репчатый\"", "CSV: запятая — тоже в кавычках (для Numbers)")
    expectEqual(WordExport.csvField("say \"hi\""), "\"say \"\"hi\"\"\"", "CSV: кавычки внутри удваиваются")
    expectEqual(WordExport.csvField("две\nстроки"), "\"две\nстроки\"", "CSV: перенос строки — в кавычках")

    let csv = WordExport.csv([wooden, plainRow])
    let csvLines = csv.components(separatedBy: "\r\n")
    expectEqual(csvLines.first, "Слово;Перевод;Транскрипция;Часть речи;Пример;Откуда пример;Уровень;Состояние;Словари", "CSV: заголовок")
    expectEqual(csvLines[1], "wooden;деревянный;ˈwʊdn;прил.;\"She opened the old wooden door; \"\"Come in,\"\" she said.\";Pride and Prejudice;B1;Учу;\"Pride and Prejudice; Скан 1\"",
                "CSV: строка слова — пример без <b>, кавычки удвоены, словари через «; »")
    expectEqual(csvLines[2], "cat;кошка;;;;;A1;Новое;", "CSV: пустые поля остаются пустыми")
    expectEqual(csvLines.count, 4, "CSV: строки заканчиваются переводом строки")
    let csvData = WordExport.data([plainRow], format: .csv)
    expect(csvData.starts(with: [0xEF, 0xBB, 0xBF]), "CSV: в начале файла метка UTF-8 для Excel")

    let anki = WordExport.anki([wooden, plainRow])
    let ankiLines = anki.components(separatedBy: "\n")
    expectEqual(Array(ankiLines.prefix(4)), ["#separator:tab", "#html:true", "#deck:LexiStream", "#tags column:3"], "Anki: строки-настройки")
    let fields = ankiLines[4].components(separatedBy: "\t")
    expectEqual(fields.count, 3, "Anki: в строке три поля через табуляцию")
    expectEqual(fields.first, "\"wooden\"", "Anki: лицевая сторона — слово")
    expect(fields[1].contains("<b>wooden</b>") && fields[1].contains("деревянный") && fields[1].contains("/ˈwʊdn/ · прил."),
           "Anki: обратная — перевод, транскрипция, пример со словом жирным: \(fields[1])")
    expect(fields[1].contains("\"\"Come in,\"\""), "Anki: кавычки в примере удвоены")
    expect(fields[1].contains("— Pride and Prejudice"), "Anki: под примером — книга")
    expectEqual(fields[2], "\"LexiStream B1 учу\"", "Anki: метки — приложение, уровень, состояние")
    expectEqual(WordExport.ankiBack(plainRow), "кошка", "Anki: без транскрипции и примера — только перевод")
    expectEqual(WordExport.ankiField("a\tb\nc"), "\"a b c\"", "Anki: табуляция и перенос внутри поля — пробелы")
    expectEqual(WordExport.exampleHTML("x < y & <b>z</b>"), "x &lt; y &amp; <b>z</b>", "Anki: знаки HTML обезврежены, <b> оставлен")
    expectEqual(WordExport.ankiTags(WordExport.Row(word: "a", translation: "", transcription: "", partOfSpeech: "", example: "",
                                                   exampleSource: "", level: "", status: "Знаю", lists: [])),
                "LexiStream знаю", "Anki: пустой уровень не даёт лишнего пробела")

    var parts = DateComponents()
    parts.year = 2026; parts.month = 12; parts.day = 4; parts.hour = 23; parts.minute = 30
    let lateEvening = Calendar.current.date(from: parts)!
    expectEqual(WordExport.fileName(format: .csv, date: lateEvening), "LexiStream-слова-2026-12-04.csv", "файл: дата по местному времени")
    expectEqual(WordExport.fileName(format: .anki, date: lateEvening), "LexiStream-Anki-2026-12-04.txt", "файл: для Anki — .txt")
}

// MARK: - Абзацы открытой страницы (их красят первыми)

do {
    let lengths = Array(repeating: 300, count: 20)
    expectEqual(PageSegments.visibleParagraphs(lengths: lengths, from: 10, atEnd: false), 6..<14, "страница: по 4 абзаца назад и вперёд")
    expectEqual(PageSegments.visibleParagraphs(lengths: lengths, from: 0, atEnd: false), 0..<4, "начало главы: назад брать нечего")
    expectEqual(PageSegments.visibleParagraphs(lengths: lengths, from: 19, atEnd: false), 15..<20, "последний абзац: до конца главы")
    expectEqual(PageSegments.visibleParagraphs(lengths: lengths, from: 50, atEnd: false), 15..<20, "место за концом главы — как последний абзац")
    expectEqual(PageSegments.visibleParagraphs(lengths: lengths, from: 0, atEnd: true), 12..<20, "открыли с конца: две страницы конца главы")
    expectEqual(PageSegments.visibleParagraphs(lengths: [5000, 10, 10], from: 0, atEnd: false), 0..<1, "длинный абзац — он один")
    expectEqual(PageSegments.visibleParagraphs(lengths: [], from: 3, atEnd: false), 0..<0, "пустая глава")
}

// MARK: - Кэш каталога (поиск Gutenberg, LibriVox)

do {
    let folder = FileManager.default.temporaryDirectory.appending(path: "catalog-cache-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    struct Offline: Error {}
    final class Calls: @unchecked Sendable { var count = 0 }
    let calls = Calls()

    expect(CatalogCache.read("q", in: folder) == nil, "кэш: пусто — nil")
    let first = try? await CatalogCache.fetch("q", in: folder) { calls.count += 1; return Data("v1".utf8) }
    expectEqual(first.map { String(decoding: $0, as: UTF8.self) }, "v1", "кэш: первый раз — из сети")
    let second = try? await CatalogCache.fetch("q", in: folder) { calls.count += 1; return Data("v2".utf8) }
    expectEqual(second.map { String(decoding: $0, as: UTF8.self) }, "v1", "кэш: свежий ответ — без сети")
    expectEqual(calls.count, 1, "кэш: в сеть ходили один раз")

    // Состарить сохранённое на двое суток
    let old = Date().addingTimeInterval(-2 * 24 * 60 * 60)
    try? FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: CatalogCache.file("q", in: folder).path)
    let offline = try? await CatalogCache.fetch("q", in: folder) { throw Offline() }
    expectEqual(offline.map { String(decoding: $0, as: UTF8.self) }, "v1", "кэш: старый ответ, сеть не ответила — отдаём старый")
    let refreshed = try? await CatalogCache.fetch("q", in: folder) { Data("v3".utf8) }
    expectEqual(refreshed.map { String(decoding: $0, as: UTF8.self) }, "v3", "кэш: старый ответ, сеть ответила — новый")
    expect((CatalogCache.read("q", in: folder)?.age ?? .infinity) < 60, "кэш: новый ответ сохранён свежим")

    var failed = false
    do { _ = try await CatalogCache.fetch("other", in: folder) { throw Offline() } } catch { failed = true }
    expect(failed, "кэш: нет сохранённого и нет сети — ошибка, а не пустой ответ")
}

// MARK: - Уровень книги

do {
    // База из CSV: столбцы по заголовку, у слова несколько строк — самый простой уровень, выражения пропускаем
    let csv = #"""
    Word,PoS,IPA,Translation,Example,Level,Topic,Tags
    cat,noun,kæt,"кот, кошка",The <b>cat</b> sleeps.,B2,Animals,
    cat,noun,kæt,кошка,A <b>cat</b>.,A1,Animals,
    look after,verb,lʊk,присматривать,<b>Look after</b> him.,A2,Verbs,
    run,verb,rʌn,"бегать, ""мчаться""",I <b>run</b>.,A2,Verbs,
    odd,adj,ɒd,странный,An <b>odd</b> day.,C2,Misc,
    """#
    let fromCSV = BookDifficulty.Lexicon(csv: csv)
    expectEqual(fromCSV.count, 2, "уровень: из CSV — cat и run (выражение и уровень C2 не берём)")
    expectEqual(fromCSV.level(of: "cat", lemma: nil), .a1, "уровень: у слова несколько строк — самый простой уровень")
    expectEqual(fromCSV.level(of: "run", lemma: nil), .a2, "уровень: строка с кавычками и запятыми внутри")
    expect(!fromCSV.contains("look after"), "уровень: выражения из нескольких слов не берём")
    expectEqual(BookDifficulty.Lexicon.fields("a,\"b, c\",d"), ["a", "b, c", "d"], "уровень: CSV — запятая в кавычках")
    expectEqual(BookDifficulty.Lexicon.fields("\"x \"\"y\"\"\",z"), ["x \"y\"", "z"], "уровень: CSV — кавычка внутри поля")

    // Формы слов
    let lexicon = BookDifficulty.Lexicon(levels: [
        "the": .a1, "cat": .a1, "sat": .a1, "on": .a1, "mat": .a1, "and": .a1, "dog": .a1, "ran": .a1, "it": .a1, "a": .a1,
        "have": .a1, "do": .a1, "need": .b1, "walk": .a2, "garden": .b1, "thou": .a1,
    ])
    expectEqual(lexicon.level(of: "had", lemma: nil), .a1, "уровень: had → have (неправильная форма)")
    expectEqual(lexicon.level(of: "walked", lemma: nil), .a2, "уровень: walked → walk (окончание)")
    expectEqual(lexicon.level(of: "gardens", lemma: nil), .b1, "уровень: gardens → garden")
    expectEqual(lexicon.level(of: "it's", lemma: nil), .a1, "уровень: it's → it")
    expectEqual(lexicon.level(of: "cat's", lemma: nil), .a1, "уровень: cat's → cat")
    expectEqual(lexicon.level(of: "needn't", lemma: nil), .b1, "уровень: needn't → need")
    expectEqual(lexicon.level(of: "walking", lemma: "walk"), .a2, "уровень: форма от теггера")
    expect(lexicon.level(of: "zorble", lemma: nil) == nil, "уровень: слова нет в базе — нет уровня")

    func book(_ paragraph: String, times: Int) -> [String] { Array(repeating: paragraph, count: times) }
    // Слово из одних букв по номеру: 12 → «zqcf». Буквы без окончаний (s, d, ed, ing…) — выдуманные слова не сводятся друг к другу
    func fake(_ prefix: String, _ number: Int) -> String {
        prefix + String(String(number).map { Array("bcfhkmpqvw")[$0.wholeNumberValue ?? 0] })
    }
    // Каждый абзац — 9 простых слов и одно «новое»; новые идут по кругу из distinct разных слов
    func mixed(_ prefix: String, distinct: Int, paragraphs: Int = 400) -> [String] {
        (0..<paragraphs).map { "The cat sat on the mat and the dog " + fake(prefix, $0 % distinct) + "." }
    }

    // Все слова простые → A1
    let easy = BookDifficulty.analyze(paragraphs: book("The cat sat on the mat and the dog ran.", times: 40), lexicon: lexicon, lemmatize: false)
    expectEqual(easy?.label, "A1", "уровень: все слова A1 — книга A1")
    expectEqual(easy?.words, 400, "уровень: посчитаны все 400 слов")
    expectEqual(easy?.newWords.first, 0, "уровень: читателю A1 новых слов нет")
    expectEqual(easy?.isApproximate, true, "уровень: меньше 3000 слов — оценка примерная")
    expectEqual(easy?.approximateReason, "текст короткий", "уровень: пояснение — текст короткий")

    // На каждые 1000 слов — 100 разных слов A2 → читателю A1 многовато, читателю A2 новых нет → A2
    var withA2 = [String: BookDifficulty.Level]()
    for number in 0..<100 { withA2[fake("zq", number)] = .a2 }
    let lexiconA2 = BookDifficulty.Lexicon(levels: withA2.merging(["the": .a1, "cat": .a1, "sat": .a1, "on": .a1, "mat": .a1, "and": .a1, "dog": .a1, "ran": .a1]) { $1 })
    let middle = BookDifficulty.analyze(paragraphs: mixed("zq", distinct: 100), lexicon: lexiconA2, lemmatize: false)
    expectEqual(middle?.level, .a2, "уровень: 100 разных слов A2 на 1000 — книга A2")
    expectEqual(middle?.newWords[0], 100, "уровень: читателю A1 — 100 новых слов на 1000")
    expectEqual(middle?.isApproximate, false, "уровень: 4000 слов, не на границе — оценка точная")
    expect(middle?.approximateReason == nil, "уровень: у точной оценки нет пояснения «примерно»")
    expectEqual(middle?.newWordsPerPage(for: .a1), 30, "уровень: 100 на 1000 — 30 новых слов на страницу")
    // Одно и то же слово A2 повторяется — новое одно, книга A1
    let repeated = BookDifficulty.analyze(paragraphs: mixed("zq", distinct: 1), lexicon: lexiconA2, lemmatize: false)
    expectEqual(repeated?.label, "A1", "уровень: повтор одного слова — не много новых слов")
    // 72 разных слова — около порога 70: уровень A2, но примерно
    let border = BookDifficulty.analyze(paragraphs: mixed("zq", distinct: 72), lexicon: lexiconA2, lemmatize: false)
    expectEqual(border?.level, .a2, "уровень: 72 новых слова на 1000 — ещё A2")
    expectEqual(border?.isApproximate, true, "уровень: на границе уровней — оценка примерная")
    expectEqual(border?.approximateReason, "книга на границе двух уровней", "уровень: пояснение — на границе")

    // 100 разных слов не из базы (со строчной) → даже читателю C1 многовато: C2, примерно
    let hard = BookDifficulty.analyze(paragraphs: mixed("zr", distinct: 100), lexicon: lexicon, lemmatize: false)
    expectEqual(hard?.label, "C2", "уровень: много разных слов не из базы — C2")
    expect(abs((hard?.rare ?? 0) - 0.1) < 0.001, "уровень: доля слов не из базы посчитана")
    expectEqual(hard?.isApproximate, true, "уровень: много слов не из базы — оценка примерная")
    expect(hard?.approximateReason?.hasPrefix("много слов") == true, "уровень: пояснение — много слов не из базы")

    // Имена (всегда с большой буквы) не считаются, даже если похожи на слово базы с окончанием (Peter → pet)
    let petLexicon = BookDifficulty.Lexicon(levels: ["pet": .c1, "sat": .a1, "on": .a1, "the": .a1, "mat": .a1, "and": .a1, "dog": .a1, "ran": .a1])
    let names = BookDifficulty.analyze(paragraphs: book("Peter sat on the mat and Zorg ran.", times: 50), lexicon: petLexicon, lemmatize: false)
    expectEqual(names?.words, 300, "уровень: имена героев не посчитаны")
    expectEqual(names?.newWords.first, 0, "уровень: имена не новые слова")

    // Очень длинные предложения → полступени сверху
    let long = Array(repeating: "the cat and the dog", count: 7).joined(separator: " and ") + "."
    let longBook = BookDifficulty.analyze(paragraphs: book(long, times: 20), lexicon: lexicon, lemmatize: false)
    expectEqual(longBook?.label, "A1+", "уровень: очень длинные предложения — «+»")
    expect(longBook?.grammarReasons.isEmpty == false, "уровень: у «+» есть пояснение")
    // Старинный язык, но слов не хватает даже до C1 — «C2» без плюса
    let archaic = BookDifficulty.analyze(paragraphs: mixed("zr", distinct: 100).map { "Thou " + $0 }, lexicon: lexicon, lemmatize: false)
    expectEqual(archaic?.label, "C2", "уровень: у C2 «+» нет")
    expect(archaic?.grammarReasons.isEmpty == false, "уровень: у C2 причина сложной грамматики сохраняется")

    expect(BookDifficulty.analyze(paragraphs: ["The cat sat."], lexicon: lexicon, lemmatize: false) == nil, "уровень: слишком мало текста — не оцениваем")

    // Предложения: «Mr.» и инициалы не делят
    expectEqual(BookDifficulty.sentences(in: "Mr. Brown met J. Smith. They sat!"), [5, 2], "уровень: Mr. и инициалы не делят предложение")

    // Выборка из толстой книги: 5 кусков из разных мест, заголовки без строчных не берём
    let bigParagraphs = (0..<1000).map { "p\($0) " + Array(repeating: "word", count: 49).joined(separator: " ") }
    let sample = BookDifficulty.sample([BookChapter(title: "1", paragraphs: ["CHAPTER IV"] + bigParagraphs)], limit: 5000)
    let sampleWords = sample.reduce(0) { $0 + $1.split(separator: " ").count }
    expect(sampleWords >= 5000 && sampleWords <= 5250, "уровень: выборка около предела (\(sampleWords))")
    expect(sample.first?.hasPrefix("p50 ") == true, "уровень: первый кусок — с 5% книги")
    expect(sample.contains { $0.hasPrefix("p850 ") }, "уровень: последний кусок — с 85% книги")
    let small = BookDifficulty.sample([BookChapter(title: "1", paragraphs: ["CHAPTER IV", "the cat sat"])])
    expectEqual(small, ["the cat sat"], "уровень: тонкая книга — целиком, без заголовка")

    // Слова выборки сохраняются для личной оценки: 9 простых + 100 разных A2
    expectEqual(middle?.profile.words.count, 107, "для вас: в словаре книги 7 простых и 100 новых слов")
    expectEqual(middle?.profile.text.count, middle?.words, "для вас: текст выборки сохранён целиком (без имён)")

    // Личная оценка: уровень не выбран — не считаем
    let noDictionary = BookWordStatusSnapshot(statuses: [:])
    expect(middle?.personalFit(level: nil, dictionary: noDictionary) == nil, "для вас: без своего уровня — нет оценки")
    // Читатель A1: 100 новых слов на 1000 — «Вызов»; читатель A2 — все слова знакомы, «Легко»
    let forA1 = middle?.personalFit(level: .a1, dictionary: noDictionary)
    expect(abs((forA1?.known ?? 0) - 0.9) < 0.001, "для вас: читателю A1 знакомо 90% слов")
    expectEqual(forA1?.newWords, 100, "для вас: читателю A1 — 100 новых слов на 1000")
    expectEqual(forA1?.verdict, .challenge, "для вас: 100 новых на 1000 — «Вызов»")
    expectEqual(forA1?.newWordsPerPage, 30, "для вас: 30 новых слов на страницу")
    let forA2 = middle?.personalFit(level: .a2, dictionary: noDictionary)
    expectEqual(forA2?.known, 1, "для вас: читателю A2 знакомо всё")
    expectEqual(forA2?.verdict, .easy, "для вас: новых нет — «Легко»")

    // Словарь: 50 слов выучены, 30 — «учу» → новых 20 на 1000, знакомо 95%, учу 3%
    var statuses: [String: BookWordStatus] = [:]
    for number in 0..<50 { statuses[fake("zq", number)] = .learned }
    for number in 50..<80 { statuses[fake("zq", number)] = .learning }
    let withDictionary = middle?.personalFit(level: .a1, dictionary: BookWordStatusSnapshot(statuses: statuses))
    expect(abs((withDictionary?.known ?? 0) - 0.95) < 0.001, "для вас: выученные слова словаря — знакомые")
    expect(abs((withDictionary?.learning ?? 0) - 0.03) < 0.001, "для вас: слова «учу» посчитаны отдельно")
    expectEqual(withDictionary?.newWords, 20, "для вас: «учу» и выученные не новые")
    expectEqual(withDictionary?.verdict, .easy, "для вас: 20 новых на 1000 — «Легко»")

    // Форма слова в книге, словарная форма в словаре: walked ↔ walk
    let walkBook = BookDifficulty.analyze(paragraphs: book("The cat walked on the mat and the dog ran.", times: 40), lexicon: lexicon, lemmatize: false)
    let walkFit = walkBook?.personalFit(level: .a1, dictionary: BookWordStatusSnapshot(statuses: ["walk": .learned]))
    expectEqual(walkFit?.known, 1, "для вас: walked знакомо, если в словаре выучено walk")

    // Оценки по числу новых слов на 1000
    expectEqual(BookPersonalFit.Verdict(newWords: 25), .easy, "для вас: 25 — «Легко»")
    expectEqual(BookPersonalFit.Verdict(newWords: 26), .comfortable, "для вас: 26 — «По силам»")
    expectEqual(BookPersonalFit.Verdict(newWords: 70), .effort, "для вас: 70 — «С небольшим усилием»")
    expectEqual(BookPersonalFit.Verdict(newWords: 71), .challenge, "для вас: 71 — «Вызов»")

    // Хранение: прочитать сохранённое, старые результаты книги убрать
    let folder = FileManager.default.temporaryDirectory.appending(path: "difficulty-\(UUID().uuidString)")
    let id = UUID()
    let oldKey = BookDifficulty.cacheKey(book: id, textSize: 100)
    let newKey = BookDifficulty.cacheKey(book: id, textSize: 200)
    let other = BookDifficulty.cacheKey(book: UUID(), textSize: 100)
    if let easy, let middle {
        BookDifficulty.store(easy, key: oldKey, in: folder)
        BookDifficulty.store(easy, key: other, in: folder)
        expectEqual(BookDifficulty.cached(oldKey, in: folder), easy, "уровень: сохранённое читается")
        BookDifficulty.store(middle, key: newKey, in: folder)
        expect(BookDifficulty.cached(oldKey, in: folder) == nil, "уровень: текст книги поменялся — старый результат убран")
        expectEqual(BookDifficulty.cached(newKey, in: folder), middle, "уровень: новый результат сохранён")
        expect(BookDifficulty.cached(other, in: folder) != nil, "уровень: результат другой книги не тронут")
    } else {
        expect(false, "уровень: тексты для хранения не посчитались")
    }
    try? FileManager.default.removeItem(at: folder)
}

// MARK: - Выражения при нажатии на слово в книге

do {
    let csv = #"""
    Word,PoS,IPA,Translation,Example,Level,Topic,Tags
    give up,phr. v.,ɡɪv ʌp,"сдаваться, бросать",He <b>gave up</b>.,B1,,
    look after,phr. v.,,присматривать,,A2,,
    look forward to,phr. v.,,ждать с нетерпением,,B1,,
    turn off,phr. v.,,выключать,,A2,,
    kind of,phr.,,вроде,,B1,,
    at last,phr.,,наконец,,A2,,
    ice cream,n.,,мороженое,,A1,,
    take off,phr. v.,,снимать,,A2,,
    take off,phr. v.,,взлетать,,B1,,
    run,v.,,бежать,,A1,,
    """#
    let patterns = BookPhrases.patterns(csv: csv)
    expectEqual(patterns.count, 8, "выражения: из CSV только строки из нескольких слов, повтор take off — одно выражение")
    expectEqual(patterns.first?.text ?? "", "give up", "выражения: порядок как в базе")
    expectEqual(BookPhrases.kind(of: "phr. v."), "фразовый глагол", "выражения: вид из базы — фразовый глагол")
    expectEqual(BookPhrases.kind(of: "phr."), "устойчивое выражение", "выражения: вид из базы — устойчивое выражение")
    let index = TextWordExtractor.PhraseIndex(patterns)
    expectEqual(index.count, 8, "выражения: все разобраны на слова")

    /// Выражение базы при нажатии на слово (первое вхождение целым словом) и как оно написано в книге
    func tap(_ word: String, in sentence: String) -> (text: String, surface: String)? {
        guard let range = sentence.range(of: "\\b\(word)\\b", options: .regularExpression),
              let found = TextWordExtractor.phrase(at: range, in: sentence, index: index) else { return nil }
        return (found.phrase.text, String(sentence[found.range]))
    }

    let gaveUp = "At last he gave it up and went home."
    expectEqual(tap("gave", in: gaveUp)?.text ?? "", "give up", "выражения: gave → give up (форма глагола)")
    expectEqual(tap("gave", in: gaveUp)?.surface ?? "", "gave it up", "выражения: в книге — с разрывом «gave it up»")
    expectEqual(tap("up", in: gaveUp)?.text ?? "", "give up", "выражения: нажали частицу up → give up")
    expect(tap("it", in: gaveUp) == nil, "выражения: слово в разрыве (it) в выражение не входит")
    expectEqual(tap("last", in: gaveUp)?.text ?? "", "at last", "выражения: at last в том же предложении")
    expect(tap("went", in: gaveUp) == nil, "выражения: обычное слово — без выражения")
    expectEqual(tap("looked", in: "She looked after her little brother.")?.text ?? "", "look after", "выражения: looked after → look after")
    expectEqual(tap("forward", in: "We are looking forward to the holidays.")?.text ?? "", "look forward to",
                "выражения: длинное выражение раньше короткого")
    expectEqual(tap("turn", in: "Please turn the light off.")?.text ?? "", "turn off", "выражения: частица оторвана — turn the light off")
    expect(tap("gave", in: "He gave me a book.") == nil, "выражения: gave без up — просто «давать»")
    expectEqual(tap("cream", in: "The children ate ice cream.")?.text ?? "", "ice cream", "выражения: составное слово ice cream")
    expectEqual(tap("kind", in: "I kind of liked it.")?.text ?? "", "kind of", "выражения: kind of — «вроде»")
    expect(tap("kind", in: "It was a kind of fish.") == nil, "выражения: a kind of fish — «вид», не «вроде»")
    expect(tap("kinds", in: "There were all kinds of birds.") == nil, "выражения: all kinds of — «виды», не «вроде»")

    // Выделили фразу: выражение базы целиком внутри выделенного
    let selected = gaveUp.range(of: "he gave it up and")!
    expectEqual(TextWordExtractor.phrases(within: selected, in: gaveUp, index: index).map(\.phrase.text), ["give up"],
                "выражения: в выделенном «he gave it up and» — give up")
    let partial = gaveUp.range(of: "he gave")!
    expect(TextWordExtractor.phrases(within: partial, in: gaveUp, index: index).isEmpty, "выражения: выделили «he gave» — выражения нет")

    // Настоящая база: сотни выражений, разбор один раз — быстро
    if let real = try? String(contentsOfFile: "myProject/Resources/words.csv", encoding: .utf8) {
        let all = BookPhrases.patterns(csv: real)
        expect(all.count > 300, "выражения базы: больше 300 (\(all.count))")
        expect(all.contains { $0.text == "give up" && $0.partOfSpeech == "phr. v." }, "выражения базы: give up — фразовый глагол")
        let start = Date()
        let realIndex = TextWordExtractor.PhraseIndex(all)
        let seconds = Date().timeIntervalSince(start)
        expect(realIndex.count == all.count, "выражения базы: все разобраны (\(realIndex.count) из \(all.count))")
        expect(seconds < 3, "выражения базы: разбор за \(String(format: "%.2f", seconds)) с")
        let sentence = "She could not make up her mind whether to stay or go."
        let found = TextWordExtractor.phrase(at: sentence.range(of: "make")!, in: sentence, index: realIndex)
        print("выражения базы: \(all.count), разбор \(String(format: "%.2f", seconds)) с; «make» → \(found?.phrase.text ?? "нет")")
    } else {
        expect(false, "выражения базы: words.csv не прочитан")
    }
}

// MARK: - Озвучка: начатая глава продолжается с того же предложения
do {
    let folder = FileManager.default.temporaryDirectory.appending(path: "draft-test-\(UUID().uuidString)", directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let audio = folder.appending(path: "ch0001.part.pcm"), log = folder.appending(path: "ch0001.part.jsonl")
    let header = AudiobookDraft.Header(paragraphCount: 3, textLength: 120, speed: 1.1, rate: 24_000)
    expect(header.fits(paragraphCount: 3, textLength: 120, speed: 1.1), "те же текст и скорость — начатое подходит")
    expect(!header.fits(paragraphCount: 3, textLength: 120, speed: 1.0), "другая скорость — глава пишется заново")
    expect(!header.fits(paragraphCount: 3, textLength: 121, speed: 1.1), "другой текст — глава пишется заново")
    func entry(_ paragraph: Int, _ piece: Int, start: Int, frames: Int) -> AudiobookDraft.Entry {
        .init(piece: piece, segment: .init(paragraph: paragraph, location: 0, length: 5, start: start, frames: frames,
                                           before: 0, after: 0.3, words: [.init(time: 0, location: 0, length: 5)]))
    }
    func fileSize(_ url: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? -1 }
    do {
        let writer = try AudiobookDraft.start(header, audio: audio, log: log)
        try writer.append([Float](repeating: 0.25, count: 100), entry: entry(0, 0, start: 0, frames: 100))
        try writer.append([Float](repeating: -0.25, count: 50), entry: entry(0, 1, start: 100, frames: 50))
        try writer.append([Float](repeating: 0.5, count: 30), entry: entry(2, 0, start: 150, frames: 30))
        writer.close()
        // Запись оборвалась на середине: в звуке лишние байты, в журнале половина строки
        let audioHandle = try FileHandle(forWritingTo: audio); try audioHandle.seekToEnd()
        try audioHandle.write(contentsOf: Data(repeating: 7, count: 13)); try audioHandle.close()
        let logHandle = try FileHandle(forWritingTo: log); try logHandle.seekToEnd()
        try logHandle.write(contentsOf: Data("{\"piece\":1,\"segm".utf8)); try logHandle.close()
        let draft = AudiobookDraft.resume(audio: audio, log: log, paragraphCount: 3, textLength: 120, speed: 1.1)
        expectEqual(draft?.entries.count, 3, "после обрыва остаются все целые предложения")
        expectEqual(draft?.frames, 180, "записано кадров — сумма целых предложений")
        expectEqual(draft?.next, AudiobookDraft.Place(paragraph: 2, piece: 1), "продолжать — со следующего куска абзаца")
        expectEqual(fileSize(audio), 360, "лишние байты звука обрезаны (180 кадров × 2 байта)")
        expect(draft?.next.passed(paragraph: 1, piece: 5) == true && draft?.next.passed(paragraph: 2, piece: 0) == true
               && draft?.next.passed(paragraph: 2, piece: 1) == false, "записанные куски пропускаются, следующий — нет")
        // Дописали ещё одно предложение после продолжения — журнал читается целиком
        let more = try AudiobookDraft.Writer(audio: audio, log: log)
        try more.append([Float](repeating: 0.1, count: 20), entry: entry(2, 1, start: 180, frames: 20))
        more.close()
        let again = AudiobookDraft.resume(audio: audio, log: log, paragraphCount: 3, textLength: 120, speed: 1.1)
        expectEqual(again?.entries.count, 4, "после продолжения журнал не испорчен обрывком прошлой строки")
        expectEqual(again?.frames, 200, "звук дописан ровно после прошлого")
        // Звук потерялся (меньше, чем в журнале) — остаются только предложения, чей звук целиком на месте
        let cut = try FileHandle(forWritingTo: audio); try cut.truncate(atOffset: 240); try cut.close()
        let short = AudiobookDraft.resume(audio: audio, log: log, paragraphCount: 3, textLength: 120, speed: 1.1)
        expectEqual(short?.entries.count, 1, "без звука предложение не считается записанным")
        expectEqual(fileSize(audio), 200, "звук обрезан до последнего целого предложения")
        // Сменили скорость — начатое удаляется
        expect(AudiobookDraft.resume(audio: audio, log: log, paragraphCount: 3, textLength: 120, speed: 1.0) == nil, "другая скорость — начатого нет")
        expect(!FileManager.default.fileExists(atPath: log.path) && !FileManager.default.fileExists(atPath: audio.path), "неподходящее начатое удалено")
        expect(AudiobookDraft.resume(audio: audio, log: log, paragraphCount: 3, textLength: 120, speed: 1.1) == nil, "нет файлов — начатого нет")
    } catch { expect(false, "файлы начатой главы: \(error)") }
    // 16 бит: за пределами −1…1 обрезается, не падает
    let pcm = AudiobookDraft.pcm([2, -2, 0.5, .nan])
    let values = (0..<4).map { index in pcm.withUnsafeBytes { Int16(littleEndian: $0.loadUnaligned(fromByteOffset: index * 2, as: Int16.self)) } }
    expectEqual(values, [32767, -32767, 16384, 32767], "звук в 16 бит с обрезкой")
    // Сжатие в AAC: длина та же, звук на своих кадрах (по ним читалка находит предложения)
    do {
        let rate = 24_000.0, count = 36_000
        let tone = (0..<count).map { Float(sin(2 * Double.pi * 440 * Double($0) / rate) * 0.5) }
        try AudiobookDraft.pcm(tone).write(to: audio)
        let m4a = folder.appending(path: "ch0001.m4a")
        try AudiobookDraft.encode(pcm: audio, rate: rate, bitRate: 48_000, to: m4a)
        let file = try AVAudioFile(forReading: m4a)
        expectEqual(Int(file.length), count, "в AAC столько же кадров, сколько записано")
        let start = 12_000, frames = 480
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames))!
        file.framePosition = AVAudioFramePosition(start)
        try file.read(into: buffer, frameCount: AVAudioFrameCount(frames))
        let read = UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))
        let error = zip(read, tone[start..<(start + frames)]).map { abs($0 - $1) }.max() ?? 1
        expect(Int(buffer.frameLength) == frames && error < 0.1, "звук в AAC не сдвинут по кадрам (отклонение \(error))")
    } catch { expect(false, "сжатие в AAC: \(error)") }
}

// MARK: - Запись озвучки: предложения одного говорящего — одним куском, звук режется обратно
do {
    // Группы: подряд один говорящий и не длиннее предела (через пробел)
    let items: [(length: Int, speaker: String)] = [(8, "a"), (8, "a"), (16, "a"), (30, "b"), (10, "a")]
    expectEqual(SpeechCut.groups(items, limit: 150), [0..<3, 3..<4, 4..<5], "«Oh dear! Oh dear! I shall be late!» — одним куском, смена голоса — новый")
    expectEqual(SpeechCut.groups(items, limit: 20), [0..<2, 2..<3, 3..<4, 4..<5], "предел длины: 8 + 1 + 8 = 17 вместе, 16 уже отдельно")
    expectEqual(SpeechCut.groups([(200, "a")], limit: 150), [0..<1], "один длинный кусок — сам по себе")
    expectEqual(SpeechCut.wordCount("\u{201C}Oh dear!\u{201D}"), 2, "слова: кавычки и знаки не считаются")
    expectEqual(SpeechCut.wordCount("don\u{2019}t well-known 42"), 3, "слова: апостроф и дефис внутри, число")
    expect(SpeechCut.wordStarts([0.1, 0.3, 1.0], wordCounts: [2, 1])! == [[0.1, 0.3], [1.0]], "начала слов — по предложениям")
    expect(SpeechCut.wordStarts([0.1, 0.3], wordCounts: [2, 1]) == nil, "слов у модели меньше — по длине текста")
    expect(SpeechCut.wordStarts([0.1], wordCounts: [1, 0]) == nil, "предложение без слов — по длине текста")
    // Звук 1000 кадров/с: слова 0,10–0,30 и 0,32–0,60, тишина, слово 1,00–1,30, тишина до 1,50
    let rate = 1000.0
    var samples = [Float](repeating: 0, count: 1500)
    for range in [100..<300, 320..<600, 1000..<1300] { for index in range { samples[index] = index % 2 == 0 ? 0.2 : -0.2 } }
    let ranges = SpeechCut.bounds(samples, rate: rate, words: [[0.10, 0.32], [1.00]], weights: [10, 5])
    expectEqual(ranges.count, 2, "два предложения — два куска")
    expect(ranges[0].lowerBound == 0 && ranges[1].upperBound == 1500 && ranges[0].upperBound == ranges[1].lowerBound, "куски подряд, весь звук")
    expect((600...1000).contains(ranges[0].upperBound), "граница — в тишине между словами: \(ranges[0].upperBound)")
    // Тишина по краям: до речи 0,05 с, после — 0,15 с; внутри группы края не трогаются
    let first = SpeechCut.trimmed(ranges[0], in: samples, rate: rate, lead: true, tail: false)
    expect(abs(first.lowerBound - 50) <= 5 && first.upperBound == ranges[0].upperBound, "начало: 0,05 с до речи (\(first))")
    let last = SpeechCut.trimmed(ranges[1], in: samples, rate: rate, lead: false, tail: true)
    expect(last.lowerBound == ranges[1].lowerBound && abs(last.upperBound - 1450) <= 10, "конец: 0,15 с после речи (\(last))")
    let quiet = [Float](repeating: 0, count: 300)
    expectEqual(SpeechCut.trimmed(0..<300, in: quiet, rate: rate, lead: true, tail: true), 0..<300, "без речи — кусок как есть")
    // Слова не совпали — по длине текста, всё равно весь звук подряд
    let fallback = SpeechCut.bounds(samples, rate: rate, words: nil, weights: [10, 5])
    expect(fallback.count == 2 && fallback[0].lowerBound == 0 && fallback[1].upperBound == 1500
           && fallback[0].upperBound == fallback[1].lowerBound, "по длине текста: два куска подряд")
    // Целиком (запись и чтение вслух): «Oh dear!» + «Run.» одним вызовом → два куска, слова от начала своего куска
    let cut = SpeechCut.pieces(samples, rate: rate, words: [0.10, 0.32, 1.00], texts: ["Oh dear!", "Run."])
    expectEqual(cut.count, 2, "pieces: два предложения — два куска")
    expect(cut[0].starts.map { zip($0, [0.05, 0.27]).allSatisfy { abs($0 - $1) < 0.002 } } ?? false,
           "pieces: слова первого — от его начала (0,05 с тишины перед речью): \(String(describing: cut[0].starts))")
    let secondStart = 1.0 - Double(ranges[0].upperBound) / rate
    expect(cut[1].starts.map { abs($0[0] - secondStart) < 0.002 } ?? false, "pieces: слово второго — от его начала")
    expect(abs(cut[1].samples.count - (1450 - ranges[0].upperBound)) <= 10, "pieces: хвост второго — 0,15 с после речи")
    let swallowed = SpeechCut.pieces(samples, rate: rate, words: [0.10, 0.32, 1.48], texts: ["Oh dear!", "Run."])
    expect(swallowed[1].starts.map { $0[0] <= Double(swallowed[1].samples.count) / rate } ?? false,
           "pieces: слово после конца звука — не дальше конца куска")
    let noWords = SpeechCut.pieces(samples, rate: rate, words: nil, texts: ["Oh dear!", "Run."])
    expect(noWords.count == 2 && noWords.allSatisfy { $0.starts == nil }, "pieces: без слов модели — по длине текста, без времени слов")
    // Лишний звук перед первым словом («he said Alice»): всплеск 0,05–0,13 с, тишина, слово с 0,20 (модель: 0,25)
    var burst = [Float](repeating: 0, count: 700)
    for range in [50..<130, 200..<500] { for index in range { burst[index] = index % 2 == 0 ? 0.2 : -0.2 } }
    var quieted = burst
    SpeechCut.quietOnset(&quieted, rate: rate, firstWord: 0.25)
    expect(quieted[0..<190].allSatisfy { $0 == 0 }, "всплеск перед словом заглушён")
    expect(Array(quieted[200..<500]) == Array(burst[200..<500]), "само слово не тронуто")
    let said = SpeechCut.pieces(burst, rate: rate, words: [0.25], texts: ["Said"])
    expect(said.count == 1 && said[0].samples.prefix(150).allSatisfy { $0 == 0 } && said[0].samples.contains { $0 != 0 },
           "pieces: всплеск в начале куска заглушён, речь осталась")
    // Речь нарастает плавно (тихо 0,03, потом слово) — не трогаем: иначе срезается начало слова («I» → «thy»)
    var gradual = [Float](repeating: 0, count: 600)
    for index in 50..<130 { gradual[index] = index % 2 == 0 ? 0.03 : -0.03 }
    for index in 130..<500 { gradual[index] = index % 2 == 0 ? 0.2 : -0.2 }
    var untouched = gradual
    SpeechCut.quietOnset(&untouched, rate: rate, firstWord: 0.19)
    expect(untouched == gradual, "плавное начало речи — как есть")
    var early = burst
    SpeechCut.quietOnset(&early, rate: rate, firstWord: 0.05)
    expect(early == burst, "слово в самом начале — места для всплеска нет, как есть")
}

// MARK: - Шрифт книги из EPUB: CSS издателя, вшитые файлы, «шифровка» шрифтов
do {
    expectEqual(EPUBDocument.resolve("../Fonts/a.ttf", relativeTo: "OEBPS/Styles/main.css"), "OEBPS/Fonts/a.ttf", "шрифт: путь из CSS с ../")
    expectEqual(EPUBDocument.resolve("a.ttf", relativeTo: "main.css"), "a.ttf", "шрифт: путь рядом с CSS в корне")
    expectEqual(EPUBFonts.firstFamily(" \"Charis SIL\", Georgia, serif"), "Charis SIL", "шрифт: первое имя из списка")
    expectEqual(EPUBFonts.firstFamily("serif"), nil, "шрифт: общее имя (serif) — не шрифт книги")
    expectEqual(EPUBFonts.mainFamily(css: ["body { font-family: Georgia } p { font-family: 'Book Font' } h1 { font-family: Title }"],
                                     bodyClasses: [], paragraphClasses: []), "Book Font", "шрифт: правило для p важнее body, заголовки не в счёт")
    expectEqual(EPUBFonts.mainFamily(css: [".calibre { font-family: \"Charis\" } .title { font-family: Fancy }"],
                                     bodyClasses: ["calibre"], paragraphClasses: []), "Charis", "шрифт: класс у <body> (Calibre)")
    expectEqual(EPUBFonts.mainFamily(css: ["p:first-child { font-family: Drop } div.x span { font-family: Other }"],
                                     bodyClasses: [], paragraphClasses: []), nil, "шрифт: буквица и чужие блоки — не основной текст")
    expectEqual(EPUBFonts.fontFaces(in: "/* c */ @font-face { font-family: \"Book Font\"; src: url(../Fonts/b.otf) format('opentype'); }"),
                [EPUBFonts.FontFace(family: "Book Font", urls: ["../Fonts/b.otf"])], "шрифт: @font-face — имя и файл")

    let fontPath = "/System/Library/Fonts/Supplemental/Georgia.ttf"
    if let font = FileManager.default.contents(atPath: fontPath) {
        let identifier = "urn:uuid:12345678-90ab-cdef-1234-567890abcdef"
        let idpf = EPUBFonts.deobfuscated(font, algorithm: .idpf, identifier: identifier)!
        let adobe = EPUBFonts.deobfuscated(font, algorithm: .adobe, identifier: identifier)!
        expect(idpf != font && EPUBFonts.deobfuscated(idpf, algorithm: .idpf, identifier: " " + identifier + "\n") == font,
               "шрифт: IDPF-«шифровка» снимается тем же ключом (пробелы в номере не считаются)")
        expect(adobe != font && EPUBFonts.deobfuscated(adobe, algorithm: .adobe, identifier: identifier) == font, "шрифт: Adobe-«шифровка» снимается")
        expect(!EPUBFonts.isFont(idpf) && EPUBFonts.isFont(font), "шрифт: «зашифрованный» файл — не шрифт, расшифрованный — шрифт")

        func epub(font file: Data, encrypted: Bool) -> Data {
            let container = #"<container><rootfiles><rootfile full-path="OEBPS/content.opf"/></rootfiles></container>"#
            let opf = """
            <package unique-identifier="BookId"><metadata><dc:title>Fonts</dc:title>\
            <dc:identifier id="isbn">978</dc:identifier><dc:identifier id="BookId">\(identifier)</dc:identifier></metadata>
            <manifest><item id="c1" href="Text/ch1.xhtml"/></manifest><spine><itemref idref="c1"/></spine></package>
            """
            let css = "@font-face { font-family: 'Book Serif'; src: url(\"../Fonts/serif.ttf\"); } p.text { font-family: 'Book Serif', serif; }"
            let html = #"<html><head><link rel="stylesheet" href="../Styles/main.css"/></head><body><h1>One</h1><p class="text">Hello there, reader.</p></body></html>"#
            let encryption = #"<encryption><EncryptedData><EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/><CipherData><CipherReference URI="OEBPS/Fonts/serif.ttf"/></CipherData></EncryptedData></encryption>"#
            var files: [(name: String, data: Data)] = [("META-INF/container.xml", Data(container.utf8)), ("OEBPS/content.opf", Data(opf.utf8)),
                                                       ("OEBPS/Styles/main.css", Data(css.utf8)), ("OEBPS/Text/ch1.xhtml", Data(html.utf8)),
                                                       ("OEBPS/Fonts/serif.ttf", file)]
            if encrypted { files.append(("META-INF/encryption.xml", Data(encryption.utf8))) }
            return makeZip(files)
        }
        let plain = try BookParser.parseEPUB(epub(font: font, encrypted: false), fallbackTitle: "x")
        expectEqual(plain.font?.family, "Book Serif", "шрифт: EPUB — имя основного шрифта")
        expect(plain.font?.files.count == 1 && plain.font?.files.first?.data == font, "шрифт: EPUB — вшитый файл взят")
        let obfuscated = try BookParser.parseEPUB(epub(font: idpf, encrypted: true), fallbackTitle: "x")
        expect(obfuscated.font?.files.first?.data == font, "шрифт: EPUB — «зашифрованный» файл расшифрован по номеру книги")
        let broken = try BookParser.parseEPUB(epub(font: idpf, encrypted: false), fallbackTitle: "x")
        expect(broken.font?.family == "Book Serif" && broken.font?.files.isEmpty == true, "шрифт: нечитаемый файл пропущен, имя осталось")
    } else {
        print("  (шрифт Georgia на Mac не найден — проверки EPUB со шрифтом пропущены)")
    }
} catch {
    expect(false, "шрифт: EPUB не разобрался — \(error)")
}

// MARK: - Сведения о книге (BookMetadata, окно «Изменить книгу»)

expectEqual(BookMetadata.isbn(from: "urn:isbn:978-0-14-143951-8") ?? "", "9780141439518", "isbn: из urn с дефисами")
expectEqual(BookMetadata.isbn(from: "ISBN 0141439513") ?? "", "0141439513", "isbn: десять цифр")
expect(BookMetadata.isbn(from: "1234567890") == nil, "isbn: не сходится контрольная цифра — не ISBN")
expect(BookMetadata.isbn(from: "http://www.gutenberg.org/11") == nil, "isbn: адрес — не ISBN")
expectEqual(BookMetadata.number(from: "2,5") ?? -1, 2.5, "серия: номер с запятой")
expectEqual(BookMetadata.number(from: "#3") ?? -1, 3, "серия: номер с решёткой")
expect(BookMetadata.number(from: "три") == nil, "серия: не число")
expectEqual(BookMetadata.numberText(2), "2", "серия: целый номер без «.0»")
expectEqual(BookMetadata.numberText(2.5), "2.5", "серия: дробный номер")
expectEqual(BookMetadata.date("2008-06-27T00:00:00+00:00"), "2008-06-27", "дата: без времени")
expectEqual(BookMetadata.date("0101-01-01T00:00:00+00:00"), "", "дата: «нет даты» Calibre — пусто")
expectEqual(BookMetadata.subjects(from: "Fantasy, Adventure; fantasy"), ["Fantasy", "Adventure"], "темы: через запятую, без повторов")
expectEqual((try? JSONDecoder().decode(BookMetadata.self, from: Data("{\"series\":\"S\"}".utf8)))?.series ?? "", "S",
            "сведения: копия без части полей читается")

let metadataOPF = """
<package xmlns="http://www.idpf.org/2007/opf" unique-identifier="id" version="3.0">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:opf="http://www.idpf.org/2007/opf">
<dc:title id="t1">Alice's Adventures in Wonderland</dc:title>
<dc:title id="t2">With Illustrations</dc:title>
<meta refines="#t2" property="title-type">subtitle</meta>
<dc:creator>Lewis Carroll</dc:creator>
<dc:identifier id="id">http://www.gutenberg.org/11</dc:identifier>
<dc:identifier opf:scheme="ISBN">978-0-14-143951-8</dc:identifier>
<dc:publisher>Macmillan</dc:publisher>
<dc:date opf:event="modification">2020-01-01</dc:date>
<dc:date opf:event="publication">2008-06-27T00:00:00+00:00</dc:date>
<dc:subject>Fantasy fiction</dc:subject>
<dc:subject>Children's stories</dc:subject>
<dc:subject>fantasy fiction</dc:subject>
<dc:description>&lt;p&gt;Alice falls down a rabbit hole.&lt;/p&gt;&lt;p&gt;Second part.&lt;/p&gt;</dc:description>
<meta name="calibre:series" content="Alice's Adventures"/>
<meta name="calibre:series_index" content="1.0"/>
</metadata></package>
"""
let opfMeta = EPUBDocument.metadata(in: metadataOPF, uniqueIdentifier: "http://www.gutenberg.org/11")
expectEqual(opfMeta.subtitle, "With Illustrations", "epub: подзаголовок EPUB 3")
expectEqual(opfMeta.publisher, "Macmillan", "epub: издатель")
expectEqual(opfMeta.published, "2008-06-27", "epub: дата издания — с пометкой publication, без времени")
expectEqual(opfMeta.isbn, "9780141439518", "epub: ISBN среди номеров")
expectEqual(opfMeta.identifier, "http://www.gutenberg.org/11", "epub: номер книги")
expectEqual(opfMeta.subjects, ["Fantasy fiction", "Children's stories"], "epub: темы без повтора")
expectEqual(opfMeta.summary, "Alice falls down a rabbit hole.\n\nSecond part.", "epub: описание из разметки сущностями")
expectEqual(opfMeta.series, "Alice's Adventures", "epub: серия Calibre с апострофом")
expectEqual(opfMeta.seriesIndex ?? -1, 1, "epub: номер в серии Calibre")

let collectionOPF = """
<package unique-identifier="uid"><metadata>
<dc:identifier id="uid">urn:uuid:0f5c1b4e-1b2a-4c3d-9e8f-0a1b2c3d4e5f</dc:identifier>
<meta property="belongs-to-collection" id="c01">The Chronicles of Narnia</meta>
<meta refines="#c01" property="collection-type">series</meta>
<meta refines="#c01" property="group-position">2</meta>
</metadata></package>
"""
let collectionMeta = EPUBDocument.metadata(in: collectionOPF, uniqueIdentifier: "urn:uuid:0f5c1b4e-1b2a-4c3d-9e8f-0a1b2c3d4e5f")
expectEqual(collectionMeta.series, "The Chronicles of Narnia", "epub: серия EPUB 3")
expectEqual(collectionMeta.seriesIndex ?? -1, 2, "epub: номер в серии EPUB 3")
expectEqual(collectionMeta.identifier, "", "epub: UUID как номер книги не показываем")

let metadataFB2 = """
<?xml version="1.0" encoding="utf-8"?>
<FictionBook><description><title-info>
<genre>child_tale</genre><genre>unknown_code</genre>
<author><first-name>Lewis</first-name><last-name>Carroll</last-name></author>
<book-title>Alice</book-title>
<annotation><p>Первый абзац.</p><p>Второй <emphasis>абзац</emphasis>.</p></annotation>
<keywords>сказка, кролик</keywords>
<date value="1865-11-26">1865</date>
<sequence name="Алиса" number="1"/>
</title-info>
<publish-info><publisher>Азбука</publisher><year>2015</year><isbn>978-0-14-143951-8</isbn></publish-info>
</description><body><section><p>Alice was beginning to get very tired.</p></section></body></FictionBook>
"""
do {
    let book = try BookParser.parseFB2(Data(metadataFB2.utf8), fallbackTitle: "Файл")
    expectEqual(book.metadata.summary, "Первый абзац.\n\nВторой абзац.", "fb2: аннотация")
    expectEqual(book.metadata.subjects, ["Сказки", "сказка", "кролик"], "fb2: жанр названием и ключевые слова")
    expectEqual(book.metadata.series, "Алиса", "fb2: серия")
    expectEqual(book.metadata.seriesIndex ?? -1, 1, "fb2: номер в серии")
    expectEqual(book.metadata.publisher, "Азбука", "fb2: издатель")
    expectEqual(book.metadata.published, "2015", "fb2: год издания")
    expectEqual(book.metadata.isbn, "9780141439518", "fb2: ISBN")
    expectEqual(book.chapters.count, 1, "fb2: аннотация не стала главой")
} catch { failures.append("parseFB2 со сведениями упал: \(error)") }

var metadataEXTH = EXTH()
metadataEXTH.strings[101] = ["Penguin"]
metadataEXTH.strings[103] = ["<p>About &amp; more</p>"]
metadataEXTH.strings[104] = ["0141439513"]
metadataEXTH.strings[105] = ["Fiction; Classics", "Fiction"]
metadataEXTH.strings[106] = ["2003-04-29T00:00:00+00:00"]
let exthMeta = metadataEXTH.metadata
expectEqual(exthMeta.publisher, "Penguin", "mobi: издатель")
expectEqual(exthMeta.summary, "About & more", "mobi: описание без разметки")
expectEqual(exthMeta.isbn, "0141439513", "mobi: ISBN")
expectEqual(exthMeta.subjects, ["Fiction", "Classics"], "mobi: темы")
expectEqual(exthMeta.published, "2003-04-29", "mobi: дата издания")

let comicMeta = ComicBook.metadata("<ComicInfo><Title>The Beginning</Title><Series>Saga</Series><Number>3</Number><Count>54</Count><Publisher>Image</Publisher><Year>2012</Year><Month>5</Month><Genre>Sci-Fi, Fantasy</Genre><Summary>Space opera.</Summary></ComicInfo>")
expectEqual(comicMeta.series, "Saga", "комикс: серия")
expectEqual(comicMeta.seriesIndex ?? -1, 3, "комикс: номер выпуска")
expectEqual(comicMeta.seriesTotal ?? -1, 54, "комикс: всего выпусков")
expectEqual(comicMeta.subtitle, "The Beginning", "комикс: название выпуска — подзаголовок")
expectEqual(comicMeta.published, "2012-05", "комикс: год и месяц")
expectEqual(comicMeta.subjects, ["Sci-Fi", "Fantasy"], "комикс: жанры")

// Open Library: разбор ответов без сети
let olSearch = Data("""
{"docs":[{"key":"/works/OL138052W","title":"Alice's Adventures in Wonderland","author_name":["Lewis Carroll"],"first_publish_year":1865,
"publisher":["Macmillan"],"cover_i":10527843,"cover_edition_key":"OL31754751M"},{"title":"без ключа"}]}
""".utf8)
let olCandidates = OpenLibrary.candidates(from: olSearch, isbn: nil)
expectEqual(olCandidates.count, 1, "open library: запись без ключа пропущена")
expectEqual(olCandidates.first?.year ?? "", "1865", "open library: год")
expectEqual(olCandidates.first?.editionKey ?? "", "OL31754751M", "open library: издание с обложкой")
if let olCandidate = olCandidates.first {
    let olResult = OpenLibrary.result(candidate: olCandidate,
                                      work: ["description": ["type": "/type/text", "value": "A girl falls ([source][1]).\n\n----------\n[1]: https://example.org"],
                                             "subjects": ["Fiction, fantasy, general", "JUVENILE FICTION", "Accessible book", "Alice (Fictitious character)", "nyt:children=2008"]],
                                      edition: ["publishers": ["Macmillan and Co."], "publish_date": "1866", "isbn_13": ["9780141439518"]])
    expectEqual(olResult.metadata.summary, "A girl falls.", "open library: описание без сносок")
    expectEqual(olResult.metadata.subjects, ["Fiction, fantasy, general", "Juvenile fiction"], "open library: темы без служебных")
    expectEqual(olResult.metadata.publisher, "Macmillan and Co.", "open library: издатель издания")
    expectEqual(olResult.metadata.published, "1866", "open library: дата издания")
    expectEqual(olResult.metadata.isbn, "9780141439518", "open library: ISBN издания")
    // Черновик окна «Изменить книгу»: поля под замком поиск не трогает, пустое найденное не стирает вписанное
    let editedBook = Book(ParsedBook(title: "Alice (издание 2)", author: "", cover: nil,
                                     chapters: [BookChapter(title: "I", paragraphs: ["Alice was beginning to get very tired."])]))
    editedBook.metadata = BookMetadata(series: "Alice", seriesIndex: 1, publisher: "Своё издательство")
    expectEqual(editedBook.metadata.series, "Alice", "книга: сведения пишутся в поля и читаются обратно")
    var draft = BookEditDraft(editedBook)
    draft.locked = [.title, .publisher]
    let changed = draft.apply(olResult)
    expectEqual(draft.title, "Alice (издание 2)", "черновик: название под замком осталось")
    expectEqual(draft.publisher, "Своё издательство", "черновик: издатель под замком остался")
    expectEqual(draft.author, "Lewis Carroll", "черновик: автор без замка заполнен")
    expectEqual(changed, [.author, .published, .isbn, .subjects, .summary], "черновик: список изменённых полей")
    expectEqual(draft.metadata.seriesIndex ?? -1, 1, "черновик: серия, которую поиск не знает, осталась")
}
expectEqual(OpenLibrary.searchTitle("Alice (издание 2)"), "Alice", "open library: поиск без «(издание 2)»")
expectEqual(OpenLibrary.searchTitle("Dune: Deluxe Edition"), "Dune", "open library: поиск без подзаголовка")

// MARK: - Фоновые звуки читалки

/// Звук одного вида: громкость по полсекунды и общий пик (первые 3 секунды — нарастание, не считаем)
func ambientWindows(_ kind: AmbientKind, seconds: Int) -> (windows: [Float], peak: Float, finite: Bool) {
    let mixer = AmbientMixer(seed: 2026)
    mixer.setTarget(kind, 1)
    mixer.setMaster(1)
    let rate = Int(AmbientMixer.rate), half = rate / 2
    var left = [Float](repeating: 0, count: half), right = [Float](repeating: 0, count: half)
    var windows: [Float] = [], peak: Float = 0, finite = true
    for index in 0..<(seconds * 2) {
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in mixer.render(frames: half, left: l.baseAddress!, right: r.baseAddress!) }
        }
        guard index >= 6 else { continue }
        var sum: Float = 0
        for sample in 0..<half {
            if !left[sample].isFinite || !right[sample].isFinite { finite = false }
            sum += (left[sample] * left[sample] + right[sample] * right[sample]) / 2
            peak = max(peak, abs(left[sample]), abs(right[sample]))
        }
        windows.append((sum / Float(half)).squareRoot())
    }
    return (windows, peak, finite)
}

for kind in AmbientKind.allCases {
    let (windows, peak, finite) = ambientWindows(kind, seconds: 40)
    let average = windows.reduce(0, +) / Float(windows.count)
    expect(finite, "фоновый звук \(kind.rawValue): без NaN и бесконечностей")
    expect(average > 0.06 && average < 0.25, "фоновый звук \(kind.rawValue): слышно, но не громко (средний уровень \(average))")
    expect(peak <= 1, "фоновый звук \(kind.rawValue): не выходит за пределы (пик \(peak))")
    expect(windows.min() ?? 0 > 0.01, "фоновый звук \(kind.rawValue): не пропадает в тишину")
    if kind == .sea || kind == .wind {
        let sorted = windows.sorted()
        let ratio = sorted[sorted.count * 9 / 10] / max(sorted[sorted.count / 10], 0.0001)
        expect(ratio > 1.8, "фоновый звук \(kind.rawValue): волны и порывы заметно меняют громкость (в \(ratio) раза)")
    }
    if kind == .storm {
        let sorted = windows.sorted()
        let median = sorted[sorted.count / 2]
        // Первый гром — на 8-й секунде, окна считаются с 3-й
        let early = windows.prefix(20).max() ?? 0
        expect(early > median * 1.5, "гроза: первый гром слышен в первые 13 секунд")
    }
}
do {
    // Звук выключили — громкость плавно уходит в ноль, смеситель «молчит»
    let mixer = AmbientMixer(seed: 7)
    mixer.setTarget(.rain, 1)
    mixer.setMaster(1)
    var left = [Float](repeating: 0, count: 4800), right = left
    func run(_ blocks: Int) {
        for _ in 0..<blocks {
            left.withUnsafeMutableBufferPointer { l in
                right.withUnsafeMutableBufferPointer { r in mixer.render(frames: 4800, left: l.baseAddress!, right: r.baseAddress!) }
            }
        }
    }
    run(30)
    expect(!mixer.isSilent, "фоновые звуки: дождь играет")
    mixer.setTarget(.rain, 0)
    run(5)
    expect(!mixer.isSilent, "фоновые звуки: выключенный дождь затихает плавно, а не обрывается")
    run(60)
    expect(mixer.isSilent, "фоновые звуки: через несколько секунд после выключения — тишина")
    expect(left.allSatisfy { $0 == 0 }, "фоновые звуки: в тишине нули")
}
expectEqual(AmbientMixer.softClip(0.5), 0.5, "фоновые звуки: тихое не трогаем")
expect(AmbientMixer.softClip(3) <= 1 && AmbientMixer.softClip(-3) >= -1, "фоновые звуки: громкое скругляется в пределах ±1")

// MARK: - Прозрачность стекла

let glassSteps = (0...10).map { Double($0) / 10 }
let glassAmounts = glassSteps.map { GlassDensity.amount($0, clearest: 0.4, standard: 0.76, densest: 0.97) }
expectEqual(GlassDensity.amount(GlassDensity.standard, clearest: 0.4, standard: 0.76, densest: 0.97), 0.76, "стекло: середина ползунка — как без него")
expect(abs(glassAmounts[0] - 0.4) < 1e-9 && abs(glassAmounts[10] - 0.97) < 1e-9, "стекло: края ползунка — заданные пределы")
expect(zip(glassAmounts, glassAmounts.dropFirst()).allSatisfy { $0 < $1 }, "стекло: правее — всегда плотнее")
expectEqual(glassSteps.map(GlassDensity.snapped), glassSteps, "стекло: деления шкалы не сдвигаются")
expectEqual(GlassDensity.snapped(0.1 + 0.4 + 1e-12), 0.5, "стекло: середина с погрешностью — ровно середина")
expectEqual([-3, 7, Double.nan].map(GlassDensity.snapped), [0, 1, 0.5], "стекло: испорченное значение не выходит за шкалу")

// MARK: - Названия глав из заглавных букв

expectEqual(ChapterTitleCase.readable("PETER BREAKS THROUGH"), "Peter Breaks Through", "заглавные → обычное название")
expectEqual(ChapterTitleCase.readable("THE FLIGHT"), "The Flight", "служебное слово в начале — с большой")
expectEqual(ChapterTitleCase.readable("COME AWAY, COME AWAY!"), "Come Away, Come Away!", "запятая фразу не начинает")
expectEqual(ChapterTitleCase.readable("DO YOU BELIEVE IN FAIRIES?"), "Do You Believe in Fairies?", "служебное слово внутри — с маленькой")
expectEqual(ChapterTitleCase.readable("“HOOK OR ME THIS TIME”"), "“Hook or Me This Time”", "название в кавычках")
expectEqual(ChapterTitleCase.readable("WHAT WE WERE LOOKING FOR"), "What We Were Looking For", "последнее слово — с большой")
expectEqual(ChapterTitleCase.readable("DR. JEKYLL WAS QUITE AT EASE"), "Dr. Jekyll Was Quite at Ease", "Dr. — не конец фразы")
expectEqual(ChapterTitleCase.readable("MR. AND MRS. DARLING"), "Mr. and Mrs. Darling", "Mr. and Mrs.")
expectEqual(ChapterTitleCase.readable("DOWN THE RABBIT-HOLE"), "Down the Rabbit-Hole", "слово через дефис")
expectEqual(ChapterTitleCase.readable("PETER’S “DON’T” AND O’BRIEN"), "Peter’s “Don’t” and O’Brien", "апострофы")
expectEqual(ChapterTitleCase.readable("HENRY VIII AND THE 2ND DAY"), "Henry VIII and the 2nd Day", "римский номер и 2ND")
expectEqual(ChapterTitleCase.readable("PART II. THE LIGHTHOUSE"), "Part II. The Lighthouse", "новая фраза после номера")
expectEqual(ChapterTitleCase.readable("CHAPTER IV: OF MICE"), "Chapter IV: Of Mice", "после двоеточия — с большой")
expectEqual(ChapterTitleCase.readable("BY J. M. BARRIE"), "By J. M. Barrie", "инициалы")
expectEqual(ChapterTitleCase.readable("The Flight"), "The Flight", "обычное название не меняется")
expectEqual(ChapterTitleCase.readable("IV"), "IV", "один номер не меняется")
expectEqual(ChapterTitleCase.readable("I."), "I.", "одна буква не меняется")
expectEqual(ChapterTitleCase.readable("ПРИЕЗД ЧИЧИКОВА"), "ПРИЕЗД ЧИЧИКОВА", "по-русски без имён из текста — как в книге")
expectEqual(ChapterTitleCase.readable("ПРИЕЗД ЧИЧИКОВА В ГОРОД", names: ["чичикова"]), "Приезд Чичикова в город", "по-русски — имена с большой")
do {
    let text = ["Чичиков приехал в город. В Петербурге шёл снег, и Чичикову было скучно.", "Анна вышла. Анны не было дома. Правда ли это?",
                "Правда всегда одна. Он говорил правду.", "Вронский кивнул, и Анатолий вслед за Вронским. Анатолий ушёл. Петербург спал."]
    let names = ChapterTitleCase.names(in: ["ПИСЬМО ИЗ ПЕТЕРБУРГА", "ЧИЧИКОВЫ", "НЕМНОГО ПРАВДЫ О ВРОНСКОМ", "АННЕ — ОТ АНАТОЛИЯ", "СНЕГ", "THE FLIGHT"], paragraphs: text)
    expectEqual(names, ["петербурга", "чичиковы", "вронском", "анне", "анатолия"], "имена в другом падеже; «правды» и «снег» — не имена")
    expectEqual(ChapterTitleCase.readable("НЕМНОГО ПРАВДЫ О ВРОНСКОМ", names: names), "Немного правды о Вронском", "по-русски — имя в другом падеже")
    expectEqual(ChapterTitleCase.names(in: ["THE FLIGHT", "Приезд Чичикова"], paragraphs: text), nil, "имена не нужны — текст не разбираем")
}
do {
    let titles = ["CONTENTS", "Chapter I PETER BREAKS THROUGH", "Chapter II THE SHADOW", "CHAPTER TWENTY-ONE. THE END", "Chapter Twenty-Two"]
    let numbering = ChapterNumbering(titles: titles)
    expectEqual(titles.indices.map { numbering.listTitle(for: $0, title: titles[$0]) },
                ["Contents", "1. Peter Breaks Through", "2. The Shadow", "3. The End", "Глава 4"], "оглавление из заглавных букв — обычным письмом")
    expectEqual(numbering.name(for: 1, title: titles[1]), "Peter Breaks Through", "название главы без номера")
    expectEqual(numbering.name(for: 4, title: titles[4]), "Глава 4", "номер из двух слов — не название")
    expectEqual(ChapterNumbering.cleanTitle("IV. A SCANDAL IN BOHEMIA"), "A Scandal in Bohemia", "номер без слова «Chapter» — не часть названия")
    expectEqual(ChapterNumbering.cleanTitle("1941"), "1941", "год — это название")
    expect(ChapterNumbering.cleanTitle("IV.") == nil, "один римский номер — без названия")
    expectEqual(ChapterNumbering.cleanTitle("Civil. War"), "Civil. War", "слово из букв римских цифр — не номер")
    let russian = [BookChapter(title: "ГЛАВА ПЕРВАЯ. ПРИЕЗД ЧИЧИКОВА", paragraphs: ["Приехал Чичиков.", "Все ждали Чичикова, и Чичикова встретили."])]
    expectEqual(ChapterNumbering(chapters: russian).name(for: 0, title: russian[0].title), "Приезд Чичикова", "имя найдено в тексте книги")
}

// MARK: - Страница книги: место чтения, фраза, время

do {
    let flight = "“Second to the right, and straight on till morning.” That, Peter had told Wendy, was the way to the Neverland; but even birds could not have sighted it with these instructions."
    let book = [
        BookChapter(title: "Contents", paragraphs: ["Contents", "Chapter I PETER BREAKS THROUGH", "Chapter II THE SHADOW"]),
        BookChapter(title: "Chapter I PETER BREAKS THROUGH", paragraphs: ["Chapter I PETER BREAKS THROUGH", "All children, except one, grow up. They soon know that they will grow up.", "Yes.", "No."]),
        BookChapter(title: "Chapter II THE FLIGHT", paragraphs: ["Chapter II", "THE FLIGHT", BookFigure.marker(3), "* * *", flight, "One two three four."]),
    ]
    let outline = BookOutline(book)
    expectEqual(outline.paragraphCount, 13, "страница книги: все абзацы сосчитаны")
    expectEqual(outline.starts, [0, 3, 7], "страница книги: начала глав")
    expectEqual(outline.words(in: 1), 5 + 14 + 1 + 1, "страница книги: слова главы")
    expectEqual(outline.words, book.flatMap(\.paragraphs).reduce(0) { $0 + $1.split(whereSeparator: \.isWhitespace).count }, "страница книги: слов столько же, сколько раньше")
    expectEqual(outline.opening(), "All children, except one, grow up.", "«Начинается так»: без содержания и номера главы")
    expectEqual(outline.name(of: 2), "The Flight", "страница книги: название главы")
    expectEqual(outline.numberText(of: 2), "Глава 2 из 2", "страница книги: содержание главой не считается")
    expect(outline.numberText(of: 0) == nil, "страница книги: у содержания номера нет")
    // Остановились в самом начале главы: заголовок, картинка и звёздочки — не фраза
    expectEqual(outline.phrase(at: 7), flight, "фраза: заголовок, картинка и «* * *» пропущены")
    expectEqual(outline.phrase(at: 5), "Yes.\nNo.", "фраза: короткая реплика — вместе со следующей")
    expect(outline.phrase(at: 13) == nil, "фраза: после последнего абзаца её нет")
    let start = outline.place(at: 7)
    expectEqual(start?.chapter, 2, "место: глава")
    expectEqual(start?.fraction, 0, "место: начало главы")
    expectEqual(start?.chapterWordsLeft, outline.words(in: 2), "место: впереди вся глава")
    let last = outline.place(at: 12)
    expectEqual(last?.wordsLeft, 4, "место: осталось четыре слова")
    expect((last?.fraction ?? 0) > 0.8, "место: глава почти прочитана")
    expectEqual(outline.place(at: 99)?.wordsLeft, 0, "место: номер за концом книги не падает")
    expect(BookOutline([]).place(at: 0) == nil && BookOutline([]).phrase(at: 0) == nil && BookOutline([]).opening() == nil, "пустая книга не падает")
}
do {
    // «The Adventures of Tom Sawyer»: первая реплика из одного слова
    let tom = BookOutline([BookChapter(title: "CHAPTER I", paragraphs: ["CHAPTER I", "“TOM!”", "No answer.", "“TOM!”", "No answer."])])
    expectEqual(tom.opening(), "“TOM!” No answer. “TOM!”", "«Начинается так»: слишком короткая фраза дополняется")
    // Титул без отдельной главы
    let plain = BookOutline([BookChapter(title: "Peter Pan", paragraphs: ["Peter Pan", "by J. M. Barrie", "All children, except one, grow up."])])
    expectEqual(plain.opening(), "All children, except one, grow up.", "«Начинается так»: название и автор пропущены")
}
expectEqual(BookTime.text(minutes: 163), "2 ч 43 мин", "время: часы и минуты")
expectEqual(BookTime.text(minutes: 120), "2 ч", "время: ровно часы")
expectEqual(BookTime.text(minutes: 0.2), "1 мин", "время: меньше минуты")
expectEqual((BookTime.listening(characters: 14 * 60 * 30, speed: 0.75)).rounded(), 40, "слушать: 30 минут на 0,75× — это 40")
do {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
    let russian = Locale(identifier: "ru_RU")
    func day(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
    /// Пробел перед «г.» бывает неразрывным
    func text(_ date: Date, now: Date) -> String {
        BookTime.date(date, now: now, calendar: calendar, locale: russian).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    expectEqual(text(day(2026, 12, 27, 21, 5), now: day(2026, 12, 27, 23, 50)), "сегодня, 21:05", "дата: сегодня")
    let night = day(2026, 12, 27, 0, 30)
    expectEqual(text(day(2026, 12, 26, 22, 40), now: night), "вчера, 22:40", "дата: вчера, хотя прошло меньше двух часов")
    expectEqual(text(day(2026, 12, 12, 9, 0), now: night), "12 декабря", "дата: этот год")
    expectEqual(text(day(2025, 12, 12, 9, 0), now: night), "12 декабря 2025 г.", "дата: прошлый год")
}
expectEqual([1, 2, 5, 11, 21].map(BookCounts.chapters), ["1 глава", "2 главы", "5 глав", "11 глав", "21 глава"], "числа: главы")
expectEqual([1, 3, 9].map(BookCounts.marks), ["1 пометка", "3 пометки", "9 пометок"], "числа: пометки")
expectEqual([BookCounts.chapters(3, of: 17), BookCounts.chapters(1, of: 21), BookCounts.chapters(1, of: 11)], ["3 из 17 глав", "1 из 21 главы", "1 из 11 глав"], "числа: сколько из скольких глав")

do {
    let russian = Locale(identifier: "ru_RU")
    func text(_ value: String) -> String { BookTime.published(value, locale: russian).split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    expectEqual(text("2008-06-25"), "25 июня 2008 г.", "дата издания: из файла Gutenberg")
    expectEqual(["1865", "June 1911", "2008-06", "2008-13-40"].map(text), ["1865", "June 1911", "2008-06", "2008-13-40"], "дата издания: остальное как есть")
}
expectEqual(BookSubjects.tidy(["Fantasy literature", "Peter Pan (Fictitious character) -- Fiction", "Pirates -- Fiction", "pirates -- Juvenile fiction", "Fiction",
                               "Great Britain -- History -- Civil War -- Fiction"]),
            ["Fantasy literature", "Peter Pan (Fictitious character)", "Pirates", "Fiction", "Great Britain, History, Civil War"], "темы книги без «-- Fiction» и повторов")
do {
    expectEqual(BookOutline.tidyStart("W HEN Jane and Elizabeth were alone"), "When Jane and Elizabeth were alone", "буквица отдельно от слова")
    expectEqual(BookOutline.tidyStart("“I T is a truth"), "“It is a truth", "буквица после кавычки")
    expectEqual(BookOutline.tidyStart("M R. BENNET was among"), "MR. BENNET was among", "буквица перед заглавными подряд")
    expectEqual(BookOutline.tidyStart("I AM going, A MAN said"), "I AM going, A MAN said", "«I AM» — два слова")
    expectEqual(BookOutline.tidyStart("ALL children, except one", isChapterStart: true), "All children, except one", "первое слово заглавными")
    expectEqual(BookOutline.tidyStart("ВСЕ счастливые семьи", isChapterStart: true), "Все счастливые семьи", "первое слово заглавными по-русски")
    expectEqual(BookOutline.tidyStart("ALL children, except one"), "ALL children, except one", "в середине главы заглавные — как в книге")
    expectEqual(BookOutline.tidyStart("“TOM!” No answer.", isChapterStart: true), "“TOM!” No answer.", "возглас — как в книге")
    expectEqual(BookOutline.tidyStart("II The road", isChapterStart: true), "II The road", "римский номер — как в книге")
    expectEqual(BookOutline.tidyStart("", isChapterStart: true), "", "пустой абзац")
    let strip = ChapterStripLayout.segments(lengths: [1000, 50, 3000], width: 104)
    expectEqual(strip.map { ($0.start * 10).rounded() / 10 }, [0, 26.5, 30.5], "лента глав: начала кусков")
    expectEqual(strip.map { ($0.width * 10).rounded() / 10 }, [24.5, 2, 73.5], "лента глав: ширина по длине, короткая глава — не тоньше 2")
    let titled = ChapterStripLayout.segments(lengths: [10, 1000, 3000, 0], width: 102)
    expectEqual(titled.map { ($0.start * 10).rounded() / 10 }, [0, 0, 27, 104], "лента глав: титул не сдвигает первую главу")
    expectEqual(titled.map { ($0.width * 10).rounded() / 10 }, [0, 25, 75, 0], "лента глав: титул и пустой раздел — без своего куска")
    expect(ChapterStripLayout.segments(lengths: [], width: 100).isEmpty && ChapterStripLayout.segments(lengths: [5], width: 0).isEmpty, "лента глав: пусто")
    let many = ChapterStripLayout.segments(lengths: Array(repeating: 10, count: 61), width: 305)
    expect(ChapterStripLayout.isSolid(61) && abs(many[60].start - 300) < 0.01 && abs(many[60].width - 5) < 0.01, "лента глав: больше 40 — без промежутков")
    expectEqual(ChapterStripLayout.segments(lengths: [0, 0], width: 102).map(\.width), [50, 50], "лента глав: длина неизвестна — поровну")
}

// MARK: - Плеер: время, фраза, окно текста, главы записи

do {
    let book = [
        BookChapter(title: "Contents", paragraphs: [String(repeating: "a", count: 140)]),
        BookChapter(title: "Chapter I", paragraphs: [String(repeating: "b", count: 1400), String(repeating: "c", count: 1400)]),
        BookChapter(title: "Chapter II", paragraphs: [String(repeating: "d", count: 14000)]),
    ]
    let outline = BookOutline(book)
    let clock = PlayerClock(outline: outline, chapter: 1, spot: PlayerSpot(paragraph: 1, offset: 700), speed: 1)
    expectEqual([clock.passed, clock.chapterLeft, clock.bookLeft], [150, 50, 1050], "плеер: время по тексту на 1×")
    expectEqual(clock.fraction, 0.75, "плеер: доля главы")
    expectEqual(clock.bookFraction, 0.5, "плеер: доля книги — по абзацам, как на странице книги")
    let slow = PlayerClock(outline: outline, chapter: 1, spot: PlayerSpot(paragraph: 1, offset: 700), speed: 0.5)
    expectEqual([slow.passed, slow.chapterLeft, slow.bookLeft], [300, 100, 2100], "плеер: на 0,5× всё вдвое дольше")
    let beyond = PlayerClock(outline: outline, chapter: 1, spot: PlayerSpot(paragraph: 9, offset: 99_999), speed: 1)
    expectEqual([beyond.fraction, beyond.chapterLeft], [1, 0], "плеер: место за концом главы не падает")
    expectEqual(PlayerClock(outline: outline, chapter: 7, spot: PlayerSpot(paragraph: 0), speed: 1).passed, 0, "плеер: главы нет — нули")

    expectEqual(outline.spot(in: 1, fraction: 0.75), PlayerSpot(paragraph: 1, offset: 700), "ползунок: абзац и символ")
    expectEqual(outline.spot(in: 1, fraction: 0), PlayerSpot(paragraph: 0, offset: 0), "ползунок: начало главы")
    expectEqual(outline.spot(in: 1, fraction: 1), PlayerSpot(paragraph: 1, offset: 1400), "ползунок: конец главы")
    expectEqual(outline.spot(in: 1, fraction: 7), PlayerSpot(paragraph: 1, offset: 1400), "ползунок: за краем")
    expectEqual(BookOutline([BookChapter(title: "Пусто", paragraphs: [])]).spot(in: 0, fraction: 0.5), PlayerSpot(paragraph: 0), "ползунок: пустая глава")

    let live = PlayerClock(sections: [100, 200, 300], index: 1, time: 50, duration: 220, speed: 2)
    expectEqual([live.passed, live.chapterLeft, live.bookLeft], [25, 85, 235], "запись: время с учётом скорости и настоящей длины главы")
    expect(abs(live.fraction - 50.0 / 220) < 1e-9 && abs(live.bookFraction - 150.0 / 620) < 1e-9, "запись: доли главы и книги")
    expectEqual(PlayerClock(sections: [100], index: 0, time: .nan, duration: 0, speed: 1).chapterLeft, 100, "запись: ещё не загрузилась — длина из списка")
    expectEqual(PlayerClock(sections: [], index: 0, time: 5, duration: 5, speed: 1).bookLeft, 0, "запись: глав нет — нули")

    expectEqual([0, 9.4, 580, 3723, -5, .nan].map(PlayerClock.text), ["0:00", "0:09", "9:40", "1:02:03", "0:00", "0:00"], "плеер: как пишется время")
}
do {
    // Голос кавычек не произносит: starts — первые буквы фраз
    let scene = "“Hide her,” they whispered. But Tootles stood aloof. “Greetings, boys,” he cried."
    let ns = scene as NSString
    let starts = ["Hide", "But", "Greetings"].map { ns.range(of: $0).location }
    func phrase(_ word: String) -> String? {
        SentenceStep.range(starts: starts, at: ns.range(of: word).location, in: scene).map(ns.substring(with:))
    }
    expectEqual(phrase("Tootles"), "But Tootles stood aloof.", "фраза: без кавычки следующей и пробела после точки")
    expectEqual(phrase("cried"), "“Greetings, boys,” he cried.", "фраза: своя кавычка — её часть, последняя — до конца абзаца")
    expectEqual(phrase("“Hide"), "“Hide her,” they whispered.", "фраза: первая — с начала абзаца")
    expectEqual(SentenceStep.range(starts: [2], at: 0, in: "— Да."), NSRange(location: 0, length: 5), "фраза: тире реплики — её часть")
    expect(SentenceStep.range(starts: [], at: 0, in: "* * *") == nil, "фраза: в абзаце нет слов")
    expectEqual(SentenceStep.tapped(paragraph: 4, location: starts[2] - 1, starts: starts, in: scene)?.offset, starts[2], "нажали на кавычку — её фраза")
    expectEqual(SentenceStep.tapped(paragraph: 4, location: starts[2] - 2, starts: starts, in: scene)?.offset, starts[1], "нажали на пробел — фраза перед ним")
    expectEqual(SentenceStep.tapped(paragraph: 4, location: 5, starts: starts, in: scene)?.offset, 0, "нажали на первую — голос с начала абзаца")

    let short = Array(repeating: 100, count: 20)
    expectEqual(PlayerTextWindow.range(lengths: short, around: 5, limit: 5000), 0..<20, "живой текст: обычная глава целиком")
    let long = Array(repeating: 100, count: 1000)
    expectEqual(PlayerTextWindow.range(lengths: long, around: 500, limit: 5000), 475..<525, "живой текст: длинная глава — вокруг места")
    expectEqual(PlayerTextWindow.range(lengths: long, around: 0, limit: 5000), 0..<50, "живой текст: начало длинной главы")
    expectEqual(PlayerTextWindow.range(lengths: long, around: 999, limit: 5000), 950..<1000, "живой текст: конец длинной главы")
    expectEqual(PlayerTextWindow.range(lengths: [], around: 3, limit: 5000), 0..<0, "живой текст: пустая глава")
    expectEqual(PlayerTextWindow.range(lengths: [10, 90_000, 10], around: 1, limit: 5000), 1..<2, "живой текст: один огромный абзац")
    expect(!PlayerTextWindow.needsMove(475..<525, lengths: long, paragraph: 500, limit: 5000), "живой текст: в середине окна не двигаем")
    expect(PlayerTextWindow.needsMove(475..<525, lengths: long, paragraph: 520, limit: 5000), "живой текст: у края — двигаем")
    expect(PlayerTextWindow.needsMove(475..<525, lengths: long, paragraph: 700, limit: 5000), "живой текст: место за окном — двигаем")
    expect(!PlayerTextWindow.needsMove(950..<1000, lengths: long, paragraph: 999, limit: 5000), "живой текст: у конца главы двигать некуда")
}
do {
    // Настоящие названия из каталога LibriVox
    let pan = RecordingChapters(titles: ["Chapter 1 Peter Breaks Through", "Chapter 2 The Shadow", "Chapter 3 Come Away, Come Away!"])
    expectEqual(pan.names, ["Peter Breaks Through", "The Shadow", "Come Away, Come Away!"], "запись «Peter Pan»: названия без номеров")
    expectEqual(pan.places[1], "Глава 2 из 3 · запись LibriVox", "запись «Peter Pan»: номер главы")
    let beauty = RecordingChapters(titles: ["01 - My Early Home ", "02 - The Hunt"])
    expectEqual(beauty.names, ["My Early Home", "The Hunt"], "запись «Black Beauty»: номер через тире")
    expectEqual(beauty.places[0], "Глава 1 из 2 · запись LibriVox", "запись «Black Beauty»: номер главы")
    let dracula = RecordingChapters(titles: ["01-Jonathan Harker’s Journal", "02-Jonathan Harker’s Journal", "03-Dr. Seward’s Diary"])
    expectEqual(dracula.names[2], "Dr. Seward’s Diary", "запись «Dracula»: тире без пробелов")
    let gatsby = RecordingChapters(titles: ["I", "II", "III", "IV"])
    expectEqual(gatsby.names[3], "Глава 4", "запись «Great Gatsby»: римский номер")
    let stave = RecordingChapters(titles: ["Stave 1", "Stave 2"])
    expectEqual([stave.names[1], stave.headlines[1], stave.places[1]], ["Глава 2", "Глава 2 из 2", "Запись LibriVox"], "запись «Christmas Carol»: Stave")
    expectEqual(pan.headlines[1], "The Shadow", "запись «Peter Pan»: крупно — название")
    let letters = RecordingChapters(titles: ["Letters", "01", "02"])
    expectEqual(letters.names, ["Letters", "Глава 1", "Глава 2"], "запись «Frankenstein»: письма и номера")
    expectEqual(letters.numbers, [nil, 1, 2], "запись «Frankenstein»: письма — не глава")
    expectEqual(letters.headlines, ["Letters", "Глава 1 из 2", "Глава 2 из 2"], "запись «Frankenstein»: крупно")
    expectEqual(letters.places, ["Запись 1 из 3 · LibriVox", "Запись LibriVox", "Запись LibriVox"], "запись «Frankenstein»: номер не повторяется")
    let pride = RecordingChapters(titles: ["Chapters 1-4", "Chapters 5 to 6", "Chapter 59"])
    expectEqual(pride.names, ["Главы 1–4", "Главы 5–6", "Глава 59"], "запись «Pride and Prejudice»: по несколько глав")
    expectEqual([pride.headlines[2], pride.places[2]], ["Глава 59", "Запись 3 из 3 · LibriVox"], "запись «Pride and Prejudice»: сколько всего глав — не обещаем")
    let holmes = RecordingChapters(titles: ["01 - A Scandal in Bohemia, Part 1", "02 - A Scandal in Bohemia, Part 2"])
    expectEqual([holmes.names[1], holmes.places[1]], ["A Scandal in Bohemia, Part 2", "Запись 2 из 2 · LibriVox"], "запись «Sherlock Holmes»: рассказ из двух частей")
    let island = RecordingChapters(titles: ["01 At the Admiral Benbow - 02 Black Dog Appears and Disappears", "03 The Black Spot - 04 The Sea-Chest "])
    expectEqual(island.names[1], "03 The Black Spot - 04 The Sea-Chest", "запись «Treasure Island»: две главы — название целиком")
    let wizard = RecordingChapters(titles: ["Introduction", "The Cyclone "])
    expectEqual([wizard.names[1], wizard.places[1]], ["The Cyclone", "Запись 2 из 2 · LibriVox"], "запись «Wizard of Oz»: без номеров")
    let worlds = RecordingChapters(titles: ["Book 1 Chapter 01", "Book 2 Chapter 01"])
    expectEqual(worlds.names[1], "Book 2 Chapter 01", "запись «War of the Worlds»: как есть")
    let restarted = RecordingChapters(titles: ["Chapter 1", "Chapter 2", "Chapter 1"])
    expectEqual(restarted.places[2], "Запись 3 из 3 · LibriVox", "запись: номера начались заново — по порядку записей")
    expectEqual(RecordingChapters(titles: ["", "1984 - The Year"]).names, ["Запись 1", "1984 - The Year"], "запись: пустое название и год")
    expect(RecordingChapters(titles: []).names.isEmpty, "запись: глав нет")
}

// MARK: - Время чтения (Профиль → «Статистика»)

do {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
    calendar.firstWeekday = 2
    func day(_ month: Int, _ day: Int, _ hour: Int = 12, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }
    let alice = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!, holmes = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!

    // Журнал
    var log = ReadingLog()
    expect(log.isEmpty, "журнал: сначала пустой")
    log.add(.init(eyes: 600), book: alice, title: "Alice", on: day(12, 27), calendar: calendar)
    log.add(.init(voice: 300), book: alice, title: "Alice", on: day(12, 27, 23), calendar: calendar)
    log.add(.init(eyes: 120), book: holmes, title: "Holmes", on: day(12, 27), calendar: calendar)
    log.add(.init(), book: holmes, title: "Holmes", on: day(12, 28), calendar: calendar)
    expectEqual(log.days.keys.sorted(), ["2026-12-27"], "журнал: пустое время дня не заводит")
    expectEqual(log.books(on: day(12, 27, 1), calendar: calendar)[alice.uuidString], .init(eyes: 600, voice: 300), "журнал: день складывается")
    log.add(.init(eyes: 60.4), book: holmes, title: "", on: day(12, 28, 0), calendar: calendar)
    expectEqual(log.titles[holmes.uuidString], "Holmes", "журнал: пустое название прежнее не затирает")
    let data = try! JSONEncoder().encode(log)
    expect(String(decoding: data, as: UTF8.self).contains("[600,300]"), "журнал в файле: [глазами, голосом]")
    let back = try! JSONDecoder().decode(ReadingLog.self, from: data)
    expectEqual(back.books(on: day(12, 28), calendar: calendar)[holmes.uuidString], .init(eyes: 60), "журнал из файла: целые секунды")

    // Счётчик
    let start = day(12, 27, 10)
    var meter = ReadingMeter()
    expect(!meter.isRunning && meter.advance(to: start) == nil, "счётчик: книги нет — не идёт")
    meter.openBook = alice
    meter.touch(at: start)
    expectEqual(meter.advance(to: start + 100), .init(book: alice, time: .init(eyes: 100)), "счётчик: глазами")
    expectEqual(meter.advance(to: start + 200), .init(book: alice, time: .init(eyes: 80)), "счётчик: 3 минуты без страниц — дальше не читают")
    expect(meter.advance(to: start + 900) == nil, "счётчик: книга просто открыта")
    meter.touch(at: start + 900)
    expectEqual(meter.advance(to: start + 910), .init(book: alice, time: .init(eyes: 10)), "счётчик: перелистнули — снова идёт")
    meter.voiceBook = alice
    expectEqual(meter.advance(to: start + 925), .init(book: alice, time: .init(voice: 15)), "счётчик: голос важнее глаз — минуты не двоятся")
    meter.isActive = false
    expectEqual(meter.advance(to: start + 940), .init(book: alice, time: .init(voice: 15)), "счётчик: голос идёт и в свёрнутом приложении")
    expect(meter.advance(to: start + 4000) == nil, "счётчик: приложение спало — часа из воздуха нет")
    meter.voiceBook = nil
    expect(!meter.isRunning && meter.advance(to: start + 4010) == nil, "счётчик: свёрнуто и тихо — не идёт")
    meter.isActive = true
    meter.touch(at: start + 5000)
    _ = meter.advance(to: start + 5000)
    expect(meter.advance(to: start + 4000) == nil, "счётчик: часы перевели назад")

    // Неделя: понедельник 21 — воскресенье 27 декабря
    log.add(.init(eyes: 1800), book: holmes, title: "Holmes", on: day(12, 21, 0), calendar: calendar)
    log.add(.init(eyes: 60), book: holmes, title: "Holmes", on: day(12, 20, 23), calendar: calendar)
    let week = ReadingStats(log: log, span: .week, containing: day(12, 24), now: day(12, 27, 20), calendar: calendar)
    expectEqual(week.columns.count, 7, "неделя: семь столбиков")
    expectEqual(week.columns.map(\.time.total), [1800, 0, 0, 0, 0, 0, 1020], "неделя: воскресенье 20-го не попало")
    expectEqual(week.columns.map(\.isNow), [false, false, false, false, false, false, true], "неделя: сегодня")
    expectEqual(week.total, .init(eyes: 2520, voice: 300), "неделя: итог")
    expectEqual(week.books.map(\.title), ["Holmes", "Alice"], "неделя: сначала те, что читали дольше")
    expect(week.hasEarlier && !week.hasLater, "неделя: раньше читали, позже — ещё не было")
    let before = ReadingStats(log: log, span: .week, containing: week.date(shifted: -1, calendar: calendar), now: day(12, 27, 20), calendar: calendar)
    expectEqual(before.total.total, 60, "прошлая неделя")
    expect(!before.hasEarlier && before.hasLater, "прошлая неделя: раньше ничего, вперёд можно")
    let ahead = ReadingStats(log: log, span: .week, containing: day(12, 28), now: day(12, 28), calendar: calendar)
    expectEqual(ahead.columns.map(\.isAhead), [false, true, true, true, true, true, true], "неделя: дни, что ещё не наступили")

    // Месяц и год
    let month = ReadingStats(log: log, span: .month, containing: day(12, 1), now: day(12, 27), calendar: calendar)
    expectEqual(month.columns.count, 31, "месяц: дни декабря")
    expectEqual(month.total.total, 2940.4, "месяц: итог")
    let february = ReadingStats(log: log, span: .month, containing: day(2, 10, year: 2027), now: day(2, 10, year: 2027), calendar: calendar)
    expectEqual(february.columns.count, 28, "месяц: февраль")
    expectEqual(february.date(shifted: -1, calendar: calendar), day(1, 1, 0, year: 2027), "месяц: на месяц раньше")
    let year = ReadingStats(log: log, span: .year, containing: day(12, 27), now: day(12, 27), calendar: calendar)
    expectEqual(year.columns.count, 12, "год: двенадцать месяцев")
    expectEqual(year.columns[11].time.total, 2940.4, "год: декабрь")
    expect(year.columns[11].isNow && !year.hasEarlier && !year.hasLater, "год: этот месяц")
    expect(ReadingStats(log: ReadingLog(), span: .week, containing: day(12, 27), now: day(12, 27), calendar: calendar).total.total == 0, "неделя без чтения")

    // Перевод часов: день в 23 и 25 часов не теряется и не двоится
    var berlin = calendar
    berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
    let march = ReadingStats(log: log, span: .month, containing: berlin.date(from: DateComponents(year: 2027, month: 3, day: 28))!, now: day(3, 28, year: 2027), calendar: berlin)
    expectEqual(march.columns.count, 31, "месяц с переводом часов вперёд")
    expectEqual(Set(march.columns.map { ReadingLog.key($0.start, berlin) }).count, 31, "месяц с переводом часов: дни не повторяются")

    // Сетка графика: вторая линия — вдвое выше первой, обе под верхом
    expect(ReadingStats.scale(highest: 0) == (60, 120), "сетка: пусто")
    expect(ReadingStats.scale(highest: 35 * 60) == (15 * 60, 35 * 60), "сетка: 15 и 30 минут")
    expect(ReadingStats.scale(highest: 130 * 60) == (3600, 130 * 60), "сетка: 1 и 2 часа")

    // Столбик, на который нажали: что читали в этот день, а у года — в этот месяц
    let monday = ReadingStats.sum(log, from: calendar.startOfDay(for: day(12, 27)), span: .week, calendar: calendar)
    expectEqual(monday.books.map(\.id), [alice.uuidString, holmes.uuidString], "день: сначала то, что читали дольше")
    expectEqual(monday.time, .init(eyes: 720, voice: 300), "день: всего")
    let december = ReadingStats.sum(log, from: calendar.date(from: DateComponents(year: 2026, month: 12, day: 1))!, span: .year, calendar: calendar)
    expectEqual(december.time, year.total, "месяц: всё, что было в году, — в декабре")

    // Минуты сходятся: глазами и голосом вместе — всего
    expect(ReadingStats.minutes(.init()) == (0, 0, 0), "минуты: не читали")
    expect(ReadingStats.minutes(.init(eyes: 20)) == (1, 0, 1), "минуты: меньше минуты — одна")
    expect(ReadingStats.minutes(.init(eyes: 90, voice: 90)) == (1, 2, 3), "минуты: полторы и полторы — три, а не четыре")
    for eyes in stride(from: 1.0, to: 400, by: 37) {
        for voice in stride(from: 1.0, to: 400, by: 41) {
            let parts = ReadingStats.minutes(.init(eyes: eyes, voice: voice))
            expect(parts.eyes + parts.voice == parts.total && parts.eyes >= 0, "минуты: \(eyes) и \(voice)")
        }
    }
    expectEqual(ReadingStats.text(0), "0 мин", "минуты словами: ноль")
}

// MARK: - Архив резервной копии: копия и страницы комиксов в одном ZIP

do {
    let folder = FileManager.default.temporaryDirectory.appending(path: "logic-tests-backup-\(UUID().uuidString)", directoryHint: .isDirectory)
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let comic = UUID(), scan = UUID()
    // Больше одной порции чтения (1 МБ) и не кратно ей
    let pages = Data((0..<2_500_003).map { UInt8(truncatingIfNeeded: $0 &* 31 ^ $0 >> 7) })
    let json = Data("{\"version\":1,\"имя\":\"Читатель\"}".utf8)
    let pagesFile = folder.appending(path: "pages.cbz"), emptyFile = folder.appending(path: "empty.pdf")
    try! pages.write(to: pagesFile)
    try! Data().write(to: emptyFile)
    let archive = folder.appending(path: "copy.zip")
    let names = [BackupArchive.jsonName, BackupArchive.pagesName(book: comic, isScan: false), BackupArchive.pagesName(book: scan, isScan: true)]
    try! BackupArchive.write([(names[0], .data(json)), (names[1], .file(pagesFile)), (names[2], .file(emptyFile))], to: archive)

    expect(BackupArchive.isArchive(archive) && !BackupArchive.isArchive(pagesFile), "архив копии: отличается от других файлов")
    let entries = try! BackupArchive.entries(of: archive)
    expectEqual(entries.map(\.name), names, "архив копии: имена")
    expectEqual(entries.map(\.size), [UInt64(json.count), UInt64(pages.count), 0], "архив копии: размеры")
    expectEqual(try? BackupArchive.data(entries[0], of: archive), json, "архив копии: сама копия")
    let target = folder.appending(path: "out/\(names[1])")
    try! BackupArchive.extract(entries[1], of: archive, to: target)
    expectEqual(try? Data(contentsOf: target), pages, "архив копии: страницы комикса")
    try! BackupArchive.extract(entries[2], of: archive, to: target)
    expectEqual(try? Data(contentsOf: target), Data(), "архив копии: прежний файл заменяется")
    expect(BackupArchive.pages(names[1])! == (comic, false) && BackupArchive.pages(names[2])! == (scan, true), "архив копии: чьи страницы")
    expect(BackupArchive.pages("comics/../../etc.pdf") == nil && BackupArchive.pages("comics/\(comic).txt") == nil && BackupArchive.pages(names[0]) == nil, "архив копии: чужих имён не берёт")

    // Тот же архив читают другие программы
    let unzip = Process()
    unzip.executableURL = URL(filePath: "/usr/bin/unzip")
    unzip.arguments = ["-tqq", archive.path]
    try! unzip.run()
    unzip.waitUntilExit()
    expectEqual(unzip.terminationStatus, 0, "архив копии: открывается обычной программой")

    // Обычный читатель ZIP в приложении видит то же
    let common = ZipArchive(data: try! Data(contentsOf: archive))
    expectEqual(common?.entries.map(\.name), names, "архив копии: понятен и ZipArchive")
    expectEqual(common.flatMap { zip in zip.entries.first.flatMap { zip.contents(of: $0) } }, json, "архив копии: содержимое через ZipArchive")

    // Испорченный файл: ошибка, а прежние страницы на месте
    var broken = try! Data(contentsOf: archive)
    broken[Int(entries[1].offset) + 1_000_000] ^= 0xFF
    try! broken.write(to: archive)
    try! pages.write(to: target)
    expect((try? BackupArchive.extract(entries[1], of: archive, to: target)) == nil, "архив копии: повреждение видно по контрольной сумме")
    expectEqual(try? Data(contentsOf: target), pages, "архив копии: повреждённые страницы прежние не затирают")
    expectEqual(try! FileManager.default.contentsOfDirectory(atPath: target.deletingLastPathComponent().path), [target.lastPathComponent], "архив копии: черновик убран")
    try! broken.prefix(broken.count / 2).write(to: archive)
    expect((try? BackupArchive.entries(of: archive)) == nil, "архив копии: обрезанный файл")
    try! Data("PK".utf8).write(to: archive)
    expect((try? BackupArchive.entries(of: archive)) == nil && !BackupArchive.isArchive(archive), "архив копии: огрызок")
}

// MARK: - Одна скорость чтения вместо двух

do {
    let suite = "logic-tests-book-speed"
    let defaults = UserDefaults(suiteName: suite)!
    // Как SpeechSettings.neuralSpeedFactor: 0,3 → 0,75×, 0,45 → 1×, 0,55 → 1,25×
    func factor(_ rate: Double) -> Double { rate <= 0.45 ? 0.75 + 0.25 * (rate - 0.3) / 0.15 : 1 + 0.25 * (rate - 0.45) / 0.1 }
    func merged(speed: Double?, slider: Double?, words: Double? = nil) -> Double? {
        defaults.removePersistentDomain(forName: suite)
        if let speed { defaults.set(speed, forKey: BookSpeed.key) }
        if let slider { defaults.set(slider, forKey: BookSpeed.oldRateKey) }
        BookSpeed.mergeOldSettings(defaults, wordsRate: words, factor: factor)
        return defaults.object(forKey: BookSpeed.key) as? Double
    }
    expectEqual(merged(speed: nil, slider: nil), nil, "скорость: ничего не меняли — обычная")
    expectEqual(merged(speed: 1.25, slider: nil), 1.25, "скорость: только в плеере — остаётся")
    expectEqual(merged(speed: nil, slider: 0.3), 0.75, "скорость: только бегунок")
    expectEqual(merged(speed: 1.25, slider: 0.55), 1.5, "скорость: 1,25 × 1,25 — ближе к 1,5")
    expectEqual(merged(speed: 0.75, slider: 0.55), 1, "скорость: 0,75 × 1,25 — обычная")
    expectEqual(merged(speed: nil, slider: nil, words: 0.3), 0.75, "скорость: книга шла за скоростью слов")
    expectEqual(merged(speed: 1, slider: 0.45, words: 0.3), 1, "скорость: свой бегунок книг важнее скорости слов")
    expect(defaults.object(forKey: BookSpeed.oldRateKey) == nil, "скорость: старый бегунок убран")
    defaults.set(1.25, forKey: BookSpeed.key)
    BookSpeed.mergeOldSettings(defaults, wordsRate: 0.3, factor: factor)
    expectEqual(defaults.object(forKey: BookSpeed.key) as? Double, 1.25, "скорость: второй запуск ничего не меняет")
    // Восстановили старую копию: в ней ещё был бегунок
    defaults.set(0.3, forKey: BookSpeed.oldRateKey)
    BookSpeed.mergeOldSettings(defaults, wordsRate: nil, factor: factor)
    expectEqual(defaults.object(forKey: BookSpeed.key) as? Double, 1.25, "скорость: старая копия не перебивает выбранную")
    defaults.removeObject(forKey: BookSpeed.key)
    defaults.set(0.3, forKey: BookSpeed.oldRateKey)
    BookSpeed.mergeOldSettings(defaults, wordsRate: nil, factor: factor)
    expectEqual(defaults.object(forKey: BookSpeed.key) as? Double, 0.75, "скорость: старая копия без своей скорости — из бегунка")
    defaults.removePersistentDomain(forName: suite)
    expectEqual(BookSpeed.nearest(to: 0.9), 1, "скорость: 0,9 → 1")
    expectEqual(BookSpeed.nearest(to: 3), 1.5, "скорость: быстрее всех — 1,5")
    expectEqual(BookSpeed.nearest(to: 0), 1, "скорость: нуля не бывает")
}

// MARK: - Помощник (ИИ): адреса, запросы, ответы, книга, разговор

do {
    // Адрес «Другого» сервиса, как его пишут от руки
    func address(_ text: String) -> String? { AssistantSettings.address(text)?.absoluteString }
    expectEqual(address("192.168.1.5:11434/v1/"), "http://192.168.1.5:11434/v1", "помощник: домашний адрес — http, без лишней черты")
    expectEqual(address(" api.openai.com/v1 "), "https://api.openai.com/v1", "помощник: адрес в интернете — https")
    expectEqual(address("https://openrouter.ai/api/v1/chat/completions"), "https://openrouter.ai/api/v1", "помощник: адрес целиком, вместе с командой")
    expectEqual(address("http://example.com/v1"), nil, "помощник: без шифрования в интернет ключ не уходит")
    expectEqual(address("http://10.0.0.1.example.com/v1"), nil, "помощник: домашний номер внутри чужого имени — не домашний адрес")
    expectEqual(address("mac.local:1234/v1"), "http://mac.local:1234/v1", "помощник: компьютер по имени")
    expectEqual(address("ftp://10.0.0.1"), nil, "помощник: другой протокол не подходит")
    expectEqual(address(""), nil, "помощник: пустой адрес")
    expect(!AssistantSettings.isLocal("172.32.0.1") && AssistantSettings.isLocal("172.16.0.1"), "помощник: границы домашних адресов")
    expectEqual(AssistantKeys.masked("sk-abcdefghijkl3f9a"), "sk-••••••••3f9a", "помощник: ключ узнаётся по концу")
    expect(!AssistantKeys.masked("short").contains("short"), "помощник: короткий ключ не показываем")

    // JSON возвращается сервису тем же, что пришёл
    let raw = #"{"a":[1,2.5,null,true,"x/y"],"b":{"c":"é\u2028"}}"#
    expectEqual(JSONValue(parsing: raw).flatMap { JSONValue(parsing: $0.data) }, JSONValue(parsing: raw), "помощник: JSON туда и обратно")
    expectEqual(JSONValue(parsing: #"{"n":32000}"#)?.text, #"{"n":32000}"#, "помощник: целые числа без дробной части")
    expectEqual(JSONValue(parsing: #"{"n":"12"}"#)?["n"]?.int, 12, "помощник: число строкой")

    // Поток по байтам: U+2028 внутри строки, \r\n, комментарии и последняя строка без перевода
    func events(_ text: String) -> [String] {
        var lines = AssistantLines(), result: [String] = []
        for byte in Data(text.utf8) { if let data = lines.feed(byte) { result.append(String(decoding: data, as: UTF8.self)) } }
        if let data = lines.end() { result.append(String(decoding: data, as: UTF8.self)) }
        return result
    }
    expectEqual(events("event: a\r\ndata: {\"x\":\"1\u{2028}2\"}\r\n\r\n: keep-alive\ndata:[DONE]"), ["{\"x\":\"1\u{2028}2\"}", "[DONE]"], "помощник: строки потока")

    // Ответ Claude и DeepSeek: мысль с подписью, текст, вызов инструмента обрывками
    func assemble(_ format: AssistantFormat, _ parts: [String]) throws -> (shown: String, reply: AssistantReply) {
        var assembler = format.assembler, shown = ""
        for part in parts { shown += try assembler.feed(Data(part.utf8)) }
        return (shown, try assembler.finish())
    }
    let anthropic = [
        #"{"type":"message_start","message":{"usage":{"input_tokens":10,"cache_creation_input_tokens":5,"cache_read_input_tokens":100,"output_tokens":1}}}"#,
        #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}"#,
        #"{"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"abc"}}"#,
        #"{"type":"content_block_stop","index":0}"#, #"{"type":"ping"}"#,
        #"{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
        #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"При"}}"#,
        #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"вет"}}"#,
        #"{"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"t1","name":"search_book","input":{}}}"#,
        #"{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\"query\":"}}"#,
        #"{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"\"Бингли\"}"}}"#,
        #"{"type":"content_block_start","index":3,"content_block":{"type":"tool_use","id":"t2","name":"find_names","input":{}}}"#,
        #"{"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":42}}"#, #"{"type":"message_stop"}"#,
    ]
    if let (shown, reply) = try? assemble(.anthropic, anthropic) {
        expectEqual(shown, "Привет", "помощник: текст по кускам")
        expectEqual(reply.stop, .tools, "помощник: просит инструменты")
        expectEqual(reply.calls, [AssistantCall(id: "t1", name: "search_book", input: ["query": "Бингли"]), AssistantCall(id: "t2", name: "find_names", input: [:])], "помощник: вызовы собраны")
        expectEqual(reply.usage, AssistantUsage(input: 15, cached: 100, output: 42), "помощник: счёт токенов — последний")
        expectEqual(reply.message["content"]?[0], ["type": "thinking", "thinking": "", "signature": "abc"], "помощник: пустая мысль с подписью возвращается как была")
        expectEqual(reply.message["content"]?[2]?["input"]?["query"]?.string, "Бингли", "помощник: вход инструмента — в сообщении")
    } else { expect(false, "помощник: ответ Claude не собрался") }
    expect((try? assemble(.anthropic, Array(anthropic.dropLast(2)))) == nil, "помощник: оборванный поток — ошибка, а не ответ")
    expectEqual(try? assemble(.anthropic, [#"{"type":"message_delta","delta":{"stop_reason":"refusal"}}"#]).reply.stop, .refused, "помощник: отказ")
    let broken = try? assemble(.anthropic, [#"{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"t","name":"search_book","input":{}}}"#,
                                            #"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"qu"}}"#,
                                            #"{"type":"message_delta","delta":{"stop_reason":"tool_use"}}"#])
    expect(broken?.reply.calls.first?.input == nil && broken?.reply.message["content"]?[0]?["input"] == [:], "помощник: испорченный вход — не выполняем")
    // Запасная модель продолжила ответ: мысли и вызовы до отметки обратно не посылаем
    let fallback = try? assemble(.anthropic, [
        #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":"s"}}"#,
        #"{"type":"content_block_start","index":1,"content_block":{"type":"text","text":"Начало"}}"#,
        #"{"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"old","name":"find_names","input":{}}}"#,
        #"{"type":"content_block_start","index":3,"content_block":{"type":"fallback","from":{"model":"a"},"to":{"model":"b"}}}"#,
        #"{"type":"content_block_start","index":4,"content_block":{"type":"text","text":"Конец"}}"#,
        #"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#])
    expectEqual(fallback?.reply.message["content"]?.array?.compactMap { $0["type"]?.string }, ["text", "fallback", "text"], "помощник: запасная модель — что вернуть")
    expectEqual(fallback?.reply.calls, [], "помощник: вызовы первой модели не выполняем")
    do {
        _ = try assemble(.anthropic, [#"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#])
        expect(false, "помощник: перегрузка посреди потока")
    } catch { expectEqual(error as? AssistantError, .busy, "помощник: перегрузка посреди потока") }

    // Формат OpenAI: вызовы обрывками, у чужих серверов — все с номером 0; мысли возвращаются под тем же именем
    if let (shown, reply) = try? assemble(.openAI, [
        #"{"choices":[{"delta":{"role":"assistant","reasoning_content":"хм"}}]}"#,
        #"{"choices":[{"delta":{"content":"Да"}}]}"#,
        #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"a","function":{"name":"search_book","arguments":"{\"query\""}}]}}]}"#,
        #"{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":":\"x\"}"}}]}}]}"#,
        #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"b","function":{"name":"find_names","arguments":""}}]},"finish_reason":"stop"}]}"#,
        #"{"choices":[],"usage":{"prompt_tokens":100,"completion_tokens":7,"prompt_tokens_details":{"cached_tokens":60}}}"#, "[DONE]"]) {
        expectEqual(shown, "Да", "помощник: OpenAI — текст")
        expectEqual(reply.calls, [AssistantCall(id: "a", name: "search_book", input: ["query": "x"]), AssistantCall(id: "b", name: "find_names", input: [:])], "помощник: OpenAI — вызовы")
        expectEqual(reply.stop, .tools, "помощник: OpenAI — «stop» с вызовами — всё равно вызовы")
        expectEqual(reply.usage, AssistantUsage(input: 40, cached: 60, output: 7), "помощник: OpenAI — токены")
        expectEqual(reply.message["reasoning_content"]?.string, "хм", "помощник: OpenAI — мысли обратно")
        expectEqual(reply.message["tool_calls"]?[1]?["function"]?["arguments"]?.string, "{}", "помощник: OpenAI — пустой вход")
    } else { expect(false, "помощник: ответ OpenAI не собрался") }

    // Запросы
    let base = URL(string: "https://api.example.com")!
    func body(_ service: AssistantService, _ model: AssistantModel) -> (URLRequest, JSONValue) {
        let request = AssistantWire.request(AssistantConnection(service: service, base: base, model: model, key: "K"), system: "S", tools: AssistantBook.tools,
                                            messages: [AssistantWire.question("Q")])
        return (request, request.httpBody.flatMap(JSONValue.init(parsing:)) ?? .null)
    }
    let (claude, claudeBody) = body(.claude, AssistantModel.claude[0])
    expectEqual(claude.url?.path(), "/v1/messages", "помощник: адрес Claude")
    expectEqual(claude.value(forHTTPHeaderField: "x-api-key"), "K", "помощник: ключ Claude")
    expectEqual(claude.value(forHTTPHeaderField: "anthropic-beta"), "server-side-fallback-2026-07-01", "помощник: запасная модель у Opus")
    expectEqual(claudeBody["fallbacks"]?.string, "default", "помощник: запасная модель у Opus")
    expect(claudeBody["temperature"] == nil && claudeBody["thinking"] == nil && claudeBody["tool_choice"] == nil, "помощник: того, что Claude не принимает, нет")
    let (haiku, haikuBody) = body(.claude, AssistantModel.claude[2])
    expect(haikuBody["fallbacks"] == nil && haiku.value(forHTTPHeaderField: "anthropic-beta") == nil, "помощник: у Haiku запасной модели нет")
    let (deepSeek, deepSeekBody) = body(.deepSeek, AssistantModel.deepSeek[0])
    expectEqual(deepSeek.url?.path(), "/anthropic/v1/messages", "помощник: адрес DeepSeek")
    expectEqual(deepSeek.value(forHTTPHeaderField: "authorization"), "Bearer K", "помощник: ключ DeepSeek")
    expect(deepSeekBody["cache_control"] == nil && deepSeekBody["tools"]?[0]?["type"] == nil, "помощник: DeepSeek не принимает лишнего")
    let (_, otherBody) = body(.other, AssistantModel(id: "m", title: "m", price: nil))
    expectEqual(otherBody["messages"]?[0]?["role"]?.string, "system", "помощник: OpenAI — указания первым сообщением")
    expectEqual(otherBody["tools"]?[0]?["function"]?["name"]?.string, "search_book", "помощник: OpenAI — инструменты")
    expectEqual(claudeBody.data, claudeBody.data, "помощник: один и тот же запрос — одни и те же байты")

    // Ошибки и счёт
    expectEqual(AssistantError(status: 401, body: Data()), .badKey, "помощник: 401")
    expectEqual(AssistantError(status: 429, body: Data(#"{"error":{"code":"insufficient_quota"}}"#.utf8)), .noMoney, "помощник: у OpenAI кончились деньги")
    expectEqual(AssistantError(status: 529, body: Data()), .serverDown, "помощник: перегрузка Claude")
    expectEqual(AssistantError(status: 400, body: Data(#"{"error":{"message":"bad"}}"#.utf8)), .other(400, "bad"), "помощник: прочие — словами сервиса")
    let balance = AssistantWire.balance(Data(#"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"0.00"},{"currency":"USD","total_balance":"4.82"}]}"#.utf8))
    expect(balance?.amount == 4.82 && balance?.currency == "USD", "помощник: счёт DeepSeek")
    expectEqual(AssistantWire.modelNames(Data(#"{"data":[{"id":"a"},{"id":"b"}]}"#.utf8)), ["a", "b"], "помощник: список моделей")
    expect(AssistantWire.modelNames(Data("<html>".utf8)) == nil, "помощник: чужая страница — не список моделей")
}

// Книга для помощника: место чтения закрывает всё, что дальше
let helperSections = [
    AssistantBook.Section(title: "Титул", paragraphs: ["Гордость"]),
    AssistantBook.Section(title: "Глава 1", paragraphs: ["Мистер Бингли снял Незерфилд.", "“It’s a truth,” said Bingley\u{AD}.", BookFigure.marker(3)]),
    AssistantBook.Section(title: "Глава 2", paragraphs: (1...40).map { "Абзац \($0). " + String(repeating: "слово ", count: 30) + ($0 == 30 ? "Тайна Бингли." : "") }),
    AssistantBook.Section(title: "Развязка", paragraphs: ["Бингли женился."]),
]
func helperBook(position: Int = 5, reached: Int = 0, spoilers: Bool = false, portion: Int = 16_000) -> AssistantBook {
    AssistantBook(title: "Книга", author: "Автор", language: "ru", sections: helperSections, position: position, reached: reached, allowsSpoilers: spoilers,
                  marks: [.init(paragraph: 1, quote: "снял", note: "аренда"), .init(paragraph: 2)], portion: portion,
                  names: { [("Бингли", [1, 2, 33, 44]), ("Тайна", [33])] })
}
do {
    func run(_ book: AssistantBook, _ name: String, _ input: JSONValue = [:]) -> AssistantBook.Outcome { book.run(AssistantCall(id: "1", name: name, input: input)) }
    let book = helperBook()
    expectEqual(book.starts, [0, 1, 4, 44], "помощник: начала глав")
    expect(book.limit > 5 && book.limit < 20, "помощник: видна страница после места, но не вся глава")
    expectEqual(helperBook(position: 2).limit, 3, "помощник: страница не заходит в следующую главу")
    expectEqual(helperBook(position: 0, reached: 30).limit >= 30, true, "помощник: вернулись к началу — прочитанное открыто")
    expectEqual(helperBook(spoilers: true).limit, 44, "помощник: разрешили наперёд — вся книга")
    expectEqual(book.paragraph(section: 2, index: 1), 1, "помощник: место из ответа")
    expectEqual(book.paragraph(section: 4, index: 1), nil, "помощник: место, до которого не дочитали, не открываем")
    expectEqual(book.paragraph(section: 9, index: 1), nil, "помощник: главы нет")
    expectEqual(AssistantBook(title: "", author: "", language: "en", sections: [], position: 0, reached: 0, allowsSpoilers: false).facts.count, 1, "помощник: пустая книга не роняет")

    // О героях и событиях — строго до места, где остановились; остаток страницы виден, только если читать её саму
    expectEqual(book.stopped, 5, "помощник: место, где остановились")
    expect(run(book, "search_book", ["query": "Абзац"]).text.contains("[3:2]") && !run(book, "search_book", ["query": "Абзац"]).text.contains("[3:3]"), "помощник: поиск не заходит на непрочитанную часть страницы")
    expect(run(book, "read_passage", ["section": 3]).text.contains("[3:3]"), "помощник: открытую страницу прочитать можно")
    expect(book.facts.first { $0.key == "limit" }?.text.contains("stopped at [3:2]") == true, "помощник: ИИ знает, где остановились")
    expect(!run(helperBook(position: 32), "find_names").text.contains("Тайна") && run(helperBook(position: 33), "find_names").text.contains("Тайна"), "помощник: имя — только с того места, где встретилось")

    // Странные числа от ИИ приложение не роняют
    expect(run(book, "read_passage", ["section": 3, "to_paragraph": .number(1e18)]).text.contains("[3:1]"), "помощник: огромный номер абзаца")
    expect(run(book, "read_passage", ["section": .number(-9.2e18)]).isError && run(book, "read_passage", ["section": 3, "to_paragraph": .number(-5)]).text.contains("[3:1]"),
           "помощник: отрицательные номера")

    let found = run(book, "search_book", ["query": "Бингли"]).text
    expect(found.contains("[2:1]") && !found.contains("[4:1]") && !found.contains("Тайна"), "помощник: поиск только в прочитанном")
    expect(run(helperBook(spoilers: true), "search_book", ["query": "бинглей женился"]).text.contains("[4:1]"), "помощник: поиск по началу слов")
    expect(run(book, "search_book", ["query": "\"it's a truth\""]).text.contains("[2:2]"), "помощник: фраза с другими кавычками")
    expect(run(book, "search_book", ["query": "Дарси"]).text.hasPrefix("Nothing found"), "помощник: не нашлось")
    let many = run(helperBook(spoilers: true), "search_book", ["query": "абзац"]).text
    expect(many.contains("first 8") && many.contains("[3:1]") && many.contains("[3:40]") && !many.contains("[3:20]"), "помощник: много найденного — начало и конец")

    expect(run(book, "read_passage", ["section": 2]).text.contains("[2:3] [picture]\n(End of section 2.)"), "помощник: глава целиком, картинка — словом")
    expect(run(book, "read_passage", ["section": 3]).text.contains("The reader has read up to here"), "помощник: глава до места чтения")
    expect(run(book, "read_passage", ["section": 4]).isError, "помощник: закрытая глава")
    expect(run(book, "read_passage", ["section": 2, "from_paragraph": 7]).isError, "помощник: такого абзаца нет")
    let portion = run(helperBook(spoilers: true, portion: 500), "read_passage", ["section": 3, "for_translation": true])
    expect(portion.text.contains("from paragraph 3") && portion.translatedBytes > 500, "помощник: глава порциями")
    expectEqual(run(book, "read_passage", ["section": 2, "from_paragraph": "1", "to_paragraph": 1]).text.contains("[2:2]"), false, "помощник: только нужные абзацы")

    let contents = run(book, "table_of_contents").text
    expect(contents.contains("3. Глава 2") && !contents.contains("Развязка") && contents.contains("1 more sections"), "помощник: названия будущих глав закрыты")
    let names = run(book, "find_names").text
    expect(names.contains("Бингли — 2 times") && !names.contains("Тайна"), "помощник: имена только прочитанные")
    expect(run(book, "list_marks").text.contains("Note: аренда"), "помощник: заметки читателя")
    expect(run(book, "delete_book").isError && book.run(AssistantCall(id: "1", name: "search_book", input: nil)).isError, "помощник: чужой инструмент и испорченный вход")

    let note = run(book, "add_note", ["section": 2, "paragraph": 1, "quote": "a truth", "note": ""])
    expectEqual(note.proposal?.paragraph, 2, "помощник: цитата нашлась в соседнем абзаце")
    let exact = run(book, "add_note", ["section": 2, "paragraph": 1, "quote": "\"It's a truth,\" said bingley.", "note": " правда "]).proposal
    expectEqual(exact?.quote, "“It’s a truth,” said Bingley\u{AD}.", "помощник: цитата — как в книге")
    expectEqual(exact?.location, 0, "помощник: место цитаты")
    expectEqual(exact?.length, 30, "помощник: длина цитаты вместе с невидимым переносом")
    expectEqual(exact?.text, "правда", "помощник: текст заметки без пробелов")
    expect(run(book, "add_note", ["section": 2, "paragraph": 1, "quote": "нет такого", "note": ""]).isError, "помощник: выдуманная цитата")
    expectEqual(run(book, "add_bookmark", ["section": 2, "paragraph": 2, "note": "важно"]).proposal?.kind, .bookmark, "помощник: закладка")
    expect(run(book, "add_bookmark", ["section": 4, "paragraph": 1, "note": ""]).proposal == nil, "помощник: закладка в закрытом месте")

    let facts = Dictionary(uniqueKeysWithValues: book.facts.map { ($0.key, $0.text) })
    expect(facts["place"]?.contains("[3:2]") == true && facts["page"]?.contains("[3:2] Абзац 2") == true, "помощник: знает место и страницу")
    expect(!book.facts.contains { $0.text.contains("Развязка") || $0.text.contains("Тайна") }, "помощник: в сведениях нет того, что впереди")

    // Места в ответе
    let raw = "Он снял дом [[2:1]]. Потом [[2:1, 3:4]] уехал [3:2-5].\n\n- пункт [[3:1]][[3:9]]"
    expectEqual(AssistantAnswer.text(raw), "Он снял дом. Потом уехал.\n\n- пункт", "помощник: места убраны из текста")
    expectEqual(AssistantAnswer.places(raw).map { "\($0.section):\($0.index)" }, ["2:1", "3:4", "3:2", "3:1", "3:9"], "помощник: места по порядку без повторов")
    expectEqual(AssistantAnswer.text("Он снял дом [[2:", isWriting: true), "Он снял дом", "помощник: недописанное место не мелькает")
    expectEqual(AssistantAnswer.text("Том [1] и [см. ниже]"), "Том [1] и [см. ниже]", "помощник: обычные скобки остаются")
}

// Разговор: сервис заменяют заготовленные ответы. Каждый следующий запрос обязан начинаться прошлыми сообщениями
do {
    @MainActor final class Script {
        var replies: [() throws -> AssistantReply] = []
        var requests: [JSONValue] = []
        var isAppendOnly = true

        func next(_ request: URLRequest) throws -> AssistantReply {
            let body = request.httpBody.flatMap(JSONValue.init(parsing:)) ?? .null
            let messages = body["messages"]?.array ?? []
            // После неудачи разговор короче прошлого, но начало у них общее
            if let last = requests.last?["messages"]?.array, messages.first == last.first, !zip(messages, last).allSatisfy(==) { isAppendOnly = false }
            requests.append(body)
            return try replies.removeFirst()()
        }
    }
    func say(_ text: String, stop: AssistantStop = .done, tokens: Int = 100) -> () throws -> AssistantReply {
        { AssistantReply(message: ["role": "assistant", "content": [["type": "text", "text": .string(text)]]], text: text, calls: [], stop: stop, usage: .init(input: tokens, cached: 0, output: 10)) }
    }
    func use(_ name: String, _ input: JSONValue, text: String = "") -> () throws -> AssistantReply {
        { AssistantReply(message: ["role": "assistant", "content": [["type": "tool_use", "id": "t", "name": .string(name), "input": input]]], text: text,
                         calls: [AssistantCall(id: "t", name: name, input: input)], stop: .tools, usage: .init(input: 100, cached: 0, output: 10)) }
    }
    let script = Script()
    let file = FileManager.default.temporaryDirectory.appending(path: "assistant-\(UUID()).json")
    let transport: AssistantTalk.Transport = { request, _, onText in
        let reply = try await script.next(request)
        await onText(reply.text)
        return reply
    }
    var model = AssistantModel.deepSeek[0], asksCost = true, position = 5, spoilers = false, stamp = "1"
    func setup() -> AssistantTalk.Setup {
        .init(connection: AssistantConnection(service: .claude, base: URL(string: "https://x.example")!, model: model, key: "K", stamp: stamp),
              book: helperBook(position: position, spoilers: spoilers), placeTitle: { "Место \($0)" }, language: "Russian", asksCost: asksCost)
    }
    func wait(_ talk: AssistantTalk, until done: ((AssistantTalk) -> Bool)? = nil) async {
        for _ in 0..<400 where !(done?(talk) ?? !talk.isBusy) { try? await Task.sleep(for: .milliseconds(5)) }
    }
    func content(_ request: Int, _ message: Int) -> String { script.requests[request]["messages"]?[message]?["content"]?.string ?? "" }

    let talk = AssistantTalk(file: file, transport: transport)
    script.replies = [use("search_book", ["query": "Бингли"]), say("Он снял дом [[2:1]]. А ещё [[4:1]].")]
    talk.ask("  Кто такой Бингли? ") { setup() }
    expect(talk.isBusy, "помощник: думает")
    await wait(talk)
    expectEqual(talk.messages.map(\.text), ["Кто такой Бингли?", "Он снял дом. А ещё."], "помощник: вопрос и ответ")
    expectEqual(talk.messages.last?.places, [.init(paragraph: 1, title: "Место 1")], "помощник: закрытое место кнопкой не стало")
    expect(content(0, 0).contains("<app_state>") && content(0, 0).hasSuffix("Кто такой Бингли?"), "помощник: сведения перед вопросом")
    expect(script.requests[1]["messages"]?[2]?["content"]?[0]?["content"]?.string?.contains("[2:1]") == true, "помощник: найденное ушло обратно")

    // Второй вопрос: место то же — сведений нет; карточка решена — ИИ узнаёт
    script.replies = [use("add_note", ["section": 2, "paragraph": 1, "quote": "снял Незерфилд", "note": "дом"], text: "Сохраню."), say("Добавьте кнопкой.")]
    talk.ask("Запиши") { setup() }
    await wait(talk)
    expectEqual(content(2, 4), "Запиши", "помощник: то же самое второй раз не отправляем")
    expectEqual(talk.messages.last?.text, "Сохраню.\n\nДобавьте кнопкой.", "помощник: слова до и после инструмента")
    let proposal = talk.messages.last?.proposals.first
    expectEqual(proposal?.state, .waiting, "помощник: заметка ждёт решения")
    if let proposal { talk.settle(proposal, as: .added) }
    expectEqual(talk.messages.last?.proposals.first?.state, .added, "помощник: заметка добавлена")
    position = 8
    script.replies = [say("Хорошо.")]
    talk.ask("Дальше") { setup() }
    await wait(talk)
    expect(content(4, 8).contains("“снял Незерфилд” is saved") && content(4, 8).contains("[3:5]") && !content(4, 8).contains("Book:"), "помощник: только изменившееся")

    // Ошибка: разговор возвращается назад, повтор задаёт тот же вопрос
    script.replies = [use("find_names", [:]), { throw AssistantError.serverDown }]
    talk.ask("Кто есть кто") { setup() }
    await wait(talk)
    expectEqual(talk.status, .failed(.serverDown), "помощник: ошибка видна")
    expect(talk.isUnanswered && talk.draft.isEmpty, "помощник: вопрос без ответа")
    script.replies = [say("Вот они.")]
    talk.retry { setup() }
    await wait(talk)
    expectEqual(script.requests[7]["messages"]?.array?.count, 11, "помощник: повтор без следов неудачи")
    expectEqual(talk.messages.suffix(2).map(\.text), ["Кто есть кто", "Вот они."], "помощник: повтор не задваивает вопрос")
    expect(script.isAppendOnly, "помощник: отправленное только дополняется")

    // Остановили посреди ответа: написанное остаётся и уходит пересказом
    let gate = AsyncStream<Void>.makeStream()
    let slow = AssistantTalk(transport: { request, format, onText in
        if await script.requests.count == 8 {
            await onText("Начал отве")
            _ = try await script.next(request)
            for await _ in gate.stream { break }
            try Task.checkCancellation()
        }
        return try await transport(request, format, onText)
    })
    script.replies = [say("не увидим"), say("Второй")]
    slow.ask("Первый вопрос") { setup() }
    await wait(slow) { $0.draft == "Начал отве" }
    expectEqual(slow.status, .writing, "помощник: пишет")
    slow.stop()
    expectEqual(slow.messages.map(\.text), ["Первый вопрос", "Начал отве"], "помощник: остановили — написанное осталось")
    slow.ask("Второй вопрос") { setup() }
    gate.continuation.finish()
    await wait(slow)
    expect(content(9, 0).contains("Reader: Первый вопрос") && content(9, 0).contains("You: Начал отве") && content(9, 0).contains("Book:"), "помощник: прерванное — пересказом")
    expectEqual(slow.messages.last?.text, "Второй", "помощник: ответ на второй вопрос, а не на первый")

    // Другая модель: разговор начинается заново, с пересказом
    model = AssistantModel.claude[1]
    script.replies = [say("Я новый.")]
    talk.ask("Привет") { setup() }
    await wait(talk)
    let fresh = script.requests.last
    expectEqual(fresh?["messages"]?.array?.count, 1, "помощник: другой модели чужие мысли не посылаем")
    expect(fresh?["messages"]?[0]?["content"]?.string?.contains("You: Вот они.") == true, "помощник: другая модель знает, о чём говорили")

    // Дорогая задача: спросить, отказались — вопрос остался
    model = AssistantModel(id: "gold", title: "gold", price: .init(input: 1000, cached: 1000, output: 1000))
    script.replies = [say("Дорого.")]
    talk.ask("Переведи книгу") { setup() }
    await wait(talk) { if case .asking = $0.status { true } else { false } }
    if case .asking(let cost) = talk.status { expect(cost > AssistantSettings.costLimit, "помощник: назвал цену") } else { expect(false, "помощник: спросил про деньги") }
    talk.decide(false)
    await wait(talk)
    expect(talk.isUnanswered && script.replies.count == 1, "помощник: отказались — ничего не отправлено")
    talk.retry { setup() }
    await wait(talk) { if case .asking = $0.status { true } else { false } }
    talk.decide(true)
    await wait(talk)
    expectEqual(talk.messages.last?.text, "Дорого.", "помощник: согласились — ответил")
    asksCost = false
    script.replies = [say("Без вопросов.", stop: .length)]
    talk.ask("Ещё") { setup() }
    await wait(talk)
    expectEqual(talk.messages.last?.text, "Без вопросов.…", "помощник: выключили вопрос о цене; обрезанный ответ виден")
    let before = script.requests.last?["messages"]?.array?.count ?? 0
    script.replies = [say("Да.")]
    talk.ask("И?") { setup() }
    await wait(talk)
    expectEqual(script.requests.last?["messages"]?.array?.count, before, "помощник: обрезанный ответ обратно не посылаем")

    // Книгу открывали дальше места чтения: спрашиваем один раз, до следующего такого случая
    let place = AssistantTalk(transport: transport)
    var furthest = 40, answers: [Bool] = []
    func placed() async throws -> AssistantTalk.Setup {
        answers.append(try await place.hasRead(upTo: furthest, near: "Глава 4", far: "Глава 30"))
        return setup()
    }
    script.replies = [say("Раз."), say("Два."), say("Три.")]
    place.ask("Кто он?") { try await placed() }
    await wait(place) { $0.status == .placing(near: "Глава 4", far: "Глава 30") }
    expectEqual(place.status, .placing(near: "Глава 4", far: "Глава 30"), "помощник: спросил, до какого места рассказывать")
    expectEqual(script.replies.count, 3, "помощник: до ответа ничего не отправлено")
    place.decide(false)
    await wait(place)
    place.ask("А она?") { try await placed() }
    await wait(place)
    expectEqual(answers, [false, false], "помощник: второй раз о том же не спрашивает")
    furthest = 60
    place.ask("А они?") { try await placed() }
    await wait(place) { if case .placing = $0.status { true } else { false } }
    place.stop()
    try? await Task.sleep(for: .milliseconds(20))
    expect(place.isUnanswered && place.knownAnswer(upTo: 60) == nil && script.replies.count == 1, "помощник: остановили вместо ответа — ничего не решено и не отправлено")
    script.replies = []

    // Разрешили рассказывать наперёд и передумали: прочитанное ИИ дальше места чтения с собой не несём. Новый ключ — тоже заново
    let strict = AssistantTalk(transport: transport)
    func sent(_ text: String) async -> Int {
        script.replies = [say("Ответ.")]
        strict.ask(text) { setup() }
        await wait(strict)
        return script.requests.last?["messages"]?.array?.count ?? 0
    }
    var counts = [await sent("Раз")]
    spoilers = true
    counts.append(await sent("Два"))
    spoilers = false
    counts.append(await sent("Три"))
    counts.append(await sent("Четыре"))
    stamp = "2"
    counts.append(await sent("Пять"))
    expectEqual(counts, [1, 3, 1, 3, 1], "помощник: запретили наперёд или сменили ключ — отправленное начинается заново")
    stamp = "1"

    // Бесконечный поиск, отказ, пустой ответ
    script.replies = Array(repeating: use("find_names", [:]), count: AssistantTalk.stepLimit)
    talk.ask("Кругами") { setup() }
    await wait(talk)
    expectEqual(talk.status, .failed(.tooManySteps), "помощник: не ходит кругами вечно")
    script.replies = [say("", stop: .refused)]
    talk.retry { setup() }
    await wait(talk)
    expectEqual(talk.status, .failed(.refused), "помощник: отказ словами")
    script.replies = [say("")]
    talk.retry { setup() }
    await wait(talk)
    expectEqual(talk.status, .failed(.noText), "помощник: пустой ответ — ошибка")

    // Диск: закрыли приложение — разговор на месте и продолжается; ключа в файле нет
    let again = AssistantTalk(file: file, transport: transport)
    expectEqual(again.messages, talk.messages, "помощник: разговор сохранился")
    expect(again.isUnanswered && again.status == .idle, "помощник: после запуска вопрос можно повторить")
    script.replies = [say("Помню.")]
    again.retry { setup() }
    await wait(again)
    expect((script.requests.last?["messages"]?.array?.count ?? 0) > 1, "помощник: разговор продолжается с того же места")
    expect((try? String(contentsOf: file, encoding: .utf8))?.contains("\"K\"") == false, "помощник: ключа в файле разговора нет")
    again.reset()
    expect(again.messages.isEmpty && !FileManager.default.fileExists(atPath: file.path()), "помощник: новый разговор стирает прошлый")
}

// MARK: - Итог

if failures.isEmpty {
    print("Все проверки прошли: \(passed)")
    exit(0)
} else {
    print("Не прошло \(failures.count) из \(passed + failures.count):")
    failures.forEach { print("  ✗ \($0)") }
    exit(1)
}
