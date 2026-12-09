import Foundation

/// Главы, готовые заранее: текст с подсветкой и деление на страницы — для открытой главы и соседних.
/// Переход в соседнюю главу — без загрузки, а при листании виден её настоящий первый (или последний) лист.
/// Класс, а не словари в @State: соседние главы дописываются в фоне и перерисовывать читалку ради них не нужно
final class ReaderChapterCache {
    /// Главы с подсветкой правил чтения и статусами слов; собраны с настройками linkedKey (правила чтения, тема)
    private var linked: [Int: [AttributedString]] = [:]
    private(set) var linkedKey = ""
    /// Главы, показанные пока простым текстом: подсветка правил чтения и статусы для них ещё готовятся
    private var plain: Set<Int> = []
    /// Статусы слов, с которыми собраны главы: сменились (закрыли карточку слова) — главы собираются заново
    var linkedStatus = 0
    /// Статусы из словаря, прочитанные для версии statusesVersion: соседние главы и следующая глава берут их отсюда
    var statuses: BookWordStatusSnapshot?
    var statusesVersion = -1
    /// Страницы глав для размера и шрифта pagesKey
    private var pages: [Int: [[ReaderPaginator.Segment]]] = [:]
    private(set) var pagesKey = ""
    /// Версия текста книги: главы перестроили («Начать книгу с этого места») — всё готовое устарело
    private var contentVersion = 0

    func linked(_ chapter: Int) -> [AttributedString]? { linked[chapter] }

    /// Главы нет или она пока без цветов — её нужно собрать
    func needsLinking(_ chapter: Int) -> Bool { linked[chapter] == nil || plain.contains(chapter) }

    /// Настройки или текст книги сменились — готовое выбрасываем
    func prepare(key: String, contentVersion: Int) {
        if contentVersion != self.contentVersion {
            self.contentVersion = contentVersion
            pages = [:]
            linked = [:]
            plain = []
        }
        if key != linkedKey {
            linkedKey = key
            linked = [:]
            plain = []
        }
    }

    /// Собранное с прежними настройками не кладём — оно уже устарело.
    /// isPlain — простой текст, пока готовятся цвета: глава видна сразу, а собрать её ещё нужно
    func setLinked(_ paragraphs: [AttributedString], chapter: Int, key: String, isPlain: Bool = false) {
        guard key == linkedKey else { return }
        linked[chapter] = paragraphs
        if isPlain { plain.insert(chapter) } else { plain.remove(chapter) }
    }

    /// Все главы, кроме открытой, — собрать заново
    func dropLinked(except chapter: Int) {
        linked = linked.filter { $0.key == chapter }
        plain = plain.filter { $0 == chapter }
    }

    func pages(_ chapter: Int, key: String) -> [[ReaderPaginator.Segment]]? {
        key == pagesKey ? pages[chapter] : nil
    }

    /// Страницы для нового размера или шрифта — прежние больше не подходят
    func setPages(_ value: [[ReaderPaginator.Segment]], chapter: Int, key: String) {
        if key != pagesKey {
            pagesKey = key
            pages = [:]
        }
        pages[chapter] = value
    }

    /// Храним только открытую главу и соседние: книга в сотню глав не должна держать их все в памяти
    func keep(around chapter: Int) {
        linked = linked.filter { abs($0.key - chapter) <= 1 }
        plain = plain.filter { abs($0 - chapter) <= 1 }
        pages = pages.filter { abs($0.key - chapter) <= 1 }
    }
}
