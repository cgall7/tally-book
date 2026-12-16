import XCTest
import FinanceCore
@testable import TallyBookApp

final class TransactionFilterTests: XCTestCase {
    private let category = FinanceCore.Category(id: "food", name: "Food")
    private let first = FinanceCore.Transaction(id: "1", accountID: "card", date: "2026-12-01", merchant: "Market", amount: Money.decimal("1234.56"))
    private let second = FinanceCore.Transaction(id: "2", accountID: "card", date: "2026-12-10", merchant: "Refund", amount: -30)
    private var state: FinanceState {
        FinanceState(accounts: [.init(id: "card", name: "Credit", kind: .creditCard)], categories: [category], transactions: [first, second])
    }

    func testDrillDownAndRangeValidation() {
        var filter = SavedTransactionFilter(name: "", status: "posted", startDate: "2026-12-01", endDate: "2026-12-10")
        var ledger = state
        ledger.transactions.append(.init(accountID: "card", date: "2026-12-01", merchant: "Pending", amount: 90, status: .pending))
        ledger.transactions.append(.init(accountID: "card", date: "2026-12-11", merchant: "Later", amount: 100))
        XCTAssertTrue(filter.isFiltering)
        XCTAssertTrue(filter.additionalCriteria.contains("Posted"))
        XCTAssertTrue(filter.additionalCriteria.contains(BookDate.rangeLabel("2026-12-01", "2026-12-10")))
        XCTAssertNil(filter.filterIssue)
        XCTAssertEqual(filter.rows(in: ledger), [first, second])
        filter.endDate = "2026-11-30"
        XCTAssertNotNil(filter.filterIssue)
        filter.endDate = "2026-12-32"
        XCTAssertNotNil(filter.filterIssue)
        filter = .init(name: "")
        XCTAssertFalse(filter.isFiltering)
        XCTAssertEqual(filter.rows(in: ledger).count, 4)
    }

    func testAmountBoundsAndSearchRespectRefundsAndGrouping() {
        var filter = SavedTransactionFilter(name: "", minimumAmount: "30", maximumAmount: "30")
        XCTAssertEqual(filter.rows(in: state), [second])
        filter.maximumAmount = "29.99"
        XCTAssertNotNil(filter.filterIssue)
        filter.maximumAmount = "47,83"
        XCTAssertNotNil(filter.filterIssue)
        filter.minimumAmount = "-2"
        filter.maximumAmount = ""
        XCTAssertNotNil(filter.filterIssue)
        XCTAssertEqual(SavedTransactionFilter(name: "", query: "$1,234.56").rows(in: state), [first])
        XCTAssertEqual(SavedTransactionFilter(name: "", query: "2026-12-10").rows(in: state), [second])
        XCTAssertEqual(SavedTransactionFilter(name: "", query: BookDate.label(second.date)).rows(in: state), [second])
    }

    func testTransferSignAndSortFollowSelectedAccount() {
        var ledger = state
        ledger.accounts.append(.init(id: "checking", name: "Checking"))
        let payment = FinanceCore.Transaction(id: "3", accountID: "checking", date: "2026-12-10", merchant: "Payment",
                                              amount: 100, kind: .transfer, destinationAccountID: "card")
        ledger.transactions.append(payment)
        var filter = SavedTransactionFilter(name: "", accountID: "card")
        let order = [KeyPathComparator(\FinanceCore.Transaction.signedAmount)]
        XCTAssertEqual(filter.amountShown(for: payment), 100)
        XCTAssertEqual(filter.rows(in: ledger, sortedBy: order).map(\.id), ["1", "2", "3"])
        filter.accountID = "checking"
        XCTAssertEqual(filter.amountShown(for: payment), -100)
        XCTAssertEqual(filter.rows(in: ledger, sortedBy: order), [payment])
    }

    func testReviewSegmentSurvivesSaveAndOldViewsDefaultToAll() throws {
        var filter = SavedTransactionFilter(name: "Family")
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let legacy = try encoder.encode(filter)
        XCTAssertFalse(try decoder.decode(SavedTransactionFilter.self, from: legacy).needsCategory)
        filter.needsCategory = true
        let saved = try decoder.decode(SavedTransactionFilter.self, from: encoder.encode(filter))
        XCTAssertTrue(saved.needsCategory)
        var ledger = state
        ledger.transactions[0].splits = [.init(categoryID: category.id, amount: first.amount)]
        XCTAssertEqual(saved.rows(in: ledger), [second])
    }

    func testBulkChangeIsAtomicAndBoundToOriginalRowsAndBook() throws {
        let change = TransactionCategoryChange(selected: [first, second], category: category, environmentID: "a")
        var ledger = state
        XCTAssertThrowsError(try change.apply(to: &ledger, environment: "b"))
        ledger.transactions[1].revision += 1
        XCTAssertThrowsError(try change.apply(to: &ledger, environment: "a"))
        XCTAssertNil(ledger.transactions[0].categoryID)
        ledger.transactions.removeLast()
        XCTAssertThrowsError(try change.apply(to: &ledger, environment: "a"))
        XCTAssertNil(ledger.transactions[0].categoryID)
        ledger = state
        try change.apply(to: &ledger, environment: "a")
        XCTAssertEqual(ledger.transactions.map(\.categoryID), [category.id, category.id])
    }

