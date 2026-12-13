import XCTest
import FinanceCore
@testable import TallyBookApp

@MainActor final class FeedbackWorkflowTests: XCTestCase {
    func testRestoreOnlyEnvironmentPersistsSelectionAndLockClearsRoutes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var registry = EnvironmentRegistry()
        let info = EnvironmentInfo(name: "Sample")
        registry.environments = [info]
        registry.selectedID = info.id
        try registry.save(at: root)
        let model = AppModel(temporaryRoot: root)
        model.archiveEnvironment(id: info.id)
        XCTAssertNil(model.activeEnvironment)
        XCTAssertNil(try EnvironmentRegistry.read(at: root).selectedID)
        model.unarchiveEnvironment(id: info.id)
        XCTAssertEqual(model.activeEnvironment?.id, info.id)
        XCTAssertEqual(try EnvironmentRegistry.read(at: root).selectedID, info.id)
        XCTAssertTrue(model.isLocked)
        model.openSettings(.currency)
        XCTAssertEqual(model.settingsDestination, .currency)
        model.transactionFilter = SavedTransactionFilter(name: "Private")
        model.showingImport = true
        model.lockCurrent()
        XCTAssertNil(model.settingsDestination)
        XCTAssertNil(model.transactionFilter)
        XCTAssertFalse(model.showingImport)
    }

    func testImportAmountsWithholdPartialTotalsAndPreserveRealZero() {
        var rows = [
            ImportRow(date: "2026-12-01", merchant: "Grocer", signedAmount: -26.50, sourceID: "1", sourceRow: 1),
            ImportRow(date: "2026-12-02", merchant: "City Books", signedAmount: nil, sourceID: "2", sourceRow: 2)
        ]
        XCTAssertNil(ImportAmounts.net(rows))
        XCTAssertNil(ImportAmounts.net([rows[1]]))
        rows[1].isSelected = false
        XCTAssertEqual(ImportAmounts.net(rows), -26.50)
        rows[1].signedAmount = -9.25
        rows[1].isSelected = true
        XCTAssertEqual(ImportAmounts.net(rows), -35.75)
        rows[1].signedAmount = 26.50
        XCTAssertEqual(ImportAmounts.net(rows), 0)
        var holdings = [
            ImportHoldingRow(symbol: "A", name: "A", quantity: 2, price: 15, priceDate: "2026-12-01", sourceID: "a", sourceRow: 1),
            ImportHoldingRow(symbol: "B", name: "B", quantity: 1, price: nil, priceDate: "2026-12-01", sourceID: "b", sourceRow: 2)
        ]
        XCTAssertNil(ImportAmounts.listed(holdings))
        holdings[1].price = 0
        XCTAssertEqual(ImportAmounts.listed(holdings), 30)
        holdings[1].quantity = nil
        XCTAssertNil(ImportAmounts.listed(holdings))
        holdings[1].isSelected = false
        XCTAssertEqual(ImportAmounts.listed(holdings), 30)
    }
}
