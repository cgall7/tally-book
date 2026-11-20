import XCTest
import FinanceCore
@testable import TallyBookApp

final class RuleHistoryPreviewTests: XCTestCase {
    private let category = Category(id: "transport", name: "Transportation")
    private let rule = CategorizationRule(id: "parking", contains: "parking", categoryID: "transport")

    private func fixture() -> FinanceState {
        let charges = (1...5).map { i in
            Transaction(id: "parking-\(i)", accountID: "card", date: "2026-10-0\(i)", merchant: "City Parking", amount: 8)
        }
        return FinanceState(accounts: [Account(id: "card", name: "Card")], categories: [category],
                            transactions: charges + [
                                Transaction(id: "already", accountID: "card", date: "2026-10-08",
                                            merchant: "City Parking", amount: 8, categoryID: category.id)
                            ])
    }

    func testFullPreviewCreatesAndUndoesExactChanges() throws {
        let state = fixture()
        let preview = try XCTUnwrap(RuleHistoryPreview(environmentID: "fixture", phrase: rule.contains,
                                                       categoryID: category.id, state: state))
        XCTAssertEqual(preview.transactions.map(\.id), (1...5).reversed().map { "parking-\($0)" })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try VaultStore(url: directory.appendingPathComponent("vault.db"), environmentID: "fixture",
                                   key: Data(repeating: 1, count: 32), initial: state)
        let result = try store.mutate(label: "Apply preview") { try preview.apply(to: &$0) }
        XCTAssertTrue(store.document.state.transactions.allSatisfy { $0.categoryID == category.id })
        XCTAssertEqual(store.document.state.rules.count, 1)
        try store.undo(changeID: result.changeID)
        XCTAssertEqual(store.document.state.transactions.map(\.categoryID), state.transactions.map(\.categoryID))
        XCTAssertTrue(store.document.state.rules.isEmpty)
    }

    func testPreviewAccessEndsOnLockAndVaultSwitch() throws {
        let state = fixture()
        let preview = try XCTUnwrap(RuleHistoryPreview(environmentID: "fixture", phrase: rule.contains,
                                                       categoryID: category.id, state: state))
        XCTAssertEqual(preview.unlockedState(environmentID: "fixture", state: state), state)
        XCTAssertNil(preview.unlockedState(environmentID: "fixture", state: nil))
        XCTAssertNil(preview.unlockedState(environmentID: "other-vault", state: state))
        XCTAssertNil(preview.unlockedState(environmentID: nil, state: nil))
    }

    func testSettingsPreviewRejectsNewMatchAndPreservesRule() throws {
        var state = fixture()
        state.rules = [rule]
        let preview = try XCTUnwrap(RuleHistoryPreview(environmentID: "fixture", phrase: rule.contains,
                                                       categoryID: category.id, rule: rule, state: state))
        var changed = state
        changed.transactions.append(Transaction(id: "late", accountID: "card", date: "2026-10-10",
                                                merchant: "City Parking", amount: 12))
        let before = changed
        XCTAssertThrowsError(try preview.apply(to: &changed))
        XCTAssertEqual(changed, before)

        try preview.apply(to: &state)
        XCTAssertEqual(state.rules, [rule])
        XCTAssertTrue(state.transactions.allSatisfy { $0.categoryID == category.id })
    }
}
