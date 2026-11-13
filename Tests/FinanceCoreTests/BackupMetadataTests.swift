import XCTest
@testable import FinanceCore

/// Isolated release-verification fixture. All data is fictional and temporary.
final class BackupMetadataTests: XCTestCase {
    func testBackupPreservesMetadataThroughRestoreAndEncryptedReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tallybook-backup-metadata-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let state = FinanceState(accounts: [.init(id: "checking", name: "Fictional checking", openingBalance: 1000)])
        var document = VaultDocument(environmentID: "source-environment", state: state)
        document.savedFilters = [.init(id: "saved-view", name: "Family groceries", query: "grocer", accountID: "checking", kind: "expense", status: "posted", startDate: "2026-01-01", endDate: "2026-12-31", owner: "Latrell", minimumAmount: "12.34", maximumAmount: "42.17", tag: "family")]
        document.importMappings = ["checking:csv": .init(date: "Posted", merchant: "Payee", amount: nil, debit: "Debit", credit: "Credit", transactionID: "Reference", status: "Status", dateFormat: "yyyy-MM-dd", decimalSeparator: ",", invertSign: true)]
        let bytes = Data([0, 1, 2, 127, 128, 255]) + Data("fictional retained source".utf8)
        document.attachments = [.init(id: "source-file", fileName: "statement.csv", data: bytes)]
        document.grants = [.init(name: "Old agent", token: "fictional-secret", readOnly: false)]

        let encrypted = try PortableBackup.encrypt(document, password: "fictional backup password")
        var restored = try PortableBackup.decrypt(encrypted, password: "fictional backup password")
        XCTAssertEqual(restored.savedFilters, document.savedFilters)
        XCTAssertEqual(restored.importMappings, document.importMappings)
        XCTAssertEqual(restored.attachments.count, 1)
        XCTAssertEqual(restored.attachments.first?.id, "source-file")
        XCTAssertEqual(restored.attachments.first?.fileName, "statement.csv")
        XCTAssertEqual(restored.attachments.first?.data, bytes)
        XCTAssertTrue(restored.grants.isEmpty)
        XCTAssertTrue(restored.receipts.isEmpty)

        // Reproduce the application's restore-as-new path, including metadata replacement.
        restored.environmentID = "fresh-environment"
        let url = directory.appendingPathComponent("restored.sqlite")
        let key = Data(repeating: 82, count: 32)
        var store: VaultStore? = try VaultStore(url: url, environmentID: restored.environmentID, key: key, initial: restored.state)
        try store!.replaceMetadata { $0 = restored }
        store = nil
        let reopened = try VaultStore(url: url, environmentID: "fresh-environment", key: key)
        XCTAssertEqual(reopened.document.state, state)
        XCTAssertEqual(reopened.document.savedFilters, document.savedFilters)
        XCTAssertEqual(reopened.document.importMappings, document.importMappings)
        XCTAssertEqual(reopened.document.attachments.first?.data, bytes)
        XCTAssertTrue(reopened.document.grants.isEmpty)
        XCTAssertTrue(reopened.document.receipts.isEmpty)
    }
}
