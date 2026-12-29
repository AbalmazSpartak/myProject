import SwiftUI
import SwiftData
@preconcurrency import Translation

/// Карточка выделенного текста — одна вместо меню у слова и панели «Перевести». Сразу видно перевод (слово — из словаря
/// приложения, фраза — кнопка Google), под ним пять цветов маркера (нажатие закрашивает) и действия с подписями.
/// Где встать — решает ReaderSelectionCardHost. Макет — design/stream-reader-menu
struct ReaderSelectionCard: View {
    /// Настройка: переводчик iOS вместо словаря; по умолчанию выключена
    static let systemTranslatorKey = "selection_system_translator"

    let layout: ReaderPageLayout
    let selected: NSRange
    let plainParagraphs: [String]
    /// Заметки главы: по ним видно, закрашено ли выделенное и чем
    let noted: [Int: [NoteMark]]
    let bookTitle: String
    let language: String
    /// Место в переводе книги, если он добавлен
    let passageLookup: (Int, NSRange) -> BookPassage?
    /// Маркер: выделенный текст, абзац главы, место в нём, цвет и вид
    let onHighlight: (String, Int, NSRange, NoteColor, NoteStyle) -> Void
    let onRemoveHighlight: (Int, NSRange) -> Void
    let onNote: (String, Int, NSRange) -> Void
    let onSketch: (String, Int, NSRange) -> Void
    let onSearch: (String) -> Void
    /// Полная карточка слова, как при нажатии (не в Stream)
    let onOpenCard: () -> Void
    let onClose: () -> Void

    @Environment(\.modelContext) private var modelContext
    @AppStorage(ReaderSelectionCard.systemTranslatorKey) private var usesSystemTranslator = false
    @AppStorage(NoteColor.lastKey) private var colorRaw = NoteColor.yellow.rawValue
    @AppStorage(NoteStyle.lastKey) private var styleRaw = NoteStyle.fill.rawValue

    /// Слово из словаря приложения — его перевод показывается сразу
    @State private var baseWord: Word?
    /// Все значения слова из словаря, подходящее по предложению — первым
    @State private var baseMeanings: [Word] = []
    /// Словарь уже посмотрели: слова там может и не быть
    @State private var didLookUp = false
    /// Переводчик iOS
    @State private var translation: String?
    @State private var config: TranslationSession.Configuration?
    @State private var isTranslating = false
    @State private var failed = false
    @State private var rudeHidden = false
    /// Язык для переводчика iOS ещё не скачан: перевод — по кнопке, iPhone спросит про загрузку
    @State private var needsDownload = false
    /// Озвучку начали отсюда — закрыли карточку, и она замолкает
    @State private var spokeHere = false
    @State private var passage: BookPassage?
    /// Предложение, в котором целиком лежит выделенная фраза: по нему Apple Intelligence поясняет фразу
    @State private var phraseSentence: String?
    /// Выражение базы внутри выделенной фразы (выделили «gave it up» → give up): перевод и вид — из базы
    @State private var baseExpression: BookExpression?
    // «В словарь» (не в Stream)
    @State private var isAdded = false
    @State private var isEnteringTranslation = false
    @State private var manualTranslation = ""
    @FocusState private var isTranslationFocused: Bool
    /// Добавленное слово или фраза и пример на его карточке — пример можно дотянуть сразу после добавления
    @State private var addedWord: Word?
    @State private var addedExample: BookExample.Draft?

    // MARK: - Что выделено

    private var text: String { layout.string(selected) }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var part: (paragraph: Int, range: NSRange)? { layout.firstParagraphPart(of: selected) }
    private var isEnglish: Bool { language == BookLanguage.english }
    private var isSingleWord: Bool { trimmed.split(whereSeparator: \.isWhitespace).count == 1 }

    /// Фраза 2–6 слов: её поясняет Apple Intelligence и в ней ищется выражение базы. Пояснение приходит позже,
    /// и карточка подрастает
    var isShortPhrase: Bool {
        isEnglish && (2...6).contains(text.split(whereSeparator: \.isWhitespace).count)
    }

