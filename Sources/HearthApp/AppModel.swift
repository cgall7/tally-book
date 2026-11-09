import SwiftUI
import AppKit
import LocalAuthentication
import UniformTypeIdentifiers
import FinanceCore

@MainActor final class AppModel:ObservableObject {
    @Published var environments:[EnvironmentInfo] = []
    @Published var archivedEnvironments:[EnvironmentInfo] = []
    @Published var activeEnvironment:EnvironmentInfo?
    @Published var state:FinanceState?
    @Published var selectedPage="Overview"
    @Published var error:String?
    @Published var showingImport=false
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
    /// Requests Hearth has sent off this Mac, newest last. Read from the vault,
    /// never written through `mutate`: a receipt is not financial state.
    @Published var egress:[EgressRecord] = []
    @Published var connectionSeen:[String:StatementObservation] = [:]
    /// The folder statements are dropped into, per environment.
    @Published var inboxPath:String?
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
    var currentStore:VaultStore? {activeEnvironment.flatMap{stores[$0.id]}}
    var isLocked:Bool{state==nil}
    var storagePath:String{root.path}
    var socketPath:String{root.appendingPathComponent("broker.sock").path}
    init(){
        root=ProcessInfo.processInfo.environment["HEARTH_DATA_DIR"].map{URL(fileURLWithPath:$0)} ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Hearth",isDirectory:true)
        ask.recordEgress = { [weak self] record in self?.appendEgress(record) }
        do {
            registry=try EnvironmentRegistry.read(at:root);environments=registry.environments.filter{!$0.archived};archivedEnvironments=registry.environments.filter{$0.archived}
            activeEnvironment=environments.first{$0.id==registry.selectedID} ?? environments.first
            try startBroker()
            if ProcessInfo.processInfo.arguments.contains("--demo") && environments.isEmpty {createEnvironment(name:"The Morgan family · Demo",demo:true)}
        }catch{self.error=error.localizedDescription}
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
    func lockCurrent(){guard let id=activeEnvironment?.id else{return};cancelUnlock(id);stores.removeValue(forKey:id);router.previews=router.previews.filter{$0.value.environmentID != id};state=nil;savedFilters=[];recentChanges=[];agentEnabled=false;agentGrants=[];agentConfiguration=nil;notice=nil;ask.clearAll()}
    func lockAll(){cancelAllUnlocks();stores.removeAll();router.previews.removeAll();state=nil;savedFilters=[];recentChanges=[];agentEnabled=false;agentGrants=[];agentConfiguration=nil;notice=nil;ask.clearAll()}
    func createEnvironment(name:String,demo:Bool){
        error=nil;let name=name.trimmingCharacters(in:.whitespacesAndNewlines);guard !name.isEmpty else{error="Give this environment a name.";return}
        cancelAllUnlocks()
        do{
            let info=EnvironmentInfo(name:name,isDemo:demo),key=try KeychainKeys.random()
            var initial=demo ? DemoData.makeState() : FinanceState();initial.householdName=name
            if !demo {initial.categories=DemoData.makeState().categories}
            try KeychainKeys.store(key,for:info.id)
            let store=try VaultStore(url:vaultURL(info.id),environmentID:info.id,key:key,initial:initial)
            if !keepUnlocked{stores.removeAll()}
            stores[info.id]=store;registry.environments.append(info);registry.selectedID=info.id;try registry.save(at:root)
            environments=registry.environments.filter{!$0.archived};archivedEnvironments=registry.environments.filter{$0.archived};activeEnvironment=info;refresh();notice=demo ? "Fictional demo ready. Explore freely.":"Your local environment is ready."
        }catch{self.error=error.localizedDescription}
    }
    func renameEnvironment(id:String,name:String){
        let name=name.trimmingCharacters(in:.whitespacesAndNewlines);guard !name.isEmpty else{return}
        do{if let i=registry.environments.firstIndex(where:{$0.id==id}){registry.environments[i].name=name};try registry.save(at:root);environments=registry.environments.filter{!$0.archived};archivedEnvironments=registry.environments.filter{$0.archived};if activeEnvironment?.id==id{activeEnvironment=environments.first{$0.id==id}}}catch{self.error=error.localizedDescription}
    }
    func archiveEnvironment(id:String){
        do{cancelUnlock(id);stores.removeValue(forKey:id);if let i=registry.environments.firstIndex(where:{$0.id==id}){registry.environments[i].archived=true};try registry.save(at:root);environments=registry.environments.filter{!$0.archived};archivedEnvironments=registry.environments.filter{$0.archived};if activeEnvironment?.id==id{activeEnvironment=environments.first;refresh()}}catch{self.error=error.localizedDescription}
    }
    func unarchiveEnvironment(id:String){
        do{if let i=registry.environments.firstIndex(where:{$0.id==id}){registry.environments[i].archived=false};try registry.save(at:root);environments=registry.environments.filter{!$0.archived};archivedEnvironments=registry.environments.filter{$0.archived};notice="Environment restored. Unlock it to continue."}catch{self.error=error.localizedDescription}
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
    func undoLastChange(){error=nil;guard let store=currentStore,let change=store.document.history.last(where:{!$0.undone && $0.undoOf==nil})else{return};do{try store.undo(changeID:change.id);refresh();notice="Change undone"}catch{self.error=error.localizedDescription}}
    /// Adds one egress row. The ledger must never break an answer, so a write
    /// failure is swallowed rather than surfaced over the conversation.
    func appendEgress(_ record:EgressRecord){
        guard let store=currentStore else{return}
        do{egress=try store.appendEgress(record)}catch{self.error=error.localizedDescription}
    }
    func refresh(){egress=currentStore?.document.egress ?? [];connectionSeen=currentStore?.document.connectionSeen ?? [:];state=currentStore?.document.state;savedFilters=currentStore?.document.savedFilters ?? [];recentChanges=currentStore?.document.history.reversed().map{$0} ?? [];agentEnabled=currentStore?.document.grants.contains{!$0.isRevoked} ?? false;agentGrants=currentStore?.document.grants ?? [];inboxPath=activeEnvironment.flatMap{UserDefaults.standard.string(forKey:inboxKey($0.id))}}
    private func vaultURL(_ id:String)->URL{root.appendingPathComponent("Environments",isDirectory:true).appendingPathComponent(id,isDirectory:true).appendingPathComponent("vault.db")}
    func handleAgent(_ request:BrokerRequest)->BrokerResponse{
        guard let env=registry.environments.first(where:{$0.id==request.environmentID && !$0.archived})else{return BrokerResponse(success:false,error:"ACCESS_DENIED")}
        guard let store=stores[env.id]else{return BrokerResponse(success:false,error:"ENVIRONMENT_LOCKED",environmentID:env.id)}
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
            let helper=Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/hearth-mcp").path
            let client:[String:Any] = ["mcpServers":["hearth-"+env.name.lowercased().replacingOccurrences(of:" ",with:"-"):["command":helper,"args":["--config",config.path]]]]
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
        let panel=NSSavePanel();panel.nameFieldStringValue=env.name+"-"+FinanceDate.today+".hearthbackup";panel.allowedContentTypes=[UTType(filenameExtension:"hearthbackup") ?? .data]
        guard panel.runModal() == .OK,let url=panel.url else{return}
        do{try PortableBackup.encrypt(store.document,password:password).write(to:url,options:.atomic);notice="Encrypted backup saved."}catch{self.error=error.localizedDescription}
    }
    func restore(){
        let panel=NSOpenPanel();panel.allowedContentTypes=[UTType(filenameExtension:"hearthbackup") ?? .data];panel.message="Restore into a new isolated environment. Existing environments are preserved.";guard panel.runModal() == .OK,let url=panel.url,let password=passwordPrompt(title:"Restore encrypted backup",detail:"Enter the backup password. Agent connections are never restored.")else{return}
        do{
            var doc=try PortableBackup.decrypt(Data(contentsOf:url),password:password)
            let env=EnvironmentInfo(name:doc.state.householdName+" · Restored"),key=try KeychainKeys.random();doc.environmentID=env.id;doc.grants=[];doc.receipts=[:]
            try KeychainKeys.store(key,for:env.id)
            let store=try VaultStore(url:vaultURL(env.id),environmentID:env.id,key:key,initial:doc.state);try store.replaceMetadata{$0=doc}
            cancelAllUnlocks();registry.environments.append(env);registry.selectedID=env.id;try registry.save(at:root);if !keepUnlocked{stores.removeAll()};stores[env.id]=store;environments=registry.environments.filter{!$0.archived};archivedEnvironments=registry.environments.filter{$0.archived};activeEnvironment=env;refresh();notice="Restored into a new environment. Agent access is disabled."
        }catch{self.error=error.localizedDescription}
    }
    private func passwordPrompt(title:String,detail:String)->String?{let alert=NSAlert();alert.messageText=title;alert.informativeText=detail;let field=NSSecureTextField(frame:NSRect(x:0,y:0,width:320,height:26));field.placeholderString="Backup password";alert.accessoryView=field;alert.addButton(withTitle:"Continue");alert.addButton(withTitle:"Cancel");guard alert.runModal() == .alertFirstButtonReturn else{return nil};return field.stringValue}
    func exportCSV(){
        guard let state,let env=activeEnvironment else{return};let panel=NSSavePanel();panel.nameFieldStringValue=env.name+"-transactions.csv";panel.allowedContentTypes=[.commaSeparatedText];panel.message="This explicit export is plaintext. Choose a private destination."
        guard panel.runModal() == .OK,let url=panel.url else{return}
        func escape(_ s:String)->String{let safe=["=","+","-","@","\t","\r"].contains(where:{s.hasPrefix($0)}) ? "'"+s:s;return "\""+safe.replacingOccurrences(of:"\"",with:"\"\"")+"\""}
        let rows=state.transactions.sorted{$0.date>$1.date}.map{t in [t.date,state.accounts.first{$0.id==t.accountID}?.name ?? "",t.merchant,t.kind.rawValue,NSDecimalNumber(decimal:t.amount).stringValue,FinanceEngine.categoryName(t.categoryID,in:state),t.notes].map(escape).joined(separator:",")}
        do{try ("Date,Account,Description,Kind,Amount,Category,Notes\n"+rows.joined(separator:"\n")).write(to:url,atomically:true,encoding:.utf8);notice="Plaintext CSV exported."}catch{self.error=error.localizedDescription}
    }
    func exportJSON(){guard let state else{return};let panel=NSSavePanel();panel.nameFieldStringValue=(activeEnvironment?.name ?? "Hearth")+".json";panel.allowedContentTypes=[.json];panel.message="This export contains plaintext financial data.";guard panel.runModal() == .OK,let url=panel.url else{return};do{let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys];try encoder.encode(state).write(to:url,options:.atomic);notice="JSON exported."}catch{self.error=error.localizedDescription}}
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
            refresh();showingImport=false;notice="Import committed and saved locally."
        }catch{self.error=error.localizedDescription}
    }

    // MARK: - Statement inbox

    private func inboxKey(_ id:String)->String{"hearth.statementInbox."+id}
    func chooseInboxFolder(){
        guard let env=activeEnvironment else{return}
        let panel=NSOpenPanel();panel.canChooseFiles=false;panel.canChooseDirectories=true;panel.allowsMultipleSelection=false;panel.prompt="Use this folder";panel.message="Hearth imports statements from this folder when it recognizes the file."
        guard panel.runModal() == .OK,let url=panel.url else{return}
        UserDefaults.standard.set(url.path,forKey:inboxKey(env.id))
        inboxPath=url.path;inboxSummary=nil
        notice="Statements in \(url.lastPathComponent) import when Hearth recognizes the file."
    }
    func forgetInboxFolder(){
        guard let env=activeEnvironment else{return}
        UserDefaults.standard.removeObject(forKey:inboxKey(env.id));inboxPath=nil;inboxSummary=nil
    }
    /// Imports every statement in the folder that Hearth already knows how to read. A file
    /// needing a decision is left for the import wizard; a file already recorded is skipped.
    func checkInbox(){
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
            guard let profile=ImportProfile.matches(file,in:store.document.state) ?? connection.flatMap({recipeProfile(for:$0,file:file,state:store.document.state)}) else {
                if let connection { noteSeen(.unrecognized,connection:connection,file:file,store:store,failures:&failures) }
                unrecognized+=1;continue
            }
            do{
                let data=try Data(contentsOf:file)
                guard data.count<=ImportEngine.maximumBytes else{throw ImportError.fileTooLarge}
                let hash=ImportEngine.fingerprint(data)
                if store.document.state.importBatches.contains(where:{$0.fileHash==hash && $0.accountID==profile.accountID}){unchanged+=1;continue}
                let parsed=try ImportEngine.preview(url:file,accountID:profile.accountID,environmentID:env.id,mapping:profile.mapping)
                let staged=ImportEngine.review(parsed,in:store.document.state)
                guard staged.canCommit,staged.selectedRecordCount>0 else{
                    if let connection { noteSeen(.waiting,connection:connection,file:file,store:store,failures:&failures) }
                    needsReview+=1;continue
                }
                try store.mutate(label:"Import "+parsed.fileName,attachment:StoredAttachment(fileName:parsed.fileName,data:data),mappingKey:profile.accountID,mapping:parsed.mapping){s in _=try ImportEngine.commit(staged,into:&s,environmentID:env.id)}
                if let connection { noteSeen(.imported,connection:connection,file:file,store:store,failures:&failures) }
                imported+=1
            }catch{failures.append("\(file.lastPathComponent): \(error.localizedDescription)")}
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

    /// A layout Hearth already knows for this connection's account, so a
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
}
