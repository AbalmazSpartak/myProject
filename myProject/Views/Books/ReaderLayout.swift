import SwiftUI
import UIKit

/// Настройки → Макет: ключи настроек
extension ReaderSettings {
    /// Межстрочный интервал числом (1,0–2,0): высота строки в долях размера шрифта. Раньше — только «Плотно / Обычно / Свободно»
    static let lineHeightKey = "reader_line_height"
    /// Красная строка в долях размера шрифта (em)
    static let paragraphIndentKey = "reader_paragraph_indent"
    /// Межбуквенный интервал в точках
    static let letterSpacingKey = "reader_letter_spacing"
    static let justifyKey = "reader_justify"
    static let marginTopKey = "reader_margin_top"
    static let marginBottomKey = "reader_margin_bottom"
    static let marginLeftKey = "reader_margin_left"
    static let marginRightKey = "reader_margin_right"
    static let showsChapterTitleKey = "reader_shows_chapter_title"
    static let showsPageNumberKey = "reader_shows_page_number"
    static let pageNumberStyleKey = "reader_page_number_style"
    static let showsClockKey = "reader_shows_clock"
    static let showsBatteryKey = "reader_shows_battery"

    static let layoutKeys = [lineHeightKey, paragraphIndentKey, letterSpacingKey, justifyKey,
                             marginTopKey, marginBottomKey, marginLeftKey, marginRightKey,
                             showsChapterTitleKey, showsPageNumberKey, pageNumberStyleKey, showsClockKey, showsBatteryKey]

    static let lineHeightRange = 1.0...2.0
    static let paragraphIndentRange = 0.0...3.0
    static let letterSpacingRange = -1.0...3.0

    /// Интервал строк из старой настройки «Плотно / Обычно / Свободно», пока числом его не меняли
    static func migrateLineHeight(_ defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: lineHeightKey) == nil else { return }
        let spacing = defaults.string(forKey: spacingKey).flatMap(ReaderSpacing.init(rawValue:)) ?? .normal
        defaults.set(spacing.lineHeight, forKey: lineHeightKey)
    }
}

extension ReaderSpacing {
    /// Кнопки «Между строками» в «Виде» ставят интервал числом
    var lineHeight: Double {
        switch self {
        case .tight: 1.1
        case .normal: 1.3
        case .loose: 1.5
        }
    }

    /// Кнопка под число из Настроек → Макет; nil — число своё, ни одна кнопка не подходит
    static func matching(_ lineHeight: Double) -> ReaderSpacing? {
        allCases.first { abs($0.lineHeight - lineHeight) < 0.01 }
    }
}

/// Абзац в читалке: красная строка, межбуквенный интервал, выравнивание по ширине.
/// Один и тот же — при делении на страницы, на странице, при выделении и в прокрутке, иначе текст разъедется
nonisolated struct ReaderParagraphStyle: Hashable, Sendable {
    /// Красная строка, в точках
    var indent: CGFloat = 0
    /// Межбуквенный интервал, в точках
    var kern: CGFloat = 0
    var justified = false

    static let standard = ReaderParagraphStyle()
    /// Ничего не меняет — страницу можно рисовать текстом SwiftUI, как раньше
    var isStandard: Bool { self == .standard }
    var id: String { "\(indent)-\(kern)-\(justified)" }

    /// Стиль абзаца. firstLine — кусок начинается с начала абзаца (продолжение со страницы назад — без красной строки);
    /// block — письмо или адрес (машинописный абзац): без красной строки и по левому краю, как в книге
    func paragraphStyle(lineSpacing: CGFloat, hyphenation: Float, paragraphSpacing: CGFloat,
                        firstLine: Bool = true, block: Bool = false) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.paragraphSpacing = paragraphSpacing
        style.hyphenationFactor = hyphenation
        if !block {
            if firstLine { style.firstLineHeadIndent = indent }
            if justified { style.alignment = .justified }
        }
        return style
    }

    /// Текст из абзацев через «\n»: межбуквенный интервал на всё, а письмам и продолжениям абзацев — свой стиль абзаца.
    /// continues[i] — i-й абзац текста начинается не с начала абзаца книги
    func apply(to storage: NSTextStorage, paragraphs: [String], continues: [Bool] = [],
               lineSpacing: CGFloat, hyphenation: Float, paragraphSpacing: CGFloat) {
        if kern != 0 { storage.addAttribute(.kern, value: kern, range: NSRange(location: 0, length: storage.length)) }
        guard indent != 0 || justified else { return }
        let text = storage.string as NSString
        var location = 0
        for (index, paragraph) in paragraphs.enumerated() {
            guard location <= text.length else { break }
            let found = text.range(of: "\n", range: NSRange(location: location, length: text.length - location))
            let end = found.location == NSNotFound ? text.length : found.location
            let isBlock = ReaderBlock.isBlock(paragraph), continues = continues.indices.contains(index) && continues[index]
            if isBlock || continues {
                let style = paragraphStyle(lineSpacing: lineSpacing, hyphenation: hyphenation, paragraphSpacing: paragraphSpacing,
                                           firstLine: !continues, block: isBlock)
                // Вместе с «\n»: стиль абзаца держится за весь абзац до конца строки
                let length = min(end + 1, text.length) - location
                if length > 0 { storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: location, length: length)) }
            }
            location = end + 1
        }
    }
}

