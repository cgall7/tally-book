import XCTest
import FinanceCore
@testable import TallyBookApp

@MainActor final class HistoricalSpendingTests: XCTestCase {
    func testAliasApprovalChangesOnlySelectedAccountAndPeriod() throws {
        let account = Account(id: "card", name: "Fixture card")
        let other = Account(id: "other", name: "Separate card")
        let state = FinanceState(accounts: [account, other], transactions: [
            .init(id: "exact", accountID: account.id, date: "2025-09-01", merchant: "Orchard Market", amount: 60),
            .init(id: "alias", accountID: account.id, date: "2025-09-10", merchant: "Orchard Mkt", amount: 20),
            .init(id: "ambiguous", accountID: account.id, date: "2025-09-11", merchant: "Orchard Cafe", amount: 50),
            .init(id: "wrong-account", accountID: other.id, date: "2025-09-12", merchant: "Orchard Mkt", amount: 30),
            .init(id: "wrong-month", accountID: account.id, date: "2025-10-13", merchant: "Orchard Mkt", amount: 20)
        ])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try VaultStore(url: folder.appendingPathComponent("ledger.db"), environmentID: "fixture",
                                   key: Data(repeating: 1, count: 32), initial: state)
        let exact = try HistoricalAskAnswer.calculate(merchant: "Orchard Market", start: "2025-09", end: "2025-10",
                                                       account: account, state: state, aliases: [])
        XCTAssertEqual(exact.transactionIDs, ["exact"])
        try store.approveHistoricalMerchantAlias(merchant: "Orchard Market", alias: "Orchard Mkt", accountID: account.id,
                                                  startMonth: "2025-09", endMonth: "2025-09")
        let expanded = try HistoricalAskAnswer.calculate(merchant: "Orchard Market", start: "2025-09", end: "2025-10",
            account: account, state: state, aliases: store.document.historicalMerchantAliases)
        XCTAssertEqual(expanded.transactionIDs, ["exact", "alias"])
        XCTAssertTrue(expanded.text.contains("Orchard Market: $40"))
        XCTAssertTrue(expanded.text.contains("Approved alias: Orchard Mkt · Fixture card · 2025-09 through 2025-09"))
    }

    func testCoveredZeroAndUnknownMonthsHaveDistinctAnswers() throws {
        let account = Account(id: "checking", name: "Fixture checking")
        let other = Account(id: "other", name: "Uncovered card")
        let state = FinanceState(accounts: [account, other], reconciliations: [
            .init(id: "september", accountID: account.id, date: "2025-09-30", statementBalance: 0,
                  ledgerBalance: 0, statementStartDate: "2025-09-01")
        ])
        let covered = try HistoricalAskAnswer.calculate(merchant: "Orchard Market", start: "2025-09", end: "2025-09",
                                                         account: account, state: state, aliases: [])
        XCTAssertTrue(covered.text.contains("Statement-backed monthly average for Orchard Market: $0"))
        XCTAssertEqual(covered.reconciliationIDs, ["september"])
        let partial = try HistoricalAskAnswer.calculate(merchant: "Orchard Market", start: "2025-08", end: "2025-09",
                                                         account: account, state: state, aliases: [])
        XCTAssertTrue(partial.text.contains("Monthly average unavailable"))
        XCTAssertTrue(partial.text.contains("2025-08 · No matching records observed"))
        XCTAssertTrue(partial.text.contains("2025-09 · $0 spending verified by statement coverage"))
        let uncovered = try HistoricalAskAnswer.calculate(merchant: "Orchard Market", start: "2025-09", end: "2025-09",
                                                           account: other, state: state, aliases: [])
        XCTAssertFalse(uncovered.text.contains("$0"))
        XCTAssertTrue(uncovered.reconciliationIDs.isEmpty)

        let ask = AskModel()
        ask.recordEgress = { _ in XCTFail("A local calculation should not create an egress record") }
        ask.showHistoricalCalculation(covered, title: "Monthly spending at Orchard Market", focus: .overview, environmentID: "fixture")
        let answer = try XCTUnwrap(ask.messages(.overview).last)
        XCTAssertTrue(answer.localCalculation)
        XCTAssertEqual(answer.environmentID, "fixture")
        XCTAssertEqual(answer.supportingReconciliationIDs, ["september"])
        XCTAssertEqual(ask.messages(.overview, environmentID: "fixture").count, 2)
        XCTAssertTrue(ask.messages(.overview, environmentID: "other-vault").isEmpty)
        XCTAssertTrue(ask.messages(.overview, environmentID: nil).isEmpty)
        XCTAssertTrue(answer.statementEvidenceIsCurrent(in: state))
        var changed = state
        changed.reconciliations[0].isStale = true
        XCTAssertFalse(answer.statementEvidenceIsCurrent(in: changed))
        changed.reconciliations = []
        XCTAssertFalse(answer.statementEvidenceIsCurrent(in: changed))
        changed = state
        changed.reconciliations.append(.init(id: "unrelated", accountID: other.id, date: "2025-09-30",
            statementBalance: 1, ledgerBalance: 0, statementStartDate: "2025-09-01"))
        XCTAssertTrue(answer.statementEvidenceIsCurrent(in: changed))
        changed.reconciliations.append(.init(id: "new-mismatch", accountID: account.id, date: "2025-09-30",
            statementBalance: 1, ledgerBalance: 0, statementStartDate: "2025-09-01"))
        XCTAssertFalse(answer.statementEvidenceIsCurrent(in: changed))
    }
}
