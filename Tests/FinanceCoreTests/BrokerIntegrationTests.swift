import XCTest
import Foundation
import Darwin
@testable import FinanceCore

final class BrokerIntegrationTests: XCTestCase {
    func testJSONIntegerAccessRejectsFractionsOverflowAndNaN() {
        XCTAssertEqual(JSONValue.number(0).intValue, 0)
        XCTAssertEqual(JSONValue.number(-42).intValue, -42)
        XCTAssertEqual(JSONValue.number(Decimal(Int.max)).intValue, Int.max)
        XCTAssertEqual(JSONValue.number(Decimal(Int.min)).intValue, Int.min)
        XCTAssertNil(JSONValue.number(Decimal(Int.max) + 1).intValue)
        XCTAssertNil(JSONValue.number(Decimal(Int.min) - 1).intValue)
        XCTAssertNil(JSONValue.number(Decimal(string: "1.5")!).intValue)
        XCTAssertNil(JSONValue.number(Decimal(string: "-1.5")!).intValue)
        XCTAssertNil(JSONValue.number(.nan).intValue)
        XCTAssertNil(JSONValue.string("1.5").intValue)
        XCTAssertNil(JSONValue.bool(true).intValue)
    }

    /// Launches the real official-SDK helper and communicates through an actual Unix socket.
    /// No GUI instance or real user vault is opened by this test.
    func testLiveHelperUnixBrokerVaultIsolationLockRevocationAndConcurrentRetry() async throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let executable = ProcessInfo.processInfo.environment["TALLYBOOK_TEST_MCP_EXECUTABLE"].map { URL(fileURLWithPath: $0) } ?? repo.appendingPathComponent(".build/debug/tallybook-mcp")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: executable.path), "Build tallybook-mcp before running live integration tests.")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { return }
        // Keep the path short enough for sockaddr_un on macOS.
        let root = URL(fileURLWithPath: "/private/tmp/hbi-" + String(UUID().uuidString.prefix(8)))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let socket = root.appendingPathComponent("broker.sock").path
        let controller = try FixtureVaultController(root: root)
        let server = BrokerServer(path: socket)
        try server.start { request in await controller.handle(request) }
        defer { server.stop() }

        let configA = try fixtureConfiguration(root: root, socket: socket, environment: "latrell", token: FixtureVaultController.tokenA)
        let configB = try fixtureConfiguration(root: root, socket: socket, environment: "wife", token: FixtureVaultController.tokenB)
        let first = try LiveMCPClient(executable: executable, configuration: configA)
        let second = try LiveMCPClient(executable: executable, configuration: configA)
        let wife = try LiveMCPClient(executable: executable, configuration: configB)
        defer { first.close(); second.close(); wife.close() }

        try await Task.detached { try first.initialize(); try second.initialize(); try wife.initialize() }.value
        let discovered = try await Task.detached { try first.request("tools/list", parameters: [:]) }.value
        XCTAssertTrue(discovered["tools"]?.arrayValue?.contains(where: { $0["name"]?.stringValue == "update_transaction" }) == true)

        let own = try await first.call("search_transactions", environment: "latrell")
        XCTAssertFalse(own["isError"]?.boolValue == true)
        let ownJSON = String(decoding: try JSONEncoder().encode(own), as: UTF8.self)
        XCTAssertTrue(ownJSON.contains("Latrell fixture purchase"))
        XCTAssertFalse(ownJSON.contains("Wife private fixture purchase"))
        let hers = try await wife.call("search_transactions", environment: "wife")
        XCTAssertTrue(String(decoding: try JSONEncoder().encode(hers), as: UTF8.self).contains("Wife private fixture purchase"))

        let redirected = try await first.call("search_transactions", environment: "wife")
        XCTAssertTrue(redirected["isError"]?.boolValue == true)
        XCTAssertTrue(try responseText(redirected).contains("ENVIRONMENT_MISMATCH"))

        // Updating a UI-selection analogue cannot retarget either immutable profile.
        await controller.setActiveEnvironment("wife")
        let stillOwn = try await first.call("search_transactions", environment: "latrell")
        XCTAssertTrue(try responseText(stillOwn).contains("Latrell fixture purchase"))
        XCTAssertFalse(try responseText(stillOwn).contains("Wife private fixture purchase"))

        let edit: [String: JSONValue] = ["transaction_id": .string("purchase"), "expected_revision": .number(1), "amount": .string("12.34"), "idempotency_key": .string("concurrent-edit")]
        async let callOne = first.call("update_transaction", environment: "latrell", arguments: edit)
        async let callTwo = second.call("update_transaction", environment: "latrell", arguments: edit)
        let (resultOne, resultTwo) = try await (callOne, callTwo)
        let firstDiagnostic = try responseText(resultOne), secondDiagnostic = try responseText(resultTwo)
        XCTAssertFalse(resultOne["isError"]?.boolValue == true, firstDiagnostic)
        XCTAssertFalse(resultTwo["isError"]?.boolValue == true, secondDiagnostic)
        let changeOne = resultOne["structuredContent"]?["result"]?["data"]?["changeID"]?.stringValue
        let changeTwo = resultTwo["structuredContent"]?["result"]?["data"]?["changeID"]?.stringValue
        XCTAssertNotNil(changeOne)
        XCTAssertEqual(changeOne, changeTwo)
        let count = await controller.historyCount(environment: "latrell")
        XCTAssertEqual(count, 1)
        let amount = await controller.amount(environment: "latrell")
        XCTAssertEqual(amount, Decimal(string: "12.34"))
        let wifeAmount = await controller.amount(environment: "wife")
        XCTAssertEqual(wifeAmount, 75)

        let stale = try await first.call("update_transaction", environment: "latrell", arguments: ["transaction_id": .string("purchase"), "expected_revision": .number(1), "amount": .string("999"), "idempotency_key": .string("stale-edit")])
        XCTAssertTrue(stale["isError"]?.boolValue == true)
        XCTAssertTrue(try responseText(stale).contains("VERSION_CONFLICT"))

        // Lock closes and drops the actual encrypted store, matching the app-owned-vault boundary.
        await controller.lock("latrell")
        let locked = try await first.call("get_overview", environment: "latrell")
        XCTAssertTrue(locked["isError"]?.boolValue == true)
        XCTAssertTrue(try responseText(locked).contains("ENVIRONMENT_LOCKED"))
        let wifeStillOpen = try await wife.call("get_overview", environment: "wife")
        XCTAssertFalse(wifeStillOpen["isError"]?.boolValue == true)
        try await controller.unlock("latrell")
        let resumed = try await second.call("update_transaction", environment: "latrell", arguments: edit)
        XCTAssertFalse(resumed["isError"]?.boolValue == true)
        XCTAssertEqual(resumed["structuredContent"]?["result"]?["data"]?["changeID"]?.stringValue, changeOne)

        try await controller.revoke("latrell")
        let revoked = try await first.call("update_transaction", environment: "latrell", arguments: edit)
        XCTAssertTrue(revoked["isError"]?.boolValue == true)
        XCTAssertTrue(try responseText(revoked).contains("ACCESS_DENIED"))
        let finalCount = await controller.historyCount(environment: "latrell")
        XCTAssertEqual(finalCount, 1)
    }

    private func fixtureConfiguration(root: URL, socket: String, environment: String, token: String) throws -> URL {
        let file = root.appendingPathComponent(environment + ".json")
        try JSONEncoder().encode(AgentConfiguration(socketPath: socket, environmentID: environment, token: token)).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return file
    }
    private func responseText(_ value: JSONValue) throws -> String { String(decoding: try JSONEncoder().encode(value), as: UTF8.self) }
}