/// Что показывать номером страницы внизу
enum ReaderPageNumberStyle: String, CaseIterable, Identifiable {
    /// «5 из 20» — страницы главы
    case pages
    /// «12%» — сколько прочитано от всей книги
    case percent
    /// «осталось в главе: 15 стр.»
    case chapterLeft

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pages: String(localized: "Страница: 5 из 20")
        case .percent: String(localized: "Прочитано: 12%")
        case .chapterLeft: String(localized: "Осталось в главе")
        }
    }
}

/// Страница: поля, название главы в шапке и нижняя строка (номер страницы, время, заряд)
struct ReaderPageSetup: Equatable {
    var top: CGFloat = Self.defaultTop
    var bottom: CGFloat = Self.defaultBottom
    var left: CGFloat = Self.defaultSide
    var right: CGFloat = Self.defaultSide
    /// Название главы в шапке, пока меню спрятано (так было и до Макета)
    var showsChapterTitle = true
    var showsPageNumber = true
    var numberStyle = ReaderPageNumberStyle.pages
    var showsClock = false
    var showsBattery = false

    static let defaultTop: CGFloat = 16
    static let defaultBottom: CGFloat = 34
    static let defaultSide: CGFloat = PadLayout.isPad ? 40 : 28
    static let topRange: ClosedRange<CGFloat> = 0...80
    /// Внизу — нижняя строка: меньше 20 ей не хватит места
    static let bottomRange: ClosedRange<CGFloat> = 20...100
    static let sideRange: ClosedRange<CGFloat> = 8...100
    var hasFooter: Bool { showsPageNumber || showsClock || showsBattery }

    static func current(_ defaults: UserDefaults = .standard) -> ReaderPageSetup {
        func value(_ key: String, _ fallback: CGFloat) -> CGFloat { (defaults.object(forKey: key) as? Double).map { CGFloat($0) } ?? fallback }
        return ReaderPageSetup(
            top: value(ReaderSettings.marginTopKey, defaultTop),
            bottom: value(ReaderSettings.marginBottomKey, defaultBottom),
            left: value(ReaderSettings.marginLeftKey, defaultSide),
            right: value(ReaderSettings.marginRightKey, defaultSide),
            showsChapterTitle: defaults.object(forKey: ReaderSettings.showsChapterTitleKey) as? Bool ?? true,
            showsPageNumber: defaults.object(forKey: ReaderSettings.showsPageNumberKey) as? Bool ?? true,
            numberStyle: defaults.string(forKey: ReaderSettings.pageNumberStyleKey).flatMap(ReaderPageNumberStyle.init(rawValue:)) ?? .pages,
            showsClock: defaults.bool(forKey: ReaderSettings.showsClockKey),
            showsBattery: defaults.bool(forKey: ReaderSettings.showsBatteryKey))
    }
}

/// Нижняя строка страницы: время слева, номер страницы посередине, заряд справа
struct ReaderPageFooter: View {
    let setup: ReaderPageSetup
    let page: Int
    let pageCount: Int
    /// Доля прочитанного от всей книги на этой странице — для «Процент книги»
    let bookFraction: Double
    let color: Color

    var body: some View {
        ZStack {
            if setup.showsPageNumber {
                Text(number)
                    .monospacedDigit()
            }
            HStack {
                if setup.showsClock {
                    TimelineView(.everyMinute) { context in
                        Text(context.date, format: .dateTime.hour().minute())
                            .monospacedDigit()
                    }
                }
                Spacer()
                if setup.showsBattery { ReaderBatteryLabel() }
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundColor(color.opacity(0.5))
        .lineLimit(1)
    }

    private var number: String {
        let current = min(max(page, 0), pageCount - 1) + 1
        switch setup.numberStyle {
        case .pages: return String(localized: "\(current) из \(pageCount)")
        case .percent: return "\(Int((bookFraction * 100).rounded(.down)))%"
        case .chapterLeft:
            let left = pageCount - current
            return left == 0 ? String(localized: "последняя страница главы") : String(localized: "осталось в главе: \(left) стр.")
        }
    }
}

/// Заряд: значок и проценты; обновляется, когда меняется
private struct ReaderBatteryLabel: View {
    @State private var level = ReaderBatteryLabel.currentLevel()

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
            if level >= 0 { Text("\(Int((level * 100).rounded()))%").monospacedDigit() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in
            level = Self.currentLevel()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(level >= 0 ? String(localized: "Заряд \(Int((level * 100).rounded())) процентов") : String(localized: "Заряд"))
    }

    private var icon: String {
        switch level {
        case ..<0: "battery.100"
        case ..<0.13: "battery.0"
        case ..<0.38: "battery.25"
        case ..<0.63: "battery.50"
        case ..<0.88: "battery.75"
        default: "battery.100"
        }
    }

    /// Уровень заряда от 0 до 1; -1 — неизвестен (симулятор)
    private static func currentLevel() -> Float {
        UIDevice.current.isBatteryMonitoringEnabled = true
        return UIDevice.current.batteryLevel
    }
}
