import XCTest
@testable import FinanceCore

final class QuickCheckInTests: XCTestCase {
    private let today = "2026-12-16"
    private let bank = Account(id: "bank", name: "Checking", openingBalance: 5_000, openingDate: "2026-11-01")
    private let plan = EverydayBudget(month: "2026-12", amount: 1_000, categoryIDs: ["groceries", "dining", "shopping"])

    private func book() -> FinanceState {
        FinanceState(accounts: [bank], categories: Category.defaults, transactions: [
            .init(id: "house", accountID: bank.id, date: today, merchant: "Rent", amount: 525, categoryID: "housing"),
            .init(id: "food", accountID: bank.id, date: today, merchant: "Farm", amount: 387.20, categoryID: "groceries"),
            .init(id: "meal", accountID: bank.id, date: today, merchant: "Dinner", amount: 196.40, categoryID: "dining"),
            .init(id: "shop", accountID: bank.id, date: today, merchant: "Shop", amount: 127.30, categoryID: "shopping"),
            .init(id: "market", accountID: bank.id, date: today, merchant: "Millstone Market", amount: 48.70),
            .init(id: "oldMeal", accountID: bank.id, date: "2026-11-01", merchant: "Cafe", amount: 296.40, categoryID: "dining"),
            .init(id: "oldRent", accountID: bank.id, date: "2026-11-02", merchant: "Rent", amount: 525, categoryID: "housing"),
            .init(id: "oldShop", accountID: bank.id, date: "2026-11-03", merchant: "Store", amount: 170.30, categoryID: "shopping"),
            .init(id: "oldFood", accountID: bank.id, date: "2026-11-16", merchant: "Market", amount: 435.90, categoryID: "groceries"),
            .init(id: "later", accountID: bank.id, date: "2026-11-17", merchant: "Ignore", amount: 15, categoryID: "health"),
            .init(id: "pending", accountID: bank.id, date: today, merchant: "Pending", amount: 50, status: .pending)
        ])
    }

    private func match(_ state: inout FinanceState, start: String = "2026-11-01") throws {
        let balance = FinanceEngine.balance(bank, in: state, asOf: today)
        try StatementCheck(account: bank, start: start, end: today, closing: balance, confirmed: true)
            .record(in: &state, today: today)
    }

    func testBothSidesOfMatchingMonthsAndEverydayRemainder() throws {
        var state = book()
        try FinanceEngine.validate(state)
        let partial = SpendingHome(state: state, today: today)
        XCTAssertEqual(partial.coveragePrompt, "Checking · Partial records")
        XCTAssertNil(plan.progress(in: partial).remaining)
        XCTAssertNil(partial.comparison)
        try match(&state, start: "2026-12-01")
        let currentOnly = SpendingHome(state: state, today: today)
        XCTAssertTrue(currentOnly.isCovered)
        XCTAssertEqual(currentOnly.coveragePrompt, "Checking · Check previous month")
        XCTAssertNil(currentOnly.comparison)
        try match(&state)
        let home = SpendingHome(state: state, today: today)
        let comparison = try XCTUnwrap(home.comparison)
        XCTAssertEqual(comparison.priorTotal, 1427.60)
        XCTAssertEqual(comparison.change, -143)
        XCTAssertEqual(comparison.leadingChange?.current.category?.id, "dining")
        XCTAssertEqual(comparison.leadingChange?.change, -100)
        XCTAssertEqual(comparison.rows.reduce(Decimal.zero) { $0 + $1.change }, comparison.change)
        let dining = try XCTUnwrap(comparison.leadingChange)
        let older = home.filter(for: dining, previous: true)
        XCTAssertEqual(older.startDate, "2026-11-01")
        XCTAssertEqual(older.endDate, "2026-11-16")
        XCTAssertEqual(older.categoryID, "dining")
        XCTAssertEqual(home.filter(for: dining, previous: false).endDate, today)
        XCTAssertEqual(home.purchaseLabel, "5 posted purchases")
        XCTAssertEqual(home.total, 1284.60)
        XCTAssertNil(plan.progress(in: home).remaining)

        let review = SpendingReview(entry: state.transactions[4], state: state, environmentID: "A")
        let category = try XCTUnwrap(state.categories.first { $0.id == "groceries" })
        try review.apply(category: category, remember: true, in: &state, environmentID: "A")
        let reviewed = SpendingHome(state: state, today: today)
        XCTAssertEqual(reviewed.total, home.total)
        XCTAssertEqual(reviewed.slices.first { $0.category?.id == "groceries" }?.amount, 435.90)
        XCTAssertEqual(plan.progress(in: reviewed).spent, 759.60)
        XCTAssertEqual(plan.progress(in: reviewed).remaining, 240.40)
        XCTAssertNil(plan.progress(in: reviewed).issue)
        XCTAssertNil(plan.progress(in: SpendingHome(state: state, month: "2026-11", today: today)).remaining)
        let smaller = EverydayBudget(month: plan.month, amount: 100, categoryIDs: ["shopping"])
        XCTAssertEqual(smaller.progress(in: reviewed).remaining, -27.30)
    }

