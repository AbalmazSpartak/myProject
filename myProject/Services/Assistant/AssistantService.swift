import Foundation

/// Чей ИИ отвечает в «Помощнике». Ключ — свой у читателя: приложение обращается к сервису напрямую, без нашего сервера
nonisolated enum AssistantService: String, CaseIterable, Identifiable, Sendable {
    case claude, deepSeek, other

    var id: Self { self }

    var title: String {
        switch self {
        case .claude: "Claude"
        case .deepSeek: "DeepSeek"
        case .other: String(localized: "Другой")
        }
    }

    /// Как устроены запросы: у DeepSeek есть адрес, который понимает формат Claude; остальные — формат OpenAI
    var format: AssistantFormat { self == .other ? .openAI : .anthropic }

    /// Адрес запросов; у «Другого» его пишет читатель
    var base: URL? {
        #if DEBUG
        // Учебный сервер на компьютере вместо настоящего: -assistant_debug_base http://localhost:8787
        if self != .other, let debug = UserDefaults.standard.string(forKey: "assistant_debug_base"), let url = URL(string: debug) {
            return url.appending(path: rawValue)
        }
        #endif
        return switch self {
        case .claude: URL(string: "https://api.anthropic.com")
        case .deepSeek: URL(string: "https://api.deepseek.com")
        case .other: AssistantSettings.otherBase
        }
    }

    /// Страница, где создают ключ
    var keyPage: URL? {
        switch self {
        case .claude: URL(string: "https://platform.claude.com/keys/api-keys")
        case .deepSeek: URL(string: "https://platform.deepseek.com/api_keys")
        case .other: nil
        }
    }

    var models: [AssistantModel] {
        switch self {
        case .claude: AssistantModel.claude
        case .deepSeek: AssistantModel.deepSeek
        case .other: []
        }
    }
}

nonisolated enum AssistantFormat: String, Codable, Sendable {
    case anthropic, openAI
}

/// Цена за миллион токенов, в долларах
nonisolated struct AssistantPrice: Equatable, Sendable {
    let input: Double
    let cached: Double
    let output: Double
}

/// Модель на выбор: короткое имя, чем отличается, цена
nonisolated struct AssistantModel: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let price: AssistantPrice?
    /// Запасная модель на стороне Claude, если защита по ошибке остановила ответ; у Haiku такой нет
    var hasFallback = false
    /// Насколько подробно думает перед ответом
    var effort: String?

    /// Цены — с сайтов сервисов на 2026-12-31; у DeepSeek взяты дневные, ночью вдвое меньше
    static let claude = [
        AssistantModel(id: "claude-opus-5-6", title: "Opus", price: AssistantPrice(input: 4, cached: 0.2, output: 20), hasFallback: true, effort: "medium"),
        AssistantModel(id: "claude-sonnet-5-6", title: "Sonnet", price: AssistantPrice(input: 2, cached: 0.1, output: 10), hasFallback: true, effort: "medium"),
        AssistantModel(id: "claude-haiku-5-5", title: "Haiku", price: AssistantPrice(input: 0.1, cached: 0.1, output: 0.5), effort: "medium"),
    ]
    static let deepSeek = [
        AssistantModel(id: "deepseek-flash", title: "Flash", price: AssistantPrice(input: 0.3, cached: 0.006, output: 1.2), effort: "low"),
        AssistantModel(id: "deepseek-v4-pro", title: "Pro", price: AssistantPrice(input: 1.32, cached: 0.044, output: 3.96), effort: "low"),
    ]

    /// Чем отличается и сколько стоит обычный вопрос по главе
    var detail: String {
        switch id {
        case "claude-opus-5-6": String(localized: "самая умная, вопрос около 5 центов")
        case "claude-sonnet-5-6": String(localized: "быстрее, вопрос около 3 центов")
        case "claude-haiku-5-5": String(localized: "самая быстрая, вопрос меньше цента")
        case "deepseek-flash": String(localized: "быстрая, вопрос меньше цента")
        case "deepseek-v4-pro": String(localized: "точнее, вопрос 1–2 цента")
        default: ""
        }
    }
}

/// Куда и какой моделью отправлять: собрано из настроек перед вопросом
nonisolated struct AssistantConnection: Equatable, Sendable {
    let service: AssistantService
    let base: URL
    let model: AssistantModel
    let key: String
    /// Меняется с каждым подключением: новый ключ бывает от другого счёта, а разговор, начатый со старым, Claude с ним не примет
    var stamp = ""

    var format: AssistantFormat { service.format }
}

