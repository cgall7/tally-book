import Foundation
import CryptoKit
import Security
import CSQLCipher

public enum VaultError: Error, LocalizedError {
    case message(String)
    public var errorDescription: String? { if case .message(let m)=self { return m }; return nil }
}
public struct EnvironmentInfo: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var isDemo: Bool
    public var archived: Bool
    public var createdAt: String
    public init(id:String=UUID().uuidString,name:String,isDemo:Bool=false,archived:Bool=false,createdAt:String=ISO8601DateFormatter().string(from:Date())) { self.id=id;self.name=name;self.isDemo=isDemo;self.archived=archived;self.createdAt=createdAt }
}
public struct EnvironmentRegistry: Codable, Sendable {
    public var environments: [EnvironmentInfo] = []
    public var selectedID: String?
    public init() {}
    public static func read(at root:URL) throws -> Self {
        let url=root.appendingPathComponent("environments.json")
        guard FileManager.default.fileExists(atPath:url.path) else { return Self() }
        let registry=try JSONDecoder().decode(Self.self,from:Data(contentsOf:url));try registry.validate();return registry
    }
    public func save(at root:URL) throws {
        try validate()
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let url=root.appendingPathComponent("environments.json")
        try JSONEncoder().encode(self).write(to:url,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
    }
    public func validate() throws {
        guard Set(environments.map(\.id)).count == environments.count else { throw VaultError.message("The environment registry contains duplicate identities.") }
        for environment in environments {
            guard environment.id.range(of: #"^[A-Za-z0-9_-]{1,128}$"#, options:.regularExpression) != nil,
                  !environment.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
                throw VaultError.message("The environment registry contains an invalid identity or name.")
            }
        }
        if let selectedID, !environments.contains(where: { $0.id == selectedID }) { throw VaultError.message("The selected environment does not exist in the registry.") }
    }

}
public enum KeychainKeys {
    private static let service="com.tallybook.finance.vault"
    /// The service name this app used while it was called Hearth. Older vaults keep their
    /// key there; `read` falls back to it and re-files the key under the new name so a
    /// rename never locks anyone out of an environment created before it.
    private static let legacyService="com.hearth.finance.vault"
    public static func random(count:Int=32) throws -> Data {
        var bytes=[UInt8](repeating:0,count:count)
        guard SecRandomCopyBytes(kSecRandomDefault,count,&bytes)==errSecSuccess else { throw VaultError.message("Could not generate secure randomness") }
        return Data(bytes)
    }
    public static func store(_ data:Data,for id:String) throws {
        let query:[String:Any]=[kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:id,kSecAttrSynchronizable as String:false]
        SecItemDelete(query as CFDictionary)
        var item=query; item[kSecValueData as String]=data;
        #if os(iOS)
        item[kSecAttrAccessible as String]=kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #else
        item[kSecAttrAccessible as String]=kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        #endif
        let status=SecItemAdd(item as CFDictionary,nil)
        guard status==errSecSuccess else { throw VaultError.message("Keychain could not store the vault key (\(status)).") }
    }
    public static func read(for id:String) throws -> Data {
        var value:CFTypeRef?
        let status=SecItemCopyMatching(query(for:id,service:service) as CFDictionary,&value)
        if status==errSecItemNotFound {
            var legacy:CFTypeRef?
            if SecItemCopyMatching(query(for:id,service:legacyService) as CFDictionary,&legacy)==errSecSuccess,
               let data=legacy as? Data {
                try? store(data,for:id)   // re-file under the new name; the old item stays as a fallback
                return data
            }
        }
        if status==errSecUserCanceled || status==errSecAuthFailed || status==errSecInteractionNotAllowed {
            #if os(iOS)
            throw VaultError.message("Unlock this iPhone and retry opening the local ledger.")
            #else
            throw VaultError.message("macOS would not let Tally Book read this environment’s key from your login keychain (\(status)). If a password prompt appeared, choose Always Allow so this copy of Tally Book is remembered. Nothing is lost either way; the vault is untouched.")
            #endif
        }
        guard status==errSecSuccess,let data=value as? Data else { throw VaultError.message("The key for this environment is unavailable in Keychain (\(status)). Restore an encrypted backup to recover it.") }
        #if os(iOS)
        let update = SecItemUpdate([kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:id,kSecAttrSynchronizable as String:false] as CFDictionary, [kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as CFDictionary)
        guard update == errSecSuccess else { throw VaultError.message("Could not protect this device's vault key (\(update)).") }
        #endif
        return data
    }
    private static func query(for id:String,service:String)->[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:id,kSecReturnData as String:true,kSecMatchLimit as String:kSecMatchLimitOne,kSecAttrSynchronizable as String:false]
    }
    public static func remove(for id:String) {
        SecItemDelete([kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:id] as CFDictionary)
        SecItemDelete([kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:legacyService,kSecAttrAccount as String:id] as CFDictionary)
    }
}
public struct AgentGrant: Codable, Identifiable, Sendable {
    public var id:String
    public var name:String
    public var tokenHash:String
    public var readOnly:Bool
    public var scopes:[String]
    public var accountIDs:[String]
    public var maxBatch:Int
    public var isRevoked:Bool
    public var createdAt:String
    public init(id:String=UUID().uuidString,name:String,token:String,readOnly:Bool,scopes:[String]=["transactions","budgets","goals","valuations","imports"],accountIDs:[String]=[],maxBatch:Int=100) { self.id=id;self.name=name;self.tokenHash=Self.hash(token);self.readOnly=readOnly;self.scopes=scopes;self.accountIDs=accountIDs;self.maxBatch=maxBatch;self.isRevoked=false;self.createdAt=ISO8601DateFormatter().string(from:Date()) }
    public static func hash(_ token:String)->String { SHA256.hash(data:Data(token.utf8)).map{String(format:"%02x",$0)}.joined() }
    public func authenticates(_ token:String)->Bool {
        let a=Array(tokenHash.utf8),b=Array(Self.hash(token).utf8)
        guard a.count==b.count else{return false}; return zip(a,b).reduce(UInt8(0)){$0 | ($1.0 ^ $1.1)} == 0 && !isRevoked
    }
}
public struct RecordPatch:Codable,Sendable { public var collection:String; public var recordID:String?; public var before:Data?; public var after:Data? }
public struct AuditEntry:Codable,Identifiable,Sendable {
    public var id:String;public var date:String;public var actor:String;public var label:String;public var patches:[RecordPatch];public var undone:Bool;public var undoOf:String?
}
public struct MutationResult:Codable,Sendable { public var changeID:String;public var revision:Int;public var affectedIDs:[String] }
public struct MutationReceipt:Codable,Sendable { var fingerprint:String;var result:MutationResult;var response:BrokerResponse? = nil }
public struct StoredAttachment:Codable,Identifiable,Sendable { public var id:String;public var fileName:String;public var data:Data;public init(id:String=UUID().uuidString,fileName:String,data:Data){self.id=id;self.fileName=fileName;self.data=data} }
public struct VaultDocument:Codable,Sendable {
    public var environmentID:String
    public var backupSourceDevice: String?
    public var backupCreatedAt: Date?
    public internal(set) var localBackupStatus: VaultBackupStatus?
    public var revision:Int = 0
    public var state:FinanceState
    public var history:[AuditEntry] = []
    public var grants:[AgentGrant] = []
    public var receipts:[String:MutationReceipt] = [:]
    public var attachments:[StoredAttachment] = []
    public var importMappings:[String:CSVMapping] = [:]
    public internal(set) var historicalMerchantAliases: [HistoricalMerchantAlias] = []
    public var reviewSnoozes: [String: String] = [:]
    public var savedFilters:[SavedTransactionFilter] = []
    /// Requests Tally Book has sent off this Mac. Not financial state: no revisions, no undo.
    public var egress:[EgressRecord] = []
    /// The last inbox file seen per connection. Also not financial state: a scan
    /// is an observation, so it must not create audit entries or undo steps.
    public var connectionSeen:[String:StatementObservation] = [:]
    public init(environmentID:String,state:FinanceState){self.environmentID=environmentID;self.state=state}
    private enum CodingKeys: String, CodingKey { case environmentID, backupSourceDevice, backupCreatedAt, localBackupStatus, revision, state, history, grants, receipts, attachments, importMappings, savedFilters, historicalMerchantAliases, reviewSnoozes, egress, connectionSeen }
    public init(from decoder:Decoder) throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        environmentID=try c.decode(String.self,forKey:.environmentID)
        backupSourceDevice=try c.decodeIfPresent(String.self, forKey: .backupSourceDevice)
        backupCreatedAt=try c.decodeIfPresent(Date.self, forKey: .backupCreatedAt)
        localBackupStatus = try c.decodeIfPresent(VaultBackupStatus.self, forKey: .localBackupStatus)
        state=try c.decode(FinanceState.self,forKey:.state)
        revision=try c.decodeIfPresent(Int.self,forKey:.revision) ?? 0
        history=try c.decodeIfPresent([AuditEntry].self,forKey:.history) ?? []
        grants=try c.decodeIfPresent([AgentGrant].self,forKey:.grants) ?? []
        receipts=try c.decodeIfPresent([String:MutationReceipt].self,forKey:.receipts) ?? [:]
        attachments=try c.decodeIfPresent([StoredAttachment].self,forKey:.attachments) ?? []
        importMappings=try c.decodeIfPresent([String:CSVMapping].self,forKey:.importMappings) ?? [:]
        historicalMerchantAliases = try c.decodeIfPresent([HistoricalMerchantAlias].self, forKey: .historicalMerchantAliases) ?? []
        reviewSnoozes = try c.decodeIfPresent([String: String].self, forKey: .reviewSnoozes) ?? [:]
        savedFilters=try c.decodeIfPresent([SavedTransactionFilter].self,forKey:.savedFilters) ?? []
        egress=try c.decodeIfPresent([EgressRecord].self,forKey:.egress) ?? []
        connectionSeen=try c.decodeIfPresent([String:StatementObservation].self,forKey:.connectionSeen) ?? [:]
    }

}
private let sqliteTransient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
public final class VaultStore {
    public let environmentID:String
    public let url:URL
    private var db:OpaquePointer?
    public private(set) var document:VaultDocument
    public private(set) var cipherVersion:String = ""
    public init(url:URL,environmentID:String,key:Data,initial:FinanceState?=nil) throws {
        guard key.count==32 else{throw VaultError.message("A 256-bit vault key is required.")}
        self.url=url;self.environmentID=environmentID;self.document=VaultDocument(environmentID:environmentID,state:initial ?? FinanceState())
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        guard sqlite3_open_v2(url.path,&db,SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,nil)==SQLITE_OK else {throw VaultError.message("Cannot open the local vault")}
        do {
            let hex=key.map{String(format:"%02x",$0)}.joined()
            try execute("PRAGMA key = \"x'\(hex)'\";")
            cipherVersion=try scalar("PRAGMA cipher_version;") ?? ""
            guard !cipherVersion.isEmpty else{throw VaultError.message("Encryption is unavailable; refusing to open a plaintext database.")}
            try execute("PRAGMA cipher_memory_security=ON; PRAGMA foreign_keys=ON; PRAGMA journal_mode=DELETE; PRAGMA secure_delete=ON;")
            sqlite3_busy_timeout(db,5000)
            try execute("CREATE TABLE IF NOT EXISTS vault (id INTEGER PRIMARY KEY CHECK(id=1), payload BLOB NOT NULL, schema_version INTEGER NOT NULL);")
            var stmt:OpaquePointer?;defer{sqlite3_finalize(stmt)}
            guard sqlite3_prepare_v2(db,"SELECT payload, schema_version FROM vault WHERE id=1",-1,&stmt,nil)==SQLITE_OK else {throw error()}
            if sqlite3_step(stmt)==SQLITE_ROW {
                guard sqlite3_column_int(stmt,1)==1 else{throw VaultError.message("This vault uses an unsupported schema version.")}
                let n=Int(sqlite3_column_bytes(stmt,0));guard let ptr=sqlite3_column_blob(stmt,0) else{throw VaultError.message("The vault is empty or corrupt.")}
                document=try JSONDecoder().decode(VaultDocument.self,from:Data(bytes:ptr,count:n))
                guard document.environmentID==environmentID else{throw VaultError.message("ENVIRONMENT_MISMATCH")}
                try FinanceEngine.validate(document.state)
            } else {
                guard initial != nil else{throw VaultError.message("No data exists for this environment.")}
                try FinanceEngine.validate(document.state)
                try save(document)
            }
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
        } catch { sqlite3_close(db);db=nil;throw error }
    }
    deinit { sqlite3_close(db) }
    private func error()->VaultError{ .message(db.map{String(cString:sqlite3_errmsg($0))} ?? "Vault closed") }
    private func execute(_ sql:String)throws{guard sqlite3_exec(db,sql,nil,nil,nil)==SQLITE_OK else{throw error()}}
    private func scalar(_ sql:String)throws->String?{var s:OpaquePointer?;defer{sqlite3_finalize(s)};guard sqlite3_prepare_v2(db,sql,-1,&s,nil)==SQLITE_OK else{throw error()};guard sqlite3_step(s)==SQLITE_ROW,let p=sqlite3_column_text(s,0)else{return nil};return String(cString:p)}
    private func save(_ next:VaultDocument)throws {
        let bytes=try JSONEncoder().encode(next)
        try execute("BEGIN IMMEDIATE")
        do {
            var s:OpaquePointer?;defer{sqlite3_finalize(s)}
            guard sqlite3_prepare_v2(db,"INSERT INTO vault(id,payload,schema_version) VALUES(1,?,1) ON CONFLICT(id) DO UPDATE SET payload=excluded.payload,schema_version=1",-1,&s,nil)==SQLITE_OK else{throw error()}
            bytes.withUnsafeBytes { raw in _=sqlite3_bind_blob(s,1,raw.baseAddress,Int32(raw.count),sqliteTransient) }
            guard sqlite3_step(s)==SQLITE_DONE else{throw error()};try execute("COMMIT");document=next
        }catch{try? execute("ROLLBACK");throw error}
    }
    /// Records one outbound request. Deliberately outside `mutate`: the ledger is
    /// not financial state, so it never enters change history or undo.
    @discardableResult public func appendEgress(_ record:EgressRecord)throws->[EgressRecord]{
        var next=document
        next.egress=EgressLedger.appending(record,to:next.egress)
        try save(next)
        return next.egress
    }
    /// Records what the inbox last saw for a connection. Outside `mutate` by
    /// design: a scan observes, it does not change the ledger.
    @discardableResult public func recordSeen(_ observation:StatementObservation)throws->[String:StatementObservation]{
        var next=document
        next.connectionSeen[observation.connectionID]=observation
        try save(next)
        return next.connectionSeen
    }
    /// Restore only into an unused phone ledger, in a single encrypted write.
    public func restoreEmptyLedger(from backup: VaultDocument) throws {
        guard document.revision == 0, document.state == FinanceState() else {
            throw VaultError.message("Recovery requires an empty phone ledger.")
        }
        try FinanceEngine.validate(backup.state)
        var restored = backup
        restored.environmentID = environmentID
        restored.localBackupStatus = nil
        restored.grants = []
        restored.receipts = [:]
        try save(restored)
    }

