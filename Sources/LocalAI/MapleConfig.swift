import Foundation

/// Reads Maple's own proxy settings so the person never pastes an API key into
/// Tally Book. The key stays in Maple's file; Tally Book reads it at connection time and
/// keeps it in memory only.
public struct MapleConfig: Sendable, Equatable {
    public var host: String
    public var port: Int
    public var apiKey: String
    public var enabled: Bool

    public static var defaultURL: URL {
        URL(string: "http://127.0.0.1:8080/v1")!
    }

    public static var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("cloud.opensecret.maple", isDirectory: true)
            .appendingPathComponent("proxy_config.json")
    }

    /// Returns nil when Maple has never been opened or has not written its config.
    public static func read(at url: URL = MapleConfig.fileURL) -> MapleConfig? {
        guard let data = try? Data(contentsOf: url), data.count < 65_536 else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let host = (object["host"] as? String) ?? "127.0.0.1"
        let port = (object["port"] as? NSNumber)?.intValue ?? 8080
        let key = (object["api_key"] as? String) ?? ""
        let enabled = (object["enabled"] as? Bool) ?? true
        return MapleConfig(host: host, port: port, apiKey: key, enabled: enabled)
    }

    /// The base URL Tally Book should call. Falls back to the documented default
    /// port when the config is missing, so the UI can still explain itself.
    public var baseURL: URL? {
        LocalAIPolicy.endpoint(from: "http://\(host):\(port)/v1")
    }
}
