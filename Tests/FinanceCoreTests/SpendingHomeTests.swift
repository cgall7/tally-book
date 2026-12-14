import XCTest
@testable import FinanceCore

final class SpendingHomeTests: XCTestCase {
    let today = "2026-12-14"
    let household = "test-book"
    let market = "Millstone Market"
    let food = Category.defaults.first { $0.id == "groceries" }!
    let dining = Category.defaults.first { $0.id == "dining" }!
    let card = Account(id: "card", name: "Card", kind: .creditCard)
    let bank = Account(id: "bank", name: "Bank")

    func book() -> FinanceState {
        FinanceState(accounts: [card, bank], categories: Category.defaults, transactions: [
            .init(id: "new", accountID: "card", date: "2026-12-13", merchant: market, amount: 48.70),
            .init(id: "old", accountID: "card", date: "2026-11-13", merchant: market, amount: 37, categoryID: "dining"),
            .init(id: "after", accountID: "bank", date: "2026-11-15", merchant: "Late", amount: 100),
            .init(id: "pending", accountID: "card", date: today, merchant: "Cafe", amount: 8, status: .pending),
            .init(id: "split", accountID: "bank", date: today, merchant: "Two shops", amount: 21.30,
                  splits: [.init(categoryID: "groceries", amount: 5.10), .init(categoryID: "groceries", amount: 4.20),
                           .init(categoryID: "dining", amount: 12)]),
            .init(id: "refund", accountID: "card", date: today, merchant: "Refund", amount: -3, categoryID: "groceries"),
            .init(id: "payment", accountID: "bank", date: today, merchant: "Card payment", amount: 900,
                  kind: .transfer, destinationAccountID: "card"),
            .init(id: "pay", accountID: "bank", date: today, merchant: "Income", amount: 1000, kind: .income),
            .init(id: "future", accountID: "bank", date: "2026-12-15", merchant: "Tomorrow", amount: 300)
        ])
    }

    func testPostedSummaryAndMatchingDrilldowns() throws {
        let state = book()
        try FinanceEngine.validate(state)
        let home = SpendingHome(state: state, today: today)
        XCTAssertEqual(home.total, 67)
        XCTAssertEqual(home.slices.map(\.amount), [12, 6.30, 48.70])
        XCTAssertTrue(home.canChart)
        XCTAssertEqual(home.review.map(\.id), ["new"])
        XCTAssertEqual(home.postedCount, 3)
        XCTAssertEqual(home.pendingCount, 1)
        XCTAssertFalse(home.isCovered)
        XCTAssertNil(home.comparison)
        XCTAssertEqual(home.latestPosting, today)
        XCTAssertEqual(home.latestExpense, today)
        let all = home.filter()
        XCTAssertEqual(all.kind, "expense")
        XCTAssertEqual(all.status, "posted")
        XCTAssertEqual(all.startDate, "2026-12-01")
        XCTAssertEqual(all.endDate, today)
        XCTAssertEqual(home.filter(pending: true).status, "pending")
        XCTAssertEqual(home.filter(for: home.slices[1]).categoryID, "groceries")
        XCTAssertEqual(home.filter(for: home.slices.last).reviewOnly, true)
        XCTAssertEqual(SpendingHome(state: state, month: "2026-11", today: today).total, 137)
    }

    func testOnlyComparableStatementPeriodsShowChange() throws {
        var state = book()
        state.reconciliations = [card, bank].map {
            Reconciliation(accountID: $0.id, date: today, statementBalance: 0, ledgerBalance: 0, statementStartDate: "2026-11-01")
        }
        let home = SpendingHome(state: state, today: today)
        XCTAssertTrue(home.isCovered)
        XCTAssertEqual(home.comparison?.change, 30)
        XCTAssertEqual(home.comparison?.end, "2026-11-14")
        state.reconciliations[0].isStale = true
        XCTAssertNil(SpendingHome(state: state, today: today).comparison)
        state.reconciliations[0].isStale = false
        state.accounts[0].openingDate = "2026-12-12"
        XCTAssertFalse(SpendingHome(state: state, today: today).isCovered)
    }

