import Foundation

enum ChatGPTSpeed: String, CaseIterable, Identifiable, Sendable {
    case automatic, quick, balanced, deep

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "Авто"
        case .quick: "Быстрее"
        case .balanced: "Сбалансированно"
        case .deep: "Глубже"
        }
    }

    fileprivate var reasoningEffort: String? {
        switch self {
        case .automatic: nil
        case .quick: "low"
        case .balanced: "medium"
        case .deep: "high"
        }
    }
}

struct ChatGPTModel: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let availableSpeeds: [ChatGPTSpeed]

    fileprivate init(id: String, name: String, reportedEfforts: [String]?) {
        self.id = id
        self.name = name
        let efforts = Set(reportedEfforts ?? (Self.reasoningModels.contains(id) ? ["low", "medium", "high"] : []))
        availableSpeeds = ChatGPTSpeed.allCases.filter { speed in
            speed.reasoningEffort.map(efforts.contains) ?? true
        }
    }

    // The SIWC catalog can omit reasoning capability details. Only provide extra choices
    // for model IDs documented to accept all three efforts on the public Responses API.
    private static let reasoningModels: Set<String> = [
        "gpt-6.2-astra", "gpt-6.2-sol", "gpt-6.1-sol", "gpt-6.1-terra",
        "gpt-6-astra", "gpt-6-sol", "gpt-6-luna", "gpt-5.6-sol"
    ]
}

struct ChatGPTMessage: Identifiable, Equatable, Sendable {
    enum Role: String, Sendable { case user, assistant }

    let id = UUID()
    let role: Role
    let text: String
}

enum ChatGPTResponsesError: LocalizedError {
    case rejected(status: Int?, code: String?, parameter: String?, requestID: String?)
    case invalidResponse
    case unexpectedAnswerTransport(requestID: String?)
    case invalidAnswerFormat(requestID: String?)
    case noModels
    case incomplete
    case interrupted
    case emptyAnswer

    var requiresFreshAccessToken: Bool {
        guard case let .rejected(status, code, _, _) = self else { return false }
        return status == 401 || code == "subscription_sharing_invalid_user"
    }

    var isUsageLimit: Bool {
        guard case let .rejected(_, code, _, _) = self else { return false }
        return code == "subscription_sharing_usage_limit_exceeded"
    }

    var requiresModelReload: Bool {
        guard case let .rejected(_, code, parameter, _) = self else { return false }
        return code == "model_not_found"
            || (code == "subscription_sharing_unsupported_capability" && parameter == "model")
    }

    private var requiresSpeedChange: Bool {
        guard case let .rejected(_, _, parameter, _) = self, let parameter else { return false }
        return ["reasoning", "reasoning.effort", "reasoning_effort"].contains(parameter)
    }