    public func replaceMetadata(_ body:(inout VaultDocument)throws->Void)throws{var next=document;try body(&next);guard next.environmentID==environmentID else{throw VaultError.message("ENVIRONMENT_MISMATCH")};guard next.state==document.state else{throw VaultError.message("Financial changes must use an audited domain command.")};try save(next)}
    @discardableResult public func mutate(label:String,actor:String="You",idempotencyKey:String?=nil,fingerprint:String="",attachment:StoredAttachment?=nil,mappingKey:String?=nil,mapping:CSVMapping?=nil,additionalAttachments:[StoredAttachment]=[],receiptResponse:((MutationResult)->BrokerResponse)?=nil,_ body:(inout FinanceState)throws->Void)throws->MutationResult {
        let receiptKey=idempotencyKey.map{actor+":"+$0}
        if let receiptKey,let r=document.receipts[receiptKey] { guard r.fingerprint==fingerprint else{throw VaultError.message("IDEMPOTENCY_CONFLICT")};return r.result }
        var next=document;let before=next.state;try body(&next.state)
        try Self.validateAccountingTransitions(before:before,after:next.state)
        try Self.validateConnectionChanges(before: before, after: next.state)
        for item in (attachment.map{[$0]} ?? []) + additionalAttachments {
            guard !next.attachments.contains(where: { $0.id == item.id }) else { throw VaultError.message("An attachment with this identity already exists.") }
            next.attachments.append(item)
        }
        if let mappingKey, let mapping { next.importMappings[mappingKey] = mapping }
        var patches=try Self.diff(before,next.state)
        for index in Self.affectedReconciliations(before: before, after: next.state, patches: patches) {
            next.state.reconciliations[index].isStale = true
        }
        next.state=try Self.bumpRevisions(before:before,after:next.state)
        try FinanceEngine.validate(next.state)
        patches=try Self.diff(before,next.state)
        let id=UUID().uuidString;next.revision += 1
        let result=MutationResult(changeID:id,revision:next.revision,affectedIDs:patches.compactMap{$0.recordID})
        next.history.append(AuditEntry(id:id,date:ISO8601DateFormatter().string(from:Date()),actor:actor,label:label,patches:patches,undone:false,undoOf:nil))
        if let receiptKey{next.receipts[receiptKey]=MutationReceipt(fingerprint:fingerprint,result:result,response:receiptResponse?(result))}
        try save(next);return result
    }
    @discardableResult public func undo(changeID:String,actor:String="You",idempotencyKey:String?=nil,fingerprint:String="")throws->MutationResult {
        let receiptKey=idempotencyKey.map{actor+":"+$0}
        if let receiptKey,let r=document.receipts[receiptKey] { guard r.fingerprint==fingerprint else{throw VaultError.message("IDEMPOTENCY_CONFLICT")};return r.result }
        guard let index=document.history.firstIndex(where:{$0.id==changeID}),!document.history[index].undone else{throw VaultError.message("This change cannot be undone.")}
        let entry=document.history[index]
        let restored=try Self.previewUndo(changeID:changeID,document:document)
        var next=document;next.state=try Self.bumpRevisions(before:document.state,after:restored);try FinanceEngine.validate(next.state);next.revision += 1
        next.history[index].undone=true
        let id=UUID().uuidString
        next.history.append(AuditEntry(id:id,date:ISO8601DateFormatter().string(from:Date()),actor:actor,label:"Undo: "+entry.label,patches:try Self.diff(document.state,next.state),undone:false,undoOf:entry.id))
        let result=MutationResult(changeID:id,revision:next.revision,affectedIDs:entry.patches.compactMap{$0.recordID})
        if let receiptKey {next.receipts[receiptKey]=MutationReceipt(fingerprint:fingerprint,result:result)}
        try save(next);return result
    }

