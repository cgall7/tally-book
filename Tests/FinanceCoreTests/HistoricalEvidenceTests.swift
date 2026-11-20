import XCTest
@testable import FinanceCore

final class HistoricalEvidenceTests: XCTestCase {
    private let arguments: [String: JSONValue] = [
        "merchant": .string("Orchard Market"), "start_month": .string("2025-08"), "end_month": .string("2025-09")
    ]

    func testAliasApprovalPersistsAndScopesBothTotalsAndEvidence() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("vault.db")
        let key = Data(repeating: 42, count: 32)
        let state = FinanceState(accounts: [.init(id: "checking", name: "Checking"), .init(id: "card", name: "Card")],
            transactions: [
                .init(id: "exact", accountID: "checking", date: "2025-09-10", merchant: "Orchard Market", amount: 100),
                .init(id: "approved", accountID: "checking", date: "2025-09-12", merchant: "Orchard Mkt", amount: 30),
                .init(id: "wrong_month", accountID: "checking", date: "2025-08-12", merchant: "Orchard Mkt", amount: 40),
                .init(id: "wrong_account", accountID: "card", date: "2025-09-12", merchant: "Orchard Mkt", amount: 50),
                .init(id: "other", accountID: "checking", date: "2025-09-14", merchant: "Orchard Cafe", amount: 90)
            ])
        do {
            let store = try VaultStore(url: url, environmentID: "fixture", key: key, initial: state)
            XCTAssertTrue(store.document.historicalMerchantAliases.isEmpty)
            for _ in 0..<2 {
                try store.approveHistoricalMerchantAlias(merchant: "Orchard Market", alias: "Orchard Mkt",
                                                         accountID: "checking", startMonth: "2025-09", endMonth: "2025-09")
            }
            XCTAssertThrowsError(try store.approveHistoricalMerchantAlias(
                merchant: "Orchard Cafe", alias: "Orchard Mkt", accountID: "checking",
                startMonth: "2025-09", endMonth: "2025-10"))
        }
        let store = try VaultStore(url: url, environmentID: "fixture", key: key)
        let approvals = store.document.historicalMerchantAliases
        XCTAssertEqual(approvals.count, 1)
        XCTAssertNotNil(FinanceDate.timestampDate(approvals.first?.approvedAt))
        let exact = try HistoricalQueries.execute(tool: "get_monthly_spending", arguments: arguments, state: state)
        XCTAssertEqual(exact["net"]?.stringValue, "100")
        let result = try HistoricalQueries.execute(tool: "get_monthly_spending", arguments: arguments,
                                                    state: state, accountID: "checking", approvedAliases: approvals)
        XCTAssertEqual(result["net"]?.stringValue, "130")
        XCTAssertEqual(result["merchant_match"]?.stringValue, "approved_aliases")
        XCTAssertEqual(result["applied_aliases"]?.arrayValue?.first?["id"]?.stringValue, approvals.first?.id)
        let page = try HistoricalQueries.execute(tool: "get_supporting_transactions", arguments: arguments,
                                                  state: state, accountID: "checking", approvedAliases: approvals)
        XCTAssertEqual(page["transactions"]?.arrayValue?.compactMap { $0["id"]?.stringValue }, ["exact", "approved"])
        let other = try HistoricalQueries.execute(tool: "get_monthly_spending", arguments: arguments,
                                                   state: state, accountID: "card", approvedAliases: approvals)
        XCTAssertEqual(other["net"]?.stringValue, "0")
        XCTAssertEqual(other["merchant_match"]?.stringValue, "exact")
    }

    func testRevocationRemovesOnlyTheSelectedApprovalAfterReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("vault.db")
        let key = Data(repeating: 42, count: 32)
        let state = FinanceState(accounts: [.init(id: "checking", name: "Checking")], transactions: [
            .init(accountID: "checking", date: "2025-08-10", merchant: "Orchard Mkt", amount: 20),
            .init(accountID: "checking", date: "2025-09-10", merchant: "Orchard Mkt", amount: 30),
            .init(accountID: "checking", date: "2025-09-10", merchant: "Orchard Market", amount: 100)
        ])
        do {
            let store = try VaultStore(url: url, environmentID: "fixture", key: key, initial: state)
            for month in ["2025-08", "2025-09"] {
                try store.approveHistoricalMerchantAlias(merchant: "Orchard Market", alias: "Orchard Mkt",
                                                         accountID: "checking", startMonth: month, endMonth: month)
            }
            let id = try XCTUnwrap(store.document.historicalMerchantAliases.last?.id)
            try store.revokeHistoricalMerchantAlias(id: id)
            try store.revokeHistoricalMerchantAlias(id: id)
        }
        let store = try VaultStore(url: url, environmentID: "fixture", key: key)
        let approvals = store.document.historicalMerchantAliases
        XCTAssertEqual(approvals.map(\.startMonth), ["2025-08"])
        let result = try HistoricalQueries.execute(tool: "get_monthly_spending", arguments: arguments,
                                                    state: state, accountID: "checking", approvedAliases: approvals)
        XCTAssertEqual(result["net"]?.stringValue, "120")
    }

    func testZeroRequiresCompleteStatementEvidenceForSelectedAccountAndMonth() throws {
        let checking = Account(id: "checking", name: "Checking")
        let card = Account(id: "card", name: "Card")
        var state = FinanceState(accounts: [checking, card], reconciliations: [
            .init(id: "first", accountID: checking.id, date: "2025-09-15", statementBalance: 0,
                  ledgerBalance: 0, statementStartDate: "2025-09-01"),
            .init(id: "second", accountID: checking.id, date: "2025-10-10", statementBalance: 0,
                  ledgerBalance: 0, statementStartDate: "2025-09-16")
        ])
        func rows(_ accountID: String?) throws -> [JSONValue] {
            let result = try HistoricalQueries.execute(tool: "get_monthly_spending", arguments: arguments,
                                                        state: state, accountID: accountID)
            return try XCTUnwrap(result["months"]?.arrayValue)
        }
        let covered = try rows(checking.id)
        XCTAssertEqual(covered[0]["statement_backed_zero"], .bool(false))
        XCTAssertEqual(covered[1]["statement_backed_zero"], .bool(true))
        XCTAssertEqual(covered[1]["statement_reconciliation_ids"]?.arrayValue, [.string("first"), .string("second")])
        for accountID in [nil, card.id] {
            XCTAssertEqual(try rows(accountID)[1]["statement_backed_zero"], .bool(false))
        }
        state.reconciliations[0].isStale = true
        XCTAssertEqual(try rows(checking.id)[1]["statement_backed_zero"], .bool(false))
    }
}
