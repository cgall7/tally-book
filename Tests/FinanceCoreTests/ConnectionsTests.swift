import XCTest
@testable import FinanceCore

final class ConnectionsTests: XCTestCase {
    private func state(batches: [ImportBatch], accountID: String = "a") -> FinanceState {
        FinanceState(
            accounts: [Account(id: "a", name: "Checking"), Account(id: "b", name: "Card", kind: .creditCard)],
            importBatches: batches
        )
    }

    private let connection = AccountConnection(id: "c", name: "Bank statements", accountID: "a", statementsURL: "https://example.com/statements", expectedDay: 5)

    func testNoStatementEverImported() {
        let status = Connections.status(connection, state: state(batches: []), today: "2026-11-08")
        XCTAssertEqual(status.state, .noStatement)
        XCTAssertEqual(status.label, "No statement yet")
        XCTAssertNil(status.lastReceived)
        // Day 5 has already passed this month, so the answer is the next one.
        XCTAssertEqual(status.nextExpected, "2026-12-05")
    }

    func testNoStatementBeforeThisMonthsDueDay() {
        let status = Connections.status(connection, state: state(batches: []), today: "2026-11-02")
        XCTAssertEqual(status.nextExpected, "2026-11-05")
    }

    func testStatementArrivedAfterDueDayIsCurrent() {
        let batches = [ImportBatch(id: "b1", fileName: "oct.pdf", fileHash: "h", accountID: "a", createdAt: "2026-11-05", endDate: "2026-10-31")]
        let status = Connections.status(connection, state: state(batches: batches), today: "2026-11-08")
        XCTAssertEqual(status.state, .current)
        XCTAssertEqual(status.label, "Current")
        XCTAssertEqual(status.lastReceived, "2026-11-05")
        XCTAssertEqual(status.periodEnd, "2026-10-31")
        XCTAssertEqual(status.daysSince, 3)
    }

    func testNothingAfterDueDayIsOverdue() {
        let batches = [ImportBatch(id: "b1", fileName: "sep.pdf", fileHash: "h", accountID: "a", createdAt: "2026-10-05")]
        let status = Connections.status(connection, state: state(batches: batches), today: "2026-11-08")
        XCTAssertEqual(status.state, .overdue)
        XCTAssertEqual(status.label, "Expected")
        XCTAssertEqual(status.nextExpected, "2026-12-05")
    }

    func testBeforeDueDayAnOlderStatementIsStillCurrent() {
        let batches = [ImportBatch(id: "b1", fileName: "sep.pdf", fileHash: "h", accountID: "a", createdAt: "2026-10-05")]
        let status = Connections.status(connection, state: state(batches: batches), today: "2026-11-03")
        XCTAssertEqual(status.state, .current)
        XCTAssertEqual(status.nextExpected, "2026-11-05")
    }

    func testStatementFromAnotherAccountDoesNotCount() {
        let batches = [ImportBatch(id: "b1", fileName: "card.pdf", fileHash: "h", accountID: "b", createdAt: "2026-11-06")]
        let status = Connections.status(connection, state: state(batches: batches), today: "2026-11-08")
        XCTAssertEqual(status.state, .noStatement)
    }

    func testDueDayIsClampedToDaysEveryMonthHas() {
        let late = AccountConnection(name: "Late", accountID: "a", expectedDay: 40)
        XCTAssertEqual(Connections.status(late, state: state(batches: []), today: "2026-11-08").nextExpected, "2026-11-28")
        let early = AccountConnection(name: "Early", accountID: "a", expectedDay: 0)
        XCTAssertEqual(Connections.status(early, state: state(batches: []), today: "2026-11-08").nextExpected, "2026-12-01")
    }

    func testExpectedDateRollsIntoTheNewYear() {
        let december = AccountConnection(name: "Year end", accountID: "a", expectedDay: 20)
        XCTAssertEqual(Connections.expectedDate(december, today: "2026-12-21"), "2027-01-20")
    }

    // MARK: - Recipes: which file belongs to which connection

    func testWildcardPatternCoversEveryMonth() {
        XCTAssertTrue(Connections.matches(pattern: "chase-sapphire-*.pdf", fileName: "Chase-Sapphire-2026-10.pdf"))
        XCTAssertTrue(Connections.matches(pattern: "chase-sapphire-*.pdf", fileName: "chase-sapphire-2026-11.pdf"))
        XCTAssertFalse(Connections.matches(pattern: "chase-sapphire-*.pdf", fileName: "chase-freedom-2026-10.pdf"))
    }

