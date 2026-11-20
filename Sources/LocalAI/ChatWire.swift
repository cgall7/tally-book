import Foundation

/// Wire types for the OpenAI-compatible surface that local runtimes expose.
/// Only the fields Tally Book needs, decoded leniently: Maple adds fields like
/// `reasoning`, and Ollama's compatibility layer omits others.
public struct LocalAIMessage: Sendable, Codable, Equatable {
    public enum Role: String, Sendable, Codable { case system, user, assistant, tool }
    public var role: Role
    public var content: String
    public var tool_calls: [LocalAIToolCall]? = nil
    public var tool_call_id: String? = nil
    public init(role: Role, content: String) { self.role = role; self.content = content }
    enum CodingKeys: String, CodingKey { case role, content, tool_calls, tool_call_id }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = try c.decode(Role.self, forKey: .role)
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        tool_calls = try c.decodeIfPresent([LocalAIToolCall].self, forKey: .tool_calls)
        tool_call_id = try c.decodeIfPresent(String.self, forKey: .tool_call_id)
    }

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

/// Provider tool calls remain inert until the application validates and executes them.
public struct LocalAIToolCall: Codable, Equatable, Sendable {
    public struct Function: Codable, Equatable, Sendable {
        public var name: String
        public var arguments: String
    }
    public var id: String
    public var type: String
    public var function: Function
}

public struct LocalAITool: Encodable, Sendable {
    public struct Function: Encodable, Sendable {
        public var name: String
        public var description: String
        public var parameters: Data
        enum CodingKeys: String, CodingKey { case name, description, parameters }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(name, forKey: .name)
            try c.encode(description, forKey: .description)
            let object = try JSONDecoder().decode(SchemaValue.self, from: parameters)
            try c.encode(object, forKey: .parameters)
        }
    }
    public var type = "function"
    public var function: Function
    public init(name: String, description: String, schema: Data) {
        function = Function(name: name, description: description, parameters: schema)
    }
}

private indirect enum SchemaValue: Codable, Sendable {
    case object([String:SchemaValue]), array([SchemaValue]), string(String), number(Double), bool(Bool), null
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode([String:SchemaValue].self) { self = .object(v) }
        else { self = .array(try c.decode([SchemaValue].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
}
