import XCTest
@testable import TallyBookApp
import FinanceCore
import LocalAI

@MainActor final class AskLoopTests: XCTestCase {
    private func model() -> AskModel {
        let m = AskModel()
        m.provider = .custom
        m.services = [LocalAIService(provider: .custom, baseURL: URL(string: "http://127.0.0.1:1234")!, models: ["test"], status: .ready, detail: "test")]
        m.model = "test"
        return m
    }
    private func call(_ name: String, _ args: String) throws -> LocalAIMessage {
        let object: [String: Any] = ["role": "assistant", "content": "", "tool_calls": [["id": "test", "type": "function", "function": ["name": name, "arguments": args]]]]
        return try JSONDecoder().decode(LocalAIMessage.self, from: JSONSerialization.data(withJSONObject: object))
    }
    private func finish(_ m: AskModel) async {
        for _ in 0..<1000 {
            if !m.isStreaming(.transactions) { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("Ask did not finish")
    }
    func testOlderMatchThroughProductionLoop() async throws {
        let m = model()
        var state = FinanceState(accounts: [Account(id: "card", name: "Hood Credit Card", kind: .creditCard)])
        state.transactions = (0..<100).map { Transaction(id: "new\($0)", accountID: "card", date: "2026-10-18", merchant: "Other", amount: 10, kind: .expense) }
        state.transactions.append(Transaction(id: "old", accountID: "card", date: "2026-09-18", merchant: "Kimberton Whole Foods", amount: Decimal(string: "6.07")!, kind: .expense))
        var count = 0
        m.completionOverride = { messages, _ in
            count += 1
            if count == 1 { return try self.call("get_supporting_transactions", "{\"merchant\":\"Kimberton Whole Foods\",\"start_month\":\"2026-09\",\"end_month\":\"2026-09\"}") }
            XCTAssertTrue(messages.contains { $0.role == .tool && $0.content.contains("6.07") })
            return LocalAIMessage(role: .assistant, content: "No transactions")
        }
        m.ask("September Kimberton", focus: .transactions, state: state, environmentName: "test", context: AskActionContext(execute: { _,_ in XCTFail("write"); return .null }, isValid: { true }))
        await finish(m)
        let answer = m.messages(.transactions).last!
        XCTAssertTrue(answer.text.contains("6.07"))
        XCTAssertTrue(answer.text.contains("Hood Credit Card"))
        XCTAssertFalse(answer.text.contains("No transactions"))
        XCTAssertTrue(answer.evidence.joined().contains("start_month"))
    }
    func testNoFailedAndUnrelatedTools() async throws {
        for mode in 0..<3 {
            let m = model(); var count = 0
            m.completionOverride = { _,_ in
                count += 1
                if mode == 1 { return try self.call("get_supporting_transactions", "{\"limit\":0}") }
                if mode == 2 && count == 1 { return try self.call("get_history_coverage", "{}") }
                return LocalAIMessage(role: .assistant, content: "No transactions")
            }
            m.ask("September Kimberton", focus: .transactions, state: FinanceState(), environmentName: "test", context: AskActionContext(execute: { _,_ in XCTFail("write"); return .null }, isValid: { true }))
            await finish(m)
            let answer = m.messages(.transactions).last!
            XCTAssertFalse(answer.text.contains("No transactions"))
            XCTAssertTrue(answer.error != nil || answer.text.contains("Inconclusive"))
        }
    }
    func testCancellationAndVaultSwitchDiscardPendingReply() async throws {
        for switchVault in [false, true] {
            let m = model(); var valid = true; var entered = false
            var executorCount = 0
            var egressCount = 0
            m.recordEgress = { _ in egressCount += 1 }
            var continuation: CheckedContinuation<LocalAIMessage, Never>?
            m.completionOverride = { _,_ in
                entered = true
                return await withCheckedContinuation { continuation = $0 }
            }
            m.ask("September Kimberton", focus: .transactions, state: FinanceState(), environmentName: "test", context: AskActionContext(execute: { _,_ in executorCount += 1; return .null }, isValid: { valid }))
            let pending = try XCTUnwrap(m.pendingTask(.transactions))
            while !entered { await Task.yield() }
            if switchVault { valid = false } else { m.stop(.transactions) }
            continuation?.resume(returning: try call("record_property_valuation", "{}"))
            await pending.value
            XCTAssertEqual(executorCount, 0)
            // Cancellation may record a stopped receipt for the still-valid initiating
            // vault; switching invalidates it and must publish no receipt.
            XCTAssertEqual(egressCount, switchVault ? 0 : 1)
            XCTAssertFalse(m.isStreaming(.transactions))
            XCTAssertEqual(m.messages(.transactions).last!.text, "Stopped.")
            XCTAssertFalse(m.messages(.transactions).last!.text.contains("Observed transaction"))
            XCTAssertTrue(m.messages(.transactions).last!.evidence.isEmpty)
        }
    }
}
