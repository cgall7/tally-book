import SwiftUI
import FinanceCore

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var renameID = ""
    @State private var rename = ""
    @State private var renaming = false
    @State private var newEnvironment = false
    @State private var categoryName = ""
    @State private var categoryIcon = "tag"
    @State private var ruleMatch = ""
    @State private var ruleCategory = ""
    @State private var recurring = false
    @State private var editingRecurring: RecurringItem?
    @State private var editingCategory: FinanceCore.Category?
    @State private var editingRule: CategorizationRule?
    @State private var ruleHistoryPreview: RuleHistoryPreview?
    @State private var recurringSuggestions = false
    @State private var statementLibrary = false
    @State private var payees = false
    @State private var exchange = false
    @State private var archiveID: String?
    private enum AgentEditorMode: String, Identifiable { case readOnly, editing; var id: String { rawValue } }
    @State private var agentEditor: AgentEditorMode?
    var body: some View {
        ScrollViewReader { scroll in
            settingsContent(scroll)
        }
        .sheet(item: $agentEditor) { mode in AgentConnectionEditor(initiallyReadOnly: mode == .readOnly) }
        .sheet(isPresented: $newEnvironment) { EnvironmentEditor() }
        .sheet(isPresented: $recurring) { RecurringEditor() }
        .sheet(item: $editingRecurring) { RecurringEditor(item: $0) }
        .sheet(item: $editingCategory) { CategoryEditor(original: $0) }
        .sheet(item: $editingRule) { RuleEditor(original: $0) }
        .sheet(item: $ruleHistoryPreview) { RuleHistoryPreviewSheet(preview: $0) }
        .sheet(isPresented: $recurringSuggestions) { RecurringSuggestionsView() }
        .sheet(isPresented: $statementLibrary) { StatementLibrary() }
        .sheet(isPresented: $payees) { PayeeLibrary() }
        .sheet(isPresented: $exchange) { ExchangeRateEditor() }
        .sheet(isPresented: $renaming) { EditorFrame(title: "Rename environment", subtitle: "Data, permissions, and agent connections stay bound to this environment.", saveTitle: "Rename", canSave: !rename.trimmingCharacters(in: .whitespaces).isEmpty, cancel: { renaming=false }, save: { model.renameEnvironment(id: renameID, name: rename); renaming=false }) { Field(title: "Environment name") { TextField("Name", text: $rename) } } }
        .confirmationDialog("Archive this environment?", isPresented: Binding(get: { archiveID != nil }, set: { if !$0 { archiveID=nil } })) { Button("Archive environment") { if let id=archiveID { model.archiveEnvironment(id: id) }; archiveID=nil }; Button("Cancel", role: .cancel) { archiveID=nil } } message: { Text("The local vault is retained. Agent access to the archived environment is blocked.") }
    }
    private func settingsContent(_ scroll: ScrollViewProxy) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                HStack {
                    PageHeading(title: "Settings", subtitle: "Manage this Mac and your financial environments.")
                    Spacer()
                    Menu("Go to section") {
                        ForEach(["About Tally Book", "Appearance", "Environments", "Private AI", "Backup & export"], id: \.self) { name in
                            Button(name) { scroll.scrollTo(name, anchor: .top) }
                        }
                        if model.state != nil {
                            ForEach(["Statements", "Bank connection", "Request history", "Agent access", "Categorization rules", "Payees", "Recurring items", "Currency & valuation", "Change history"], id: \.self) { name in
                                Button(name) { scroll.scrollTo(name, anchor: .top) }
                            }
                        }
                    }.fixedSize()
                }
                AppUpdateSettings().id("About Tally Book")
                AppearanceSettings().id("Appearance")
                TallyBookCard {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack { SectionHeading(title: "Environments", subtitle: "Each has its own encrypted vault"); Spacer(); Button { newEnvironment = true } label: { Label("New", systemImage: "plus") }.buttonStyle(TallyBookButtonStyle()) }
                        ForEach(model.environments.filter { !$0.archived }) { environment in
                            HStack(spacing: 12) {
                                Text(String(environment.name.prefix(1))).font(.system(size: 14, weight: .semibold)).frame(width: 38, height: 38).background(TallyBookTheme.mint, in: RoundedRectangle(cornerRadius: 11))
                                VStack(alignment: .leading, spacing: 4) { Text(environment.name).font(.system(size: 13, weight: .medium)); Text(environment.isDemo ? "Fictional demo data" : "Private local environment").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary) }
                                Spacer()
                                if environment.id == model.activeEnvironment?.id { Pill(text: "Current") } else { Button("Switch") { model.selectEnvironment(id: environment.id) }.buttonStyle(TallyBookButtonStyle()) }
                                Button("Rename") { renameID=environment.id; rename=environment.name; renaming=true }.font(.system(size: 11)).buttonStyle(.plain)
                                Button { archiveID=environment.id } label: { Image(systemName: "archivebox") }.buttonStyle(.plain).foregroundStyle(TallyBookTheme.secondary).help("Archive environment")
                            }
                        }
                        if !model.archivedEnvironments.isEmpty {
                            DisclosureGroup("Archived environments") {
                                ForEach(model.archivedEnvironments) { environment in
                                    HStack { Text(environment.name).font(.system(size: 12)); Spacer(); Button("Restore") { model.unarchiveEnvironment(id: environment.id) }.buttonStyle(TallyBookButtonStyle()) }.padding(.vertical, 5)
                                }
                            }.font(.system(size: 12))
                        }
                        Divider()
                        Toggle("Keep the previous environment unlocked for agent work", isOn: $model.keepUnlocked).font(.system(size: 12))
                        Text("Off by default. Existing agent profiles always remain bound to their original environment.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
                    }
                }.id("Environments")
                if model.state != nil {
                TallyBookCard {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack { SectionHeading(title: "Statement inbox", subtitle: "Imports statements from a folder you choose"); Spacer(); if model.inboxPath != nil { Button("Check now") { model.checkInbox() }.buttonStyle(TallyBookButtonStyle(prominent: true)) } }
                        if let path = model.inboxPath {
                            HStack(spacing: 10) {
                                Image(systemName: "folder").foregroundStyle(TallyBookTheme.secondary)
                                Text(path).font(.system(size: 10, design: .monospaced)).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                                Spacer()
                                Button("Change…") { model.chooseInboxFolder() }.buttonStyle(.plain).font(.system(size: 11, weight: .medium))
                                Button("Remove") { model.forgetInboxFolder() }.buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(TallyBookTheme.coral)
                            }
                        } else {
                            Button("Choose a folder…") { model.chooseInboxFolder() }.buttonStyle(TallyBookButtonStyle()).disabled(model.state == nil)
                        }
                        if let summary = model.inboxSummary { Text(summary).font(.system(size: 11, weight: .medium)) }
                        Text("Tally Book imports a file only when it recognizes the layout and every row is already classified. Anything uncertain stays in the folder for the import review.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                    }
                }.id("Statements")
                StatementsCard()
                BankBridgeCard().id("Bank connection")
                EgressLedgerCard().id("Request history")
                TallyBookCard {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack { SectionHeading(title: "Agent access", subtitle: "Connections belong only to \(model.activeEnvironment?.name ?? "this environment")."); Spacer(); Pill(text: model.agentEnabled ? "Access enabled" : "Access disabled", color: model.agentEnabled ? TallyBookTheme.forest : TallyBookTheme.secondary, icon: "link") }
                        Text("Tally Book keeps financial data on your Mac. An external AI host receives the information you allow the agent to read. Access never permits moving real money or placing trades.").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(4)
                        HStack(spacing: 12) { Button("Create read-only connection") { agentEditor = .readOnly }.buttonStyle(TallyBookButtonStyle()); Button("Create editing connection") { agentEditor = .editing }.buttonStyle(TallyBookButtonStyle(prominent: true)); Spacer() }.disabled(model.state == nil)
                        HStack { Button("Allow an import folder…") { model.grantImportFolder() }.disabled(model.state == nil); Spacer(); Button("Revoke all connections") { model.revokeAgentAccess() }.foregroundStyle(TallyBookTheme.coral).disabled(!model.agentEnabled) }.buttonStyle(.plain).font(.system(size: 11, weight: .medium))
                        Text("The app must be running and this environment unlocked. Connection configurations use a protected local credential file.").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                        ForEach(model.agentGrants) { grant in
                            Divider()
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: grant.isRevoked ? "link.badge.plus" : "person.crop.circle.badge.checkmark").font(.system(size: 17)).foregroundStyle(TallyBookTheme.secondary)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(grant.name).font(.system(size: 12, weight: .medium))
                                    Text(grant.isRevoked ? "Access revoked" : (grant.readOnly ? "Read-only" : "Edits: " + grant.scopes.joined(separator: ", "))).font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                                    if !grant.isRevoked { Text((grant.accountIDs.isEmpty ? "All accounts" : "\(grant.accountIDs.count) selected accounts") + " · Bulk limit \(grant.maxBatch)").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary) }
                                }
                                Spacer()
                                if !grant.isRevoked {
                                    Button("Copy configuration") { model.copyAgentConfiguration(id: grant.id) }.buttonStyle(.plain).font(.system(size: 10, weight: .medium))
                                    Button("Revoke") { model.revokeAgent(id: grant.id) }.buttonStyle(.plain).font(.system(size: 10, weight: .medium)).foregroundStyle(TallyBookTheme.coral)
                                }
                            }
                        }

                    }
                }.id("Agent access")
                } else if let env = model.activeEnvironment {
                    Button("Unlock to manage statements, connections and rules") { model.unlockEnvironment(id: env.id) }.buttonStyle(TallyBookButtonStyle())
                }
                PrivateAICard(ask: model.ask).id("Private AI")
                TallyBookCard {
                    VStack(alignment: .leading, spacing: 20) {
                        SectionHeading(title: "Backup & export", subtitle: "Encrypted local backups, plaintext exports")
                        if model.currentStore != nil { BackupStatusView(showCurrentStatus: true) }
                        HStack(spacing: 12) {
                            Button("Verify a backup…") { model.verifyBackup() }.buttonStyle(TallyBookButtonStyle())
                            Button("Restore a backup…") { model.restore() }.buttonStyle(TallyBookButtonStyle())
                        }
                        HStack { Button("Export transactions · CSV") { model.exportCSV() }.disabled(model.state == nil); Button("Export environment · JSON") { model.exportJSON() }.disabled(model.state == nil); Spacer(); Button("Lock all environments") { model.lockAll() } }.buttonStyle(.plain).font(.system(size: 11, weight: .medium))
                        Button("Retained statements…") { statementLibrary=true }.buttonStyle(.plain).font(.system(size:11,weight:.medium)).disabled(model.state == nil)
                        Text("CSV and JSON exports are plaintext and should be stored carefully. Restoring a backup creates a separate environment and does not restore agent access.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                        Field(title: "Local storage") { Text(model.storagePath).font(.system(size: 10, design: .monospaced)).textSelection(.enabled).foregroundStyle(TallyBookTheme.secondary) }
                    }
                }.id("Backup & export")
                if let state = model.state {
                    TallyBookCard {
                        VStack(alignment: .leading, spacing: 17) {
                            SectionHeading(title: "Categorization rules", subtitle: "A rule matches description text and applies to new imports. Apply it to history when you want.")
                            HStack { TextField("New category name", text: $categoryName).textFieldStyle(.roundedBorder); Picker("Icon", selection: $categoryIcon) { ForEach(["tag", "bag", "cart", "house", "car", "heart", "fork.knife", "airplane", "graduationcap", "gift"], id: \.self) { Label($0, systemImage: $0).tag($0) } }.labelsHidden().frame(width: 110); Button("Add category") { addCategory() }.buttonStyle(TallyBookButtonStyle()).disabled(categoryName.trimmingCharacters(in: .whitespaces).isEmpty) }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], alignment: .leading, spacing: 10) { ForEach(state.categories) { c in Button { editingCategory=c } label: { HStack(spacing: 6) { Image(systemName: c.icon); Text(c.name).lineLimit(1); Spacer(); Image(systemName:"pencil").font(.system(size:8)) }.font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary).padding(8).frame(maxWidth: .infinity, alignment: .leading).background(TallyBookTheme.raised, in: RoundedRectangle(cornerRadius: 7)) }.buttonStyle(.plain).help("Edit " + c.name) } }
                            Divider()
                            HStack { TextField("Merchant contains…", text: $ruleMatch).textFieldStyle(.roundedBorder); Picker("Category", selection: $ruleCategory) { Text("Choose category").tag(""); ForEach(state.categories) { Text($0.name).tag($0.id) } }.labelsHidden().frame(width: 170); Button("Save rule") { addRule() }.buttonStyle(TallyBookButtonStyle()).disabled(ruleMatch.isEmpty || ruleCategory.isEmpty) }
                            ForEach(state.rules.sorted{$0.priority > $1.priority}) { rule in
                                HStack {
                                    Image(systemName: "arrow.turn.down.right")
                                    Text("\(rule.contains) → \(FinanceEngine.categoryName(rule.categoryID, in: state))")
                                    Spacer()
                                    if let environmentID = model.activeEnvironment?.id,
                                       let preview = RuleHistoryPreview(environmentID: environmentID, phrase: rule.contains,
                                           categoryID: rule.categoryID, rule: rule, state: state) {
                                        Button("Review \(preview.transactions.count) changes") { ruleHistoryPreview = preview }
                                            .buttonStyle(.plain)
                                    }
                                    Button("Edit") { editingRule = rule }.buttonStyle(.plain)
                                    Button {
                                        model.mutate(label: "Removed categorization rule") { $0.rules.removeAll { $0.id == rule.id } }
                                    } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                                }.font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
                            }
                        }
                    }.id("Categorization rules")
                    TallyBookCard {
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 5) {
                                SectionHeading(title: "Payees", subtitle: "Counterparties Tally Book recognizes on import")
                                Text(state.payees.isEmpty ? "None remembered yet. Edit a transaction's category or kind and Tally Book learns it." : "\(state.payees.count) remembered · \(state.payees.filter(\.autoApply).count) applied on import")
                                    .font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
                            }
                            Spacer()
                            Button("Review payees") { payees = true }.buttonStyle(TallyBookButtonStyle())
                        }
                    }.id("Payees")
                    TallyBookCard {
                        VStack(alignment: .leading, spacing: 17) {
                            HStack { SectionHeading(title: "Recurring items", subtitle: "Confirmed items feed the cash forecast."); Spacer(); Button("Find patterns") { recurringSuggestions=true }.buttonStyle(TallyBookButtonStyle()); Button("Add") { recurring=true }.buttonStyle(TallyBookButtonStyle()) }
                            ForEach(state.recurring) { item in HStack { Image(systemName: item.kind == .income ? "arrow.down.left" : "arrow.up.right").frame(width: 25); VStack(alignment: .leading, spacing: 4) { Text(item.name).font(.system(size: 12)); Text("Day \(item.dayOfMonth) each month · \(item.isConfirmed ? "Confirmed" : "Suggested")").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary) }; Spacer(); Text(tallyMoney(item.amount,currency:state.accounts.first{$0.id==item.accountID}?.currency ?? state.currency,decimals:2)).font(.system(size:13,weight:.medium)).monospacedDigit(); Button(item.isConfirmed ? "Edit" : "Review") { editingRecurring=item }.buttonStyle(.plain).font(.system(size:11)); Button { model.mutate(label: "Removed recurring item") { $0.recurring.removeAll { $0.id == item.id } } } label: { Image(systemName: "xmark").font(.system(size: 10)) }.buttonStyle(.plain).foregroundStyle(TallyBookTheme.secondary) } }
                            if state.recurring.isEmpty { Text("Add expected income and bills to see what is coming.").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary) }
                        }
                    }.id("Recurring items")
                    TallyBookCard {
                        HStack { SectionHeading(title: "Currency & valuation", subtitle: "Reporting currency: \(state.currency). Foreign accounts need a dated rate."); Spacer(); Button("Record exchange rate") { exchange=true }.buttonStyle(TallyBookButtonStyle()) }
                    }.id("Currency & valuation")
                TallyBookCard {
                    VStack(alignment: .leading, spacing: 17) {
                        HStack { SectionHeading(title: "Change history", subtitle: "Edits from you and your agents"); Spacer(); Button("Undo last eligible change") { model.undoLastChange() }.buttonStyle(TallyBookButtonStyle()).disabled(model.recentChanges.isEmpty) }
                        ForEach(Array(model.recentChanges.prefix(12))) { entry in HStack(alignment: .top, spacing: 12) { Image(systemName: entry.undone ? "arrow.uturn.backward.circle" : "checkmark.circle").foregroundStyle(TallyBookTheme.forest); VStack(alignment: .leading, spacing: 4) { Text(entry.label).font(.system(size: 12)); Text("\(entry.actor) · \(entry.date)").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary) }; Spacer(); if entry.undone { Pill(text: "Undone") } } }
                        if model.recentChanges.isEmpty { Text("No changes yet.").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary) }
                    }
                }.id("Change history")
                }
            }.padding(32)
        }
    }
    private func addCategory() { let name=categoryName.trimmingCharacters(in: .whitespacesAndNewlines); guard !name.isEmpty else{return}; model.mutate(label: "Added category \(name)") { state in guard !state.categories.contains(where:{$0.name.caseInsensitiveCompare(name) == .orderedSame}) else{throw FinanceError.invalid("A category with that name already exists.")}; state.categories.append(Category(name: name, icon: categoryIcon)) }; if model.error == nil { categoryName="" } }
    private func addRule() { let match=ruleMatch.trimmingCharacters(in:.whitespacesAndNewlines);guard !match.isEmpty else{return}; model.mutate(label: "Created categorization rule") { $0.rules.append(CategorizationRule(contains: match, categoryID: ruleCategory)) }; if model.error == nil { ruleMatch="" } }
}

