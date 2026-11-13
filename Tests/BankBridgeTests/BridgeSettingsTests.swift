import XCTest
@testable import BankBridge

final class BridgeSettingsTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tallybook-bridge-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testSettingsRoundTripAndStayOutOfSight() throws {
        let store = BridgeSettingsStore(directory: try temporaryDirectory())
        var settings = BridgeSettings(enabled: true, accessURL: "https://alice:s3cret@bridge.simplefin.org/simplefin", linkedAt: "2026-11-08T12:00:00.000Z")
        settings.accounts = [BridgeAccountLink(id: "ACT-1", name: "Everyday Checking", organization: "Chase", currency: "USD", balance: "120.50", accountID: "acct-home")]
        try store.write(settings, for: "env-1")

        let read = try XCTUnwrap(store.read("env-1"))
        XCTAssertEqual(read, settings)
        XCTAssertTrue(read.enabled)
        XCTAssertEqual(read.linkedAccounts.map(\.id), ["ACT-1"])
        XCTAssertEqual(read.link(for: "ACT-1")?.accountID, "acct-home")
    }

    func testTheCredentialFileIsOwnerOnly() throws {
        let store = BridgeSettingsStore(directory: try temporaryDirectory())
        try store.write(BridgeSettings(enabled: true, accessURL: "https://a:b@bridge.simplefin.org/simplefin"), for: "env-1")
        let attributes = try FileManager.default.attributesOfItem(atPath: store.fileURL(for: "env-1").path)
        let mode = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0o777
        XCTAssertEqual(mode & 0o077, 0, "The bridge credential must not be readable by other accounts.")
    }

    func testDestinationNeverCarriesTheCredential() throws {
        let settings = BridgeSettings(enabled: true, accessURL: "https://alice:s3cret@bridge.simplefin.org/simplefin")
        XCTAssertEqual(settings.destination, "bridge.simplefin.org")
        XCTAssertFalse(settings.destination.contains("s3cret"))
    }

    func testAnUnusableAccessURLIsNotOfferedAsAccess() {
        XCTAssertNil(BridgeSettings(accessURL: "https://bridge.simplefin.org/simplefin").access, "A URL with no credentials cannot drive a request.")
        XCTAssertNil(BridgeSettings(accessURL: "https://alice:s3cret@example.test/simplefin").access, "Only simplefin.org is allowed.")
        XCTAssertNotNil(BridgeSettings(accessURL: "https://alice:s3cret@bridge.simplefin.org/simplefin").access)
    }

    func testTurningOffDeletesTheCredentialFile() throws {
        let store = BridgeSettingsStore(directory: try temporaryDirectory())
        try store.write(BridgeSettings(enabled: true, accessURL: "https://a:b@bridge.simplefin.org/simplefin"), for: "env-1")
        try store.remove("env-1")
        XCTAssertNil(store.read("env-1"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL(for: "env-1").path))
        XCTAssertNoThrow(try store.remove("env-1"), "Removing twice is harmless.")
    }

    func testLinksCanBeReassignedAndCleared() {
        var settings = BridgeSettings(enabled: true)
        settings.accounts = [BridgeAccountLink(id: "A", name: "One"), BridgeAccountLink(id: "B", name: "Two")]
        XCTAssertTrue(settings.linkedAccounts.isEmpty)
        settings.assign("acct-home", to: "A")
        settings.assign("acct-car", to: "B")
        XCTAssertEqual(settings.linkedAccounts.count, 2)
        settings.assign("", to: "B")
        XCTAssertEqual(settings.linkedAccounts.map(\.accountID), ["acct-home"])
        settings.assign("acct-other", to: "missing")
        XCTAssertEqual(settings.linkedAccounts.map(\.accountID), ["acct-home"], "An unknown bridge account changes nothing.")
    }

    func testAnEnvironmentWithoutABridgeFileReadsAsNothing() throws {
        let store = BridgeSettingsStore(directory: try temporaryDirectory())
        XCTAssertNil(store.read("never-linked"))
    }
}