    var errorDescription: String? {
        switch self {
        case let .rejected(status, code, _, requestID):
            let message: String
            switch code {
            case "subscription_sharing_user_not_eligible":
                message = "Для выбранного аккаунта или рабочего пространства недоступно использование подписки ChatGPT."
            case "subscription_sharing_usage_limit_exceeded":
                message = "Достигнут лимит использования подписки ChatGPT. Проверьте раздел «Использование» в ChatGPT."
            case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable":
                message = "ChatGPT временно не может проверить доступ по подписке. Повторите попытку позже."
            case _ where requiresModelReload:
                message = "Модель ChatGPT больше недоступна. Повтори запрос, чтобы приложение обновило список моделей."
            case _ where requiresSpeedChange:
                message = "ChatGPT не поддерживает эту скорость для выбранной модели. Выбери другую скорость и повтори запрос."
            case "subscription_sharing_unsupported_capability":
                message = "ChatGPT отклонил запрос из-за недоступной возможности."
            case "chatpass_v2_scope_not_authorized", "chatpass_v2_invalid_authorization_context":
                message = "Приложению нужен доступ к подписке. Войдите в ChatGPT и разрешите её использование."
            default:
                switch status ?? 0 {
                case 401: message = "Сеанс ChatGPT недействителен. Войдите в аккаунт снова."
                case 403: message = "ChatGPT ограничил доступ для этого аккаунта, рабочего пространства или региона."
                case 429: message = "ChatGPT ограничил частоту запросов. Повторите попытку позже."
                case 500...599: message = "ChatGPT временно недоступен. Повторите попытку позже."
                default:
                    message = requiresFreshAccessToken
                        ? "Сеанс ChatGPT недействителен. Войдите в аккаунт снова."
                        : "ChatGPT не смог обработать запрос."
                }
            }
            return Self.message(message, requestID: requestID)
        case .invalidResponse: return "ChatGPT вернул данные в неожиданном формате."
        case .unexpectedAnswerTransport(let requestID):
            return Self.message("ChatGPT не открыл поток ответа. Повтори запрос.", requestID: requestID)
        case .invalidAnswerFormat(let requestID):
            return Self.message("Не удалось прочитать ответ ChatGPT. Повтори запрос.", requestID: requestID)
        case .noModels: return "Для этого аккаунта пока нет доступных моделей ChatGPT."
        case .incomplete: return "ChatGPT не смог завершить ответ. Попробуйте уточнить вопрос."
        case .interrupted: return "Соединение прервалось до завершения ответа. Повторите попытку."
        case .emptyAnswer: return "ChatGPT завершил запрос без текста ответа. Попробуйте уточнить вопрос."
        }
    }

    private static func message(_ text: String, requestID: String?) -> String {
        guard let requestID, (1...128).contains(requestID.utf8.count),
              requestID.utf8.allSatisfy({
                  (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                      || $0 == 45 || $0 == 95
              }) else { return text }
        return "\(text) Номер запроса \(requestID)."
    }
}

struct ChatGPTResponses: Sendable {
    private let session: URLSession

    init(session: URLSession? = nil) {
        self.session = session ?? Self.privateSession
    }

    func availableModels(accessToken: String) async throws -> [ChatGPTModel] {
        let request = Self.request(path: "models", accessToken: accessToken)
        let (data, response) = try await session.data(for: request)
        let http = try Self.httpResponse(response)
        if !(200..<300).contains(http.statusCode) {
            throw Self.rejection(http, data: data)
        }
        guard let catalog = try? JSONDecoder().decode(ModelCatalog.self, from: data) else {
            throw ChatGPTResponsesError.invalidResponse
        }
        let models = catalog.models.filter { $0.visibility == "list" }.map {
            ChatGPTModel(id: $0.slug, name: $0.displayName, reportedEfforts: $0.reasoningEfforts)
        }
        guard !models.isEmpty else { throw ChatGPTResponsesError.noModels }
        return models
    }

    func respond(
        accessToken: String,
        model: String,
        speed: ChatGPTSpeed = .automatic,
        instructions: String,
        messages: [ChatGPTMessage],
        onUpdate: @MainActor @Sendable (String) -> Void
    ) async throws -> String {
        let body = ResponseRequest(
            model: model,
            instructions: instructions,
            input: messages.map { ResponseRequest.Message(role: $0.role.rawValue, content: $0.text) },
            reasoning: speed.reasoningEffort.map { ResponseRequest.Reasoning(effort: $0) }
        )
        var request = Self.request(path: "responses", accessToken: accessToken)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")

        let (bytes, response) = try await session.bytes(for: request)
        let task = bytes.task
        defer { task.cancel() }
        return try await withTaskCancellationHandler {
            try await Self.consume(bytes, response: response, onUpdate: onUpdate)
        } onCancel: {
            task.cancel()
        }
    }

