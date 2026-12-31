import Foundation

/// Сеть помощника: ответ по кускам и проверка ключа. Ключ уходит только на адрес выбранного сервиса
nonisolated enum AssistantClient {
    /// Без кэша и cookie на диске: в ответах — отрывки книги
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        // Весь ответ целиком: длинный перевод на домашнем компьютере идёт долго
        configuration.timeoutIntervalForResource = 1800
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    // MARK: - Вопрос

    @concurrent
    static func send(_ request: URLRequest, _ format: AssistantFormat, _ onText: @escaping @MainActor @Sendable (String) -> Void) async throws -> AssistantReply {
        var attempt = 0
        while true {
            do {
                return try await stream(request, format, onText)
            } catch let retry as Retry {
                // Ответ ещё не начался: перегрузка часто проходит за секунды
                guard attempt < 2 else { throw retry.error }
                attempt += 1
                try await Task.sleep(for: .seconds(min(retry.after ?? pow(2, Double(attempt)), 20)))
            } catch let error as URLError {
                throw error.code == .cancelled ? CancellationError() : AssistantError.offline
            }
        }
    }

    private struct Retry: Error {
        let error: AssistantError
        let after: Double?
    }

    @concurrent
    private static func stream(_ request: URLRequest, _ format: AssistantFormat, _ onText: @escaping @MainActor @Sendable (String) -> Void) async throws -> AssistantReply {
        let (bytes, response) = try await session.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if body.count > 20_000 { break }
            }
            let error = AssistantError(status: status, body: body)
            if error.isPassing {
                throw Retry(error: error, after: (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "retry-after").flatMap(Double.init))
            }
            throw error
        }
        var assembler = format.assembler
        var lines = AssistantLines()
        // Экран обновляем не чаще двадцати раз в секунду: кусков бывает сотня
        var waiting = "", shownAt = ContinuousClock.now
        var hasText = false
        do {
            for try await byte in bytes {
                guard let data = lines.feed(byte) else { continue }
                waiting += try assembler.feed(data)
                if !waiting.isEmpty, ContinuousClock.now - shownAt > .milliseconds(50) {
                    hasText = true
                    await onText(waiting)
                    waiting = ""
                    shownAt = .now
                }
            }
            if let data = lines.end() { waiting += try assembler.feed(data) }
        } catch let error as URLError where error.code != .cancelled {
            throw AssistantError.cut
        } catch let error as AssistantError where error.isPassing && !hasText {
            throw Retry(error: error, after: nil)
        }
        if !waiting.isEmpty { await onText(waiting) }
        return try assembler.finish()
    }

    // MARK: - Проверка

    struct Check: Equatable, Sendable {
        /// Модели сервиса; у «Другого» из них выбирают
        let models: [String]
        /// Сколько на счету — если сервис умеет сказать
        var balance: String?
    }

    /// Работает ли ключ. Список моделей ничего не стоит
    @concurrent
    static func check(_ service: AssistantService, base: URL, key: String) async throws -> Check {
        let data = try await load(AssistantWire.modelsRequest(service, base: base, key: key))
        guard let models = AssistantWire.modelNames(data) else { throw AssistantError.unknownModel }
        guard service == .deepSeek else { return Check(models: models) }
        let balance = try? await load(AssistantWire.balanceRequest(base: base, key: key))
        return Check(models: models, balance: balance.flatMap(AssistantWire.balance).map { amount, currency in
            amount.formatted(.currency(code: currency).presentation(.narrow))
        })
    }

    @concurrent
    private static func load(_ request: URLRequest) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw AssistantError(status: status, body: data) }
            return data
        } catch let error as URLError {
            throw error.code == .cancelled ? CancellationError() : AssistantError.offline
        }
    }
}

/// Переадресацию не выполняем: иначе ключ и отрывок книги ушли бы на другой адрес
nonisolated private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
