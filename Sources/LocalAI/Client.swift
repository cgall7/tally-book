import Foundation

/// The single place in Tally Book that opens a socket.
///
/// Scope, on purpose: loopback only, no proxy, no cookies, no cache, one POST to
/// `/chat/completions`, response streamed back and rendered. It cannot read a
/// file, run a tool, or change a transaction. Every other guarantee in the app
/// (encrypted vault, broker socket, MCP validation) is untouched by it.
public final class LocalAIClient: @unchecked Sendable {
    public let baseURL: URL
    public let model: String
    public let appName: String
    private let apiKey: String?
    private let session: URLSession
    private let timeout: TimeInterval

    public init(baseURL: URL, apiKey: String?, model: String, appName: String, timeout: TimeInterval = 180) throws {
        guard LocalAIPolicy.permits(baseURL) else {
            throw LocalAIError.notLocal(LocalAIPolicy.label(for: baseURL))
        }
        guard !model.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw LocalAIError.invalidRequest("No model is selected for \(appName).")
        }
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.appName = appName
        self.timeout = timeout
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        // Belt and braces: an empty proxy dictionary keeps the system proxy out of
        // the path even if one is configured on this Mac.
        config.connectionProxyDictionary = [:]
        config.httpCookieStorage = nil
        config.httpCookieAcceptPolicy = .never
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config, delegate: LocalAIRedirectPolicy(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    /// One event from the answer stream. `reasoning` is the model thinking out
    /// loud; `content` is the answer. Only `content` is ever shown as the answer.
    public enum Event: Sendable {
        case reasoning(String)
        case content(String)
    }

    private func request(_ messages: [LocalAIMessage], stream: Bool, temperature: Double) throws -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(stream ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        let body = ChatRequest(model: model, messages: messages, stream: stream, temperature: temperature, max_tokens: nil)
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    /// Streams an answer. Cancelling the consuming task cancels the request.
    public func stream(_ messages: [LocalAIMessage], temperature: Double = 0.2) -> AsyncThrowingStream<Event, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { [weak self] in
                guard let self else { return }
                do {
                    let request = try self.request(messages, stream: true, temperature: temperature)
                    let (bytes, response) = try await self.session.bytes(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else {
                        throw try await self.failure(status: status, body: bytes)
                    }
                    var sawContent = false
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { break }
                        guard !payload.isEmpty, let data = payload.data(using: .utf8) else { continue }
                        guard let chunk = try? JSONDecoder().decode(ChatChunk.self, from: data) else { continue }
                        if let message = chunk.error?.message, !message.isEmpty {
                            throw LocalAIError.refused(status, message)
                        }
                        guard let delta = chunk.choices?.first?.delta else { continue }
                        if let reasoning = delta.reasoning, !reasoning.isEmpty {
                            continuation.yield(.reasoning(reasoning))
                        }
                        if let content = delta.content, !content.isEmpty {
                            sawContent = true
                            continuation.yield(.content(content))
                        }
                    }
                    if !sawContent { throw LocalAIError.empty }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: LocalAIError.cancelled)
                } catch let error as LocalAIError {
                    continuation.finish(throwing: error)
                } catch let error as URLError {
                    continuation.finish(throwing: Self.translate(error, appName: self.appName))
                } catch {
                    continuation.finish(throwing: LocalAIError.refused(0, error.localizedDescription))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Collects a full answer. Used for the connection test in Settings.
    public func complete(_ messages: [LocalAIMessage], temperature: Double = 0.2) async throws -> String {
        var answer = ""
        for try await event in stream(messages, temperature: temperature) {
            if case .content(let piece) = event { answer += piece }
        }
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LocalAIError.empty }
        return trimmed
    }

    /// A bounded non-streaming completion preserves complete function-call arguments.
    public func toolCompletion(_ messages: [LocalAIMessage], tools: [LocalAITool]) async throws -> LocalAIMessage {
        struct Request: Encodable {
            let model: String
            let messages: [LocalAIMessage]
            let tools: [LocalAITool]
            let stream = false
            let temperature = 0.2
        }
        struct Response: Decodable {
            struct Choice: Decodable { let message: LocalAIMessage }
            let choices: [Choice]
        }
        var req = try request(messages, stream: false, temperature: 0.2)
        req.httpBody = try JSONEncoder().encode(Request(model: model, messages: messages, tools: tools))
        guard (req.httpBody?.count ?? 0) <= 262_144 else {
            throw LocalAIError.invalidRequest("This conversation reached its size limit. Start a new question.")
        }
        do {
            let (bytes, response) = try await session.bytes(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw try await failure(status: status, body: bytes) }
            var data = Data()
            for try await byte in bytes {
                try Task.checkCancellation()
                guard data.count < 131_072 else { throw LocalAIError.invalidRequest("The AI response exceeded its size limit.") }
                data.append(byte)
            }
            guard let message = try JSONDecoder().decode(Response.self, from: data).choices.first?.message else { throw LocalAIError.empty }
            return message
        } catch is CancellationError { throw LocalAIError.cancelled }
        catch let error as URLError { throw Self.translate(error, appName: appName) }
    }

    /// Reads the runtime's own error text out of a small buffered body.
    private func failure(status: Int, body: URLSession.AsyncBytes) async throws -> LocalAIError {
        var data = Data()
        do {
            for try await byte in body {
                data.append(byte)
                if data.count > 16_384 { break }
            }
        } catch {}
        let message = Self.errorMessage(from: data)
        switch status {
        case 401, 403: return .unauthorized(appName)
        case 404: return .unsupported(appName)
        default: return .refused(status, message)
        }
    }

    static func errorMessage(from data: Data) -> String {
        if let envelope = try? JSONDecoder().decode(ChatChunk.self, from: data), let message = envelope.error?.message, !message.isEmpty {
            return message
        }
        // A non-streaming error envelope uses a slightly different shape.
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = object["error"] as? [String: Any], let message = error["message"] as? String { return message }
            if let message = object["message"] as? String { return message }
        }
        return String(data: data.prefix(300), encoding: .utf8) ?? ""
    }

    static func translate(_ error: URLError, appName: String) -> LocalAIError {
        switch error.code {
        case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet, .timedOut, .dnsLookupFailed:
            return .notReachable(appName)
        case .cancelled:
            return .cancelled
        default:
            return .refused(0, error.localizedDescription)
        }
    }
}
