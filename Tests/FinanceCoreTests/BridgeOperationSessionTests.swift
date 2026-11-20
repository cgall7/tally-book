import XCTest
@testable import FinanceCore

@MainActor
final class BridgeOperationSessionTests: XCTestCase {
    func testDelayedCompletionRejectsLockSwitchReunlockAndGrantChangesWithoutWritesOrLogs() async throws {
        for transition in ["switch", "switch-return", "lock", "lock-unlock", "revoke", "scope", "read-only", "accounts", "store-replaced", "configuration"] {
            try await delayedCompletion(transition: transition)
        }
    }

    func testUnchangedSessionCommitsAndLogsOnlyToItsInitiatingVault() async throws {
        try await delayedCompletion(transition: "unchanged")
    }

    private final class SessionState {
        var id = UUID()
        var activeID: String? = "a"
        var unlocked: VaultStore?
        var response: CheckedContinuation<Void, Never>?
        init(store: VaultStore) { unlocked = store }
    }

    private func delayedCompletion(transition: String) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let key = Data(repeating: 7, count: 32)
        let original = try VaultStore(url: root.appendingPathComponent("a.db"), environmentID: "a", key: key, initial: FinanceState())
        let other = try VaultStore(url: root.appendingPathComponent("b.db"), environmentID: "b", key: key, initial: FinanceState())
        try original.replaceMetadata { $0.grants = [AgentGrant(name: "Fixture", token: "fictional", readOnly: false)] }
        let session = SessionState(store: original)
        let request = BrokerRequest(token: "fictional", environmentID: "a", tool: "sync_bridge", arguments: ["environment_id": .string("a")])
        let operation = BridgeOperationSession(sessionID: session.id, store: original, agentRequest: request)
        let waiting = expectation(description: "Request suspended for fictional response")
        // This deterministic suspension models the response boundary used by
        // the app, without making a real bank request or opening AppModel.
        let completion = Task { @MainActor () -> Bool in
            await withCheckedContinuation { session.response = $0; waiting.fulfill() }
            do {
                try operation.validate(sessionID: session.id, activeEnvironmentID: session.activeID, store: session.unlocked)
                try original.mutate(label: "Fictional bridge import") { $0.householdName = "Imported" }
                _ = try original.appendEgress(EgressRecord(destination: "fixture", provider: "Fixture", model: "", question: "Sync", request: "Fictional"))
                return true
            } catch { return false }
        }
        await fulfillment(of: [waiting], timeout: 2)
        switch transition {
        case "switch": session.id = UUID(); session.activeID = "b"; session.unlocked = other
        case "switch-return": session.id = UUID(); session.activeID = "b"; session.unlocked = other
            session.id = UUID(); session.activeID = "a"; session.unlocked = original
        case "lock": session.id = UUID(); session.unlocked = nil
        case "lock-unlock": session.id = UUID(); session.unlocked = nil
            session.unlocked = try VaultStore(url: root.appendingPathComponent("a.db"), environmentID: "a", key: key)
        case "revoke": try original.replaceMetadata { $0.grants[0].isRevoked = true }
        case "scope": try original.replaceMetadata { $0.grants[0].scopes = [] }
        case "read-only": try original.replaceMetadata { $0.grants[0].readOnly = true }
        case "accounts": try original.replaceMetadata { $0.grants[0].accountIDs = ["restricted"] }
        case "store-replaced": session.unlocked = try VaultStore(url: root.appendingPathComponent("a.db"), environmentID: "a", key: key)
        case "configuration": session.id = UUID()
        default: break
        }
        let expectedRevision = original.document.revision
        session.response?.resume()
        let committed = await completion.value
        XCTAssertEqual(committed, transition == "unchanged", transition)
        XCTAssertEqual(original.document.state.householdName == "Imported", transition == "unchanged", transition)
        XCTAssertEqual(original.document.egress.count, transition == "unchanged" ? 1 : 0, transition)
        XCTAssertEqual(original.document.revision, expectedRevision + (transition == "unchanged" ? 1 : 0), transition)
        XCTAssertTrue(other.document.egress.isEmpty, transition)
        XCTAssertNotEqual(other.document.state.householdName, "Imported", transition)
        if transition != "unchanged" {
            let reopened = try VaultStore(url: root.appendingPathComponent("a.db"), environmentID: "a", key: key)
            XCTAssertNotEqual(reopened.document.state.householdName, "Imported", transition)
            XCTAssertTrue(reopened.document.egress.isEmpty, transition)
        }
    }
}