struct RecurringEditor: View {
    var item: RecurringItem? = nil
    var persisted = true
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var name=""
    @State private var amount=""
    @State private var accountID=""
    @State private var categoryID=""
    @State private var kind=TransactionKind.expense
    @State private var day=1
    @State private var confirmed=true
    @State private var environmentID=""
    var body: some View {
        EditorFrame(title: item == nil ? "Add recurring item" : "Edit recurring item", subtitle: "Recurring items forecast cash flow; they don't create completed transactions.", saveTitle: item != nil && persisted ? "Save recurring item" : "Add recurring item", canSave: !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && (tallyDecimal(amount) ?? -1) >= 0 && !accountID.isEmpty, cancel: { dismiss() }, save: save) {
            VStack(alignment: .leading, spacing: 20) {
                Field(title: "Name to match against actual transactions") { TextField("Monthly rent", text:$name) }
                Picker("Type",selection:$kind) { Text("Expense").tag(TransactionKind.expense);Text("Income").tag(TransactionKind.income) }.pickerStyle(.segmented)
                HStack(spacing:15) { Field(title:"Amount") { TextField("0.00",text:$amount) }; Field(title:"Day of month") { Stepper("\(day)",value:$day,in:1...31) } }
                Field(title:"Account") { Picker("Account",selection:$accountID) { ForEach(model.state?.accounts.filter{!$0.isArchived || $0.id==item?.accountID} ?? []) { Text($0.name).tag($0.id) } }.labelsHidden() }
                Field(title:"Category") { Picker("Category",selection:$categoryID) { Text("Uncategorized").tag("");ForEach(model.state?.categories ?? []) { Text($0.name).tag($0.id) } }.labelsHidden() }
                Toggle("Confirmed · include in the cash forecast",isOn:$confirmed).font(.system(size:12))
                Text("Unconfirmed items remain a draft. Matching posted transactions are used to avoid forecasting a payment that has already happened.").font(.system(size:11)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
            }
        }.onAppear {
            environmentID=model.activeEnvironment?.id ?? ""; accountID=model.state?.accounts.first{!$0.isArchived}?.id ?? ""
            if let item{name=item.name;amount=Money.exactString(item.amount);accountID=item.accountID;categoryID=item.categoryID ?? "";kind=item.kind;day=item.dayOfMonth;confirmed=persisted ? item.isConfirmed:true}
        }
    }
    private func save(){
        guard environmentID == model.activeEnvironment?.id else { model.error="Reopen this recurring item in its original environment."; return }
        guard let value=tallyDecimal(amount) else{return}
        model.mutate(label:item != nil && persisted ? "Edited recurring item":"Added recurring item") { state in
            let updated=RecurringItem(id:item != nil && persisted ? item!.id:UUID().uuidString,name:name.trimmingCharacters(in:.whitespacesAndNewlines),accountID:accountID,amount:value,kind:kind,categoryID:categoryID.isEmpty ? nil:categoryID,dayOfMonth:day,isConfirmed:confirmed)
            if let item,persisted{
                guard let index=state.recurring.firstIndex(where:{$0.id==item.id}),state.recurring[index]==item else{throw FinanceError.invalid("This recurring item changed while you were editing. Reopen it to see the current version.")}
                state.recurring[index]=updated
            }else{
                guard !state.recurring.contains(where:{$0.accountID==accountID && $0.kind==kind && $0.name.caseInsensitiveCompare(updated.name) == .orderedSame}) else{throw FinanceError.invalid("A recurring plan for this account and merchant already exists.")}
                state.recurring.append(updated)
            }
        }
        if model.error == nil { dismiss() }
    }
}

struct ExchangeRateEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var currency=""
    @State private var rate=""
    @State private var date=Date()
    @State private var environmentID=""
    var body: some View {
        EditorFrame(title:"Record exchange rate",subtitle:"Keep original account amounts; convert totals using an explicit rate.",saveTitle:"Save rate",canSave:currency.count==3 && (tallyDecimal(rate) ?? 0)>0,cancel:{dismiss()},save:{
            guard environmentID == model.activeEnvironment?.id else { model.error="Reopen this rate in its original environment."; return }
            guard let value=tallyDecimal(rate) else{return}
            model.mutate(label:"Recorded exchange rate") { $0.exchangeRates.append(ExchangeRate(currency:currency.uppercased(),rateToBase:value,date:tallyISODate(date))) }
            if model.error==nil{dismiss()}
        }) {
            VStack(alignment:.leading,spacing:20){
                Field(title:"Foreign currency code"){TextField("EUR",text:$currency)}
                Field(title:"1 foreign unit equals this many \(model.state?.currency ?? "USD")"){TextField("1.00",text:$rate)}
                Field(title:"Rate date"){DatePicker("",selection:$date,displayedComponents:.date).labelsHidden()}
            }
        }.onAppear { environmentID=model.activeEnvironment?.id ?? "" }
    }
}