    /// Validates the exact candidate used by undo, without persisting it.
    @discardableResult public func previewUndo(changeID:String)throws->FinanceState {
        try Self.previewUndo(changeID:changeID,document:document)
    }

    public static func previewUndo(changeID:String,document:VaultDocument)throws->FinanceState {
        guard let entry=document.history.first(where:{$0.id==changeID}),!entry.undone else{throw VaultError.message("This change cannot be undone.")}
        guard !entry.patches.isEmpty else { throw VaultError.message("This change has no recorded edits to undo.") }
        var restored=document.state
        let groups=Dictionary(grouping:entry.patches,by: \.collection)
        for (collection,patches) in groups {
            switch collection {
            case "accounts":try apply(patches,to:&restored.accounts)
            case "categories":try apply(patches,to:&restored.categories)
            case "transactions":try apply(patches,to:&restored.transactions)
            case "budgets":try apply(patches,to:&restored.budgets)
            case "everydayBudgets": try apply(patches, to: &restored.everydayBudgets)
            case "holdings":try apply(patches,to:&restored.holdings)
            case "goals":try apply(patches,to:&restored.goals)
            case "recurring":try apply(patches,to:&restored.recurring)
            case "rules":try apply(patches,to:&restored.rules)
            case "reconciliations":try apply(patches,to:&restored.reconciliations)
            case "importBatches":try apply(patches,to:&restored.importBatches)
            case "investmentActivities":try apply(patches,to:&restored.investmentActivities)
            case "exchangeRates":try apply(patches,to:&restored.exchangeRates)
            case "valuations":try apply(patches,to:&restored.valuations)
            case "payees":try apply(patches,to:&restored.payees)
            case "importProfiles":try apply(patches,to:&restored.importProfiles)
            case "connections":try apply(patches,to:&restored.connections)
            case "schemaVersion":try applyScalar(patches,to:&restored.schemaVersion)
            case "currency":try applyScalar(patches,to:&restored.currency)
            case "householdName":try applyScalar(patches,to:&restored.householdName)
            default:throw VaultError.message("This audit entry uses an unsupported data collection.")
            }
        }
        try FinanceEngine.validate(restored)
        try validateConnectionChanges(before: document.state, after: restored)
        // A later statement is independent evidence. Never leave it apparently verified
        // against a balance that undo would change, including a restored stale flag.
        var indices = Set(affectedReconciliations(before: document.state, after: restored, patches: entry.patches))
        if let comparisons = groups["reconciliations"] {
            let ids = Set(comparisons.compactMap(\.recordID))
            indices.formUnion(restored.reconciliations.indices.filter { ids.contains(restored.reconciliations[$0].id) })
        }
        for index in indices.sorted() {
            let record = restored.reconciliations[index]
            guard !record.isStale, record.difference == 0,
                  let account = restored.accounts.first(where: { $0.id == record.accountID }) else { continue }
            guard FinanceEngine.balance(account, in: restored, asOf: record.date) == record.ledgerBalance else {
                throw VaultError.message("UNDO_CONFLICT: This would change the reconciled balance for \(account.name) on \(record.date). Review that statement first.")
            }
        }
        return restored
    }
    /// Use both versions of a posting so moves between dates or accounts and both
    /// legs of transfers affect the right statements in either direction.
    private static func affectedReconciliations(before: FinanceState, after: FinanceState, patches: [RecordPatch]) -> [Int] {
        guard !after.reconciliations.isEmpty else { return [] }
        func ids(_ collection: String) -> Set<String> {
            Set(patches.compactMap { $0.collection == collection ? $0.recordID : nil })
        }
        var accounts = ids("accounts")
        let holdings = ids("holdings"), activities = ids("investmentActivities"), valuations = ids("valuations")
        var transactions = ids("transactions")
        // Assigning a category in Home leaves every posting to a bank account
        // intact. Keep its statement evidence, including on undo. Any other
        // edit (including a move, split, status or amount change) still counts.
        if !transactions.isEmpty {
            let originals = Dictionary(before.transactions.lazy.filter { transactions.contains($0.id) }.map { ($0.id, $0) },
                                       uniquingKeysWith: { first, _ in first })
            for entry in after.transactions where transactions.contains(entry.id) {
                guard var old = originals[entry.id], old.categoryID != entry.categoryID else { continue }
                old.categoryID = entry.categoryID
                old.revision = entry.revision
                if old == entry { transactions.remove(entry.id) }
            }
        }
        var earliest: [String: String] = [:]
        for state in [before, after] {
            for item in state.holdings where holdings.contains(item.id) { accounts.insert(item.accountID) }
            for item in state.investmentActivities where activities.contains(item.id) { accounts.insert(item.accountID) }
            for item in state.valuations where valuations.contains(item.id) { accounts.insert(item.accountID) }
            guard !transactions.isEmpty else { continue }
            for item in state.transactions where transactions.contains(item.id) {
                for accountID in [item.accountID, item.destinationAccountID].compactMap({ $0 }) {
                    earliest[accountID] = min(earliest[accountID] ?? item.date, item.date)
                }
            }
        }
        return after.reconciliations.indices.filter { index in
            let record = after.reconciliations[index]
            return accounts.contains(record.accountID) || (earliest[record.accountID].map { $0 <= record.date } ?? false)
        }
    }