    static func consume<Bytes: AsyncSequence>(
        _ bytes: Bytes,
        response: URLResponse,
        onUpdate: @MainActor @Sendable (String) -> Void
    ) async throws -> String where Bytes.Element == UInt8 {
        guard let http = response as? HTTPURLResponse else {
            throw ChatGPTResponsesError.unexpectedAnswerTransport(requestID: nil)
        }
        guard (200..<300).contains(http.statusCode) else {
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count >= 65_536 { break }
            }
            throw Self.rejection(http, data: data)
        }
        let requestID = http.value(forHTTPHeaderField: "x-request-id")
        let mediaType = http.mimeType?.lowercased()
        var iterator = bytes.makeAsyncIterator()
        var prefix = Data()
        let transport: AnswerTransport
        if mediaType == "application/json" || mediaType?.hasSuffix("+json") == true {
            transport = .json
        } else if mediaType == "text/event-stream" {
            transport = .events
        } else if mediaType != "text/html", mediaType != "application/xhtml+xml",
                  let inferred = try await inferTransport(from: &iterator, prefix: &prefix) {
            transport = inferred
        } else {
            throw ChatGPTResponsesError.unexpectedAnswerTransport(requestID: requestID)
        }

        var buffered = prefix.makeIterator()
        func nextByte() async throws -> UInt8? {
            if let byte = buffered.next() { return byte }
            return try await iterator.next()
        }

        if transport == .json {
            var data = Data()
            let limit = 8 * 1024 * 1024
            while let byte = try await nextByte() {
                guard data.count < limit else {
                    throw ChatGPTResponsesError.invalidAnswerFormat(requestID: requestID)
                }
                data.append(byte)
            }
            try Task.checkCancellation()
            let text = try completedJSONAnswer(data, requestID: requestID)
            await onUpdate(text)
            return text
        }

