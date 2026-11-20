import XCTest
@testable import FinanceCore

@MainActor
final class BridgeSyncExecutorTests: XCTestCase {
    @MainActor
    private final class Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let key = Data(repeating: 9, count: 32)
        let store: VaultStore
        var calls = 0
        var joined = false
        var nonce = UUID()
        var response: CheckedContinuation<Void, Never>?
        init() throws {
            store = try VaultStore(url: root.appendingPathComponent("vault.db"), environmentID: "fixture", key: key, initial: FinanceState())
            try store.replaceMetadata { $0.grants = [AgentGrant(id: "agent", name: "Fixture", token: "fictional", readOnly: false)] }
        }
        func request(_ key: String = "same-key") -> BrokerRequest {
            BrokerRequest(token: "fictional", environmentID: "fixture", tool: "sync_bridge",
                          arguments: ["environment_id": .string("fixture"), "idempotency_key": .string(key)])
        }
        var success: BrokerResponse { BrokerResponse(success: true, result: .object(["imported": .number(3)]), environmentID: "fixture") }
        func succeed(_ commit: BridgeSyncCommit) -> BrokerResponse {
            do {
                var state = store.document.state; state.householdName = "Imported"
                return try commit.commit(state: state) { _ in self.success }
            } catch { return BrokerResponse(success: false, error: error.localizedDescription) }
        }
        func cleanup() { try? FileManager.default.removeItem(at: root) }
    }

    func testSuccessReplaysExactlyAfterReopenAndArgumentOrderDoesNotMatter() async throws {
        let f = try Fixture(); defer { f.cleanup() }
        let executor = BridgeSyncExecutor()
        let first = await executor.execute(f.request(), store: f.store, validate: {}) { commit in
            f.calls += 1
            return f.succeed(commit)
        }
        XCTAssertTrue(first.success)
        let reopened = try VaultStore(url: f.root.appendingPathComponent("vault.db"), environmentID: "fixture", key: f.key)
        var retry = f.request()
        retry.arguments = Dictionary(uniqueKeysWithValues: retry.arguments.sorted { $0.key > $1.key })
        let replay = await BridgeSyncExecutor().execute(retry, store: reopened, validate: {}) { commit in
            XCTFail("Durable replay must not request bank data again")
            return BrokerResponse(success: false)
        }
        XCTAssertTrue(replay.success)
        XCTAssertEqual(replay.result, first.result)
        XCTAssertEqual(replay.environmentID, first.environmentID)
        XCTAssertEqual(f.calls, 1)
        XCTAssertEqual(reopened.document.receipts.count, 1)
        XCTAssertEqual(reopened.document.state.householdName, "Imported")
    }

    func testChangedArgumentsAndInvalidKeysAreDeniedWithoutExecuting() async throws {
        let f = try Fixture(); defer { f.cleanup() }
        let executor = BridgeSyncExecutor()
        _ = await executor.execute(f.request(), store: f.store, validate: {}) { commit in f.succeed(commit) }
        var changed = f.request(); changed.arguments["dry_run"] = .bool(true)
        let conflict = await executor.execute(changed, store: f.store, validate: {}) { commit in
            XCTFail("Changed payload reached bridge")
            return f.succeed(commit)
        }
        XCTAssertEqual(conflict.error, "IDEMPOTENCY_CONFLICT")
        for key in ["", String(repeating: "x", count: 201)] {
            let invalid = await executor.execute(f.request(key), store: f.store, validate: {}) { commit in
                XCTFail("Invalid key reached bridge"); return f.succeed(commit)
            }
            XCTAssertFalse(invalid.success)
        }
    }

    func testConcurrentIdenticalRetriesShareOneOperationAndChangedPayloadConflicts() async throws {
        let f = try Fixture(); defer { f.cleanup() }
        let executor = BridgeSyncExecutor()
        let started = expectation(description: "First response delayed")
        let joined = expectation(description: "Retry entered gate")
        let first = Task { @MainActor in
            await executor.execute(f.request(), store: f.store, validate: {}) { commit in
                f.calls += 1
                await withCheckedContinuation { f.response = $0; started.fulfill() }
                return f.succeed(commit)
            }
        }
        await fulfillment(of: [started], timeout: 2)
        var changed = f.request(); changed.arguments["dry_run"] = .bool(true)
        let conflict = await executor.execute(changed, store: f.store, validate: {}) { commit in
            XCTFail("Conflicting concurrent payload reached bridge"); return f.succeed(commit)
        }
        XCTAssertEqual(conflict.error, "IDEMPOTENCY_CONFLICT")
        let second = Task { @MainActor in
            await executor.execute(f.request(), store: f.store, validate: { if !f.joined { f.joined = true; joined.fulfill() } }) { commit in
                XCTFail("Concurrent retry duplicated bridge request"); return f.succeed(commit)
            }
        }
        await fulfillment(of: [joined], timeout: 2)
        f.response?.resume()
        let a = await first.value, b = await second.value
        XCTAssertTrue(a.success); XCTAssertTrue(b.success)
        XCTAssertEqual(a.result, b.result)
        XCTAssertEqual(f.calls, 1)
        XCTAssertEqual(f.store.document.receipts.count, 1)
    }

    func testFailedAndStaleRequestsDoNotPersistSuccessReceiptsAndCanRetry() async throws {
        for mode in ["failed", "stale", "revoked"] {
            let f = try Fixture(); defer { f.cleanup() }
            let executor = BridgeSyncExecutor()
            let session = BridgeOperationSession(sessionID: f.nonce, store: f.store, agentRequest: f.request())
            let started = expectation(description: "Delayed \(mode)")
            let first = Task { @MainActor in
                await executor.execute(f.request(), store: f.store, validate: {
                    try session.validate(sessionID: f.nonce, activeEnvironmentID: "fixture", store: f.store)
                }) { commit in
                    await withCheckedContinuation { f.response = $0; started.fulfill() }
                    return mode == "failed" ? BrokerResponse(success: false, error: "FICTIONAL_FAILURE") : f.succeed(commit)
                }
            }
            await fulfillment(of: [started], timeout: 2)
            if mode == "stale" { f.nonce = UUID() }
            if mode == "revoked" { try f.store.replaceMetadata { $0.grants[0].isRevoked = true } }
            f.response?.resume()
            let response = await first.value
            XCTAssertFalse(response.success, mode)
            XCTAssertTrue(f.store.document.receipts.isEmpty, mode)
            if mode == "revoked" { try f.store.replaceMetadata { $0.grants[0].isRevoked = false } }
            let retry = await executor.execute(f.request(), store: f.store, validate: {}) { commit in f.succeed(commit) }
            XCTAssertTrue(retry.success, mode)
        }
    }

    func testPermissionChangesDenyDurableReplayAndDryRunsLeaveNoReceipt() async throws {
        let f = try Fixture(); defer { f.cleanup() }
        let executor = BridgeSyncExecutor()
        var dry = f.request(); dry.arguments["dry_run"] = .bool(true)
        let preview = await executor.execute(dry, store: f.store, validate: {}) { _ in f.success }
        XCTAssertTrue(preview.success); XCTAssertTrue(f.store.document.receipts.isEmpty)
        _ = await executor.execute(f.request(), store: f.store, validate: {}) { commit in f.succeed(commit) }
        try f.store.replaceMetadata { $0.grants[0].scopes = [] }
        let denied = await executor.execute(f.request(), store: f.store, validate: {}) { commit in
            XCTFail("Denied replay ran bridge"); return f.succeed(commit)
        }
        XCTAssertEqual(denied.error, "READ_ONLY_OR_SCOPE_DENIED")
    }

    func testCommitFailureIsAtomicAcrossStateProvenanceAndReceipt() async throws {
        let f = try Fixture(); defer { f.cleanup() }
        let originalName = f.store.document.state.householdName
        let response = await BridgeSyncExecutor().execute(f.request(), store: f.store, validate: {}) { commit in
            var state = f.store.document.state; state.householdName = "Must not persist"
            let attachment = StoredAttachment(id: "duplicate", fileName: "fictional.ofx", data: Data("fixture".utf8))
            do {
                return try commit.commit(state: state, attachments: [attachment, attachment]) { _ in f.success }
            } catch { return BrokerResponse(success: false, error: error.localizedDescription) }
        }
        XCTAssertFalse(response.success)
        let reopened = try VaultStore(url: f.root.appendingPathComponent("vault.db"), environmentID: "fixture", key: f.key)
        XCTAssertEqual(reopened.document.state.householdName, originalName)
        XCTAssertTrue(reopened.document.attachments.isEmpty)
        XCTAssertTrue(reopened.document.history.isEmpty)
        XCTAssertTrue(reopened.document.receipts.isEmpty)
    }

    func testOrdinaryMutationsAndBridgeSyncShareTheSameKeyNamespace() async throws {
        let f = try Fixture(); defer { f.cleanup() }
        try f.store.mutate(label: "Fixture mutation", actor: "Agent:agent", idempotencyKey: "same-key", fingerprint: "different-tool") { $0.householdName = "Other command" }
        let response = await BridgeSyncExecutor().execute(f.request(), store: f.store, validate: {}) { commit in
            XCTFail("A key already used by another command reached the bridge")
            return f.succeed(commit)
        }
        XCTAssertEqual(response.error, "IDEMPOTENCY_CONFLICT")
        XCTAssertEqual(f.store.document.state.householdName, "Other command")
    }
}
