import SwiftUI
import AppKit
import LocalAuthentication
import UniformTypeIdentifiers
import FinanceCore
import BankBridge

struct InboxException: Identifiable {
    let environmentID: String
    let file: URL
    let reason: String
    let accountID: String?
    let mapping: CSVMapping?
    let fingerprint: String?
    var id: URL { file }

    static func destinations(for file: URL, in state: FinanceState) -> Set<String> {
        let name = file.lastPathComponent
        let profiles = state.importProfiles.filter { $0.fileName?.lowercased() == name.lowercased() }
        let connections = state.connections.filter { Connections.matches(pattern: $0.filePattern, fileName: name) }
        return Set(profiles.map(\.accountID) + connections.map(\.accountID))
    }

    func validate(_ preview: ImportPreview) throws {
        guard preview.environmentID == environmentID, preview.fileHash == fingerprint,
              preview.fileName == file.lastPathComponent else {
            throw FinanceError.invalid("The file changed after the folder check. Check the folder again before reviewing it.")
        }
    }
}

@MainActor final class AppModel:ObservableObject {
    @Published var environments:[EnvironmentInfo] = []
    @Published var archivedEnvironments:[EnvironmentInfo] = []
    @Published var activeEnvironment:EnvironmentInfo? {
        didSet {
            if oldValue?.id != activeEnvironment?.id {
                clearTransientDetails()
                invalidateBridgeSession()
                ask.clearAll()
            }
        }
    }
    func makeAskActionContext(question:String, allowWeb:Bool, allowWrites:Bool) throws -> AskActionContext {
        guard let store=currentStore else { throw VaultError.message("ENVIRONMENT_LOCKED") }
        let ticket=BridgeOperationSession(sessionID:bridgeSessionID,store:store)
        let valid: @MainActor () -> Bool = { [weak self] in
            guard let self else{return false}
            return self.bridgeOperationIsCurrent(ticket)
        }
        return AskActionContext(execute: { tool,args in
            try Task.checkCancellation()
            guard valid() else{throw VaultError.message("STALE_ASK_OPERATION")}
            if tool == "lookup_property_value" {
                guard allowWeb,let url=args["source_url"]?.stringValue,let identity=args["property_identity"]?.stringValue else{throw VaultError.message("WEB_CONSENT_AND_SOURCE_REQUIRED")}
                let started=Date()
                _ = try PropertyLookup.validatedURL(url)
                do {
                    let result=try await PropertyLookup.fetch(sourceURL:url,propertyIdentity:identity)
                    try Task.checkCancellation()
                    guard valid() else{throw VaultError.message("STALE_ASK_OPERATION")}
                    _ = try store.appendEgress(EgressRecord(destination:"www.zillow.com",provider:"Zillow listing",model:"HTTPS",question:identity,request:url,response:"Listing checked; estimate unavailable",seconds:Date().timeIntervalSince(started)))
                    return result
                } catch {
                    guard valid() else{throw VaultError.message("STALE_ASK_OPERATION")}
                    _ = try store.appendEgress(EgressRecord(destination:"www.zillow.com",provider:"Zillow listing",model:"HTTPS",question:identity,request:url,outcome:"failed",detail:error.localizedDescription,seconds:Date().timeIntervalSince(started)))
                    throw error
                }
            }
            guard tool == "record_property_valuation" else{throw VaultError.message("UNKNOWN_TOOL")}
            let result=try PropertyValuationAction.record(arguments:args,store:store,question:question,allowWrites:allowWrites)
            self.refresh()
            return result
        },isValid:valid, historicalMerchantAliases:store.document.historicalMerchantAliases)
    }
    private var bridgeSessionID=UUID()
    private func invalidateBridgeSession(){bridgeSessionID=UUID();bridgeBusy=false}
    private func bridgeOperationIsCurrent(_ operation:BridgeOperationSession)->Bool {
        do{try operation.validate(sessionID:bridgeSessionID,activeEnvironmentID:activeEnvironment?.id,store:currentStore);return true}
        catch{return false}
    }
    @Published var state:FinanceState?
    @Published var spendingMonth: String?
    @Published var selectedPage = "Home" {
        didSet { if selectedPage != "Settings" { settingsDestination = nil } }
    }
    @Published var settingsDestination: SettingsDestination?
    func openSettings(_ destination: SettingsDestination) {
        settingsDestination = destination
        selectedPage = "Settings"
    }
    @Published var error:String?
    @Published var showingImport=false
    @Published var showingTransaction = false
    @Published var transactionFilter: SavedTransactionFilter?
    // Keep the current search only for this unlocked session.
    var lastTransactionView: SavedTransactionFilter?
    var transactionAnchor: String?
    var transactionSort: [KeyPathComparator<FinanceCore.Transaction>] = []
    var hasActiveAccounts: Bool { state?.accounts.contains { !$0.isArchived } == true }

    func openTransactions(_ filter: SavedTransactionFilter) {
        guard state != nil else { return }
        transactionFilter = filter
        selectedPage = "Transactions"
    }

