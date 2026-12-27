import SwiftUI

/// Окно «Озвучка» со страницы книги: голос, запись глав заранее, многоголосая озвучка, «Живой голос», удаление записей
struct BookAudioSheet: View {
    @Bindable var audio: BookAudio
    /// Слушать нейроголосом с начала этой главы (номер с нуля)
    let onListen: (Int) -> Void
    /// Слушать «Живой голос»
    let onLive: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var recorder = AudiobookRecorder.shared
    @State private var downloader = LiveAudioDownloader.shared
    @AppStorage(NeuralVoice.multiVoiceKey) private var multiVoice = false
    @AppStorage(NeuralVoice.dialogueVoiceKey) private var dialogueVoiceID = -1
    @State private var isChoosingVoice = false
    /// Книгу слушают записью диктора — галочка в «Голосах» у него
    @State private var isLiveChosen = false
    @State private var isDownloadingVoice = false
    @State private var showsAllChapters = false
    @State private var isConfirmingDelete = false
    @State private var isConfirmingLiveDelete = false
    /// Другой чтец, а у нынешнего есть скачанные главы — спрашиваем
    @State private var pendingRecording: LibriVox.Audiobook?

    private var tint: Color { AppDesign.isSketch ? .brandDark : .brandTint }
    private var job: AudiobookRecorder.Job? { recorder.isRecording(audio.book.id) ? recorder.job : nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if !audio.book.isTextPending { neuralSection }
                    if audio.isSearching || audio.live != nil { liveSection }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 32)
                .frame(maxWidth: PadLayout.columnWidth)
                .frame(maxWidth: .infinity)
            }
            .background(Color.brandBackground.ignoresSafeArea())
            .navigationTitle("Озвучка")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
            .navigationDestination(isPresented: $isChoosingVoice) { voices }
            .navigationDestination(isPresented: $isDownloadingVoice) { BookVoiceDownload(language: audio.language) }
        }
        .lxDialog(String(localized: "Удалить озвучку этой книги?"), isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { audio.deleteRecording() }
            Button("Отмена", role: .cancel) {}
        }
        .lxDialog(String(localized: "Удалить живую озвучку этой книги?"), isPresented: $isConfirmingLiveDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { audio.deleteLive() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Скачанные главы удалятся. Книга останется, озвучку можно будет скачать снова.")
        }
        .lxDialog(String(localized: "Сменить чтеца?"),
                  isPresented: Binding(get: { pendingRecording != nil }, set: { if !$0 { pendingRecording = nil } }),
                  titleVisibility: .visible, presenting: pendingRecording) { audiobook in
            Button("Сменить и удалить скачанное", role: .destructive) { listen(to: audiobook) }
            Button("Отмена", role: .cancel) {}
        } message: { _ in
            Text("Скачанные главы нынешнего чтеца удалятся. Новый чтец играет онлайн, скачать его можно на странице книги.")
        }
    }

    private func section<Content: View>(_ title: String, note: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                BookSectionTitle(text: title)
                Text(note)
                    .scaledFont(size: 14)
                    .foregroundStyle(Color.brandMuted)
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func detail(_ text: String, isWarning: Bool = false) -> some View {
        Text(text)
            .scaledFont(size: 14)
            .foregroundStyle(isWarning ? Color.statusLearning : Color.brandMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Нейроголос

    private var neuralSection: some View {
        section(String(localized: "Нейроголос"), note: String(localized: "Записанные заранее главы играют сразу, без подготовки.")) {
            if let voice = audio.voice, let language = audio.language {
                LXGroup {
                    voiceRow(voice, language: language)
                    recordingRow
                    if let narrator = audio.narratorID {
                        multiVoiceRow
                        if multiVoice { dialogueRow(narrator: narrator) }
                    }
                }
                if let outline = audio.outline { chapters(outline) }
                if audio.neuralSize > 0, job == nil {
                    deleteButton(String(localized: "Удалить запись, \(BookAudioText.size(audio.neuralSize))")) { isConfirmingDelete = true }
                }
                detail(String(localized: "Подсветка предложений и скорость работают с записью как обычно. Другой голос — другая запись: её нужно сделать заново."))
            } else if audio.outline == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 60)
            } else {
                BookPageCard {
                    detail(audio.voiceNote)
                    Group {
                        switch audio.voiceStatus {
                        case .off: BookPillButton(title: String(localized: "Включить"), isWide: true) { audio.turnVoiceOn() }
                        case .missing: BookPillButton(title: String(localized: "Скачать голос"), systemImage: "arrow.down", isWide: true) { isDownloadingVoice = true }
                        case .on, .unavailable: EmptyView()
                        }
                    }
                    .padding(.top, 12)
                }
            }
        }
    }

    private func voiceRow(_ voice: NeuralVoice.BookVoice, language: String) -> some View {
        Button { isChoosingVoice = true } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(NeuralVoice.name(of: voice))
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(Color.brandDark)
                    detail(NeuralVoice.shared.detail(of: voice, language: language))
                }
                Spacer(minLength: 8)
                Text("Сменить")
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(tint)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.sheet)
    }

    /// Запись идёт — сколько готово и «Остановить»; не идёт — «Записать всю книгу»
    @ViewBuilder
    private var recordingRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let job {
                Text(BookAudioText.recording(job, outline: audio.outline))
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(Color.brandDark)
                BookProgressBar(value: job.fraction)
                detail(String(localized: "Готово \(audio.recordedText). Не закрывайте приложение, экран не погаснет."))
                BookPillButton(title: String(localized: "Остановить"), systemImage: "stop.fill", isWide: true) { recorder.cancel() }
            } else {
                if audio.isComplete {
                    detail(String(localized: "Записана вся книга · \(BookAudioText.size(audio.neuralSize))"))
                } else if !audio.recorded.isEmpty {
                    detail("\(audio.recordedText) · \(BookAudioText.size(audio.neuralSize))")
                } else {
                    detail(String(localized: "Вся книга займёт около \(BookAudioText.size(audio.estimatedSize)). Запись идёт, пока приложение открыто."))
                }
                if let failure = recorder.failure, failure.bookID == audio.book.id { detail(failure.text, isWarning: true) }
                if !audio.isComplete {
                    BookPillButton(title: audio.recorded.isEmpty && audio.started.isEmpty ? String(localized: "Записать всю книгу") : String(localized: "Продолжить запись"),
                                   systemImage: "arrow.down.circle", isEnabled: recorder.job == nil && audio.outline != nil, isWide: true) { audio.record() }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var multiVoiceRow: some View {
        Toggle(isOn: $multiVoice) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Многоголосая озвучка")
                    .scaledFont(size: 16)
                    .foregroundStyle(Color.brandDark)
                detail(String(localized: "Реплики героев читает другой голос. Это отдельная запись, обычная остаётся."))
            }
        }
        .tint(.brandTint)
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    /// Голоса для реплик: у Kokoro на нейроядре — все 28, на процессоре — 11, которые у него есть
    private var dialogueChoices: [NeuralVoice.Voice] {
        if case .kokoroML = audio.voice?.engine { return NeuralVoice.voices }
        return NeuralVoice.cpuVoices
    }

    /// Голос реплик: выбранный или подобранный к рассказчику
    private func dialogueVoice(narrator: Int) -> NeuralVoice.Voice {
        let id = NeuralVoice.voices.indices.contains(dialogueVoiceID) && dialogueVoiceID != narrator
            ? dialogueVoiceID : NeuralVoice.dialogueVoiceID(narrator: narrator)
        // Kokoro на процессоре вместо голоса только нейроядра читает похожий из своих 11 — показываем тот, что звучит
        let heard = dialogueChoices.contains { $0.id == id } ? id : NeuralVoice.cpuSpeaker(id)
        return NeuralVoice.voices[heard]
    }

    private func dialogueRow(narrator: Int) -> some View {
        let current = dialogueVoice(narrator: narrator)
        return VStack(alignment: .leading, spacing: 6) {
            LXMenu {
                ForEach(dialogueChoices.filter { $0.id != narrator }) { voice in
                    Button { dialogueVoiceID = voice.id } label: {
                        if voice.id == current.id {
                            Label(voice.title, systemImage: "checkmark")
                        } else {
                            Text(voice.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text("Голос реплик").foregroundStyle(Color.brandDark)
                    Spacer(minLength: 8)
                    Text(current.name).foregroundStyle(Color.brandMuted)
                    Image(systemName: "chevron.up.chevron.down")
                        .scaledFont(size: 11, weight: .semibold)
                        .foregroundStyle(tint)
                }
                .scaledFont(size: 16)
                .frame(minHeight: 24)
                .contentShape(Rectangle())
            }
            if let script = audio.script { detail(Self.castDescription(script)) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    /// «Голоса по героям (тест): размечены главы 0–3. Mr. Bennet — George, …»
    private static func castDescription(_ script: SpeakerScript) -> String {
        let chapters = script.chapters.sorted()
        let range = chapters.count > 1 ? String(localized: "главы \(chapters.first ?? 0)–\(chapters.last ?? 0)") : String(localized: "глава \(chapters.first ?? 0)")
        let heroes = script.voices.sorted { $0.key < $1.key }.map { hero, voice in
            let name = voice.split(separator: "_").last.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? voice
            return "\(hero) — \(name)"
        }
        return String(localized: "Голоса по героям (тест): размечены \(range) (номера с нуля). ") + heroes.joined(separator: ", ")
            + String(localized: ". Реплики без разметки читает голос реплик.")
    }

    // MARK: - Главы

    /// Сколько глав видно сразу; остальные — по «Все 17 глав»
    private static let shortList = 5

    /// Главы: у записанной справа ▶ (слушать с этой главы), у незаписанной — ⬇ (записать её)
    private func chapters(_ outline: BookOutline) -> some View {
        let all = outline.chapters.indices
        let shown = showsAllChapters || all.count <= Self.shortList + 1 ? all : 0..<Self.shortList
        return LXGroup {
            ForEach(shown, id: \.self) { chapterRow($0, outline: outline) }
            if shown.count < all.count {
                Button { withAnimation(.easeInOut(duration: 0.2)) { showsAllChapters = true } } label: {
                    HStack {
                        Text("Показать все: \(BookCounts.chapters(outline.numbering.count))")
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.down").scaledFont(size: 13, weight: .semibold)
                    }
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(tint)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.sheet)
            }
        }
    }

    private func chapterRow(_ index: Int, outline: BookOutline) -> some View {
        let isRecorded = audio.recorded.contains(index)
        let isRecordingThis = job?.chapter == index
        let isBusy = recorder.job != nil
        let name = outline.name(of: index)
        return Button {
            if isRecorded {
                onListen(index)
                dismiss()
            } else if !isBusy {
                audio.record(only: [index])
            }
        } label: {
            HStack(spacing: 10) {
                Text(outline.numbering.numbers[index].map(String.init) ?? "")
                    .monospacedDigit()
                    .foregroundStyle(Color.brandMuted)
                    .frame(minWidth: 22)
                Text(name)
                    .lineLimit(2)
                    .foregroundStyle(Color.brandDark)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                // Многоголосая озвучка включена — записанные главы записаны ею
                if isRecorded, multiVoice, audio.narratorID != nil { tag(String(localized: "многоголосая")) }
                if !isRecorded, !isRecordingThis, audio.started.contains(index) { tag(String(localized: "начата")) }
                if isRecorded, let size = audio.chapterSizes[index] {
                    Text(BookAudioText.size(size))
                        .scaledFont(size: 14)
                        .foregroundStyle(Color.brandMuted)
                }
                // Одна ширина и один размер: значки ▶ и ⬇ стоят ровно друг под другом
                Group {
                    if isRecordingThis {
                        ProgressView()
                    } else {
                        Image(systemName: isRecorded ? "play.circle" : "arrow.down.circle")
                            .scaledFont(size: 22)
                            .foregroundStyle(isRecorded || !isBusy ? tint : Color.brandMuted.opacity(0.5))
                    }
                }
                .frame(width: 30, height: 30)
            }
            .scaledFont(size: 16)
            .padding(.leading, 12)
            .padding(.trailing, 13)
            .padding(.vertical, 6)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.sheet)
        .disabled(!isRecorded && isBusy)
        .accessibilityLabel(accessibilityLabel(index, number: outline.numbering.numbers[index], name: name, isRecorded: isRecorded))
    }

    /// «Записать главу 4: The Flight»; у титула и предисловия номера нет — «Записать: Preface»
    private func accessibilityLabel(_ index: Int, number: Int?, name: String, isRecorded: Bool) -> String {
        if isRecorded {
            let title = number.map { String(localized: "Слушать с главы \($0): \(name)") } ?? "\(String(localized: "Слушать")): \(name)"
            return title + (multiVoice && audio.narratorID != nil ? String(localized: ", многоголосая") : "")
        }
        let isStarted = audio.started.contains(index)
        guard let number else { return "\(isStarted ? String(localized: "Продолжить запись") : String(localized: "Записать")): \(name)" }
        return "\(isStarted ? String(localized: "Продолжить запись главы") : String(localized: "Записать главу")) \(number): \(name)"
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .scaledFont(size: 11, weight: .semibold)
            .foregroundStyle(Color.brandMuted)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.brandFill, in: Capsule())
            .fixedSize()
    }

    private func deleteButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: "trash").scaledFont(size: 16)
                Text(title)
            }
            .scaledFont(size: 16, weight: .semibold)
            .foregroundStyle(Color.statusLearning)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.sheet)
    }

    // MARK: - «Живой голос»

    private var liveSection: some View {
        section(String(localized: "Живой голос"), note: String(localized: "Книгу читает человек. Записи проекта LibriVox.")) {
            if let live = audio.live {
                BookPageCard { liveContent(live) }
                if audio.saved != nil {
                    deleteButton(audio.liveSize > 100_000 ? String(localized: "Удалить живую озвучку, \(BookAudioText.size(audio.liveSize))")
                                                          : String(localized: "Удалить живую озвучку")) { isConfirmingLiveDelete = true }
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    detail(String(localized: "Ищу живую озвучку в LibriVox…"))
                }
            }
        }
    }

    @ViewBuilder
    private func liveContent(_ live: LibriVox.Audiobook) -> some View {
        let total = live.sections.count
        let download = downloader.job.flatMap { $0.book == audio.book.id ? $0 : nil }
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(live.readerName)
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(Color.brandDark)
                detail([LibriVox.durationText(live.seconds), BookCounts.chapters(total), "≈ \(BookAudioText.size(live.estimatedBytes))"].joined(separator: " · "))
            }
            if let download {
                BookProgressBar(value: download.fraction)
                detail(String(localized: "Скачиваю: \(BookCounts.chapters(download.done, of: download.total)). Слушать можно уже сейчас. Не закрывайте приложение, пока идёт загрузка."))
            } else if audio.saved != nil {
                detail(audio.downloaded >= total ? String(localized: "Скачано целиком. Играет без интернета.")
                                                 : String(localized: "Скачано \(BookCounts.chapters(audio.downloaded, of: total)). Остальные играют онлайн."))
            }
            if let failure = audio.liveError ?? downloader.failure.flatMap({ $0.book == audio.book.id ? $0.text : nil }), download == nil {
                detail(failure, isWarning: true)
            }
            HStack(spacing: 8) {
                BookPillButton(title: audio.downloaded >= total && total > 0 ? String(localized: "Слушать") : String(localized: "Слушать онлайн"),
                               systemImage: "play.fill", isWide: true) {
                    guard audio.keepLive() else { return }
                    onLive()
                    dismiss()
                }
                if download != nil {
                    BookPillButton(title: String(localized: "Остановить"), systemImage: "stop.fill", isWide: true) { downloader.cancel() }
                } else if audio.saved == nil || audio.downloaded < total {
                    BookPillButton(title: audio.downloaded == 0 ? String(localized: "Скачать") : String(localized: "Скачать остальное"),
                                   systemImage: "arrow.down", isEnabled: downloader.job == nil, isWide: true) { audio.downloadLive() }
                }
            }
            if audio.saved == nil, audio.found.count > 1 {
                LXMenu {
                    ForEach(Array(audio.found.enumerated()), id: \.element.id) { index, item in
                        Button("\(item.readerName) · \(LibriVox.durationText(item.seconds))") { audio.choice = index }
                    }
                } label: {
                    HStack {
                        Text("Другой чтец · записей: \(audio.found.count)")
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.up.chevron.down").scaledFont(size: 12, weight: .semibold)
                    }
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(tint)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
            }
        }
    }

    // MARK: - Голоса

    /// «Сменить»: те же голоса, что в плеере
    private var voices: some View {
        PlayerVoicesView(book: audio.book, language: audio.language ?? BookLanguage.english, isLive: isLiveChosen,
                         onNeural: { choice in
                             LiveAudioStore.setPrefersLive(false, book: audio.book.id)
                             NeuralVoice.shared.setBookChoice(audio.language ?? BookLanguage.english, choice)
                             isLiveChosen = false
                         },
                         onLive: { audiobook in
                             if let saved = audio.saved, saved.id != audiobook.id, audio.downloaded > 0 {
                                 pendingRecording = audiobook
                             } else {
                                 listen(to: audiobook)
                             }
                         },
                         onDownload: { isDownloadingVoice = true }, onPreview: {})
            .onAppear { isLiveChosen = LiveAudioStore.prefersLive(book: audio.book.id) }
            .background(Color.brandBackground.ignoresSafeArea())
            .navigationTitle("Голоса")
            .navigationBarTitleDisplayMode(.inline)
    }

    private func listen(to audiobook: LibriVox.Audiobook) {
        guard audio.switchLive(to: audiobook) else { return }
        onLive()
        dismiss()
    }
}
