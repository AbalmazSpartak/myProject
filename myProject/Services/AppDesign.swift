import SwiftUI

/// Оформление приложения: «Классический», «Скетч» (тонкий контур, цветные смещённые тени, пастельные круги, жёлтая главная кнопка)
/// или «Стекло» (полупрозрачные панели поверх книги — макет design/stream-glass, GlassSurface).
/// Расположение элементов одинаковое, меняется только стиль. Экраны переходят на «Скетч» и «Стекло» по одному;
/// где «Стекла» ещё нет, экран такой же, как в «Классическом»
nonisolated enum AppDesign: String, CaseIterable, Identifiable {
    // Порядок — как в настройках (решение пользователя 2026-12-29: «Стекло» перед «Скетчем»)
    case classic
    case glass
    case sketch

    static let storageKey = "app_design"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: String(localized: "Классический")
        case .sketch: String(localized: "Скетч")
        case .glass: String(localized: "Стекло")
        }
    }

    /// Выбранный сейчас дизайн
    static var current: AppDesign {
        AppDesign(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .classic
    }

    /// Включён ли «Скетч» (приложение перестраивается при смене, поэтому достаточно прочитать один раз)
    static var isSketch: Bool { current == .sketch }
    /// Включено ли «Стекло»: поверх классического оформления — стеклянные панели там, где они уже есть
    static var isGlass: Bool { current == .glass }
}
