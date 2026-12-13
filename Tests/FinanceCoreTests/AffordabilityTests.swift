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

extension AffordabilityTests {
    private var paydayState: FinanceState {
        var state = FinanceState(accounts: [
            .init(id: "cash", name: "Checking", openingBalance: 1300),
            .init(id: "savings", name: "Savings", kind: .savings, openingBalance: 400),
            .init(id: "card", name: "Credit", kind: .creditCard)
        ])
        state.goals = [.init(name: "Reserve", targetAmount: 400, targetDate: "2027-04-01", allocations: [.init(accountID: "savings", amount: 400)])]
        state.recurring = [
            .init(name: "Rent", accountID: "cash", amount: 950, dayOfMonth: 15, isConfirmed: true),
            .init(name: "Payroll", accountID: "cash", amount: 1700, kind: .income, dayOfMonth: 16, isConfirmed: true)
        ]
        return state
    }

    func testFiveHundredBeforePaydaySameDayAndAfter() throws {
        let state = paydayState
        let estimate = Affordability(state: state, day: "2026-12-12")
        func projection(_ cost: Decimal, after days: Int) throws -> Affordability.Projection {
            try XCTUnwrap(estimate.project(purchase: cost, purchaseDay: days, additionalObligations: 0, buffer: 0))
        }
        XCTAssertEqual(try projection(0, after: 0).lowestCash, 750)
        let before = try projection(500, after: 0)
        XCTAssertEqual(before.lowestDate, "2026-12-15")
        XCTAssertEqual(before.lowestCash - before.floor, -150)
        XCTAssertEqual(try projection(500, after: 4).lowestCash, 250, "Debits before same-day pay")
        let after = try projection(500, after: 5)
        XCTAssertEqual(after.lowestCash - after.floor, 350)
        XCTAssertEqual(after.endingCash, before.endingCash)
        XCTAssertEqual(estimate.unverifiedCash.count, 2)
        XCTAssertEqual(try projection(350, after: 0).lowestCash, before.floor)
    }

    func testScheduledPostingsCountOnceAndUseBothTransferLegs() throws {
        var state = paydayState
        state.transactions = [
            .init(accountID: "cash", date: "2026-12-12", merchant: "Today", amount: 10),
            .init(accountID: "cash", date: "2026-12-13", merchant: "Card payment", amount: 125, kind: .transfer, destinationAccountID: "card"),
            .init(accountID: "cash", date: "2026-12-14", merchant: "Rent", amount: 950),
            .init(accountID: "cash", date: "2026-12-14", merchant: "Save", amount: 140, kind: .transfer, destinationAccountID: "savings"),
            .init(accountID: "cash", date: "2026-12-16", merchant: "Payroll", amount: 1700, kind: .income),
            .init(accountID: "cash", date: "2026-12-17", merchant: "Hold", amount: 50, status: .pending),
            .init(accountID: "card", date: "2027-01-11", merchant: "Return", amount: 40, kind: .transfer, destinationAccountID: "cash"),
            .init(accountID: "cash", date: "2027-01-12", merchant: "Later", amount: 9999)
        ]
        let estimate = Affordability(state: state, day: "2026-12-12")
        XCTAssertEqual(estimate.cashTotal, 1690)
        XCTAssertEqual(estimate.pending.map(\.merchant), ["Hold"])
        XCTAssertEqual(estimate.scheduled.compactMap(\.signedAmount), [-125, -950, 1700, 40])
        XCTAssertTrue(estimate.flows.isEmpty)
        let projection = try XCTUnwrap(estimate.project(purchase: 0, purchaseDay: 0, additionalObligations: 0, buffer: 0))
        XCTAssertEqual(projection.lowestCash, 615)
        XCTAssertEqual(projection.lowestDate, "2026-12-14")
        XCTAssertEqual(projection.endingCash, 2355)
    }

