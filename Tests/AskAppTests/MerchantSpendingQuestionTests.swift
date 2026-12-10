import XCTest
import FinanceCore
@testable import TallyBookApp

@MainActor final class MerchantSpendingQuestionTests: XCTestCase {
    private let account = Account(id: "card", name: "Fixture card")
    private let day = "2026-12-09"
    private let question = "how much did i spend at kimberton last month"

    private func ask(_ question: String, state: FinanceState, model: AskModel, day: String = "2026-12-09",
                     focus: AskFocus = .overview, approvals: [HistoricalMerchantAlias] = []) async throws -> AskMessage {
        let context = AskActionContext(execute: { _, _ in XCTFail("Unexpected external action"); return .null },
                                       isValid: { true }, historicalMerchantAliases: approvals)
        model.completionOverride = { _, _ in XCTFail("Sent local question to a model"); throw CancellationError() }
        model.recordEgress = { _ in XCTFail("Unexpected egress") }
        XCTAssertTrue(model.ask(question, focus: focus, state: state, environmentName: "Fixture",
                                environmentID: "fixture", context: context, asOf: day))
        await model.pendingTask(focus)?.value
        let reply = try XCTUnwrap(model.messages(focus, environmentID: "fixture").last)
        XCTAssertTrue(reply.localCalculation)
        XCTAssertTrue(model.messages(focus, environmentID: "other").isEmpty)
        XCTAssertNil(reply.egressID)
        XCTAssertNil(reply.error)
        XCTAssertFalse(reply.isStreaming)
        return reply
    }

    func testPicturedQuestionWorksOfflineAcrossPagesAndBeyondRecentBrief() async throws {
        let first = Transaction(id: "purchase", accountID: account.id, date: "2026-11-01", merchant: "Kimberton Whole Foods", amount: Decimal(string: "47.83")!)
        var state = FinanceState(accounts: [account], transactions: [
            first,
            .init(id: "refund", accountID: account.id, date: "2026-11-30", merchant: "KIMBERTON WHOLE FOODS", amount: -8),
            .init(accountID: account.id, date: "2026-10-31", merchant: first.merchant, amount: 15),
            .init(accountID: account.id, date: "2026-11-04", merchant: first.merchant, amount: 800, kind: .income),
            .init(accountID: account.id, date: "2026-11-04", merchant: first.merchant, amount: 400, kind: .transfer),
            .init(accountID: account.id, date: "2026-11-05", merchant: first.merchant, amount: 20, status: .pending)
        ])
        state.transactions += (0..<120).map { _ in
            Transaction(accountID: account.id, date: "2026-12-01", merchant: "Other", amount: 3)
        }
        let model = AskModel()
        XCTAssertFalse(model.isReady)
        for focus in [AskFocus.overview, .transactions, .budget] {
            let reply = try await ask(question, state: state, model: model, focus: focus)
            XCTAssertTrue(reply.text.contains("$39.83"))
            XCTAssertTrue(reply.text.contains("$8 refunded"))
            XCTAssertTrue(reply.text.contains("November 2026"))
            XCTAssertTrue(reply.text.contains("2 posted transactions"))
            XCTAssertEqual(reply.supportingTransactionIDs, ["purchase", "refund"])
            XCTAssertTrue(reply.merchantChoices.isEmpty)
        }
    }

    func testAmbiguousShortNameOffersExactChoicesAndRetainsMonthAcrossRollover() async throws {
        let state = FinanceState(accounts: [account], transactions: [
            .init(id: "market", accountID: account.id, date: "2026-11-12", merchant: "Kimberton Market", amount: 14),
            .init(id: "cafe", accountID: account.id, date: "2026-11-18", merchant: "Kimberton Café", amount: 35)
        ])
        let model = AskModel()
        let reply = try await ask(question, state: state, model: model)
        XCTAssertEqual(Set(reply.merchantChoices.map(\.merchant)), ["Kimberton Market", "Kimberton Café"])
        XCTAssertTrue(reply.supportingTransactionIDs.isEmpty)
        XCTAssertFalse(reply.text.contains("$49"))
        let selected = try XCTUnwrap(reply.merchantChoices.first(where: { $0.merchant == "Kimberton Café" }))
        let context = AskActionContext(execute: { _, _ in XCTFail("Unexpected action"); return .null }, isValid: { true })
        model.chooseMerchant(selected, from: reply.id, focus: .overview, state: state, environmentID: "other", context: context)
        XCTAssertEqual(model.messages(.overview).count, 2)
        model.chooseMerchant(selected, from: reply.id, focus: .overview, state: state, environmentID: "fixture", context: context, asOf: "2027-01-01")
        await model.pendingTask(.overview)?.value
        let result = try XCTUnwrap(model.messages(.overview).last)
        XCTAssertEqual(model.messages(.overview).count, 2)
        XCTAssertEqual(result.supportingTransactionIDs, ["cafe"])
        XCTAssertTrue(result.text.contains("$35"))
        XCTAssertTrue(result.text.contains("November 2026"))
    }

    func testUnobservedMonthAndUnknownNameDoNotClaimZero() async throws {
        let state = FinanceState(accounts: [account], transactions: [
            .init(accountID: account.id, date: "2026-10-20", merchant: "Kimberton Whole Foods", amount: 16)
        ])
        let model = AskModel()
        for text in [question, "How much did I spend at Orchard Kitchen last month?"] {
            let reply = try await ask(text, state: state, model: model)
            XCTAssertFalse(reply.text.contains("$0"))
            XCTAssertTrue(reply.text.contains("import the statement"))
            XCTAssertTrue(reply.supportingTransactionIDs.isEmpty)
        }
    }

