import SwiftUI
import SafariServices
import SwiftData
@preconcurrency import Translation

/// Панель под выделенным текстом: слово — перевод из словаря приложения (переводчик iOS — по желанию, в Настройках); фраза — в Google Переводчик
/// (переводчик iOS переводит литературные фразы почти дословно); озвучка, копирование, «В словарь» книги.
/// У книги с добавленным переводом — ещё «В переводе книги»: то же место у переводчика, слово подсвечено
struct ReaderSelectionPanel: View {
    /// Настройка: кнопка «Перевести» встроенным переводчиком iOS; по умолчанию выключена — перевод берётся из словаря
    static let systemTranslatorKey = "selection_system_translator"

    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL

    let text: String
    let bookTitle: String
    var language = BookLanguage.english
    /// Место в переводе книги — ищется, когда панель открылась
    let passageLookup: () -> BookPassage?
    /// Предложение со словом и место слова в нём: по предложению выбирается значение слова
    var sentenceLookup: () -> (sentence: String, range: Range<String.Index>)? = { nil }
    /// Пример для карточки: кусок абзаца вокруг выделенного (BookExample); после «В словарь» его можно расширить
    var exampleLookup: () -> BookExample.Draft? = { nil }
    /// У одного слова — «Карточка»: полная карточка слова, как при нажатии
    var onOpenCard: (() -> Void)?
    /// «Заметка» к выделенному месту: читалка спрашивает описание и сохраняет
    var onNote: (() -> Void)?
    /// «Нарисовать» — рукописная заметка к выделенному месту: лист для рисования
    var onSketch: (() -> Void)?
    let onClose: () -> Void

    @AppStorage(ReaderSelectionPanel.systemTranslatorKey) private var usesSystemTranslator = false
    /// Слово из словаря приложения — его перевод показывается сразу
    @State private var baseWord: Word?
    /// Все значения слова из словаря, подходящее по предложению — первым
    @State private var baseMeanings: [Word] = []
    @State private var translation: String?
    @State private var config: TranslationSession.Configuration?
    @State private var isTranslating = false
    /// Озвучку начали кнопкой этой панели — закрыли панель или выделили другое, и она замолкает
    @State private var spokeHere = false
    @State private var failed = false
    @State private var rudeHidden = false
    @State private var isAdded = false
    @State private var definedWord: DefinedWord?
    /// Google Переводчик в окне поверх читалки, без выхода в браузер
    @State private var googlePage: GooglePage?
    @State private var passage: BookPassage?
    @State private var copied = false
    /// Фраза в словарь: перевод вписывает сам читатель (например, из Google Переводчика)
    @State private var isEnteringTranslation = false
    @State private var manualTranslation = ""
    @FocusState private var isTranslationFocused: Bool
    /// Добавленное слово или фраза и пример на его карточке — пример можно дотянуть сразу после добавления
    @State private var addedWord: Word?
    @State private var addedExample: BookExample.Draft?
    /// Предложение, в котором целиком лежит выделенная фраза: по нему Apple Intelligence поясняет фразу
    @State private var phraseSentence: String?
    /// Выражение базы внутри выделенной фразы (выделили «gave it up» → give up): перевод и вид — из базы
    @State private var baseExpression: BookExpression?

