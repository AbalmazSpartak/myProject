import Foundation

/// Инструмент приложения, который может вызвать ИИ: имя, для чего он и что ему передать
nonisolated struct AssistantTool: Sendable {
    let name: String
    let about: String
    /// JSON Schema: поля и какие из них обязательны
    let fields: [String: JSONValue]
    var required: [String] = []

    var schema: JSONValue {
        ["type": "object", "properties": .object(fields), "required": .array(required.map { .string($0) })]
    }
}

/// ИИ просит вызвать инструмент; input nil — прислал испорченный JSON
nonisolated struct AssistantCall: Equatable, Sendable {
    let id: String
    let name: String
    let input: JSONValue?
}

/// Ответ инструмента для ИИ
nonisolated struct AssistantResult: Equatable, Sendable {
    let id: String
    let text: String
    var isError = false
}

/// Сколько токенов ушло на запрос: по ним считается цена
nonisolated struct AssistantUsage: Equatable, Sendable {
    /// Новые токены вопроса, вместе с записью в кэш
    var input = 0
    var cached = 0
    var output = 0

    static func + (a: AssistantUsage, b: AssistantUsage) -> AssistantUsage {
        AssistantUsage(input: a.input + b.input, cached: a.cached + b.cached, output: a.output + b.output)
    }
}

/// Чем закончился ответ
nonisolated enum AssistantStop: Equatable, Sendable {
    case done
    /// Нужны ответы инструментов
    case tools
    /// Не поместился в предел длины
    case length
    /// Сервис отказался отвечать
    case refused
}

nonisolated struct AssistantReply: Equatable, Sendable {
    /// Сообщение ИИ, каким его надо вернуть сервису в следующем запросе
    let message: JSONValue
    let text: String
    let calls: [AssistantCall]
    let stop: AssistantStop
    let usage: AssistantUsage
}

/// Что пошло не так — словами для читателя
nonisolated enum AssistantError: Error, Equatable, Sendable {
    case badKey, noMoney, forbidden, unknownModel, tooLong, busy, serverDown, refused, offline, cut, tooManySteps, noText
    case other(Int, String)

    /// По коду ответа сервиса; текст ошибки — для тех, у кого своего объяснения нет
    init(status: Int, body: Data) {
        let error = JSONValue(parsing: body)
        let message = error?["error"]?["message"]?.string ?? error?["error"]?.string ?? error?["message"]?.string ?? error?["detail"]?.string ?? ""
        self = switch status {
        case 401: .badKey
        case 402: .noMoney
        case 403: .forbidden
        case 404: .unknownModel
        case 413: .tooLong
        // У OpenAI закончившиеся деньги — тоже 429, но с другим кодом
        case 429: ["insufficient_quota", "billing_hard_limit_reached"].contains(error?["error"]?["code"]?.string ?? "") ? .noMoney : .busy
        case 500...599: .serverDown
        default: .other(status, String(message.prefix(200)))
        }
    }

    /// Можно попробовать ещё раз самим, без вопроса читателю
    var isPassing: Bool { self == .busy || self == .serverDown }

    /// Объяснение при подключении: читатель уже в настройках помощника, ключ и адрес у него перед глазами
    var checkText: String {
        switch self {
        case .badKey: String(localized: "Сервис не принял ключ. Скопируйте его целиком и вставьте заново.")
        case .unknownModel: String(localized: "По этому адресу сервиса нет. Проверьте адрес.")
        default: text
        }
    }

    var text: String {
        switch self {
        case .badKey: String(localized: "Сервис не принял ключ. Проверьте его в настройках помощника.")
        case .noMoney: String(localized: "На счету сервиса закончились деньги. Пополните его на сайте сервиса.")
        case .forbidden: String(localized: "Сервис не пускает с этим ключом. Посмотрите на сайте сервиса, что ключу разрешено.")
        case .unknownModel: String(localized: "Сервис не знает такой модели или адреса. Проверьте их в настройках помощника.")
        case .tooLong: String(localized: "Вопрос получился слишком большим. Спросите о части поменьше.")
        case .busy: String(localized: "Сервис сейчас перегружен. Попробуйте через минуту.")
        case .serverDown: String(localized: "У сервиса неполадки. Попробуйте позже.")
        case .refused: String(localized: "ИИ отказался отвечать на этот вопрос. Попробуйте спросить иначе.")
        case .offline: String(localized: "Нет связи с сервисом. Проверьте интернет.")
        case .cut: String(localized: "Связь прервалась посреди ответа.")
        case .tooManySteps: String(localized: "ИИ слишком долго искал ответ. Попробуйте спросить точнее.")
        case .noText: String(localized: "ИИ прислал пустой ответ.")
        case .other(let status, let message):
            // Ошибка посреди ответа приходит без номера
            if message.isEmpty { String(localized: "Сервис ответил ошибкой \(status).") }
            else if status < 400 { String(localized: "Сервис ответил ошибкой: \(message)") }
            else { String(localized: "Сервис ответил ошибкой \(status): \(message)") }
        }
    }
}

