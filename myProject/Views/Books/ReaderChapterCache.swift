import Foundation

/// Главы, готовые заранее: ссылки на слова и деление на страницы — для открытой главы и соседних.
/// Переход в соседнюю главу — без загрузки, а при листании виден её настоящий первый (или последний) лист.
/// Класс, а не словари в @State: соседние главы дописываются в фоне и перерисовывать читалку ради них не нужно
final class ReaderChapterCache {
    /// Главы со ссылками на слова; собраны с настройками linkedKey (правила чтения, тема)
    private var linked: [Int: [AttributedString]] = [:]
    private(set) var linkedKey = ""
    /// Статусы слов, с которыми собраны главы: сменились (закрыли карточку слова) — главы собираются заново
    var linkedStatus = 0
    /// Страницы глав для размера и шрифта pagesKey
    private var pages: [Int: [[ReaderPaginator.Segment]]] = [:]
    private(set) var pagesKey = ""
    /// Версия текста книги: главы перестроили («Начать книгу с этого места») — всё готовое устарело
    private var contentVersion = 0

    func linked(_ chapter: Int) -> [AttributedString]? { linked[chapter] }

    /// Настройки или текст книги сменились — готовое выбрасываем
    func prepare(key: String, contentVersion: Int) {
        if contentVersion != self.contentVersion {
            self.contentVersion = contentVersion
            pages = [:]
            linked = [:]
        }
        if key != linkedKey {
            linkedKey = key
            linked = [:]
        }
    }

    /// Собранное с прежними настройками не кладём — оно уже устарело
    func setLinked(_ paragraphs: [AttributedString], chapter: Int, key: String) {
        guard key == linkedKey else { return }
        linked[chapter] = paragraphs
    }

    /// Все главы, кроме открытой, — собрать заново
    func dropLinked(except chapter: Int) {
        linked = linked.filter { $0.key == chapter }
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
        pages = pages.filter { abs($0.key - chapter) <= 1 }
    }
}