    func testRefundSplitConversionAndPriorOnlyCategory() throws {
        var state = book()
        state.transactions = [
            .init(accountID: bank.id, date: today, merchant: "Two departments", amount: 21.30,
                  splits: [.init(categoryID: "groceries", amount: 5.10), .init(categoryID: "dining", amount: 12),
                           .init(categoryID: "groceries", amount: 4.20)]),
            .init(accountID: bank.id, date: today, merchant: "Returned", amount: -3, categoryID: "groceries"),
            .init(accountID: bank.id, date: "2026-11-09", merchant: "Then", amount: 20, categoryID: "housing")
        ]
        try match(&state)
        let home = SpendingHome(state: state, today: today)
        XCTAssertEqual(home.purchaseLabel, "1 purchase · 1 refund")
        let rows = Array(state.transactions.prefix(2))
        let groceries = try XCTUnwrap(home.slices.first { $0.category?.id == "groceries" })
        let filter = home.filter(for: groceries)
        XCTAssertEqual(filter.postedSpending(rows, in: state, today: today), 6.30)
        XCTAssertEqual(home.filter().postedSpending(rows, in: state, today: today), 18.30)
        XCTAssertNil(home.filter(pending: true).postedSpending(rows, in: state, today: today))
        let vanished = try XCTUnwrap(home.comparison?.rows.first { $0.current.category?.id == "housing" })
        XCTAssertEqual(vanished.current.amount, 0)
        XCTAssertEqual(vanished.change, -20)
        state.accounts[0].currency = "EUR"
        XCTAssertNil(filter.postedSpending(rows, in: state, today: today))
        XCTAssertNil(plan.progress(in: SpendingHome(state: state, today: today)).spent)
        state.exchangeRates = [.init(currency: "EUR", rateToBase: 2, date: today)]
        XCTAssertEqual(filter.postedSpending(rows, in: state, today: today), 12.60)
        let newer = SpendingHome(state: state, today: today)
        XCTAssertTrue(newer.priorRateMissing)
        XCTAssertNil(newer.comparison)
    }

    func testNewDemoHasComparablePeriodsWithoutChangingBalances() throws {
        let sample = DemoData.spendingDemo(asOf: today)
        try FinanceEngine.validate(sample)
        let original = DemoData.makeState(asOf: today)
        let home = SpendingHome(state: sample, today: today)
        XCTAssertEqual(home.review.map(\.merchant), ["Millstone Market"])
        XCTAssertNotNil(home.comparison)
        XCTAssertEqual(home.total, SpendingHome(state: original, today: today).total)
        XCTAssertEqual(FinanceEngine.overview(sample, asOf: today).netWorth, 847320)
        XCTAssertTrue(sample.everydayBudgets.isEmpty)
        XCTAssertTrue(original.reconciliations.isEmpty)
    }

