import Foundation

/// An institution Hearth receives statements from.
///
/// Hearth never contacts the institution. A connection records where the
/// statement lives, which account it belongs to, and when to expect it, so the
/// app can tell you what is missing instead of guessing.
public struct AccountConnection: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var accountID: String
    /// The page you download statements from. Opened in your browser, never by Hearth.
    public var statementsURL: String
    /// Day of the month a statement usually arrives, 1...28.
    public var expectedDay: Int
    public var note: String
    public var lastOpened: String?
    public var revision: Int

    public init(id: String = UUID().uuidString, name: String, accountID: String, statementsURL: String = "", expectedDay: Int = 1, note: String = "", lastOpened: String? = nil, revision: Int = 1) {
        self.id = id
        self.name = name
        self.accountID = accountID
        self.statementsURL = statementsURL
        self.expectedDay = expectedDay
        self.note = note
        self.lastOpened = lastOpened
        self.revision = revision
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
    }
    public var state: State
    /// The day Hearth last received a statement for the account.
    public var lastReceived: String?
    /// The end of the period that statement covered, when the file said so.
    public var periodEnd: String?
    public var daysSince: Int?
    public var nextExpected: String?

    public init(state: State, lastReceived: String? = nil, periodEnd: String? = nil, daysSince: Int? = nil, nextExpected: String? = nil) {
        self.state = state
        self.lastReceived = lastReceived
        self.periodEnd = periodEnd
        self.daysSince = daysSince
        self.nextExpected = nextExpected
    }

    /// Plain-language state for the row, with no scolding.
    public var label: String {
        switch state {
        case .noStatement: return "No statement yet"
        case .current: return "Current"
        case .overdue: return "Expected"
        }
    }
}

public enum Connections {
    public static let expectedDayRange = 1...28

    public static func status(_ connection: AccountConnection, state: FinanceState, today: String = FinanceDate.today) -> ConnectionStatus {
        let batches = state.importBatches
            .filter { $0.accountID == connection.accountID }
            .sorted { $0.createdAt < $1.createdAt }
        guard let last = batches.last else {
            return ConnectionStatus(state: .noStatement, nextExpected: expectedDate(connection, today: today))
        }
        let received = String(last.createdAt.prefix(10))
        // Expected day has passed this month and nothing arrived after it: the statement is missing.
        let due = String(today.prefix(7)) + "-" + String(format: "%02d", clampedDay(connection))
        let overdue = today > due && received < due
        return ConnectionStatus(
            state: overdue ? .overdue : .current,
            lastReceived: received,
            periodEnd: last.endDate,
            daysSince: daysBetween(received, today),
            nextExpected: expectedDate(connection, today: today)
        )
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
