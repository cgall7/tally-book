import Foundation
import CryptoKit

/// Called exclusively by the app's serialized owner of the target vault.
public final class AgentRouter {
    public var previews:[String:ImportPreview] = [:]
    private var previewOrder:[String] = []
    public var allowedImportDirectories:[String:[URL]] = [:]
    public init() {}
    public func handle(_ req:BrokerRequest,store:VaultStore,environmentName:String)->BrokerResponse {
        do {
            guard req.environmentID==store.environmentID,req.arguments["environment_id"]?.stringValue==store.environmentID else{throw VaultError.message("ENVIRONMENT_MISMATCH")}
            guard let grant=store.document.grants.first(where:{$0.authenticates(req.token)}) else{throw VaultError.message("ACCESS_DENIED")}
            let args=req.arguments
            func text(_ key:String)throws->String {guard let s=args[key]?.stringValue,!s.isEmpty else{throw VaultError.message("INVALID_ARGUMENT: \(key) is required.")};return s}
            func decimal(_ key:String)throws->Decimal{let s=try text(key);guard s.count <= 128,s.filter(\.isNumber).count <= 38,s.range(of:#"^-?\d+(\.\d{1,12})?$"#,options:.regularExpression) != nil,let d=Decimal(string:s,locale:Locale(identifier:"en_US_POSIX")),!d.isNaN else{throw VaultError.message("INVALID_ARGUMENT: \(key) must be a decimal string.")};return d}
            func canAccess(_ id:String)throws{guard grant.accountIDs.isEmpty || grant.accountIDs.contains(id) else{throw VaultError.message("ACCOUNT_ACCESS_DENIED")}}
            func version(_ actual:Int,_ key:String="expected_revision")throws{guard args[key]?.intValue==actual else{throw VaultError.message("VERSION_CONFLICT: Read the record again before editing.")}}
            func writeScope(_ scope:String)throws{guard !grant.readOnly,grant.scopes.contains(scope) else{throw VaultError.message("READ_ONLY_OR_SCOPE_DENIED")}}
            let state=store.document.state
            let accessible=Set(state.accounts.filter{grant.accountIDs.isEmpty || grant.accountIDs.contains($0.id)}.map(\.id))
            var scoped=state
            scoped.accounts.removeAll{!accessible.contains($0.id)}
            scoped.transactions.removeAll{!accessible.contains($0.accountID) || ($0.destinationAccountID.map{!accessible.contains($0)} ?? false)}
            scoped.holdings.removeAll{!accessible.contains($0.accountID)}
            scoped.investmentActivities.removeAll{!accessible.contains($0.accountID)}
            scoped.valuations.removeAll{!accessible.contains($0.accountID)}
            scoped.goals.removeAll{!$0.allocations.allSatisfy{accessible.contains($0.accountID)}}
            if !grant.accountIDs.isEmpty { scoped.goals=[];scoped.budgets=[];scoped.everydayBudgets=[];scoped.recurring.removeAll{!accessible.contains($0.accountID)} }
            var calculations=scoped
            // Preserve authorized account balances without exposing an inaccessible transfer counterparty.
            for transfer in state.transactions where transfer.kind == .transfer {
                let sourceVisible=accessible.contains(transfer.accountID)
                let destinationVisible=transfer.destinationAccountID.map{accessible.contains($0)} ?? false
                if sourceVisible != destinationVisible {
                    let accountID=sourceVisible ? transfer.accountID : transfer.destinationAccountID!
                    calculations.transactions.append(Transaction(id:"restricted-transfer:"+transfer.id,accountID:accountID,date:transfer.date,merchant:"Transfer",amount:sourceVisible ? -transfer.amount : transfer.amount,kind:.adjustment,status:transfer.status))
                }
            }
            let result:JSONValue
            let reads:Set<String>=Set(HistoricalQueries.tools.map(\.name)).union(["get_status","get_overview","get_net_worth","list_accounts","list_categories","list_rules","search_transactions","get_budget","get_portfolio","list_goals","get_change_history","list_payees","list_connections","list_egress"])
            if reads.contains(req.tool){
                switch req.tool{
                case "resolve_merchants","get_history_coverage","get_monthly_spending","get_supporting_transactions": result=try HistoricalQueries.execute(tool:req.tool,arguments:args,state:scoped)
                case "get_status":result = .object(["connected":.bool(true),"locked":.bool(false),"read_only":.bool(grant.readOnly),"scopes":try .encode(grant.scopes)])
                case "list_categories": result=try .encode(state.categories)
                case "list_rules": guard grant.accountIDs.isEmpty else{throw VaultError.message("ACCOUNT_RESTRICTED")};result=try .encode(state.rules)
                case "list_payees": guard grant.accountIDs.isEmpty else{throw VaultError.message("ACCOUNT_RESTRICTED: Full-environment access is required for payee profiles.")};result=try .encode(state.payees.sorted{$0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending})
                case "get_net_worth", "get_overview":
                    let summary = FinanceEngine.overview(calculations,
                        month: req.tool == "get_overview" ? args["month"]?.stringValue : nil,
                        asOf: req.tool == "get_net_worth" ? args["as_of"]?.stringValue : nil)
                    var data = try JSONValue.encode(summary).objectValue ?? [:]
                    let missing = calculations.accounts.filter { $0.includedInNetWorth &&
                        FinanceEngine.converted(1, from: $0.currency, in: calculations, asOf: summary.asOf) == nil }
                    if !missing.isEmpty {
                        for field in ["netWorth", "assets", "liabilities"] { data[field] = .null }
                        if missing.contains(where: { $0.kind.isLiquid }) { data["cash"] = .null }
                    }
                    let activity = FinanceEngine.monthlyActivity(calculations, months: [summary.month], through: summary.asOf, includeCategories: false)[summary.month]
                    if activity?.missingIncomeConversion == true { data["income"] = .null }
                    if activity?.missingExpenseConversion == true {
                        data["spending"] = .null
                        data["budgetRemaining"] = .null
                    }
                    result = .object(data)
                case "list_accounts": result = .array(try scoped.accounts.map{a in .object(["account":try .encode(a),"balance":.string(NSDecimalNumber(decimal:FinanceEngine.balance(a,in:state)).stringValue)])})
                case "search_transactions":
                    let query=(args["query"]?.stringValue ?? "").lowercased(),limit=min(100,max(1,args["limit"]?.intValue ?? 50)),offset=min(1_000_000,max(0,args["offset"]?.intValue ?? 0))
                    let matches=scoped.transactions.filter{ t in
                        (query.isEmpty || t.merchant.lowercased().contains(query) || t.notes.lowercased().contains(query)) && (args["account_id"]?.stringValue.map{$0==t.accountID} ?? true) && (args["category_id"]?.stringValue.map{$0==t.categoryID} ?? true) && (args["start_date"]?.stringValue.map{t.date >= $0} ?? true) && (args["end_date"]?.stringValue.map{t.date <= $0} ?? true) && (args["kind"]?.stringValue.map{t.kind.rawValue == $0} ?? true) && (args["status"]?.stringValue.map{t.status.rawValue == $0} ?? true)
                    }.sorted{$0.date > $1.date}
                    result = .object(["transactions":try .encode(Array(matches.dropFirst(offset).prefix(limit)).map{t in var copy=t;copy.originalDescription=nil;return copy}),"total":.number(Decimal(matches.count)),"next_offset":offset+limit<matches.count ? .number(Decimal(offset+limit)):.null])
                case "get_budget":
                    guard grant.accountIDs.isEmpty else { throw VaultError.message("ACCOUNT_RESTRICTED: Full-environment access is required for budget plans.") }
                    let month = try text("month")
                    let activity = FinanceEngine.monthlyActivity(scoped, months: [month], through: FinanceDate.today, includeCategories: false)[month]
                    let spending = activity?.recordedSpending.map { JSONValue.string(Money.exactString($0)) } ?? .null
                    let coverage = activity?.missingExpenseConversion == true ? "Missing dated exchange rates" :
                        (activity?.recordedSpending == nil ? "No posted spending through today" : "Posted expenses through today")
                    result = .object(["month":.string(month), "lines":try .encode(state.budgets.filter { $0.month == month }),
                                      "spending":spending, "coverage":.string(coverage)])
                case "get_portfolio":
                    let limit=min(100,max(1,args["limit"]?.intValue ?? 50)),offset=min(1_000_000,max(0,args["offset"]?.intValue ?? 0))
                    let holdings=FinanceEngine.currentHoldings(scoped).sorted{$0.id<$1.id}
                    let activities=scoped.investmentActivities.sorted{$0.date==$1.date ? $0.id<$1.id:$0.date>$1.date}
                    result = .object(["holdings":try .encode(Array(holdings.dropFirst(offset).prefix(limit)).map{h in var copy=h;copy.originalDescription=nil;return copy}),"activities":try .encode(Array(activities.dropFirst(offset).prefix(limit)).map{a in var copy=a;copy.originalDescription=nil;return copy}),"holdings_total":.number(Decimal(holdings.count)),"activities_total":.number(Decimal(activities.count)),"next_offset":offset+limit<max(holdings.count,activities.count) ? .number(Decimal(offset+limit)):.null,"as_of":.string(FinanceDate.today)])
                case "list_goals":guard grant.accountIDs.isEmpty else{throw VaultError.message("ACCOUNT_RESTRICTED: Full-environment access is required for goals.")}
                    result = .array(try scoped.goals.map { g in
                        let missing = FinanceEngine.missingGoalCurrencies(g, in: scoped)
                        if !missing.isEmpty {
                            return .object(["goal":try .encode(g), "projection":.null, "missing_currencies":try .encode(missing.sorted())])
                        }
                        return .object(["goal":try .encode(g), "projection":try .encode(FinanceEngine.goalProjection(g,in:scoped))])
                    })
                case "list_connections":
                    guard grant.accountIDs.isEmpty else{throw VaultError.message("ACCOUNT_RESTRICTED: Full-environment access is required for statement connections.")}
                    result = .array(try state.connections.map{c in
                        let seen=store.document.connectionSeen[c.id]
                        var fields:[String:JSONValue]=[
                            "connection":try .encode(c),
                            "status":try .encode(Connections.status(c,state:state,observation:seen)),
                            "account_name":.string(state.accounts.first{$0.id==c.accountID}?.name ?? ""),
                            "recipe":.string(Connections.recipeDescription(c))]
                        if let seen{fields["last_seen"]=try .encode(seen)}
                        return .object(fields)
                    })
                case "list_egress":
                    guard grant.accountIDs.isEmpty else{throw VaultError.message("ACCOUNT_RESTRICTED: Full-environment access is required for the egress ledger.")}
                    let limit=min(100,max(1,args["limit"]?.intValue ?? 20))
                    let records=store.document.egress.suffix(limit).reversed().map{r in
                        JSONValue.object(["id":.string(r.id),"date":.string(r.date),"destination":.string(r.destination),"provider":.string(r.provider),"model":.string(r.model),"question":.string(r.question),"request":.string(r.request),"response":.string(r.response),"outcome":.string(r.outcome),"detail":.string(r.detail),"request_bytes":.number(Decimal(r.requestBytes)),"seconds":.number(Decimal(r.seconds)),"sensitive_numbers":.number(Decimal(r.sensitiveNumbers)),"body_pruned":.bool(r.bodyPruned)])
                    }
                    result = .object(["summary":try .encode(EgressLedger.summary(store.document.egress)),"records":.array(Array(records))])
                default:
                    guard grant.accountIDs.isEmpty else{throw VaultError.message("ACCOUNT_RESTRICTED: Full-environment access is required for the audit log.")}
                    result = .array(store.document.history.suffix(min(100,max(1,args["limit"]?.intValue ?? 20))).reversed().map{.object(["id":.string($0.id),"date":.string($0.date),"actor":.string($0.actor),"label":.string($0.label),"undone":.bool($0.undone)])})
                }
            }else if req.tool=="preview_import" {
                try writeScope("imports");let accountID=try text("account_id");try canAccess(accountID)
                guard state.accounts.contains(where:{$0.id==accountID}) else{throw VaultError.message("ACCOUNT_NOT_FOUND")}
                let path=try text("path");guard path.hasPrefix("/")else{throw VaultError.message("FILE_ACCESS_DENIED: An absolute path is required.")};let file=URL(fileURLWithPath:path).resolvingSymlinksInPath().standardizedFileURL
                let allowed=allowedImportDirectories[store.environmentID] ?? []
                guard allowed.contains(where:{let dir=$0.resolvingSymlinksInPath().standardizedFileURL.path;return file.path.hasPrefix(dir+"/")}) else{throw VaultError.message("FILE_ACCESS_DENIED: Approve an import folder in Tally Book Settings.")}
                var preview=try ImportEngine.preview(url:file,accountID:accountID,environmentID:store.environmentID)
                preview=ImportEngine.review(preview,in:state)
                previewOrder.removeAll{previews[$0]==nil}
                while previewOrder.count >= 8 { previews.removeValue(forKey:previewOrder.removeFirst()) }
                previews[preview.id]=preview;previewOrder.append(preview.id)
                result = .object(["preview_id":.string(preview.id),"rows":try .encode(Array(preview.rows.prefix(100))),"holding_rows":try .encode(Array(preview.holdingRows.prefix(100))),"activity_rows":try .encode(Array(preview.activityRows.prefix(100))),"row_count":.number(Decimal(preview.selectedRecordCount)),"unresolved":.number(Decimal(preview.unresolvedCount)),"warnings":try .encode(preview.warnings),"payee_groups":try .encode(PayeeMemory.groups(of:preview.rows,in:state)),"file_signature":.string(PayeeMemory.signature(for:preview)),"remembered_file":.bool(PayeeMemory.profile(forFileSignature:PayeeMemory.signature(for:preview),in:state) != nil)])
            }else{
                let idempotency=try text("idempotency_key")
                let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys];let canonical=try encoder.encode(JSONValue.object(args));let fingerprint=ImportEngine.fingerprint(Data((req.tool+String(data:canonical,encoding:.utf8)!).utf8))
                let actor="Agent:"+grant.id
                var extraFields:[String:JSONValue]?
                let scopes=["sync_bridge":"imports","create_transaction":"transactions","update_transaction":"transactions","categorize_transactions":"transactions","update_budget":"budgets","update_goal":"goals","record_valuation":"valuations","commit_import":"imports","create_category":"transactions","update_category":"transactions","create_rule":"transactions","update_rule":"transactions","create_goal":"goals","set_goal_allocation":"goals","record_holding":"valuations","record_investment_activity":"valuations","create_account":"transactions","update_account":"transactions","create_payee":"transactions","update_payee":"transactions","delete_payee":"transactions","create_connection":"imports","update_connection":"imports","delete_connection":"imports"]
                if req.tool == "undo_change" {
                    guard !grant.readOnly,grant.accountIDs.isEmpty else{throw VaultError.message("ACCESS_DENIED")}
                    let changeID=try text("change_id")
                    guard let entry=store.document.history.first(where:{$0.id==changeID && $0.actor==actor}) else{throw VaultError.message("Only changes made by this agent may be undone through MCP.")}
                    let originalTool=entry.label.replacingOccurrences(of:"Undo: ",with:"").replacingOccurrences(of:" ",with:"_")
                    guard let scope=scopes[originalTool] else{throw VaultError.message("UNDO_SCOPE_DENIED")}
                    try writeScope(scope)
                } else {
                    guard let scope=scopes[req.tool] else{throw VaultError.message("UNKNOWN_TOOL")}
                    try writeScope(scope)
                    if ["update_budget","update_goal","create_goal","set_goal_allocation","create_category","update_category","create_rule","update_rule","create_account","create_payee","update_payee","delete_payee","create_connection","update_connection","delete_connection"].contains(req.tool),!grant.accountIDs.isEmpty{throw VaultError.message("ACCOUNT_RESTRICTED: Full-environment access is required for household plans.")}
                }
                guard idempotency.count <= 200 else{throw VaultError.message("INVALID_ARGUMENT: idempotency_key is too long")}
                // Replays are checked before optimistic revisions: a successful first call has already advanced them.
                if let receipt=store.document.receipts[actor+":"+idempotency] {
                    guard receipt.fingerprint==fingerprint else{throw VaultError.message("IDEMPOTENCY_CONFLICT")}
                    if !grant.accountIDs.isEmpty {
                        guard let audit=store.document.history.first(where:{$0.id==receipt.result.changeID}) else{throw VaultError.message("ACCESS_DENIED")}
                        for patch in audit.patches {
                            for data in [patch.before,patch.after].compactMap({$0}) {
                                if let value=try JSONSerialization.jsonObject(with:data,options:.fragmentsAllowed) as? [String:Any] {
                                    if patch.collection == "accounts",let id=value["id"] as? String{try canAccess(id)}
                                    if let id=value["accountID"] as? String{try canAccess(id)}
                                    if let id=value["destinationAccountID"] as? String{try canAccess(id)}
                                }
                            }
                        }
                    }
                    return BrokerResponse(success:true,result:.object(["environment_id":.string(store.environmentID),"environment_name":.string(environmentName),"state_revision":.number(Decimal(store.document.revision)),"data":try .encode(receipt.result)]),environmentID:store.environmentID)
                }
                if req.tool=="undo_change" {
                    guard !grant.readOnly,grant.accountIDs.isEmpty else{throw VaultError.message("ACCESS_DENIED")}
                    let changeID=try text("change_id")
                    guard store.document.history.contains(where:{$0.id==changeID && $0.actor==actor}) else{throw VaultError.message("Only changes made by this agent may be undone through MCP.")}
                    if args["dry_run"]?.boolValue==true{try Self.validateUndo(changeID,document:store.document);result = .object(["dry_run":.bool(true),"valid":.bool(true),"change_id":.string(changeID)])}
                    else{result=try .encode(store.undo(changeID:changeID,actor:actor,idempotencyKey:idempotency,fingerprint:fingerprint))}
                }else{
                    var operation:((inout FinanceState)throws->Void)
                    switch req.tool{
                    case "create_account":
                        let name=try text("name").trimmingCharacters(in:.whitespacesAndNewlines)
                        guard !name.isEmpty else{throw VaultError.message("ACCOUNT_NAME_EMPTY: Give the account a name.")}
                        guard !state.accounts.contains(where:{$0.name.caseInsensitiveCompare(name) == .orderedSame && !$0.isArchived}) else{throw VaultError.message("ACCOUNT_NAME_EXISTS: An active account already uses this name.")}
                        guard let kind=AccountKind(rawValue:try text("kind")) else{throw VaultError.message("INVALID_KIND: Unsupported account kind.")}
                        guard let mode=ValuationMode(rawValue:args["valuation_mode"]?.stringValue ?? "ledger") else{throw VaultError.message("INVALID_VALUATION_MODE")}
                        guard mode != .holdings || kind.isInvestment else{throw VaultError.message("HOLDINGS_MODE_REQUIRES_INVESTMENT_ACCOUNT: Only investment accounts hold positions.")}
                        let opening=try Self.signedOpeningBalance(try decimal("opening_balance"),kind:kind,creditBalance:args["credit_balance"]?.boolValue ?? false)
                        let day=try Self.validDate(try text("opening_date"),"opening_date")
                        let currency=try Self.currencyCode(args["currency"]?.stringValue,fallback:state.currency)
                        let account=Account(name:name,institution:args["institution"]?.stringValue ?? "",kind:kind,currency:currency,openingBalance:mode == .manual ? 0:opening,openingDate:day,includedInNetWorth:args["included_in_net_worth"]?.boolValue ?? true,owner:args["owner"]?.stringValue ?? "Shared",valuationMode:mode,manualValue:mode == .manual ? opening:nil,valuationDate:mode == .manual ? day:nil,color:args["color"]?.stringValue ?? "forest")
                        operation={s in
                            // Mirror the account form: a manual-mode opening figure is a dated valuation, not a ledger balance.
                            if mode == .manual{s.valuations.append(AccountValuation(accountID:account.id,date:day,value:opening,source:actor))}
                            s.accounts.append(account)
                        }
                    case "update_account":
                        let id=try text("account_id");try canAccess(id)
                        guard var account=state.accounts.first(where:{$0.id==id}) else{throw VaultError.message("ACCOUNT_ID_NOT_FOUND")}
                        try version(account.revision)
                        if let raw=args["name"]?.stringValue {
                            let name=raw.trimmingCharacters(in:.whitespacesAndNewlines)
                            guard !name.isEmpty else{throw VaultError.message("ACCOUNT_NAME_EMPTY: Give the account a name.")}
                            guard !state.accounts.contains(where:{$0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame && !$0.isArchived}) else{throw VaultError.message("ACCOUNT_NAME_EXISTS: An active account already uses this name.")}
                            account.name=name
                        }
                        guard let kind=AccountKind(rawValue:args["kind"]?.stringValue ?? account.kind.rawValue) else{throw VaultError.message("INVALID_KIND: Unsupported account kind.")}
                        guard let mode=ValuationMode(rawValue:args["valuation_mode"]?.stringValue ?? account.valuationMode.rawValue) else{throw VaultError.message("INVALID_VALUATION_MODE")}
                        guard mode != .holdings || kind.isInvestment else{throw VaultError.message("HOLDINGS_MODE_REQUIRES_INVESTMENT_ACCOUNT: Only investment accounts hold positions.")}
                        let priorDate=mode == .manual ? account.valuationDate ?? account.openingDate:account.openingDate
                        let day=try Self.validDate(args["opening_date"]?.stringValue ?? priorDate,"opening_date")
                        let prior=mode == .manual ? account.manualValue ?? account.openingBalance:account.openingBalance
                        let supplied=args["opening_balance"] != nil
                        let opening=supplied ? try Self.signedOpeningBalance(try decimal("opening_balance"),kind:kind,creditBalance:args["credit_balance"]?.boolValue ?? false):prior
                        account.kind=kind;account.valuationMode=mode
                        if mode == .manual{account.manualValue=opening;account.valuationDate=day}else{account.openingBalance=opening;account.openingDate=day}
                        if let v=args["institution"]?.stringValue{account.institution=v}
                        if let v=args["owner"]?.stringValue{account.owner=v}
                        if let v=args["currency"]?.stringValue{account.currency=try Self.currencyCode(v,fallback:account.currency)}
                        if let v=args["included_in_net_worth"]?.boolValue{account.includedInNetWorth=v}
                        if let v=args["color"]?.stringValue{account.color=v}
                        if let v=args["is_archived"]?.boolValue{account.isArchived=v}
                        let datedValue=mode == .manual && (supplied || args["opening_date"] != nil)
                        operation={s in
                            if datedValue{s.valuations.append(AccountValuation(accountID:id,date:day,value:opening,source:actor))}
                            if let i=s.accounts.firstIndex(where:{$0.id==id}){s.accounts[i]=account}
                            // An opening balance or method change invalidates any saved reconciliation for this account.
                            for i in s.reconciliations.indices where s.reconciliations[i].accountID==id{s.reconciliations[i].isStale=true}
                        }
                    case "create_category":
                        let name=try text("name").trimmingCharacters(in:.whitespacesAndNewlines)
                        guard !name.isEmpty,!state.categories.contains(where:{$0.name.caseInsensitiveCompare(name) == .orderedSame}) else{throw VaultError.message("CATEGORY_NAME_EXISTS_OR_EMPTY")}
                        let category=Category(name:name,icon:args["icon"]?.stringValue ?? "tag",isIncome:args["is_income"]?.boolValue ?? false)
                        operation={$0.categories.append(category)}
                    case "update_category":
                        try version(store.document.revision,"expected_state_revision")
                        let id=try text("category_id");guard var category=state.categories.first(where:{$0.id==id})else{throw VaultError.message("RECORD_NOT_FOUND")}
                        if let name=args["name"]?.stringValue{guard !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,!state.categories.contains(where:{$0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame})else{throw VaultError.message("CATEGORY_NAME_EXISTS_OR_EMPTY")};category.name=name}
                        if let icon=args["icon"]?.stringValue{category.icon=icon}
                        operation={s in if let i=s.categories.firstIndex(where:{$0.id==id}){s.categories[i]=category}}
                    case "create_rule","update_rule":
                        if req.tool == "update_rule"{try version(store.document.revision,"expected_state_revision")}
                        let contains=try text("contains").trimmingCharacters(in:.whitespacesAndNewlines),categoryID=try text("category_id")
                        guard !contains.isEmpty,state.categories.contains(where:{$0.id==categoryID})else{throw VaultError.message("INVALID_RULE")}
                        let priority=args["priority"]?.intValue ?? 0
                        guard (-1000...1000).contains(priority)else{throw VaultError.message("INVALID_PRIORITY")}
                        if req.tool == "create_rule"{
                            let applyExisting=args["apply_existing"]?.boolValue ?? false
                            if !applyExisting{let rule=CategorizationRule(contains:contains,categoryID:categoryID,priority:priority);operation={$0.rules.append(rule)}}
                            else{
                                let willChange=RuleTeaching.matches(phrase:contains,categoryID:categoryID,in:state).filter{$0.categoryID != categoryID}.count
                                extraFields=["reclassified":.number(Decimal(willChange))]
                                operation={s in
                                    RuleTeaching.apply(phrase:contains,categoryID:categoryID,reclassifyExisting:false,in:&s)
                                    if let i=s.rules.firstIndex(where:{$0.exactPurchase != true && $0.contains.caseInsensitiveCompare(contains) == .orderedSame}){s.rules[i].priority=priority}
                                    _=RuleTeaching.reclassify(phrase:contains,categoryID:categoryID,in:&s)
                                }
                            }
                        }
                        else{let id=try text("rule_id");guard state.rules.contains(where:{$0.id==id})else{throw VaultError.message("RECORD_NOT_FOUND")};operation={s in if let i=s.rules.firstIndex(where:{$0.id==id}){s.rules[i].contains=contains;s.rules[i].categoryID=categoryID;s.rules[i].priority=priority}}}
                    case "create_payee","update_payee","delete_payee":
                        if req.tool != "create_payee"{try version(store.document.revision,"expected_state_revision")}
                        func payeeKind()throws->TransactionKind?{
                            guard let raw=args["kind"]?.stringValue else{return nil}
                            guard let kind=TransactionKind(rawValue:raw)else{throw VaultError.message("INVALID_KIND")}
                            return kind
                        }
                        func destination(_ kind:TransactionKind?,current:String?)throws->String?{
                            let id=args["destination_account_id"]?.stringValue ?? current
                            if let id{guard state.accounts.contains(where:{$0.id==id})else{throw VaultError.message("ACCOUNT_NOT_FOUND")};try canAccess(id)}
                            if kind == .transfer,id == nil{throw VaultError.message("INVALID_PAYEE: A transfer payee needs destination_account_id.")}
                            if kind != nil,kind != .transfer,id != nil{throw VaultError.message("INVALID_PAYEE: Only transfer payees have a destination account.")}
                            return id
                        }
                        if req.tool == "create_payee"{
                            let descriptor=args["descriptor"]?.stringValue ?? args["key"]?.stringValue ?? ""
                            let key=args["key"]?.stringValue ?? PayeeMemory.normalize(descriptor)
                            guard !key.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{throw VaultError.message("INVALID_PAYEE: Supply a descriptor or a match key.")}
                            let scope=args["account_id"]?.stringValue
                            guard !state.payees.contains(where:{$0.key==key && $0.accountID==scope})else{throw VaultError.message("PAYEE_EXISTS")}
                            let kind=try payeeKind()
                            let destinationID=try destination(kind,current:nil)
                            if let categoryID=args["category_id"]?.stringValue{guard state.categories.contains(where:{$0.id==categoryID})else{throw VaultError.message("CATEGORY_NOT_FOUND")}}
                            if let accountID=args["account_id"]?.stringValue{guard state.accounts.contains(where:{$0.id==accountID})else{throw VaultError.message("ACCOUNT_NOT_FOUND")};try canAccess(accountID)}
                            let payee=Payee(key:key,displayName:args["name"]?.stringValue ?? PayeeMemory.displayName(descriptor.isEmpty ? key:descriptor),categoryID:args["category_id"]?.stringValue,kind:kind,destinationAccountID:destinationID,accountID:args["account_id"]?.stringValue,autoApply:args["auto_apply"]?.boolValue ?? true,source:.agent)
                            operation={PayeeMemory.upsert(payee,into:&$0)}
                        }else{
                            let id=try text("payee_id");guard var payee=state.payees.first(where:{$0.id==id})else{throw VaultError.message("RECORD_NOT_FOUND")}
                            if req.tool == "delete_payee"{operation={s in s.payees.removeAll{$0.id==id}}}
                            else{
                                try version(payee.revision)
                                if let name=args["name"]?.stringValue{guard !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{throw VaultError.message("INVALID_PAYEE: A name is required.")};payee.displayName=name}
                                if let key=args["key"]?.stringValue{guard !key.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{throw VaultError.message("INVALID_PAYEE: A key is required.")};payee.key=key}
                                if args["category_id"] != nil{payee.categoryID=args["category_id"]?.stringValue;if let categoryID=payee.categoryID{guard state.categories.contains(where:{$0.id==categoryID})else{throw VaultError.message("CATEGORY_NOT_FOUND")}}}
                                if args["kind"] != nil{payee.kind=try payeeKind()}
                                payee.destinationAccountID=try destination(payee.kind,current:payee.destinationAccountID)
                                if let auto=args["auto_apply"]?.boolValue{payee.autoApply=auto}
                                payee.source = .agent
                                operation={s in if let i=s.payees.firstIndex(where:{$0.id==id}){s.payees[i]=payee}}
                            }
                        }
                    case "create_goal":
                        guard let kind=GoalKind(rawValue:try text("kind"))else{throw VaultError.message("INVALID_KIND")}
                        let eligible=args["eligible_account_ids"]?.arrayValue?.compactMap(\.stringValue) ?? []
                        guard eligible.allSatisfy({id in state.accounts.contains{$0.id==id && !$0.kind.isLiability}})else{throw VaultError.message("INVALID_ELIGIBLE_ACCOUNT")}
                        let goal=Goal(name:try text("name"),kind:kind,targetAmount:try decimal("target_amount"),targetDate:try text("target_date"),monthlyContribution:args["monthly_contribution"] == nil ? 0:try decimal("monthly_contribution"),beneficiary:args["beneficiary"]?.stringValue ?? "",eligibleAccountIDs:eligible)
                        operation={$0.goals.append(goal)}
                    case "set_goal_allocation":
                        let id=try text("goal_id"),accountID=try text("account_id"),amount=try decimal("amount")
                        guard let goal=state.goals.first(where:{$0.id==id})else{throw VaultError.message("RECORD_NOT_FOUND")};try version(goal.revision)
                        guard let account=state.accounts.first(where:{$0.id==accountID}),FinanceEngine.isEligible(account,for:goal),amount>=0 else{throw VaultError.message("INELIGIBLE_GOAL_FUNDS")}
                        let other=state.goals.filter{$0.id != id}.flatMap(\.allocations).filter{$0.accountID==accountID}.reduce(Decimal(0)){$0+$1.amount}
                        guard amount+other<=max(0,FinanceEngine.balance(account,in:state))else{throw VaultError.message("GOAL_OVERALLOCATION: This account is already reserved for other goals.")}
                        operation={s in if let i=s.goals.firstIndex(where:{$0.id==id}){s.goals[i].allocations.removeAll{$0.accountID==accountID};if amount>0{s.goals[i].allocations.append(GoalAllocation(accountID:accountID,amount:amount))}}}
                    case "record_holding":
                        let accountID=try text("account_id");try canAccess(accountID)
                        guard let account=state.accounts.first(where:{$0.id==accountID}),account.kind.isInvestment,account.valuationMode == .holdings else{throw VaultError.message("HOLDINGS_MODE_REQUIRED: Configure this investment account in Tally Book first.")}
                        let symbol=try text("symbol").uppercased(),day=try text("as_of"),quantity=try decimal("quantity"),price=try decimal("price")
                        let basis=args["cost_basis"] == nil ? nil:try decimal("cost_basis")
                        if let id=args["holding_id"]?.stringValue {
                            guard let old=state.holdings.first(where:{$0.id==id && $0.accountID==accountID})else{throw VaultError.message("RECORD_NOT_FOUND")};try version(old.revision)
                            var holding=old;holding.symbol=symbol;holding.quantity=quantity;holding.price=price;holding.priceDate=day;holding.snapshotDate=day;holding.costBasis=basis
                            if let name=args["name"]?.stringValue{holding.name=name};if let cls=args["asset_class"]?.stringValue{holding.assetClass=cls}
                            operation={s in if let i=s.holdings.firstIndex(where:{$0.id==id}){s.holdings[i]=holding}}
                        }else{
                            guard !state.holdings.contains(where:{$0.accountID==accountID && $0.symbol.caseInsensitiveCompare(symbol) == .orderedSame && $0.snapshotDate==day})else{throw VaultError.message("SNAPSHOT_EXISTS: Supply holding_id and expected_revision to edit this date.")}
                            let holding=Holding(accountID:accountID,symbol:symbol,name:args["name"]?.stringValue ?? symbol,assetClass:args["asset_class"]?.stringValue ?? "Equity",quantity:quantity,price:price,priceDate:day,costBasis:basis)
                            operation={$0.holdings.append(holding)}
                        }
                    case "record_investment_activity":
                        let accountID=try text("account_id");try canAccess(accountID)
                        guard let account=state.accounts.first(where:{$0.id==accountID}),account.kind.isInvestment,account.valuationMode == .holdings else{throw VaultError.message("HOLDINGS_MODE_REQUIRED")}
                        guard let kind=InvestmentActivityKind(rawValue:try text("kind"))else{throw VaultError.message("INVALID_KIND")}
                        let activity=InvestmentActivity(accountID:accountID,symbol:try text("symbol"),date:try text("date"),kind:kind,quantity:try decimal("quantity"),price:try decimal("price"),amount:try decimal("amount"),linkedTransactionID:args["linked_transaction_id"]?.stringValue,afterSnapshotID:args["after_snapshot_id"]?.stringValue,afterSnapshotRevision:args["after_snapshot_revision"]?.intValue)
                        operation={$0.investmentActivities.append(activity)}
                    case "create_transaction":
                        try writeScope("transactions");let accountID=try text("account_id");try canAccess(accountID)
                        guard let kind=TransactionKind(rawValue:try text("kind")) else{throw VaultError.message("INVALID_KIND")}
                        if let destination=args["destination_account_id"]?.stringValue{try canAccess(destination)}
                        let t=Transaction(accountID:accountID,date:try text("date"),merchant:try text("merchant"),amount:try decimal("amount"),kind:kind,categoryID:args["category_id"]?.stringValue,destinationAccountID:args["destination_account_id"]?.stringValue,notes:args["notes"]?.stringValue ?? "")
                        operation={ $0.transactions.append(t) }
                    case "update_transaction":
                        try writeScope("transactions");let id=try text("transaction_id")
                        guard let old=state.transactions.first(where:{$0.id==id})else{throw VaultError.message("RECORD_NOT_FOUND")};try canAccess(old.accountID);if let dest=old.destinationAccountID{try canAccess(dest)};try version(old.revision)
                        var updated=old
                        if let v=args["account_id"]?.stringValue{try canAccess(v);updated.accountID=v}
                        if args["amount"] != nil{updated.amount=try decimal("amount")};if let v=args["merchant"]?.stringValue{updated.merchant=v};if let v=args["date"]?.stringValue{updated.date=v};if let v=args["category_id"]?.stringValue{updated.categoryID=v};if let v=args["notes"]?.stringValue{updated.notes=v}
                        if let v=args["kind"]?.stringValue{guard let k=TransactionKind(rawValue:v)else{throw VaultError.message("INVALID_KIND")};updated.kind=k}
                        if let v=args["destination_account_id"]?.stringValue{try canAccess(v);updated.destinationAccountID=v}
                        operation={s in guard let i=s.transactions.firstIndex(where:{$0.id==id})else{throw VaultError.message("RECORD_NOT_FOUND")};s.transactions[i]=updated}
                    case "categorize_transactions":
                        try writeScope("transactions");let ids=args["transaction_ids"]?.arrayValue?.compactMap(\.stringValue) ?? [];guard !ids.isEmpty,ids.count<=grant.maxBatch else{throw VaultError.message("BATCH_LIMIT_EXCEEDED")};let category=try text("category_id"),versions=args["expected_revisions"]?.objectValue ?? [:]
                        for id in ids{guard let t=state.transactions.first(where:{$0.id==id})else{throw VaultError.message("RECORD_NOT_FOUND")};try canAccess(t.accountID);if let destination=t.destinationAccountID{try canAccess(destination)};guard versions[id]?.intValue==t.revision else{throw VaultError.message("VERSION_CONFLICT")};guard t.splits.isEmpty else{throw VaultError.message("SPLIT_REVIEW_REQUIRED")}}
                        operation={s in for i in s.transactions.indices where ids.contains(s.transactions[i].id){s.transactions[i].categoryID=category}}
                    case "update_budget":
                        try writeScope("budgets");guard grant.accountIDs.isEmpty else{throw VaultError.message("Full-environment access is required for budget editing")}
                        let month=try text("month"),category=try text("category_id")
                        guard FinanceDate.date(month + "-01") != nil else{throw VaultError.message("INVALID_ARGUMENT: month must be a YYYY-MM month.")}
                        guard state.categories.contains(where:{$0.id==category}) else{throw VaultError.message("CATEGORY_NOT_FOUND: No category has that id.")}
                        let suppliedItems=args["items"] != nil
                        var items:[BudgetItem]=[]
                        if let raw=args["items"] {
                            guard let list=raw.arrayValue else{throw VaultError.message("INVALID_ARGUMENT: items must be an array of {name, amount} objects.")}
                            var seen=Set<String>()
                            for (index,entry) in list.enumerated() {
                                guard let name=entry["name"]?.stringValue?.trimmingCharacters(in:.whitespacesAndNewlines),!name.isEmpty else{throw VaultError.message("INVALID_ARGUMENT: items[\(index)].name is required.")}
                                guard let amountText=entry["amount"]?.stringValue ?? entry["amount"].flatMap({if case .number(let n)=$0 {return NSDecimalNumber(decimal:n).stringValue};return nil}),let value=Decimal(string:amountText),value >= 0,!value.isNaN else{throw VaultError.message("INVALID_ARGUMENT: items[\(index)].amount must be a nonnegative decimal string.")}
                                let id=entry["id"]?.stringValue ?? UUID().uuidString
                                guard seen.insert(id).inserted else{throw VaultError.message("DUPLICATE_ITEM_ID: Two line items share an id.")}
                                items.append(BudgetItem(id:id,name:name,amount:value))
                            }
                        }
                        let itemsTotal=items.reduce(Decimal(0)){$0+$1.amount}
                        let old=state.budgets.first{$0.month==month && $0.categoryID==category};if let old{try version(old.revision)}
                        let amount:Decimal
                        if args["planned"] != nil {
                            amount=try decimal("planned")
                            guard amount >= 0 else{throw VaultError.message("INVALID_ARGUMENT: planned must be nonnegative.")}
                            if suppliedItems,!items.isEmpty,amount != itemsTotal {throw VaultError.message("BUDGET_PLANNED_MISMATCH: The line items add up to \(itemsTotal) but planned is \(amount). Supply only items, or make the total agree.")}
                            if !suppliedItems,let existing=old?.items,!existing.isEmpty,amount != existing.reduce(Decimal(0),{$0+$1.amount}) {throw VaultError.message("BUDGET_ITEMS_EXIST: This category is broken into named line items that add up to \(existing.reduce(Decimal(0),{$0+$1.amount})). Supply items so the breakdown and total stay in agreement.")}
                        } else if suppliedItems { amount=itemsTotal }
                        else { throw VaultError.message("INVALID_ARGUMENT: planned is required unless items are supplied.") }
                        let finalItems=suppliedItems ? items : (old?.items ?? [])
                        operation={s in if let i=s.budgets.firstIndex(where:{$0.month==month && $0.categoryID==category}){s.budgets[i].planned=amount;s.budgets[i].items=finalItems;s.budgets[i].revision += 1}else{s.budgets.append(BudgetLine(month:month,categoryID:category,planned:amount,items:finalItems))}}
                    case "update_goal":
                        try writeScope("goals");let id=try text("goal_id");guard var goal=state.goals.first(where:{$0.id==id})else{throw VaultError.message("RECORD_NOT_FOUND")};try version(goal.revision);for a in goal.allocations{try canAccess(a.accountID)}
                        if let v=args["name"]?.stringValue{goal.name=v};if let v=args["target_date"]?.stringValue{goal.targetDate=v};if args["target_amount"] != nil{goal.targetAmount=try decimal("target_amount")};if args["monthly_contribution"] != nil{goal.monthlyContribution=try decimal("monthly_contribution")}
                        operation={s in if let i=s.goals.firstIndex(where:{$0.id==id}){s.goals[i]=goal}}
                    case "record_valuation":
                        try writeScope("valuations");let id=try text("account_id");try canAccess(id);guard let a=state.accounts.first(where:{$0.id==id})else{throw VaultError.message("RECORD_NOT_FOUND")};try version(a.revision)
                        guard a.valuationMode == .manual else{throw VaultError.message("MANUAL_MODE_REQUIRED: Configure this account for manual valuation in Tally Book first.")}
                        let amount=try decimal("value"),day=try text("as_of")
                        let source=(args["source"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap{$0.isEmpty ? nil : $0} ?? actor
                        guard FinanceDate.date(day) != nil else{throw VaultError.message("INVALID_ARGUMENT: as_of must be a valid date.")}
                        operation={s in
                            guard let i=s.accounts.firstIndex(where:{$0.id==id})else{throw VaultError.message("RECORD_NOT_FOUND")}
                            // Preserve the initial cached value before replacing it with a newer observation.
                            if let previous=a.manualValue,let date=a.valuationDate,!s.valuations.contains(where:{$0.accountID==id && $0.date==date && $0.value==previous}) {
                                s.valuations.append(AccountValuation(accountID:id,date:date,value:previous,source:"Previous manual value"))
                            }
                            s.valuations.append(AccountValuation(accountID:id,date:day,value:amount,source:String(source.prefix(80))))
                            let latestDate=s.valuations.filter{$0.accountID==id}.map(\.date).max()
                            if latestDate==day {s.accounts[i].manualValue=amount;s.accounts[i].valuationDate=day}
                            // Backdated observations still advance optimistic concurrency for this account.
                            s.accounts[i].revision=a.revision+1
                        }
                    case "commit_import":
                        try writeScope("imports");let id=try text("preview_id");guard let preview=previews[id],preview.environmentID==store.environmentID else{throw VaultError.message("PREVIEW_NOT_FOUND")};try canAccess(preview.accountID);for row in preview.selectedRows{if let destination=row.destinationAccountID{try canAccess(destination)}};guard preview.selectedRecordCount<=grant.maxBatch else{throw VaultError.message("BATCH_LIMIT_EXCEEDED: Review and commit this batch in Tally Book.")}
                        operation={s in
                            let prior=Dictionary(s.transactions.map{($0.id,$0)},uniquingKeysWith:{$1})
                            _=try ImportEngine.commit(preview,into:&s,environmentID:store.environmentID)
                            for transaction in s.transactions where prior[transaction.id] != transaction {
                                for record in [prior[transaction.id],transaction].compactMap({$0}) {
                                    try canAccess(record.accountID)
                                    if let destination=record.destinationAccountID{try canAccess(destination)}
                                }
                            }
                        }
                    case "create_connection":
                        try writeScope("imports");guard grant.accountIDs.isEmpty else{throw VaultError.message("ACCOUNT_RESTRICTED: Full-environment access is required for statement connections.")}
                        let accountID=try text("account_id")
                        guard state.accounts.contains(where:{$0.id==accountID}) else{throw VaultError.message("ACCOUNT_NOT_FOUND: No account has that id.")}
                        let name=try text("name"),statementsURL=try AgentRouter.webAddress(args["statements_url"]?.stringValue),day=try AgentRouter.connectionDay(args["expected_day"]?.intValue),pattern=AgentRouter.filePattern(args["file_pattern"]?.stringValue)
                        let note=String((args["note"]?.stringValue ?? "").prefix(200))
                        operation={s in s.connections.append(AccountConnection(name:name,accountID:accountID,statementsURL:statementsURL,expectedDay:day,filePattern:pattern,note:note))}
                    case "update_connection":
                        try writeScope("imports");guard grant.accountIDs.isEmpty else{throw VaultError.message("ACCOUNT_RESTRICTED: Full-environment access is required for statement connections.")}
                        let connectionID=try text("connection_id")
                        guard var connection=state.connections.first(where:{$0.id==connectionID}) else{throw VaultError.message("RECORD_NOT_FOUND")}
                        try version(connection.revision)
                        if let v=args["name"]?.stringValue{let trimmed=v.trimmingCharacters(in:.whitespacesAndNewlines);guard !trimmed.isEmpty else{throw VaultError.message("INVALID_ARGUMENT: name cannot be empty. Use delete_connection to remove it.")};connection.name=trimmed}
                        if let v=args["account_id"]?.stringValue{guard state.accounts.contains(where:{$0.id==v}) else{throw VaultError.message("ACCOUNT_NOT_FOUND: No account has that id.")};connection.accountID=v}
                        if args["statements_url"] != nil{connection.statementsURL=try AgentRouter.webAddress(args["statements_url"]?.stringValue)}
                        if let v=args["expected_day"]?.intValue{connection.expectedDay=try AgentRouter.connectionDay(v)}
                        if args["file_pattern"] != nil{connection.filePattern=AgentRouter.filePattern(args["file_pattern"]?.stringValue)}
                        if let v=args["note"]?.stringValue{connection.note=String(v.prefix(200))}
                        connection.revision += 1
                        operation={s in if let i=s.connections.firstIndex(where:{$0.id==connectionID}){s.connections[i]=connection}}
                    case "delete_connection":
                        try writeScope("imports");guard grant.accountIDs.isEmpty else{throw VaultError.message("ACCOUNT_RESTRICTED: Full-environment access is required for statement connections.")}
                        let connectionID=try text("connection_id")
                        guard let connection=state.connections.first(where:{$0.id==connectionID}) else{throw VaultError.message("RECORD_NOT_FOUND")}
                        try version(connection.revision)
                        operation={s in s.connections.removeAll{$0.id==connectionID}}
                    default:throw VaultError.message("UNKNOWN_TOOL")
                    }
                    if args["dry_run"]?.boolValue==true {
                        var copy=state;try operation(&copy);try FinanceEngine.validate(copy)
                        var fields:[String:JSONValue]=["dry_run":.bool(true),"valid":.bool(true),"tool":.string(req.tool)]
                        for (key,value) in extraFields ?? [:] { fields[key]=value }
                        result = .object(fields)
                    }
                    else{
                        let data=try JSONValue.encode(store.mutate(label:req.tool.replacingOccurrences(of:"_",with:" "),actor:actor,idempotencyKey:idempotency,fingerprint:fingerprint,operation))
                        if let extraFields { result = .object(extraFields.merging(["change":data]){ _, new in new }) } else { result = data }
                    }
                }
            }
            return BrokerResponse(success:true,result:.object(["environment_id":.string(store.environmentID),"environment_name":.string(environmentName),"state_revision":.number(Decimal(store.document.revision)),"data":result]),environmentID:store.environmentID)
        }catch{return BrokerResponse(success:false,error:error.localizedDescription,environmentID:req.environmentID)}
    }
    /// Agent-facing writes use the ledger sign convention so reads round-trip: negative balances are money owed.
    private static func signedOpeningBalance(_ value:Decimal,kind:AccountKind,creditBalance:Bool)throws->Decimal {
        guard kind.isLiability else{return value}
        if value > 0 && !creditBalance {
            throw VaultError.message("ACCOUNT_BALANCE_SIGN: A \(kind.rawValue) holds debt as a negative balance, so \(value) owed is recorded as -\(value). Set credit_balance true only when the account is overpaid.")
        }
        return creditBalance ? abs(value):-abs(value)
    }
    /// A statements page is stored, never fetched, so only web addresses are accepted.
    private static func webAddress(_ value:String?)throws->String {
        guard let raw=value?.trimmingCharacters(in:.whitespacesAndNewlines),!raw.isEmpty else{return ""}
        guard let url=URL(string:raw),let scheme=url.scheme?.lowercased(),scheme=="https" || scheme=="http",url.host?.isEmpty==false else{throw VaultError.message("INVALID_ARGUMENT: statements_url must be an http or https address.")}
        return raw
    }
    /// A file name pattern for the inbox: text, `*`, and `?` only. Kept short and
    /// free of path separators so it can only ever describe a file name.
    private static func filePattern(_ value:String?)->String {
        let raw=(value ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        return String(raw.replacingOccurrences(of:"/",with:"").prefix(120))
    }
    private static func connectionDay(_ value:Int?)throws->Int {
        guard let value else{return 1}
        guard Connections.expectedDayRange.contains(value) else{throw VaultError.message("INVALID_ARGUMENT: expected_day must be between 1 and 28, so every month has that day.")}
        return value
    }
    private static func validDate(_ value:String,_ field:String)throws->String {
        guard FinanceDate.date(value) != nil else{throw VaultError.message("INVALID_ARGUMENT: \(field) must be a valid YYYY-MM-DD date.")}
        return value
    }
    private static func currencyCode(_ value:String?,fallback:String)throws->String {
        guard let raw=value else{return fallback}
        let code=raw.trimmingCharacters(in:.whitespacesAndNewlines).uppercased()
        guard code.count == 3,code.allSatisfy(\.isLetter) else{throw VaultError.message("INVALID_CURRENCY: Use a three-letter currency code.")}
        return code
    }
    private static func validateUndo(_ changeID:String,document:VaultDocument)throws {
        _ = try VaultStore.previewUndo(changeID:changeID,document:document)
    }

}