    func testOnlyExplicitMatchedChecksCanCoverDates() throws {
        var state = book()
        let balance = FinanceEngine.balance(bank, in: state, asOf: today)
        for (start, end, amount, confirmed) in [("2026-11-01", today, balance, false), ("2026-11-01", today, balance - 1, true),
                                               ("2026-10-31", today, balance, true), (today, "2026-12-17", balance, true),
                                               (today, "2026-12-01", balance, true)] {
            let check = StatementCheck(account: bank, start: start, end: end, closing: amount, confirmed: confirmed)
            XCTAssertThrowsError(try check.record(in: &state, today: today))
        }
        XCTAssertTrue(state.reconciliations.isEmpty)
        try match(&state)
        XCTAssertThrowsError(try match(&state, start: "2026-12-01"))
        XCTAssertEqual(state.reconciliations.count, 1)
        state.accounts[0].name = "Changed"
        XCTAssertThrowsError(try match(&state))
    }

    func testTargetValidationStaleChangesAndLegacyBook() throws {
        let encoded = try JSONEncoder().encode(book())
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        fields.removeValue(forKey: "everydayBudgets")
        var state = try JSONDecoder().decode(FinanceState.self, from: JSONSerialization.data(withJSONObject: fields))
        XCTAssertTrue(state.everydayBudgets.isEmpty)
        for target in [
            EverydayBudget(month: plan.month, amount: 0, categoryIDs: ["groceries"]),
            EverydayBudget(month: plan.month, amount: -5, categoryIDs: ["groceries"]),
            EverydayBudget(month: plan.month, amount: 1.001, categoryIDs: ["groceries"]),
            EverydayBudget(month: "2026-13", amount: 20, categoryIDs: ["groceries"]),
            EverydayBudget(month: plan.month, amount: 20, categoryIDs: ["missing"]),
            EverydayBudget(month: plan.month, amount: 20, categoryIDs: [])
        ] { XCTAssertThrowsError(try target.validate(in: state)) }
        try EverydayBudget.replace(nil, with: plan, month: plan.month, in: &state)
        XCTAssertThrowsError(try EverydayBudget.replace(nil, with: plan, month: plan.month, in: &state))
        let changed = EverydayBudget(month: plan.month, amount: 22, categoryIDs: ["dining"])
        try EverydayBudget.replace(plan, with: changed, month: plan.month, in: &state)
        XCTAssertThrowsError(try EverydayBudget.replace(plan, with: nil, month: plan.month, in: &state))
        XCTAssertEqual(state.everydayBudgets, [changed])
        state.everydayBudgets.append(plan)
        XCTAssertThrowsError(try FinanceEngine.validate(state))
    }

    func testEncryptedTargetPersistsAndUndoesIndependently() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("test.sqlite")
        let key = Data(repeating: 91, count: 32)
        let legacy = FinanceState(accounts: [bank])
        let change: String
        do {
            let vault = try VaultStore(url: url, environmentID: "A", key: key, initial: legacy)
            change = try vault.mutate(label: "Save monthly target") { state in
                try EverydayBudget.replace(nil, with: plan, month: plan.month, in: &state)
            }.changeID
        }
        let vault = try VaultStore(url: url, environmentID: "A", key: key)
        let saved = vault.document.state
        XCTAssertEqual(saved.everydayBudgets, [plan])
        XCTAssertTrue(saved.budgets.isEmpty)
        XCTAssertEqual(saved.accounts, legacy.accounts)
        XCTAssertEqual(saved.categories, Category.defaults)
        let deleted = try vault.mutate(label: "Remove target") { state in
            try EverydayBudget.replace(plan, with: nil, month: plan.month, in: &state)
        }
        try vault.undo(changeID: deleted.changeID)
        XCTAssertEqual(vault.document.state, saved)
        try vault.undo(changeID: change)
        XCTAssertEqual(vault.document.state, legacy)
    }
}