    private var isSingleWord: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isWhitespace).count == 1
    }

    /// Фраза 2–6 слов: её поясняет Apple Intelligence и в ней ищется выражение базы
    private var isShortPhrase: Bool {
        isEnglish && (2...6).contains(text.split(whereSeparator: \.isWhitespace).count)
    }

    /// Перевод для словаря: у слова — от переводчика iOS, у фразы — вписанный
    private var dictionaryTranslation: String? {
        if let translation { return translation }
        if let baseWord { return baseWord.russian }
        let typed = manualTranslation.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? nil : typed
    }

    /// Перевод из книги для словаря: у слова — найденное в переводе слово, у целых предложений — их перевод
    private var bookSuggestion: String? {
        guard let passage else { return nil }
        return isSingleWord ? passage.lemma : (passage.coversSentences ? passage.text : nil)
    }

    /// Фразу — в словарь; целый абзац там ни к чему
    private var fitsDictionary: Bool { text.split(separator: " ").count <= 12 }
    private var isEnglish: Bool { language == BookLanguage.english }
    /// Переводчик iOS вместо словаря: по настройке, а в Stream не на русский — всегда (словарь приложения русский)
    private var systemTranslatorOn: Bool { usesSystemTranslator || !TranslationTarget.usesAppDictionary }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(text)
                    .scaledFont(size: sketch ? 24 : 16, weight: sketch ? .bold : .regular, design: sketch ? .rounded : .serif)
                    .foregroundColor(.brandDark)
                    .lineLimit(4)
                Button {
                    Haptics.tap()
                    speak()
                } label: {
                    // Нейроголос готовит звук — вместо динамика кружок: видно, что нажатие сработало
                    // Значок остаётся на месте (невидимым), кружок — поверх него: иначе строка меняет высоту и панель дёргается
                    Image(systemName: "speaker.wave.2.fill")
                        .scaledFont(size: 15)
                        .opacity(NeuralVoice.shared.isPreparing ? 0 : 1)
                        .overlay { if NeuralVoice.shared.isPreparing { ProgressView().controlSize(.small).tint(.brandDark) } }
                        .foregroundColor(.brandDark)
                        .frame(width: 34, height: 34)
                        .background(sketch ? NewStyle.yellow : Color.brandBackground, in: Circle())
                        .sketchFrame(sketch, radius: 17, shadow: NewStyle.blue, offset: 2)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Озвучить")
                Spacer(minLength: 8)
                Button {
                    silence()
                    onClose()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .scaledFont(size: 22)
                        .foregroundStyle(Color.brandMuted)
                }
                .accessibilityLabel("Снять выделение")
            }

            if let baseWord {
                Text(meaningsText(for: baseWord))
                    .scaledFont(size: 18)
                    .foregroundColor(.brandDark)
                    .lineLimit(6)
                    .textSelection(.enabled)
            }
            if isEnglish, isSingleWord, !systemTranslatorOn {
                Label(baseWord == nil ? "Нет в словаре" : "Из словаря", systemImage: "character.book.closed")
                    .scaledFont(size: 12)
                    .foregroundColor(Color.brandMuted)
            }
            if let translation {
                Text(baseWord == nil ? translation : String(localized: "Переводчик iOS: \(translation)"))
                    .scaledFont(size: baseWord == nil ? 15 : 13)
                    .foregroundColor(.brandDark.opacity(baseWord == nil ? 0.75 : 0.55))
                    .lineLimit(6)
                    .textSelection(.enabled)
            } else if isTranslating {
                ProgressView()
            } else if rudeHidden {
                Text(AppScope.hasWordLists ? "Переводчик iOS дал грубый перевод, он скрыт. Свой перевод можно ввести через «В словарь»."
                                            : "Переводчик iOS дал грубый перевод, он скрыт. Попробуйте «Толкование».")
                    .scaledFont(size: 13)
                    .foregroundColor(Color.brandMuted)
            } else if failed {
                Text("Не удалось перевести — проверьте, скачан ли нужный язык в настройках iPhone «Перевод».")
                    .scaledFont(size: 13)
                    .foregroundColor(Color.brandMuted)
            }

            if let baseExpression {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Из словаря · \(baseExpression.kind)")
                        .scaledFont(size: 12, weight: .semibold)
                        .foregroundColor(Color.brandMuted)
                    Text("\(baseExpression.text) — \(baseExpression.russian)")
                        .scaledFont(size: 16)
                        .foregroundColor(.brandDark)
                        .lineLimit(4)
                        .textSelection(.enabled)
                }
            }
            if let phraseSentence, ContextMeaning.isAvailable {
                PhraseExplanationView(phrase: text.trimmingCharacters(in: .whitespacesAndNewlines), sentence: phraseSentence,
                                      delay: .milliseconds(500))
                    .id(text)
            }

            if let passage {
                VStack(alignment: .leading, spacing: 3) {
                    Text("В переводе книги")
                        .scaledFont(size: 12, weight: .semibold)
                        .foregroundColor(Color.brandMuted)
                    Text(Self.marked(passage))
                        .scaledFont(size: 15, design: .serif)
                        .foregroundColor(.brandDark.opacity(0.85))
                        .lineLimit(5)
                }
            }

            if isEnteringTranslation {
                if let bookSuggestion, manualTranslation != bookSuggestion {
                    Button { manualTranslation = bookSuggestion } label: {
                        Label("Из перевода книги: «\(bookSuggestion)»", systemImage: "text.quote")
                            .scaledFont(size: 13, weight: .semibold)
                            .lineLimit(1)
                    }
                    .tint(Color.brandTint)
                }
                HStack(spacing: 8) {
                    TextField(isSingleWord ? "Перевод" : "Перевод фразы", text: $manualTranslation)
                        .scaledFont(size: 15)
                        .focused($isTranslationFocused)
                        .submitLabel(.done)
                        .onSubmit(add)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color.brandBackground)
                        .cornerRadius(10)
                    Button("Добавить", action: add)
                        .scaledFont(size: 15, weight: .semibold)
                        .tint(Color.brandTint)
                        .disabled(dictionaryTranslation == nil)
                }
            }

            actionsView

            if isAdded, addedWord != nil, let addedExample {
                addedExampleView(addedExample)
            }
        }
        .padding(14)
        // «Стекло» — обычная стеклянная панель с тоном страницы
        .glassOr(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous)) {
            $0.background(Color.cardBackground)
                .cornerRadius(18)
                .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        }
        .sheet(item: $googlePage) { page in
            SafariSheet(url: page.url)
                .ignoresSafeArea()
        }
        .sheet(item: $definedWord) { defined in
            SystemDefinitionView(term: defined.term)
                .ignoresSafeArea()
        }
        .translationTask(config) { session in
            isTranslating = true
            defer { isTranslating = false }
            do {
                let result = try await session.translate(text).targetText
                if WordTranslator.isRude(result) {
                    rudeHidden = true
                } else {
                    translation = result
                }
            } catch {
                failed = true
            }
        }
        .task(id: text) {
            passage = passageLookup()
            baseWord = findBaseWord()
            await findPhraseContext()
        }
        // Звук слова — заранее, пока вы читаете перевод: «Озвучить» тогда звучит сразу. Пока тянете ручки выделения, не готовим
        .task(id: text) {
            guard isEnglish else { return }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            NeuralVoice.shared.prefetch(text)
        }
        // Закрыли и не крестиком: нажали мимо, перелистнули, ушли из книги
        .onDisappear { silence() }
        .onChange(of: text) { _, _ in
            silence()
            translation = nil
            baseWord = nil
            baseMeanings = []
            failed = false
            rudeHidden = false
            isAdded = false
            copied = false
            isEnteringTranslation = false
            manualTranslation = ""
            addedWord = nil
            addedExample = nil
            phraseSentence = nil
            baseExpression = nil
        }
    }

    /// Выделена фраза в одном предложении — предложение для пояснения и выражение базы в ней
    private func findPhraseContext() async {
        guard isShortPhrase, let context = sentenceLookup() else { return }
        let selected = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard context.sentence.localizedCaseInsensitiveContains(selected) else { return }
        phraseSentence = context.sentence
        let sentence = context.sentence
        let range = context.range
        let found = await Task.detached(priority: .userInitiated) {
            TextWordExtractor.phrases(within: range, in: sentence, index: BookPhrases.bundled).first
        }.value
        guard !Task.isCancelled else { return }
        // Выражения базы — с русским переводом: при переводе на другой язык не показываем
        guard TranslationTarget.usesAppDictionary else { return }
        baseExpression = found.flatMap { BookExpression.make($0, in: sentence, context: modelContext) }
    }

    /// После «В словарь»: пример на карточке и кнопки «ещё в начале / в конце» — до запятой, тире или соседнего предложения абзаца
    private func addedExampleView(_ draft: BookExample.Draft) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Пример на карточке")
                .scaledFont(size: 12, weight: .semibold)
                .foregroundColor(Color.brandMuted)
            Text(Word.attributedExample(draft.text))
                .scaledFont(size: 15, design: .serif)
                .foregroundColor(.brandDark)
                .lineLimit(8)
            HStack(spacing: 16) {
                if draft.canExtend(.start) {
                    Button { changeExample { $0.extend(.start) } } label: {
                        Label("Ещё в начале", systemImage: "arrow.left")
                    }
                }
                if draft.canExtend(.end) {
                    Button { changeExample { $0.extend(.end) } } label: {
                        Label("Ещё в конце", systemImage: "arrow.right")
                    }
                }
            }
            .scaledFont(size: 13, weight: .semibold)
            if draft.isChanged {
                Button { changeExample { $0.reset() } } label: {
                    Label("Как было", systemImage: "arrow.uturn.backward")
                        .scaledFont(size: 13)
                }
            }
        }
        .tint(Color.brandTint)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func changeExample(_ change: (inout BookExample.Draft) -> Void) {
        guard var changed = addedExample, let addedWord else { return }
        change(&changed)
        addedExample = changed
        Haptics.tap()
        addedWord.replaceBookExample(changed.text, source: bookTitle)
        modelContext.saveReporting()
    }

    /// Выделенное слово — в словаре приложения (по словарной форме: ran → run); у нескольких значений — первое
    private func findBaseWord() -> Word? {
        guard isEnglish, isSingleWord, TranslationTarget.usesAppDictionary else { return nil }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard !clean.isEmpty else { return nil }
        // Часть речи — по предложению из книги, а не по слову отдельно: «Well,» в начале фразы — «ну», а не «здоровый»
        let found: (lemma: String, partOfSpeech: String)
        if let context = sentenceLookup(), context.sentence.localizedCaseInsensitiveContains(clean) {
            found = TextWordExtractor.lemma(of: clean, at: context.range, in: context.sentence)
        } else {
            found = TextWordExtractor.lemma(of: clean, at: clean.startIndex..<clean.endIndex, in: clean)
        }
        let matches = modelContext.words(spelled: [found.lemma, clean])
        // Подходящее по предложению значение — первым, остальные — следом
        let fitting = matches.filter { $0.partOfSpeech == found.partOfSpeech }
        baseMeanings = fitting + matches.filter { $0.partOfSpeech != found.partOfSpeech }
        return fitting.first ?? matches.first
    }

    /// До трёх значений слова через точку с запятой, без повторов; первым — подходящее по предложению
    private func meaningsText(for word: Word) -> String {
        var seen = Set<String>()
        let all = ([word] + baseMeanings).map(\.russian).filter { seen.insert($0.lowercased()).inserted }
        return all.prefix(3).joined(separator: "; ")
    }

    /// Перевод книги с подсвеченными переводами выделенного слова
    static func marked(_ passage: BookPassage) -> AttributedString {
        var result = AttributedString(passage.text)
        for highlight in passage.highlights {
            guard let range = Range(highlight, in: result) else { continue }
            result[range].backgroundColor = Color.brandTint.opacity(0.25)
            result[range].inlinePresentationIntent = .stronglyEmphasized
        }
        return result
    }

    /// Google Переводчик с уже вставленным текстом: приложение, если стоит, иначе сайт
    static func googleTranslateURL(_ text: String) -> URL? {
        var components = URLComponents(string: "https://translate.google.com/")
        components?.queryItems = [
            URLQueryItem(name: "sl", value: "en"),
            URLQueryItem(name: "tl", value: TranslationTarget.code),
            URLQueryItem(name: "text", value: text.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "op", value: "translate"),
        ]
        return components?.url
    }

    private var sketch: Bool { AppDesign.isSketch }

    private func silence() {
        guard spokeHere else { return }
        spokeHere = false
        DeviceLog.write("Озвучить: карточка перевода закрыта — стоп")
        TextToSpeechManager.shared.stop()
    }

    private func speak() {
        spokeHere = true
        if isEnglish {
            TextToSpeechManager.shared.speak(text)
        } else if let voice = SpeechSettings.bestVoice(language: language) {
            TextToSpeechManager.shared.preview(text, voice: voice)
        }
    }

    private func openDefinition() {
        definedWord = DefinedWord(term: text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)))
    }

    /// Главное действие — большая кнопка («Карточка» у слова, «Google» у фразы), остальные — ряд кнопок поменьше
    private var actionsView: some View {
        VStack(spacing: 10) {
            if isSingleWord, let onOpenCard {
                primaryButton(String(localized: "Карточка"), icon: "text.book.closed") {
                    silence()
                    onOpenCard()
                }
            } else if isEnglish, !isSingleWord, TranslationTarget.canTranslateEnglish {
                primaryButton("Google", icon: "globe") {
                    if let url = Self.googleTranslateURL(text) { googlePage = GooglePage(url: url) }
                }
            }
            HStack(spacing: 6) {
                if isSingleWord, isEnglish, systemTranslatorOn, TranslationTarget.canTranslateEnglish {
                    miniButton(translation == nil ? String(localized: "Перевести") : String(localized: "Готово"), icon: "character.bubble", disabled: translation != nil || isTranslating) {
                        if config == nil {
                            config = TranslationSession.Configuration(source: Locale.Language(identifier: "en"),
                                                                      target: TranslationTarget.language)
                        } else {
                            config?.invalidate()
                        }
                    }
                }
                // Толкование из словаря iPhone (в неанглийских книгах перевода на русский нет — оно главное)
                if isSingleWord {
                    miniButton(String(localized: "Толкование"), icon: "text.magnifyingglass", action: openDefinition)
                }
                miniButton(copied ? String(localized: "Скопировано") : String(localized: "Копировать"), icon: "doc.on.doc") {
                    UIPasteboard.general.string = text
                    copied = true
                }
                if let onNote {
                    miniButton(String(localized: "Заметка"), icon: "note.text.badge.plus", action: onNote)
                }
                if let onSketch {
                    miniButton(String(localized: "Нарисовать"), icon: "pencil.and.scribble", action: onSketch)
                }
                // Stream: словаря нет (AppScope)
                if isEnglish && fitsDictionary && AppScope.hasWordLists {
                    miniButton(isAdded ? String(localized: "В словаре") : String(localized: "В словарь"), icon: isAdded ? "checkmark.circle.fill" : "plus.circle",
                               disabled: isAdded || (isSingleWord && systemTranslatorOn && translation == nil && !rudeHidden && baseWord == nil && bookSuggestion == nil)) {
                        if dictionaryTranslation != nil {
                            add()
                        } else {
                            // Подсказка из перевода книги или из выражения базы — сразу в поле, поправить можно
                            manualTranslation = bookSuggestion ?? baseExpression?.words.first?.russian ?? ""
                            isEnteringTranslation = true
                            isTranslationFocused = true
                        }
                    }
                }
            }
        }
    }

    private func primaryButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Label(title, systemImage: icon)
                .scaledFont(size: 18, weight: .bold, design: sketch ? .rounded : .default)
                .foregroundColor(sketch ? NewStyle.onYellow : .white)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(sketch ? NewStyle.yellow : Color.brandTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .sketchFrame(sketch, radius: 16, shadow: NewStyle.blue, offset: 3)
        }
        .buttonStyle(.plain)
    }

    private func miniButton(_ title: String, icon: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 4) {
                // Одинаковая высота значка: у «doc.on.doc» он выше остальных и сдвигал подпись вниз
                Image(systemName: icon)
                    .scaledFont(size: 18)
                    .frame(height: 24)
                Text(title)
                    .scaledFont(size: 12, weight: .medium)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 58)
            .padding(.horizontal, 2)
            .background(sketch ? Color.cardBackground : Color.brandBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .sketchFrame(sketch, radius: 12, shadow: NewStyle.blue, offset: 2)
        }
        .buttonStyle(.plain)
        .foregroundColor(.brandDark)
        .disabled(disabled)
        .opacity(disabled && !(title == String(localized: "В словаре") || title == String(localized: "Готово")) ? 0.4 : 1)
    }

    /// Фраза — своим словом в словаре книги, с переводом; учится в тренировках, как слова
    private func add() {
        guard let translation = dictionaryTranslation else { return }
        let list = WordList.named(bookTitle, context: modelContext)
        // Слово из словаря приложения — ссылкой со своим прогрессом, а не копией
        let draft = exampleLookup()
        let example = draft.map(\.text).flatMap { $0.isEmpty ? nil : $0 }
        addedExample = example == nil ? nil : draft
        if isSingleWord, let baseWord, translation == baseWord.russian {
            if !baseWord.lists.contains(where: { $0.id == list.id }) { baseWord.lists.append(list) }
            if let example { baseWord.setBookExample(example, source: bookTitle) }
            modelContext.saveReporting()
            addedWord = baseWord
            isAdded = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            return
        }
        let phrase = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let word = Word(english: phrase, russian: translation.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)),
                        example: example ?? "<b>\(phrase)</b>", cefrLevel: CEFRLevel.c1.rawValue, partOfSpeech: "phrase", isCustom: true)
        if let example { word.setBookExample(example, source: bookTitle) }
        modelContext.insert(word)
        word.lists.append(list)
        modelContext.saveReporting()
        addedWord = word
        isAdded = true
        isEnteringTranslation = false
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}


