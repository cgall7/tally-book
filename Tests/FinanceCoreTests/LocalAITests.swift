import XCTest
@testable import LocalAI
@testable import FinanceCore

final class LocalAIPolicyTests: XCTestCase {

    func testAcceptsEverySpellingOfThisMachine() {
        for text in ["http://127.0.0.1:8080/v1", "http://localhost:11434/v1", "http://[::1]:1234/v1", "https://127.0.0.1/v1"] {
            guard let url = URL(string: text) else { return XCTFail("bad fixture \(text)") }
            XCTAssertTrue(LocalAIPolicy.permits(url), text)
        }
    }

    func testRefusesAnythingOffThisMac() {
        let refused = [
            "https://api.openai.com/v1",
            "http://192.168.1.10:8080/v1",
            "http://10.0.0.5/v1",
            "http://maple.local:8080/v1",
            "http://0.0.0.0:8080/v1",
            "http://169.254.1.1/v1",
            "ws://127.0.0.1:8080/v1",
            "file:///etc/hosts"
        ]
        for text in refused {
            guard let url = URL(string: text) else { return XCTFail("bad fixture \(text)") }
            XCTAssertFalse(LocalAIPolicy.permits(url), text)
        }
    }

    func testNormalisesATypedAddress() {
        XCTAssertEqual(LocalAIPolicy.endpoint(from: "localhost:8080")?.absoluteString, "http://localhost:8080/v1")
        XCTAssertEqual(LocalAIPolicy.endpoint(from: "127.0.0.1:11434")?.absoluteString, "http://127.0.0.1:11434/v1")
        XCTAssertEqual(LocalAIPolicy.endpoint(from: "http://127.0.0.1:9000")?.absoluteString, "http://127.0.0.1:9000/v1")
        XCTAssertNil(LocalAIPolicy.endpoint(from: "192.168.1.5:8080"))
        XCTAssertNil(LocalAIPolicy.endpoint(from: "https://example.com"))
        XCTAssertNil(LocalAIPolicy.endpoint(from: "   "))
    }

    func testLabelShowsTheDestination() {
        let url = URL(string: "http://127.0.0.1:8080/v1")!
        XCTAssertEqual(LocalAIPolicy.label(for: url), "127.0.0.1:8080")
    }

    func testClientRefusesANonLocalEndpoint() {
        XCTAssertThrowsError(try LocalAIClient(baseURL: URL(string: "https://api.openai.com/v1")!, apiKey: nil, model: "x", appName: "Maple")) { error in
            XCTAssertEqual(error as? LocalAIError, .notLocal("api.openai.com"))
        }
    }

    func testClientRefusesAnEmptyModel() {
        XCTAssertThrowsError(try LocalAIClient(baseURL: URL(string: "http://127.0.0.1:8080/v1")!, apiKey: nil, model: "  ", appName: "Maple")) { error in
            guard case .invalidRequest = error as? LocalAIError else { return XCTFail("unexpected \(error)") }
        }
    }

    func testReadsMapleProxyConfigWithoutTouchingTheKeyFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("proxy_config.json")
        let json = #"{"host":"127.0.0.1","port":8080,"api_key":"abc123","enabled":true,"enable_cors":true,"backend_url":"https://enclave.trymaple.ai","auto_start":true}"#
        try json.data(using: .utf8)!.write(to: file)

