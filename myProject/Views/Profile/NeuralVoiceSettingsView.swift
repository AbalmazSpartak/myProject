import SwiftUI

/// Настройки → «Озвучка» → «Нейросетевой голос»: скачать модель, выбрать голос, послушать, удалить;
/// языки книг (голоса Piper) — на своём экране; переключатель «Читать книги этим голосом» — в Настройках
struct NeuralVoiceSettingsView: View {
    @AppStorage(NeuralVoice.voiceKey) private var voiceID = 1
    @AppStorage(SpeechSettings.wordsEngineKey) private var wordsEngine = ""
    @State private var voice = NeuralVoice.shared
    @State private var kokoroML = KokoroML.shared
    @AppStorage(KokoroML.preloadKey) private var preloadKokoro = true
    @State private var isConfirmingRemove = false
    @State private var isConfirmingMLRemove = false
    @State private var preview = VoicePreview()

    private static let sample = "Hello! This is how English words will sound."

    var body: some View {
        LXForm {
            Group {
                Section {
                    NavigationLink {
                        BookLanguagesView()
                    } label: {
                        LabeledContent("Языки книг", value: voice.hasPiper ? "есть голоса" : "")
                    }
                } footer: {
                    Text("Лёгкие голоса Piper для книг на английском, русском, польском, немецком и других языках. Если голоса нет, книгу читает голос iPhone.")
                        .textSelection(.enabled)
                }

                // Stream: главный голос — на нейроядре (чище, без звона), процессорный — запасной, ниже
                if neuralFirst {
                    kokoroMLSection
                    cpuSection
                } else {
                    cpuSection
                    if KokoroML.isSupported { kokoroMLSection }
                }
            }
            .listRowBackground(Color.cardBackground)
        }
        .brandListBackground()
        // Заголовки разделов — как написаны, а не ПРОПИСНЫМИ
        .textCase(nil)
        .navigationTitle("Нейросетевой голос")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HelpButton(topic: .neuralVoice)
            }
        }
        .onAppear {
            NeuralVoice.alignWithAccent()
            voice.warmUp()
        }
        .onDisappear { preview.stop() }
        // Выбрали голос Kokoro — слова снова говорит он, а не системный
        .onChange(of: voiceID) { _, id in
            wordsEngine = ""
            // Голос другого акцента — акцент в «Озвучке» следует за ним, чтобы они не расходились
            if let chosen = NeuralVoice.voices.first(where: { $0.id == id }) {
                UserDefaults.standard.set(chosen.accentCode, forKey: SpeechSettings.accentKey)
            }
        }
        .lxAlert("Удалить Kokoro на нейроядре?", isPresented: $isConfirmingMLRemove) {
            Button("Отмена", role: .cancel) {}
            Button("Удалить", role: .destructive) { kokoroML.remove() }
        } message: {
            Text("Освободится \(KokoroML.downloadSize). Английские книги будет читать Piper или системный голос.")
        }
        .lxAlert("Удалить нейросетевой голос?", isPresented: $isConfirmingRemove) {
            Button("Отмена", role: .cancel) {}
            Button("Удалить", role: .destructive) { voice.remove() }
        } message: {
            Text("Освободится \(NeuralVoice.downloadSize). Озвучка станет системной, голос можно скачать снова.")
        }
    }

    /// Stream (книги, без карточек слов) на iPhone с рабочим нейроядром: «Скачать голос» — сразу Kokoro на нейроядре.
    /// Kokoro на процессоре (int8) звучит со звоном и медленный — он ниже, как «лёгкая версия»
    private var neuralFirst: Bool { AppScope.isReaderApp && KokoroML.isSupported }

    /// Kokoro на процессоре: выбор голоса, прослушать, удалить — или «Скачать голос», пока не скачан
    private var cpuSection: some View {
        Section {
            if voice.phase == .ready {
                // Слова часто читает Kokoro на процессоре — здесь только голоса, которые есть у него
                Picker("Голос", selection: $voiceID) {
                    ForEach(NeuralVoice.cpuVoices) { item in
                        Text(item.title).tag(item.id)
                    }
                }
                Button {
                    TextToSpeechManager.shared.speak(Self.sample)
                } label: {
                    HStack {
                        Label("Прослушать", systemImage: "speaker.wave.2.fill")
                        if voice.isPreparing {
                            Spacer()
                            ProgressView()
                            Text("Готовлю голос…")
                                .font(.footnote)
                                .foregroundColor(Color.brandMuted)
                        }
                    }
                }
                if voice.kokoroTooSlow {
                    Button("Проверить скорость снова") { voice.resetKokoroCheck() }
                }
            }
            status
            if voice.phase == .ready {
                Button("Удалить голос", role: .destructive) { isConfirmingRemove = true }
            }
        } header: {
            SettingsView.header(neuralFirst ? String(localized: "Лёгкая версия Kokoro") : String(localized: "Голос Kokoro"))
        } footer: {
            cpuFooter
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private var cpuFooter: some View {
        if !neuralFirst {
            Text("Звучит живее системного")
        } else if kokoroML.isReady && voice.phase == .ready {
            Text("Книги читает голос на нейроядре, а эта версия — только «Озвучить» в выделенном тексте. Можно удалить: освободится \(NeuralVoice.downloadSize), а выделенное прочитает голос iPhone.")
        } else if kokoroML.isReady {
            Text("Книги читает голос на нейроядре. Эта версия нужна только для «Озвучить» в выделенном тексте — без неё его читает голос iPhone.")
        } else {
            Text("Меньше места (\(NeuralVoice.downloadSize)), но звук хуже — бывает звон — и голосов всего \(NeuralVoice.cpuVoiceCount). Нужна, только если на iPhone мало места.")
        }
    }

    /// Kokoro на нейроядре: в Stream — главный голос, в LexiStream — дополнительный, для книг
    private var kokoroMLSection: some View {
        Section {
            kokoroMLStatus
        } header: {
            SettingsView.header(neuralFirst ? String(localized: "Голос Kokoro") : String(localized: "Нейроядро Kokoro — для озвучки книг"))
        } footer: {
            Group {
                if neuralFirst {
                    Text("Чистый звук и \(NeuralVoice.voices.count) голосов, читает и при заблокированном экране. Скачивается несколько минут (\(KokoroML.downloadSize)) — лучше по Wi-Fi.")
                } else {
                    Text("Английские книги без пауз, подсвечивается каждое слово. Скачивается отдельно (\(KokoroML.downloadSize)).")
                }
            }
            .textSelection(.enabled)
        }
    }

    /// Голос, которым читаются английские книги, — его и слушаем
    private var bookVoiceID: Int {
        let choice = voice.bookChoice(BookLanguage.english)
        return choice.hasPrefix("kokoro:") ? Int(choice.dropFirst(7)) ?? voice.selectedVoice : voice.selectedVoice
    }

    /// «Прослушать» голос книг на нейроядре — своим проигрывателем, как в окне «Голос» плеера
    private var mlPreviewButton: some View {
        let sample = VoicePreview.Sample.kokoro(bookVoiceID)
        let isActive = preview.active == sample, isPlaying = isActive && preview.isPlaying
        return Button {
            if isActive { preview.stop() } else { preview.play(sample) }
        } label: {
            HStack {
                Label(isPlaying ? "Остановить" : "Прослушать", systemImage: isPlaying ? "stop.fill" : "speaker.wave.2.fill")
                if isActive, !isPlaying {
                    Spacer()
                    ProgressView()
                    Text("Готовлю голос…")
                        .font(.footnote)
                        .foregroundColor(Color.brandMuted)
                }
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch voice.phase {
        case .notDownloaded:
            Button {
                voice.download()
            } label: {
                Label(neuralFirst ? "Скачать лёгкую версию (\(NeuralVoice.downloadSize))" : "Скачать голос (\(NeuralVoice.downloadSize))",
                      systemImage: "arrow.down.circle.fill")
            }
            // Идёт загрузка голоса Piper — по одной за раз
            .disabled(voice.isDownloading)
        case .downloading(let fraction):
            VoiceProgressRow(title: "Загрузка…", fraction: fraction)
        case .unpacking(let fraction):
            VoiceProgressRow(title: "Распаковка…", fraction: fraction)
        case .ready:
            // Скачан — видно по «Прослушать» и «Удалить голос», отдельной плашки не нужно
            EmptyView()
        case .failed(let message):
            VStack(alignment: .leading, spacing: 8) {
                Text(message)
                    .foregroundColor(.red)
                Button("Попробовать ещё раз") { voice.download() }
            }
        }
    }

    @ViewBuilder
    private var kokoroMLStatus: some View {
        switch kokoroML.phase {
        case .notDownloaded:
            Button {
                kokoroML.download()
            } label: {
                Label(neuralFirst ? "Скачать голос (\(KokoroML.downloadSize))" : "Скачать (\(KokoroML.downloadSize))",
                      systemImage: "arrow.down.circle.fill")
            }
        case .downloading:
            HStack(spacing: 10) {
                ProgressView()
                Text("Скачиваю и готовлю голос — несколько минут…")
                    .foregroundColor(Color.brandMuted)
            }
        case .ready:
            if neuralFirst { mlPreviewButton }
            Toggle("Загружать при запуске", isOn: $preloadKokoro)
                .onChange(of: preloadKokoro) { _, isOn in if isOn { kokoroML.preloadIfReading() } }
            Button("Удалить", role: .destructive) { isConfirmingMLRemove = true }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 8) {
                Text(message)
                    .foregroundColor(.red)
                Button("Попробовать ещё раз") { kokoroML.download() }
            }
        }
    }
}