struct GooglePage: Identifiable {
    let url: URL
    var id: URL { url }
}

/// Системное окно Safari поверх приложения: страница открывается внутри читалки, «Готово» возвращает к книге
struct SafariSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.dismissButtonStyle = .done
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}


/// Панель выделения читалки с поиском места в книге: одна и для страниц, и для прокрутки.
/// Раскладка выделения (`layout`) знает, в каком абзаце главы выделено и где
struct ReaderLookupPanel: View {
    let layout: ReaderPageLayout
    let selected: NSRange
    let plainParagraphs: [String]
    let bookTitle: String
    let language: String
    let passage: (Int, NSRange) -> BookPassage?
    let onOpenCard: () -> Void
    /// «Заметка»: выделенный текст, абзац главы и место в нём
    let onNote: (String, Int, NSRange) -> Void
    /// «Нарисовать»: выделенный текст, абзац главы и место в нём
    var onSketch: ((String, Int, NSRange) -> Void)?
    let onClose: () -> Void

    var body: some View {
        ReaderSelectionPanel(text: layout.string(selected), bookTitle: bookTitle, language: language,
                             passageLookup: { layout.firstParagraphPart(of: selected).flatMap { passage($0.paragraph, $0.range) } },
                             sentenceLookup: {
                                 // Предложение, в котором стоит слово: по нему определяется часть речи и значение
                                 guard let part = layout.firstParagraphPart(of: selected), plainParagraphs.indices.contains(part.paragraph),
                                       let range = Range(part.range, in: plainParagraphs[part.paragraph]) else { return nil }
                                 let paragraph = plainParagraphs[part.paragraph]
                                 let sentenceRange = BookReaderView.sentence(containing: range, in: paragraph)
                                 let sentence = String(paragraph[sentenceRange])
                                 let from = paragraph.distance(from: sentenceRange.lowerBound, to: range.lowerBound)
                                 let length = paragraph.distance(from: range.lowerBound, to: range.upperBound)
                                 guard from >= 0, let start = sentence.index(sentence.startIndex, offsetBy: from, limitedBy: sentence.endIndex) else { return nil }
                                 let end = sentence.index(start, offsetBy: length, limitedBy: sentence.endIndex) ?? sentence.endIndex
                                 return (sentence, start..<end)
                             },
                             exampleLookup: {
                                 // Пример — только если выделение в одном абзаце; через абзацы — без примера, как раньше
                                 guard let part = layout.firstParagraphPart(of: selected), plainParagraphs.indices.contains(part.paragraph),
                                       let range = Range(part.range, in: plainParagraphs[part.paragraph]) else { return nil }
                                 let paragraph = plainParagraphs[part.paragraph]
                                 let trim = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
                                 guard String(paragraph[range]).trimmingCharacters(in: trim)
                                         == layout.string(selected).trimmingCharacters(in: trim) else { return nil }
                                 // Края выделения без пробелов и знаков: «<b>stepped into</b>», а не «<b> stepped into,</b>»
                                 var lower = range.lowerBound, upper = range.upperBound
                                 while lower < upper, paragraph[lower].unicodeScalars.allSatisfy(trim.contains) { lower = paragraph.index(after: lower) }
                                 while upper > lower, paragraph[paragraph.index(before: upper)].unicodeScalars.allSatisfy(trim.contains) {
                                     upper = paragraph.index(before: upper)
                                 }
                                 guard lower < upper else { return nil }
                                 return BookExample.Draft(paragraph: paragraph, word: lower..<upper)
                             },
                             // Stream: карточки слова нет — и кнопки «Карточка» (AppScope)
                             onOpenCard: AppScope.hasWordCard ? onOpenCard : nil,
                             onNote: {
                                 if let part = layout.firstParagraphPart(of: selected) {
                                     onNote(layout.string(selected), part.paragraph, part.range)
                                 }
                                 onClose()
                             },
                             onSketch: onSketch.map { sketch in
                                 {
                                     if let part = layout.firstParagraphPart(of: selected) {
                                         sketch(layout.string(selected), part.paragraph, part.range)
                                     }
                                     onClose()
                                 }
                             },
                             onClose: onClose)
    }
}
