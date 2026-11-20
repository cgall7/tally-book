import Foundation

/// The only code in Tally Book that talks to a server that is not on this Mac.
///
/// It is constructed only after a person turns the connector on and claims a
/// setup token, it refuses any address that is not `simplefin.org`, and its
/// session is as forgetful as the local AI one: no cache, no cookies, no proxy.
/// Every call it makes is handed to the egress ledger by the caller.
public final class SimpleFINClient: @unchecked Sendable {
    private let access: SimpleFINAccess
    private let session: URLSession

    public init(access: SimpleFINAccess, timeout: TimeInterval = 60) {
        self.access = access
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.connectionProxyDictionary = [:]
        config.httpCookieStorage = nil
        config.httpCookieAcceptPolicy = .never
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config, delegate: SimpleFINRedirectPolicy(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    /// Claims a setup token and returns the access URL to keep.
    ///
    /// The token is posted once, to a fixed address, exactly as SimpleFIN's
    /// protocol requires. It is never written to disk by Tally Book.
    public static func claim(setupToken: String, timeout: TimeInterval = 60) async throws -> URL {
        let token = setupToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, !token.contains("\n") else { throw SimpleFINError.badSetupToken }
        let url = SimpleFINPolicy.claimURL
        guard SimpleFINPolicy.permits(url) else { throw SimpleFINError.refused("The claim address is not simplefin.org.") }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.connectionProxyDictionary = [:]
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: SimpleFINRedirectPolicy(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(token.utf8)
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SimpleFINError.http(http.statusCode)
        }
        struct Claimed: Decodable { var access_url: String?; var errlist: [String]? }
        guard let claimed = try? JSONDecoder().decode(Claimed.self, from: data) else { throw SimpleFINError.unreadableResponse }
        if let err = claimed.errlist?.first, !err.isEmpty { throw SimpleFINError.refused(err) }
        guard let raw = claimed.access_url, let accessURL = URL(string: raw) else { throw SimpleFINError.unreadableResponse }
        // Refuse a claim that points somewhere other than the service, before the
        // address is ever stored.
        guard SimpleFINPolicy.permits(accessURL), SimpleFINAccess(accessURL: accessURL) != nil else {
            throw SimpleFINError.refused("SimpleFIN returned an address Tally Book will not use.")
        }
        return accessURL
    }

    /// Reads accounts and transactions from `startDate` forward.
    public func accounts(startDate: String, pending: Bool = true) async throws -> SimpleFINPayload {
        guard var components = URLComponents(url: access.url, resolvingAgainstBaseURL: false) else { throw SimpleFINError.unreadableResponse }
        components.path = components.path.hasSuffix("/") ? components.path + "accounts" : components.path + "/accounts"
        var items = [URLQueryItem(name: "start-date", value: startDate)]
        if pending { items.append(URLQueryItem(name: "pending", value: "1")) }
        components.queryItems = items
        guard let url = components.url, SimpleFINPolicy.permits(url) else { throw SimpleFINError.refused("Tally Book will not send a request to that address.") }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(access.authorization, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SimpleFINError.http(http.statusCode)
        }
        guard let payload = try? JSONDecoder().decode(SimpleFINPayload.self, from: data) else { throw SimpleFINError.unreadableResponse }
        if let problem = payload.problem { throw SimpleFINError.refused(problem) }
        return payload
    }

    /// What a receipt should say about this call: where it went and what was
    /// asked, never the credentials and never the accounts that came back.
    public var destination: String { SimpleFINPolicy.label(for: access.url) }

    public func requestDescription(startDate: String) -> String {
        "GET \(SimpleFINPolicy.redacted(access.url).absoluteString)/accounts?start-date=\(startDate)"
    }
}
