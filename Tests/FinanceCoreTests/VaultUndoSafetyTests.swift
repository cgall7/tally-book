import XCTest
@testable import FinanceCore

final class VaultUndoSafetyTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let key = Data(repeating: 91, count: 32)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private func vault() throws -> VaultStore {
        let initial = FinanceState(accounts: [
            .init(id: "bank", name: "Checking", openingBalance: 1000),
            .init(id: "savings", name: "Savings", openingBalance: 500)
        ])
        return try VaultStore(url: directory.appendingPathComponent("test.sqlite"), environmentID: "test", key: key, initial: initial)
    }

    private func reconcile(_ store: VaultStore, _ amount: Decimal, account: String = "bank") throws {
        try store.mutate(label: "Confirm statement") {
            $0.reconciliations.append(.init(accountID: account, date: "2026-11-30", statementBalance: amount,
                                            ledgerBalance: amount, statementStartDate: "2026-11-01"))
        }
    }

    func testConnectionAuditAndUndoAcrossReopen() throws {
        let connection = AccountConnection(id: "statement", name: "Local bank", accountID: "bank")
        let removal: String
        do {
            let store = try vault()
            let add = try store.mutate(label: "New connection") { $0.connections.append(connection) }
            XCTAssertEqual(add.affectedIDs, [connection.id])
            XCTAssertTrue(try store.previewUndo(changeID: add.changeID).connections.isEmpty)
            let edit = try store.mutate(label: "Change due day") { $0.connections[0].expectedDay = 12 }
            XCTAssertEqual(store.document.state.connections[0].revision, 2)
            try store.undo(changeID: edit.changeID)
            XCTAssertEqual(store.document.state.connections[0].expectedDay, connection.expectedDay)
            XCTAssertEqual(store.document.state.connections[0].revision, 3)
            XCTAssertThrowsError(try store.undo(changeID: add.changeID))
            removal = try store.mutate(label: "Remove connection") { $0.connections.removeAll() }.changeID
        }
        let reopened = try vault()
        XCTAssertTrue(reopened.document.state.connections.isEmpty)
        try reopened.undo(changeID: removal)
        XCTAssertEqual(reopened.document.state.connections.first?.name, connection.name)
        XCTAssertEqual(reopened.document.state.connections.first?.revision, 3)
    }

    func testCannotOrphanConnectionOrClaimEmptyUndo() throws {
        let store = try vault()
        let added = try store.mutate(label: "Add checking") { $0.accounts.append(.init(id: "other", name: "Other")) }
        let connection = AccountConnection(id: "test", name: "Statement", accountID: "other")
        try store.mutate(label: "Connect") { $0.connections.append(connection) }
        XCTAssertThrowsError(try store.mutate(label: "Duplicate") { $0.connections.append(connection) })
        XCTAssertThrowsError(try store.previewUndo(changeID: added.changeID))
        let empty = try store.mutate(label: "Legacy entry") { _ in }
        let revision = store.document.revision
        XCTAssertThrowsError(try store.undo(changeID: empty.changeID))
        XCTAssertEqual(store.document.revision, revision)
    }

    func testLaterComparisonBlocksUndoOfTransferAtDestination() throws {
        let store = try vault()
        let transfer = try store.mutate(label: "Transfer") {
            $0.transactions.append(.init(accountID: "bank", date: "2026-11-29", merchant: "Transfer", amount: 50,
                                         kind: .transfer, destinationAccountID: "savings"))
        }
        try reconcile(store, 550, account: "savings")
        let revision = store.document.revision
        XCTAssertThrowsError(try store.previewUndo(changeID: transfer.changeID))
        XCTAssertThrowsError(try store.undo(changeID: transfer.changeID))
        XCTAssertEqual(store.document.revision, revision)
        XCTAssertFalse(store.document.state.reconciliations[0].isStale)
    }

    func testUndoMayRestoreEvidenceOnlyWhileClosingBalanceStillMatches() throws {
        let store = try vault()
        try reconcile(store, 1000)
        let correction = try store.mutate(label: "Correction") { $0.accounts[0].openingBalance = 1200 }
        XCTAssertTrue(store.document.state.reconciliations[0].isStale)
        XCTAssertFalse(try store.previewUndo(changeID: correction.changeID).reconciliations[0].isStale)
        try store.mutate(label: "Backdated expense") {
            $0.transactions.append(.init(accountID: "bank", date: "2026-11-30", merchant: "Shop", amount: 20))
        }
        XCTAssertThrowsError(try store.undo(changeID: correction.changeID))
        XCTAssertTrue(store.document.state.reconciliations[0].isStale)
    }

    func testChangingOnlyLaterOrUnrelatedBalancesCanStillBeUndone() throws {
        let store = try vault()
        let later = try store.mutate(label: "December expense") {
            $0.transactions.append(.init(accountID: "bank", date: "2026-12-01", merchant: "Shop", amount: 20))
        }
        let other = try store.mutate(label: "Other account") { $0.accounts[1].openingBalance = 600 }
        try reconcile(store, 1000)
        try store.undo(changeID: later.changeID)
        try store.undo(changeID: other.changeID)
        XCTAssertTrue(store.document.state.transactions.isEmpty)
        XCTAssertFalse(store.document.state.reconciliations[0].isStale)
    }
}
