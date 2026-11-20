import XCTest
@testable import FinanceCore

final class AccountCoverageTests: XCTestCase {
    func testStatementPeriodsAndBalanceEvidenceAreIndependent() throws {
        let checking = Account(id: "checking", name: "Checking")
        let card = Account(id: "card", name: "Card")
        let savings = Account(id: "savings", name: "Savings")
        let october = "2026-10-31"
        var state = FinanceState(
            accounts: [checking, card, savings],
            transactions: [.init(accountID: card.id, date: "2026-09-03", merchant: "Fictional merchant", amount: -5)],
            reconciliations: [
                .init(accountID: checking.id, date: "2026-09-30", statementBalance: 0, ledgerBalance: 0, statementStartDate: "2026-09-01"),
                .init(accountID: checking.id, date: october, statementBalance: 0, ledgerBalance: 0, statementStartDate: "2026-10-01"),
                .init(accountID: card.id, date: october, statementBalance: -5, ledgerBalance: -5, statementStartDate: "2026-10-01"),
                .init(accountID: savings.id, date: "2026-08-02", statementBalance: 0, ledgerBalance: 0)
            ])
        func coverage(_ account: Account, in state: FinanceState) -> AccountCoverage {
            FinanceEngine.accountCoverage(account, in: state, from: "2026-09-01", through: october)
        }

        XCTAssertTrue(coverage(checking, in: state).unverifiedPeriods.isEmpty)
        XCTAssertEqual(coverage(card, in: state).unverifiedPeriods, [.init(start: "2026-09-01", end: "2026-09-30")])
        XCTAssertEqual(coverage(savings, in: state).balanceEvidenceDate, "2026-08-02")
        state.reconciliations.append(.init(accountID: card.id, date: october, statementBalance: -20, ledgerBalance: -5, statementStartDate: "2026-10-01"))
        let exception = coverage(card, in: state)
        XCTAssertEqual(exception.latestReconciliation?.difference, -15)
        XCTAssertNil(exception.balanceEvidenceDate)
        XCTAssertEqual(exception.unverifiedPeriods, [.init(start: "2026-09-01", end: october)])
    }
}
