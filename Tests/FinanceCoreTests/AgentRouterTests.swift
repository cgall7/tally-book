import XCTest
@testable import FinanceCore

final class AgentRouterTests: XCTestCase {
    private var temporaryDirectories: [URL] = []
    private let token = "test-only-profile-token-1234567890123456"
    override func tearDownWithError() throws { for url in temporaryDirectories { try? FileManager.default.removeItem(at: url) }; temporaryDirectories = [] }

    private func store(readOnly: Bool = false, accountIDs: [String] = []) throws -> VaultStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hearth-agent-tests-" + UUID().uuidString)
        temporaryDirectories.append(directory)
        let state = FinanceState(accounts: [Account(id: "a", name: "Checking", openingBalance: 1000), Account(id: "b", name: "Private savings", kind: .savings, openingBalance: 2000)], categories: [Category(id: "food", name: "Food"), Category(id: "other", name: "Other")], transactions: [Transaction(id: "t", accountID: "a", date: "2026-10-01", merchant: "Cafe", amount: 10, categoryID: "food"), Transaction(id: "private", accountID: "b", date: "2026-10-01", merchant: "Private merchant", amount: 20, categoryID: "other")])
        let store = try VaultStore(url: directory.appendingPathComponent("vault.sqlite"), environmentID: "env", key: Data(repeating: 7, count: 32), initial: state)
        try store.replaceMetadata { $0.grants = [AgentGrant(id: "agent", name: "Test agent", token: token, readOnly: readOnly, accountIDs: accountIDs, maxBatch: 2)] }
        return store
    }

    private func request(_ tool: String, arguments: [String: JSONValue] = [:], environmentID: String = "env") -> BrokerRequest {
        var values = arguments; values["environment_id"] = .string(environmentID)
        return BrokerRequest(token: token, environmentID: environmentID, tool: tool, arguments: values)
    }

    private func updateArgs(key: String = "edit-1", revision: Int = 1, amount: String = "12.50") -> [String: JSONValue] {
        ["transaction_id": .string("t"), "expected_revision": .number(Decimal(revision)), "amount": .string(amount), "idempotency_key": .string(key)]
    }

    func testRetryOccursBeforeExpectedRevisionValidation() throws {
        let store = try store(); let router = AgentRouter(); let req = request("update_transaction", arguments: updateArgs())
        let first = router.handle(req, store: store, environmentName: "Latrell")
        XCTAssertTrue(first.success, first.error ?? "")
        XCTAssertEqual(store.document.state.transactions[0].revision, 2)
        let revision = store.document.revision
        let second = router.handle(req, store: store, environmentName: "Latrell")
        XCTAssertTrue(second.success, second.error ?? "")
        XCTAssertEqual(first.result, second.result)
        XCTAssertEqual(store.document.revision, revision)
        XCTAssertEqual(store.document.state.transactions[0].amount, Decimal(string: "12.50"))
    }

    func testFingerprintIsIndependentOfDictionaryInsertionOrder() throws {
        let store = try store(); let router = AgentRouter()
        let args = updateArgs()
        let first = router.handle(request("update_transaction", arguments: args), store: store, environmentName: "Latrell")
        let reordered = Dictionary(uniqueKeysWithValues: args.sorted { $0.key > $1.key })
        let second = router.handle(request("update_transaction", arguments: reordered), store: store, environmentName: "Latrell")
        XCTAssertTrue(second.success, second.error ?? "")
        XCTAssertEqual(first.result, second.result)
    }

    func testReusedKeyWithDifferentPayloadIsRejected() throws {
        let store = try store(); let router = AgentRouter()
        XCTAssertTrue(router.handle(request("update_transaction", arguments: updateArgs()), store: store, environmentName: "Latrell").success)
        let second = router.handle(request("update_transaction", arguments: updateArgs(revision: 2, amount: "999")), store: store, environmentName: "Latrell")
        XCTAssertFalse(second.success)
        XCTAssertEqual(second.error, "IDEMPOTENCY_CONFLICT")
        XCTAssertEqual(store.document.state.transactions[0].amount, Decimal(string: "12.50"))
    }

    func testRevocationBlocksReceiptReplay() throws {
        let store = try store(); let router = AgentRouter(); let req = request("update_transaction", arguments: updateArgs())
        XCTAssertTrue(router.handle(req, store: store, environmentName: "Latrell").success)
        try store.replaceMetadata { $0.grants[0].isRevoked = true }
        XCTAssertEqual(router.handle(req, store: store, environmentName: "Latrell").error, "ACCESS_DENIED")
    }

    func testReadOnlyCannotWriteAndWrongEnvironmentCannotRead() throws {
        let store = try store(readOnly: true); let router = AgentRouter(); let before = store.document.revision
        XCTAssertFalse(router.handle(request("update_transaction", arguments: updateArgs()), store: store, environmentName: "Latrell").success)
        XCTAssertEqual(router.handle(request("get_overview", environmentID: "wife"), store: store, environmentName: "Latrell").error, "ENVIRONMENT_MISMATCH")
        XCTAssertEqual(store.document.revision, before)
    }

    func testVersionConflictDoesNotOverwrite() throws {
        let store = try store(); let router = AgentRouter()
        XCTAssertTrue(router.handle(request("update_transaction", arguments: updateArgs()), store: store, environmentName: "Latrell").success)
        let stale = router.handle(request("update_transaction", arguments: updateArgs(key: "other-change", amount: "99")), store: store, environmentName: "Latrell")
        XCTAssertFalse(stale.success)
        XCTAssertTrue(stale.error?.contains("VERSION_CONFLICT") == true)
        XCTAssertEqual(store.document.state.transactions[0].amount, Decimal(string: "12.50"))
    }

    func testDryRunDoesNotCreateReceiptOrChangeState() throws {
        let store = try store(); let router = AgentRouter(); var args = updateArgs(); args["dry_run"] = .bool(true)
        let before = store.document.state
        XCTAssertTrue(router.handle(request("update_transaction", arguments: args), store: store, environmentName: "Latrell").success)
        XCTAssertEqual(store.document.state, before)
        XCTAssertTrue(store.document.receipts.isEmpty)
    }

    func testFailedBulkMutationLeavesAllRecordsUnchanged() throws {
        let store = try store(); let router = AgentRouter(); let before = store.document.state
        let response = router.handle(request("categorize_transactions", arguments: ["transaction_ids": .array([.string("t"), .string("missing")]), "category_id": .string("other"), "expected_revisions": .object(["t": .number(1), "missing": .number(1)]), "idempotency_key": .string("bulk")]), store: store, environmentName: "Latrell")
        XCTAssertFalse(response.success)
        XCTAssertEqual(store.document.state, before)
    }

    func testAccountRestrictedSearchDoesNotExposeOtherRecords() throws {
        let store = try store(accountIDs: ["a"]); let router = AgentRouter()
        let result = router.handle(request("search_transactions"), store: store, environmentName: "Latrell")
        XCTAssertTrue(result.success)
        let json = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        XCTAssertTrue(json.contains("Cafe"))
        XCTAssertFalse(json.contains("Private merchant"))
        XCTAssertFalse(router.handle(request("get_budget", arguments: ["month": .string("2026-10")]), store: store, environmentName: "Latrell").success)
    }

    func testRestrictedOverviewPreservesTransferBalanceWithoutCounterparty() throws {
        let store = try store(accountIDs: ["a"]); let router = AgentRouter()
        try store.mutate(label: "Transfer") { $0.transactions.append(Transaction(accountID: "a", date: "2026-10-03", merchant: "Transfer", amount: 100, kind: .transfer, destinationAccountID: "b")) }
        let response = router.handle(request("get_overview", arguments: ["month": .string("2026-10")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(response.success)
        XCTAssertEqual(response.result?["data"]?["cash"]?.stringValue, "890")
        let text = String(decoding: try JSONEncoder().encode(response), as: UTF8.self)
        XCTAssertFalse(text.contains("Private savings"))
    }

    func testUndoIsIdempotentAndOnlyUndoesOwnChange() throws {
        let store = try store(); let router = AgentRouter()
        let result = router.handle(request("update_transaction", arguments: updateArgs()), store: store, environmentName: "Latrell")
        let changeID = try XCTUnwrap(result.result?["data"]?["changeID"]?.stringValue)
        let undo = request("undo_change", arguments: ["change_id": .string(changeID), "idempotency_key": .string("undo-1")])
        let first = router.handle(undo, store: store, environmentName: "Latrell")
        XCTAssertTrue(first.success, first.error ?? "")
        let second = router.handle(undo, store: store, environmentName: "Latrell")
        XCTAssertTrue(second.success, second.error ?? "")
        XCTAssertEqual(first.result, second.result)
        XCTAssertEqual(store.document.state.transactions.first { $0.id == "t" }?.amount, 10)
        let own = try store.mutate(label: "User edit") { $0.transactions[0].amount = 11 }
        XCTAssertFalse(router.handle(request("undo_change", arguments: ["change_id": .string(own.changeID), "idempotency_key": .string("undo-user")]), store: store, environmentName: "Latrell").success)
    }

    func testMalformedDecimalIsRejectedInsteadOfPartiallyParsed() throws {
        let store = try store(); let router = AgentRouter()
        let response = router.handle(request("update_transaction", arguments: updateArgs(amount: "12.50ignored")), store: store, environmentName: "Latrell")
        XCTAssertFalse(response.success)
        XCTAssertEqual(store.document.state.transactions.first { $0.id == "t" }?.amount, 10)
    }
    func testCategoryRuleAndGoalToolsPersistWithVersionChecks() throws {
        let store = try store(); let router = AgentRouter()
        let created = router.handle(request("create_category", arguments: ["name": .string("Travel"), "idempotency_key": .string("category")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(created.success, created.error ?? "")
        let category = try XCTUnwrap(store.document.state.categories.first { $0.name == "Travel" })
        let updated = router.handle(request("update_category", arguments: ["category_id": .string(category.id), "expected_state_revision": .number(Decimal(store.document.revision)), "name": .string("Family travel"), "idempotency_key": .string("rename")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(updated.success, updated.error ?? "")
        let rule = router.handle(request("create_rule", arguments: ["contains": .string("AIRLINE"), "category_id": .string(category.id), "idempotency_key": .string("rule")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(rule.success, rule.error ?? "")
        XCTAssertEqual(store.document.state.rules.first?.categoryID, category.id)
        let goal = router.handle(request("create_goal", arguments: ["name": .string("Family trip"), "kind": .string("custom"), "target_amount": .string("3000"), "target_date": .string("2027-10-01"), "idempotency_key": .string("goal")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(goal.success, goal.error ?? "")
        let goalRecord = try XCTUnwrap(store.document.state.goals.first)
        let allocation = router.handle(request("set_goal_allocation", arguments: ["goal_id": .string(goalRecord.id), "expected_revision": .number(Decimal(goalRecord.revision)), "account_id": .string("a"), "amount": .string("500"), "idempotency_key": .string("fund-goal")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(allocation.success, allocation.error ?? "")
        XCTAssertEqual(store.document.state.goals.first?.currentAmount, 500)
        let over = router.handle(request("set_goal_allocation", arguments: ["goal_id": .string(goalRecord.id), "expected_revision": .number(2), "account_id": .string("a"), "amount": .string("2000"), "idempotency_key": .string("overfund")]), store: store, environmentName: "Latrell")
        XCTAssertFalse(over.success)
        XCTAssertTrue(over.error?.contains("OVERALLOCATION") == true)
    }

    func testHoldingAndInvestmentActivityToolsUseOneFinancialEngine() throws {
        let store = try store(); let router = AgentRouter()
        try store.mutate(label: "Investment account") { $0.accounts.append(Account(id: "broker", name: "Brokerage", kind: .brokerage, openingBalance: 1000, valuationMode: .holdings)) }
        let holding = router.handle(request("record_holding", arguments: ["account_id": .string("broker"), "symbol": .string("ABC"), "quantity": .string("10"), "price": .string("10"), "as_of": .string("2026-10-01"), "idempotency_key": .string("position")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(holding.success, holding.error ?? "")
        let activity = router.handle(request("record_investment_activity", arguments: ["account_id": .string("broker"), "symbol": .string("ABC"), "date": .string("2026-10-02"), "kind": .string("buy"), "quantity": .string("2"), "price": .string("10"), "amount": .string("20"), "idempotency_key": .string("trade")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(activity.success, activity.error ?? "")
        XCTAssertEqual(FinanceEngine.currentHoldings(store.document.state, accountID: "broker", asOf: "2026-10-03").first?.quantity, 12)
        let account = try XCTUnwrap(store.document.state.accounts.first { $0.id == "broker" })
        XCTAssertEqual(FinanceEngine.balance(account, in: store.document.state, asOf: "2026-10-03"), 1100)
        let repeatCall = router.handle(request("record_investment_activity", arguments: ["account_id": .string("broker"), "symbol": .string("ABC"), "date": .string("2026-10-02"), "kind": .string("buy"), "quantity": .string("2"), "price": .string("10"), "amount": .string("20"), "idempotency_key": .string("trade")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(repeatCall.success, repeatCall.error ?? "")
        XCTAssertEqual(store.document.state.investmentActivities.count, 1)
    }

    func testImportPathGrantRejectsSymlinkEscape() throws {
        let store = try store(); let router = AgentRouter()
        let root = store.url.deletingLastPathComponent()
        let approved = root.appendingPathComponent("approved")
        try FileManager.default.createDirectory(at: approved, withIntermediateDirectories: true)
        let outside = root.appendingPathComponent("outside.csv")
        try Data("Date,Description,Amount\n2026-10-01,Cafe,-10".utf8).write(to: outside)
        let linked = approved.appendingPathComponent("link.csv")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: outside)
        router.allowedImportDirectories["env"] = [approved]
        let response = router.handle(request("preview_import", arguments: ["path": .string(linked.path), "account_id": .string("a")]), store: store, environmentName: "Latrell")
        XCTAssertFalse(response.success)
        XCTAssertTrue(response.error?.contains("FILE_ACCESS_DENIED") == true)
        XCTAssertTrue(router.previews.isEmpty)
    }

    func testUndoDryRunDetectsNewRecordDependencies() throws {
        let store = try store(); let router = AgentRouter()
        let created = router.handle(request("create_category", arguments: ["name": .string("Travel"), "idempotency_key": .string("category")]), store: store, environmentName: "Latrell")
        let changeID = try XCTUnwrap(created.result?["data"]?["changeID"]?.stringValue)
        let categoryID = try XCTUnwrap(store.document.state.categories.first { $0.name == "Travel" }?.id)
        try store.mutate(label: "Categorize in app") { $0.transactions[0].categoryID = categoryID }
        let before = store.document.state
        let result = router.handle(request("undo_change", arguments: ["change_id": .string(changeID), "idempotency_key": .string("undo-dry"), "dry_run": .bool(true)]), store: store, environmentName: "Latrell")
        XCTAssertFalse(result.success)
        XCTAssertEqual(store.document.state, before)
    }

    func testFractionalRevisionCannotMatchAnIntegerRevision() throws {
        let store = try store(); let router = AgentRouter(); var args = updateArgs()
        args["expected_revision"] = .number(Decimal(string: "1.5")!)
        let response = router.handle(request("update_transaction", arguments: args), store: store, environmentName: "Latrell")
        XCTAssertFalse(response.success)
        XCTAssertTrue(response.error?.contains("VERSION_CONFLICT") == true)
        XCTAssertEqual(store.document.state.transactions[0].amount, 10)
    }

    func testAgentValuationPreservesHistoryAndCannotChangeLedgerMode() throws {
        let store = try store(); let router = AgentRouter()
        let rejected = router.handle(request("record_valuation", arguments: ["account_id": .string("a"), "expected_revision": .number(1), "value": .string("9999"), "as_of": .string("2026-10-01"), "idempotency_key": .string("bad-mode")]), store: store, environmentName: "Latrell")
        XCTAssertFalse(rejected.success)
        XCTAssertTrue(rejected.error?.contains("MANUAL_MODE_REQUIRED") == true)
        XCTAssertEqual(store.document.state.accounts[0].valuationMode, .ledger)
        try store.mutate(label: "Manual asset") { $0.accounts.append(Account(id: "home", name: "Home", kind: .asset, valuationMode: .manual, manualValue: 100, valuationDate: "2026-01-01")) }
        let newer = router.handle(request("record_valuation", arguments: ["account_id": .string("home"), "expected_revision": .number(1), "value": .string("200.17"), "as_of": .string("2026-10-01"), "idempotency_key": .string("new-valuation")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(newer.success, newer.error ?? "")
        var home = try XCTUnwrap(store.document.state.accounts.first { $0.id == "home" })
        XCTAssertEqual(home.revision, 2)
        XCTAssertEqual(FinanceEngine.balance(home, in: store.document.state, asOf: "2026-01-01"), 100)
        XCTAssertEqual(FinanceEngine.balance(home, in: store.document.state, asOf: "2026-10-01"), Decimal(string: "200.17"))
        let backdated = router.handle(request("record_valuation", arguments: ["account_id": .string("home"), "expected_revision": .number(2), "value": .string("150.42"), "as_of": .string("2026-06-01"), "idempotency_key": .string("old-valuation")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(backdated.success, backdated.error ?? "")
        home = try XCTUnwrap(store.document.state.accounts.first { $0.id == "home" })
        XCTAssertEqual(home.revision, 3)
        XCTAssertEqual(home.valuationDate, "2026-10-01")
        XCTAssertEqual(home.manualValue, Decimal(string: "200.17"))
        XCTAssertEqual(FinanceEngine.balance(home, in: store.document.state, asOf: "2026-06-01"), Decimal(string: "150.42"))
        XCTAssertEqual(store.document.state.valuations.filter { $0.accountID == "home" }.count, 3)
    }

    func testNestedFinancialValuesAreAllExactStrings() throws {
        let house = HousePlan(mortgageRate: Decimal(string: "6.125")!, annualTax: Decimal(string: "1234.56")!, annualInsurance: Decimal(string: "200.17")!, monthlyHOA: Decimal(string: "42.17")!)
        let goal = Goal(name: "House", kind: .house, targetAmount: 250000, targetDate: "2030-10-01", housePlan: house)
        let value = try JSONValue.encode(goal)
        XCTAssertEqual(value["housePlan"]?["mortgageRate"]?.stringValue, "6.125")
        XCTAssertEqual(value["housePlan"]?["annualTax"]?.stringValue, "1234.56")
        XCTAssertEqual(value["housePlan"]?["annualInsurance"]?.stringValue, "200.17")
        XCTAssertEqual(value["housePlan"]?["monthlyHOA"]?.stringValue, "42.17")
        XCTAssertEqual(value["housePlan"]?["mortgageYears"]?.intValue, 30)
        let preview = ImportPreview(environmentID: "env", accountID: "a", fileName: "file", fileHash: "hash", format: "OFX", statementOpeningBalance: Decimal(string: "12.34"), statementClosingBalance: Decimal(string: "42.17"))
        let encoded = try JSONValue.encode(preview)
        XCTAssertEqual(encoded["statementOpeningBalance"]?.stringValue, "12.34")
        XCTAssertEqual(encoded["statementClosingBalance"]?.stringValue, "42.17")
    }

    func testScopeRevocationBlocksRetryAndUndoIncludingDryRun() throws {
        let store = try store(); let router = AgentRouter(); let edit = request("update_transaction", arguments: updateArgs())
        let change = router.handle(edit, store: store, environmentName: "Latrell")
        let id = try XCTUnwrap(change.result?["data"]?["changeID"]?.stringValue)
        try store.replaceMetadata { $0.grants[0].scopes = ["budgets"] }
        XCTAssertFalse(router.handle(edit, store: store, environmentName: "Latrell").success)
        for dry in [true, false] {
            let undo = request("undo_change", arguments: ["change_id": .string(id), "idempotency_key": .string("denied-undo"), "dry_run": .bool(dry)])
            XCTAssertEqual(router.handle(undo, store: store, environmentName: "Latrell").error, "READ_ONLY_OR_SCOPE_DENIED")
        }
        XCTAssertEqual(store.document.state.transactions[0].amount, Decimal(string: "12.50"))
    }

    func testImportTransferChecksCounterpartyAccountPermission() throws {
        let store = try store(accountIDs: ["a"]); let router = AgentRouter()
        let row = ImportRow(date: "2026-10-01", merchant: "Transfer", signedAmount: -25, sourceID: "test", sourceRow: 1, reviewed: true, kindOverride: .transfer, destinationAccountID: "b")
        let preview = ImportPreview(environmentID: "env", accountID: "a", fileName: "test.csv", fileHash: "hash", format: "CSV", rows: [row])
        router.previews[preview.id] = preview
        let before = store.document.state
        let result = router.handle(request("commit_import", arguments: ["preview_id": .string(preview.id), "idempotency_key": .string("import")]), store: store, environmentName: "Latrell")
        XCTAssertEqual(result.error, "ACCOUNT_ACCESS_DENIED")
        XCTAssertEqual(store.document.state, before)
    }

    func testStagedImportMemoryIsBoundedAndExpiredPreviewCannotCommit() throws {
        let store = try store(); let router = AgentRouter()
        let directory = store.url.deletingLastPathComponent(); router.allowedImportDirectories["env"] = [directory]
        let file = directory.appendingPathComponent("statement.csv")
        try Data("Date,Description,Amount\n2026-10-02,Market,-3.17".utf8).write(to: file)
        var firstID: String?
        for index in 0..<10 {
            let result = router.handle(request("preview_import", arguments: ["account_id": .string("a"), "path": .string(file.path)]), store: store, environmentName: "Latrell")
            XCTAssertTrue(result.success, result.error ?? "")
            if index == 0 { firstID = result.result?["data"]?["preview_id"]?.stringValue }
        }
        XCTAssertEqual(router.previews.count, 8)
        let id = try XCTUnwrap(firstID)
        let expired = router.handle(request("commit_import", arguments: ["preview_id": .string(id), "idempotency_key": .string("expired")]), store: store, environmentName: "Latrell")
        XCTAssertEqual(expired.error, "PREVIEW_NOT_FOUND")
        XCTAssertEqual(store.document.state.transactions.count, 2)
    }

    func testReadToolsBoundPortfolioAndOmitRawStatementSource() throws {
        let store = try store(); let router = AgentRouter()
        try store.mutate(label: "Fictional portfolio") { state in
            state.transactions[0].originalDescription = "RAW PRIVATE SOURCE COLUMN"
            state.accounts.append(Account(id: "broker", name: "Brokerage", kind: .brokerage, valuationMode: .holdings))
            state.investmentActivities = (0..<3).map { index in InvestmentActivity(accountID: "broker", symbol: "ABC", date: "2026-10-0\(index+1)", kind: .dividend, amount: 5, originalDescription: "RAW PRIVATE SOURCE COLUMN") }
        }
        let transactions = router.handle(request("search_transactions"), store: store, environmentName: "Latrell")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(transactions), as: UTF8.self).contains("RAW PRIVATE SOURCE COLUMN"))
        let first = router.handle(request("get_portfolio", arguments: ["limit": .number(2)]), store: store, environmentName: "Latrell")
        XCTAssertEqual(first.result?["data"]?["activities"]?.arrayValue?.count, 2)
        XCTAssertEqual(first.result?["data"]?["activities_total"]?.intValue, 3)
        XCTAssertEqual(first.result?["data"]?["next_offset"]?.intValue, 2)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(first), as: UTF8.self).contains("RAW PRIVATE SOURCE COLUMN"))
        let next = router.handle(request("get_portfolio", arguments: ["limit": .number(2), "offset": .number(2)]), store: store, environmentName: "Latrell")
        XCTAssertEqual(next.result?["data"]?["activities"]?.arrayValue?.count, 1)
        XCTAssertEqual(next.result?["data"]?["next_offset"], .null)
        let oversizedOffset = router.handle(request("search_transactions", arguments: ["offset": .number(Decimal(Int.max))]), store: store, environmentName: "Latrell")
        XCTAssertTrue(oversizedOffset.success)
        XCTAssertEqual(oversizedOffset.result?["data"]?["transactions"]?.arrayValue?.count, 0)
    }

}
