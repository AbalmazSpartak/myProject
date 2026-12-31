import SwiftUI

/// Настройки → «Помощник»: чей ИИ отвечает, ключ, модель и что ему можно
struct AssistantConnectionView: View {
    private enum Check: Equatable {
        case none, running
        /// На счету — если сервис умеет сказать
        case works(String?)
        case failed(String)
    }

    @State private var center = AssistantCenter.shared
    @State private var shown: AssistantService
    @State private var key = ""
    @State private var address = AssistantSettings.address
    @State private var models: [String] = []
    /// Меняют ключ подключённого сервиса: прошлый работает, пока новый не проверен
    @State private var isChangingKey = false
    @State private var check = Check.none
    @State private var asksConsent = false
    @State private var asksDisconnect = false
    @State private var showsHelp = false
    @State private var choosesModel = false
    @FocusState private var focus: Field?

    private enum Field { case address, key }

    @AppStorage(AssistantSettings.spoilersKey) private var allowsSpoilers = false
    @AppStorage(AssistantSettings.asksCostKey) private var asksCost = true

    init(service: AssistantService? = nil) {
        _shown = State(initialValue: service ?? AssistantCenter.shared.service ?? .claude)
    }

    private var isConnected: Bool { center.connected.contains(shown) }

    var body: some View {
        SettingsPage(title: String(localized: "Помощник")) {
            services
            if isConnected, !isChangingKey {
                connection.padding(.top, 14)
                modelChoice
                permissions
                SettingsNote(text: Self.whereItGoes(shown))
                AssistantTextButton(title: center.connected.count == 1 ? String(localized: "Отключить помощника")
                                        : shown == .other ? String(localized: "Отключить этот сервис") : String(localized: "Отключить \(shown.title)"),
                                    color: .red) { asksDisconnect = true }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 14)
            } else {
                form
            }
        }
        .task(id: shown) { await checkConnected() }
        .sheet(isPresented: $showsHelp) { AssistantKeyHelp().appThemedColorScheme() }
        .sheet(isPresented: $choosesModel) {
            AssistantModelSheet(models: models, selected: AssistantSettings.model(.other)?.id, onChoose: choose).appThemedColorScheme()
        }
        .lxAlert(Self.consentTitle(shown, address: address), isPresented: $asksConsent) {
            Button("Отмена", role: .cancel) {}
            Button("Подключить") { Task { await connect() } }
        } message: {
            Text(Self.consent(shown))
        }
        .lxAlert(shown == .other ? String(localized: "Отключить этот сервис?") : String(localized: "Отключить \(shown.title)?"), isPresented: $asksDisconnect) {
            Button("Отмена", role: .cancel) {}
            Button("Отключить", role: .destructive) { disconnect() }
        } message: {
            Text("Ключ удалится с iPhone. Разговоры о книгах останутся.")
        }
    }

    // MARK: - Сервис

    private var services: some View {
        FlowLayout(spacing: 8, centered: false) {
            ForEach(AssistantService.allCases) { service in
                Button {
                    guard service != shown else { return }
                    Haptics.tap()
                    show(service)
                } label: {
                    SettingsChipLabel(title: service.title, isOn: service == shown)
                }
                .settingsButtonPlain()
                .accessibilityAddTraits(service == shown ? .isSelected : [])
            }
        }
    }

    /// Подключённый сервис начинает отвечать сразу, у остальных открывается поле для ключа
    private func show(_ service: AssistantService) {
        shown = service
        key = ""
        models = []
        check = .none
        isChangingKey = false
        if center.connected.contains(service) { center.use(service) }
    }

    // MARK: - Подключён

    private var connection: some View {
        SettingsGroup {
            SettingsRow(label: SettingsLabel(title: shown == .other ? String(localized: "Адрес") : String(localized: "Ключ"), detail: keyText)) {
                AssistantTextButton(title: String(localized: "Сменить")) {
                    key = ""
                    check = .none
                    isChangingKey = true
                }
                .accessibilityLabel(shown == .other ? String(localized: "Сменить адрес или ключ") : String(localized: "Сменить ключ"))
            }
            status
        }
    }

    private var keyText: String {
        shown == .other ? AssistantSettings.address : AssistantKeys.masked(AssistantKeys.key(shown) ?? "")
    }

    private var status: some View {
        HStack(spacing: 9) {
            switch check {
            case .none, .running:
                ProgressView().controlSize(.small)
                Text("Проверяю…")
                Spacer(minLength: 0)
            case .works(let balance):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(SettingsStyle.accent)
                Text("Работает")
                Spacer(minLength: 0)
                if let balance { Text("на счету \(balance)").scaledFont(size: 15).foregroundStyle(Color.brandMuted) }
            case .failed(let text):
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
                Text(text.bindingShortWords).scaledFont(size: 15).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                AssistantTextButton(title: String(localized: "Ещё раз")) { Task { await checkConnected() } }
            }
        }
        .scaledFont(size: 16)
        .foregroundStyle(Color.brandDark)
        .settingsRowPadding()
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var modelChoice: some View {
        SettingsGroup(title: String(localized: "Модель")) {
            if shown == .other {
                SettingsLink(label: SettingsLabel(title: AssistantSettings.model(.other)?.title ?? String(localized: "Выбрать"))) { choosesModel = true }
                    .disabled(models.isEmpty)
            } else {
                ForEach(shown.models) { model in
                    AssistantChoiceRow(title: model.title, detail: model.detail, isOn: center.model == model) { center.use(model.id, of: shown) }
                }
            }
        }
    }

    private var permissions: some View {
        SettingsGroup(title: String(localized: "Что ему можно")) {
            SettingsToggle(label: SettingsLabel(title: String(localized: "Рассказывать наперёд"),
                                                detail: allowsSpoilers ? String(localized: "знает всю книгу") : String(localized: "знает книгу до вашего места")),
                           isOn: $allowsSpoilers)
            // Цену чужих сервисов приложение не знает
            if shown != .other {
                SettingsToggle(label: SettingsLabel(title: String(localized: "Спрашивать перед дорогим"), detail: String(localized: "если задача дороже 10 центов")),
                               isOn: $asksCost)
            }
        }
    }

    // MARK: - Не подключён

    @ViewBuilder
    private var form: some View {
        if shown == .other {
            SettingsGroup(title: String(localized: "Адрес сервиса"), note: String(localized: "Ключ и отрывки книги уйдут только на этот адрес.")) {
                TextField("например, api.openai.com/v1", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .scaledFont(size: 16)
                    .foregroundStyle(Color.brandDark)
                    .focused($focus, equals: .address)
                    .settingsRowPadding()
                    // Поле — вся строка, а не только буквы в ней
                    .onTapGesture { focus = .address }
                    .accessibilityLabel(String(localized: "Адрес сервиса"))
                presets
            }
        }
        SettingsGroup(title: String(localized: "Ключ"),
                      note: shown == .other ? String(localized: "Модели на своём компьютере ключ не нужен.") : String(localized: "Ключ останется только на этом iPhone.")) {
            HStack(spacing: 10) {
                SecureField("Вставьте ключ", text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .scaledFont(size: 16)
                    .foregroundStyle(Color.brandDark)
                    .submitLabel(.done)
                    .focused($focus, equals: .key)
                    // Поле — вся строка до кнопки, а не только буквы. Жест на всей строке перехватил бы нажатие на «Вставить»
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .contentShape(Rectangle())
                    .onTapGesture { focus = .key }
                if key.isEmpty {
                    // Системная кнопка: iPhone не спрашивает разрешения на вставку
                    PasteButton(payloadType: String.self) { texts in
                        guard let text = texts.first else { return }
                        Task { @MainActor in key = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                    }
                    .labelStyle(.titleOnly)
                    .buttonBorderShape(.capsule)
                    .tint(AppDesign.isSketch ? NewStyle.yellow : Color.brandButton)
                } else {
                    // Не тот ключ: убрать целиком, и на этом месте снова «Вставить»
                    Button {
                        Haptics.tap()
                        key = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .scaledFont(size: 17)
                            .foregroundStyle(Color.brandMuted)
                            .frame(width: 44, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Стереть ключ")
                }
            }
            .settingsRowPadding()
        }
        // Ключ меняют — прежняя ошибка уже не о нём
        .onChange(of: key) { if case .failed = check { check = .none } }
        if case .failed(let text) = check {
            Label { Text(text.bindingShortWords).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "exclamationmark.circle.fill") }
                .scaledFont(size: 15)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.top, 14)
        }
        SettingsBigButton(title: check == .running ? String(localized: "Проверяю ключ…") : String(localized: "Подключить"),
                          systemImage: "sparkles", isMain: canConnect, isBusy: check == .running) {
            focus = nil
            asksConsent = true
        }
            .disabled(!canConnect)
            .opacity(canConnect ? 1 : 0.6)
            .padding(.top, 20)
        VStack(spacing: 0) {
            AssistantTextButton(title: String(localized: "Что такое ключ и где его взять")) { showsHelp = true }
            if isChangingKey {
                AssistantTextButton(title: String(localized: "Оставить прежний"), color: .brandMuted) {
                    address = AssistantSettings.address
                    isChangingKey = false
                    Task { await checkConnected() }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        if let service = center.service, service != shown {
            SettingsNote(text: String(localized: "Пока отвечает \(service == .other ? center.model?.title ?? service.title : service.title)."))
        }
    }

    /// Адреса, которые не надо набирать
    private var presets: some View {
        FlowLayout(spacing: 8, centered: false) {
            ForEach([("OpenAI", "api.openai.com/v1"), ("OpenRouter", "openrouter.ai/api/v1")], id: \.0) { name, value in
                Button {
                    Haptics.tap()
                    address = value
                } label: {
                    Text(name)
                        .scaledFont(size: 14, weight: .medium)
                        .foregroundStyle(Color.brandDark)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 36)
                        .background(Color.brandFill, in: Capsule())
                        .sketchFrame(AppDesign.isSketch, radius: 18, shadow: .clear, offset: 0)
                        .contentShape(Capsule())
                }
                .settingsButtonPlain()
            }
        }
        .settingsRowPadding()
    }

    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var canConnect: Bool {
        guard shown == .other else { return !trimmedKey.isEmpty }
        guard let host = AssistantSettings.address(address)?.host() else { return false }
        return AssistantSettings.isLocal(host) || !trimmedKey.isEmpty
    }

    // MARK: - Проверка

    /// Подключённый сервис: работает ли ключ сейчас и сколько на счету. Денег не стоит
    private func checkConnected() async {
        let service = shown
        guard isConnected, !isChangingKey, let base = service.base else { return }
        check = .running
        let result = await Self.run(service, base: base, key: AssistantKeys.key(service) ?? "")
        guard !Task.isCancelled, service == shown, !isChangingKey else { return }
        models = result.models
        check = result.check
    }

    private func connect() async {
        let service = shown, key = trimmedKey
        guard let base = service == .other ? AssistantSettings.address(address) : service.base else { return }
        // Лишний знак из буфера: такой ключ нельзя даже отправить
        guard key.allSatisfy({ $0.isASCII && !$0.isWhitespace }) else {
            check = .failed(AssistantError.badKey.checkText)
            return
        }
        check = .running
        let result = await Self.run(service, base: base, key: key)
        guard service == shown else { return }
        guard case .works = result.check else {
            check = result.check
            return
        }
        models = result.models
        guard service == .other else {
            finish(service, key: key, check: result.check)
            return
        }
        // Прежняя модель есть и по новому адресу — выбирать заново не нужно
        if let known = AssistantSettings.model(.other)?.id ?? (models.count == 1 ? models[0] : nil), models.contains(known) {
            choose(known)
        } else if models.isEmpty {
            check = .failed(String(localized: "У сервиса нет ни одной модели."))
        } else {
            check = .none
            choosesModel = true
        }
    }

    private func finish(_ service: AssistantService, key: String, check result: Check) {
        guard center.connect(service, key: key) else {
            check = .failed(String(localized: "iPhone не смог сохранить ключ. Попробуйте ещё раз."))
            return
        }
        Haptics.tap()
        self.key = ""
        isChangingKey = false
        check = result
    }

    /// Модель «Другого» сервиса: после неё он и подключается
    private func choose(_ model: String) {
        if isConnected, !isChangingKey {
            center.use(model, of: .other)
            return
        }
        UserDefaults.standard.set(address.trimmingCharacters(in: .whitespacesAndNewlines), forKey: AssistantSettings.otherBaseKey)
        UserDefaults.standard.set(model, forKey: AssistantSettings.otherModelKey)
        finish(.other, key: trimmedKey, check: .works(nil))
    }

    private func disconnect() {
        center.disconnect(shown)
        key = ""
        models = []
        check = .none
    }

    private static func run(_ service: AssistantService, base: URL, key: String) async -> (check: Check, models: [String]) {
        do {
            let result = try await AssistantClient.check(service, base: base, key: key)
            return (.works(result.balance), result.models)
        } catch {
            return (.failed((error as? AssistantError ?? .offline).checkText), [])
        }
    }

    // MARK: - Куда уходит книга

    private static func whereItGoes(_ service: AssistantService) -> String {
        let place = switch service {
        case .claude: String(localized: "Вопросы и отрывки книги уходят в Anthropic, компанию, которая делает Claude.")
        case .deepSeek: String(localized: "Вопросы и отрывки книги уходят в DeepSeek, его серверы в Китае.")
        case .other: String(localized: "Вопросы и отрывки книги уходят на \(AssistantSettings.otherBase?.host() ?? AssistantSettings.address).")
        }
        // Модель на своём компьютере бывает без ключа
        guard AssistantKeys.key(service)?.isEmpty == false else { return place }
        return place + " " + String(localized: "Ключ лежит только на этом iPhone и не попадает в резервную копию.")
    }

    private static func consentTitle(_ service: AssistantService, address: String) -> String {
        switch service {
        case .claude: String(localized: "Отправлять отрывки книг в Claude?")
        case .deepSeek: String(localized: "Отправлять отрывки книг в DeepSeek?")
        case .other: String(localized: "Отправлять отрывки книг на \(AssistantSettings.address(address)?.host() ?? address)?")
        }
    }

    private static func consent(_ service: AssistantService) -> String {
        let what = String(localized: "Чтобы отвечать, помощник отправляет сервису ваши вопросы, название книги и её отрывки, а если спросите о заметках, то и их.")
        let who = switch service {
        case .claude: String(localized: "Claude делает компания Anthropic. Как она хранит присланное, сказано в её правилах.")
        case .deepSeek: String(localized: "Серверы DeepSeek в Китае, присланное он может использовать для обучения. Это описано в его правилах.")
        case .other: String(localized: "Как сервис хранит присланное, сказано в его правилах.")
        }
        return what + "\n\n" + who
    }
}
