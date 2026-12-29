import SwiftUI
import UIKit
import SafariServices

/// Действие сразу при выделении («Ещё» → «При выделении»): выделили текст и отпустили палец — выполняется оно, без карточки
enum ReaderQuickAction: String, CaseIterable, Identifiable {
    case copy, highlight, search, dictionary, translate, speak, share, sketch

    static let storageKey = "reader_quick_action"

    /// Выбранное сейчас; nil — обычная карточка выделения
    static var current: ReaderQuickAction? {
        UserDefaults.standard.string(forKey: storageKey).flatMap(Self.init(rawValue:))
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .copy: String(localized: "Копировать")
        case .highlight: String(localized: "Закрасить маркером")
        case .search: String(localized: "Найти в книге")
        case .dictionary: String(localized: "Толкование")
        case .translate: String(localized: "Перевести")
        case .speak: String(localized: "Озвучить")
        case .share: String(localized: "Поделиться")
        case .sketch: String(localized: "Нарисовать")
        }
    }

    var icon: String {
        switch self {
        case .copy: "doc.on.doc"
        case .highlight: "highlighter"
        case .search: "magnifyingglass"
        case .dictionary: "character.book.closed"
        case .translate: "translate"
        case .speak: "speaker.wave.2"
        case .share: "square.and.arrow.up"
        case .sketch: "pencil.and.scribble"
        }
    }

    /// Выполнить для выделенного. false — сделать нельзя (например, фраза на двух абзацах): тогда обычная карточка.
    /// clear снимает выделение
    func run(text: String, part: (paragraph: Int, range: NSRange)?, language: String,
             onHighlight: (String, Int, NSRange, NoteColor, NoteStyle) -> Void,
             onSearch: (String) -> Void,
             onSketch: ((String, Int, NSRange) -> Void)?,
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
            // Фраза — сразу Google Переводчик; перевод слова есть на самой карточке — её и показываем
            guard trimmed.contains(where: \.isWhitespace), let page = ReaderSelectionActions.google(trimmed, language: language) else { return false }
            ReaderSelectionActions.open(page)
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

/// Действия с выделенным, общие для карточки выделения и действий без неё
enum ReaderSelectionActions {
    /// Цвет и вид маркера, выбранные в карточке выделения последними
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

    /// Google Переводчик с уже вставленным текстом; nil — книга не английская или переводить некуда (язык телефона — английский)
    static func google(_ text: String, language: String) -> URL? {
        guard language == BookLanguage.english, TranslationTarget.canTranslateEnglish else { return nil }
        var components = URLComponents(string: "https://translate.google.com/")
        components?.queryItems = [
            URLQueryItem(name: "sl", value: "en"),
            URLQueryItem(name: "tl", value: TranslationTarget.code),
            URLQueryItem(name: "text", value: text.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "op", value: "translate"),
        ]
        return components?.url
    }

    /// Страница — в окне поверх читалки, без выхода в браузер; «Готово» возвращает к книге
    static func open(_ url: URL) {
        let controller = SFSafariViewController(url: url)
        controller.dismissButtonStyle = .done
        present(controller)
    }

    /// Поверх всего, что уже открыто: действию без карточки не нужна сама карточка, чтобы показать окно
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

/// «При выделении» в «Ещё»: показать карточку или сразу сделать выбранное
struct ReaderQuickActionMenu: View {
    @AppStorage(ReaderQuickAction.storageKey) private var raw = ""

    var body: some View {
        LXSubmenu(title: String(localized: "При выделении"), systemImage: "character.cursor.ibeam",
                  value: ReaderQuickAction(rawValue: raw)?.title ?? String(localized: "Карточка")) {
            LXMenuPicker(title: String(localized: "При выделении"), selection: $raw, options: [""]) { _ in
                Label("Показать карточку", systemImage: "rectangle.bottomthird.inset.filled")
            }
            Section(String(localized: "Или сразу, без карточки")) {
                LXMenuPicker(title: String(localized: "Или сразу, без карточки"), selection: $raw,
                             options: ReaderQuickAction.allCases.map(\.rawValue)) { value in
                    if let action = ReaderQuickAction(rawValue: value) {
                        Label(action.title, systemImage: action.icon)
                    }
                }
            }
        }
    }
}
