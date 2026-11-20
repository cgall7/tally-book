import XCTest
@testable import FinanceCore

final class MobileImportLifecycleTests: XCTestCase {
    func testEncryptedDesktopBackupRecoversOnlyIntoUnusedPhoneLedger() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var state = FinanceState()
        state.accounts = [Account(name: "Fixture")]
        let source = VaultDocument(environmentID: "desktop", state: state)
        let bytes = try PortableBackup.encrypt(source, password: "fixture password")
        XCTAssertThrowsError(try PortableBackup.decrypt(bytes, password: "wrong password"))
        let backup = try PortableBackup.decrypt(bytes, password: "fixture password")
        XCTAssertNotNil(backup.backupCreatedAt)
        let url = directory.appendingPathComponent("vault.sqlite")
        let key = try KeychainKeys.random()
        var phone: VaultStore? = try VaultStore(url: url, environmentID: "phone", key: key, initial: FinanceState())
        try phone!.restoreEmptyLedger(from: backup)
        XCTAssertThrowsError(try phone!.restoreEmptyLedger(from: backup))
        phone = nil
        let reopened = try VaultStore(url: url, environmentID: "phone", key: key)
        XCTAssertEqual(reopened.document.state, state)
        XCTAssertEqual(reopened.document.environmentID, "phone")
    }

    func testEncryptedImportCancelReimportAndRestart() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let key = try KeychainKeys.random()
        let url = root.appendingPathComponent("vault.sqlite")
        let account = Account(name: "Synthetic checking", openingDate: "2026-01-01")
        var initial = FinanceState(); initial.accounts = [account]
        var store: VaultStore? = try VaultStore(url: url, environmentID: "test", key: key, initial: initial)
        let csv = "Date,Description,Amount\n09/18/2026,Kimberton Whole Foods,-6.07\n"
        let staged = try ImportEngine.previewCSV(text: csv, accountID: account.id, environmentID: "test")
        XCTAssertEqual(store!.document.state.transactions.count, 0, "Preview/cancel cannot mutate")
        let reviewed = ImportEngine.review(staged, in: store!.document.state)
        try store!.mutate(label: "Import") { _ = try ImportEngine.commit(reviewed, into: &$0, environmentID: "test") }
        XCTAssertEqual(store!.document.state.transactions.count, 1)
        let again = ImportEngine.review(staged, in: store!.document.state)
        do { try store!.mutate(label: "Reimport") { _ = try ImportEngine.commit(again, into: &$0, environmentID: "test") } } catch { /* Already-imported files may refuse commit. */ }
        XCTAssertEqual(store!.document.state.transactions.count, 1)
        store = nil
        let reopened = try VaultStore(url: url, environmentID: "test", key: key)
        XCTAssertEqual(reopened.document.state.transactions.first?.merchant, "Kimberton Whole Foods")
        XCTAssertFalse(try Data(contentsOf: url).starts(with: Data("SQLite format 3".utf8)))
    }
}