    /// Older vaults may already contain a dangling connection. Allow unrelated
    /// edits while rejecting new broken links, including undo of a linked account.
    private static func validateConnectionChanges(before: FinanceState, after: FinanceState) throws {
        guard !after.connections.isEmpty, before.connections != after.connections || before.accounts != after.accounts else { return }
        let accounts = Set(after.accounts.map(\.id))
        var ids = Set<String>()
        for connection in after.connections {
            guard ids.insert(connection.id).inserted else { throw VaultError.message("Duplicate statement connection.") }
            if !accounts.contains(connection.accountID),
               before.accounts.contains(where: { $0.id == connection.accountID }) || !before.connections.contains(connection) {
                throw VaultError.message("A statement connection needs an existing account. Update or remove the connection first.")
            }
        }
    }

    private static func validateAccountingTransitions(before:FinanceState,after:FinanceState)throws {
        if before.currency != after.currency && (!before.accounts.isEmpty || !before.transactions.isEmpty || !before.budgets.isEmpty || !before.everydayBudgets.isEmpty || !before.goals.isEmpty) {
            throw VaultError.message("Changing the base currency would reinterpret existing amounts. Create a new environment for a different base currency.")
        }
        for account in after.accounts {
            guard let old=before.accounts.first(where:{$0.id==account.id}) else{continue}
            let history=old.openingBalance != 0 || old.manualValue != nil || before.transactions.contains{$0.accountID==old.id || $0.destinationAccountID==old.id} || before.holdings.contains{$0.accountID==old.id} || before.valuations.contains{$0.accountID==old.id} || before.investmentActivities.contains{$0.accountID==old.id}
            if history && old.currency != account.currency {throw VaultError.message("An account with financial history cannot change currency. Create a separate account to preserve the original amounts.")}
            if history && old.valuationMode != account.valuationMode && !(old.valuationMode == .ledger && account.valuationMode == .holdings) {
                throw VaultError.message("Changing this balance method would rewrite historical balances. Keep its current method or create a separate account with an explicit opening balance.")
            }
        }
    }

