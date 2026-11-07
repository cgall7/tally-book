import XCTest
@testable import FinanceCore

/// Each page asks its own kind of question. These pin the extra section that
/// makes that possible, so a question typed on Transactions can be answered from
/// figures the general brief does not carry.
final class AskFocusTests: XCTestCase {

    private func state() -> FinanceState {
        var transactions: [Transaction] = []
        // A big charge from eleven months ago, well outside any recent-rows window.
        transactions.append(Transaction(accountID: "card", date: "2025-12-15", merchant: "Kitchen Remodel", amount: 18_400, kind: .expense, categoryID: "housing"))
        for day in 1...90 {
            let date = "2026-10-\(String(format: "%02d", (day % 28) + 1))"
            transactions.append(Transaction(accountID: "card", date: date, merchant: "Whole Foods", amount: 40, kind: .expense, categoryID: "grocery"))
        }
        transactions.append(Transaction(accountID: "checking", date: "2026-10-02", merchant: "Rocket Mortgage", amount: 2714.55, kind: .expense, categoryID: "housing"))
        transactions.append(Transaction(accountID: "checking", date: "2026-10-06", merchant: "Payroll", amount: 9000, kind: .income))

        return FinanceState(
            householdName: "Colin & Kat Family",
            accounts: [
                Account(id: "checking", name: "Strike Checking", kind: .checking, openingBalance: 4200),
                Account(id: "card", name: "Hood Credit Card", kind: .creditCard, openingBalance: -4000, openingDate: "2026-10-01"),
                Account(id: "house", name: "Primary residence", kind: .asset, openingBalance: 0, valuationMode: .manual, manualValue: 850_000, valuationDate: "2026-09-30"),
                Account(id: "brokerage", name: "Fidelity Brokerage", kind: .brokerage, openingBalance: 0, valuationMode: .holdings)
            ],
            categories: [
                Category(id: "housing", name: "Housing"),
                Category(id: "grocery", name: "Groceries")
            ],
            transactions: transactions,
            budgets: [
                BudgetLine(month: "2026-10", categoryID: "housing", planned: 3000, items: [
                    BudgetItem(name: "Rocket Mortgage", amount: 2714.55),
                    BudgetItem(name: "Peco", amount: 905.68)
                ]),
                BudgetLine(month: "2026-10", categoryID: "grocery", planned: 925)
            ],
            holdings: [
                Holding(accountID: "brokerage", symbol: "VTI", name: "Vanguard Total Market", quantity: 20, price: 300, priceDate: "2026-09-01", costBasis: 5000)
            ],
            goals: [
                Goal(name: "Emergency fund", targetAmount: 30_000, targetDate: "2027-12-31", monthlyContribution: 500)
            ]
        )
    }

    // MARK: Page mapping

    func testEveryAskingPageHasAFocusAndSettingsDoesNot() {
        XCTAssertEqual(AskFocus.page("Transactions"), .transactions)
        XCTAssertEqual(AskFocus.page("Portfolio"), .portfolio)
        XCTAssertNil(AskFocus.page("Settings"), "Settings has no ledger questions")
        for page in ["Overview", "Transactions", "Budget", "Accounts", "Portfolio", "Goals", "Reports"] {
            XCTAssertNotNil(AskFocus.page(page), page)
        }
    }

    // MARK: Transactions

    func testTransactionsFocusAnswersWhatIDidSpendTheMostOnThisYear() {
        let state = state()
        let brief = Advisor.brief(state, focus: .transactions, asOf: "2026-11-06")
        XCTAssertTrue(brief.text.contains("LARGEST EXPENSES"), brief.text)
        // The largest charge is old enough that the recent-rows listing cannot hold it.
        XCTAssertTrue(brief.text.contains("Kitchen Remodel 18400.00"), brief.text)
        XCTAssertLessThanOrEqual(brief.transactionCount, 90, "the recent listing is capped independently of the focus section")
    }

    func testTransactionsFocusMergesPayeeVariantsIntoOneMerchant() {
        var state = state()
        state.transactions.append(Transaction(accountID: "checking", date: "2026-10-03", merchant: "WF FL PMT 10/02", amount: 416, kind: .expense, categoryID: "housing"))
        state.transactions.append(Transaction(accountID: "checking", date: "2026-11-02", merchant: "WF FL PMT 11/02", amount: 416, kind: .expense, categoryID: "housing"))
        let brief = Advisor.brief(state, focus: .transactions, asOf: "2026-11-06")
        XCTAssertTrue(brief.text.contains("across 2 charges"), brief.text)
        let merchantLines = brief.text.split(separator: "\n").filter { $0.contains("WF FL PMT") && $0.contains("across") }
        XCTAssertEqual(merchantLines.count, 1, "both statement dates must merge into one merchant line: \(merchantLines)")
    }

    func testTransactionsFocusCarriesTwelveMonthsOfTotals() {
        let brief = Advisor.brief(state(), focus: .transactions, asOf: "2026-11-06")
        XCTAssertTrue(brief.text.contains("SPENDING BY MONTH (last 12):"), brief.text)
        XCTAssertTrue(brief.text.contains("- 2026-10: spent"), brief.text)
        XCTAssertTrue(brief.text.contains("- 2025-12: spent"), brief.text)
        XCTAssertTrue(brief.text.contains("TRANSACTIONS IN FOCUS (2025-12 through 2026-11-06"), brief.text)
    }

    // MARK: Budget

