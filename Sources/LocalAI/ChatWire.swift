import Foundation

/// Wire types for the OpenAI-compatible surface that local runtimes expose.
/// Only the fields Tally Book needs, decoded leniently: Maple adds fields like
/// `reasoning`, and Ollama's compatibility layer omits others.
public struct LocalAIMessage: Sendable, Codable, Equatable {
    public enum Role: String, Sendable, Codable { case system, user, assistant }
    public var role: Role
    public var content: String
    public init(role: Role, content: String) { self.role = role; self.content = content }
}

struct ChatRequest: Encodable, Sendable {
    var model: String
    var messages: [LocalAIMessage]
    var stream: Bool
    var temperature: Double
    var max_tokens: Int?
}

struct ChatChunk: Decodable, Sendable {
    struct Choice: Decodable, Sendable {
        struct Delta: Decodable, Sendable {
            let content: String?
            let reasoning: String?
        }
        let delta: Delta?
        let finish_reason: String?
    }
    let choices: [Choice]?
    /// Some runtimes return a top-level error object with HTTP 200.
    let error: WireError?
    struct WireError: Decodable, Sendable { let message: String? }
}

struct ModelList: Decodable, Sendable {
    struct Entry: Decodable, Sendable { let id: String }
    let data: [Entry]?
}

/// Errors are written as sentences because they are shown to the person, not logged.
public enum LocalAIError: Error, LocalizedError, Equatable {
    /// The address resolved somewhere other than this Mac.
    case notLocal(String)
    /// Nothing is listening.
    case notReachable(String)
    /// The runtime rejected the key.
    case unauthorized(String)
    /// HTTP status with the runtime's own message.
    case refused(Int, String)
    /// The runtime is reachable but does not serve chat completions.
    case unsupported(String)
    /// The stream ended without a usable answer.
    case empty
    case cancelled
    case invalidRequest(String)

    public var errorDescription: String? {
        switch self {
        case .notLocal(let where_):
            return "That address is not on this Mac (\(where_)). Tally Book only talks to loopback users."
        case .notReachable(let app):
            let name = app.isEmpty ? "The local AI app" : app
            return "\(name) is not running. Open it, then check again."
        case .unauthorized(let app):
            let name = app.isEmpty ? "The local AI app" : app
            return "\(name) rejected the request. Open \(name) and check its local API is on."
        case .refused(let code, let message):
            return message.isEmpty ? "The local AI refused the request (HTTP \(code))." : message
        case .unsupported(let app):
            return "\(app) does not serve chat completions, so it cannot answer questions."
        case .empty:
            return "The local AI returned an empty answer."
        case .cancelled:
            return "Stopped."
        case .invalidRequest(let message):
            return message
        }
    }
}
