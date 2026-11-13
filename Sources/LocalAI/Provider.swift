import Foundation

/// The local AI runtimes Tally Book knows how to talk to.
///
/// Every one of these is expected to answer on the loopback interface with an
/// OpenAI-compatible `/v1/chat/completions` endpoint. `LocalAIPolicy` refuses
/// anything that is not loopback, so adding a provider here cannot quietly turn
/// into a network client.
public enum LocalAIProvider: String, CaseIterable, Codable, Sendable, Identifiable {
    case maple
    case ollama
    case lmStudio
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .maple: return "Maple"
        case .ollama: return "Ollama"
        case .lmStudio: return "LM Studio"
        case .custom: return "Another local AI"
        }
    }

    /// The app the user has to open for this provider to answer.
    public var appName: String {
        switch self {
        case .maple: return "Maple"
        case .ollama: return "Ollama"
        case .lmStudio: return "LM Studio"
        case .custom: return ""
        }
    }

    public var bundleIdentifier: String? {
        switch self {
        case .maple: return "cloud.opensecret.maple"
        case .ollama: return "com.electron.ollama"
        case .lmStudio: return "ai.elementlabs.lmstudio"
        case .custom: return nil
        }
    }

    public var defaultPort: Int {
        switch self {
        case .maple: return 8080
        case .ollama: return 11434
        case .lmStudio: return 1234
        case .custom: return 8080
        }
    }

    /// Whether the provider authenticates with a bearer token.
    public var requiresAPIKey: Bool { self == .maple }

    /// Preferred model when the runtime offers several.
    public var preferredModel: String {
        switch self {
        case .maple: return "gpt-oss-120b"
        case .ollama: return ""
        case .lmStudio: return ""
        case .custom: return ""
        }
    }

    /// Plain instructions for the empty state. Factual, no encouragement.
    public var setupHint: String {
        switch self {
        case .maple:
            return "Open Maple. It serves a local API on 127.0.0.1:8080 and Tally Book reads the key from Maple’s own config file."
        case .ollama:
            return "Open Ollama, or run `ollama serve` in Terminal. Tally Book connects to 127.0.0.1:11434."
        case .lmStudio:
            return "Open LM Studio and start its local server on port 1234."
        case .custom:
            return "Any OpenAI-compatible server on this Mac. The address must be loopback."
        }
    }

    public var isChatCapable: Bool { true }
}

/// What Tally Book found when it looked for a runtime.
public enum LocalAIStatus: String, Sendable, Equatable {
    /// Reachable and has at least one model.
    case ready
    /// Reachable but rejected the request; usually a missing or stale API key.
    case needsKey
    /// Nothing is listening on the expected port.
    case notRunning
    /// Listening but no model is loaded.
    case noModels
    /// Installed, but it does not serve chat completions.
    case unsupported

    public var isUsable: Bool { self == .ready }
}

/// One discovered runtime, including enough detail to explain the status to the user.
public struct LocalAIService: Sendable, Identifiable, Equatable {
    public var provider: LocalAIProvider
    public var appName: String
    public var bundleIdentifier: String?
    public var baseURL: URL?
    public var models: [String]
    public var status: LocalAIStatus
    /// One sentence the UI can show verbatim.
    public var detail: String

    public var id: String { provider.rawValue }
    public var isUsable: Bool { status.isUsable && !models.isEmpty }
    public var suggestedModel: String {
        if models.contains(provider.preferredModel) { return provider.preferredModel }
        return models.first ?? provider.preferredModel
    }

    public init(provider: LocalAIProvider, baseURL: URL? = nil, models: [String] = [], status: LocalAIStatus, detail: String, appName: String? = nil, bundleIdentifier: String? = nil) {
        self.provider = provider
        self.baseURL = baseURL
        self.models = models
        self.status = status
        self.detail = detail
        self.appName = appName ?? provider.appName
        self.bundleIdentifier = bundleIdentifier ?? provider.bundleIdentifier
    }
}