        var text = ""
        var stream = EventStream()
        let decoder = JSONDecoder()
        while let byte = try await nextByte() {
            guard let frame = stream.append(byte) else { continue }
            if frame.data == Data("[DONE]".utf8) { break }
            if frame.data.allSatisfy({ $0 == 9 || $0 == 10 || $0 == 13 || $0 == 32 })
                || frame.name == "ping" || frame.name == "keepalive" { continue }
            try Task.checkCancellation()
            decoder.userInfo[.responseEventName] = frame.name
            guard let event = try? decoder.decode(ResponseEvent.self, from: frame.data) else {
                throw ChatGPTResponsesError.invalidAnswerFormat(requestID: requestID)
            }
            switch event {
            case .delta(let delta):
                text.append(delta)
                await onUpdate(text)
            case .completed(let finalText, let unreadableOutput):
                if let finalText, !finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   finalText != text {
                    text = finalText
                    await onUpdate(text)
                }
                if unreadableOutput, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    throw ChatGPTResponsesError.invalidAnswerFormat(requestID: requestID)
                }
                return try nonEmptyAnswer(text)
            case .incomplete: throw ChatGPTResponsesError.incomplete
            case .failed(let code, let parameter):
                throw ChatGPTResponsesError.rejected(
                    status: nil, code: code, parameter: parameter, requestID: requestID
                )
            case .other: break
            }
        }
        try Task.checkCancellation()
        throw ChatGPTResponsesError.interrupted
    }

    private enum AnswerTransport { case json, events }

    private static func inferTransport<Iterator: AsyncIteratorProtocol>(
        from iterator: inout Iterator, prefix: inout Data
    ) async throws -> AnswerTransport? where Iterator.Element == UInt8 {
        let markers = [":", "data:", "event:", "id:", "retry:"].map { Array($0.utf8) }
        let utf8BOM: [UInt8] = [0xEF, 0xBB, 0xBF]
        // Keep the bytes already read so the streamer still sees the first event.
        for _ in 0..<4_096 {
            try Task.checkCancellation()
            guard let byte = try await iterator.next() else { return nil }
            prefix.append(byte)
            if prefix.count < utf8BOM.count, utf8BOM.starts(with: prefix) { continue }
            let body = prefix.starts(with: utf8BOM) ? prefix.dropFirst(utf8BOM.count) : prefix[...]
            let start = body.drop(while: { $0 == 9 || $0 == 10 || $0 == 13 || $0 == 32 })
            guard let first = start.first else { continue }
            if first == 0x7B { return .json }
            if markers.contains(where: { start.starts(with: $0) }) { return .events }
            guard markers.contains(where: { $0.starts(with: start) }) else { return nil }
        }
        return nil
    }

    private static func completedJSONAnswer(_ data: Data, requestID: String?) throws -> String {
        let decoder = JSONDecoder()
        if let failure = try? decoder.decode(APIErrorEnvelope.self, from: data).error {
            throw ChatGPTResponsesError.rejected(
                status: nil, code: failure.code, parameter: failure.param, requestID: requestID
            )
        }
        guard let response = try? decoder.decode(ResponseStatus.self, from: data),
              response.object == "response" else {
            throw ChatGPTResponsesError.invalidAnswerFormat(requestID: requestID)
        }
        switch response.status {
        case "completed":
            guard let output = try? decoder.decode(ResponseOutput.self, from: data) else {
                throw ChatGPTResponsesError.invalidAnswerFormat(requestID: requestID)
            }
            return try nonEmptyAnswer(output.text)
        case "incomplete": throw ChatGPTResponsesError.incomplete
        case "failed":
            throw ChatGPTResponsesError.rejected(status: nil, code: nil, parameter: nil, requestID: requestID)
        default: throw ChatGPTResponsesError.interrupted
        }
    }

    private static func nonEmptyAnswer(_ text: String) throws -> String {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ChatGPTResponsesError.emptyAnswer
        }
        return text
    }

    private static let privateSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 180
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    private static func request(path: String, accessToken: String) -> URLRequest {
        let baseURL = URL(string: "https://api.openai.com/v1")!
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    private static func httpResponse(_ response: URLResponse) throws -> HTTPURLResponse {
        guard let http = response as? HTTPURLResponse else { throw ChatGPTResponsesError.invalidResponse }
        return http
    }

    private static func rejection(_ response: HTTPURLResponse, data: Data) -> ChatGPTResponsesError {
        let error = try? JSONDecoder().decode(APIErrorEnvelope.self, from: data).error
        return .rejected(
            status: response.statusCode,
            code: error?.code,
            parameter: error?.param,
            requestID: response.value(forHTTPHeaderField: "x-request-id")
        )
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

private struct ModelCatalog: Decodable {
    struct Model: Decodable {
        private struct ReasoningLevel: Decodable {
            let effort: String
        }

        let slug: String
        let displayName: String
        let visibility: String
        let reasoningEfforts: [String]?

        enum CodingKeys: String, CodingKey {
            case slug, visibility
            case displayName = "display_name"
            case reasoningEfforts = "supported_reasoning_levels"
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            slug = try values.decode(String.self, forKey: .slug)
            displayName = try values.decode(String.self, forKey: .displayName)
            visibility = try values.decode(String.self, forKey: .visibility)
            reasoningEfforts = try? values.decode([ReasoningLevel].self, forKey: .reasoningEfforts).map(\.effort)
        }
    }

    let models: [Model]
}

private struct ResponseRequest: Encodable {
    struct Message: Encodable {
        let role: String
        let content: String
    }

    struct Reasoning: Encodable {
        let effort: String
    }

    let model: String
    let instructions: String
    let input: [Message]
    let reasoning: Reasoning?
    let store = false
    let stream = true
}

private struct APIError: Decodable {
    let code: String?
    let param: String?
}

private struct APIErrorEnvelope: Decodable {
    let error: APIError
}

private struct ResponseStatus: Decodable {
    let object: String
    let status: String
}

private struct ResponseOutput: Decodable {
    struct Item: Decodable {
        private struct Content: Decodable {
            let text: String?
            private enum CodingKeys: String, CodingKey { case type, text, refusal }

            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                switch try fields.decodeIfPresent(String.self, forKey: .type) {
                case "output_text": text = try fields.decode(String.self, forKey: .text)
                case "refusal": text = try fields.decode(String.self, forKey: .refusal)
                case nil:
                    text = try fields.decodeIfPresent(String.self, forKey: .text)
                        ?? fields.decodeIfPresent(String.self, forKey: .refusal)
                default: text = nil
                }
            }
        }

        let text: String?
        private enum CodingKeys: String, CodingKey { case type, content }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            guard try fields.decode(String.self, forKey: .type) == "message" else {
                text = nil
                return
            }
            text = try fields.decodeIfPresent([Content].self, forKey: .content)?.compactMap(\.text).joined()
        }
    }

    let output: [Item]?
    var text: String { output?.compactMap(\.text).joined(separator: "\n\n") ?? "" }
}

