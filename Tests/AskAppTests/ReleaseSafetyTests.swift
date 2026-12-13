import XCTest
import FinanceCore
@testable import TallyBookApp

final class ReleaseSafetyTests: XCTestCase {
    func testAmountGroupingAndPrecision() {
        for invalid in ["47,83","1.234,56","12$34","1,,1","1,23,456","$-+1"] {
            XCTAssertNil(tallyDecimal(invalid), invalid)
        }
        XCTAssertEqual(tallyDecimal("$1,234.56"), Money.decimal("1234.56"))
        XCTAssertEqual(tallyDecimal("1,350,000"), 1350000)
        XCTAssertEqual(tallyDecimal("-$42.05"), Money.decimal("-42.05"))
        XCTAssertEqual(tallyDecimal("0.000000000000000001"), Decimal(string:"0.000000000000000001"))
    }

    func testPositionCannotChangeIdentityOrReplaceAnotherAsset() throws {
        let h = Holding(accountID: "a", symbol: "VTI", name: "Fund", quantity: 2, price: 100, priceDate: "2026-10-01")
        var state = FinanceState(holdings: [h])
        func check(_ original: Holding?, _ account: String, _ symbol: String, _ property: Bool) throws {
            try PositionIdentity.validate(original: original, account: account, symbol: symbol, property: property, state: state)
        }
        XCTAssertThrowsError(try check(h, "a", "VTEST", false))
        XCTAssertThrowsError(try check(h, "b", "VTI", false))
        XCTAssertThrowsError(try check(h, "a", "VTI", true))
        XCTAssertThrowsError(try check(nil, "a", "vti", true))
        try check(h, "a", "VTI", false)
        state.holdings.append(.init(accountID: "a", symbol: "VTI", name: "Fund", quantity: 2, price: 120, priceDate: "2026-10-02"))
        XCTAssertEqual(FinanceEngine.currentHoldings(state, asOf: "2026-10-03").map(\.marketValue), [240])
    }

    func testMonthlyEvidence() throws {
        var state = FinanceState(accounts: [.init(id: "a", name: "Bank")], transactions: [
            .init(accountID: "a", date: "2026-12-01", merchant: "Purchase", amount: 48),
            .init(accountID: "a", date: "2026-12-02", merchant: "Refund", amount: -48),
            .init(accountID: "a", date: "2026-12-28", merchant: "Future", amount: 99)
        ])
        func activity() -> FinanceEngine.MonthlyActivity? {
            FinanceEngine.monthlyActivity(state, months: ["2026-12"], through: "2026-12-12")["2026-12"]
        }
        XCTAssertEqual(activity()?.expenseCount, 2)
        XCTAssertEqual(activity()?.recordedSpending, 0)
        XCTAssertNil(activity()?.recordedIncome)
        state.accounts[0].currency = "EUR"
        XCTAssertNil(activity()?.recordedSpending)
        XCTAssertTrue(try XCTUnwrap(activity()?.missingExpenseConversion))
    }

    @MainActor func testLockClearsPrivateDetails() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = AppModel(temporaryRoot: root)
        model.state = FinanceState()
        model.inboxSummary = "private"
        model.inboxPath = "/fictional"
        model.showingImport = true
        model.showingTransaction = true
        model.egress = [.init(destination: "localhost", provider: "demo", model: "demo", question: "private", request: "private")]
        model.lockAll()
        XCTAssertNil(model.state)
        XCTAssertTrue(model.egress.isEmpty)
        XCTAssertNil(model.inboxPath)
        XCTAssertNil(model.inboxSummary)
        XCTAssertFalse(model.showingImport)
        XCTAssertFalse(model.showingTransaction)
    }
}
