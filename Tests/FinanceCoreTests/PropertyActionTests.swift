import XCTest
@testable import FinanceCore
@MainActor final class PropertyActionTests:XCTestCase {
    func testAuditedReplayAndConsent()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let account=Account(id:"home",name:"123 Fiction Lane",kind:.asset,valuationMode:.manual)
        let store=try VaultStore(url:root.appendingPathComponent("vault.db"),environmentID:"fixture",key:Data(repeating:8,count:32),initial:FinanceState(accounts:[account]))
        let args:[String:JSONValue]=["account_id":.string("home"),"property_identity":.string("123 Fiction Lane"),"value":.string("450000"),"source_url":.string("https://www.zillow.com/homedetails/fiction/"),"source_date":.string("2026-11-16"),"estimate_type":.string("user_provided"),"idempotency_key":.string("one"),"expected_revision":.number(1)]
        let question="Add 450000 for 123 Fiction Lane"
        XCTAssertThrowsError(try PropertyValuationAction.record(arguments:args,store:store,question:question,allowWrites:false))
        _ = try PropertyValuationAction.record(arguments:args,store:store,question:question,allowWrites:true)
        _ = try PropertyValuationAction.record(arguments:args,store:store,question:question,allowWrites:true)
        XCTAssertEqual(store.document.state.valuations.count,1)
        XCTAssertEqual(store.document.history.count,1)
        XCTAssertNotNil(store.document.state.valuations.first?.provenance)
        var changed=args;changed["value"] = .string("460000")
        XCTAssertThrowsError(try PropertyValuationAction.record(arguments:changed,store:store,question:"Add 460000 for 123 Fiction Lane",allowWrites:true))
    }
    func testLookupDestinationsAndProvenanceValidation()throws {
        for url in ["http://www.zillow.com/homedetails/a","https://evil.test/","https://www.zillow.com.evil.test/homedetails/a","https://user@www.zillow.com/homedetails/a"]{XCTAssertThrowsError(try PropertyLookup.validatedURL(url))}
        XCTAssertNoThrow(try PropertyLookup.validatedURL("https://www.zillow.com/homedetails/a"))
        XCTAssertThrowsError(try ValuationProvenance(propertyIdentity:"",sourceURL:"https://zillow.com",sourceDate:"bad",retrievedAt:"bad",estimateType:"zestimate"))
    }
}

extension PropertyActionTests {
    func testHistoryBackdatingStaleRevisionAndBinding()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let account=Account(id:"home",name:"123 Fiction Lane",kind:.asset,valuationMode:.manual,manualValue:400000,valuationDate:"2026-10-01")
        let other=Account(id:"other",name:"Other property",kind:.asset,valuationMode:.manual)
        let store=try VaultStore(url:root.appendingPathComponent("vault.db"),environmentID:"fixture",key:Data(repeating:7,count:32),initial:FinanceState(accounts:[account,other]))
        var args:[String:JSONValue]=["account_id":.string("home"),"property_identity":.string("123 Fiction Lane"),"value":.string("350000"),"source_url":.string("https://www.zillow.com/homedetails/fiction/"),"source_date":.string("2026-09-01"),"estimate_type":.string("user_provided"),"idempotency_key":.string("backdate"),"expected_revision":.number(1)]
        let question="Add 350000 for 123 Fiction Lane"
        var wrong=args;wrong["account_id"] = .string("other")
        XCTAssertThrowsError(try PropertyValuationAction.record(arguments:wrong,store:store,question:question,allowWrites:true))
        wrong=args;wrong["unexpected"] = .bool(true)
        XCTAssertThrowsError(try PropertyValuationAction.record(arguments:wrong,store:store,question:question,allowWrites:true))
        wrong=args;wrong["expected_revision"] = .string("1")
        XCTAssertThrowsError(try PropertyValuationAction.record(arguments:wrong,store:store,question:question,allowWrites:true))
        _ = try PropertyValuationAction.record(arguments:args,store:store,question:question,allowWrites:true)
        XCTAssertEqual(store.document.state.accounts[0].revision,2)
        XCTAssertEqual(store.document.state.accounts[0].manualValue,400000)
        XCTAssertEqual(store.document.state.accounts[0].valuationDate,"2026-10-01")
        XCTAssertEqual(store.document.state.valuations.count,2)
        XCTAssertNil(store.document.state.valuations.last?.provenance?.retrievedAt)
        args["idempotency_key"] = .string("new-key")
        XCTAssertThrowsError(try PropertyValuationAction.record(arguments:args,store:store,question:question,allowWrites:true))
        args["expected_revision"] = .number(2);args["source_date"] = .string("2026-11-01")
        _ = try PropertyValuationAction.record(arguments:args,store:store,question:question,allowWrites:true)
        XCTAssertEqual(store.document.state.accounts[0].revision,3)
        XCTAssertEqual(store.document.state.accounts[0].manualValue,350000)
    }
}

