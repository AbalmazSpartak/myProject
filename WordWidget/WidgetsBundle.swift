import WidgetKit
import SwiftUI

/// Виджеты приложения в галерее: «Повторение», «Серия дней», «Продолжить чтение» и «Слово дня из книги» и «Сейчас слушаете».
/// Выпуск (Release) — читалка без обучения и озвучки (AppScope в приложении): в галерее только «Продолжить чтение»
@main
struct WidgetsBundle: WidgetBundle {
    var body: some Widget {
        #if DEBUG
        WordWidget()
        StreakWidget()
        ReadingWidget()
        BookWordWidget()
        ListeningWidget()
        #else
        ReadingWidget()
        #endif
    }
}
