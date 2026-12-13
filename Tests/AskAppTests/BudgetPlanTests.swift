import XCTest
import FinanceCore
@testable import TallyBookApp

final class BudgetPlanTests: XCTestCase {
    private let day = "2026-12-12"
    private let month = "2026-12"

    private func ledger() -> FinanceState {
        FinanceState(
            accounts: [.init(id: "a", name: "Checking", openingDate: "2026-01-01")],
            categories: [.init(id: "food", name: "Food"), .init(id: "rent", name: "Rent"),
                         .init(id: "travel", name: "Travel"), .init(id: "pets", name: "Pets")],
            transactions: [
                .init(accountID: "a", date: "2026-11-01", merchant: "Grocer", amount: 50, categoryID: "food"),
                .init(accountID: "a", date: "2026-11-05", merchant: "Apartment", amount: 900, categoryID: "rent"),
                .init(accountID: "a", date: "2026-11-20", merchant: "Rail", amount: 100, categoryID: "travel")
            ],
            budgets: [
                .init(month: month, categoryID: "food", planned: 60),
                .init(month: month, categoryID: "rent", planned: 850, items: [.init(name: "Lease", amount: 850)])
            ])
    }

    func testSuggestionsKeepExistingTargetsAndNamedItemsAndSkipUnplannedFields() throws {
        var state = ledger()
        let before = state.budgets
        let draft = MonthlyPlanDraft(state: state, month: month, useProposal: true, asOf: day)
        XCTAssertTrue(draft.hasSuggestions)
        XCTAssertEqual(draft.amounts["food"], "60")
        XCTAssertEqual(draft.amounts["rent"], "850")
        XCTAssertNil(draft.amounts["pets"])
        try draft.apply(to: &state)
        XCTAssertEqual(state.budgets.count, 3)
        XCTAssertEqual(Array(state.budgets.prefix(2)), before)
        XCTAssertEqual(state.budgets.last?.planned, 100)
        try FinanceEngine.validate(state)
    }

    func testCurrentMonthAndIncompleteRatesAloneGiveNoSuggestion() throws {
        var state = ledger()
        state.accounts[0].currency = "EUR"
        var draft = MonthlyPlanDraft(state: state, month: month, useProposal: true, asOf: day)
        XCTAssertFalse(draft.hasSuggestions)
        XCTAssertFalse(draft.hasChanges)
        state.transactions = [.init(accountID: "a", date: day, merchant: "Grocer", amount: 10, categoryID: "food")]
        state.accounts[0].currency = "USD"
        draft = MonthlyPlanDraft(state: state, month: month, useProposal: true, asOf: day)
        XCTAssertFalse(draft.hasSuggestions)
        XCTAssertFalse(draft.hasChanges)
    }

    func testManualPlanRequiresAnExplicitZeroAndRejectsStaleOrInvalidInput() throws {
        var state = ledger()
        var draft = MonthlyPlanDraft(state: state, month: month, useProposal: false, asOf: day)
        for invalid in ["", "47,83", "-1", "0.005"] {
            draft.amounts["food"] = invalid
            XCTAssertFalse(draft.valid)
            XCTAssertThrowsError(try draft.apply(to: &state))
        }
        draft.amounts["food"] = "0"
        XCTAssertTrue(draft.valid)
        try draft.apply(to: &state)
        XCTAssertEqual(state.budgets.first?.planned, 0)
        XCTAssertThrowsError(try draft.apply(to: &state))
    }

    func testZeroIsDistinctFromMissingCategoryEvidenceAndMissingRates() throws {
        var state = ledger()
        state.transactions.append(contentsOf: [
            .init(accountID: "a", date: day, merchant: "Sale", amount: 50, categoryID: "food"),
            .init(accountID: "a", date: day, merchant: "Refund", amount: -50, categoryID: "food"),
            .init(accountID: "a", date: day, merchant: "Pending", amount: 40, categoryID: "food", status: .pending),
            .init(accountID: "a", date: "2026-12-13", merchant: "Future", amount: 90, categoryID: "food")
        ])
        let activity = try XCTUnwrap(FinanceEngine.monthlyActivity(state, months: [month], through: day)[month])
        XCTAssertEqual(activity.budgetSpent("food"), 0)
        XCTAssertNil(activity.budgetSpent("travel"))
        state.accounts[0].currency = "EUR"
        let missing = try XCTUnwrap(FinanceEngine.monthlyActivity(state, months: [month], through: day)[month])
        XCTAssertNil(missing.budgetSpent("food"))
    }
}
