import XCTest
@testable import TallyBookApp
import FinanceCore
import LocalAI

@MainActor final class AskLoopTests: XCTestCase {
    func testRevokedAliasInvalidatesOnlyDependentHistoricalAnswers() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let account = Account(id: "checking", name: "Checking")
        let state = FinanceState(accounts: [account], transactions: [
            .init(accountID: account.id, date: "2025-09-12", merchant: "Orchard Mkt", amount: 30),
            .init(accountID: account.id, date: "2025-09-10", merchant: "Orchard Market", amount: 100)
        ])
        let store = try VaultStore(url: directory.appendingPathComponent("vault.db"), environmentID: "alias-vault",
                                   key: Data(repeating: 42, count: 32), initial: state)
        try store.approveHistoricalMerchantAlias(merchant: "Orchard Market", alias: "Orchard Mkt",
                                                 accountID: account.id, startMonth: "2025-09", endMonth: "2025-09")
        let approval = try XCTUnwrap(store.document.historicalMerchantAliases.first)
        let calculation = try HistoricalAskAnswer.calculate(merchant: "Orchard Market", start: "2025-09",
            end: "2025-09", account: account, state: state, aliases: store.document.historicalMerchantAliases)
        XCTAssertEqual(calculation.approvalIDs, [approval.id])
        var dependent = AskMessage(role: .answer)
        dependent.environmentID = store.environmentID
        dependent.historicalAliasApprovalIDs = calculation.approvalIDs
        let exact = AskMessage(role: .answer)
        XCTAssertTrue(dependent.aliasApprovalsAreCurrent(in: store.document))
        try store.revokeHistoricalMerchantAlias(id: approval.id)
        XCTAssertFalse(dependent.aliasApprovalsAreCurrent(in: store.document))
        XCTAssertTrue(exact.aliasApprovalsAreCurrent(in: store.document))
    }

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
    private func finish(_ m: AskModel, focus: AskFocus = .transactions) async {
        for _ in 0..<1000 {
            if !m.isStreaming(focus) { return }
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
    func testScopedAverageFromEachPageUsesPostedRecordsAndNavigableIDs() async throws {
        var state = FinanceState(accounts: [Account(id: "card", name: "Fixture card", kind: .creditCard)])
        state.transactions = (0..<101).map {
            Transaction(id: "new-\($0)", accountID: "card", date: "2026-11-01", merchant: "Other", amount: 1)
        } + [
            Transaction(id: "purchase", accountID: "card", date: "2026-09-02", merchant: "Orchard Market", amount: 60),
            Transaction(id: "refund", accountID: "card", date: "2026-09-15", merchant: "Orchard Market", amount: -10),
            Transaction(id: "october", accountID: "card", date: "2026-10-05", merchant: "Orchard Market", amount: 100),
            Transaction(id: "pending", accountID: "card", date: "2026-10-06", merchant: "Orchard Market", amount: 20, status: .pending)
        ]
        let question = "What was my average monthly spending at Orchard Market from September through October 2026?"
        let arguments = #"{"merchant":"Orchard Market","start_month":"2026-09","end_month":"2026-10"}"#
        var answers: [String] = []
        for focus in [AskFocus.overview, .budget, .transactions] {
            let m = model()
            m.completionOverride = { messages, _ in
                if !messages.contains(where: { $0.role == .tool }) {
                    return try self.call("get_monthly_spending", arguments)
                }
                return LocalAIMessage(role: .assistant, content: "There were no transactions.")
            }
            m.ask(question, focus: focus, state: state, environmentName: "fixture", environmentID: "alpha",
                  context: AskActionContext(execute: { _,_ in XCTFail("Unexpected action"); return .null }, isValid: { true }))
            await finish(m, focus: focus)
            let answer = try XCTUnwrap(m.messages(focus).last)
            XCTAssertNil(answer.error)
            XCTAssertTrue(answer.text.contains("Orchard Market: $75"))
            XCTAssertTrue(answer.text.contains("2 calendar months"))
            XCTAssertTrue(answer.text.contains("Refunds $10 · Net $150"))
            XCTAssertTrue(answer.text.contains("2026-09 · $60 gross · $10 refunds · $50 net"))
            XCTAssertTrue(answer.text.contains("Statement completeness is unknown"))
            XCTAssertEqual(answer.supportingTransactionIDs, ["purchase", "refund", "october"])
            XCTAssertEqual(answer.environmentID, "alpha")
            answers.append(answer.text)
        }
        XCTAssertEqual(Set(answers).count, 1)
    }

    func testUnrelatedAggregateDoesNotBecomeTheAnswer() async throws {
        let m = model()
        var state = FinanceState(accounts: [Account(id: "card", name: "Fixture card", kind: .creditCard)])
        state.transactions = [Transaction(accountID: "card", date: "2026-09-01", merchant: "Orchard Cafe", amount: 100)]
        m.completionOverride = { messages, _ in
            if !messages.contains(where: { $0.role == .tool }) {
                return try self.call("get_monthly_spending", #"{"merchant":"Orchard Cafe","start_month":"2026-09","end_month":"2026-10"}"#)
            }
            return LocalAIMessage(role: .assistant, content: "Your average is $50.")
        }
        m.ask("What was my average monthly spending at Orchard Market from September to October 2026?",
              focus: .transactions, state: state, environmentName: "fixture",
              context: AskActionContext(execute: { _,_ in XCTFail("Unexpected action"); return .null }, isValid: { true }))
        await finish(m)
        let answer = try XCTUnwrap(m.messages(.transactions).last)
        XCTAssertTrue(answer.text.contains("couldn’t verify a monthly average"))
        XCTAssertFalse(answer.text.contains("$50"))
        XCTAssertTrue(answer.supportingTransactionIDs.isEmpty)
    }

    func testNoncontiguousMonthsDoNotBecomeARange() throws {
        let state = FinanceState(
            accounts: [Account(id: "card", name: "Fixture card", kind: .creditCard)],
            transactions: [Transaction(accountID: "card", date: "2026-10-01", merchant: "Orchard Market", amount: 60)]
        )
        let args: [String: JSONValue] = ["merchant": .string("Orchard Market"), "start_month": .string("2026-09"), "end_month": .string("2026-11")]
        let result = try HistoricalQueries.execute(tool: "get_monthly_spending", arguments: args, state: state)
        let question = "What was my average monthly spending at Orchard Market in September and November 2026?"
        XCTAssertNil(try HistoricalAskAnswer(question: question, arguments: args, result: result, state: state))
    }

    func testGenericWordsDoNotIdentifyALedgerMerchant() throws {
        let state = FinanceState(
            accounts: [Account(id: "card", name: "Fixture card", kind: .creditCard)],
            transactions: [Transaction(accountID: "card", date: "2026-10-01", merchant: "Spending", amount: 22)]
        )
        let args: [String: JSONValue] = ["merchant": .string("Spending"), "start_month": .string("2026-09"), "end_month": .string("2026-10")]
        let result = try HistoricalQueries.execute(tool: "get_monthly_spending", arguments: args, state: state)
        let general = "What was my average monthly spending from September through October 2026?"
        XCTAssertNil(try HistoricalAskAnswer(question: general, arguments: args, result: result, state: state))
        let scoped = "What was my average monthly spending at Spending from September through October 2026?"
        XCTAssertNotNil(try HistoricalAskAnswer(question: scoped, arguments: args, result: result, state: state))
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
            XCTAssertTrue(answer.error != nil || answer.text.contains("couldn’t verify an answer"))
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
