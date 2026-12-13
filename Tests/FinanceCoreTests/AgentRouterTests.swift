import XCTest
@testable import FinanceCore

final class AgentRouterTests: XCTestCase {
    private var temporaryDirectories: [URL] = []
    private let token = "test-only-profile-token-1234567890123456"
    override func tearDownWithError() throws { for url in temporaryDirectories { try? FileManager.default.removeItem(at: url) }; temporaryDirectories = [] }

    private func store(readOnly: Bool = false, accountIDs: [String] = []) throws -> VaultStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tallybook-agent-tests-" + UUID().uuidString)
        temporaryDirectories.append(directory)
        let state = FinanceState(accounts: [Account(id: "a", name: "Checking", openingBalance: 1000), Account(id: "b", name: "Private savings", kind: .savings, openingBalance: 2000)], categories: [Category(id: "food", name: "Food"), Category(id: "other", name: "Other")], transactions: [Transaction(id: "t", accountID: "a", date: "2026-10-01", merchant: "Cafe", amount: 10, categoryID: "food"), Transaction(id: "private", accountID: "b", date: "2026-10-01", merchant: "Private merchant", amount: 20, categoryID: "other")])
        let store = try VaultStore(url: directory.appendingPathComponent("vault.sqlite"), environmentID: "env", key: Data(repeating: 7, count: 32), initial: state)
        try store.replaceMetadata { $0.grants = [AgentGrant(id: "agent", name: "Test agent", token: token, readOnly: readOnly, accountIDs: accountIDs, maxBatch: 2)] }
        return store
    }

    func testHistoricalToolsRespectRestrictedGrant() throws {
        let vault=try store(readOnly:true,accountIDs:["a"]),router=AgentRouter()
        for tool in HistoricalQueries.tools {
            let args:[String:JSONValue]=tool.name=="resolve_merchants" ? ["query":.string("merchant")]:[:]
            let response=router.handle(request(tool.name,arguments:args),store:vault,environmentName:"Fixture")
            XCTAssertTrue(response.success,response.error ?? "")
            let data=try JSONEncoder().encode(response.result)
            let text=String(decoding:data,as:UTF8.self)
            XCTAssertFalse(text.contains("Private merchant"))
            XCTAssertFalse(text.contains("private"))
        }
        let result=router.handle(request("get_monthly_spending"),store:vault,environmentName:"Fixture")
        XCTAssertEqual(result.result?["data"]?["net"]?.stringValue,"10")
        let wrong=router.handle(request("get_history_coverage",environmentID:"other"),store:vault,environmentName:"Fixture")
        XCTAssertFalse(wrong.success)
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

    func testMissingRatesDoNotProduceNumbersInAnswersOrBudgetTools() throws {
        let vault = try store()
        let router = AgentRouter()
        try vault.mutate(label: "Foreign savings") { state in
            state.accounts.append(Account(id: "e", name: "Euro account", kind: .savings, currency: "EUR", openingBalance: 300, openingDate: "2026-10-01"))
            state.transactions.append(Transaction(accountID: "e", date: "2026-10-02", merchant: "Books", amount: 15))
        }
        let overview = router.handle(request("get_overview", arguments: ["month": .string("2026-10")]), store: vault, environmentName: "Sample")
        XCTAssertTrue(overview.success, overview.error ?? "")
        for field in ["assets", "liabilities", "netWorth", "cash", "spending", "budgetRemaining"] {
            XCTAssertEqual(overview.result?["data"]?[field], JSONValue.null, field)
        }
        let budget = router.handle(request("get_budget", arguments: ["month": .string("2026-10")]), store: vault, environmentName: "Sample")
        XCTAssertEqual(budget.result?["data"]?["spending"], JSONValue.null)
        let brief = Advisor.brief(vault.document.state, focus: .transactions, asOf: "2026-10-15")
        XCTAssertTrue(brief.text.contains("unknown, missing EUR rates"))
        XCTAssertTrue(brief.text.contains("CURRENCY EUR"))
        XCTAssertFalse(brief.text.contains("NET WORTH: 2970.00"))
        XCTAssertFalse(brief.text.contains("spent 45.00"))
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
    func testAccountToolsCreateSignedBalancesAndEditSafely() throws {
        let store = try store(); let router = AgentRouter()
        let card = router.handle(request("create_account", arguments: ["name": .string("Strike"), "kind": .string("checking"), "opening_balance": .string("4200"), "opening_date": .string("2026-10-30"), "institution": .string("Strike"), "idempotency_key": .string("strike")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(card.success, card.error ?? "")
        let strike = try XCTUnwrap(store.document.state.accounts.first { $0.name == "Strike" })
        XCTAssertEqual(strike.openingBalance, 4200)
        XCTAssertEqual(FinanceEngine.balance(strike, in: store.document.state, asOf: "2026-10-31"), 4200)
        // A liability entered as a positive figure is rejected rather than silently inflating net worth.
        let wrongSign = router.handle(request("create_account", arguments: ["name": .string("Hood"), "kind": .string("creditCard"), "opening_balance": .string("4000"), "opening_date": .string("2026-10-30"), "idempotency_key": .string("hood-bad")]), store: store, environmentName: "Latrell")
        XCTAssertFalse(wrongSign.success)
        XCTAssertTrue(wrongSign.error?.contains("ACCOUNT_BALANCE_SIGN") == true)
        let owed = router.handle(request("create_account", arguments: ["name": .string("Hood"), "kind": .string("creditCard"), "opening_balance": .string("-4000"), "opening_date": .string("2026-10-30"), "idempotency_key": .string("hood")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(owed.success, owed.error ?? "")
        let hood = try XCTUnwrap(store.document.state.accounts.first { $0.name == "Hood" })
        XCTAssertEqual(hood.openingBalance, -4000)
        XCTAssertEqual(FinanceEngine.overview(store.document.state, asOf: "2026-10-31").liabilities, 4000)
        // Duplicate active names are refused so a retried create cannot fork an account.
        let duplicate = router.handle(request("create_account", arguments: ["name": .string("strike"), "kind": .string("checking"), "opening_balance": .string("1"), "opening_date": .string("2026-10-30"), "idempotency_key": .string("strike-dup")]), store: store, environmentName: "Latrell")
        XCTAssertFalse(duplicate.success)
        XCTAssertTrue(duplicate.error?.contains("ACCOUNT_NAME_EXISTS") == true)
        // Fixing a wrong opening date is an ordinary audited edit.
        let repaired = router.handle(request("update_account", arguments: ["account_id": .string(hood.id), "expected_revision": .number(1), "opening_balance": .string("-6381.52"), "opening_date": .string("2026-01-01"), "idempotency_key": .string("fix-hood")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(repaired.success, repaired.error ?? "")
        let fixed = try XCTUnwrap(store.document.state.accounts.first { $0.id == hood.id })
        XCTAssertEqual(fixed.openingBalance, Decimal(string: "-6381.52"))
        XCTAssertEqual(fixed.openingDate, "2026-01-01")
        XCTAssertEqual(fixed.revision, 2)
        // Stale revisions and unknown accounts are refused.
        let stale = router.handle(request("update_account", arguments: ["account_id": .string(hood.id), "expected_revision": .number(1), "name": .string("Nope"), "idempotency_key": .string("stale")]), store: store, environmentName: "Latrell")
        XCTAssertFalse(stale.success)
        XCTAssertTrue(stale.error?.contains("VERSION_CONFLICT") == true)
        let missing = router.handle(request("update_account", arguments: ["account_id": .string("ghost"), "expected_revision": .number(1), "name": .string("Nope"), "idempotency_key": .string("missing")]), store: store, environmentName: "Latrell")
        XCTAssertFalse(missing.success)
        XCTAssertTrue(missing.error?.contains("ACCOUNT_ID_NOT_FOUND") == true)
    }

    func testAccountToolsRespectReadOnlyAndAccountRestrictedGrants() throws {
        let readonly = try store(readOnly: true); let router = AgentRouter()
        let create: [String: JSONValue] = ["name": .string("Strike"), "kind": .string("checking"), "opening_balance": .string("1"), "opening_date": .string("2026-10-30"), "idempotency_key": .string("k")]
        XCTAssertFalse(router.handle(request("create_account", arguments: create), store: readonly, environmentName: "Latrell").success)
        XCTAssertFalse(readonly.document.state.accounts.contains { $0.name == "Strike" })
        let restricted = try store(accountIDs: ["a"])
        let blocked = router.handle(request("create_account", arguments: create), store: restricted, environmentName: "Latrell")
        XCTAssertFalse(blocked.success)
        XCTAssertTrue(blocked.error?.contains("ACCOUNT_RESTRICTED") == true)
        let hidden = router.handle(request("update_account", arguments: ["account_id": .string("b"), "expected_revision": .number(1), "name": .string("Leak"), "idempotency_key": .string("b")]), store: restricted, environmentName: "Latrell")
        XCTAssertFalse(hidden.success)
        XCTAssertTrue(hidden.error?.contains("ACCOUNT_ACCESS_DENIED") == true)
        // An account-restricted grant may still maintain the accounts it was actually granted.
        let allowed = router.handle(request("update_account", arguments: ["account_id": .string("a"), "expected_revision": .number(1), "name": .string("Everyday checking"), "idempotency_key": .string("a")]), store: restricted, environmentName: "Latrell")
        XCTAssertTrue(allowed.success, allowed.error ?? "")
        XCTAssertEqual(restricted.document.state.accounts.first { $0.id == "a" }?.name, "Everyday checking")
    }

    func testAccountCreationIsUndoableAndDryRunIsSideEffectFree() throws {
        let store = try store(); let router = AgentRouter()
        let args: [String: JSONValue] = ["name": .string("Strike"), "kind": .string("checking"), "opening_balance": .string("4200"), "opening_date": .string("2026-10-30"), "idempotency_key": .string("strike")]
        var dry: [String: JSONValue] = args; dry["dry_run"] = .bool(true)
        let preview = router.handle(request("create_account", arguments: dry), store: store, environmentName: "Latrell")
        XCTAssertTrue(preview.success, preview.error ?? "")
        XCTAssertFalse(store.document.state.accounts.contains { $0.name == "Strike" })
        let created = router.handle(request("create_account", arguments: args), store: store, environmentName: "Latrell")
        XCTAssertTrue(created.success, created.error ?? "")
        XCTAssertTrue(store.document.state.accounts.contains { $0.name == "Strike" })
        let changeID = try XCTUnwrap(created.result?["data"]?["changeID"]?.stringValue)
        let undone = router.handle(request("undo_change", arguments: ["change_id": .string(changeID), "idempotency_key": .string("undo")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(undone.success, undone.error ?? "")
        XCTAssertFalse(store.document.state.accounts.contains { $0.name == "Strike" })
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

    func testCreateRuleCanReclassifyExistingTransactionsAndDryRunReportsTheCount() throws {
        let store = try store(); let router = AgentRouter()
        let dry = router.handle(request("create_rule", arguments: ["contains": .string("cafe"), "category_id": .string("other"), "apply_existing": .bool(true), "dry_run": .bool(true), "idempotency_key": .string("dry")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(dry.success, dry.error ?? "")
        XCTAssertEqual(dry.result?["data"]?["reclassified"], .number(1))
        XCTAssertEqual(store.document.state.transactions[0].categoryID, "food", "a dry run writes nothing")

        let created = router.handle(request("create_rule", arguments: ["contains": .string("cafe"), "category_id": .string("other"), "apply_existing": .bool(true), "idempotency_key": .string("apply")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(created.success, created.error ?? "")
        XCTAssertEqual(store.document.state.transactions[0].categoryID, "other")
        XCTAssertEqual(store.document.state.transactions[0].revision, 2, "a reclassified row advances its revision")
        XCTAssertEqual(store.document.state.rules.count, 1)
    }

    func testCreateRuleWithoutApplyExistingLeavesHistoryAlone() throws {
        let store = try store(); let router = AgentRouter()
        let created = router.handle(request("create_rule", arguments: ["contains": .string("cafe"), "category_id": .string("other"), "idempotency_key": .string("future only")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(created.success, created.error ?? "")
        XCTAssertEqual(store.document.state.rules.count, 1)
        XCTAssertEqual(store.document.state.transactions[0].categoryID, "food")
    }

    func testBudgetLineItemsStayInAgreementWithTheCategoryTotal() throws {
        let store = try store(); let router = AgentRouter()
        let items: [JSONValue] = [.object(["name": .string("Rock Mortgage"), "amount": .string("2714.55")]), .object(["name": .string("Tesla payment"), "amount": .string("878.70")])]
        let created = router.handle(request("update_budget", arguments: ["month": .string("2026-11"), "category_id": .string("food"), "items": .array(items), "idempotency_key": .string("housing-items")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(created.success, created.error ?? "")
        let line = try XCTUnwrap(store.document.state.budgets.first { $0.month == "2026-11" && $0.categoryID == "food" })
        XCTAssertEqual(line.planned, Decimal(string: "3593.25"))
        XCTAssertEqual(line.items.map(\.name), ["Rock Mortgage", "Tesla payment"])
        // A total that disagrees with the breakdown is refused rather than silently reconciling.
        let mismatch = router.handle(request("update_budget", arguments: ["month": .string("2026-11"), "category_id": .string("food"), "planned": .string("4000"), "expected_revision": .number(Decimal(line.revision)), "idempotency_key": .string("housing-mismatch")]), store: store, environmentName: "Latrell")
        XCTAssertFalse(mismatch.success)
        XCTAssertTrue(mismatch.error?.contains("BUDGET_ITEMS_EXIST") == true)
        let both = router.handle(request("update_budget", arguments: ["month": .string("2026-11"), "category_id": .string("food"), "planned": .string("4000"), "items": .array(items), "expected_revision": .number(Decimal(line.revision)), "idempotency_key": .string("housing-both")]), store: store, environmentName: "Latrell")
        XCTAssertFalse(both.success)
        XCTAssertTrue(both.error?.contains("BUDGET_PLANNED_MISMATCH") == true)
        // Supplying the same item ids renames and re-amounts in place instead of duplicating rows.
        let existing = line.items
        let edited: [JSONValue] = [.object(["id": .string(existing[0].id), "name": .string("First mortgage"), "amount": .string("2800")]), .object(["id": .string(existing[1].id), "name": .string("Tesla"), "amount": .string("878.70")])]
        let renamed = router.handle(request("update_budget", arguments: ["month": .string("2026-11"), "category_id": .string("food"), "items": .array(edited), "expected_revision": .number(Decimal(line.revision)), "idempotency_key": .string("housing-rename")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(renamed.success, renamed.error ?? "")
        let updated = try XCTUnwrap(store.document.state.budgets.first { $0.month == "2026-11" && $0.categoryID == "food" })
        XCTAssertEqual(updated.planned, Decimal(string: "3678.70"))
        XCTAssertEqual(updated.items.first?.name, "First mortgage")
        XCTAssertEqual(updated.items.first?.id, existing[0].id)
        // An empty array collapses the breakdown, and then a plain total is allowed again.
        let collapsed = router.handle(request("update_budget", arguments: ["month": .string("2026-11"), "category_id": .string("food"), "planned": .string("1000"), "items": .array([]), "expected_revision": .number(Decimal(updated.revision)), "idempotency_key": .string("housing-collapse")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(collapsed.success, collapsed.error ?? "")
        XCTAssertEqual(store.document.state.budgets.first { $0.month == "2026-11" && $0.categoryID == "food" }?.items.isEmpty, true)
        // Malformed items are rejected before anything is written.
        let unnamed = router.handle(request("update_budget", arguments: ["month": .string("2026-12"), "category_id": .string("food"), "items": .array([.object(["name": .string("  "), "amount": .string("10")])]), "idempotency_key": .string("housing-unnamed")]), store: store, environmentName: "Latrell")
        XCTAssertFalse(unnamed.success)
        XCTAssertTrue(unnamed.error?.contains("items[0].name") == true)
        XCTAssertTrue(router.handle(request("get_budget", arguments: ["month": .string("2026-11")]), store: store, environmentName: "Latrell").success)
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

    func testAgentCanCreateAndUpdateAStatementConnection() throws {
        let store = try store(); let router = AgentRouter()
        let create = router.handle(request("create_connection", arguments: [
            "name": .string("Checking statements"),
            "account_id": .string("a"),
            "statements_url": .string("https://example.com/statements"),
            "expected_day": .number(5),
            "idempotency_key": .string("conn-1")
        ]), store: store, environmentName: "Latrell")
        XCTAssertTrue(create.success, create.error ?? "")
        let connection = try XCTUnwrap(store.document.state.connections.first)
        XCTAssertEqual(connection.accountID, "a")
        XCTAssertEqual(connection.expectedDay, 5)
        XCTAssertEqual(connection.statementsURL, "https://example.com/statements")

        let list = router.handle(request("list_connections"), store: store, environmentName: "Latrell")
        XCTAssertTrue(list.success, list.error ?? "")

        let update = router.handle(request("update_connection", arguments: [
            "connection_id": .string(connection.id),
            "expected_revision": .number(Decimal(connection.revision)),
            "expected_day": .number(12),
            "idempotency_key": .string("conn-2")
        ]), store: store, environmentName: "Latrell")
        XCTAssertTrue(update.success, update.error ?? "")
        XCTAssertEqual(store.document.state.connections.first?.expectedDay, 12)
        XCTAssertEqual(store.document.state.connections.first?.revision, connection.revision + 1)
    }

    func testConnectionRejectsANonWebAddressAndAnImpossibleDay() throws {
        let store = try store(); let router = AgentRouter()
        let script = router.handle(request("create_connection", arguments: [
            "name": .string("Bad"),
            "account_id": .string("a"),
            "statements_url": .string("javascript:alert(1)"),
            "idempotency_key": .string("conn-bad-url")
        ]), store: store, environmentName: "Latrell")
        XCTAssertFalse(script.success)
        XCTAssertTrue(store.document.state.connections.isEmpty)

        let day = router.handle(request("create_connection", arguments: [
            "name": .string("Bad day"),
            "account_id": .string("a"),
            "expected_day": .number(31),
            "idempotency_key": .string("conn-bad-day")
        ]), store: store, environmentName: "Latrell")
        XCTAssertFalse(day.success)
        XCTAssertTrue(store.document.state.connections.isEmpty)
    }

    func testConnectionWritesRequireImportScope() throws {
        let store = try store(readOnly: true); let router = AgentRouter()
        let result = router.handle(request("create_connection", arguments: [
            "name": .string("Checking statements"),
            "account_id": .string("a"),
            "idempotency_key": .string("conn-read-only")
        ]), store: store, environmentName: "Latrell")
        XCTAssertFalse(result.success)
        XCTAssertEqual(result.error, "READ_ONLY_OR_SCOPE_DENIED")
    }

    func testAgentCanReadTheEgressLedgerButNotWriteIt() throws {
        let store = try store()
        _ = try store.appendEgress(EgressRecord(destination: "127.0.0.1:8080", provider: "Maple", model: "gpt-oss-120b", question: "What is my rent?", request: "REQUEST", response: "ANSWER", requestBytes: 7))
        let router = AgentRouter()
        let read = router.handle(request("list_egress"), store: store, environmentName: "Latrell")
        XCTAssertTrue(read.success, read.error ?? "")
        XCTAssertTrue(read.result.debugDescription.contains("127.0.0.1:8080"))
        // No tool edits the ledger: it is a record, not state.
        let write = router.handle(request("update_egress", arguments: ["idempotency_key": .string("egress-1")]), store: store, environmentName: "Latrell")
        XCTAssertFalse(write.success)
        XCTAssertEqual(store.document.egress.count, 1)
    }

    func testValuationRecordsWhereTheNumberCameFrom() throws {
        let store = try store(); let router = AgentRouter()
        try store.mutate(label: "Manual asset") { $0.accounts.append(Account(id: "home", name: "Home", kind: .asset, valuationMode: .manual, manualValue: 100, valuationDate: "2026-01-01")) }
        let zillow = router.handle(request("record_valuation", arguments: ["account_id": .string("home"), "expected_revision": .number(1), "value": .string("612400"), "as_of": .string("2026-11-06"), "source": .string("Zillow Zestimate"), "idempotency_key": .string("zestimate")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(zillow.success, zillow.error ?? "")
        XCTAssertEqual(store.document.state.valuations.last?.source, "Zillow Zestimate")
        XCTAssertEqual(store.document.state.valuations.last?.value, Decimal(612400))
        // Without a source the agent's own name is used, so nothing is untraceable.
        let plain = router.handle(request("record_valuation", arguments: ["account_id": .string("home"), "expected_revision": .number(2), "value": .string("600000"), "as_of": .string("2026-09-01"), "idempotency_key": .string("plain")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(plain.success, plain.error ?? "")
        XCTAssertEqual(store.document.state.valuations.first { $0.date == "2026-09-01" }?.source, "Agent:agent")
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


    // MARK: Payee profiles

    private func payeeStore() throws -> VaultStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tallybook-payee-agent-" + UUID().uuidString)
        temporaryDirectories.append(directory)
        let state = FinanceState(
            accounts: [Account(id: "a", name: "Checking", openingBalance: 1000), Account(id: "loan", name: "Auto loan", kind: .loan, openingBalance: -9000)],
            categories: [Category(id: "food", name: "Food"), Category(id: "auto", name: "Car")]
        )
        let store = try VaultStore(url: directory.appendingPathComponent("vault.sqlite"), environmentID: "env", key: Data(repeating: 7, count: 32), initial: state)
        try store.replaceMetadata { $0.grants = [AgentGrant(id: "agent", name: "Test agent", token: token, readOnly: false)] }
        return store
    }

    func testCreatePayeeLearnsATransferAndListsIt() throws {
        let store = try payeeStore(); let router = AgentRouter()
        let created = router.handle(request("create_payee", arguments: [
            "descriptor": .string("FRANKLIN MINT FC PMT 10/02"),
            "kind": .string("transfer"),
            "destination_account_id": .string("loan"),
            "idempotency_key": .string("payee-1")
        ]), store: store, environmentName: "Latrell")
        XCTAssertTrue(created.success, created.error ?? "")
        XCTAssertEqual(store.document.state.payees.count, 1)
        XCTAssertEqual(store.document.state.payees[0].key, "FRANKLIN MINT FC")
        XCTAssertEqual(store.document.state.payees[0].displayName, "Franklin Mint FC")
        XCTAssertEqual(store.document.state.payees[0].source, .agent)

        let listed = router.handle(request("list_payees"), store: store, environmentName: "Latrell")
        XCTAssertTrue(listed.success, listed.error ?? "")
        XCTAssertEqual(listed.result?["data"]?.arrayValue?.count, 1)
    }

    func testCreatePayeeRejectsTransferWithoutDestinationAndDuplicate() throws {
        let store = try payeeStore(); let router = AgentRouter()
        let missing = router.handle(request("create_payee", arguments: ["descriptor": .string("WF FL"), "kind": .string("transfer"), "idempotency_key": .string("p-1")]), store: store, environmentName: "Latrell")
        XCTAssertFalse(missing.success)
        XCTAssertEqual(store.document.state.payees.count, 0)
        XCTAssertTrue(router.handle(request("create_payee", arguments: ["descriptor": .string("WF FL"), "category_id": .string("auto"), "idempotency_key": .string("p-2")]), store: store, environmentName: "Latrell").success)
        let duplicate = router.handle(request("create_payee", arguments: ["descriptor": .string("WF FL"), "category_id": .string("auto"), "idempotency_key": .string("p-3")]), store: store, environmentName: "Latrell")
        XCTAssertEqual(duplicate.error, "PAYEE_EXISTS")
    }

    func testUpdateAndDeletePayeeUseRevisions() throws {
        let store = try payeeStore(); let router = AgentRouter()
        XCTAssertTrue(router.handle(request("create_payee", arguments: ["descriptor": .string("ACME HARDWARE"), "category_id": .string("food"), "idempotency_key": .string("p-1")]), store: store, environmentName: "Latrell").success)
        let payee = try XCTUnwrap(store.document.state.payees.first)
        let updated = router.handle(request("update_payee", arguments: [
            "payee_id": .string(payee.id), "expected_revision": .number(Decimal(payee.revision)),
            "expected_state_revision": .number(Decimal(store.document.revision)),
            "category_id": .string("auto"), "auto_apply": .bool(false), "idempotency_key": .string("p-2")
        ]), store: store, environmentName: "Latrell")
        XCTAssertTrue(updated.success, updated.error ?? "")
        XCTAssertEqual(store.document.state.payees[0].categoryID, "auto")
        XCTAssertFalse(store.document.state.payees[0].autoApply)

        let deleted = router.handle(request("delete_payee", arguments: ["payee_id": .string(payee.id), "expected_state_revision": .number(Decimal(store.document.revision)), "idempotency_key": .string("p-3")]), store: store, environmentName: "Latrell")
        XCTAssertTrue(deleted.success, deleted.error ?? "")
        XCTAssertTrue(store.document.state.payees.isEmpty)
    }

    func testRestrictedGrantCannotReadOrWritePayees() throws {
        let store = try payeeStore()
        try store.replaceMetadata { $0.grants = [AgentGrant(id: "agent", name: "Test agent", token: self.token, readOnly: false, accountIDs: ["a"], maxBatch: 2)] }
        let router = AgentRouter()
        XCTAssertFalse(router.handle(request("list_payees"), store: store, environmentName: "Latrell").success)
        let created = router.handle(request("create_payee", arguments: ["descriptor": .string("WF FL"), "category_id": .string("food"), "idempotency_key": .string("p-1")]), store: store, environmentName: "Latrell")
        XCTAssertFalse(created.success)
        XCTAssertEqual(created.error?.hasPrefix("ACCOUNT_RESTRICTED"), true)
    }


    func testConnectionRecipeTravelsThroughTheAgentSurface() throws {
        let store = try store(); let router = AgentRouter()
        let create = router.handle(request("create_connection", arguments: [
            "name": .string("Sapphire statements"),
            "account_id": .string("a"),
            "file_pattern": .string("chase-sapphire-*.pdf"),
            "expected_day": .number(5),
            "idempotency_key": .string("recipe-1")
        ]), store: store, environmentName: "Latrell")
        XCTAssertTrue(create.success, create.error ?? "")
        XCTAssertEqual(store.document.state.connections.first?.filePattern, "chase-sapphire-*.pdf")

        // A pattern with a path separator in it is a file name pattern, not a path.
        let update = router.handle(request("update_connection", arguments: [
            "connection_id": .string(store.document.state.connections[0].id),
            "expected_revision": .number(Decimal(store.document.state.connections[0].revision)),
            "file_pattern": .string("../etc/*.pdf"),
            "idempotency_key": .string("recipe-2")
        ]), store: store, environmentName: "Latrell")
        XCTAssertTrue(update.success, update.error ?? "")
        XCTAssertEqual(store.document.state.connections.first?.filePattern, "..etc*.pdf")

        // The inbox observation is visible to the agent but is not financial state:
        // it adds no audit entry and does not bump the revision.
        let changesBefore = store.document.history.count
        let revisionBefore = store.document.revision
        try store.recordSeen(StatementObservation(connectionID: store.document.state.connections[0].id, fileName: "chase-sapphire-2026-11.pdf", seenAt: "2026-11-08", outcome: .waiting))
        let list = router.handle(request("list_connections"), store: store, environmentName: "Latrell")
        XCTAssertTrue(list.success, list.error ?? "")
        let payload = try JSONEncoder().encode(list.result)
        let text = String(decoding: payload, as: UTF8.self)
        XCTAssertTrue(text.contains("chase-sapphire-2026-11.pdf"), text)
        XCTAssertTrue(text.contains("Files named ..etc*.pdf"), text)
        XCTAssertEqual(store.document.history.count, changesBefore)
        XCTAssertEqual(store.document.revision, revisionBefore)
    }

    func testSeenObservationDoesNotEnterHistoryOrUndo() throws {
        let store = try store()
        try store.recordSeen(StatementObservation(connectionID: "c1", fileName: "a.pdf", seenAt: "2026-11-08", outcome: .unrecognized))
        XCTAssertEqual(store.document.connectionSeen["c1"]?.outcome, .unrecognized)
        XCTAssertTrue(store.document.history.isEmpty)
        XCTAssertEqual(store.document.revision, 0)
    }
}