    /// Маркер, который уже лежит на выделенном
    private var mark: NoteMark? {
        guard let part else { return nil }
        return noted[part.paragraph]?.first { NSIntersectionRange($0.range, part.range).length > 0 }
    }

    /// Переводчик iOS вместо словаря: по настройке, а в Stream не на русский — всегда (словарь приложения русский)
    private var systemTranslatorOn: Bool { usesSystemTranslator || !TranslationTarget.usesAppDictionary }

    /// Перевод крупно: из словаря, а без него — от переводчика iOS
    private var headline: String? { baseWord.map(meaningsText(for:)) ?? translation }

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

    private var sketch: Bool { AppDesign.isSketch }

    // MARK: - Карточка

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                header
                details
                markers
                LXDivider()
            }
            .padding(.horizontal, 18)
            actions
                .padding(.horizontal, 6)
            if isAdded, addedWord != nil, let addedExample {
                addedExampleView(addedExample)
                    .padding(.horizontal, 18)
            }
        }
        .padding(.top, 14)
        .padding(.bottom, 8)
        // Очень крупный текст iPhone: дальше карточка закрыла бы всю страницу
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        // «Стекло» — обычная стеклянная панель с тоном страницы
        .glassOr(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous)) {
            // Тень — у подложки: у всей карточки она легла бы и на кнопки внутри
            $0.background {
                RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color.cardBackground)
                    .shadow(color: .black.opacity(sketch ? 0 : 0.16), radius: 14, y: 4)
            }
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(sketch ? Color.clear : Color.brandBorder, lineWidth: 1))
                .sketchFrame(sketch, radius: 26, shadow: NewStyle.blue, offset: 3)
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
        // Словарь — до первого кадра: перевод появляется вместе с карточкой
        .onAppear(perform: lookUp)
        .task(id: text) {
            passage = part.flatMap { passageLookup($0.paragraph, $0.range) }
            await translateIfReady()
            await findPhraseContext()
        }
        // Звук слова — заранее, пока читают перевод: «Озвучить» тогда звучит сразу
        .task(id: text) {
            guard isEnglish else { return }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            NeuralVoice.shared.prefetch(text)
        }
        // Закрыли и не крестиком: нажали мимо, перелистнули, ушли из книги
        .onDisappear { silence() }
        .onChange(of: text) { _, _ in reset() }
        .accessibilityElement(children: .contain)
    }

    // MARK: - Слово и перевод

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(trimmed)
                    .scaledFont(size: 17, design: .serif)
                    .foregroundStyle(Color.brandMuted)
                    .lineLimit(headline == nil ? 4 : 2)
                if let headline {
                    Text(headline)
                        .scaledFont(size: 20, weight: .semibold)
                        .foregroundStyle(Color.brandDark)
                        .lineLimit(4)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            circleButton("speaker.wave.2.fill", String(localized: "Озвучить"), isBusy: NeuralVoice.shared.isPreparing) {
                spokeHere = true
                ReaderSelectionActions.speak(text, language: language)
            }
            circleButton("xmark", String(localized: "Снять выделение")) {
                silence()
                onClose()
            }
        }
    }

    /// Нейроголос готовит звук — вместо динамика кружок: видно, что нажатие сработало. Значок остаётся на месте (невидимым)
    private func circleButton(_ icon: String, _ title: String, isBusy: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: icon)
                .scaledFont(size: 16, weight: .semibold)
                .opacity(isBusy ? 0 : 1)
                .overlay { if isBusy { ProgressView().controlSize(.small).tint(.brandDark) } }
                .foregroundStyle(Color.brandDark)
                .frame(width: 40, height: 40)
                .background(Color.brandFill, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    @ViewBuilder
    private var details: some View {
        if isTranslating {
            ProgressView()
        } else if rudeHidden {
            note(AppScope.hasWordLists ? String(localized: "Переводчик iOS дал грубый перевод, он скрыт. Свой перевод можно ввести через «В словарь».")
                                       : String(localized: "Переводчик iOS дал грубый перевод, он скрыт. Попробуйте «Толкование»."))
        } else if failed {
            note(String(localized: "Не удалось перевести — проверьте, скачан ли нужный язык в настройках iPhone «Перевод»."))
        } else if needsDownload, translation == nil {
            LXButton(title: String(localized: "Перевести"), systemImage: "translate", action: requestTranslation)
        } else if didLookUp, isEnglish, isSingleWord, baseWord == nil, !systemTranslatorOn {
            note(String(localized: "Нет в словаре. Попробуйте «Толкование»."))
        }
        if baseWord != nil, let translation { note(String(localized: "Переводчик iOS: \(translation)")) }
        // Фраза: словарь её не переведёт, а Google справляется с книжными фразами лучше переводчика iOS
        if !isSingleWord, let page = ReaderSelectionActions.google(text, language: language) {
            LXButton(title: String(localized: "Перевести в Google"), systemImage: "translate") { ReaderSelectionActions.open(page) }
        }
        if let baseExpression {
            labelled(String(localized: "Из словаря · \(baseExpression.kind)")) {
                Text("\(baseExpression.text) — \(baseExpression.russian)")
                    .scaledFont(size: 16)
                    .lineLimit(4)
                    .textSelection(.enabled)
            }
        }
        if let phraseSentence, ContextMeaning.isAvailable {
            PhraseExplanationView(phrase: trimmed, sentence: phraseSentence, delay: .milliseconds(500))
                .id(text)
        }
        if let passage {
            labelled(String(localized: "В переводе книги")) {
                Text(Self.marked(passage))
                    .scaledFont(size: 15, design: .serif)
                    .lineLimit(5)
            }
        }
        learning
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .scaledFont(size: 14)
            .foregroundStyle(Color.brandMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func labelled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(Color.brandMuted)
            content()
                .foregroundStyle(Color.brandDark)
        }
    }

    // MARK: - Маркер

    /// Нажали на цвет — закрашено сразу. Справа — вид маркера; у закрашенного вместо него «Убрать» (вид — в «Ещё»)
    private var markers: some View {
        HStack(spacing: 6) {
            ForEach(NoteColor.allCases) { item in
                let isOn = mark?.noteColor == item
                Button {
                    Haptics.tap()
                    colorRaw = item.rawValue
                    highlight(item, mark?.style ?? markerStyle)
                } label: {
                    Circle()
                        .fill(item.color)
                        .frame(width: 30, height: 30)
                        .overlay { if isOn { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.black.opacity(0.8)) } }
                        .overlay { if isOn { Circle().stroke(Color.brandDark.opacity(0.7), lineWidth: 2).padding(-4) } }
                        .frame(width: 38, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.name)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
            Spacer(minLength: 4)
            if mark == nil {
                styleMenu
            } else {
                Button {
                    Haptics.tap()
                    if let part { onRemoveHighlight(part.paragraph, part.range) }
                } label: {
                    Label("Убрать", systemImage: "trash")
                        .scaledFont(size: 14, weight: .semibold)
                        .lineLimit(1)
                        .foregroundStyle(Color.brandDark)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 38)
                        .background(Color.brandFill, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Убрать выделение")
            }
        }
        .padding(.leading, -4)
    }

    private var markerColor: NoteColor { NoteColor(rawValue: colorRaw) ?? .yellow }
    private var markerStyle: NoteStyle { NoteStyle(rawValue: styleRaw) ?? .fill }

    private func highlight(_ color: NoteColor, _ style: NoteStyle) {
        guard let part else { return }
        onHighlight(text, part.paragraph, part.range, color, style)
    }

    /// Вид маркера: заливка, подчёркивание, волнистая. Выбрали — сразу закрашено последним цветом
    private var styleMenu: some View {
        LXMenu {
            stylePicker
        } label: {
            HStack(spacing: 6) {
                styleSample
                Image(systemName: "chevron.up.chevron.down")
                    .scaledFont(size: 11, weight: .semibold)
                    .foregroundStyle(Color.brandMuted)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 38)
            .background(Color.brandFill, in: Capsule())
            .contentShape(Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Вид маркера")
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityValue(markerStyle.name)
    }

    private var stylePicker: some View {
        LXMenuPicker(title: String(localized: "Вид маркера"),
                     selection: Binding(get: { mark?.style ?? markerStyle }, set: { style in
                         styleRaw = style.rawValue
                         highlight(mark?.noteColor ?? markerColor, style)
                     }), options: NoteStyle.allCases) { style in
            Label(style.name, systemImage: style.icon)
        }
    }

    private var styleSample: some View {
        Text(verbatim: "A")
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(markerStyle == .fill ? Color.black.opacity(0.85) : Color.brandDark)
            .frame(width: 21, height: 21)
            .background { if markerStyle == .fill { RoundedRectangle(cornerRadius: 4, style: .continuous).fill(markerColor.color) } }
            .overlay(alignment: .bottom) {
                switch markerStyle {
                case .fill: EmptyView()
                case .underline: Rectangle().fill(markerColor.color).frame(width: 14, height: 2.5)
                case .wavy: MarkerWave().stroke(markerColor.color, lineWidth: 2).frame(width: 14, height: 4).offset(y: 1)
                }
            }
    }

    // MARK: - Действия

    private var actions: some View {
        HStack(alignment: .top, spacing: 0) {
            action("doc.on.doc", String(localized: "Копировать")) {
                UIPasteboard.general.string = text
                onClose()
            }
            action("square.and.pencil", String(localized: "Заметка")) {
                if let part { onNote(text, part.paragraph, part.range) }
                onClose()
            }
            action("character.book.closed", String(localized: "Толкование")) {
                ReaderSelectionActions.define(trimmed.trimmingCharacters(in: .punctuationCharacters))
            }
            action("magnifyingglass", String(localized: "Найти")) {
                onSearch(trimmed)
                onClose()
            }
            LXMenu {
                Button {
                    if let part { onSketch(text, part.paragraph, part.range) }
                    onClose()
                } label: {
                    Label("Нарисовать", systemImage: "pencil.and.scribble")
                }
                // У фразы Google — большой кнопкой выше
                if isSingleWord, let page = ReaderSelectionActions.google(text, language: language) {
                    Button { ReaderSelectionActions.open(page) } label: {
                        Label("Открыть в Google", systemImage: "globe")
                    }
                }
                Button {
                    ReaderSelectionActions.share(text)
                    onClose()
                } label: {
                    Label("Поделиться", systemImage: "square.and.arrow.up")
                }
                if mark != nil {
                    Section(String(localized: "Вид маркера")) { stylePicker }
                }
            } label: {
                actionLabel("ellipsis", String(localized: "Ещё"))
            }
            .menuOrder(.fixed)
            .buttonStyle(.plain)
        }
    }

    private func action(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            actionLabel(icon, title)
        }
        .buttonStyle(.plain)
    }

    private func actionLabel(_ icon: String, _ title: String) -> some View {
        VStack(spacing: 4) {
            // Место — по самому высокому значку: подписи в одну линию и при крупном тексте iPhone
            Image(systemName: "doc.on.doc")
                .scaledFont(size: 20)
                .hidden()
                .frame(minHeight: 25)
                .overlay { Image(systemName: icon).scaledFont(size: 20).fixedSize() }
            Text(title)
                .scaledFont(size: 12, weight: .medium)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .dynamicTypeSize(...DynamicTypeSize.large)
        }
        .foregroundStyle(Color.brandDark)
        .padding(.horizontal, 1)
        .frame(maxWidth: .infinity, minHeight: 50)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    // MARK: - Перевод: словарь, переводчик iOS, выражения

    private func lookUp() {
        baseWord = findBaseWord()
        didLookUp = true
    }

    /// Язык переводчика iOS уже скачан — перевод сразу, без кнопки; нет — кнопкой: iPhone спросит про загрузку языка
    private func translateIfReady() async {
        guard isSingleWord, isEnglish, systemTranslatorOn, TranslationTarget.canTranslateEnglish else { return }
        let status = await LanguageAvailability().status(from: Locale.Language(identifier: "en"), to: TranslationTarget.language)
        guard !Task.isCancelled else { return }
        switch status {
        case .installed: requestTranslation()
        case .supported: needsDownload = true
        default: failed = baseWord == nil
        }
    }

    private func requestTranslation() {
        if config == nil {
            config = TranslationSession.Configuration(source: Locale.Language(identifier: "en"), target: TranslationTarget.language)
        } else {
            config?.invalidate()
        }
    }

    private func reset() {
        silence()
        translation = nil
        baseMeanings = []
        failed = false
        rudeHidden = false
        needsDownload = false
        isAdded = false
        isEnteringTranslation = false
        manualTranslation = ""
        addedWord = nil
        addedExample = nil
        phraseSentence = nil
        baseExpression = nil
        lookUp()
    }

    private func silence() {
        guard spokeHere else { return }
        spokeHere = false
        DeviceLog.write("Озвучить: карточка перевода закрыта — стоп")
        TextToSpeechManager.shared.stop()
    }

    /// Предложение, в котором стоит выделенное, и место в нём: по нему определяется часть речи и значение
    private func sentenceContext() -> (sentence: String, range: Range<String.Index>)? {
        guard let part, plainParagraphs.indices.contains(part.paragraph),
              let range = Range(part.range, in: plainParagraphs[part.paragraph]) else { return nil }
        let paragraph = plainParagraphs[part.paragraph]
        let sentenceRange = BookReaderView.sentence(containing: range, in: paragraph)
        let sentence = String(paragraph[sentenceRange])
        let from = paragraph.distance(from: sentenceRange.lowerBound, to: range.lowerBound)
        let length = paragraph.distance(from: range.lowerBound, to: range.upperBound)
        guard from >= 0, let start = sentence.index(sentence.startIndex, offsetBy: from, limitedBy: sentence.endIndex) else { return nil }
        let end = sentence.index(start, offsetBy: length, limitedBy: sentence.endIndex) ?? sentence.endIndex
        return (sentence, start..<end)
    }

    /// Выделена фраза в одном предложении — предложение для пояснения и выражение базы в ней
    private func findPhraseContext() async {
        guard isShortPhrase, let context = sentenceContext() else { return }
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

    /// Выделенное слово — в словаре приложения (по словарной форме: ran → run); у нескольких значений — первое
    private func findBaseWord() -> Word? {
        guard isEnglish, isSingleWord, TranslationTarget.usesAppDictionary else { return nil }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard !clean.isEmpty else { return nil }
        // Часть речи — по предложению из книги, а не по слову отдельно: «Well,» в начале фразы — «ну», а не «здоровый»
        let found: (lemma: String, partOfSpeech: String)
        if let context = sentenceContext(), context.sentence.localizedCaseInsensitiveContains(clean) {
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

    // MARK: - «Карточка» и «В словарь» (не в Stream, AppScope)

    /// Фразу — в словарь; целый абзац там ни к чему
    private var fitsDictionary: Bool { text.split(separator: " ").count <= 12 }

    @ViewBuilder
    private var learning: some View {
        if AppScope.hasWordCard, isSingleWord {
            LXButton(title: String(localized: "Карточка"), systemImage: "text.book.closed") {
                silence()
                onOpenCard()
            }
        }
        if AppScope.hasWordLists, isEnglish, fitsDictionary {
            LXButton(title: isAdded ? String(localized: "В словаре") : String(localized: "В словарь"),
                     systemImage: isAdded ? "checkmark.circle.fill" : "plus.circle", style: .outline, isEnabled: !isAdded) {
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
    }

    /// Пример для карточки — только если выделение в одном абзаце; через абзацы — без примера
    private func exampleDraft() -> BookExample.Draft? {
        guard let part, plainParagraphs.indices.contains(part.paragraph),
              let range = Range(part.range, in: plainParagraphs[part.paragraph]) else { return nil }
        let paragraph = plainParagraphs[part.paragraph]
        let trim = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        guard String(paragraph[range]).trimmingCharacters(in: trim) == text.trimmingCharacters(in: trim) else { return nil }
        // Края выделения без пробелов и знаков: «<b>stepped into</b>», а не «<b> stepped into,</b>»
        var lower = range.lowerBound, upper = range.upperBound
        while lower < upper, paragraph[lower].unicodeScalars.allSatisfy(trim.contains) { lower = paragraph.index(after: lower) }
        while upper > lower, paragraph[paragraph.index(before: upper)].unicodeScalars.allSatisfy(trim.contains) {
            upper = paragraph.index(before: upper)
        }
        guard lower < upper else { return nil }
        return BookExample.Draft(paragraph: paragraph, word: lower..<upper)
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

    /// Фраза — своим словом в словаре книги, с переводом; учится в тренировках, как слова
    private func add() {
        guard let translation = dictionaryTranslation else { return }
        let list = WordList.named(bookTitle, context: modelContext)
        // Слово из словаря приложения — ссылкой со своим прогрессом, а не копией
        let draft = exampleDraft()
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

/// Где стоит карточка выделения: внизу, над мини-плеером; закрыла бы выделенное — вверху.
/// Решает один раз, когда появилась: дальше карточка может подрасти (пояснение фразы), но не прыгает
struct ReaderSelectionCardHost: View {
    /// Верх и низ выделенного — в координатах области текста
    let selectionTop: CGFloat
    let selectionBottom: CGFloat
    /// Сколько внизу занято мини-плеером
    let bottomInset: CGFloat
    let card: ReaderSelectionCard

    @State private var height: CGFloat?

    /// «Ручки» выделения торчат выше и ниже строки
    private static let handle: CGFloat = 16
    /// Запас под пояснение фразы: оно приходит, когда карточка уже на месте
    private static let growth: CGFloat = 90
    private static let margin: CGFloat = 8

    var body: some View {
        GeometryReader { proxy in
            card
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
                    guard height == nil, new > 0 else { return }
                    withAnimation(.easeOut(duration: 0.18)) { height = new }
                }
                .opacity(height == nil ? 0 : 1)
                .frame(maxWidth: 560)
                .padding(.horizontal, 10)
                .padding(.top, Self.margin)
                .padding(.bottom, Self.margin + bottomInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isOnTop(area: proxy.size.height) ? .top : .bottom)
        }
        .transition(.opacity)
    }

    private func isOnTop(area: CGFloat) -> Bool {
        guard let shown = height else { return false }
        let height = shown + (card.isShortPhrase ? Self.growth : 0)
        let hiddenBelow = selectionBottom + Self.handle - (area - bottomInset - Self.margin - height)
        guard hiddenBelow > 0 else { return false }
        // Выделено полстраницы — карточка закроет что-нибудь в любом случае: туда, где закроет меньше
        let hiddenAbove = Self.margin + height - (selectionTop - Self.handle)
        return hiddenAbove < hiddenBelow
    }
}

private extension NoteStyle {
    var icon: String {
        switch self {
        case .fill: "a.square.fill"
        case .underline: "underline"
        case .wavy: "water.waves"
        }
    }
}

/// Волнистая линия под буквой — образец «волнистой» на кнопке вида маркера
nonisolated private struct MarkerWave: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let step = rect.width / 4
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        for index in 0..<4 {
            let x = rect.minX + step * CGFloat(index)
            path.addQuadCurve(to: CGPoint(x: x + step, y: rect.midY),
                              control: CGPoint(x: x + step / 2, y: index.isMultiple(of: 2) ? rect.minY : rect.maxY))
        }
        return path
    }
}
