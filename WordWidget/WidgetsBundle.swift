import WidgetKit
import SwiftUI

/// Виджеты приложения в галерее: «Повторение», «Серия дней», «Продолжить чтение» и «Слово дня из книги» и «Сейчас слушаете».
/// Stream (метка сборки READER_APP, AppScope в приложении) — читалка без обучения и озвучки: в галерее только «Продолжить чтение»
@main
struct WidgetsBundle: WidgetBundle {
    var body: some Widget {
        #if READER_APP
        ReadingWidget()
        #else
        WordWidget()
        StreakWidget()
        ReadingWidget()
        BookWordWidget()
        ListeningWidget()
        #endif
    }
}
