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
            if !grant.accountIDs.isEmpty { scoped.goals=[];scoped.budgets=[];scoped.recurring.removeAll{!accessible.contains($0.accountID)} }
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
            let reads:Set<String>=["get_status","get_overview","get_net_worth","list_accounts","list_categories","list_rules","search_transactions","get_budget","get_portfolio","list_goals","get_change_history"]
            if reads.contains(req.tool){
                switch req.tool{
                case "get_status":result = .object(["connected":.bool(true),"locked":.bool(false),"read_only":.bool(grant.readOnly),"scopes":try .encode(grant.scopes)])
                case "list_categories": result=try .encode(state.categories)
                case "list_rules": guard grant.accountIDs.isEmpty else{throw VaultError.message("ACCOUNT_RESTRICTED")};result=try .encode(state.rules)
                case "get_net_worth": result=try .encode(FinanceEngine.overview(calculations,asOf:args["as_of"]?.stringValue))
                case "get_overview": result=try .encode(FinanceEngine.overview(calculations,month:args["month"]?.stringValue))
                case "list_accounts": result = .array(try scoped.accounts.map{a in .object(["account":try .encode(a),"balance":.string(NSDecimalNumber(decimal:FinanceEngine.balance(a,in:state)).stringValue)])})
                case "search_transactions":
                    let query=(args["query"]?.stringValue ?? "").lowercased(),limit=min(100,max(1,args["limit"]?.intValue ?? 50)),offset=min(1_000_000,max(0,args["offset"]?.intValue ?? 0))
                    let matches=scoped.transactions.filter{ t in
                        (query.isEmpty || t.merchant.lowercased().contains(query) || t.notes.lowercased().contains(query)) && (args["account_id"]?.stringValue.map{$0==t.accountID} ?? true) && (args["category_id"]?.stringValue.map{$0==t.categoryID} ?? true) && (args["start_date"]?.stringValue.map{t.date >= $0} ?? true) && (args["end_date"]?.stringValue.map{t.date <= $0} ?? true) && (args["kind"]?.stringValue.map{t.kind.rawValue == $0} ?? true) && (args["status"]?.stringValue.map{t.status.rawValue == $0} ?? true)
                    }.sorted{$0.date > $1.date}
                    result = .object(["transactions":try .encode(Array(matches.dropFirst(offset).prefix(limit)).map{t in var copy=t;copy.originalDescription=nil;return copy}),"total":.number(Decimal(matches.count)),"next_offset":offset+limit<matches.count ? .number(Decimal(offset+limit)):.null])
                case "get_budget":guard grant.accountIDs.isEmpty else{throw VaultError.message("ACCOUNT_RESTRICTED: Full-environment access is required for budget plans.")};let month=try text("month");result = .object(["month":.string(month),"lines":try .encode(state.budgets.filter{$0.month==month}),"spending":.string(NSDecimalNumber(decimal:FinanceEngine.monthlySpending(scoped,month:month)).stringValue),"coverage":.string(grant.accountIDs.isEmpty ? "All accessible environment accounts":"Restricted accounts only; budget targets are environment-wide")])
                case "get_portfolio":
                    let limit=min(100,max(1,args["limit"]?.intValue ?? 50)),offset=min(1_000_000,max(0,args["offset"]?.intValue ?? 0))
                    let holdings=FinanceEngine.currentHoldings(scoped).sorted{$0.id<$1.id}
                    let activities=scoped.investmentActivities.sorted{$0.date==$1.date ? $0.id<$1.id:$0.date>$1.date}
                    result = .object(["holdings":try .encode(Array(holdings.dropFirst(offset).prefix(limit)).map{h in var copy=h;copy.originalDescription=nil;return copy}),"activities":try .encode(Array(activities.dropFirst(offset).prefix(limit)).map{a in var copy=a;copy.originalDescription=nil;return copy}),"holdings_total":.number(Decimal(holdings.count)),"activities_total":.number(Decimal(activities.count)),"next_offset":offset+limit<max(holdings.count,activities.count) ? .number(Decimal(offset+limit)):.null,"as_of":.string(FinanceDate.today)])
                case "list_goals":guard grant.accountIDs.isEmpty else{throw VaultError.message("ACCOUNT_RESTRICTED: Full-environment access is required for goals.")};result = .array(try scoped.goals.map{g in .object(["goal":try .encode(g),"projection":try .encode(FinanceEngine.goalProjection(g,in:scoped))])})
                default:
                    guard grant.accountIDs.isEmpty else{throw VaultError.message("ACCOUNT_RESTRICTED: Full-environment access is required for the audit log.")}
                    result = .array(store.document.history.suffix(min(100,max(1,args["limit"]?.intValue ?? 20))).reversed().map{.object(["id":.string($0.id),"date":.string($0.date),"actor":.string($0.actor),"label":.string($0.label),"undone":.bool($0.undone)])})
                }
            }else if req.tool=="preview_import" {
                try writeScope("imports");let accountID=try text("account_id");try canAccess(accountID)
                guard state.accounts.contains(where:{$0.id==accountID}) else{throw VaultError.message("ACCOUNT_NOT_FOUND")}
                let path=try text("path");guard path.hasPrefix("/")else{throw VaultError.message("FILE_ACCESS_DENIED: An absolute path is required.")};let file=URL(fileURLWithPath:path).resolvingSymlinksInPath().standardizedFileURL
                let allowed=allowedImportDirectories[store.environmentID] ?? []
                guard allowed.contains(where:{let dir=$0.resolvingSymlinksInPath().standardizedFileURL.path;return file.path.hasPrefix(dir+"/")}) else{throw VaultError.message("FILE_ACCESS_DENIED: Approve an import folder in Hearth Settings.")}
                var preview=try ImportEngine.preview(url:file,accountID:accountID,environmentID:store.environmentID)
                preview=ImportEngine.review(preview,in:state)
                previewOrder.removeAll{previews[$0]==nil}
                while previewOrder.count >= 8 { previews.removeValue(forKey:previewOrder.removeFirst()) }
                previews[preview.id]=preview;previewOrder.append(preview.id)
                result = .object(["preview_id":.string(preview.id),"rows":try .encode(Array(preview.rows.prefix(100))),"holding_rows":try .encode(Array(preview.holdingRows.prefix(100))),"activity_rows":try .encode(Array(preview.activityRows.prefix(100))),"row_count":.number(Decimal(preview.selectedRecordCount)),"unresolved":.number(Decimal(preview.unresolvedCount)),"warnings":try .encode(preview.warnings)])
            }else{
                let idempotency=try text("idempotency_key")
                let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys];let canonical=try encoder.encode(JSONValue.object(args));let fingerprint=ImportEngine.fingerprint(Data((req.tool+String(data:canonical,encoding:.utf8)!).utf8))
                let actor="Agent:"+grant.id
                let scopes=["create_transaction":"transactions","update_transaction":"transactions","categorize_transactions":"transactions","update_budget":"budgets","update_goal":"goals","record_valuation":"valuations","commit_import":"imports","create_category":"transactions","update_category":"transactions","create_rule":"transactions","update_rule":"transactions","create_goal":"goals","set_goal_allocation":"goals","record_holding":"valuations","record_investment_activity":"valuations"]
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
                    if ["update_budget","update_goal","create_goal","set_goal_allocation","create_category","update_category","create_rule","update_rule"].contains(req.tool),!grant.accountIDs.isEmpty{throw VaultError.message("ACCOUNT_RESTRICTED: Full-environment access is required for household plans.")}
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
                        if req.tool == "create_rule"{let rule=CategorizationRule(contains:contains,categoryID:categoryID,priority:priority);operation={$0.rules.append(rule)}}
                        else{let id=try text("rule_id");guard state.rules.contains(where:{$0.id==id})else{throw VaultError.message("RECORD_NOT_FOUND")};operation={s in if let i=s.rules.firstIndex(where:{$0.id==id}){s.rules[i].contains=contains;s.rules[i].categoryID=categoryID;s.rules[i].priority=priority}}}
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
                        guard let account=state.accounts.first(where:{$0.id==accountID}),account.kind.isInvestment,account.valuationMode == .holdings else{throw VaultError.message("HOLDINGS_MODE_REQUIRED: Configure this investment account in Hearth first.")}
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
                        try writeScope("budgets");guard grant.accountIDs.isEmpty else{throw VaultError.message("Full-environment access is required for budget editing")};let month=try text("month"),category=try text("category_id"),amount=try decimal("planned")
                        let old=state.budgets.first{$0.month==month && $0.categoryID==category};if let old{try version(old.revision)}
                        operation={s in if let i=s.budgets.firstIndex(where:{$0.month==month && $0.categoryID==category}){s.budgets[i].planned=amount}else{s.budgets.append(BudgetLine(month:month,categoryID:category,planned:amount))}}
                    case "update_goal":
                        try writeScope("goals");let id=try text("goal_id");guard var goal=state.goals.first(where:{$0.id==id})else{throw VaultError.message("RECORD_NOT_FOUND")};try version(goal.revision);for a in goal.allocations{try canAccess(a.accountID)}
                        if let v=args["name"]?.stringValue{goal.name=v};if let v=args["target_date"]?.stringValue{goal.targetDate=v};if args["target_amount"] != nil{goal.targetAmount=try decimal("target_amount")};if args["monthly_contribution"] != nil{goal.monthlyContribution=try decimal("monthly_contribution")}
                        operation={s in if let i=s.goals.firstIndex(where:{$0.id==id}){s.goals[i]=goal}}
                    case "record_valuation":
                        try writeScope("valuations");let id=try text("account_id");try canAccess(id);guard let a=state.accounts.first(where:{$0.id==id})else{throw VaultError.message("RECORD_NOT_FOUND")};try version(a.revision)
                        guard a.valuationMode == .manual else{throw VaultError.message("MANUAL_MODE_REQUIRED: Configure this account for manual valuation in Hearth first.")}
                        let amount=try decimal("value"),day=try text("as_of")
                        guard FinanceDate.date(day) != nil else{throw VaultError.message("INVALID_ARGUMENT: as_of must be a valid date.")}
                        operation={s in
                            guard let i=s.accounts.firstIndex(where:{$0.id==id})else{throw VaultError.message("RECORD_NOT_FOUND")}
                            // Preserve the initial cached value before replacing it with a newer observation.
                            if let previous=a.manualValue,let date=a.valuationDate,!s.valuations.contains(where:{$0.accountID==id && $0.date==date && $0.value==previous}) {
                                s.valuations.append(AccountValuation(accountID:id,date:date,value:previous,source:"Previous manual value"))
                            }
                            s.valuations.append(AccountValuation(accountID:id,date:day,value:amount,source:actor))
                            let latestDate=s.valuations.filter{$0.accountID==id}.map(\.date).max()
                            if latestDate==day {s.accounts[i].manualValue=amount;s.accounts[i].valuationDate=day}
                            // Backdated observations still advance optimistic concurrency for this account.
                            s.accounts[i].revision=a.revision+1
                        }
                    case "commit_import":
                        try writeScope("imports");let id=try text("preview_id");guard let preview=previews[id],preview.environmentID==store.environmentID else{throw VaultError.message("PREVIEW_NOT_FOUND")};try canAccess(preview.accountID);for row in preview.selectedRows{if let destination=row.destinationAccountID{try canAccess(destination)}};guard preview.selectedRecordCount<=grant.maxBatch else{throw VaultError.message("BATCH_LIMIT_EXCEEDED: Review and commit this batch in Hearth.")}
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
                    default:throw VaultError.message("UNKNOWN_TOOL")
                    }
                    if args["dry_run"]?.boolValue==true {var copy=state;try operation(&copy);try FinanceEngine.validate(copy);result = .object(["dry_run":.bool(true),"valid":.bool(true),"tool":.string(req.tool)])}
                    else{result=try .encode(store.mutate(label:req.tool.replacingOccurrences(of:"_",with:" "),actor:actor,idempotencyKey:idempotency,fingerprint:fingerprint,operation))}
                }
            }
            return BrokerResponse(success:true,result:.object(["environment_id":.string(store.environmentID),"environment_name":.string(environmentName),"state_revision":.number(Decimal(store.document.revision)),"data":result]),environmentID:store.environmentID)
        }catch{return BrokerResponse(success:false,error:error.localizedDescription,environmentID:req.environmentID)}
    }
    private static func validateUndo(_ changeID:String,document:VaultDocument)throws {
        _ = try VaultStore.previewUndo(changeID:changeID,document:document)
    }

}