/// Запросы к сервисам. Форматов два: Claude и DeepSeek — `/v1/messages`, остальные — `/chat/completions`.
/// Без библиотек: у Anthropic нет своей для Swift, а нужны всего три запроса
nonisolated enum AssistantWire {
    /// Место с запасом на длинный перевод; лишнего не платят — это предел, а не заказ
    static let outputLimit = 32_000
    static let anthropicVersion = "2026-10-21"

    // MARK: - Вопрос

    static func request(_ connection: AssistantConnection, system: String, tools: [AssistantTool], messages: [JSONValue]) -> URLRequest {
        let body: JSONValue
        let path: String
        switch connection.format {
        case .anthropic:
            path = connection.service == .deepSeek ? "anthropic/v1/messages" : "v1/messages"
            body = anthropicBody(connection, system: system, tools: tools, messages: messages)
        case .openAI:
            path = "chat/completions"
            body = [
                "model": .string(connection.model.id),
                "stream": true,
                "stream_options": ["include_usage": true],
                "messages": .array([["role": "system", "content": .string(system)]] + messages),
                "tools": .array(tools.map { tool in
                    ["type": "function", "function": ["name": .string(tool.name), "description": .string(tool.about), "parameters": tool.schema]]
                }),
            ]
        }
        var request = authorized(connection.base.appending(path: path), service: connection.service, key: connection.key)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("text/event-stream", forHTTPHeaderField: "accept")
        if connection.model.hasFallback { request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta") }
        request.httpBody = body.data
        // Между кусками ответа: домашний компьютер сначала загружает модель, это минуты
        request.timeoutInterval = connection.service == .other ? 600 : 180
        return request
    }

    private static func anthropicBody(_ connection: AssistantConnection, system: String, tools: [AssistantTool], messages: [JSONValue]) -> JSONValue {
        var body: JSONValue = [
            "model": .string(connection.model.id),
            "max_tokens": .number(Double(outputLimit)),
            "stream": true,
            "system": .string(system),
            "messages": .array(messages),
            "tools": .array(tools.map { ["name": .string($0.name), "description": .string($0.about), "input_schema": $0.schema] }),
        ]
        if let effort = connection.model.effort { body["output_config"] = ["effort": .string(effort)] }
        // Начало разговора сервис помнит пять минут, и следующий вопрос дешевле; DeepSeek делает это сам
        if connection.service == .claude { body["cache_control"] = ["type": "ephemeral"] }
        if connection.model.hasFallback { body["fallbacks"] = "default" }
        return body
    }

    // MARK: - Проверка ключа

    /// Список моделей: проверяет ключ и адрес, ничего не стоит
    static func modelsRequest(_ service: AssistantService, base: URL, key: String) -> URLRequest {
        var request = authorized(base.appending(path: service == .claude ? "v1/models" : "models"), service: service, key: key)
        request.timeoutInterval = 20
        return request
    }

    /// Имена моделей из ответа; nil — это не список моделей, значит адрес чужой
    static func modelNames(_ data: Data) -> [String]? {
        JSONValue(parsing: data)?["data"]?.array?.compactMap { $0["id"]?.string }
    }

    /// Сколько на счету — такой запрос есть только у DeepSeek
    static func balanceRequest(base: URL, key: String) -> URLRequest {
        var request = authorized(base.appending(path: "user/balance"), service: .deepSeek, key: key)
        request.timeoutInterval = 20
        return request
    }

    /// «$4.82» → сумма и валюта; счетов бывает два — берём тот, где есть деньги
    static func balance(_ data: Data) -> (amount: Double, currency: String)? {
        let accounts = (JSONValue(parsing: data)?["balance_infos"]?.array ?? []).compactMap { info -> (Double, String)? in
            guard let currency = info["currency"]?.string else { return nil }
            let amount: Double? = switch info["total_balance"] {
            case .number(let value): value
            case .string(let text): Double(text)
            default: nil
            }
            return amount.map { ($0, currency) }
        }
        return accounts.max { $0.0 < $1.0 }
    }

    private static func authorized(_ url: URL, service: AssistantService, key: String) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        if service == .claude {
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue(anthropicVersion, forHTTPHeaderField: "anthropic-version")
        } else if !key.isEmpty {
            request.setValue("Bearer " + key, forHTTPHeaderField: "authorization")
        }
        return request
    }

    // MARK: - Сообщения разговора

    static func question(_ text: String) -> JSONValue { ["role": "user", "content": .string(text)] }

    /// Ответы инструментов: у Claude — все в одном сообщении, у OpenAI — каждый своим
    static func results(_ results: [AssistantResult], format: AssistantFormat) -> [JSONValue] {
        switch format {
        case .anthropic:
            let blocks: [JSONValue] = results.map { result in
                var block: JSONValue = ["type": "tool_result", "tool_use_id": .string(result.id), "content": .string(result.text)]
                if result.isError { block["is_error"] = true }
                return block
            }
            return [["role": "user", "content": .array(blocks)]]
        case .openAI:
            return results.map { ["role": "tool", "tool_call_id": .string($0.id), "content": .string($0.text)] }
        }
    }

    // MARK: - Цена

    /// Сколько токенов примерно в тексте. Считать точно умеет только сервис; русские буквы занимают по два байта и больше токенов
    static func tokens(_ bytes: Int) -> Int { Int((Double(bytes) / 3.5).rounded(.up)) }

    static func cost(_ usage: AssistantUsage, price: AssistantPrice) -> Double {
        (Double(usage.input) * price.input * 1.25 + Double(usage.cached) * price.cached + Double(usage.output) * price.output) / 1_000_000
    }
}

