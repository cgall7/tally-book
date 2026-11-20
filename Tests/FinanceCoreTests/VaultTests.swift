import XCTest
@testable import FinanceCore

final class VaultTests: XCTestCase {
    var directory: URL!
    let key = Data(repeating: 71, count: 32)
    override func setUpWithError() throws {
        directory=FileManager.default.temporaryDirectory.appendingPathComponent("tallybook-vault-test-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    }
    override func tearDownWithError() throws { if let directory { try FileManager.default.removeItem(at:directory) } }
    func state() -> FinanceState { FinanceState(accounts:[.init(id:"checking",name:"Private checking marker",openingBalance:1000)],categories:[.init(id:"food",name:"Groceries")]) }
    func url(_ name:String="vault.sqlite") -> URL { directory.appendingPathComponent(name) }
    func vault(_ name:String="vault.sqlite", environment:String="environment-a") throws -> VaultStore { try VaultStore(url:url(name),environmentID:environment,key:key,initial:state()) }
    func testEncryptedVaultRoundTripAndCipherRuntime() throws {
        var store:VaultStore?=try vault()
        XCTAssertFalse(store!.cipherVersion.isEmpty)
        try store!.mutate(label:"Purchase") { $0.transactions.append(.init(id:"purchase",accountID:"checking",date:"2026-10-29",merchant:"Sensitive grocer marker",amount:Decimal(string:"71.23")!,categoryID:"food")) }
        let expected=store!.document.state
        store=nil
        let bytes=try Data(contentsOf:url())
        XCTAssertNotEqual(String(data:bytes.prefix(16),encoding:.utf8),"SQLite format 3\0")
        XCTAssertNil(bytes.range(of:Data("Sensitive grocer marker".utf8)))
        let reopened=try VaultStore(url:url(),environmentID:"environment-a",key:key)
        XCTAssertEqual(reopened.document.state,expected)
        XCTAssertEqual(reopened.document.history.count,1)
    }
    func testReviewSnoozesPersistOnlyInTheirVault() throws {
        let snoozes = ["plan:transaction": "2026-11-26"]
        do {
            let store = try vault()
            try store.replaceMetadata { $0.reviewSnoozes = snoozes }
            XCTAssertTrue(store.document.history.isEmpty)
        }
        XCTAssertEqual(try VaultStore(url: url(), environmentID: "environment-a", key: key).document.reviewSnoozes, snoozes)
        XCTAssertTrue(try vault("other.sqlite", environment: "environment-b").document.reviewSnoozes.isEmpty)
    }
    func testOrdinarySQLiteAndWrongKeyCannotReadVault() throws {
        var store:VaultStore?=try vault();store=nil
        XCTAssertNil(store)
        XCTAssertThrowsError(try VaultStore(url:url(),environmentID:"environment-a",key:Data(repeating:72,count:32)))
        let process=Process();let output=Pipe();process.executableURL=URL(fileURLWithPath:"/usr/bin/sqlite3");process.arguments=[url().path,"SELECT * FROM vault;"];process.standardOutput=output;process.standardError=output
        try process.run();process.waitUntilExit()
        XCTAssertNotEqual(process.terminationStatus,0)
        let message=String(data:output.fileHandleForReading.readDataToEndOfFile(),encoding:.utf8) ?? ""
        XCTAssertTrue(message.contains("not a database") || message.contains("encrypted"))
    }
    func testEnvironmentBindingAndSeparateStores() throws {
        let first=try vault()
        let second=try vault("wife.sqlite",environment:"environment-b")
        try first.mutate(label:"Latrell edit") { $0.accounts[0].openingBalance=2000 }
        XCTAssertEqual(second.document.state.accounts[0].openingBalance,1000)
        XCTAssertThrowsError(try VaultStore(url:url(),environmentID:"environment-b",key:key))
        XCTAssertThrowsError(try first.replaceMetadata { $0.environmentID="environment-b" })
        XCTAssertEqual(first.document.environmentID,"environment-a")
    }
    func testIdempotencyPersistsAndRejectsChangedPayload() throws {
        var store:VaultStore?=try vault()
        let first=try store!.mutate(label:"Purchase",actor:"agent-a",idempotencyKey:"request-1",fingerprint:"food-20") { $0.transactions.append(.init(id:"purchase",accountID:"checking",date:"2026-10-29",merchant:"Food",amount:20,categoryID:"food")) }
        store=nil
        store=try VaultStore(url:url(),environmentID:"environment-a",key:key)
        let retry=try store!.mutate(label:"Purchase",actor:"agent-a",idempotencyKey:"request-1",fingerprint:"food-20") { _ in XCTFail("An idempotent retry must not execute its mutation") }
        XCTAssertEqual(first.changeID,retry.changeID)
        XCTAssertEqual(store!.document.state.transactions.count,1)
        XCTAssertThrowsError(try store!.mutate(label:"Changed purchase",actor:"agent-a",idempotencyKey:"request-1",fingerprint:"food-200") { $0.transactions[0].amount=200 })
        XCTAssertEqual(store!.document.state.transactions[0].amount,20)
    }
    func testFailedCommandLeavesNoPartialStateOrAudit() throws {
        let store=try vault();let before=store.document.state
        XCTAssertThrowsError(try store.mutate(label:"Invalid bulk change") {
            $0.accounts[0].openingBalance=999999
            $0.transactions.append(.init(accountID:"missing-account",date:"2026-10-29",merchant:"Invalid",amount:20))
        })
        XCTAssertEqual(store.document.state,before)
        XCTAssertTrue(store.document.history.isEmpty)
        let reopened=try VaultStore(url:url(),environmentID:"environment-a",key:key)
        XCTAssertEqual(reopened.document.state,before)
    }
    func testRecordRevisionAndUndoPreserveUnrelatedWork() throws {
        let store=try vault()
        let first=try store.mutate(label:"Rename") { $0.accounts[0].name="Renamed account" }
        XCTAssertEqual(store.document.state.accounts[0].revision,2)
        try store.mutate(label:"Add grocery") { $0.transactions.append(.init(id:"grocery",accountID:"checking",date:"2026-10-29",merchant:"Grocer",amount:30,categoryID:"food")) }
        try store.undo(changeID:first.changeID)
        XCTAssertEqual(store.document.state.accounts[0].name,"Private checking marker")
        XCTAssertEqual(store.document.state.accounts[0].revision,3)
        XCTAssertEqual(store.document.state.transactions.count,1)
        XCTAssertTrue(store.document.history.first!.undone)
        XCTAssertEqual(store.document.history.last!.undoOf,first.changeID)
    }
    func testUndoDetectsLaterChangesToSameRecord() throws {
        let store=try vault()
        let first=try store.mutate(label:"Rename") { $0.accounts[0].name="First name" }
        try store.mutate(label:"Rename again") { $0.accounts[0].name="Second name" }
        XCTAssertThrowsError(try store.undo(changeID:first.changeID))
        XCTAssertEqual(store.document.state.accounts[0].name,"Second name")
    }
    func testUndoCannotRemoveAccountWithLaterDependentTransaction() throws {
        let store=try vault()
        let first=try store.mutate(label:"Add account") { $0.accounts.append(.init(id:"savings",name:"Savings")) }
        try store.mutate(label:"Later transfer") { $0.transactions.append(.init(id:"transfer",accountID:"checking",date:"2026-10-29",merchant:"Savings transfer",amount:100,kind:.transfer,destinationAccountID:"savings")) }
        XCTAssertThrowsError(try store.undo(changeID:first.changeID))
        XCTAssertEqual(store.document.state.accounts.count,2)
    }
    func testFinancialEditsMarkReconciliationStale() throws {
        let store=try vault()
        try store.mutate(label:"Reconcile") { $0.reconciliations.append(.init(id:"rec",accountID:"checking",date:"2026-10-29",statementBalance:1000,ledgerBalance:1000)) }
        try store.mutate(label:"Correct opening balance") { $0.accounts[0].openingBalance=1100 }
        XCTAssertTrue(store.document.state.reconciliations[0].isStale)
    }
    func testHighPrecisionValuesSurviveUnrelatedMutationAndUndo() throws {
        let precise=Decimal(string:"0.1234567890123456789012345678")!
        var initial=state();initial.accounts.append(.init(id:"crypto",name:"Bitcoin",kind:.crypto,valuationMode:.holdings));initial.holdings=[.init(id:"btc",accountID:"crypto",symbol:"BTC",name:"Bitcoin",quantity:precise,price:70000,priceDate:"2026-10-29")]
        let store=try VaultStore(url:url(),environmentID:"environment-a",key:key,initial:initial)
        let change=try store.mutate(label:"Unrelated rename") { $0.accounts[0].name="Updated name" }
        XCTAssertEqual(store.document.state.holdings[0].quantity,precise)
        try store.undo(changeID:change.changeID)
        XCTAssertEqual(store.document.state.holdings[0].quantity,precise)
        let reopened=try VaultStore(url:url(),environmentID:"environment-a",key:key)
        XCTAssertEqual(reopened.document.state.holdings[0].quantity,precise)
    }
    func testPortableBackupRetainsFinancialDataAndDropsAgentAccess() throws {
        var document=VaultDocument(environmentID:"original",state:DemoData.makeState())
        document.grants=[.init(id:"agent",name:"Agent",token:"secret-pairing-token",readOnly:false)]
        document.attachments=[.init(id:"attachment",fileName:"statement.pdf",data:Data("fictional statement".utf8))]
        let encrypted=try PortableBackup.encrypt(document,password:"correct horse battery")
        XCTAssertNil(encrypted.range(of:Data("fictional statement".utf8)))
        let restored=try PortableBackup.decrypt(encrypted,password:"correct horse battery")
        XCTAssertEqual(restored.state,document.state)
        XCTAssertEqual(restored.attachments[0].data,document.attachments[0].data)
        XCTAssertTrue(restored.grants.isEmpty);XCTAssertTrue(restored.receipts.isEmpty)
        let fresh=try VaultStore(url:url("restored.sqlite"),environmentID:"fresh-environment",key:Data(repeating:29,count:32),initial:restored.state)
        XCTAssertEqual(fresh.document.environmentID,"fresh-environment")
        XCTAssertTrue(fresh.document.grants.isEmpty)
    }
    func testWrongPasswordAndCorruptionDoNotAlterExistingStore() throws {
        let store=try vault();let expected=store.document.state
        let backup=try PortableBackup.encrypt(store.document,password:"correct horse battery")
        XCTAssertThrowsError(try PortableBackup.decrypt(backup,password:"incorrect-password"))
        var corrupted=backup;corrupted[corrupted.count/2] ^= 1
        XCTAssertThrowsError(try PortableBackup.decrypt(corrupted,password:"correct horse battery"))
        XCTAssertEqual(store.document.state,expected)
    }
    func testGrantAuthenticationRevocationAndReadOnlyMetadata() {
        var grant=AgentGrant(name:"Reader",token:"exact-secret-token",readOnly:true)
        XCTAssertTrue(grant.authenticates("exact-secret-token"))
        XCTAssertFalse(grant.authenticates("wrong-token"))
        XCTAssertTrue(grant.readOnly)
        grant.isRevoked=true
        XCTAssertFalse(grant.authenticates("exact-secret-token"))
    }
    func testImportAttachmentAndMappingAreAtomicWithFinancialMutation() throws {
        let store=try vault()
        let attachment=StoredAttachment(id:"source",fileName:"sample.csv",data:Data("sample".utf8))
        let mapping=CSVMapping(date:"Posted",merchant:"Payee",amount:"Value")
        XCTAssertThrowsError(try store.mutate(label:"Invalid import",attachment:attachment,mappingKey:"checking:csv",mapping:mapping) {
            $0.transactions.append(.init(accountID:"unknown",date:"2026-10-29",merchant:"Invalid",amount:3))
        })
        XCTAssertTrue(store.document.attachments.isEmpty)
        XCTAssertTrue(store.document.importMappings.isEmpty)
        try store.mutate(label:"Valid import",attachment:attachment,mappingKey:"checking:csv",mapping:mapping) {
            $0.transactions.append(.init(id:"imported",accountID:"checking",date:"2026-10-29",merchant:"Imported",amount:3,categoryID:"food"))
        }
        let reopened=try VaultStore(url:url(),environmentID:"environment-a",key:key)
        XCTAssertEqual(reopened.document.attachments.first?.data,attachment.data)
        XCTAssertEqual(reopened.document.importMappings["checking:csv"],mapping)
        XCTAssertEqual(reopened.document.state.transactions.count,1)
    }
    func testInitialAndMetadataStateMustPassFinancialValidation() throws {
        var invalid=state();invalid.transactions=[.init(accountID:"unknown",date:"2026-10-29",merchant:"Invalid",amount:5)]
        XCTAssertThrowsError(try VaultStore(url:url("invalid.sqlite"),environmentID:"a",key:key,initial:invalid))
        let store=try vault()
        XCTAssertThrowsError(try store.replaceMetadata { $0.state=invalid })
        XCTAssertTrue(store.document.state.transactions.isEmpty)
    }
    func testBackupEnvironmentIdentityMustMatchExplicitReplacementTarget() throws {
        let document=VaultDocument(environmentID:"environment-a",state:state())
        let data=try PortableBackup.encrypt(document,password:"correct horse battery")
        XCTAssertNoThrow(try PortableBackup.decrypt(data,password:"correct horse battery",expectedEnvironmentID:"environment-a"))
        XCTAssertThrowsError(try PortableBackup.decrypt(data,password:"correct horse battery",expectedEnvironmentID:"environment-b")) { error in
            XCTAssertTrue(error.localizedDescription.contains("ENVIRONMENT_MISMATCH"))
        }
    }

    func testOrdinaryDecimalCentsRemainExactAcrossEveryStoragePath() throws {
        let store=try vault()
        for (i,text) in ["42.17","0.1","12.34","71.23"].enumerated() {
            let value=Decimal(string:text)!,id="cents-\(i)"
            let change=try store.mutate(label:"Create cents") { $0.transactions.append(.init(id:id,accountID:"checking",date:"2026-10-29",merchant:"Cents",amount:value,categoryID:"food")) }
            XCTAssertEqual(store.document.state.transactions.first{$0.id==id}?.amount,value)
            let edit=try store.mutate(label:"Edit note") { if let index=$0.transactions.firstIndex(where:{$0.id==id}){$0.transactions[index].notes="edited"} }
            let preview=try store.previewUndo(changeID:edit.changeID)
            XCTAssertEqual(preview.transactions.first{$0.id==id}?.amount,value)
            try store.undo(changeID:edit.changeID)
            XCTAssertEqual(store.document.state.transactions.first{$0.id==id}?.amount,value)
            XCTAssertFalse(change.changeID.isEmpty)
        }
        let reopened=try VaultStore(url:url(),environmentID:"environment-a",key:key)
        XCTAssertEqual(reopened.document.state.transactions.map(\.amount),["42.17","0.1","12.34","71.23"].map{Decimal(string:$0)!})
    }
    func testLegacySchemaOneDefaultsOnlyNewMetadataFields() throws {
        var document=VaultDocument(environmentID:"a",state:state())
        document.state.transactions=[.init(id:"t",accountID:"checking",date:"2026-10-29",merchant:"Legacy",amount:Decimal(string:"42.17")!)]
        var tree=try JSONDecoder().decode(JSONValue.self,from:JSONEncoder().encode(document)).objectValue!
        tree.removeValue(forKey:"importMappings");tree.removeValue(forKey:"savedFilters")
        var stateTree=tree["state"]!.objectValue!
        for key in ["investmentActivities","valuations","exchangeRates"] {stateTree.removeValue(forKey:key)}
        var transaction=stateTree["transactions"]!.arrayValue![0].objectValue!;transaction.removeValue(forKey:"tags")
        stateTree["transactions"] = .array([.object(transaction)]);tree["state"] = .object(stateTree)
        let decoded=try JSONDecoder().decode(VaultDocument.self,from:JSONEncoder().encode(JSONValue.object(tree)))
        XCTAssertTrue(decoded.importMappings.isEmpty);XCTAssertTrue(decoded.savedFilters.isEmpty)
        XCTAssertTrue(decoded.state.transactions[0].tags.isEmpty)
        XCTAssertEqual(decoded.state.transactions[0].amount,Decimal(string:"42.17")!)
        transaction.removeValue(forKey:"amount");stateTree["transactions"] = .array([.object(transaction)]);tree["state"] = .object(stateTree)
        XCTAssertThrowsError(try JSONDecoder().decode(VaultDocument.self,from:JSONEncoder().encode(JSONValue.object(tree))))
    }
    func testEnvironmentRegistryRoundTripRenameArchiveAndIdentityGuards() throws {
        var registry=EnvironmentRegistry()
        registry.environments=[.init(id:"latrell",name:"Latrell"),.init(id:"wife",name:"Latrell’s wife")]
        registry.selectedID="latrell";try registry.save(at:directory)
        registry=try EnvironmentRegistry.read(at:directory)
        XCTAssertEqual(registry.environments.map(\.id),["latrell","wife"])
        registry.environments[0].name="Personal";registry.environments[1].archived=true;try registry.save(at:directory)
        let reopened=try EnvironmentRegistry.read(at:directory)
        XCTAssertEqual(reopened.environments[0].id,"latrell");XCTAssertTrue(reopened.environments[1].archived)
        registry.environments.append(.init(id:"latrell",name:"Duplicate"));XCTAssertThrowsError(try registry.save(at:directory));registry.environments.removeLast()
        registry.environments[0].id="../escape";XCTAssertThrowsError(try registry.save(at:directory))
        XCTAssertEqual(try EnvironmentRegistry.read(at:directory).environments[0].id,"latrell")
    }

    func testChangingAccountCurrencyOrBalanceMethodCannotRewriteHistory() throws {
        let store=try vault()
        XCTAssertThrowsError(try store.mutate(label:"Currency reinterpretation"){$0.accounts[0].currency="EUR"})
        XCTAssertThrowsError(try store.mutate(label:"Switch balance model"){$0.accounts[0].valuationMode = .manual;$0.accounts[0].manualValue=1000;$0.accounts[0].valuationDate="2026-10-29"})
        XCTAssertThrowsError(try store.replaceMetadata{$0.state.accounts[0].openingBalance=2000})
        XCTAssertEqual(store.document.state.accounts[0].openingBalance,1000)
    }
    func testValuationChangesInvalidateAccountReconciliation() throws {
        var initial=state();initial.accounts=[.init(id:"asset",name:"Home",kind:.asset,valuationMode:.manual,manualValue:1000,valuationDate:"2026-09-30")]
        initial.reconciliations=[.init(id:"rec",accountID:"asset",date:"2026-09-30",statementBalance:1000,ledgerBalance:1000)]
        let store=try VaultStore(url:url(),environmentID:"environment-a",key:key,initial:initial)
        try store.mutate(label:"Backdated value"){$0.valuations.append(.init(accountID:"asset",date:"2026-09-01",value:900))}
        XCTAssertTrue(store.document.state.reconciliations[0].isStale)
    }

}
