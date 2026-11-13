import Foundation

/// One account the bridge reports, and where its transactions should land.
///
/// The link is a choice you make once, not something Tally Book guesses at sync
/// time: an unmatched account is simply left alone until you say where it goes.
public struct BridgeAccountLink: Codable, Sendable, Equatable, Identifiable {
    /// The bridge's account identifier. Stable across syncs.
    public var id: String
    public var name: String
    public var organization: String
    public var currency: String
    public var balance: String
    /// The Tally Book account this one imports into. Empty means "not yet chosen".
    public var accountID: String

    public init(id: String, name: String, organization: String = "", currency: String = "USD", balance: String = "", accountID: String = "") {
        self.id = id; self.name = name; self.organization = organization; self.currency = currency; self.balance = balance; self.accountID = accountID
    }

    public var isLinked: Bool { !accountID.isEmpty }
}

/// The opt-in record for the one non-local service Tally Book can talk to.
///
/// This is deliberately kept out of the vault document: turning the bridge on
/// should not put a bank access token inside a backup, an export, or the
/// encrypted history that undo replays. It lives in a protected local file and
/// is deleted when the bridge is turned off.
public struct BridgeSettings: Codable, Sendable, Equatable {
    public var enabled: Bool
    /// The bridge's access URL, including the credentials it was issued. Never
    /// shown in the interface, never written to the egress ledger.
    public var accessURL: String
    public var linkedAt: String
    public var lastSyncAt: String
    public var lastError: String
    public var accounts: [BridgeAccountLink]

    public init(enabled: Bool = false, accessURL: String = "", linkedAt: String = "", lastSyncAt: String = "", lastError: String = "", accounts: [BridgeAccountLink] = []) {
        self.enabled = enabled; self.accessURL = accessURL; self.linkedAt = linkedAt
        self.lastSyncAt = lastSyncAt; self.lastError = lastError; self.accounts = accounts
    }

    public var access: SimpleFINAccess? {
        guard let url = URL(string: accessURL) else { return nil }
        return SimpleFINAccess(accessURL: url)
    }

    public var linkedAccounts: [BridgeAccountLink] { accounts.filter(\.isLinked) }

    /// The only part of the credential worth showing: the host it talks to.
    public var destination: String {
        URL(string: accessURL).map { SimpleFINPolicy.label(for: $0) } ?? "bridge.simplefin.org"
    }

    public func link(for id: String) -> BridgeAccountLink? { accounts.first { $0.id == id } }

    public mutating func assign(_ accountID: String, to id: String) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[index].accountID = accountID
    }
}

/// Reads and writes one bridge file per environment.
///
/// Files are created owner-only inside an owner-only directory, the same shape
/// as an agent connection credential. Everything here is synchronous and small;
/// nothing in this type reaches the network.
public struct BridgeSettingsStore: Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    public func fileURL(for environmentID: String) -> URL {
        directory.appendingPathComponent(environmentID + ".json")
    }

    public func read(_ environmentID: String) -> BridgeSettings? {
        guard let data = try? Data(contentsOf: fileURL(for: environmentID)) else { return nil }
        return try? JSONDecoder().decode(BridgeSettings.self, from: data)
    }

    public func write(_ settings: BridgeSettings, for environmentID: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = fileURL(for: environmentID)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(settings).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Forgets the credential. Nothing else in the environment changes, so the
    /// transactions already imported stay exactly where they are.
    public func remove(_ environmentID: String) throws {
        let url = fileURL(for: environmentID)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }
}