    func testUnknownMonthIsNotZeroAndShortMonthCannotDistortChange() {
        var state = FinanceState(accounts: [bank])
        XCTAssertNil(SpendingHome(state: state, today: today).total)
        state.reconciliations = [.init(accountID: bank.id, date: "2024-03-30", statementBalance: 0, ledgerBalance: 0,
                                       statementStartDate: "2024-02-01")]
        let home = SpendingHome(state: state, today: "2024-03-30")
        XCTAssertEqual(home.total, 0)
        XCTAssertNil(home.comparison)
        XCTAssertEqual(SpendingHome(state: state, month: "2024-02", today: today).end, "2024-02-29")
        state.reconciliations[0].date = "2024-03-31"
        XCTAssertEqual(SpendingHome(state: state, today: "2024-03-31").comparison?.end, "2024-02-29")
    }

    func testMissingExchangeRateWithholdsPartialTotalsAndNetRefundsHideChart() {
        var state = book()
        state.accounts[0].currency = "EUR"
        state.transactions.removeAll { $0.kind == .transfer }
        let home = SpendingHome(state: state, today: today)
        XCTAssertNil(home.total)
        XCTAssertTrue(home.slices.isEmpty)
        XCTAssertEqual(home.missingCurrencies, ["EUR"])
        XCTAssertEqual(home.review.count, 1)
        state.exchangeRates = [.init(currency: "EUR", rateToBase: 2, date: today)]
        XCTAssertNil(SpendingHome(state: state, today: today).total)
        state.exchangeRates[0].date = "2026-12-01"
        XCTAssertEqual(SpendingHome(state: state, today: today).total, 112.70)
        state.transactions.removeAll { $0.id == "split" }
        let net = SpendingHome(state: state, today: today)
        XCTAssertEqual(net.total, 91.40)
        XCTAssertFalse(net.canChart)
    }

    func testRememberIsOptionalExactAndFutureOnly() throws {
        var state = book()
        let change = SpendingReview(entry: state.transactions[0], state: state, environmentID: household)
        var once = state
        try change.apply(category: food, remember: false, in: &once, environmentID: household)
        XCTAssertEqual(once.transactions[0].categoryID, "groceries")
        XCTAssertTrue(once.rules.isEmpty)
        try change.apply(category: food, remember: true, in: &state, environmentID: household)
        XCTAssertEqual(state.transactions[1].categoryID, "dining")
        XCTAssertEqual(state.rules.count, 1)
        XCTAssertEqual(SpendingHome(state: state, today: today).total, 67)
        XCTAssertTrue(SpendingHome(state: state, today: today).review.isEmpty)
        let rows = [
            ImportRow(date: today, merchant: "MILLSTONE  market", signedAmount: -9, sourceID: "1", sourceRow: 1),
            ImportRow(date: today, merchant: market + " Cafe", signedAmount: -8, sourceID: "2", sourceRow: 2),
            ImportRow(date: today, merchant: market, signedAmount: -4, categoryHint: "Dining out", sourceID: "3", sourceRow: 3),
            ImportRow(date: today, merchant: market, signedAmount: 5, sourceID: "4", sourceRow: 4),
            ImportRow(date: today, merchant: market, signedAmount: -7, sourceID: "5", sourceRow: 5,
                      kindOverride: .transfer, destinationAccountID: "card")
        ]
        let preview = ImportPreview(environmentID: household, accountID: "bank", fileName: "new.csv", fileHash: "abc", format: "CSV", rows: rows)
        let imported = try ImportEngine.transactions(from: preview, in: state, environmentID: household)
        XCTAssertEqual(imported.map(\.categoryID), ["groceries", nil, "dining", nil, nil])
        XCTAssertEqual(imported.map(\.kind), [.expense, .expense, .expense, .income, .transfer])
        RuleTeaching.apply(phrase: market, categoryID: dining.id, reclassifyExisting: false, in: &state)
        XCTAssertEqual(state.rules.count, 2)
        XCTAssertEqual(PurchaseRules.suggestion(for: market, in: state), food)
        XCTAssertEqual(try ImportEngine.transactions(from: preview, in: state, environmentID: household)[0].categoryID, food.id)
    }