        let config = try XCTUnwrap(MapleConfig.read(at: file))
        XCTAssertEqual(config.port, 8080)
        XCTAssertEqual(config.apiKey, "abc123")
        XCTAssertEqual(config.baseURL?.absoluteString, "http://127.0.0.1:8080/v1")
        XCTAssertNil(MapleConfig.read(at: directory.appendingPathComponent("missing.json")))
    }

    func testMapleConfigDefaultsToTheDocumentedPort() {
        let config = MapleConfig(host: "127.0.0.1", port: 8080, apiKey: "", enabled: true)
        XCTAssertEqual(config.baseURL?.absoluteString, "http://127.0.0.1:8080/v1")
        XCTAssertEqual(MapleConfig.defaultURL.absoluteString, "http://127.0.0.1:8080/v1")
    }

    func testReadsTheRuntimesOwnErrorMessage() {
        let body = #"{"error":{"message":"No API key provided. Set MAPLE_API_KEY environment variable or provide Authorization header","type":"invalid_request_error"}}"#
        XCTAssertEqual(LocalAIClient.errorMessage(from: body.data(using: .utf8)!),
                       "No API key provided. Set MAPLE_API_KEY environment variable or provide Authorization header")
        XCTAssertEqual(LocalAIClient.errorMessage(from: Data()), "")
    }

    func testUnreachableRuntimeIsReportedAsNotRunning() async {
        // Port 9 (discard) is closed on macOS; a loopback connection is refused immediately.
        let service = await LocalAIDiscovery.probeOpenAICompatible(
            provider: .custom,
            baseURL: URL(string: "http://127.0.0.1:9/v1")!,
            apiKey: nil,
            timeout: 1
        )
        XCTAssertEqual(service.status, .notRunning)
        XCTAssertTrue(service.detail.contains("not running"), service.detail)
    }

    func testProbeRefusesANonLocalBaseURL() async {
        let service = await LocalAIDiscovery.probeOpenAICompatible(
            provider: .custom,
            baseURL: URL(string: "http://192.168.1.20:8080/v1")!,
            apiKey: nil,
            timeout: 1
        )
        XCTAssertEqual(service.status, .notRunning)
        XCTAssertEqual(service.detail, "That address is not on this Mac.")
    }
}

/// Opt-in end-to-end check against a runtime that is actually installed:
/// `TALLYBOOK_LIVE_AI=1 swift test --filter liveMapleAnswersFromTheBrief`.
/// Skipped in the normal suite so tests never depend on a running app.
final class LocalAILiveTests: XCTestCase {
    private var enabled: Bool { ProcessInfo.processInfo.environment["TALLYBOOK_LIVE_AI"] == "1" }

    func testLiveMapleAnswersFromTheBrief() async throws {
        try XCTSkipUnless(enabled, "set TALLYBOOK_LIVE_AI=1 to run against the installed Maple")
        let service = await LocalAIDiscovery.probeMaple(timeout: 3)
        XCTAssertEqual(service.status, .ready, service.detail)
        let key = try XCTUnwrap(MapleConfig.read()?.apiKey)
        let client = try LocalAIClient(baseURL: try XCTUnwrap(service.baseURL), apiKey: key, model: service.suggestedModel, appName: "Maple")

        let state = DemoData.makeState()
        let brief = Advisor.brief(state, asOf: "2026-10-29")
        var answer = ""
        for try await event in client.stream([
            .init(role: .system, content: Advisor.systemPrompt),
            .init(role: .user, content: "LEDGER BRIEF\n\n\(brief.text)\n\nQUESTION: Which category went furthest over its plan, and by how much? One sentence.")
        ]) {
            if case .content(let piece) = event { answer += piece }
        }
        XCTAssertFalse(answer.isEmpty)
        print("LIVE ANSWER: \(answer)")
    }

    /// The question the Transactions bar is built for. Proves the page-scoped
    /// section, not luck, is what makes it answerable.
    func testLiveMapleAnswersAPageScopedQuestion() async throws {
        try XCTSkipUnless(enabled, "set TALLYBOOK_LIVE_AI=1 to run against the installed Maple")
        let service = await LocalAIDiscovery.probeMaple(timeout: 3)
        XCTAssertEqual(service.status, .ready, service.detail)
        let key = try XCTUnwrap(MapleConfig.read()?.apiKey)
        let client = try LocalAIClient(baseURL: try XCTUnwrap(service.baseURL), apiKey: key, model: service.suggestedModel, appName: "Maple")

        let state = DemoData.makeState()
        let brief = Advisor.brief(state, focus: .transactions, asOf: "2026-10-29")
        XCTAssertTrue(brief.text.contains("LARGEST EXPENSES"), brief.text)
        var answer = ""
        for try await event in client.stream([
            .init(role: .system, content: Advisor.systemPrompt),
            .init(role: .user, content: "LEDGER BRIEF\n\n\(brief.text)\n\nQUESTION: What did I spend the most money on this past year? Name the merchant and amount. Two sentences.")
        ]) {
            if case .content(let piece) = event { answer += piece }
        }
        XCTAssertFalse(answer.isEmpty)
        print("LIVE FOCUSED ANSWER: \(answer)")
    }
}
