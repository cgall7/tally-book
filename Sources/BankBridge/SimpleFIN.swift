import Foundation

/// The rule for the one destination in Tally Book that is not this Mac.
///
/// The local AI path is loopback-only (`LocalAIPolicy`). This is the deliberate
/// exception, and it is narrow on purpose: https, one host family, and only for
/// an access URL the person themselves claimed from a setup token. Nothing here
/// can reach an arbitrary host, follow a redirect, or resolve a name the
/// service chose.
public enum SimpleFINPolicy {
    /// The bridge and its regional siblings. Suffix-matched, so a lookalike
    /// domain such as `bridge.simplefin.org.evil.test` is still rejected.
    public static let hostSuffix = "simplefin.org"

    public static func permits(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https" else { return false }
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        if host == hostSuffix { return true }
        return host.hasSuffix("." + hostSuffix)
    }

    /// Where a setup token is redeemed. Fixed, so a typed-in token cannot point
    /// Tally Book at another server.
    public static let claimURL = URL(string: "https://bridge.simplefin.org/simplefin/create")!

    /// Host and port only. Used for the egress receipt, because the access URL
    /// carries credentials in its userinfo and those must never be written down.
    public static func label(for url: URL) -> String {
        let host = url.host ?? "simplefin.org"
        return url.port.map { "\(host):\($0)" } ?? host
    }

    /// A URL with the credentials removed, if the access URL has any.
    public static func redacted(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false), components.user != nil || components.password != nil else { return url }
        components.user = nil
        components.password = nil
        return components.url ?? url
    }
}

/// What SimpleFIN sends back, decoded strictly enough to be worth trusting.
public struct SimpleFINPayload: Decodable, Sendable {
    public struct Organization: Decodable, Sendable {
        public var name: String?
        public var domain: String?
    }
    public struct Transaction: Decodable, Sendable {
        public var id: String
        /// Unix seconds.
        public var posted: Double?
        public var amount: String
        public var description: String?
        public var payee: String?
        public var memo: String?
        public var pending: Bool?
    }
    public struct Account: Decodable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var currency: String?
        public var balance: String?
        public var org: Organization?
        public var transactions: [Transaction]
    }
    public var errors: [String]?
    public var accounts: [Account]
    public var connections: [String]?

    /// A message worth showing a person, without leaking anything from the
    /// response body that could carry credentials.
    public var problem: String? {
        guard let errors, !errors.isEmpty else { return nil }
        let trimmed = errors.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return trimmed.isEmpty ? "The bridge reported an error." : trimmed.joined(separator: " · ")
    }
}

public enum SimpleFINError: LocalizedError, Equatable {
    case badSetupToken
    case notOptedIn
    case refused(String)
    case http(Int)
    case unreadableResponse
    case credentialsMissing

    public var errorDescription: String? {
        switch self {
        case .badSetupToken: return "That setup token is not a SimpleFIN setup token. Copy the whole token from SimpleFIN."
        case .notOptedIn: return "SimpleFIN is not turned on for this environment."
        case .refused(let message): return message
        case .http(let code): return "SimpleFIN answered with HTTP \(code)."
        case .unreadableResponse: return "SimpleFIN's answer could not be read."
        case .credentialsMissing: return "The saved SimpleFIN access URL has no credentials. Claim a new setup token."
        }
    }
}

/// Turns a claimed access URL into the pieces a request needs.
public struct SimpleFINAccess: Sendable, Equatable {
    public var url: URL
    /// `user:password` from the access URL, sent as an Authorization header.
    /// Kept separate so the URL that gets logged never contains it.
    public var authorization: String

    public init?(accessURL: URL) {
        guard SimpleFINPolicy.permits(accessURL),
              let user = accessURL.user, let password = accessURL.password else { return nil }
        let trimmed = Self.trimmed(accessURL)
        guard let clean = trimmed else { return nil }
        self.url = clean
        self.authorization = "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
    }

    /// The same address without the userinfo.
    public static func trimmed(_ url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.user = nil
        components.password = nil
        return components.url
    }
}

/// Builds one OFX statement per account so fetched transactions go through the
/// same preview, review, deduplication, and provenance path as a downloaded
/// file. Nothing about importing is reimplemented here.
public enum SimpleFINStatement {
    /// A file name that identifies the account and range in change history.
    public static func fileName(account: SimpleFINPayload.Account, startDate: String, endDate: String) -> String {
        let base = account.name.isEmpty ? account.id : account.name
        let safe = base.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return "\(safe) \(startDate) to \(endDate).ofx"
    }

    public static func ofx(account: SimpleFINPayload.Account, transactions: [SimpleFINPayload.Transaction], startDate: String, endDate: String) -> String {
        let currency = account.currency?.uppercased() ?? "USD"
        let rows = transactions.map { transaction -> String in
            let amount = transaction.amount.replacingOccurrences(of: ",", with: "")
            let fitid = xml(transaction.id)
            let name = xml(transaction.payee ?? transaction.description ?? "SimpleFIN")
            let memo = xml(transaction.memo ?? transaction.description ?? "")
            let posted = ofxDate(transaction.posted)
            return """
                  <STMTTRN>
                    <TRNTYPE>OTHER
                    <DTPOSTED>\(posted)
                    <TRNAMT>\(amount)
                    <FITID>\(fitid)
                    <NAME>\(name)
                    <MEMO>\(memo)
                  </STMTTRN>
            """
        }.joined(separator: "\n")
        return """
        OFXHEADER:100
        DATA:OFXSGML
        VERSION:102
        SECURITY:NONE
        ENCODING:USASCII
        CHARSET:1252
        COMPRESSION:NONE
        OLDFILEUID:NONE
        NEWFILEUID:NONE

        <OFX>
        <SIGNONMSGSRSV1><SONRS><STATUS><CODE>0<SEVERITY>INFO</STATUS><DTSERVER>\(ofxDate(nil))<LANGUAGE>ENG</SONRS></SIGNONMSGSRSV1>
        <BANKMSGSRSV1><STMTTRNRS><TRNUID>1<STATUS><CODE>0<SEVERITY>INFO</STATUS>
        <STMTRS><CURDEF>\(currency)
        <BANKACCTFROM><BANKID>simplefin<ACCTID>\(xml(account.id))<ACCTTYPE>CHECKING</BANKACCTFROM>
        <BANKTRANLIST><DTSTART>\(ofxDate(nil))<DTEND>\(ofxDate(nil))
        \(rows)
        </BANKTRANLIST>
        </STMTRS></STMTTRNRS></BANKMSGSRSV1>
        </OFX>
        """
    }

    /// `YYYYMMDD`, always in this Mac's zone so a posted time does not slide a
    /// day because the bridge reports UTC seconds.
    static func ofxDate(_ seconds: Double?) -> String {
        let date = seconds.map { Date(timeIntervalSince1970: $0) } ?? Date()
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        return f.string(from: date)
    }

    /// OFX is SGML-ish: `&`, `<`, `>` in a merchant name would otherwise break it.
    static func xml(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }
}
