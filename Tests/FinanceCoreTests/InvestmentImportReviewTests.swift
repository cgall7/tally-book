import XCTest
@testable import FinanceCore

final class InvestmentImportReviewTests: XCTestCase {
    private func state() -> FinanceState {
        FinanceState(accounts: [Account(id: "broker", name: "Brokerage", kind: .brokerage, openingBalance: 2000, valuationMode: .holdings)], holdings: [Holding(id: "initial", accountID: "broker", symbol: "ABC", name: "ABC Fund", quantity: 10, price: 100, priceDate: "2026-10-15", costBasis: 800, recordedAt: "2026-10-15T09:00:00Z")])
    }

    func testReplacementSnapshotRequiresReviewAndPreservesEarlierRecord() throws {
        var state = state()
        let raw = try ImportEngine.previewHoldingsCSV(text: "Symbol,Name,Quantity,Price,Date,Cost Basis\nABC,ABC Fund,12,110,2026-10-15,1000", accountID: "broker", environmentID: "a")
        var reviewed = ImportEngine.review(raw, in: state)
        XCTAssertFalse(reviewed.canCommit)
        XCTAssertEqual(reviewed.unresolvedCount, 1)
        reviewed.holdingRows[0].reviewed = true
        let result = try ImportEngine.commit(reviewed, into: &state, environmentID: "a")
        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(state.holdings.count, 2)
        XCTAssertEqual(state.holdings.first?.id, "initial")
        XCTAssertEqual(state.holdings.first?.quantity, 10)
        XCTAssertNotEqual(state.holdings.last?.id, "initial")
        XCTAssertEqual(FinanceEngine.currentHoldings(state, asOf: "2026-10-15").first?.quantity, 12)
        XCTAssertEqual(FinanceEngine.currentHoldings(state, asOf: "2026-10-15").first?.costBasis, 1000)
    }

    func testRepeatedInvestmentFileIsDeselectedInReview() throws {
        var state = state()
        let preview = try ImportEngine.previewHoldingsCSV(text: "Symbol,Quantity,Price,Date\nABC,12,110,2026-10-16", accountID: "broker", environmentID: "a")
        try ImportEngine.commit(preview, into: &state, environmentID: "a")
        let duplicate = ImportEngine.review(preview, in: state)
        XCTAssertEqual(duplicate.selectedRecordCount, 0)
        XCTAssertFalse(duplicate.canCommit)
        XCTAssertTrue(duplicate.warnings.contains { $0.contains("already imported") })
    }

    func testHoldingIdentityIsScopedToImportAccount() throws {
        var state = FinanceState(accounts: [Account(id: "one", name: "One", kind: .brokerage, valuationMode: .holdings), Account(id: "two", name: "Two", kind: .brokerage, valuationMode: .holdings)])
        let csv = "Symbol,Quantity,Price,Date\nABC,10,100,2026-10-15"
        for accountID in ["one", "two"] {
            let preview = try ImportEngine.previewHoldingsCSV(text: csv, accountID: accountID, environmentID: "a")
            try ImportEngine.commit(preview, into: &state, environmentID: "a")
        }
        XCTAssertEqual(state.holdings.count, 2)
        XCTAssertEqual(Set(state.holdings.map(\.id)).count, 2)
        try FinanceEngine.validate(state)
    }

    func testSameDayTradeNeedsExplicitSnapshotAnchor() throws {
        var state = state()
        let preview = try ImportEngine.previewInvestmentCSV(text: "Date,Symbol,Action,Quantity,Price,Amount\n2026-10-15,ABC,Buy,2,100,200", accountID: "broker", environmentID: "a")
        var reviewed = ImportEngine.review(preview, in: state)
        XCTAssertFalse(reviewed.canCommit)
        XCTAssertEqual(reviewed.unresolvedCount, 1)
        reviewed.activityRows[0].reviewed = true
        let before = state
        XCTAssertThrowsError(try ImportEngine.commit(reviewed, into: &state, environmentID: "a"))
        XCTAssertEqual(state, before)
        reviewed.activityRows[0].afterSnapshotID = "initial"
        reviewed.activityRows[0].afterSnapshotRevision = 1
        try ImportEngine.commit(reviewed, into: &state, environmentID: "a")
        XCTAssertEqual(FinanceEngine.currentHoldings(state, asOf: "2026-10-15").first?.quantity, 12)
        XCTAssertEqual(state.investmentActivities.first?.afterSnapshotID, "initial")
    }
}
