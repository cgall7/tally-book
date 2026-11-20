import XCTest
@testable import FinanceCore

final class VaultBackupStatusTests: XCTestCase {
    func testReminderAndReceiptPersistOnlyInSourceVaultAfterSuccessfulWrite() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("source.db")
        let backup = directory.appendingPathComponent("fixture.tallybook")
        let key = Data(repeating: 42, count: 32)
        let password = "fictional backup password"
        let day: TimeInterval = 86_400
        let now = Date()
        do {
            let source = try VaultStore(url: url, environmentID: "source", key: key, initial: FinanceState())
            XCTAssertTrue((source.document.localBackupStatus ?? VaultBackupStatus()).shouldRemind(at: now))
            try source.deferBackupReminder(at: now)
            XCTAssertFalse(try XCTUnwrap(source.document.localBackupStatus).shouldRemind(at: now.addingTimeInterval(day)))
        }

        let source = try VaultStore(url: url, environmentID: "source", key: key)
        let deferred = try XCTUnwrap(source.document.localBackupStatus)
        XCTAssertNil(deferred.lastSuccessfulBackup)
        XCTAssertTrue(deferred.shouldRemind(at: now.addingTimeInterval(7 * day)))
        let invalid = directory.appendingPathComponent("missing").appendingPathComponent("backup.tallybook")
        XCTAssertThrowsError(try source.writePortableBackup(to: invalid, password: password))
        XCTAssertEqual(source.document.localBackupStatus, deferred)
        XCTAssertThrowsError(try source.writePortableBackup(to: url, password: password))
        try source.writePortableBackup(to: backup, password: password)

        let reopened = try VaultStore(url: url, environmentID: "source", key: key)
        let status = try XCTUnwrap(reopened.document.localBackupStatus)
        let saved = try XCTUnwrap(status.lastSuccessfulBackup)
        XCTAssertGreaterThanOrEqual(saved, now)
        XCTAssertNil(status.remindAfter)
        XCTAssertFalse(status.shouldRemind(at: saved.addingTimeInterval(29 * day)))
        XCTAssertTrue(status.shouldRemind(at: saved.addingTimeInterval(30 * day)))
        let decoded = try PortableBackup.decrypt(Data(contentsOf: backup), password: password)
        XCTAssertNil(decoded.localBackupStatus)
        XCTAssertNotNil(decoded.backupCreatedAt)
        let restored = try PortableBackup.restoreVault(decoded, to: directory.appendingPathComponent("restored.db"),
                                                       environmentID: "restored", key: key)
        XCTAssertNil(restored.document.localBackupStatus)
    }
}