// MARK: - Ответ по кускам

/// Строки потока «data: {…}». Не AsyncLineSequence: он режет строки и по редким знакам внутри JSON (U+2028)
nonisolated struct AssistantLines {
    private var buffer = Data()

    /// Содержимое строки data; nil — строка не кончилась или она служебная
    mutating func feed(_ byte: UInt8) -> Data? {
        guard byte == 0x0A else {
            buffer.append(byte)
            return nil
        }
        return end()
    }

    /// Поток кончился без перевода строки
    mutating func end() -> Data? {
        defer { buffer.removeAll(keepingCapacity: true) }
        if buffer.last == 0x0D { buffer.removeLast() }
        guard buffer.starts(with: Data("data:".utf8)) else { return nil }
        let content = buffer.dropFirst(5).drop { $0 == 0x20 }
        return content.isEmpty ? nil : Data(content)
    }
}

/// Собирает ответ из кусков; каждый кусок — JSON одной строки data
nonisolated protocol AssistantAssembler {
    /// Новый текст для показа
    mutating func feed(_ data: Data) throws -> String
    /// Готовый ответ; поток оборвался раньше времени — ошибка cut
    func finish() throws -> AssistantReply
}

nonisolated extension AssistantFormat {
    var assembler: any AssistantAssembler {
        switch self {
        case .anthropic: AnthropicAssembler()
        case .openAI: OpenAIAssembler()
        }
    }
}