    private func clearTransientDetails() {
        spendingMonth = nil
        inboxExceptions = []
        inboxSummary = nil
        agentConfiguration = nil
        transactionFilter = nil
        lastTransactionView = nil
        transactionAnchor = nil
        transactionSort = []
        settingsDestination = nil
        showingTransaction = false
        showingImport = false
        notice = nil
        error = nil
    }
    @Published var showingNewEnvironment=false
    @Published var isBusy=false
    @Published var notice:String?
    @Published var keepUnlocked=false
    @Published var savedFilters:[SavedTransactionFilter] = []
    @Published var agentEnabled=false
    @Published var agentGrants:[AgentGrant] = []
    @Published var agentConfiguration:String?
    var agentStatus:String {agentEnabled ? "Agent access is enabled for this environment" : "Agent access is disabled"}
    @Published var recentChanges:[AuditEntry] = []
    /// Requests Tally Book has sent off this Mac, newest last. Read from the vault,
    /// never written through `mutate`: a receipt is not financial state.
    @Published var egress:[EgressRecord] = []
    @Published var connectionSeen:[String:StatementObservation] = [:]
    /// The opt-in SimpleFIN bridge record, read from its own protected file so
    /// the credential never enters the vault document or a backup.
    @Published var bridge:BridgeSettings?
    @Published var bridgeBusy=false
    /// The folder statements are dropped into, per environment.
    @Published var inboxPath:String?
    @Published var inboxExceptions: [InboxException] = []
    @Published var inboxSummary:String?
    /// Conversation state for the Ask panel. Held here so switching pages does not
    /// discard an answer, and cleared whenever a vault locks.
    let ask=AskModel()
    let root:URL
    private var registry=EnvironmentRegistry()
    private var stores:[String:VaultStore] = [:]
    private var unlockRequests:[String:UUID] = [:]
    private var unlockContexts:[String:LAContext] = [:]
    private var server:BrokerServer?
    let router=AgentRouter()
    private let bridgeSyncExecutor=BridgeSyncExecutor()
    var currentStore:VaultStore? {activeEnvironment.flatMap{stores[$0.id]}}
    var isLocked:Bool{state==nil}
    var storagePath:String{root.path}
    var socketPath:String{root.appendingPathComponent("broker.sock").path}
    init(temporaryRoot: URL? = nil) {
        root = temporaryRoot ?? Self.resolvedRoot()
        if temporaryRoot == nil { Self.adoptLegacyPreferences() }
        ask.recordEgress = { [weak self] record in self?.appendEgress(record) }
        do {
            registry=try EnvironmentRegistry.read(at:root);environments=registry.environments.filter{!$0.archived};archivedEnvironments=registry.environments.filter{$0.archived}
            activeEnvironment=environments.first{$0.id==registry.selectedID} ?? environments.first
            if temporaryRoot == nil { try startBroker() }
            if temporaryRoot == nil && ProcessInfo.processInfo.arguments.contains("--demo") && environments.isEmpty {createEnvironment(name:"The Morgan family · Demo",demo:true)}
        }catch{self.error=error.localizedDescription}
        // Publish environment details only after its vault has been unlocked.
        refresh()
    }
    /// Where the vaults live. `TALLYBOOK_DATA_DIR` (or the name it had while this app was
    /// called Hearth) overrides it; otherwise Application Support/TallyBook, adopted from
    /// Application Support/Hearth the first time so a rename cannot orphan a vault.
    private static func resolvedRoot()->URL{
        let environment=ProcessInfo.processInfo.environment
        if let override=environment["TALLYBOOK_DATA_DIR"] ?? environment["HEARTH_DATA_DIR"]{return URL(fileURLWithPath:override)}
        let support=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        let root=support.appendingPathComponent("TallyBook",isDirectory:true)
        let legacy=support.appendingPathComponent("Hearth",isDirectory:true)
        let fm=FileManager.default
        if !fm.fileExists(atPath:root.appendingPathComponent("environments.json").path),
           fm.fileExists(atPath:legacy.appendingPathComponent("environments.json").path){
            try? fm.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            for name in ["Environments","Connections","Bridges","environments.json"]{
                let from=legacy.appendingPathComponent(name),to=root.appendingPathComponent(name)
                guard fm.fileExists(atPath:from.path),!fm.fileExists(atPath:to.path) else{continue}
                try? fm.moveItem(at:from,to:to)
            }
            // Signing stays where it is: build.sh still looks for the old keychain there.
        }
        return root
    }
    /// Statement-inbox folders and private-AI choices live in UserDefaults, which is keyed by
    /// bundle identifier. Carry the old ones over so a rename does not silently forget them.
    private static func adoptLegacyPreferences(){
        guard let legacy=UserDefaults(suiteName:"com.hearth.finance") else{return}
        for (key,value) in legacy.dictionaryRepresentation() where key.hasPrefix("hearth."){
            let renamed="tallybook."+key.dropFirst("hearth.".count)
            if UserDefaults.standard.object(forKey:renamed)==nil{UserDefaults.standard.set(value,forKey:renamed)}
        }
    }
    private func startBroker()throws{
        let server=BrokerServer(path:socketPath)
        try server.start{[weak self] request in await self?.handleAgent(request) ?? BrokerResponse(success:false,error:"APP_NOT_RUNNING")}
        self.server=server
    }
    func selectEnvironment(id:String){
        error=nil;guard let environment=environments.first(where:{$0.id==id})else{return}
        if let old=activeEnvironment?.id,old != id {cancelUnlock(old)}
        if !keepUnlocked,let old=activeEnvironment?.id,old != id {stores.removeValue(forKey:old);router.previews=router.previews.filter{$0.value.environmentID != old}}
        state=nil;recentChanges=[];agentEnabled=false;agentConfiguration=nil;activeEnvironment=environment;registry.selectedID=id
        do{try registry.save(at:root)}catch{self.error=error.localizedDescription}
        refresh()
    }
    func unlockEnvironment(id:String){
        guard let env=environments.first(where:{$0.id==id})else{return};error=nil
        if stores[id] != nil {activeEnvironment=env;refresh();return}
        cancelUnlock(id)
        let requestID=UUID();unlockRequests[id]=requestID
        let context=LAContext();unlockContexts[id]=context;isBusy=true
        Task{
            do{
                var authError:NSError?
                if !env.isDemo && context.canEvaluatePolicy(.deviceOwnerAuthentication,error:&authError){try await context.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:"Unlock \(env.name)’s local financial vault")}
                else if !env.isDemo {throw VaultError.message("macOS device authentication is unavailable. Set a login password to unlock financial environments.")}
                guard unlockRequests[id]==requestID,activeEnvironment?.id==id,registry.environments.contains(where:{$0.id==id && !$0.archived}) else{return}
                let location=vaultURL(id)
                let store=try await Task.detached(priority:.userInitiated) {
                    let key=try KeychainKeys.read(for:id)
                    return try VaultStore(url:location,environmentID:id,key:key)
                }.value
                guard unlockRequests[id]==requestID,activeEnvironment?.id==id,registry.environments.contains(where:{$0.id==id && !$0.archived}) else{return}
                stores[id]=store
                if activeEnvironment?.id==id{refresh();if inboxPath != nil{checkInbox()}}
            }catch{if unlockRequests[id]==requestID{self.error=error.localizedDescription}}
            if unlockRequests[id]==requestID{unlockRequests.removeValue(forKey:id);unlockContexts.removeValue(forKey:id)}
            isBusy = !unlockRequests.isEmpty
        }
    }
    private func cancelUnlock(_ id:String){unlockRequests.removeValue(forKey:id);unlockContexts.removeValue(forKey:id)?.invalidate();isBusy = !unlockRequests.isEmpty}
    private func cancelAllUnlocks(){for context in unlockContexts.values{context.invalidate()};unlockContexts.removeAll();unlockRequests.removeAll();isBusy=false}
    func lockCurrent() {
        guard let id = activeEnvironment?.id else { return }
        cancelUnlock(id)
        stores.removeValue(forKey: id)
        router.previews = router.previews.filter { $0.value.environmentID != id }
        finishLock()
    }

    func lockAll() {
        cancelAllUnlocks()
        stores.removeAll()
        router.previews.removeAll()
        finishLock()
    }

    private func finishLock() {
        invalidateBridgeSession()
        clearTransientDetails()
        ask.clearAll()
        refresh()
    }

    func createEnvironment(name:String,demo:Bool){
        error=nil;let name=name.trimmingCharacters(in:.whitespacesAndNewlines);guard !name.isEmpty else{error="Give this environment a name.";return}
        cancelAllUnlocks()
        do{
            let info=EnvironmentInfo(name:name,isDemo:demo),key=try KeychainKeys.random()
            var initial=demo ? DemoData.spendingDemo(asOf: FinanceDate.today) : FinanceState();initial.householdName=name
            if !demo {initial.categories=Category.defaults}
            try KeychainKeys.store(key,for:info.id)
            let store=try VaultStore(url:vaultURL(info.id),environmentID:info.id,key:key,initial:initial)
            if !keepUnlocked{stores.removeAll()}
            stores[info.id]=store;registry.environments.append(info);registry.selectedID=info.id;try registry.save(at:root)
            environments=registry.environments.filter{!$0.archived};archivedEnvironments=registry.environments.filter{$0.archived};activeEnvironment=info;selectedPage="Home";refresh();notice=demo ? "Fictional demo ready. Explore freely.":"Your local environment is ready."
        }catch{self.error=error.localizedDescription}
    }
    func renameEnvironment(id:String,name:String){
        let name=name.trimmingCharacters(in:.whitespacesAndNewlines);guard !name.isEmpty else{return}
        do{if let i=registry.environments.firstIndex(where:{$0.id==id}){registry.environments[i].name=name};try registry.save(at:root);environments=registry.environments.filter{!$0.archived};archivedEnvironments=registry.environments.filter{$0.archived};if activeEnvironment?.id==id{activeEnvironment=environments.first{$0.id==id}}}catch{self.error=error.localizedDescription}
    }
    func archiveEnvironment(id: String) { setArchived(true, id: id) }
    func unarchiveEnvironment(id: String) { setArchived(false, id: id) }

    private func setArchived(_ archived: Bool, id: String) {
        var next = registry
        guard let index = next.environments.firstIndex(where: { $0.id == id }),
              next.environments[index].archived != archived else { return }
        next.environments[index].archived = archived
        let visible = next.environments.filter { !$0.archived }
        let selected = visible.first { $0.id == activeEnvironment?.id } ?? visible.first
        next.selectedID = selected?.id
        do {
            try next.save(at: root)
            if archived {
                cancelUnlock(id)
                stores.removeValue(forKey: id)
                router.previews = router.previews.filter { $0.value.environmentID != id }
                router.allowedImportDirectories.removeValue(forKey: id)
            }
            registry = next
            environments = visible
            archivedEnvironments = next.environments.filter(\.archived)
            activeEnvironment = selected
            refresh()
            notice = archived ? "Environment archived. Restore it in Settings." : "Environment restored."
        } catch { self.error = error.localizedDescription }
    }
    func mutate(label:String,transform:(inout FinanceState)throws->Void){
        error=nil;guard let store=currentStore else{error="Unlock this environment first.";return}
        do{try store.mutate(label:label,transform);refresh();notice="Saved locally"}catch{self.error=error.localizedDescription}
    }
    func saveTransaction(_ transaction:FinanceCore.Transaction){
        error=nil;guard let store=currentStore else{error="Unlock this environment first.";return}
        let original=store.document.state.transactions.first{$0.id==transaction.id}
        let learned=original.flatMap{PayeeMemory.learnedProfile(from:$0,edited:transaction,in:store.document.state)}
        do{
            try store.mutate(label:learned == nil ? "Save transaction" : "Save transaction and remember \(learned!.displayName)"){s in
                if let i=s.transactions.firstIndex(where:{$0.id==transaction.id}){s.transactions[i]=transaction}else{s.transactions.append(transaction)}
                if let learned{PayeeMemory.upsert(learned,into:&s)}
            }
            refresh()
            if let learned{notice="Remembered: \(learned.displayName) → \(describe(learned)). Future imports match automatically. ⌘Z undoes it."}else{notice="Saved locally"}
        }catch{self.error=error.localizedDescription}
    }
    /// A one-line description of what a payee now means, used in the confirmation notice.
    private func describe(_ payee:Payee)->String{
        if payee.kind == .transfer, let destination=payee.destinationAccountID, let account=state?.accounts.first(where:{$0.id==destination}){return "transfer to \(account.name)"}
        if let categoryID=payee.categoryID, let category=state?.categories.first(where:{$0.id==categoryID}){return category.name}
        switch payee.kind{case .income: return "income"; case .adjustment: return "an adjustment"; case .expense: return "an expense"; default: return "a remembered payee"}
    }
    func deleteTransaction(_ id:String){mutate(label:"Delete transaction"){$0.transactions.removeAll{$0.id==id}}}
    func savePayee(_ payee:Payee){
        error=nil;guard let store=currentStore else{error="Unlock this environment first.";return}
        do{
            let isNew = !store.document.state.payees.contains{$0.id==payee.id}
            try store.mutate(label:isNew ? "Add payee" : "Edit payee \(payee.displayName)"){PayeeMemory.upsert(payee,into:&$0)}
            refresh();notice=isNew ? "Payee added. Imports from \(payee.displayName) will use it." : "Payee updated."
        }catch{self.error=error.localizedDescription}
    }
    func setPayeeAutoApply(_ payee:Payee,value:Bool){
        var updated=payee;updated.autoApply=value
        mutate(label:value ? "Apply \(payee.displayName) on import" : "Stop applying \(payee.displayName)"){PayeeMemory.upsert(updated,into:&$0)}
    }
    func deletePayee(_ payee:Payee){
        mutate(label:"Forget payee \(payee.displayName)"){$0.payees.removeAll{$0.id==payee.id}}
    }
    private var undoCandidate: AuditEntry? {
        currentStore?.document.history.last { !$0.undone && $0.undoOf == nil && !$0.patches.isEmpty }
    }
    var canUndoFinancialChange: Bool { undoCandidate != nil }
    var undoTitle: String {
        guard let change = undoCandidate else { return "Undo last financial change" }
        return "Undo \(change.label)"
    }
    func undoLastChange() {
        error = nil
        guard let store = currentStore, let change = undoCandidate else { return }
        do {
            try store.undo(changeID: change.id)
            refresh()
            notice = "Undone · \(change.label)"
        } catch { self.error = error.localizedDescription }
    }
    /// Adds one egress row. The ledger must never break an answer, so a write
    /// failure is swallowed rather than surfaced over the conversation.
    func appendEgress(_ record:EgressRecord){
        guard let store=currentStore else{return}
        do{egress=try store.appendEgress(record)}catch{self.error=error.localizedDescription}
    }
    func refresh() {
        let document = currentStore?.document
        state = document?.state
        egress = document?.egress ?? []
        connectionSeen = document?.connectionSeen ?? [:]
        savedFilters = document?.savedFilters ?? []
        recentChanges = document?.history.reversed().map { $0 } ?? []
        agentGrants = document?.grants ?? []
        agentEnabled = agentGrants.contains { !$0.isRevoked }
        let unlocked = document == nil ? nil : activeEnvironment
        bridge = unlocked.flatMap { bridgeStore.read($0.id) }
        inboxPath = unlocked.flatMap { UserDefaults.standard.string(forKey: inboxKey($0.id)) }
    }
    private func vaultURL(_ id:String)->URL{root.appendingPathComponent("Environments",isDirectory:true).appendingPathComponent(id,isDirectory:true).appendingPathComponent("vault.db")}
    func handleAgent(_ request:BrokerRequest) async -> BrokerResponse{
        guard let env=registry.environments.first(where:{$0.id==request.environmentID && !$0.archived})else{return BrokerResponse(success:false,error:"ACCESS_DENIED")}
        guard let store=stores[env.id]else{return BrokerResponse(success:false,error:"ENVIRONMENT_LOCKED",environmentID:env.id)}
        if BridgeAgentRouter.handles(request.tool){
            return await BridgeAgentRouter.dispatch(request,document:store.document){_ in
                await self.handleBridge(request,store:store,env:env)
            }
        }
        let previousRevision=store.document.revision
        let response=router.handle(request,store:store,environmentName:env.name)
        if response.success,store.document.revision != previousRevision,activeEnvironment?.id==env.id{refresh()}
        return response
    }
    func enableAgentAccess(readOnly:Bool){createAgentConnection(name:readOnly ? "Read-only agent":"Finance assistant",readOnly:readOnly,scopes:["transactions","budgets","goals","valuations","imports"],accountIDs:[],maxBatch:100)}
    func createAgentConnection(name:String,readOnly:Bool,scopes:[String],accountIDs:[String],maxBatch:Int){
        error=nil;guard let store=currentStore,let env=activeEnvironment else{return}
        do{
            let token=try KeychainKeys.random().base64EncodedString(),grant=AgentGrant(name:name,token:token,readOnly:readOnly,scopes:scopes,accountIDs:accountIDs,maxBatch:min(1000,max(1,maxBatch)))
            let directory=root.appendingPathComponent("Connections",isDirectory:true);try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let config=directory.appendingPathComponent(env.id+"-"+grant.id+".json")
            try JSONEncoder().encode(AgentConfiguration(socketPath:socketPath,environmentID:env.id,token:token)).write(to:config,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:config.path)
            try store.replaceMetadata{$0.grants.append(grant)}
            refresh();copyAgentConfiguration(id:grant.id)
        }catch{self.error=error.localizedDescription}
    }
    func copyAgentConfiguration(id:String){
        guard let env=activeEnvironment,let store=currentStore,store.document.grants.contains(where:{$0.id==id && !$0.isRevoked})else{return}
        do{
            let config=root.appendingPathComponent("Connections").appendingPathComponent(env.id+"-"+id+".json")
            guard FileManager.default.fileExists(atPath:config.path)else{throw VaultError.message("The connection credential is missing. Revoke it and create a new connection.")}
            let helper=Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/tallybook-mcp").path
            let client:[String:Any] = ["mcpServers":["tallybook-"+env.name.lowercased().replacingOccurrences(of:" ",with:"-"):["command":helper,"args":["--config",config.path]]]]
            let data=try JSONSerialization.data(withJSONObject:client,options:[.prettyPrinted,.sortedKeys]),string=String(data:data,encoding:.utf8)!
            agentConfiguration=string;NSPasteboard.general.clearContents();NSPasteboard.general.setString(string,forType:.string)
            notice="MCP configuration copied. Connect your agent while this environment is unlocked."
        }catch{self.error=error.localizedDescription}
    }
    func revokeAgent(id:String){guard let store=currentStore else{return};do{try store.replaceMetadata{for i in $0.grants.indices where $0.grants[i].id==id{$0.grants[i].isRevoked=true}};refresh();notice="Connection revoked."}catch{self.error=error.localizedDescription}}
    func revokeAgentAccess(){guard let store=currentStore else{return};do{try store.replaceMetadata{for i in $0.grants.indices{$0.grants[i].isRevoked=true}};refresh();notice="All agent access for this environment revoked."}catch{self.error=error.localizedDescription}}
    func grantImportFolder(){guard let id=activeEnvironment?.id else{return};let panel=NSOpenPanel();panel.canChooseFiles=false;panel.canChooseDirectories=true;panel.prompt="Allow imports";panel.message="Allow this environment’s agent to preview files inside this folder during this app session.";if panel.runModal() == .OK,let url=panel.url{router.allowedImportDirectories[id,default:[]].append(url);notice="Import folder allowed for this session."}}
    func backup(){
        guard let store=currentStore,let env=activeEnvironment else{return};guard let password=passwordPrompt(title:"Protect your backup",detail:"Use at least 10 characters. Keep this password somewhere safe; it restores your data without this Mac’s Keychain.")else{return}
        let panel=NSSavePanel();panel.nameFieldStringValue=env.name+"-"+FinanceDate.today+".tallybook";panel.allowedContentTypes=[UTType(filenameExtension:"tallybook") ?? .data]
        guard panel.runModal() == .OK,let url=panel.url else{return}
        guard currentStore === store else { return }
        do {
            try store.writePortableBackup(to: url, password: password)
            refresh()
            notice = "Encrypted backup saved."
        } catch { self.error = error.localizedDescription }
    }

    func remindAboutBackupLater() {
        do {
            try currentStore?.deferBackupReminder()
            refresh()
        } catch { self.error = error.localizedDescription }
    }
    func verifyBackup() {
        guard let (url, password) = backupFile(title: "Verify encrypted backup",
            detail: "Enter the backup password to test recovery into a temporary encrypted vault.") else { return }
        do {
            try PortableBackup.verifyRestore(Data(contentsOf: url, options: .mappedIfSafe), password: password)
            notice = "Recovery verified. The backup opened successfully in a temporary vault."
        } catch { self.error = error.localizedDescription }
    }

    func restore() {
        guard let (file, password) = backupFile(title: "Restore encrypted backup",
            detail: "Enter the backup password to recover into a new environment with agent access disabled.") else { return }
        do {
            let document = try PortableBackup.decrypt(Data(contentsOf: file, options: .mappedIfSafe), password: password)
            let environment = EnvironmentInfo(name: document.state.householdName + " · Restored")
            let key = try KeychainKeys.random()
            let url = vaultURL(environment.id)
            var nextRegistry = registry
            nextRegistry.environments.append(environment)
            nextRegistry.selectedID = environment.id

            let store: VaultStore
            do {
                try KeychainKeys.store(key, for: environment.id)
                store = try PortableBackup.restoreVault(document, to: url, environmentID: environment.id, key: key)
                try nextRegistry.save(at: root)
            } catch {
                // A registry save can report a permissions error after its atomic write.
                if let saved = try? EnvironmentRegistry.read(at: root),
                   !saved.environments.contains(where: { $0.id == environment.id }) {
                    KeychainKeys.remove(for: environment.id)
                    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                }
                throw error
            }
            cancelAllUnlocks()
            registry = nextRegistry
            if !keepUnlocked { stores.removeAll() }
            stores[environment.id] = store
            environments = registry.environments.filter { !$0.archived }
            archivedEnvironments = registry.environments.filter { $0.archived }
            activeEnvironment = environment
            refresh()
            notice = "Restored and verified in a new environment. Agent access is disabled."
        } catch { self.error = error.localizedDescription }
    }

    private func backupFile(title: String, detail: String) -> (URL, String)? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "tallybook") ?? .data, UTType(filenameExtension: "hearthbackup") ?? .data]
        panel.message = title
        guard panel.runModal() == .OK, let url = panel.url,
              let password = passwordPrompt(title: title, detail: detail) else { return nil }
        return (url, password)
    }

    private func passwordPrompt(title:String,detail:String)->String?{let alert=NSAlert();alert.messageText=title;alert.informativeText=detail;let field=NSSecureTextField(frame:NSRect(x:0,y:0,width:320,height:26));field.placeholderString="Backup password";alert.accessoryView=field;alert.addButton(withTitle:"Continue");alert.addButton(withTitle:"Cancel");guard alert.runModal() == .alertFirstButtonReturn else{return nil};return field.stringValue}
    func exportCSV(){
        guard let state,let env=activeEnvironment else{return};let panel=NSSavePanel();panel.nameFieldStringValue=env.name+"-transactions.csv";panel.allowedContentTypes=[.commaSeparatedText];panel.message="This explicit export is plaintext. Choose a private destination."
        guard panel.runModal() == .OK,let url=panel.url else{return}
        func escape(_ s:String)->String{let safe=["=","+","-","@","\t","\r"].contains(where:{s.hasPrefix($0)}) ? "'"+s:s;return "\""+safe.replacingOccurrences(of:"\"",with:"\"\"")+"\""}
        let rows=state.transactions.sorted{$0.date>$1.date}.map{t in [t.date,state.accounts.first{$0.id==t.accountID}?.name ?? "",t.merchant,t.kind.rawValue,NSDecimalNumber(decimal:t.amount).stringValue,FinanceEngine.categoryName(t.categoryID,in:state),t.notes].map(escape).joined(separator:",")}
        do{try ("Date,Account,Description,Kind,Amount,Category,Notes\n"+rows.joined(separator:"\n")).write(to:url,atomically:true,encoding:.utf8);notice="Plaintext CSV exported."}catch{self.error=error.localizedDescription}
    }
    func exportJSON(){guard let state else{return};let panel=NSSavePanel();panel.nameFieldStringValue=(activeEnvironment?.name ?? "Tally Book")+".json";panel.allowedContentTypes=[.json];panel.message="This export contains plaintext financial data.";guard panel.runModal() == .OK,let url=panel.url else{return};do{let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys];try encoder.encode(state).write(to:url,options:.atomic);notice="JSON exported."}catch{self.error=error.localizedDescription}}
    func saveTransactionFilter(_ filter:SavedTransactionFilter){guard let store=currentStore else{return};do{try store.replaceMetadata{$0.savedFilters.append(filter)};refresh();notice="View saved in this environment."}catch{self.error=error.localizedDescription}}
    func removeTransactionFilter(id:String){guard let store=currentStore else{return};do{try store.replaceMetadata{$0.savedFilters.removeAll{$0.id==id}};refresh();notice="Saved view removed."}catch{self.error=error.localizedDescription}}
    func savedImportMapping(accountID:String)->CSVMapping? {currentStore?.document.importMappings[accountID]}
    func commitImport(_ preview:ImportPreview,source:URL?){
        error=nil;guard activeEnvironment?.id==preview.environmentID,let store=stores[preview.environmentID]else{error="Switch back to the import’s original environment and unlock it.";return}
        do{
            let attachment:StoredAttachment?
            if let source {
                let values=try source.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
                guard values.isRegularFile==true else{throw FinanceError.invalid("Choose a regular statement file.")}
                guard (values.fileSize ?? 0)<=ImportEngine.maximumBytes else{throw ImportError.fileTooLarge}
                let data=try Data(contentsOf:source)
                guard data.count<=ImportEngine.maximumBytes else{throw ImportError.fileTooLarge}
                guard ImportEngine.fingerprint(data)==preview.fileHash else{throw FinanceError.invalid("The source file changed after preview. Choose it again to review the current contents.")}
                attachment=StoredAttachment(fileName:preview.fileName,data:data)
            }else{attachment=nil}
            try store.mutate(label:"Import "+preview.fileName,attachment:attachment,mappingKey:preview.accountID,mapping:preview.mapping){s in _=try ImportEngine.commit(preview,into:&s,environmentID:preview.environmentID)}
            inboxExceptions.removeAll { $0.environmentID == preview.environmentID && $0.file == source && $0.fingerprint == preview.fileHash };refresh();showingImport=false;notice="Import committed and saved locally."
        }catch{self.error=error.localizedDescription}
    }

    // MARK: - Statement inbox

    private func inboxKey(_ id:String)->String{"tallybook.statementInbox."+id}
    func chooseInboxFolder(){
        guard let env=activeEnvironment else{return}
        let panel=NSOpenPanel();panel.canChooseFiles=false;panel.canChooseDirectories=true;panel.allowsMultipleSelection=false;panel.prompt="Use this folder";panel.message="Tally Book imports statements from this folder when it recognizes the file."
        guard panel.runModal() == .OK,let url=panel.url else{return}
        UserDefaults.standard.set(url.path,forKey:inboxKey(env.id))
        inboxPath=url.path;inboxSummary=nil;inboxExceptions=[]
        notice="Statements in \(url.lastPathComponent) import when Tally Book recognizes the file."
    }
    func forgetInboxFolder(){
        guard let env=activeEnvironment else{return}
        UserDefaults.standard.removeObject(forKey:inboxKey(env.id));inboxPath=nil;inboxSummary=nil;inboxExceptions=[]
    }
    /// Imports every statement in the folder that Tally Book already knows how to read. A file
    /// needing a decision is left for the import wizard; a file already recorded is skipped.
    func checkInbox(){
        inboxExceptions=[]
        error=nil
        guard let store=currentStore,let env=activeEnvironment,let path=inboxPath else{return}
        let folder=URL(fileURLWithPath:path,isDirectory:true)
        guard let files=(try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isRegularFileKey,.fileSizeKey],options:[.skipsHiddenFiles]))?.sorted(by:{$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending}) else{inboxSummary="That folder cannot be read.";return}
        var imported=0,needsReview=0,unrecognized=0,unchanged=0
        var failures:[String]=[]
        for file in files where ["csv","ofx","qfx","pdf","tsv"].contains(file.pathExtension.lowercased()) {
            let connection=Connections.owner(of:file.lastPathComponent,in:store.document.state)
            // The file's own saved layout wins. Failing that, a layout remembered
            // for the account this connection points at, so next month's
            // differently-named statement still imports without a wizard visit.
            let state = store.document.state
            let destinations = InboxException.destinations(for: file, in: state)
            let destination = destinations.count == 1 ? destinations.first : nil
            let profile = ImportProfile.matches(file, in: state) ?? connection.flatMap { recipeProfile(for: $0, file: file, state: state) }
            var fingerprint: String?
            func recordException(_ reason: String) {
                inboxExceptions.append(InboxException(environmentID: env.id, file: file, reason: reason,
                    accountID: destination, mapping: profile?.mapping, fingerprint: fingerprint))
            }
            do{
                let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                guard (values.fileSize ?? 0) <= ImportEngine.maximumBytes else { throw ImportError.fileTooLarge }
                let data=try Data(contentsOf:file)
                guard data.count<=ImportEngine.maximumBytes else{throw ImportError.fileTooLarge}
                let hash=ImportEngine.fingerprint(data)
                fingerprint = hash
                if let destination, state.importBatches.contains(where: { $0.fileHash == hash && $0.accountID == destination }) { unchanged += 1; continue }
                guard let profile, destination == profile.accountID, state.accounts.contains(where: { $0.id == destination && !$0.isArchived }) else {
                    if let connection { noteSeen(.unrecognized,connection:connection,file:file,store:store,failures:&failures) }
                    recordException(destinations.count > 1 ? "Multiple destinations match this file." : "Choose a destination or review the statement layout.")
                    unrecognized += 1
                    continue
                }
                let parsed=try ImportEngine.preview(url:file,accountID:profile.accountID,environmentID:env.id,mapping:profile.mapping)
                guard parsed.fileHash == hash else { throw FinanceError.invalid("File changed during scan. Check the folder again.") }
                let staged=ImportEngine.review(parsed,in:store.document.state)
                guard staged.canCommit,staged.selectedRecordCount>0 else{
                    if let connection { noteSeen(.waiting,connection:connection,file:file,store:store,failures:&failures) }
                    recordException(staged.unresolvedCount > 0 ? "\(staged.unresolvedCount) rows need review." : "Review the selected records before importing.")
                    needsReview+=1;continue
                }
                try store.mutate(label:"Import "+parsed.fileName,attachment:StoredAttachment(fileName:parsed.fileName,data:data),mappingKey:profile.accountID,mapping:parsed.mapping){s in _=try ImportEngine.commit(staged,into:&s,environmentID:env.id)}
                if let connection { noteSeen(.imported,connection:connection,file:file,store:store,failures:&failures) }
                imported+=1
            }catch{recordException(error.localizedDescription);failures.append("\(file.lastPathComponent): \(error.localizedDescription)")}
        }
        refresh()
        var parts:[String]=[]
        if imported>0{parts.append("\(imported) imported")}
        if needsReview>0{parts.append("\(needsReview) need review")}
        if unchanged>0{parts.append("\(unchanged) already imported")}
        if unrecognized>0{parts.append("\(unrecognized) not recognized")}
        inboxSummary=parts.isEmpty ? "No statements in this folder yet." : parts.joined(separator:" · ")
        if !failures.isEmpty{self.error=failures.prefix(2).joined(separator:"\n")}
        else if imported>0{notice="Imported \(imported) \(imported==1 ? "statement":"statements") from \(folder.lastPathComponent)."}
    }

    /// A layout Tally Book already knows for this connection's account, so a
    /// differently-named statement from the same bank still imports. Only the
    /// same file kind is considered: a remembered PDF layout never gets applied
    /// to a CSV.
    private func recipeProfile(for connection:AccountConnection,file:URL,state:FinanceState)->ImportProfile?{
        let kind=file.pathExtension.lowercased()
        return state.importProfiles.first { profile in
            guard profile.accountID==connection.accountID,let name=profile.fileName else{return false}
            guard URL(fileURLWithPath:name).pathExtension.lowercased()==kind else{return false}
            return kind=="ofx" || kind=="qfx" || profile.mapping != nil
        }
    }

    private func noteSeen(_ outcome:StatementObservation.Outcome,connection:AccountConnection,file:URL,store:VaultStore,failures:inout [String]){
        do{try store.recordSeen(StatementObservation(connectionID:connection.id,fileName:file.lastPathComponent,outcome:outcome))}
        catch{failures.append("\(file.lastPathComponent): \(error.localizedDescription)")}
    }
    // MARK: - SimpleFIN bridge (opt-in)

    private var bridgeStore:BridgeSettingsStore{BridgeSettingsStore(directory:root.appendingPathComponent("Bridges",isDirectory:true))}

    /// Turns the connector on. Two requests happen here and both are receipted:
    /// redeeming the setup token, then reading the account list so you can say
    /// where each one goes. No transactions are imported until you press sync.
    func enableBridge(setupToken:String) async {
        error=nil
        guard let env=activeEnvironment,let store=currentStore else{error="Unlock this environment first.";return}
        let token=setupToken.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !token.isEmpty else{error="Paste the setup token SimpleFIN gave you.";return}
        guard let state else{return}
        guard !bridgeBusy else{return}
        let sessionID=bridgeSessionID
        let operation=BridgeOperationSession(sessionID:sessionID,store:store)
        bridgeBusy=true;defer{if bridgeSessionID==sessionID{bridgeBusy=false}}
        let started=Date()
        do{
            let accessURL=try await SimpleFINClient.claim(setupToken:token)
            guard bridgeOperationIsCurrent(operation) else{return}
            guard let access=SimpleFINAccess(accessURL:accessURL) else{throw SimpleFINError.credentialsMissing}
            logBridge(store:store,action:"Link a SimpleFIN bridge", request:"POST https://bridge.simplefin.org/simplefin/create · setup token (not recorded)", response:"Access to \(SimpleFINPolicy.label(for:accessURL)) confirmed", started:started)
            let client=SimpleFINClient(access:access)
            let start=Self.bridgeDefaultStart
            let payload=try await client.accounts(startDate:start,pending:false)
            guard bridgeOperationIsCurrent(operation) else{return}
            logBridge(store:store,action:"Read the account list from the bridge", request:client.requestDescription(startDate:start), response:"\(payload.accounts.count) accounts", started:Date())
            var settings=BridgeSettings(enabled:true,accessURL:accessURL.absoluteString,linkedAt:FinanceDate.timestamp())
            settings.accounts=payload.accounts.map{account in
                BridgeAccountLink(id:account.id,name:account.name,organization:account.org?.name ?? "",currency:account.currency ?? state.currency,balance:account.balance ?? "",accountID:Self.suggestedAccount(for:account,in:state))
            }
            try bridgeStore.write(settings,for:env.id)
            bridge=settings
            notice=payload.accounts.isEmpty ? "The bridge is linked but reports no accounts yet." : "SimpleFIN is on. Choose where each of the \(payload.accounts.count) accounts imports, then sync."
        }catch{
            guard bridgeOperationIsCurrent(operation) else{return}
            logBridge(store:store,action:"Link a SimpleFIN bridge", request:"POST https://bridge.simplefin.org/simplefin/create · setup token (not recorded)", response:"", outcome:"failed", detail:error.localizedDescription, started:started)
            self.error=error.localizedDescription
        }
    }

    /// Reads statements from the bridge and imports them through the ordinary
    /// preview, review, and commit path, so provenance and deduplication are the
    /// same as for a downloaded file.
    @discardableResult
    func syncBridge(agentRequest:BrokerRequest?=nil,receipt:BridgeSyncCommit?=nil) async -> BridgeSyncResult? {
        error=nil
        guard let env=activeEnvironment,let store=currentStore else{error="Unlock this environment first.";return nil}
        guard var settings=bridgeStore.read(env.id),settings.enabled,let access=settings.access else{error="SimpleFIN is not turned on for this environment.";return nil}
        guard !settings.linkedAccounts.isEmpty else{error="Choose a Tally Book account for at least one SimpleFIN account first.";return nil}
        guard !bridgeBusy else{return nil}
        let sessionID=bridgeSessionID
        let operation=BridgeOperationSession(sessionID:sessionID,store:store,agentRequest:agentRequest)
        guard bridgeOperationIsCurrent(operation) else{return nil}
        bridgeBusy=true;defer{if bridgeSessionID==sessionID{bridgeBusy=false}}
        let start=Self.bridgeStartDate(settings)
        let end=FinanceDate.today
        let client=SimpleFINClient(access:access)
        let started=Date()
        do{
            let payload=try await client.accounts(startDate:start,pending:false)
            guard bridgeOperationIsCurrent(operation) else{return nil}
            logBridge(store:store,action:"Read statements from the SimpleFIN bridge", request:client.requestDescription(startDate:start), response:"\(payload.accounts.count) accounts · \(payload.accounts.reduce(0){$0+$1.transactions.count}) transactions", started:started)
            var result=BridgeSyncResult()
            var staged=store.document.state
            var attachments:[StoredAttachment]=[]
            for account in payload.accounts {
                guard let link=settings.link(for:account.id),link.isLinked else{continue}
                guard !account.transactions.isEmpty else{continue}
                let text=SimpleFINStatement.ofx(account:account,transactions:account.transactions,startDate:start,endDate:end)
                let fileName=SimpleFINStatement.fileName(account:account,startDate:start,endDate:end)
                var preview=try ImportEngine.previewOFX(text:text,fileName:fileName,accountID:link.accountID,environmentID:env.id)
                preview=ImportEngine.review(preview,in:staged)
                guard preview.canCommit else{result.needsReview+=1;continue}
                let commit=try ImportEngine.commit(preview,into:&staged,environmentID:env.id)
                attachments.append(StoredAttachment(fileName:fileName,data:Data(text.utf8)))
                result.accounts+=1
                result.imported+=commit.added
                result.updated+=commit.updated
                result.skipped+=commit.skipped
            }
            if let receipt {
                _ = try receipt.commit(state:staged,attachments:attachments){revision in
                    let data:[String:JSONValue]=["imported":.number(Decimal(result.imported)),"updated":.number(Decimal(result.updated)),"skipped":.number(Decimal(result.skipped)),"needs_review":.number(Decimal(result.needsReview)),"accounts":.number(Decimal(result.accounts)),"state_revision":.number(Decimal(revision))]
                    return BrokerResponse(success:true,result:.object(["environment_id":.string(env.id),"environment_name":.string(env.name),"data":.object(data)]),environmentID:env.id)
                }
            }else{
                try store.mutate(label:"Sync bridge",additionalAttachments:attachments){$0=staged}
            }
            settings.lastSyncAt=FinanceDate.timestamp();settings.lastError=""
            for account in payload.accounts {
                guard let index=settings.accounts.firstIndex(where:{$0.id==account.id}) else{continue}
                if !account.name.isEmpty{settings.accounts[index].name=account.name}
                if let balance=account.balance{settings.accounts[index].balance=balance}
            }
            // Financial state and its replay receipt are already durable. A
            // connector-metadata failure must not turn that commit into a retry.
            do{try bridgeStore.write(settings,for:env.id)}catch{self.error=error.localizedDescription}
            refresh()
            let parts=[result.imported>0 ? "\(result.imported) new" : nil,result.updated>0 ? "\(result.updated) updated" : nil,result.needsReview>0 ? "\(result.needsReview) need review" : nil].compactMap{$0}
            notice=parts.isEmpty ? "The bridge had nothing new." : "Synced \(result.accounts) \(result.accounts==1 ? "account" : "accounts") · "+parts.joined(separator:" · ")
            return result
        }catch{
            guard bridgeOperationIsCurrent(operation) else{return nil}
            settings.lastError=error.localizedDescription
            try? bridgeStore.write(settings,for:env.id)
            bridge=settings
            logBridge(store:store,action:"Read statements from the SimpleFIN bridge", request:client.requestDescription(startDate:start), response:"", outcome:"failed", detail:error.localizedDescription, started:started)
            self.error=error.localizedDescription
            return nil
        }
    }

    /// Remembers which Tally Book account a bridge account imports into.
    func linkBridgeAccount(_ bridgeAccountID:String,to accountID:String){
        guard let env=activeEnvironment,var settings=bridgeStore.read(env.id) else{return}
        invalidateBridgeSession()
        settings.assign(accountID,to:bridgeAccountID)
        do{try bridgeStore.write(settings,for:env.id);bridge=settings;notice=accountID.isEmpty ? "That bridge account will be skipped." : "Saved where that bridge account imports."}catch{self.error=error.localizedDescription}
    }

    /// Forgets the credential file. Imported transactions and their provenance stay.
    func disableBridge(){
        guard let env=activeEnvironment else{return}
        invalidateBridgeSession()
        do{try bridgeStore.remove(env.id);bridge=nil;notice="SimpleFIN turned off and its credential deleted. Imported transactions are untouched."}catch{self.error=error.localizedDescription}
    }

    private static var bridgeDefaultStart:String{FinanceDate.string(Date().addingTimeInterval(-90*86_400))}

    /// A sync re-reads a week before the last one, so a transaction that posted
    /// late still arrives; identity deduplication keeps the repeat harmless.
    private static func bridgeStartDate(_ settings:BridgeSettings)->String{
        guard settings.lastSyncAt.count>=10,let last=FinanceDate.date(String(settings.lastSyncAt.prefix(10))),let earlier=FinanceDate.calendar.date(byAdding:.day,value:-7,to:last) else{return bridgeDefaultStart}
        return FinanceDate.string(earlier)
    }

    /// Name matching only goes as far as an exact normalized match. Anything
    /// less certain is left for you to assign, so a sync cannot post one bank's
    /// transactions into another account.
    private static func suggestedAccount(for account:SimpleFINPayload.Account,in state:FinanceState)->String{
        let target=normalized(account.name)
        guard !target.isEmpty else{return ""}
        return state.accounts.first{!$0.isArchived && normalized($0.name)==target}?.id ?? ""
    }
    private static func normalized(_ value:String)->String{value.lowercased().filter{$0.isLetter||$0.isNumber}}

    private func logBridge(store:VaultStore,action:String,request:String,response:String="",outcome:String="ok",detail:String="",started:Date){
        let settings=bridgeStore.read(store.environmentID)
        let record=EgressRecord(destination:settings?.destination ?? "bridge.simplefin.org",provider:"SimpleFIN bridge",model:"read-only token",question:action,request:request,response:response,outcome:outcome,detail:detail,requestBytes:request.utf8.count,seconds:Date().timeIntervalSince(started),sensitiveNumbers:EgressLedger.sensitiveNumberRuns(in:request))
        do{let records=try store.appendEgress(record);if currentStore === store{egress=records}}
        catch{self.error=error.localizedDescription}
    }

    /// Called after BridgeAgentRouter enforces environment, account and scope access.
    /// Read-only import grants may inspect status; syncing requires write access.
    private func handleBridge(_ request:BrokerRequest,store:VaultStore,env:EnvironmentInfo) async -> BrokerResponse{
        switch request.tool {
        case "bridge_status":
            let settings=bridgeStore.read(env.id)
            var fields:[String:JSONValue]=["enabled":.bool(settings?.enabled ?? false),"destination":.string(settings?.destination ?? "bridge.simplefin.org"),"linked_at":.string(settings?.linkedAt ?? ""),"last_sync_at":.string(settings?.lastSyncAt ?? ""),"last_error":.string(settings?.lastError ?? "")]
            fields["accounts"]=(try? JSONValue.encode(settings?.accounts ?? [])) ?? .array([])
            return BrokerResponse(success:true,result:.object(["environment_id":.string(env.id),"environment_name":.string(env.name),"data":.object(fields)]),environmentID:env.id)
        case "sync_bridge":
            let operation=BridgeOperationSession(sessionID:bridgeSessionID,store:store,agentRequest:request)
            return await bridgeSyncExecutor.execute(request,store:store,validate:{
                try operation.validate(sessionID:self.bridgeSessionID,activeEnvironmentID:self.activeEnvironment?.id,store:self.currentStore)
            }) { receipt in
                if request.arguments["dry_run"]?.boolValue==true{
                    let settings=self.bridgeStore.read(env.id)
                    let data:[String:JSONValue]=["dry_run":.bool(true),"enabled":.bool(settings?.enabled ?? false),"linked_accounts":.number(Decimal(settings?.linkedAccounts.count ?? 0)),"destination":.string(settings?.destination ?? "bridge.simplefin.org")]
                    return BrokerResponse(success:true,result:.object(["environment_id":.string(env.id),"environment_name":.string(env.name),"data":.object(data)]),environmentID:env.id)
                }
                let result=await self.syncBridge(agentRequest:request,receipt:receipt)
                guard self.bridgeOperationIsCurrent(operation) else{return BrokerResponse(success:false,error:"STALE_BRIDGE_OPERATION")}
                guard let result else{return BrokerResponse(success:false,error:self.error ?? "The bridge sync did not run.")}
                let data:[String:JSONValue]=["imported":.number(Decimal(result.imported)),"updated":.number(Decimal(result.updated)),"skipped":.number(Decimal(result.skipped)),"needs_review":.number(Decimal(result.needsReview)),"accounts":.number(Decimal(result.accounts)),"state_revision":.number(Decimal(store.document.revision))]
                return BrokerResponse(success:true,result:.object(["environment_id":.string(env.id),"environment_name":.string(env.name),"data":.object(data)]),environmentID:env.id)
            }
        default:
            return BrokerResponse(success:false,error:"UNKNOWN_TOOL")
        }
    }
}

/// What one sync did, for the interface and for the agent's receipt.
struct BridgeSyncResult {
    var accounts=0,imported=0,updated=0,skipped=0,needsReview=0
}
