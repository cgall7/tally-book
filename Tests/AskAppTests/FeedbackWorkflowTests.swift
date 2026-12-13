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
}
