import XCTest
import FinanceCore
@testable import TallyBookApp

@MainActor final class BalanceUpdateTests: XCTestCase {
    func testExistingBalanceIsOnlyRecordedWhenAnAmountIsEntered() {
        var entry = BalanceUpdate.Entry(id: "savings", name: "Savings", institution: "", kind: .savings,
                                        stored: 120, storedDate: "2026-10-01", text: "", currency: "USD", revision: 1)
        XCTAssertFalse(entry.hasInput)
        XCTAssertNil(entry.value)
        entry.text = "invalid"
        XCTAssertTrue(entry.hasInput)
        XCTAssertNil(entry.value)
        entry.text = "120"
        XCTAssertEqual(entry.value, 120)
        entry.text = "0"
        XCTAssertEqual(entry.value, 0)
    }

    func testAmountOwedAndOverpaidCreditHaveOppositeSigns() {
        var debt = BalanceUpdate.Entry(id: "card", name: "Card", institution: "", kind: .creditCard,
                                       stored: -30, storedDate: nil, text: "30", currency: "USD", revision: 1)
        XCTAssertEqual(debt.value, -30)
        debt.text = "-10"
        XCTAssertEqual(debt.value, 10)
    }
}