    // Compare typed records first. Encode only changed audit records with Codable, which
    // preserves Decimal exactly and avoids an O(n) JSON tree allocation for every edit.
    private static func encode<T:Encodable>(_ value:T)throws->Data{
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys];return try encoder.encode(value)
    }
    private static func apply<T:Codable & Equatable & Identifiable>(_ patches:[RecordPatch],to records:inout [T])throws where T.ID == String {
        var indexed=Dictionary(records.map{($0.id,$0)},uniquingKeysWith:{$1})
        let originalIDs=Set(records.map(\.id));var additions:[String]=[]
        for patch in patches {
            guard let id=patch.recordID else{throw VaultError.message("Invalid record audit entry")}
            let expected=try patch.after.map{try JSONDecoder().decode(T.self,from:$0)}
            guard indexed[id]==expected else{throw VaultError.message("UNDO_CONFLICT: A record changed after this action.")}
            if let bytes=patch.before {
                let value=try JSONDecoder().decode(T.self,from:bytes)
                guard value.id==id else{throw VaultError.message("Invalid record audit identity")}
                indexed[id]=value
                if !originalIDs.contains(id){additions.append(id)}
            }else{indexed.removeValue(forKey:id)}
        }
        records=records.compactMap{indexed[$0.id]} + additions.compactMap{indexed[$0]}
    }
    private static func applyScalar<T:Codable & Equatable>(_ patches:[RecordPatch],to value:inout T)throws{
        guard patches.count==1,let before=patches[0].before,let after=patches[0].after else{throw VaultError.message("Invalid scalar audit entry")}
        guard try JSONDecoder().decode(T.self,from:after)==value else{throw VaultError.message("UNDO_CONFLICT")}
        value=try JSONDecoder().decode(T.self,from:before)
    }
    private static func bump<T:Identifiable & Equatable>(_ previous:[T],_ next:inout [T],revision:WritableKeyPath<T,Int>) where T.ID == String {
        guard previous != next else{return}
        let old=Dictionary(previous.map{($0.id,$0)},uniquingKeysWith:{$1})
        for i in next.indices {if let prior=old[next[i].id],prior != next[i]{next[i][keyPath:revision]=prior[keyPath:revision]+1}}
    }
    private static func bumpRevisions(before:FinanceState,after:FinanceState)throws->FinanceState{
        var next=after
        bump(before.accounts,&next.accounts,revision: \.revision)
        bump(before.connections,&next.connections,revision: \.revision)
        bump(before.transactions,&next.transactions,revision: \.revision)
        bump(before.budgets,&next.budgets,revision: \.revision)
        bump(before.holdings,&next.holdings,revision: \.revision)
        bump(before.goals,&next.goals,revision: \.revision)
        bump(before.investmentActivities,&next.investmentActivities,revision: \.revision)
        return next
    }
    private static func changes<T:Codable & Equatable & Identifiable>(_ old:[T],_ new:[T],collection:String)throws->[RecordPatch] where T.ID == String {
        guard old != new else{return []}
        let previous=Dictionary(old.map{($0.id,$0)},uniquingKeysWith:{$1})
        let newIDs=Set(new.map(\.id));var result:[RecordPatch]=[]
        for record in new where previous[record.id] != record {
            result.append(RecordPatch(collection:collection,recordID:record.id,before:try previous[record.id].map{try encode($0)},after:try encode(record)))
        }
        for record in old where !newIDs.contains(record.id) {result.append(RecordPatch(collection:collection,recordID:record.id,before:try encode(record),after:nil))}
        return result
    }
    private static func scalarChange<T:Codable & Equatable>(_ before:T,_ after:T,collection:String)throws->[RecordPatch]{
        before==after ? []:[RecordPatch(collection:collection,recordID:nil,before:try encode(before),after:try encode(after))]
    }
    private static func diff(_ before:FinanceState,_ after:FinanceState)throws->[RecordPatch]{
        var result:[RecordPatch]=[]
        result += try changes(before.accounts,after.accounts,collection:"accounts")
        result += try changes(before.categories,after.categories,collection:"categories")
        result += try changes(before.transactions,after.transactions,collection:"transactions")
        result += try changes(before.budgets,after.budgets,collection:"budgets")
        result += try changes(before.everydayBudgets, after.everydayBudgets, collection: "everydayBudgets")
        result += try changes(before.holdings,after.holdings,collection:"holdings")
        result += try changes(before.goals,after.goals,collection:"goals")
        result += try changes(before.recurring,after.recurring,collection:"recurring")
        result += try changes(before.rules,after.rules,collection:"rules")
        result += try changes(before.reconciliations,after.reconciliations,collection:"reconciliations")
        result += try changes(before.importBatches,after.importBatches,collection:"importBatches")
        result += try changes(before.investmentActivities,after.investmentActivities,collection:"investmentActivities")
        result += try changes(before.exchangeRates,after.exchangeRates,collection:"exchangeRates")
        result += try changes(before.valuations,after.valuations,collection:"valuations")
        result += try changes(before.payees,after.payees,collection:"payees")
        result += try changes(before.importProfiles,after.importProfiles,collection:"importProfiles")
        result += try changes(before.connections,after.connections,collection:"connections")
        result += try scalarChange(before.schemaVersion,after.schemaVersion,collection:"schemaVersion")
        result += try scalarChange(before.currency,after.currency,collection:"currency")
        result += try scalarChange(before.householdName,after.householdName,collection:"householdName")
        return result
    }

}

