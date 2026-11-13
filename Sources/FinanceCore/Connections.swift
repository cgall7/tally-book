import Foundation

/// An institution Tally Book receives statements from.
///
/// Tally Book never contacts the institution. A connection records where the
/// statement lives, which account it belongs to, and when to expect it, so the
/// app can tell you what is missing instead of guessing.
public struct AccountConnection: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var accountID: String
    /// The page you download statements from. Opened in your browser, never by Tally Book.
    public var statementsURL: String
    /// Day of the month a statement usually arrives, 1...28.
    public var expectedDay: Int
    /// How to recognize this account's statement in the inbox folder, for
    /// example `chase-sapphire-*.pdf`. Empty means "no opinion", and the file
    /// name you imported last time is the only thing that matches.
    public var filePattern: String
    public var note: String
    public var lastOpened: String?
    public var revision: Int

    public init(id: String = UUID().uuidString, name: String, accountID: String, statementsURL: String = "", expectedDay: Int = 1, filePattern: String = "", note: String = "", lastOpened: String? = nil, revision: Int = 1) {
        self.id = id
        self.name = name
        self.accountID = accountID
        self.statementsURL = statementsURL
        self.expectedDay = expectedDay
        self.filePattern = filePattern
        self.note = note
        self.lastOpened = lastOpened
        self.revision = revision
    }

    private enum CodingKeys: String, CodingKey { case id, name, accountID, statementsURL, expectedDay, filePattern, note, lastOpened, revision }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        accountID = try c.decode(String.self, forKey: .accountID)
        statementsURL = try c.decodeIfPresent(String.self, forKey: .statementsURL) ?? ""
        expectedDay = try c.decodeIfPresent(Int.self, forKey: .expectedDay) ?? 1
        filePattern = try c.decodeIfPresent(String.self, forKey: .filePattern) ?? ""
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        lastOpened = try c.decodeIfPresent(String.self, forKey: .lastOpened)
        revision = try c.decodeIfPresent(Int.self, forKey: .revision) ?? 1
    }
}

/// The last file the inbox saw for a connection.
///
/// A scan is an observation, not a financial change, so this is kept beside the
/// egress ledger: it never creates an audit entry, bumps the revision, or turns
/// up in undo. It exists so the app can say "that file is sitting in the folder
/// and still needs you" instead of only reporting silence.
public struct StatementObservation: Codable, Sendable, Equatable {
    public enum Outcome: String, Sendable, Codable {
        /// Tally Book imported it without asking.
        case imported
        /// Tally Book recognized it but needs a decision before committing.
        case waiting
        /// The file matches this connection, but no saved layout exists yet.
        case unrecognized
    }
    public var connectionID: String
    public var fileName: String
    /// The day the scan saw it, `YYYY-MM-DD`.
    public var seenAt: String
    public var outcome: Outcome

    public init(connectionID: String, fileName: String, seenAt: String = FinanceDate.today, outcome: Outcome) {
        self.connectionID = connectionID
        self.fileName = fileName
        self.seenAt = seenAt
        self.outcome = outcome
    }

    public var label: String {
        switch outcome {
        case .imported: return "imported"
        case .waiting: return "needs a decision"
        case .unrecognized: return "needs the import wizard once"
        }
    }
}

/// How a connection is doing, derived from the account's own import history.
public struct ConnectionStatus: Codable, Sendable, Equatable {
    public enum State: String, Sendable, Codable {
        /// Nothing has ever been imported for the linked account.
        case noStatement
        /// A statement arrived this period, or the period has not closed yet.
        case current
        /// The expected arrival day has passed and nothing new arrived.
        case overdue
        /// A file matching this connection is in the inbox and needs you.
        case waiting
    }
    public var state: State
    /// The day Tally Book last received a statement for the account.
    public var lastReceived: String?
    /// The end of the period that statement covered, when the file said so.
    public var periodEnd: String?
    public var daysSince: Int?
    public var nextExpected: String?
    /// The last file the inbox saw for this connection, whether or not it imported.
    public var lastFileName: String?

    public init(state: State, lastReceived: String? = nil, periodEnd: String? = nil, daysSince: Int? = nil, nextExpected: String? = nil, lastFileName: String? = nil) {
        self.state = state
        self.lastReceived = lastReceived
        self.periodEnd = periodEnd
        self.daysSince = daysSince
        self.nextExpected = nextExpected
        self.lastFileName = lastFileName
    }

    /// Plain-language state for the row, with no scolding.
    public var label: String {
        switch state {
        case .noStatement: return "No statement yet"
        case .current: return "Current"
        case .overdue: return "Expected"
        case .waiting: return "Waiting to import"
        }
    }
}