private extension CodingUserInfoKey {
    static let responseEventName = CodingUserInfoKey(rawValue: "responseEventName")!
}

private enum ResponseEvent: Decodable {
    case delta(String)
    case completed(text: String?, unreadableOutput: Bool)
    case failed(String?, String?)
    case incomplete
    case other

    private enum CodingKeys: String, CodingKey { case type, delta, response, error, code, param }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let type = try fields.decodeIfPresent(String.self, forKey: .type)
            ?? decoder.userInfo[.responseEventName] as? String
        switch type {
        case "response.output_text.delta", "response.refusal.delta":
            self = .delta(try fields.decode(String.self, forKey: .delta))
        case "response.completed":
            do {
                let output = try fields.decodeIfPresent(ResponseOutput.self, forKey: .response)
                self = .completed(text: output?.text, unreadableOutput: false)
            } catch {
                self = .completed(text: nil, unreadableOutput: true)
            }
        case "response.incomplete":
            self = .incomplete
        case "response.failed", "error":
            let response = try? fields.decode(APIErrorEnvelope.self, forKey: .response)
            let error = response?.error ?? (try? fields.decode(APIError.self, forKey: .error))
            let code = error?.code ?? (try? fields.decode(String.self, forKey: .code))
            let parameter = error?.param ?? (try? fields.decode(String.self, forKey: .param))
            self = .failed(code, parameter)
        default:
            self = .other
        }
    }
}

private struct EventStream {
    struct Frame {
        let name: String?
        let data: Data
    }

    private var line = Data()
    private var data = Data()
    private var name: String?
    private var afterCarriageReturn = false
    private var firstLine = true

    mutating func append(_ byte: UInt8) -> Frame? {
        let skipLineFeed = afterCarriageReturn && byte == 10
        afterCarriageReturn = byte == 13
        if skipLineFeed { return nil }
        guard byte == 10 || byte == 13 else {
            line.append(byte)
            return nil
        }

        defer { line.removeAll(keepingCapacity: true) }
        if firstLine {
            firstLine = false
            if line.starts(with: [0xEF, 0xBB, 0xBF]) { line.removeFirst(3) }
        }
        if line.isEmpty {
            defer { name = nil }
            guard !data.isEmpty else { return nil }
            let frame = Frame(name: name, data: Data(data.dropLast())) // SSE data fields add one LF.
            data.removeAll(keepingCapacity: true)
            return frame
        }
        var value = line[...]
        if value.starts(with: "event:".utf8) {
            value = value.dropFirst(6)
            if value.first == 32 { value = value.dropFirst() }
            name = value.isEmpty ? nil : String(decoding: value, as: UTF8.self)
            return nil
        } else if value == Data("event".utf8) {
            name = nil
            return nil
        } else if value.starts(with: "data:".utf8) {
            value = value.dropFirst(5)
            if value.first == 32 { value = value.dropFirst() }
        } else if value == Data("data".utf8) {
            value = value.dropLast(4)
        } else {
            return nil
        }
        data.append(contentsOf: value)
        data.append(10)
        return nil
    }
}