/// Выбор читателя. Ключи — только в связке ключей iPhone (AssistantKeys), в резервную копию они не попадают
nonisolated enum AssistantSettings {
    static let serviceKey = "assistant_service"
    static let claudeModelKey = "assistant_model_claude"
    static let deepSeekModelKey = "assistant_model_deepseek"
    static let otherModelKey = "assistant_model_other"
    static let otherBaseKey = "assistant_other_address"
    /// Можно рассказывать, что будет дальше
    static let spoilersKey = "assistant_spoilers"
    static let asksCostKey = "assistant_asks_cost"
    /// В резервную копию
    static let allKeys = [serviceKey, claudeModelKey, deepSeekModelKey, otherModelKey, otherBaseKey, spoilersKey, asksCostKey]

    /// Дороже этого — спросить, продолжать ли
    static let costLimit = 0.10

    private static var defaults: UserDefaults { .standard }

    static var service: AssistantService {
        get { defaults.string(forKey: serviceKey).flatMap(AssistantService.init) ?? .claude }
        set { defaults.set(newValue.rawValue, forKey: serviceKey) }
    }

    static func modelKey(_ service: AssistantService) -> String {
        switch service {
        case .claude: claudeModelKey
        case .deepSeek: deepSeekModelKey
        case .other: otherModelKey
        }
    }

    /// Выбранная модель; у «Другого» — имя, которое дал сам сервис
    static func model(_ service: AssistantService) -> AssistantModel? {
        let stored = defaults.string(forKey: modelKey(service)) ?? ""
        if service == .other { return stored.isEmpty ? nil : AssistantModel(id: stored, title: stored, price: nil) }
        return service.models.first { $0.id == stored } ?? service.models.first
    }

    /// Адрес «Другого», как его написал читатель
    static var address: String { defaults.string(forKey: otherBaseKey) ?? "" }
    static var otherBase: URL? { address(address) }

    static var allowsSpoilers: Bool { defaults.bool(forKey: spoilersKey) }
    static var asksCost: Bool { defaults.object(forKey: asksCostKey) as? Bool ?? true }

    /// Адрес, как его пишут от руки: «192.168.1.5:11434/v1/» → http://192.168.1.5:11434/v1. Без схемы: дома — http, в интернете — https
    static func address(_ text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        // Скопировали адрес целиком, вместе с командой
        for tail in ["/chat/completions", "/models"] where text.hasSuffix(tail) { text.removeLast(tail.count) }
        guard !text.isEmpty else { return nil }
        if !text.contains("://") {
            let host = text.split(separator: "/")[0].split(separator: ":")[0]
            text = (isLocal(String(host)) ? "http://" : "https://") + text
        }
        guard let url = URL(string: text), let host = url.host(), !host.isEmpty, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        // Ключ и текст книги без шифрования — только внутри своей сети; iPhone иначе и не пустит
        if url.scheme?.lowercased() == "http", !isLocal(host) { return nil }
        return url
    }

    /// Компьютер в своей сети: имя без точек, .local или домашний номер
    static func isLocal(_ host: String) -> Bool {
        if !host.contains(".") || host.hasSuffix(".local") { return true }
        let names = host.split(separator: "."), parts = names.compactMap { Int($0) }
        guard names.count == 4, parts.count == 4 else { return false }
        return parts[0] == 10 || parts[0] == 127 || (parts[0] == 192 && parts[1] == 168) || (parts[0] == 172 && (16...31).contains(parts[1]))
            || (parts[0] == 169 && parts[1] == 254) || (parts[0] == 100 && (64...127).contains(parts[1]))
    }

    /// Домашнему компьютеру ключ не нужен, остальным — обязателен
    static func needsKey(_ service: AssistantService) -> Bool {
        guard service == .other, let host = otherBase?.host() else { return true }
        return !isLocal(host)
    }

    /// Читатель согласился отправлять этому сервису вопросы и отрывки. Не в резервной копии: на новом телефоне спросим снова.
    /// Приложение удалили и поставили опять — ключ в связке ключей остался, а согласия уже нет
    private static func agreedKey(_ service: AssistantService) -> String { "assistant_agreed_\(service.rawValue)" }

    private static func stampKey(_ service: AssistantService) -> String { "assistant_stamp_\(service.rawValue)" }

    static func agree(to service: AssistantService, _ agreed: Bool) {
        defaults.set(agreed, forKey: agreedKey(service))
        defaults.set(agreed ? UUID().uuidString : nil, forKey: stampKey(service))
    }

    static func isConnected(_ service: AssistantService) -> Bool {
        guard defaults.bool(forKey: agreedKey(service)), AssistantKeys.isConnected(service) else { return false }
        return service != .other || (otherBase != nil && model(.other) != nil)
    }

    /// Готово к вопросам; nil — помощник не подключён
    static var connection: AssistantConnection? {
        let service = service
        guard isConnected(service), let base = service.base, let model = model(service) else { return nil }
        return AssistantConnection(service: service, base: base, model: model, key: AssistantKeys.key(service) ?? "",
                                   stamp: defaults.string(forKey: stampKey(service)) ?? "")
    }
}