extension PropertyActionTests {
    func testAddressNumbersAndReadQuestionsCannotAuthorizeWrites()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=try VaultStore(url:root.appendingPathComponent("vault.db"),environmentID:"fixture",key:Data(repeating:6,count:32),initial:FinanceState(accounts:[Account(id:"home",name:"1 Main Street",kind:.asset,valuationMode:.manual)]))
        let args:[String:JSONValue]=["account_id":.string("home"),"property_identity":.string("1 Main Street"),"value":.string("1"),"source_url":.string("https://www.zillow.com/homedetails/fiction/"),"source_date":.string("2026-11-16"),"estimate_type":.string("user_provided"),"idempotency_key":.string("one"),"expected_revision":.number(1)]
        for question in ["Add a valuation for 1 Main Street","What is 1 Main Street worth? 1","Add 100 for 1 Main Street","Do not add 1 for 1 Main Street","Add -1 for 1 Main Street","Add 1,000 for 1 Main Street","Add abc1xyz for 1 Main Street","Add 1/2/2026 for 1 Main Street","Add 2026-01-01 for 1 Main Street"] {
            XCTAssertThrowsError(try PropertyValuationAction.record(arguments:args,store:store,question:question,allowWrites:true))
        }
        XCTAssertTrue(store.document.history.isEmpty)
    }
    func testCancelledTaskCannotWrite()async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=try VaultStore(url:root.appendingPathComponent("vault.db"),environmentID:"fixture",key:Data(repeating:5,count:32),initial:FinanceState())
        let task=Task { @MainActor in
            try PropertyValuationAction.record(arguments:[:],store:store,question:"Add",allowWrites:true)
        }
        task.cancel()
        do{_ = try await task.value;XCTFail("Cancelled write succeeded")}catch{XCTAssertTrue(error is CancellationError)}
        XCTAssertTrue(store.document.history.isEmpty)
    }
}


extension PropertyActionTests {
    func testGroupedAmountMatchesItsWholeDecimalValue()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=try VaultStore(url:root.appendingPathComponent("vault.db"),environmentID:"fixture",key:Data(repeating:4,count:32),initial:FinanceState(accounts:[Account(id:"home",name:"Home",kind:.asset,valuationMode:.manual)]))
        let args:[String:JSONValue]=["account_id":.string("home"),"property_identity":.string("Home"),"value":.string("1000.25"),"source_url":.string("https://www.zillow.com/homedetails/fiction/"),"source_date":.string("2026-11-16"),"estimate_type":.string("user_provided"),"idempotency_key":.string("grouped"),"expected_revision":.number(1)]
        for question in ["Add 1,00.25 for Home","Add 1000.251 for Home","Add abc1000.25 for Home"]{XCTAssertThrowsError(try PropertyValuationAction.record(arguments:args,store:store,question:question,allowWrites:true))}
        _ = try PropertyValuationAction.record(arguments:args,store:store,question:"Add $1,000.25 for Home",allowWrites:true)
        XCTAssertEqual(store.document.state.accounts[0].manualValue,Decimal(string:"1000.25"))
    }
}