    func testRelativeAndExplicitMonthsAndUnsupportedScopes() {
        func month(_ text: String) -> String? {
            MerchantSpendingQuestion.parse(text, asOf: "2027-01-01")?.month
        }
        XCTAssertEqual(month(question), "2026-12")
        XCTAssertEqual(month("How much have we spent this month at Orchard Market?"), "2027-01")
        XCTAssertEqual(month("What did we spend in November at the Co-op?"), "2026-11")
        XCTAssertEqual(month("Show our spending at Café Central in Feb 2025."), "2025-02")
        XCTAssertNil(month("What did I spend at the Co-op in the last 30 days?"))
        XCTAssertNil(month("How much did I spend at the Co-op last month on my credit card?"))
        XCTAssertNil(month("How much did I spend at the Co-op on my card last month?"))
        XCTAssertNil(month("What was my average monthly spending at the Co-op?"))
    }

    func testNetRefundCurrenciesAndFutureDatedTransactions() async throws {
        let other = Account(id: "eur", name: "Euro card", currency: "EUR")
        let state = FinanceState(accounts: [account, other], transactions: [
            .init(id: "refund", accountID: account.id, date: day, merchant: "Orchard", amount: -8),
            .init(id: "eu", accountID: other.id, date: day, merchant: "Orchard", amount: 20),
            .init(id: "future", accountID: account.id, date: "2026-12-10", merchant: "Orchard", amount: 95)
        ])
        let reply = try await ask("How much have I spent at Orchard this month?", state: state, model: AskModel())
        XCTAssertTrue(reply.text.contains("USD"))
        XCTAssertTrue(reply.text.contains("$8 net refund"))
        XCTAssertTrue(reply.text.contains("EUR"))
        XCTAssertEqual(Set(reply.supportingTransactionIDs), ["refund", "eu"])
        XCTAssertFalse(reply.text.contains("$12"))
    }

    func testApprovedDescriptorIsLimitedToItsAccountAndPeriod() async throws {
        let second = Account(id: "second", name: "Second fixture card")
        let state = FinanceState(accounts: [account, second], transactions: [
            .init(id: "canonical", accountID: account.id, date: "2026-10-05", merchant: "Orchard Market", amount: 17),
            .init(id: "approved", accountID: account.id, date: "2026-11-03", merchant: "ORCH MKT", amount: 19),
            .init(id: "other-card", accountID: second.id, date: "2026-11-06", merchant: "ORCH MKT", amount: 61),
            .init(id: "after-approval", accountID: account.id, date: day, merchant: "ORCH MKT", amount: 31)
        ])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try VaultStore(url: directory.appendingPathComponent("fixture.db"), environmentID: "fixture",
                                   key: Data(repeating: 3, count: 32), initial: state)
        try store.approveHistoricalMerchantAlias(merchant: "Orchard Market", alias: "ORCH MKT", accountID: account.id,
                                                 startMonth: "2026-11", endMonth: "2026-11")
        let aliases = store.document.historicalMerchantAliases
        let model = AskModel()
        let reply = try await ask("What did I spend at Orchard Market last month?", state: state, model: model, approvals: aliases)
        XCTAssertEqual(reply.supportingTransactionIDs, ["approved"])
        XCTAssertEqual(reply.historicalAliasApprovalIDs, aliases.map(\.id))
        XCTAssertTrue(reply.text.contains("$19"))
        let next = try await ask("What did I spend at Orchard Market this month?", state: state, model: model, approvals: aliases)
        XCTAssertTrue(next.supportingTransactionIDs.isEmpty)
        XCTAssertTrue(next.historicalAliasApprovalIDs.isEmpty)
    }

    func testEvidenceCapDoesNotCapTotal() async throws {
        let state = FinanceState(accounts: [account], transactions: (0..<105).map { n in
            Transaction(id: "row-\(n)", accountID: account.id, date: "2026-11-10", merchant: "Kimberton", amount: 2)
        })
        let reply = try await ask(question, state: state, model: AskModel())
        XCTAssertTrue(reply.text.contains("$210"))
        XCTAssertTrue(reply.text.contains("105 posted transactions"))
        XCTAssertEqual(reply.supportingTransactionIDs.count, 100)
    }

    func testLocalQueryCannotPublishAfterLockOrReplaceLaterTurn() async throws {
        let model = AskModel()
        let state = FinanceState(accounts: [account], transactions: [
            .init(accountID: account.id, date: "2026-11-01", merchant: "Kimberton", amount: 4)
        ])
        var valid = true
        let context = AskActionContext(execute: { _, _ in XCTFail("Unexpected action"); return .null }, isValid: { valid })
        model.ask(question, focus: .overview, state: state, environmentName: "Fixture", environmentID: "old", context: context, asOf: day)
        let old = try XCTUnwrap(model.pendingTask(.overview))
        valid = false
        model.clearAll()
        let result = try await ask(question, state: state, model: model)
        await old.value
        XCTAssertTrue(model.messages(.overview, environmentID: "old").isEmpty)
        XCTAssertTrue(result.text.contains("$4"))
        XCTAssertEqual(model.messages(.overview).count, 2)
    }
}
