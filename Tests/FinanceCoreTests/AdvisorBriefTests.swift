import XCTest
@testable import FinanceCore

final class AdvisorBriefTests: XCTestCase {

    private func state() -> FinanceState {
        FinanceState(
            householdName: "Colin & Kat Family",
            accounts: [
                Account(id: "checking", name: "Strike Checking", kind: .checking, openingBalance: 4200),
                Account(id: "card", name: "Hood Credit Card", kind: .creditCard, openingBalance: -4000, openingDate: "2026-10-01"),
                Account(id: "house", name: "Primary residence", kind: .asset, openingBalance: 0, valuationMode: .manual, manualValue: 850_000, valuationDate: "2026-09-30")
            ],
            categories: [
                Category(id: "housing", name: "Housing"),
                Category(id: "dining", name: "Dining")
            ],
            transactions: [
                Transaction(accountID: "checking", date: "2026-10-02", merchant: "Rocket Mortgage", amount: 2714.55, kind: .expense, categoryID: "housing"),
                Transaction(accountID: "card", date: "2026-10-04", merchant: "Whole Foods", amount: 925, kind: .expense, categoryID: "housing"),
                Transaction(accountID: "card", date: "2026-10-05", merchant: "Corner Table", amount: 620, kind: .expense, categoryID: "dining"),
                Transaction(accountID: "checking", date: "2026-10-06", merchant: "Payroll", amount: 9000, kind: .income)
            ],
            budgets: [
                BudgetLine(month: "2026-10", categoryID: "housing", planned: 3000),
                BudgetLine(month: "2026-10", categoryID: "dining", planned: 900)
            ]
        )
    }

    func testBriefNamesTheCategoryThatWentOver() {
        let brief = Advisor.brief(state(), asOf: "2026-10-20")
        XCTAssertTrue(brief.text.contains("Dining: planned 900.00, spent 620.00, under by 280.00"), brief.text)
        XCTAssertTrue(brief.text.contains("Housing: planned 3000.00, spent 3639.55, over by 639.55"), brief.text)
        XCTAssertTrue(brief.text.contains("HOUSEHOLD: Colin & Kat Family"))
        XCTAssertTrue(brief.text.contains("NET WORTH:"))
    }

    func testBriefListsTransactionsNewestFirstWithinTheLimit() {
        let brief = Advisor.brief(state(), asOf: "2026-10-20", recentTransactions: 2)
        XCTAssertTrue(brief.text.contains("2 of 4"), brief.text)
        let first = brief.text.range(of: "Payroll")
        let second = brief.text.range(of: "Corner Table")
        XCTAssertNotNil(first)
        XCTAssertNotNil(second)
        if let first, let second { XCTAssertLessThan(first.lowerBound, second.lowerBound) }
        XCTAssertFalse(brief.text.contains("Rocket Mortgage"), "the third-newest row should be outside a two-row listing")
        XCTAssertEqual(brief.transactionCount, 2)
        XCTAssertEqual(brief.accountCount, 3)
        XCTAssertEqual(brief.categoryCount, 2)
    }

    func testBriefDisclosesWhatItShared() {
        let brief = Advisor.brief(state(), asOf: "2026-10-20")
        XCTAssertEqual(brief.disclosure, "Shared with the model: 4 transactions, 3 accounts, 2 categories")
    }

    func testBriefReportsStaleValuationsAsAGap() {
        let brief = Advisor.brief(state(), asOf: "2026-10-20")
        XCTAssertTrue(brief.text.contains("Balances dated before today: Primary residence"), brief.text)
        XCTAssertTrue(brief.text.contains("(valued 2026-09-30)"))
    }

    func testBriefDropsOptionalSectionsBeforeExceedingTheCeiling() {
        let brief = Advisor.brief(state(), asOf: "2026-10-20", characterLimit: 700)
        XCTAssertLessThanOrEqual(brief.characterCount, 700)
        XCTAssertTrue(brief.text.contains("NET WORTH"))
        XCTAssertFalse(brief.text.contains("RECENT TRANSACTIONS"))
        XCTAssertEqual(brief.transactionCount, 0, "the disclosure must not claim rows that were dropped")
    }

    func testBriefCountsSplitCategoriesSeparately() {
        var s = state()
        s.transactions = [
            Transaction(accountID: "card", date: "2026-10-03", merchant: "Costco", amount: 300, kind: .expense, categoryID: nil, splits: [
                TransactionSplit(categoryID: "housing", amount: 100),
                TransactionSplit(categoryID: "dining", amount: 200)
            ])
        ]
        let brief = Advisor.brief(s, asOf: "2026-10-20")
        XCTAssertTrue(brief.text.contains("Housing: spent 100.00"), brief.text)
        XCTAssertTrue(brief.text.contains("Dining: spent 200.00"), brief.text)
        XCTAssertTrue(brief.text.contains("Housing + Dining") || brief.text.contains("Dining + Housing"), brief.text)
    }

    func testReportsTheLatestMonthWithActivityEarlyInANewMonth() {
        // 6 November, but nothing has been imported for November yet.
        let brief = Advisor.brief(state(), asOf: "2026-11-06")
        XCTAssertEqual(Advisor.focusMonth(state(), asOf: "2026-11-06"), "2026-10")
        XCTAssertTrue(brief.text.contains("MONTH IN FOCUS: 2026-10"), brief.text)
        XCTAssertTrue(brief.text.contains("2026-10 BUDGET VS ACTUAL"))
        XCTAssertFalse(brief.text.contains("2026-11 BUDGET VS ACTUAL"))
    }

    func testUsesTheCurrentMonthWhenItHasActivity() {
        var s = state()
        s.transactions.append(Transaction(accountID: "checking", date: "2026-11-02", merchant: "Cafe", amount: 12, kind: .expense, categoryID: "dining"))
        XCTAssertEqual(Advisor.focusMonth(s, asOf: "2026-11-06"), "2026-11")
        XCTAssertTrue(Advisor.brief(s, asOf: "2026-11-06").text.contains("2026-11 BUDGET VS ACTUAL"))
    }

    func testSystemPromptIsFixedText() {
        XCTAssertTrue(Advisor.systemPrompt.contains("Never invent"))
        XCTAssertFalse(Advisor.systemPrompt.contains("Colin"))
    }

    func testBriefIsDeterministicForTheSameState() {
        let first = Advisor.brief(state(), asOf: "2026-10-20").text
        let second = Advisor.brief(state(), asOf: "2026-10-20").text
        XCTAssertEqual(first, second)
    }
}