private actor FixtureVaultController {
    static let tokenA = "fictional-latrell-token-01234567890123456789"
    static let tokenB = "fictional-wife-token-01234567890123456789012"
    private var stores: [String: VaultStore] = [:]
    private let root: URL
    private let key = Data(repeating: 0xB7, count: 32)
    private let router = AgentRouter()
    private var activeEnvironment = "latrell"

    init(root: URL) throws {
        self.root = root
        for id in ["latrell", "wife"] {
            let state = FinanceState(accounts: [Account(id: "checking", name: "Checking", openingBalance: 1000)], transactions: [Transaction(id: "purchase", accountID: "checking", date: "2026-10-01", merchant: id == "latrell" ? "Latrell fixture purchase" : "Wife private fixture purchase", amount: id == "latrell" ? 10 : 75)])
            let store = try VaultStore(url: root.appendingPathComponent(id + ".sqlite"), environmentID: id, key: key, initial: state)
            try store.replaceMetadata { $0.grants = [AgentGrant(id: id + "-agent", name: "Fixture", token: id == "latrell" ? Self.tokenA : Self.tokenB, readOnly: false)] }
            stores[id] = store
        }
    }
    func handle(_ request: BrokerRequest) -> BrokerResponse {
        guard ["latrell", "wife"].contains(request.environmentID) else { return BrokerResponse(success: false, error: "ACCESS_DENIED") }
        guard let store = stores[request.environmentID] else { return BrokerResponse(success: false, error: "ENVIRONMENT_LOCKED", environmentID: request.environmentID) }
        return router.handle(request, store: store, environmentName: request.environmentID)
    }
    func setActiveEnvironment(_ id: String) { activeEnvironment = id }
    func lock(_ environment: String) { stores[environment] = nil }
    func unlock(_ environment: String) throws { stores[environment] = try VaultStore(url: root.appendingPathComponent(environment + ".sqlite"), environmentID: environment, key: key) }
    func revoke(_ environment: String) throws { try stores[environment]?.replaceMetadata { $0.grants[0].isRevoked = true } }
    func historyCount(environment: String) -> Int { stores[environment]?.document.history.count ?? 0 }
    func amount(environment: String) -> Decimal? { stores[environment]?.document.state.transactions.first?.amount }
}