    func testReviewRejectsStaleRowsRulesSplitsAndCrossBookEdits() throws {
        var state = book()
        let change = SpendingReview(entry: state.transactions[0], state: state, environmentID: household)
        XCTAssertThrowsError(try change.apply(category: food, remember: true, in: &state, environmentID: "other"))
        let split = SpendingReview(entry: state.transactions[4], state: state, environmentID: household)
        XCTAssertThrowsError(try split.apply(category: food, remember: false, in: &state, environmentID: household))
        let pending = SpendingReview(entry: state.transactions[3], state: state, environmentID: household)
        XCTAssertThrowsError(try pending.apply(category: food, remember: false, in: &state, environmentID: household))
        state.transactions[0].amount += 1
        XCTAssertThrowsError(try change.apply(category: food, remember: true, in: &state, environmentID: household))
        state.transactions[0].amount -= 1
        var rule = CategorizationRule(contains: market, categoryID: dining.id)
        rule.exactPurchase = true
        state.rules = [rule]
        XCTAssertThrowsError(try change.apply(category: food, remember: true, in: &state, environmentID: household))
        XCTAssertNil(state.transactions[0].categoryID)
        XCTAssertEqual(state.rules, [rule])
    }

    func testCategoryRuleAndLegacyStarterCategoriesUndoTogetherWithoutBreakingCoverage() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let row = book().transactions[0]
        let old = FinanceState(accounts: [card], transactions: [row],
                               reconciliations: [.init(accountID: card.id, date: today, statementBalance: -48.70,
                                                       ledgerBalance: -48.70, statementStartDate: "2026-12-01")])
        let file = directory.appendingPathComponent("test.sqlite")
        let key = Data(repeating: 26, count: 32)
        let id: String
        do {
            let store = try VaultStore(url: file, environmentID: household, key: key, initial: old)
            let change = SpendingReview(entry: row, state: old, environmentID: household)
            id = try store.mutate(label: "Review market") { state in
                try change.apply(category: food, remember: true, in: &state, environmentID: household)
            }.changeID
        }
        let store = try VaultStore(url: file, environmentID: household, key: key)
        XCTAssertEqual(store.document.state.categories, Category.defaults)
        XCTAssertEqual(store.document.state.rules.first?.exactPurchase, true)
        XCTAssertFalse(store.document.state.reconciliations[0].isStale)
        try store.undo(changeID: id)
        XCTAssertTrue(store.document.state.categories.isEmpty)
        XCTAssertTrue(store.document.state.rules.isEmpty)
        XCTAssertNil(store.document.state.transactions[0].categoryID)
        XCTAssertFalse(store.document.state.reconciliations[0].isStale)
        try store.mutate(label: "Amount and category") { state in
            state.installStarterCategoriesIfNeeded()
            state.transactions[0].categoryID = food.id
            state.transactions[0].amount += 1
        }
        XCTAssertTrue(store.document.state.reconciliations[0].isStale)
    }

    func testCreditCardPaymentRequiresDecisionAndCannotTeachAnExpenseRule() throws {
        let state = book()
        let row = ImportRow(date: today, merchant: "Credit card payment", signedAmount: -125, sourceID: "p", sourceRow: 1)
        let preview = ImportPreview(environmentID: household, accountID: bank.id, fileName: "sample.csv", fileHash: "p", format: "CSV", rows: [row])
        let checked = ImportEngine.review(preview, in: state)
        XCTAssertFalse(checked.canCommit)
        XCTAssertThrowsError(try ImportEngine.transactions(from: preview, in: state, environmentID: household))
        let payment = Transaction(accountID: bank.id, date: today, merchant: row.merchant, amount: 125)
        XCTAssertFalse(SpendingReview(entry: payment, state: state, environmentID: household).canRemember)
    }
}