    func testRejectsInvalidScenarioInputsAndHonorsEvidence() {
        var state = paydayState
        let day = "2026-12-12"
        state.reconciliations = [.init(accountID: "cash", date: day, statementBalance: 1300, ledgerBalance: 1300, statementStartDate: day)]
        let estimate = Affordability(state: state, day: day)
        XCTAssertEqual(estimate.unverifiedCash.map(\.account.id), ["savings"])
        XCTAssertNil(estimate.project(purchase: 500, purchaseDay: 31, additionalObligations: 0, buffer: 0))
        XCTAssertNil(estimate.project(purchase: -1, purchaseDay: 0, additionalObligations: 0, buffer: 0))
        XCTAssertNil(estimate.project(purchase: 1, purchaseDay: 0, additionalObligations: -1, buffer: 0))
        XCTAssertNil(estimate.project(purchase: 1, purchaseDay: 0, additionalObligations: 0, buffer: Decimal(string: "0.001")!))
    }

    func testRepeatedPlanUsesNearestPostingAndWholeWords() {
        var state = paydayState
        state.recurring.append(.init(name: "Rent", accountID: "cash", amount: 950, dayOfMonth: 2, isConfirmed: true))
        state.transactions = [
            .init(accountID: "cash", date: "2026-12-02", merchant: "December RENT", amount: 950),
            .init(accountID: "cash", date: "2026-12-14", merchant: "Parent", amount: 950)
        ]
        let items = FinanceEngine.upcoming(state, asOf: "2026-12-12", days: 12)
        XCTAssertEqual(items.map(\.date), ["2026-12-15", "2026-12-16"])
        state.transactions[1].merchant = "Rent #2"
        XCTAssertEqual(FinanceEngine.upcoming(state, asOf: "2026-12-12", days: 12).map(\.name), ["Payroll"])
    }

    func testReportsShowUncategorizedRefundsAndNameMissingCurrencies() throws {
        var state = paydayState
        state.accounts[1].currency = "EUR"
        state.transactions = [
            .init(accountID: "cash", date: "2026-12-01", merchant: "Spent", amount: 25),
            .init(accountID: "cash", date: "2026-12-02", merchant: "Refund", amount: -25),
            .init(accountID: "savings", date: "2026-12-03", merchant: "Pay", amount: 10, kind: .income)
        ]
        let flow = try XCTUnwrap(FinanceEngine.monthlyActivity(state, months: ["2026-12"])["2026-12"])
        XCTAssertEqual(flow.uncategorizedCount, 2)
        XCTAssertEqual(flow.uncategorizedSpending, 0)
        XCTAssertEqual(flow.recordedSpending, 0)
        XCTAssertEqual(flow.missingCurrencies, ["EUR"])
        XCTAssertNil(flow.recordedIncome)
    }

    func testGoalEvidenceAppliesOnlyToRelevantAccountsAndDates() throws {
        var state = paydayState
        state.accounts[1].currency = "EUR"
        state.exchangeRates = [.init(currency: "EUR", rateToBase: 1.5, date: "2026-12-13")]
        let goal = try XCTUnwrap(state.goals.first)
        let day = "2026-12-12"
        XCTAssertEqual(FinanceEngine.missingGoalCurrencies(goal, in: state, asOf: day), ["EUR"])
        XCTAssertEqual(FinanceEngine.missingAvailableCurrencies(state, asOf: day), ["EUR"])
        let brief = Advisor.brief(state, focus: .goals, asOf: day)
        XCTAssertTrue(brief.text.contains("unknown pending EUR rates"))
        XCTAssertFalse(brief.text.contains("funded 0.00"))
        XCTAssertTrue(FinanceEngine.missingGoalCurrencies(goal, in: state, asOf: "2026-12-13").isEmpty)
        XCTAssertEqual(FinanceEngine.goalProjection(goal, in: state, asOf: "2026-12-13").funded, 600)
        state.goals[0].allocations = []
        XCTAssertTrue(FinanceEngine.missingGoalCurrencies(state.goals[0], in: state, asOf: day).isEmpty)
        XCTAssertEqual(FinanceEngine.missingAvailableCurrencies(state, asOf: day), ["EUR"])
    }
}
