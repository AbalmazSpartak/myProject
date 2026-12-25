import SwiftUI
import SwiftData
@preconcurrency import Translation

/// Карточка слова из книги: словарная форма, перевод (из базы или переводчиком iOS), предложение (перевод — в Google) и «В словарь книги»
struct WordLookupView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @Query private var lists: [WordList]

    let tapped: TappedWord
    let bookTitle: String
    /// Читать книгу вслух с этого слова
    var onReadFromHere: (() -> Void)?

    @State private var lemma = ""
    @State private var partOfSpeech = ""
    /// Это слово в основной базе — перевод и уровень оттуда
    @State private var baseWord: Word?
    /// Своя запись для формы из текста («was» рядом с «be»): из неё — перевод и подпись; в словарь и в список книги идёт начальная форма
    @State private var formWord: Word?
    @State private var translation = ""
    @State private var config: TranslationSession.Configuration?
    @State private var isTranslating = false
    @State private var translationFailed = false
    /// Переводчик выдал несуществующее слово, транслит или грубость — просим проверить
    @State private var translationDoubtful = false
    /// Значение в этом предложении: Apple Intelligence (по-английски от модели, по-русски от переводчика)
    /// или, где его нет, ИИ-подсказка с сервера (сразу оба)
    @State private var contextEnglish: String?
    @State private var contextRussian: String?
    @State private var isFindingContext = false
    @State private var contextFromCloud = false
    /// ИИ-подсказка не пришла: запас на сегодня кончился или нет сети
    @State private var cloudMessage: String?
    @AppStorage(CloudContext.enabledKey) private var aiHints = false
    /// Скорость слов — та же, что в «Озвучке»
    @AppStorage(SpeechSettings.rateKey) private var speechRate = SpeechSettings.defaultRate
    /// 0 — обычные три скорости; иначе очень медленное слово (0,3× или 0,5×)
    @AppStorage(SpeechSettings.wordSlowKey) private var slowFactor = 0.0
    @AppStorage(AppMode.storageKey) private var mode = AppMode.learning
    /// Разговорная форма старой книги (knowed, a-going, de) — плашка с обычной формой и урок
    @State private var colloquial: ColloquialForm?
    /// То же место в переводе книги; подсветка уточняется, когда известен перевод слова (из базы или переводчика)
    @State private var passage: BookPassage?
    @State private var lesson: CommunityTopic?
    /// Пример, расширенный читателем; пока не трогали — как выбрала читалка (tapped.example)
    @State private var editedExample: BookExample.Draft?
    /// Слово, добавленное из этого окна: расширенный после добавления пример сразу сохраняется в него
    @State private var addedWord: Word?
    /// Выражение из базы, в которое входит слово («gave» в «gave it up» → give up): показывается первым, слово — под ним
    @State private var expression: BookExpression?

    private var bookList: WordList? {
        let name = bookTitle.trimmingCharacters(in: .whitespaces)
        return lists.first { $0.name.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(name) == .orderedSame }
    }

    private var isAdded: Bool {
        bookList?.words.contains { $0.english.caseInsensitiveCompare(lemma) == .orderedSame } ?? false
    }

    private var isExpressionAdded: Bool {
        guard let expression, let words = bookList?.words else { return false }
        return words.contains { word in expression.words.contains { $0.persistentModelID == word.persistentModelID } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let expression {
                    ExpressionCard(expression: expression, sentence: tapped.sentence, isAdded: isExpressionAdded, onAdd: addExpression)
                }
                wordHeader
                if let colloquial {
                    colloquialBanner(colloquial)
                }
                // «Как читать» — по слову из текста, как и заголовок и звук карточки (транскрипция из правил, не словарная форма)
                ReadingBreakdownView(word: tapped.word, lemma: tapped.word, transcription: nil,
                                     translation: (formWord ?? baseWord)?.russian ?? translation)
                translationBlock
                if let passage {
                    bookTranslationBlock(passage)
                }
                if isFindingContext || contextEnglish != nil {
                    contextBlock
                } else if aiHints && mode == .learning {
                    // В «Чтении» переключатель ИИ-подсказок спрятан — и кнопки нет
                    cloudButton
                }
                sentenceBlock
                // В Stream словаря нет — и кнопки «В словарь» (AppScope)
                if AppScope.hasWordLists { addButton }
            }
            .padding(22)
        }
        .background(Color.brandBackground.ignoresSafeArea())
        .task { prepare() }
        // Карточку закрыли — слово или предложение не договариваем
        .onDisappear { TextToSpeechManager.shared.stop() }
        .translationTask(config) { session in
            await translate(with: session)
        }
        .sheet(item: $lesson) { topic in
            TopicView(topic: topic, backTitle: "Слово")
                .appThemedColorScheme()
        }
    }

    // MARK: - Разговорная форма

    private func colloquialBanner(_ form: ColloquialForm) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "text.bubble.fill")
                    .foregroundColor(ColloquialRule.color)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Разговорная форма · \(form.rule.title)")
                        .scaledFont(size: 12, weight: .semibold)
                        .foregroundColor(Color.brandMuted)
                    (Text(tapped.word) + Text(" = ") + Text(form.standard).bold() + Text(form.note.map { " (\($0))" } ?? ""))
                        .scaledFont(size: 15)
                        .foregroundColor(.brandDark)
                }
            }
            Button(action: openLesson) {
                Label("Урок: «Разговорный английский в старых книгах»", systemImage: "book.pages")
                    .scaledFont(size: 14, weight: .semibold)
                    .multilineTextAlignment(.leading)
            }
            .tint(Color.brandTint)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ColloquialRule.color.opacity(0.08))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(ColloquialRule.color.opacity(0.3), lineWidth: 1))
        .cornerRadius(12)
    }

    private func openLesson() {
        let id = BuiltInTopics.colloquialID
        var descriptor = FetchDescriptor<CommunityTopic>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        lesson = try? modelContext.fetch(descriptor).first
    }

    /// Форма по слову и знакам вокруг него в предложении: апостроф показывает проглоченный звук (goin’, ’em)
    private static func colloquialForm(_ tapped: TappedWord) -> ColloquialForm? {
        let sentence = tapped.sentence
        let before = tapped.range.lowerBound > sentence.startIndex ? sentence[sentence.index(before: tapped.range.lowerBound)] : nil
        let after = String(sentence[tapped.range.upperBound...].prefix(2))
        return ColloquialForms.form(tapped.word, before: before, after: after, singleQuotes: sentence.contains("‘"))
    }

    // MARK: - Слово

    private var wordHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                // Заголовок, транскрипция, звук и «Как читать» — всё про слово из текста («was»), а не про словарную форму («be»).
                // Словарная форма нужна только для перевода и кнопок «В словарь»
                Text(tapped.word)
                    .scaledFont(size: 28, weight: .semibold, design: .serif)
                    .foregroundColor(.brandDark)
                HStack(spacing: 8) {
                    if let ipa = formTranscription {
                        Text("/\(ipa)/")
                    }
                    if !partOfSpeech.isEmpty {
                        Text(partOfSpeech).italic()
                    }
                }
                .scaledFont(size: 14)
                .foregroundColor(Color.brandMuted)
                speedChips
                    .padding(.top, 4)
            }
            Spacer()
            Button {
                TextToSpeechManager.shared.speak(tapped.word)
            } label: {
                // Значок остаётся на месте (невидимым), кружок — поверх него: иначе строка меняет высоту и карточка дёргается
                Image(systemName: "speaker.wave.2")
                    .scaledFont(size: 20)
                    .opacity(NeuralVoice.shared.isPreparing ? 0 : 1)
                    .overlay { if NeuralVoice.shared.isPreparing { ProgressView().controlSize(.small) } }
                    .foregroundStyle(AppDesign.isSketch ? Color.brandDark : Color.brandOnSoft)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(AppDesign.isSketch ? NewStyle.pastels[1] : Color.brandAccent))
                    .overlay { if AppDesign.isSketch { Circle().stroke(NewStyle.outline, style: NewStyle.stroke) } }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Озвучить")
            // Звук слова готовится, пока карточка открыта: нажатие звучит сразу
            .task(id: "\(tapped.word)|\(speechRate)|\(slowFactor)") {
                NeuralVoice.shared.prefetch(tapped.word)
            }
        }
    }

    /// Скорость слова: опыт 0,3× и 0,5× (только слово), дальше крайние и обычная точки ползунка «Озвучки» (0,75× · 1× · 1,25×)
    private static let speeds: [(slow: Double?, rate: Double, title: String)] = [
        (0.3, SpeechSettings.defaultRate, "0,3×"), (0.5, SpeechSettings.defaultRate, "0,5×"),
        (nil, SpeechSettings.rateRange.lowerBound, "0,75×"), (nil, SpeechSettings.defaultRate, "1×"), (nil, SpeechSettings.rateRange.upperBound, "1,25×")
    ]

    private var speedChips: some View {
        let nearest = slowFactor > 0 ? Self.speeds.first { $0.slow == slowFactor }?.title
            : Self.speeds.filter { $0.slow == nil }.min { abs($0.rate - speechRate) < abs($1.rate - speechRate) }?.title
        return HStack(spacing: 6) {
            ForEach(Self.speeds, id: \.title) { option in
                let selected = option.title == nearest
                Button {
                    setSpeed(option.rate, slow: option.slow)
                } label: {
                    Text(option.title)
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(selected ? (AppDesign.isSketch ? NewStyle.onYellow : Color.white)
                                                  : (AppDesign.isSketch ? Color.brandDark : Color.brandOnSoft))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(selected ? (AppDesign.isSketch ? NewStyle.yellow : Color.brandTint)
                                                            : (AppDesign.isSketch ? NewStyle.pastels[1] : Color.brandAccent)))
                        .overlay { if AppDesign.isSketch { Capsule().stroke(NewStyle.outline, style: NewStyle.stroke) } }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Скорость \(option.title)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    /// Новая скорость слов (общая с «Озвучкой») и сразу слово этой скоростью.
    /// Скорость чтения книги вслух, пока она не выбрана отдельно, повторяет скорость слов — закрепляем её, чтобы книга не ускорилась
    private func setSpeed(_ rate: Double, slow: Double?) {
        Haptics.tap()
        if UserDefaults.standard.object(forKey: SpeechSettings.bookRateKey) == nil {
            UserDefaults.standard.set(SpeechSettings.bookRate, forKey: SpeechSettings.bookRateKey)
        }
        // 0,3× и 0,5× — только для слова: общую скорость «Озвучки» и книгу не трогают
        slowFactor = slow ?? 0
        if slow == nil { speechRate = rate }
        TextToSpeechManager.shared.speak(tapped.word)
    }

    /// Транскрипция слова из текста — по тем же правилам, что и «Как читать»; для слов вне словаря произношения не показываем
    /// (словарная транскрипция относится к другой форме: у «was» была бы /bi/ от «be»)
    private var formTranscription: String? {
        guard let reading = ReadingRules.reading(for: tapped.word), !reading.isGuess else { return nil }
        let ipa = ReadingRules.ipa(reading.phones)
        return ipa.isEmpty ? nil : ipa
    }

    /// Слово из текста — не начальная форма (was → be, went → go); у слов с разговорной формой пояснение уже в плашке
    private var isOtherForm: Bool {
        colloquial == nil && !lemma.isEmpty && lemma.caseInsensitiveCompare(tapped.word) != .orderedSame
    }

    @ViewBuilder
    private var translationBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let shown = formWord ?? baseWord {
                HStack(spacing: 8) {
                    Text("Из базы")
                    Text(shown.cefrLevel).bold().foregroundColor(Color.brandTint)
                }
                .scaledFont(size: 12, weight: .semibold)
                .foregroundColor(Color.brandMuted)
                Text(shown.russian)
                    .scaledFont(size: 20, design: .serif)
                    .foregroundColor(.brandDark)
                if isOtherForm {
                    Text("«\(tapped.word)» — форма слова «\(lemma)»")
                        .scaledFont(size: 13)
                        .foregroundColor(Color.brandMuted)
                }
            } else {
                Text(isTranslating ? "Перевожу…" : translationFailed ? "Переводчик недоступен — впишите перевод"
                     : translationDoubtful ? "Перевод под вопросом — проверьте" : "Перевод")
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundColor(Color.brandMuted)
                TextField("перевод", text: $translation)
                    .scaledFont(size: 20, design: .serif)
                    .foregroundColor(.brandDark)
                // В переводе книги нашлось это слово — можно взять оттуда
                if let lemma = passage?.lemma, translation.caseInsensitiveCompare(lemma) != .orderedSame {
                    Button { translation = lemma } label: {
                        Label("Из перевода книги: «\(lemma)»", systemImage: "text.quote")
                            .scaledFont(size: 13, weight: .semibold)
                    }
                    .tint(Color.brandTint)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lxPlate(radius: 18)
    }

    /// «В переводе книги» — то же место у переводчика книги, перевод слова подсвечен
    private func bookTranslationBlock(_ passage: BookPassage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("В переводе книги", systemImage: "text.quote")
                .scaledFont(size: 12, weight: .semibold)
                .foregroundColor(Color.brandMuted)
            Text(ReaderSelectionPanel.marked(passage))
                .scaledFont(size: 16, design: .serif)
                .foregroundColor(.brandDark)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lxPlate(radius: 18)
    }

    /// Словарь приложения слова не знает (Hatter) — ищем в переводе книги его перевод из базы или переводчика (шляпник ≈ шляпочник)
    private func refinePassageHighlights() {
        guard var current = passage, current.highlights.isEmpty else { return }
        let source = baseWord?.russian ?? translation
        let words = source.replacingOccurrences(of: "\\([^)]*\\)", with: "", options: .regularExpression)
            .split(whereSeparator: { ",;".contains($0) })
            .map { Set($0.split(separator: " ").map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }.filter { $0.count >= 3 }) }
            .filter { !$0.isEmpty }
        let found = ParallelText.highlights(in: current.text, for: words)
        guard !found.ranges.isEmpty else { return }
        current.highlights = found.ranges
        current.lemma = found.lemma
        passage = current
    }

    /// «В этом предложении» — Apple Intelligence (iPhone 15 Pro и новее) или ИИ-подсказка с сервера, если она включена
    private var contextBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("В этом предложении")
                Spacer()
                if contextFromCloud {
                    Label("ИИ-подсказка", systemImage: "sparkles")
                        .labelStyle(.titleAndIcon)
                } else {
                    Label("Apple Intelligence", systemImage: "apple.intelligence")
                        .labelStyle(.titleAndIcon)
                }
            }
            .scaledFont(size: 12, weight: .semibold)
            .foregroundColor(Color.brandMuted)
            if let contextEnglish {
                if let contextRussian {
                    Text(contextRussian)
                        .scaledFont(size: 18, design: .serif)
                        .foregroundColor(.brandDark)
                }
                Text(contextEnglish)
                    .scaledFont(size: 15, design: .serif)
                    .italic()
                    .foregroundColor(Color.brandMuted)
                if baseWord == nil, let contextRussian, contextRussian != translation {
                    Button("Взять этот перевод") { translation = contextRussian }
                        .scaledFont(size: 14, weight: .semibold)
                        .tint(Color.brandTint)
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Смотрю значение…")
                        .scaledFont(size: 15)
                        .foregroundColor(Color.brandMuted)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lxPlate(radius: 18)
    }

    /// ИИ-подсказка с сервера — только по нажатию: каждая тратит дневной запас
    private var cloudButton: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: askCloud) {
                Label("Значение в этом предложении", systemImage: "sparkles")
                    .scaledFont(size: 15, weight: .semibold)
            }
            .tint(Color.brandTint)
            if let cloudMessage {
                Text(cloudMessage)
                    .scaledFont(size: 13)
                    .foregroundColor(Color.brandMuted)
            }
        }
    }

    private var sentenceBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Слово уже было в словаре книги до этого окна — пример не меняем, показываем предложение целиком
            if let draft, !isAdded || addedWord != nil {
                exampleEditor(draft)
            } else {
                Text(Word.attributedExample(exampleWithBold))
                    .scaledFont(size: 16, design: .serif)
                    .foregroundColor(.brandDark)
            }
            // Предложение — в Google Переводчик: переводчик iOS переводит литературный текст почти дословно
            Button {
                if let url = ReaderSelectionPanel.googleTranslateURL(tapped.sentence) { openURL(url) }
            } label: {
                Label("Перевести предложение в Google", systemImage: "globe")
                    .scaledFont(size: 15, weight: .semibold)
            }
            Button {
                TextToSpeechManager.shared.speak(tapped.sentence)
            } label: {
                Label("Прослушать предложение", systemImage: "play.circle")
                    .scaledFont(size: 15)
            }
            if let onReadFromHere {
                Button(action: onReadFromHere) {
                    Label("Читать вслух с этого слова", systemImage: "play.fill")
                        .scaledFont(size: 15)
                }
            }
        }
        .tint(Color.brandTint)
    }

    private var addButton: some View {
        VStack(spacing: 8) {
            LXButton(title: isAdded ? "В словаре «\(bookTitle)»" : "В словарь «\(bookTitle)»",
                     systemImage: isAdded ? "checkmark.circle" : "plus",
                     isEnabled: !(isAdded || (baseWord == nil && translation.trimmingCharacters(in: .whitespaces).isEmpty)),
                     action: { add() })
            // «Знаю» — слово сразу идёт как выученное (в тексте окрасится) и всё равно вернётся на повторение
            if !isKnown, !AppMode.isReaderOnly, baseWord != nil || !translation.trimmingCharacters(in: .whitespaces).isEmpty {
                LXButton(title: "Знаю это слово", systemImage: "checkmark", style: .outline) { add(known: true) }
            }
        }
    }

    /// Слово уже выучено (повторяется уверенно) — «Знаю» не нужно
    private var isKnown: Bool {
        guard let word = bookList?.words.first(where: { $0.english.caseInsensitiveCompare(lemma) == .orderedSame }) else { return false }
        return word.state == .review
    }

    /// Предложение с выделенным словом — целиком, для понимания здесь, в окне перевода
    private var exampleWithBold: String {
        String(tapped.sentence[..<tapped.range.lowerBound]) + "<b>" + tapped.word + "</b>"
            + String(tapped.sentence[tapped.range.upperBound...])
    }

    private var draft: BookExample.Draft? { editedExample ?? tapped.example }

    /// Пример для карточки — разумный кусок вокруг слова (BookExample, посчитан читалкой при нажатии) или расширенный читателем
    private var cardExample: String {
        draft.map(\.text).flatMap { $0.isEmpty ? nil : $0 } ?? exampleWithBold
    }

    /// «Пример на карточку»: кусок книги и кнопки «ещё в начале / в конце» — до запятой, тире или соседнего предложения абзаца
    private func exampleEditor(_ draft: BookExample.Draft) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            LXSectionLabel(text: "Пример на карточку")
            Text(Word.attributedExample(cardExample))
                .scaledFont(size: 16, design: .serif)
                .foregroundColor(.brandDark)
            HStack(spacing: 18) {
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
            .scaledFont(size: 14, weight: .semibold)
            if draft.isChanged {
                Button { changeExample { $0.reset() } } label: {
                    Label("Как было", systemImage: "arrow.uturn.backward")
                        .scaledFont(size: 14)
                }
            }
        }
    }

    private func changeExample(_ change: (inout BookExample.Draft) -> Void) {
        guard var changed = draft else { return }
        change(&changed)
        editedExample = changed
        Haptics.tap()
        // Слово уже добавлено отсюда — новый пример сразу на его карточке
        if let addedWord {
            addedWord.replaceBookExample(cardExample, source: bookTitle)
            modelContext.saveReporting()
        }
    }

    // MARK: - Перевод

    private func prepare() {
        guard lemma.isEmpty else { return }
        passage = tapped.passage
        colloquial = Self.colloquialForm(tapped)
        var found = TextWordExtractor.lemma(of: tapped.word, at: tapped.range, in: tapped.sentence)
        // de → the, goin’ → going → go: перевод — у обычного слова
        if let colloquial, colloquial.lemma == nil, colloquial.rule != .aPrefix,
           colloquial.standard.allSatisfy({ $0.isLetter }) {
            let standard = colloquial.standard
            found = TextWordExtractor.lemma(of: standard, at: standard.startIndex..<standard.endIndex, in: standard)
        }
        lemma = found.lemma
        partOfSpeech = found.partOfSpeech
        let matches = modelContext.words(spelled: [found.lemma, tapped.word])
        baseWord = matches.first { $0.partOfSpeech == found.partOfSpeech } ?? matches.first
        // Своя запись формы («was») — только для перевода и подписи; «В словарь» по-прежнему кладёт начальную форму
        formWord = matches.first {
            $0.english.caseInsensitiveCompare(tapped.word) == .orderedSame && $0.english.caseInsensitiveCompare(found.lemma) != .orderedSame
                && $0.partOfSpeech == found.partOfSpeech
        }
        if let formWord, baseWord === formWord { baseWord = matches.first { $0.english.caseInsensitiveCompare(found.lemma) == .orderedSame } }
        if baseWord == nil { requestTranslation() }
        refinePassageHighlights()
        Task {
            expression = await findExpression()
            // Слово внутри выражения Apple Intelligence поясняет вместе с выражением — в его карточке
            if expression == nil { findContextMeaning() }
        }
    }

    /// Выражение базы вокруг слова — ищется вне главного потока (первый раз база выражений ещё и разбирается)
    private func findExpression() async -> BookExpression? {
        let sentence = tapped.sentence
        let range = tapped.range
        let found = await Task.detached(priority: .userInitiated) {
            TextWordExtractor.phrase(at: range, in: sentence, index: BookPhrases.bundled)
        }.value
        return found.flatMap { BookExpression.make($0, in: sentence, context: modelContext) }
    }

    /// Apple Intelligence — сразу (бесплатно, без сети); где его нет или он не ответил — кнопка ИИ-подсказки
    private func findContextMeaning() {
        guard ContextMeaning.isAvailable else { return }
        isFindingContext = true
        Task {
            defer { isFindingContext = false }
            guard let meaning = try? await ContextMeaning.meaning(of: tapped.word, in: tapped.sentence) else { return }
            contextEnglish = meaning
            requestTranslation()
        }
    }

    private func askCloud() {
        cloudMessage = nil
        contextFromCloud = true
        isFindingContext = true
        Task {
            defer { isFindingContext = false }
            switch await CloudContext.meaning(of: tapped.word, in: tapped.sentence) {
            case .meaning(let meaning):
                contextRussian = meaning.ru
                contextEnglish = meaning.en
            case .limit:
                cloudMessage = "На сегодня ИИ-подсказки закончились, завтра снова будут. Обычный перевод работает как всегда."
            case .failed:
                cloudMessage = "Не получилось — проверьте интернет и попробуйте ещё раз."
            }
        }
    }

    private func requestTranslation() {
        if config == nil {
            config = TranslationSession.Configuration(source: Locale.Language(identifier: "en"),
                                                      target: Locale.Language(identifier: "ru"))
        } else {
            config?.invalidate()
        }
    }

    private func translate(with session: TranslationSession) async {
        isTranslating = true
        defer { isTranslating = false }
        do {
            if baseWord == nil, translation.isEmpty {
                let result = try await WordTranslator.translate(lemma, partOfSpeech: partOfSpeech, session: session)
                translation = result.text
                translationDoubtful = result.doubtful
                refinePassageHighlights()
            }
            if let contextEnglish, contextRussian == nil {
                contextRussian = WordTranslator.cleaned(try await session.translate(contextEnglish).targetText)
            }
        } catch {
            translationFailed = true
        }
    }

    // MARK: - В словарь

    /// Выражение — строкой базы со своим прогрессом, пример — предложение из книги с выделенным выражением
    private func addExpression() {
        guard let expression, let word = expression.words.first else { return }
        let list = WordList.named(bookTitle, context: modelContext)
        if !word.lists.contains(where: { $0.id == list.id }) { word.lists.append(list) }
        word.setBookExample(expression.example(in: tapped.sentence), source: bookTitle)
        modelContext.saveReporting()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    /// Слово из базы — ссылкой со своим прогрессом; новое — своим словом. У обоих — пример из книги
    /// (у слова из базы словарный пример остаётся, на карточке показывается книжный)
    private func add(known: Bool = false) {
        let list = WordList.named(bookTitle, context: modelContext)
        if let baseWord {
            if !baseWord.lists.contains(where: { $0.id == list.id }) { baseWord.lists.append(list) }
            baseWord.setBookExample(cardExample, source: bookTitle)
            addedWord = baseWord
            if known { FSRSCalculator().calculateNextReview(word: baseWord, rating: .easy) }
        } else {
            let word = Word(english: lemma, russian: translation.trimmingCharacters(in: .whitespaces),
                            example: cardExample, cefrLevel: CEFRLevel.c1.rawValue,
                            partOfSpeech: partOfSpeech, isCustom: true)
            modelContext.insert(word)
            word.setBookExample(cardExample, source: bookTitle)
            addedWord = word
            word.lists.append(list)
            if known { FSRSCalculator().calculateNextReview(word: word, rating: .easy) }
        }
        modelContext.saveReporting()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        // Сигнал для словаря: в каком значении слово встречается в книгах; или его нет в базе
        if let baseWord {
            DictionarySignals.record(.init(kind: "context", word: baseWord.english, partOfSpeech: baseWord.partOfSpeech,
                                           field: "russian", old: baseWord.russian, sentence: tapped.sentence))
        } else {
            DictionarySignals.record(.init(kind: "missing", word: lemma, partOfSpeech: partOfSpeech,
                                           field: "russian", new: translation, sentence: tapped.sentence))
        }
    }
}