/// Поток Claude и DeepSeek: блоки (мысли, текст, вызовы) приходят по частям, каждый со своим номером
nonisolated struct AnthropicAssembler: AssistantAssembler {
    private var blocks: [Int: JSONValue] = [:]
    /// Вход инструмента приходит обрывками JSON
    private var inputs: [Int: String] = [:]
    private var stopReason: String?
    private var usage = AssistantUsage()

    mutating func feed(_ data: Data) throws -> String {
        guard let event = JSONValue(parsing: data) else { return "" }
        switch event["type"]?.string {
        case "message_start":
            read(event["message"]?["usage"])
        case "content_block_start":
            guard let index = event["index"]?.int, let block = event["content_block"] else { return "" }
            // Между двумя кусками текста был поиск или мысль: новый начинается с новой строки
            let isNext = block["type"]?.string == "text" && blocks.values.contains { !($0["text"]?.string ?? "").isEmpty }
            blocks[index] = block
            return isNext ? "\n\n" + (block["text"]?.string ?? "") : block["text"]?.string ?? ""
        case "content_block_delta":
            guard let index = event["index"]?.int, let delta = event["delta"] else { return "" }
            switch delta["type"]?.string {
            case "text_delta":
                append(delta["text"], to: "text", of: index)
                return delta["text"]?.string ?? ""
            case "thinking_delta": append(delta["thinking"], to: "thinking", of: index)
            case "signature_delta": append(delta["signature"], to: "signature", of: index)
            case "input_json_delta": inputs[index, default: ""] += delta["partial_json"]?.string ?? ""
            default: break
            }
        case "message_delta":
            if let reason = event["delta"]?["stop_reason"]?.string { stopReason = reason }
            read(event["usage"])
        case "error":
            let error = event["error"]
            throw switch error?["type"]?.string {
            case "overloaded_error", "rate_limit_error": AssistantError.busy
            case "api_error", "timeout_error": AssistantError.serverDown
            default: AssistantError.other(200, String((error?["message"]?.string ?? "").prefix(200)))
            }
        default: break
        }
        return ""
    }

    private mutating func append(_ part: JSONValue?, to field: String, of index: Int) {
        guard let part = part?.string, var block = blocks[index] else { return }
        block[field] = .string((block[field]?.string ?? "") + part)
        blocks[index] = block
    }

    /// Числа в последнем событии — итоговые, а не прибавка
    private mutating func read(_ value: JSONValue?) {
        guard let value else { return }
        if let input = value["input_tokens"]?.int { usage.input = input + (value["cache_creation_input_tokens"]?.int ?? 0) }
        if let cached = value["cache_read_input_tokens"]?.int { usage.cached = cached }
        if let output = value["output_tokens"]?.int { usage.output = output }
    }

    func finish() throws -> AssistantReply {
        guard let stopReason else { throw AssistantError.cut }
        var calls: [AssistantCall] = []
        var content: [JSONValue] = []
        for index in blocks.keys.sorted() {
            guard var block = blocks[index] else { continue }
            if block["type"]?.string == "tool_use" {
                // Без параметров приходит пустая строка — это {}
                let text = inputs[index] ?? ""
                let input = text.isEmpty ? (block["input"] ?? [:]) : JSONValue(parsing: text)
                block["input"] = input ?? [:]
                calls.append(AssistantCall(id: block["id"]?.string ?? "", name: block["name"]?.string ?? "", input: input))
            }
            // Пустой кусок текста сервис обратно не принимает
            if block["type"]?.string == "text", (block["text"]?.string ?? "").isEmpty { continue }
            content.append(block)
        }
        // Ответ передали запасной модели: мысли и вызовы первой обратно не посылают, саму отметку — обязательно
        if let border = content.lastIndex(where: { $0["type"]?.string == "fallback" }) {
            let before = Set(["text", "fallback"])
            let dropped = content[..<border].filter { $0["type"]?.string == "tool_use" }.compactMap { $0["id"]?.string }
            content = content[..<border].filter { before.contains($0["type"]?.string ?? "") } + content[border...]
            calls.removeAll { dropped.contains($0.id) }
        }
        let text = content.compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil }.joined(separator: "\n\n")
        let stop: AssistantStop = switch stopReason {
        case "tool_use": calls.isEmpty ? .done : .tools
        case "max_tokens", "model_context_window_exceeded": .length
        case "refusal": .refused
        default: .done
        }
        return AssistantReply(message: ["role": "assistant", "content": .array(content)], text: text,
                              calls: stop == .tools ? calls : [], stop: stop, usage: usage)
    }
}

