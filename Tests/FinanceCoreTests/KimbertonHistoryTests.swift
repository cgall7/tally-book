import XCTest
@testable import FinanceCore

final class KimbertonHistoryTests: XCTestCase {
    func testOlderMatchOutsideRecentEightyRows() throws {
        var state = FinanceState(accounts: [Account(id: "card", name: "Hood Credit Card", kind: .creditCard)])
        state.transactions = (0..<100).map { Transaction(id: "new\($0)", accountID: "card", date: "2026-10-18", merchant: "Other", amount: 10, kind: .expense) }
        state.transactions.append(Transaction(id: "older", accountID: "card", date: "2026-09-18", merchant: "Kimberton Whole Foods", amount: Decimal(string: "6.07")!, kind: .expense))
        let args: [String: JSONValue] = ["merchant": .string("Kimberton Whole Foods"), "start_month": .string("2026-09"), "end_month": .string("2026-09")]
        let result = try HistoricalQueries.execute(tool: "get_supporting_transactions", arguments: args, state: state)
        XCTAssertEqual(result["total"]?.intValue, 1)
        XCTAssertEqual(result["transactions"]?.arrayValue?.first?["id"]?.stringValue, "older")
        XCTAssertEqual(result["transactions"]?.arrayValue?.first?["expense_amount"]?.stringValue, "6.07")
        XCTAssertEqual(result["transactions"]?.arrayValue?.first?["account_id"]?.stringValue, "card")
    }
}
