import SwiftUI
import UIKit

/// Быстрое действие (кнопка в шапке читалки): выделили текст и отпустили палец — сразу оно, без меню выделения
enum ReaderQuickAction: String, CaseIterable, Identifiable {
    case copy, highlight, search, dictionary, translate, speak, share, sketch

    static let storageKey = "reader_quick_action"

    /// Выбранное сейчас; nil — обычное меню выделения
    static var current: ReaderQuickAction? {
        UserDefaults.standard.string(forKey: storageKey).flatMap(Self.init(rawValue:))
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .copy: String(localized: "Быстрое Копировать")
        case .highlight: String(localized: "Быстрое Выделить")
        case .search: String(localized: "Быстрое Поиск")
        case .dictionary: String(localized: "Быстрое Словарь")
        case .translate: String(localized: "Быстрое Перевести")
        case .speak: String(localized: "Быстрое Произнести")
        case .share: String(localized: "Быстрое Поделиться")
        case .sketch: String(localized: "Быстрое Рисовать")
        }
    }

    var icon: String {
        switch self {
        case .copy: "doc.on.doc"
        case .highlight: "highlighter"
        case .search: "magnifyingglass"
        case .dictionary: "character.book.closed"
        case .translate: "translate"
        case .speak: "headphones"
        case .share: "square.and.arrow.up"
        case .sketch: "pencil.and.scribble"
        }
    }

    /// Выполнить для выделенного. false — сделать нельзя (например, рисование в прокрутке): тогда обычное меню.
    /// clear снимает выделение; «Перевести» его оставляет — под ним открывается панель перевода
    func run(text: String, part: (paragraph: Int, range: NSRange)?, language: String,
             onHighlight: (String, Int, NSRange, NoteColor, NoteStyle) -> Void,
             onSearch: (String) -> Void,
             onSketch: ((String, Int, NSRange) -> Void)?,
             onTranslate: () -> Void,
             clear: () -> Void) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        switch self {
        case .copy:
            UIPasteboard.general.string = text
        case .highlight:
            guard let part else { return false }
            onHighlight(text, part.paragraph, part.range, ReaderSelectionActions.lastColor, ReaderSelectionActions.lastStyle)
        case .search:
            onSearch(trimmed)
        case .dictionary:
            ReaderSelectionActions.define(trimmed.trimmingCharacters(in: .punctuationCharacters))
        case .translate:
            Haptics.tap()
            onTranslate()
            return true
        case .speak:
            ReaderSelectionActions.speak(text, language: language)
        case .share:
            ReaderSelectionActions.share(text)
        case .sketch:
            guard let onSketch, let part else { return false }
            onSketch(text, part.paragraph, part.range)
        }
        Haptics.tap()
        clear()
        return true
    }
}

/// Действия с выделенным, общие для меню выделения и быстрых действий
enum ReaderSelectionActions {
    /// Цвет и вид маркера, выбранные в меню выделения последними
    static var lastColor: NoteColor {
        UserDefaults.standard.string(forKey: NoteColor.lastKey).flatMap(NoteColor.init(rawValue:)) ?? .yellow
    }

    static var lastStyle: NoteStyle {
        UserDefaults.standard.string(forKey: NoteStyle.lastKey).flatMap(NoteStyle.init(rawValue:)) ?? .fill
    }

    static func speak(_ text: String, language: String) {
        if language == BookLanguage.english {
            TextToSpeechManager.shared.speak(text)
        } else if let voice = SpeechSettings.bestVoice(language: language) {
            TextToSpeechManager.shared.preview(text, voice: voice)
        }
    }

    /// Системное окно «Поделиться» с выделенным текстом
    static func share(_ text: String) {
        let controller = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        present(controller)
    }

    /// Толкование из словарей iOS
    static func define(_ term: String) {
        present(UIReferenceLibraryViewController(term: term))
    }

    /// Поверх всего, что уже открыто: быстрому действию не нужно меню выделения, чтобы показать окно
    private static func present(_ controller: UIViewController) {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard var top = (windows.first(where: \.isKeyWindow) ?? windows.first)?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
    }
}

/// Кнопка в шапке читалки: выбор быстрого действия. Включено — его значок на подсвеченном фоне
struct ReaderQuickActionButton: View {
    let color: Color
    @AppStorage(ReaderQuickAction.storageKey) private var raw = ""

    private var current: ReaderQuickAction? { ReaderQuickAction(rawValue: raw) }

    var body: some View {
        LXMenu {
            LXMenuPicker(title: String(localized: "Быстрое действие"), selection: $raw,
                         options: [""] + ReaderQuickAction.allCases.map(\.rawValue)) { value in
                if let action = ReaderQuickAction(rawValue: value) {
                    Label(action.title, systemImage: action.icon)
                } else {
                    Label("Обычное меню", systemImage: "text.cursor")
                }
            }
        } label: {
            Image(systemName: current?.icon ?? "bolt")
                .scaledFont(size: 19, weight: .medium)
                .foregroundColor(color)
                .frame(width: 38, height: 34)
                .background(RoundedRectangle(cornerRadius: 9).fill(color.opacity(current == nil ? 0 : 0.15)))
                .contentShape(Rectangle())
        }
        .accessibilityLabel(current.map { String(localized: "Быстрое действие: \($0.title)") } ?? String(localized: "Быстрое действие"))
    }
}