public struct BackupEnvelope:Codable{var format:String;var version:Int;var salt:Data;var iterations:Int;var sealed:Data}
public enum PortableBackup {
    public static func encrypt(_ document:VaultDocument,password:String)throws->Data {
        guard password.count>=10 else{throw VaultError.message("Use a backup password with at least 10 characters.")}
        var copy=document;copy.backupCreatedAt=Date();copy.localBackupStatus=nil;copy.grants=[];copy.receipts=[:]
        #if os(macOS)
        copy.backupSourceDevice = Host.current().localizedName ?? "Mac"
        #elseif os(iOS)
        copy.backupSourceDevice = "iPhone"
        #endif
        let salt=try KeychainKeys.random(count:16),iterations=600_000
        let key=try derive(password,salt:salt,iterations:iterations)
        let box=try AES.GCM.seal(JSONEncoder().encode(copy),using:SymmetricKey(data:key))
        return try JSONEncoder().encode(BackupEnvelope(format:"tallybook-backup",version:1,salt:salt,iterations:iterations,sealed:box.combined!))
    }
    public static func decrypt(_ data:Data,password:String,expectedEnvironmentID:String?=nil)throws->VaultDocument {
        guard data.count<512_000_000 else{throw VaultError.message("Backup exceeds supported size")}
        let env=try JSONDecoder().decode(BackupEnvelope.self,from:data)
        guard env.format=="tallybook-backup",env.version==1,env.salt.count==16,env.iterations==600_000 else{throw VaultError.message("Unsupported or malformed backup")}
        var document: VaultDocument
        do {
            let plain = try AES.GCM.open(AES.GCM.SealedBox(combined:env.sealed), using:SymmetricKey(data:derive(password,salt:env.salt,iterations:env.iterations)))
            document = try JSONDecoder().decode(VaultDocument.self,from:plain)
            try FinanceEngine.validate(document.state)
        } catch {
            throw VaultError.message("The password is incorrect or the backup is damaged. No existing data was changed.")
        }
        if let expectedEnvironmentID, document.environmentID != expectedEnvironmentID {
            throw VaultError.message("ENVIRONMENT_MISMATCH: The backup belongs to a different environment. Restore it as a new environment instead.")
        }
        document.grants=[];document.receipts=[:]
        return document
    }