    func testBudgetFocusShowsPlanVersusSpentAcrossMonthsAndLineItems() {
        let brief = Advisor.brief(state(), focus: .budget, asOf: "2026-11-06")
        XCTAssertTrue(brief.text.contains("BUDGET IN FOCUS (2026-10"), brief.text)
        XCTAssertTrue(brief.text.contains("Housing: 2026-10 3000.00/"), brief.text)
        XCTAssertTrue(brief.text.contains("BIGGEST OVERRUNS"), brief.text)
        XCTAssertTrue(brief.text.contains("LINE ITEMS INSIDE 2026-10 CATEGORIES"), brief.text)
        XCTAssertTrue(brief.text.contains("Rocket Mortgage 2714.55"), brief.text)
    }

    // MARK: Accounts

    func testAccountsFocusNamesBalancesThatAreNotDatedToday() {
        let brief = Advisor.brief(state(), focus: .accounts, asOf: "2026-11-06")
        XCTAssertTrue(brief.text.contains("BALANCE DETAIL"), brief.text)
        XCTAssertTrue(brief.text.contains("Primary residence"), brief.text)
        XCTAssertTrue(brief.text.contains("valued 2026-09-30"), brief.text)
        XCTAssertTrue(brief.text.contains("BALANCES NOT DATED TODAY: Primary residence"), brief.text)
    }

    // MARK: Portfolio

    func testPortfolioFocusListsHoldingsWithPriceDates() {
        let brief = Advisor.brief(state(), focus: .portfolio, asOf: "2026-11-06")
        XCTAssertTrue(brief.text.contains("VTI Vanguard Total Market 20 @ 300.00 priced 2026-09-01 = 6000.00"), brief.text)
        XCTAssertTrue(brief.text.contains("unrealized 1000.00"), brief.text)
        XCTAssertTrue(brief.text.contains("PRICES OLDER THAN A MONTH: VTI"), brief.text)
    }

    func testPortfolioFocusSaysSoWhenNothingIsImported() {
        var state = state()
        state.holdings = []
        let brief = Advisor.brief(state, focus: .portfolio, asOf: "2026-11-06")
        XCTAssertTrue(brief.text.contains("No holdings have been imported"), brief.text)
        XCTAssertTrue(brief.text.contains("Investment accounts on file: Fidelity Brokerage"), brief.text)
    }

    // MARK: Goals and reports

    func testGoalsFocusExplainsWhatTheGoalStillNeeds() {
        let brief = Advisor.brief(state(), focus: .goals, asOf: "2026-11-06")
        XCTAssertTrue(brief.text.contains("GOAL DETAIL"), brief.text)
        XCTAssertTrue(brief.text.contains("target 30000.00 by 2027-12-31"), brief.text)
        XCTAssertTrue(brief.text.contains("needs "), brief.text)
    }

    func testReportsFocusCarriesMonthlyTotalsAndNetWorthHistory() {
        let brief = Advisor.brief(state(), focus: .reports, asOf: "2026-11-06")
        XCTAssertTrue(brief.text.contains("MONTHLY TOTALS (last 12 months)"), brief.text)
        XCTAssertTrue(brief.text.contains("NET WORTH HISTORY"), brief.text)
        XCTAssertTrue(brief.text.contains("CATEGORY TOTALS (last 12 months)"), brief.text)
    }

    // MARK: Shared behavior

    func testOverviewKeepsTheGeneralBriefUnchanged() {
        let fixture = state()
        let focused = Advisor.brief(fixture, focus: .overview, asOf: "2026-11-06")
        let plain = Advisor.brief(fixture, asOf: "2026-11-06")
        XCTAssertEqual(focused.text, plain.text, "Overview is the brief every page shares")
        XCTAssertFalse(focused.text.contains("LARGEST EXPENSES"))
    }

    func testFocusSectionSurvivesASmallCeiling() {
        let brief = Advisor.brief(state(), focus: .transactions, asOf: "2026-11-06", characterLimit: 2_000)
        XCTAssertTrue(brief.text.contains("TRANSACTIONS IN FOCUS"), "the page's own detail is required, not optional")
        XCTAssertFalse(brief.text.contains("RECENT TRANSACTIONS"), "optional sections go first")
    }

    func testFocusSectionIsCappedSoALongLedgerCannotSwampTheBrief() {
        var state = state()
        for index in 0..<400 {
            state.transactions.append(Transaction(accountID: "card", date: "2026-09-15", merchant: "Merchant \(index)", amount: Decimal(index + 1), kind: .expense, categoryID: "grocery"))
        }
        let brief = Advisor.brief(state, focus: .transactions, asOf: "2026-11-06", characterLimit: 40_000)
        XCTAssertLessThanOrEqual(brief.characterCount, 40_000)
        XCTAssertTrue(brief.text.contains("TRANSACTIONS IN FOCUS"), brief.text)
        // The trimming rule itself, exercised directly.
        let long = (0..<4_000).map { "line \($0)" }.joined(separator: "\n")
        let trimmed = Advisor.trimmed(long, limit: 1_000)
        XCTAssertLessThanOrEqual(trimmed.count, 1_040)
        XCTAssertTrue(trimmed.hasSuffix("(section truncated to fit)"), trimmed.suffix(60).description)
    }

    func testSuggestionsArePerPageAndBuiltFromTheLedger() {
        let state = state()
        let transactions = AskFocus.transactions.suggestions(state, asOf: "2026-11-06")
        XCTAssertTrue(transactions.contains { $0.contains("spend the most money") }, "\(transactions)")
        XCTAssertTrue(transactions.contains { $0.contains("Kitchen Remodel") }, "\(transactions)")
        let accounts = AskFocus.accounts.suggestions(state, asOf: "2026-11-06")
        XCTAssertTrue(accounts.contains { $0.contains("out of date") }, "\(accounts)")
        XCTAssertNotEqual(transactions, accounts)
    }
}