    func testPatternWithoutWildcardsMatchesAsASubstring() {
        XCTAssertTrue(Connections.matches(pattern: "sapphire", fileName: "Statement_SAPPHIRE_October.pdf"))
        XCTAssertFalse(Connections.matches(pattern: "sapphire", fileName: "freedom-2026-10.pdf"))
    }

    func testQuestionMarkMatchesExactlyOneCharacter() {
        XCTAssertTrue(Connections.matches(pattern: "stmt-2026-1?.pdf", fileName: "stmt-2026-11.pdf"))
        XCTAssertFalse(Connections.matches(pattern: "stmt-2026-1?.pdf", fileName: "stmt-2026-110.pdf"))
    }

    func testEmptyPatternClaimsNothing() {
        XCTAssertFalse(Connections.matches(pattern: "", fileName: "anything.pdf"))
        XCTAssertFalse(Connections.matches(pattern: "   ", fileName: "anything.pdf"))
    }

    func testOnlyOneConnectionCanOwnAFile() {
        let only = FinanceState(connections: [
            AccountConnection(id: "c1", name: "Sapphire", accountID: "a", filePattern: "sapphire-*.pdf"),
            AccountConnection(id: "c2", name: "Freedom", accountID: "b", filePattern: "freedom-*.pdf")
        ])
        XCTAssertEqual(Connections.owner(of: "sapphire-2026-10.pdf", in: only)?.id, "c1")
        XCTAssertNil(Connections.owner(of: "statement.pdf", in: only))

        // Two connections claiming one file is ambiguous, so neither wins and the
        // import wizard decides instead of Tally Book guessing.
        let ambiguous = FinanceState(connections: [
            AccountConnection(id: "c1", name: "A", accountID: "a", filePattern: "*.pdf"),
            AccountConnection(id: "c2", name: "B", accountID: "b", filePattern: "sapphire*")
        ])
        XCTAssertNil(Connections.owner(of: "sapphire-2026-10.pdf", in: ambiguous))
    }

    // MARK: - What the inbox last saw

    func testAFileWaitingForADecisionBeatsAMissingStatement() {
        let waiting = StatementObservation(connectionID: "c", fileName: "sapphire-2026-11.pdf", seenAt: "2026-11-08", outcome: .waiting)
        let status = Connections.status(connection, state: state(batches: []), today: "2026-11-08", observation: waiting)
        XCTAssertEqual(status.state, .waiting)
        XCTAssertEqual(status.label, "Waiting to import")
        XCTAssertEqual(status.lastFileName, "sapphire-2026-11.pdf")
    }

    func testAnOlderObservationDoesNotOverrideANewerStatement() {
        let batches = [ImportBatch(id: "b1", fileName: "card.pdf", fileHash: "h", accountID: "a", createdAt: "2026-11-06")]
        let stale = StatementObservation(connectionID: "c", fileName: "old.pdf", seenAt: "2026-10-01", outcome: .waiting)
        let status = Connections.status(connection, state: state(batches: batches), today: "2026-11-08", observation: stale)
        XCTAssertEqual(status.state, .current)
        XCTAssertEqual(status.lastFileName, "card.pdf")
    }

    func testAnImportedObservationDoesNotChangeTheState() {
        let batches = [ImportBatch(id: "b1", fileName: "sapphire-2026-10.pdf", fileHash: "h", accountID: "a", createdAt: "2026-11-06")]
        let done = StatementObservation(connectionID: "c", fileName: "sapphire-2026-10.pdf", seenAt: "2026-11-06", outcome: .imported)
        let status = Connections.status(connection, state: state(batches: batches), today: "2026-11-08", observation: done)
        XCTAssertEqual(status.state, .current)
        XCTAssertEqual(status.lastFileName, "sapphire-2026-10.pdf")
    }

    func testObservationForAnotherConnectionIsIgnored() {
        let other = StatementObservation(connectionID: "different", fileName: "x.pdf", seenAt: "2026-11-08", outcome: .waiting)
        let status = Connections.status(connection, state: state(batches: []), today: "2026-11-08", observation: other)
        XCTAssertEqual(status.state, .noStatement)
    }

    // MARK: - Older vaults

    func testAConnectionStoredBeforeRecipesStillDecodes() throws {
        let legacy = """
        {"id":"c","name":"Bank","accountID":"a","statementsURL":"https://example.com","expectedDay":5,"note":"Joint","revision":3}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AccountConnection.self, from: legacy)
        XCTAssertEqual(decoded.filePattern, "")
        XCTAssertEqual(decoded.revision, 3)
        XCTAssertEqual(decoded.note, "Joint")
    }
}