    func testBulkCategoryRequiresUnsplitRowsOfOneKind() {
        for kind in [TransactionKind.transfer, .income, .adjustment] {
            var other = second
            other.kind = kind
            XCTAssertNil(TransactionCategoryChange.eligibleKind([first, other]))
        }
        var split = second
        split.splits = [.init(categoryID: category.id, amount: split.amount)]
        XCTAssertNil(TransactionCategoryChange.eligibleKind([first, split]))
    }
}

extension TransactionFilterTests {
    func testHomeDrilldownsPartitionPostedAndPendingRows() throws {
        var book = state
        book.transactions[0].categoryID = category.id
        book.transactions.append(.init(id: "pending", accountID: "card", date: "2026-12-09", merchant: "Pending", amount: 1, status: .pending))
        book.transactions.append(.init(id: "later", accountID: "card", date: "2026-12-11", merchant: "Tomorrow", amount: 9))
        book.transactions.append(.init(id: "split", accountID: "card", date: "2026-12-08", merchant: "Split", amount: 8, splits: [.init(categoryID: category.id, amount: 8)]))
        let home = SpendingHome(state: book, today: "2026-12-10")
        let food = try XCTUnwrap(home.slices.first { $0.category == category })
        let unassigned = try XCTUnwrap(home.slices.first { $0.category == nil })
        XCTAssertEqual(home.filter().rows(in: book).map(\.id), ["1", "2", "split"])
        XCTAssertEqual(home.filter(for: food).rows(in: book).map(\.id), ["1", "split"])
        XCTAssertEqual(home.filter(for: unassigned).rows(in: book), home.review)
        XCTAssertEqual(home.filter(pending: true).rows(in: book).map(\.id), ["pending"])
        XCTAssertEqual(AskFocus.page("Home"), .overview)
    }

    func testHomeBandsKeepEveryCentAndPinUnassigned() throws {
        let categories = Category.defaults.filter { !$0.isIncome }
        var book = state
        book.categories = categories
        for (i, category) in categories.enumerated() {
            book.transactions.append(.init(accountID: "card", date: first.date, merchant: category.name, amount: Decimal(i + 1), categoryID: category.id))
        }
        let home = SpendingHome(state: book, today: "2026-12-10")
        let bands = home.bands()
        XCTAssertEqual(bands.count, 5)
        XCTAssertEqual(bands.last?.name, "Uncategorized")
        XCTAssertEqual(bands.flatMap(\.slices).map(\.id), home.slices.map(\.id))
        XCTAssertEqual(bands.reduce(Decimal.zero) { $0 + $1.amount }, home.total)
    }
}

extension TransactionFilterTests {
    func testMatchingPortionUsesSameCategoryAsHomeSearchAndSort() throws {
        var ledger = state
        ledger.categories.append(.init(id: "fuel", name: "Fuel"))
        ledger.transactions = [
            .init(id: "split", accountID: "card", date: "2026-12-04", merchant: "Grocery and gas", amount: 120,
                  splits: [.init(categoryID: category.id, amount: 8), .init(categoryID: "fuel", amount: 100),
                           .init(categoryID: category.id, amount: 12)]),
            .init(id: "other", accountID: "card", date: "2026-12-02", merchant: "Coffee", amount: 25, categoryID: category.id),
            .init(id: "refund", accountID: "card", date: "2026-12-03", merchant: "Returned groceries", amount: -4, categoryID: category.id)
        ]
        let today = "2026-12-04"
        let home = SpendingHome(state: ledger, today: today)
        let food = try XCTUnwrap(home.slices.first { $0.category == category })
        var query = home.filter(for: food)
        let ordered = query.rows(in: ledger, sortedBy: [KeyPathComparator(\FinanceCore.Transaction.signedAmount)])
        XCTAssertEqual(ordered.map(\.id), ["other", "split", "refund"])
        XCTAssertEqual(query.amountShown(for: ledger.transactions[0]), -20)
        XCTAssertEqual(query.postedSpending(ordered, in: ledger, today: today), food.amount)
        XCTAssertEqual(food.amount, 41)
        query.query = "gas"
        XCTAssertEqual(query.postedSpending(query.rows(in: ledger), in: ledger, today: today), 20)
        for value in ["-20", "20", "$20.00"] {
            query.query = value
            XCTAssertEqual(query.rows(in: ledger).map(\.id), ["split"])
        }
        query.query = "2026"
        XCTAssertEqual(query.rows(in: ledger).count, 3)
        query.query = ""
        query.minimumAmount = "19"
        query.maximumAmount = "21"
        XCTAssertEqual(query.rows(in: ledger).map(\.id), ["split"])
        XCTAssertEqual(home.filter().postedSpending(ledger.transactions, in: ledger, today: today), 141)
    }
}