private final class LiveMCPClient: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errorOutput = Pipe()
    private var nextID = 0
    private var buffer = Data()
    private let lock = NSLock()

    init(executable: URL, configuration: URL) throws {
        process.executableURL = executable; process.arguments = ["--config", configuration.path]
        process.standardInput = input; process.standardOutput = output; process.standardError = errorOutput
        try process.run()
    }
    func initialize() throws {
        _ = try request("initialize", parameters: ["protocolVersion": .string("2025-11-25"), "capabilities": .object([:]), "clientInfo": .object(["name": .string("tallybook-live-fixture"), "version": .string("1.0")])])
        try write(.object(["jsonrpc": .string("2.0"), "method": .string("notifications/initialized")]))
    }
    func call(_ tool: String, environment: String, arguments: [String: JSONValue] = [:]) async throws -> JSONValue {
        var args = arguments; args["environment_id"] = .string(environment)
        return try await Task.detached { [self] in try request("tools/call", parameters: ["name": .string(tool), "arguments": .object(args)]) }.value
    }
    func request(_ method: String, parameters: [String: JSONValue]) throws -> JSONValue {
        lock.lock(); defer { lock.unlock() }
        nextID += 1
        try write(.object(["jsonrpc": .string("2.0"), "id": .number(Decimal(nextID)), "method": .string(method), "params": .object(parameters)]))
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            while let newline = buffer.firstIndex(of: 10) {
                let line = Data(buffer[..<newline]); buffer.removeSubrange(...newline)
                if line.isEmpty { continue }
                let message = try JSONDecoder().decode(JSONValue.self, from: line)
                if message["id"]?.intValue == nextID {
                    if let error = message["error"] { throw BrokerError.message("Protocol error: \(error)") }
                    guard let result = message["result"] else { throw BrokerError.message("Missing MCP result") }
                    return result
                }
            }
            let fd = output.fileHandleForReading.fileDescriptor
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let remaining = max(1, Int32(deadline.timeIntervalSinceNow * 1000))
            guard Darwin.poll(&descriptor, 1, remaining) > 0 else { throw BrokerError.message("Timed out waiting for \(method)") }
            var chunk = [UInt8](repeating: 0, count: 65536)
            let count = Darwin.read(fd, &chunk, chunk.count)
            guard count > 0 else { throw BrokerError.message("MCP process closed its protocol stream") }
            buffer.append(contentsOf: chunk.prefix(count))
        }
        throw BrokerError.message("Timed out waiting for \(method)")
    }
    private func write(_ message: JSONValue) throws { var data = try JSONEncoder().encode(message); data.append(10); try input.fileHandleForWriting.write(contentsOf: data) }
    func close() {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
    }
}
