import XCTest
@testable import FinanceCore

final class AffordabilityTests: XCTestCase {
    func testTemporaryShortfallDespitePositiveEndingCash() throws {
        let account = Account(name: "Checking", openingBalance: 3000)
        var state = FinanceState()
        state.accounts = [account]
        state.goals = [Goal(name: "Reserve", targetAmount: 500, targetDate: "2027-01-01",
                            allocations: [GoalAllocation(accountID: account.id, amount: 500)])]
        state.recurring = [
            RecurringItem(name: "Rent", accountID: account.id, amount: 1200, dayOfMonth: 5, isConfirmed: true),
            RecurringItem(name: "Pay", accountID: account.id, amount: 2000, kind: .income, dayOfMonth: 10, isConfirmed: true),
            RecurringItem(name: "Tuition", accountID: account.id, amount: 800, dayOfMonth: 15, isConfirmed: true)
        ]
        let original = state
        let scenario = Affordability(state: state, day: "2026-11-01")
        let result = try XCTUnwrap(scenario.project(purchase: 1000, purchaseDay: 2, additionalObligations: 0, buffer: 400))
        XCTAssertEqual(result.lowestCash, 800)
        XCTAssertEqual(result.lowestDate, "2026-11-05")
        XCTAssertEqual(result.floor - result.lowestCash, 100)
        XCTAssertEqual(result.endingCash, 2000)
        XCTAssertEqual(scenario.project(purchase: 0, purchaseDay: 2, additionalObligations: 0, buffer: 400)?.lowestCash, 1800)
        XCTAssertEqual(state, original)

        state.recurring[1].isConfirmed = false
        let withoutIncome = Affordability(state: state, day: "2026-11-01")
        XCTAssertEqual(withoutIncome.incomeTotal, 0)
        XCTAssertEqual(withoutIncome.project(purchase: 1000, purchaseDay: 2, additionalObligations: 0, buffer: 400)?.lowestCash, 0)
    }

    func testReconciledCashProjectionStillDisclosesOmittedAccountsAndAnnualObligations() throws {
        let day = "2026-11-01"
        let checking = Account(id: "checking", name: "Checking", openingBalance: 1000)
        let omitted = Account(id: "omitted", name: "Other cash", kind: .savings, isArchived: true)
        let comparison = Reconciliation(accountID: checking.id, date: day, statementBalance: 1000,
                                        ledgerBalance: 1000, statementStartDate: day)
        // The ledger supports monthly plans. An annual premium due today is an external obligation.
        let annualPremium: Decimal = 900
        let state = FinanceState(accounts: [checking, omitted], reconciliations: [comparison])
        try FinanceEngine.validate(state)
        let coverage = FinanceEngine.accountCoverage(checking, in: state, from: day, through: day)
        XCTAssertTrue(coverage.unverifiedPeriods.isEmpty)
        XCTAssertEqual(coverage.balanceEvidenceDate, day)

        let scenario = Affordability(state: state, day: day)
        XCTAssertEqual(scenario.cash.map(\.account.id), [checking.id])
        XCTAssertTrue(scenario.flows.isEmpty)
        let estimate = try XCTUnwrap(scenario.project(purchase: 200, purchaseDay: 0, additionalObligations: 0, buffer: 100))
        XCTAssertGreaterThan(estimate.lowestCash, estimate.floor)
        XCTAssertTrue(estimate.scopeNotice.contains("Omitted accounts"))
        XCTAssertTrue(estimate.scopeNotice.contains("annual"))
        let adjusted = try XCTUnwrap(scenario.project(purchase: 200, purchaseDay: 0, additionalObligations: annualPremium, buffer: 100))
        XCTAssertLessThan(adjusted.lowestCash, adjusted.floor)
        XCTAssertEqual(adjusted.scopeNotice, estimate.scopeNotice)
    }

    func testMissingCashOrConversionWithholdsProjection() {
        var state = FinanceState()
        XCTAssertNil(Affordability(state: state).project(purchase: 10, purchaseDay: 0, additionalObligations: 0, buffer: 0))
        state.accounts = [Account(name: "Foreign savings", kind: .savings, currency: "JPY", openingBalance: 50_000)]
        XCTAssertNil(Affordability(state: state).project(purchase: 10, purchaseDay: 0, additionalObligations: 0, buffer: 0))
    }
}