    /// Reopen a newly written vault with its independent key and verify the
    /// complete document before the caller registers the environment.
    public static func restoreVault(_ document: VaultDocument, to url: URL, environmentID: String, key: Data) throws -> VaultStore {
        guard environmentID != document.environmentID, !FileManager.default.fileExists(atPath: url.path) else {
            throw VaultError.message("Choose a new environment for this backup.")
        }
        var restored = document
        restored.environmentID = environmentID
        restored.localBackupStatus = nil
        restored.grants = []
        restored.receipts = [:]
        try writeRestoredVault(restored, to: url, key: key)
        let reopened = try VaultStore(url: url, environmentID: environmentID, key: key)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard try encoder.encode(reopened.document) == encoder.encode(restored) else {
            throw VaultError.message("The restored vault did not match the backup.")
        }
        return reopened
    }

    private static func writeRestoredVault(_ document: VaultDocument, to url: URL, key: Data) throws {
        let store = try VaultStore(url: url, environmentID: document.environmentID, key: key, initial: document.state)
        try store.replaceMetadata { $0 = document }
    }

    public static func verifyRestore(_ data: Data, password: String) throws {
        let document = try decrypt(data, password: password)
        let id = UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TallyBook-Verify-" + id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try restoreVault(document, to: directory.appendingPathComponent("vault.db"), environmentID: id, key: KeychainKeys.random())
    }

    private static func derive(_ password:String,salt:Data,iterations:Int)throws->Data {
        let bytes=Array(password.utf8);var output=[UInt8](repeating:0,count:32)
        let result=bytes.withUnsafeBytes{p in salt.withUnsafeBytes{s in tallybook_pbkdf2(p.baseAddress,bytes.count,s.baseAddress,salt.count,UInt32(iterations),&output,32)}}
        guard result==0 else{throw VaultError.message("Key derivation failed")};return Data(output)
    }
}
