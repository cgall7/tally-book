import XCTest
@testable import FinanceCore

final class RecurringSuggestionTests: XCTestCase {
    private func state() -> FinanceState {
        FinanceState(accounts: [.init(id: "checking", name: "Checking", kind: .checking)], transactions: ["07", "08", "09"].map { .init(accountID: "checking", date: "2026-\($0)-15", merchant: "Internet Provider", amount: 80) })
    }
    func testStableMonthlyPatternIsOnlyASuggestion() {
        let state = state(), suggestions = RecurringDetector.suggestions(in: state, asOf: "2026-10-29")
        XCTAssertEqual(suggestions.count, 1)
        XCTAssertEqual(suggestions[0].observedMonths, 3)
        XCTAssertEqual(suggestions[0].item.amount, 80)
        XCTAssertEqual(suggestions[0].item.dayOfMonth, 15)
        XCTAssertFalse(suggestions[0].item.isConfirmed)
        XCTAssertTrue(FinanceEngine.upcoming(state, asOf: "2026-10-29").isEmpty)
    }
    func testExistingPlanAndPendingOrDuplicateMonthDoNotSuggest() {
        var state = state()
        state.recurring = [.init(name: "internet provider", accountID: "checking", amount: 80)]
        XCTAssertTrue(RecurringDetector.suggestions(in: state, asOf: "2026-10-29").isEmpty)
        state.recurring = []; state.transactions[0].status = .pending
        XCTAssertTrue(RecurringDetector.suggestions(in: state, asOf: "2026-10-29").isEmpty)
        state.transactions[0].status = .posted
        state.transactions.append(.init(accountID: "checking", date: "2026-09-20", merchant: "Internet Provider", amount: 80))
        XCTAssertTrue(RecurringDetector.suggestions(in: state, asOf: "2026-10-29").isEmpty)
    }
    func testVariableAmountsOrNonconsecutiveMonthsAreNotMonthlyCommitments() {
        var state = state(); state.transactions[1].amount = 250
        XCTAssertTrue(RecurringDetector.suggestions(in: state, asOf: "2026-10-29").isEmpty)
        state.transactions[1].amount = 80; state.transactions[0].date = "2026-06-15"
        XCTAssertTrue(RecurringDetector.suggestions(in: state, asOf: "2026-10-29").isEmpty)
    }
}