/// Поток сервисов, которые понимают формат OpenAI
nonisolated struct OpenAIAssembler: AssistantAssembler {
    private struct Call {
        var id = ""
        var name = ""
        var arguments = ""
    }

    private var text = ""
    /// Мысли; некоторые сервисы требуют вернуть их обратно под тем же именем
    private var reasoning = ""
    private var calls: [Call] = []
    /// Номер вызова у сервиса → место в calls
    private var places: [Int: Int] = [:]
    private var finishReason: String?
    private var usage = AssistantUsage()
    private var isDone = false

    mutating func feed(_ data: Data) throws -> String {
        if data == Data("[DONE]".utf8) {
            isDone = true
            return ""
        }
        guard let chunk = JSONValue(parsing: data) else { return "" }
        if let error = chunk["error"], error != .null {
            let status = error["code"]?.int ?? 200
            throw AssistantError(status: status, body: chunk.data)
        }
        if let value = chunk["usage"], value != .null {
            let cached = value["prompt_tokens_details"]?["cached_tokens"]?.int ?? 0
            usage = AssistantUsage(input: (value["prompt_tokens"]?.int ?? 0) - cached, cached: cached, output: value["completion_tokens"]?.int ?? 0)
        }
        guard let choice = chunk["choices"]?[0] else { return "" }
        if let reason = choice["finish_reason"]?.string { finishReason = reason }
        let delta = choice["delta"]
        reasoning += delta?["reasoning_content"]?.string ?? ""
        for part in delta?["tool_calls"]?.array ?? [] { add(part) }
        let piece = delta?["content"]?.string ?? ""
        text += piece
        return piece
    }

    private mutating func add(_ part: JSONValue) {
        let number = part["index"]?.int ?? 0
        let id = part["id"]?.string ?? ""
        // Некоторые серверы дают всем вызовам номер 0: новый id — новый вызов
        let place: Int
        if let known = places[number], id.isEmpty || calls[known].id.isEmpty || calls[known].id == id {
            place = known
        } else {
            place = calls.count
            places[number] = place
            calls.append(Call())
        }
        if !id.isEmpty { calls[place].id = id }
        calls[place].name += part["function"]?["name"]?.string ?? ""
        switch part["function"]?["arguments"] {
        case .string(let text): calls[place].arguments += text
        case .object(let fields): calls[place].arguments = JSONValue.object(fields).text
        default: break
        }
    }

    func finish() throws -> AssistantReply {
        guard finishReason != nil || isDone else { throw AssistantError.cut }
        var message: JSONValue = ["role": "assistant", "content": .string(text)]
        if !reasoning.isEmpty { message["reasoning_content"] = .string(reasoning) }
        let made = calls.enumerated().map { index, call in
            AssistantCall(id: call.id.isEmpty ? "call_\(index)" : call.id, name: call.name,
                          input: call.arguments.trimmingCharacters(in: .whitespaces).isEmpty ? [:] : JSONValue(parsing: call.arguments))
        }
        if !made.isEmpty {
            message["tool_calls"] = .array(zip(made, calls).map { call, raw in
                ["id": .string(call.id), "type": "function",
                 "function": ["name": .string(call.name), "arguments": .string(call.input == nil || raw.arguments.isEmpty ? "{}" : raw.arguments)]]
            })
        }
        let stop: AssistantStop = switch finishReason {
        case "length": .length
        case "content_filter": .refused
        // Часть серверов пишет «stop» и тогда, когда просит инструмент
        default: made.isEmpty ? .done : .tools
        }
        return AssistantReply(message: message, text: text, calls: stop == .tools ? made : [], stop: stop, usage: usage)
    }
}
