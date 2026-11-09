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
}