public enum Connections {
    public static let expectedDayRange = 1...28

    public static func status(_ connection: AccountConnection, state: FinanceState, today: String = FinanceDate.today, observation: StatementObservation? = nil) -> ConnectionStatus {
        let batches = state.importBatches
            .filter { $0.accountID == connection.accountID }
            .sorted { $0.createdAt < $1.createdAt }
        // A file Tally Book can see but has not committed is more useful than a
        // "missing" message: it means the statement is here and needs a decision.
        if let observation, observation.connectionID == connection.id, observation.outcome != .imported {
            let received = batches.last.map { String($0.createdAt.prefix(10)) }
            if received == nil || observation.seenAt >= (received ?? "") {
                return ConnectionStatus(
                    state: .waiting,
                    lastReceived: received,
                    periodEnd: batches.last?.endDate,
                    daysSince: received.flatMap { daysBetween($0, today) },
                    nextExpected: expectedDate(connection, today: today),
                    lastFileName: observation.fileName
                )
            }
        }
        guard let last = batches.last else {
            return ConnectionStatus(state: .noStatement, nextExpected: expectedDate(connection, today: today), lastFileName: observation?.fileName)
        }
        let received = String(last.createdAt.prefix(10))
        // An observation older than the last committed statement describes a file
        // that is already accounted for, so the batch names the newer file.
        let seenName = observation.flatMap { $0.connectionID == connection.id && $0.seenAt >= received ? $0.fileName : nil }
        // Expected day has passed this month and nothing arrived after it: the statement is missing.
        let due = String(today.prefix(7)) + "-" + String(format: "%02d", clampedDay(connection))
        let overdue = today > due && received < due
        return ConnectionStatus(
            state: overdue ? .overdue : .current,
            lastReceived: received,
            periodEnd: last.endDate,
            daysSince: daysBetween(received, today),
            nextExpected: expectedDate(connection, today: today),
            lastFileName: seenName ?? last.fileName
        )
    }

    /// Whether a file name belongs to this connection's recipe.
    ///
    /// Case-insensitive glob: `*` matches any run of characters, `?` one
    /// character. A pattern with no wildcard is treated as a substring, because
    /// "sapphire" is what people type and it should not have to be spelled
    /// `*sapphire*`.
    public static func matches(pattern: String, fileName: String) -> Bool {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let name = fileName.lowercased()
        let needle = trimmed.lowercased()
        guard needle.contains("*") || needle.contains("?") else { return name.contains(needle) }
        return glob(needle, name)
    }

    /// The connection a file belongs to, when exactly one claims it. Two
    /// connections claiming one file is ambiguous, so neither wins.
    public static func owner(of fileName: String, in state: FinanceState) -> AccountConnection? {
        let claimants = state.connections.filter { matches(pattern: $0.filePattern, fileName: fileName) }
        return claimants.count == 1 ? claimants[0] : nil
    }

    /// A printable form of the recipe, for the row and for MCP.
    public static func recipeDescription(_ connection: AccountConnection) -> String {
        let pattern = connection.filePattern.trimmingCharacters(in: .whitespacesAndNewlines)
        return pattern.isEmpty ? "Recognized by the file you imported last time" : "Files named \(pattern)"
    }

    private static func glob(_ pattern: String, _ text: String) -> Bool {
        var p = Array(pattern), t = Array(text)
        var pi = 0, ti = 0, star = -1, mark = 0
        while ti < t.count {
            if pi < p.count, p[pi] == "?" || p[pi] == t[ti] { pi += 1; ti += 1 }
            else if pi < p.count, p[pi] == "*" { star = pi; mark = ti; pi += 1 }
            else if star >= 0 { pi = star + 1; mark += 1; ti = mark }
            else { return false }
        }
        while pi < p.count, p[pi] == "*" { pi += 1 }
        return pi == p.count
    }

    /// The next day a statement should land: this month if it has not passed, otherwise next month.
    public static func expectedDate(_ connection: AccountConnection, today: String) -> String {
        let thisMonth = String(today.prefix(7)) + "-" + String(format: "%02d", clampedDay(connection))
        return thisMonth >= today ? thisMonth : FinanceDate.addingMonths(1, to: thisMonth)
    }

    private static func clampedDay(_ connection: AccountConnection) -> Int {
        min(max(connection.expectedDay, 1), 28)
    }

    private static func daysBetween(_ from: String, _ to: String) -> Int? {
        guard let a = FinanceDate.date(from), let b = FinanceDate.date(to) else { return nil }
        return Calendar(identifier: .gregorian).dateComponents([.day], from: a, to: b).day
    }
}
