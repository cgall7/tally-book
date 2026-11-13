import Foundation

/// The rule that keeps Tally Book's "data never leaves this Mac" promise intact
/// while still letting a local model read a summary of it.
///
/// There is exactly one exception to the app's zero-networking property and it
/// is this: HTTP to a loopback address. Nothing here can resolve a hostname or
/// reach a LAN address, because `permits(_:)` only accepts the three spellings
/// of this machine and rejects everything else before a request is built.
public enum LocalAIPolicy {
    /// Hosts that mean "this Mac". Deliberately excludes `0.0.0.0`, `.local`,
    /// link-local and any routable address.
    public static let loopbackHosts: Set<String> = ["127.0.0.1", "localhost", "::1"]

    /// True only for http(s) URLs pointing at loopback.
    public static func permits(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        guard let host = url.host?.lowercased() else { return false }
        return loopbackHosts.contains(host)
    }

    /// Normalises what a person might type ("localhost:8080", "127.0.0.1/v1")
    /// into a URL, then applies `permits(_:)`. Returns nil instead of handing
    /// back something that would leave the machine.
    public static func endpoint(from text: String, defaultPort: Int? = nil) -> URL? {
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if !raw.contains("://") { raw = "http://" + raw }
        guard var components = URLComponents(string: raw) else { return nil }
        if components.port == nil, let defaultPort { components.port = defaultPort }
        if components.path.isEmpty || components.path == "/" { components.path = "/v1" }
        guard let url = components.url else { return nil }
        return permits(url) ? url : nil
    }

    /// A short, honest label for where a request goes. Used in the UI so the
    /// destination of every question is visible.
    public static func label(for url: URL) -> String {
        let host = url.host ?? "127.0.0.1"
        let port = url.port.map { ":\($0)" } ?? ""
        return "\(host)\(port)"
    }

    /// Whether a host string is loopback, for validating a typed-in address.
    public static func isLoopback(_ host: String) -> Bool {
        loopbackHosts.contains(host.lowercased())
    }
}
