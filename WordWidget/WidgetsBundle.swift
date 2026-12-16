import WidgetKit
import SwiftUI

/// Виджеты приложения в галерее: «Повторение», «Серия дней», «Продолжить чтение» и «Слово дня из книги» и «Сейчас слушаете».
/// Stream (метка сборки READER_APP, AppScope в приложении) — читалка с озвучкой, без обучения:
/// в галерее «Продолжить чтение» и «Сейчас слушаете»
@main
struct WidgetsBundle: WidgetBundle {
    var body: some Widget {
        #if READER_APP
        ReadingWidget()
        ListeningWidget()
        #else
        WordWidget()
        StreakWidget()
        ReadingWidget()
        BookWordWidget()
        ListeningWidget()
        #endif
    }
}
