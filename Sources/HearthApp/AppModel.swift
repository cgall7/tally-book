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
                if activeEnvironment?.id==id{refresh()}
            }catch{if unlockRequests[id]==requestID{self.error=error.localizedDescription}}
            if unlockRequests[id]==requestID{unlockRequests.removeValue(forKey:id);unlockContexts.removeValue(forKey:id)}
            isBusy = !unlockRequests.isEmpty
        }
    }
    private func cancelUnlock(_ id:String){unlockRequests.removeValue(forKey:id);unlockContexts.removeValue(forKey:id)?.invalidate();isBusy = !unlockRequests.isEmpty}
    private func cancelAllUnlocks(){for context in unlockContexts.values{context.invalidate()};unlockContexts.removeAll();unlockRequests.removeAll();isBusy=false}
    func lockCurrent(){guard let id=activeEnvironment?.id else{return};cancelUnlock(id);stores.removeValue(forKey:id);router.previews=router.previews.filter{$0.value.environmentID != id};state=nil;savedFilters=[];recentChanges=[];agentEnabled=false;agentGrants=[];agentConfiguration=nil;notice=nil}
    func lockAll(){cancelAllUnlocks();stores.removeAll();router.previews.removeAll();state=nil;savedFilters=[];recentChanges=[];agentEnabled=false;agentGrants=[];agentConfiguration=nil;notice=nil}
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
    func saveTransaction(_ transaction:FinanceCore.Transaction){mutate(label:"Save transaction"){s in if let i=s.transactions.firstIndex(where:{$0.id==transaction.id}){s.transactions[i]=transaction}else{s.transactions.append(transaction)}}}
    func deleteTransaction(_ id:String){mutate(label:"Delete transaction"){$0.transactions.removeAll{$0.id==id}}}
    func undoLastChange(){error=nil;guard let store=currentStore,let change=store.document.history.last(where:{!$0.undone && $0.undoOf==nil})else{return};do{try store.undo(changeID:change.id);refresh();notice="Change undone"}catch{self.error=error.localizedDescription}}
    func refresh(){state=currentStore?.document.state;savedFilters=currentStore?.document.savedFilters ?? [];recentChanges=currentStore?.document.history.reversed().map{$0} ?? [];agentEnabled=currentStore?.document.grants.contains{!$0.isRevoked} ?? false;agentGrants=currentStore?.document.grants ?? []}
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
}
