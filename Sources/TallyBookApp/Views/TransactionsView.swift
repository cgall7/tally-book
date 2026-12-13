import SwiftUI
import FinanceCore

struct TransactionsView: View {
    @EnvironmentObject var model: AppModel
    @State private var search = ""
    @State private var compactTable = false
    @State private var account = ""
    @State private var category = ""
    @State private var reviewOnly = false
    @State private var selection = Set<String>()
    @State private var editing: Transaction?
    @State private var add = false
    @State private var kindFilter = ""
    @State private var statusFilter = ""
    @State private var startDate = ""
    @State private var endDate = ""
    @State private var ownerFilter = ""
    @State private var minimumAmount = ""
    @State private var maximumAmount = ""
    @State private var tagFilter = ""
    @State private var previousFilter = SavedTransactionFilter(name: "")
    @State private var previousReview = false
    @State private var moreFilters = false
    @State private var savingFilter = false
    @State private var filterName = ""
    @State private var sortOrder = [KeyPathComparator(\Transaction.date, order: .reverse)]
    @FocusState private var searchFocused: Bool
    var body: some View {
        if let state = model.state {
            let rows = filtered(state)
            VStack(alignment: .leading, spacing: 23) {
                HStack {
                    PageHeading(title: "Transactions", subtitle: "\(rows.count) transactions")
                    Spacer()
                    Button { model.undoLastChange() } label: { Label("Undo last change", systemImage: "arrow.uturn.backward") }.buttonStyle(TallyBookButtonStyle())
                }
                HStack(spacing: 8) {
                    Picker("Transaction view", selection: $reviewOnly) {
                        Text("All transactions").tag(false)
                        Text("Needs a category · \(state.transactions.filter { $0.categoryID == nil && $0.kind == .expense && $0.splits.isEmpty }.count)").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Menu("Saved views") {
                        ForEach(model.savedFilters) { saved in Button(saved.name) { loadFilter(saved) } }
                        if !model.savedFilters.isEmpty { Menu("Remove saved view") {ForEach(model.savedFilters) {saved in Button(saved.name){model.removeTransactionFilter(id:saved.id)}}} }
                        if !model.savedFilters.isEmpty { Divider() }
                        Button("Save current view…") { savingFilter=true }
                        Button("Reset filters") { loadFilter(SavedTransactionFilter(name:""));reviewOnly=false }
                    }.font(.system(size:11)).frame(width:110)
                    Spacer()
                    if !selection.isEmpty {
                        Text("\(selection.count) selected").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
                        Menu("Categorize") {
                            ForEach(state.categories.filter { !$0.isIncome }) { c in Button(c.name) { categorize(c.id) } }
                        }.font(.system(size: 11)).frame(width: 110)
                        if selection.count == 1 { Button("Edit") { editing = rows.first { selection.contains($0.id) } }.buttonStyle(TallyBookButtonStyle()) }
                    }
                }
                HStack(spacing: 12) {
                    HStack { Image(systemName: "magnifyingglass").foregroundStyle(TallyBookTheme.secondary); TextField("Search merchants, notes, amounts…", text: $search).textFieldStyle(.plain).focused($searchFocused) }.font(.system(size: 12)).padding(11).background(TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).stroke(TallyBookTheme.line, lineWidth: 1))
                    Picker("Account", selection: $account) { Text("All accounts").tag(""); ForEach(state.accounts) { Text($0.name).tag($0.id) } }.labelsHidden().frame(width: 165)
                    Picker("Category", selection: $category) { Text("All categories").tag(""); ForEach(state.categories) { Text($0.name).tag($0.id) } }.labelsHidden().frame(width: 155)
                    Button { previousFilter=currentFilter(name:""); previousReview=reviewOnly; moreFilters=true } label: { Image(systemName:"line.3.horizontal.decrease").font(.system(size:13)) }.buttonStyle(TallyBookButtonStyle()).accessibilityLabel("More filters").help("Date, type, status, owner, amount, and tag filters")
                    Button { searchFocused = true } label: { EmptyView() }.keyboardShortcut("f", modifiers: .command).frame(width: 0).hidden()
                }
                if rows.isEmpty {
                    EmptyState(icon: "tray", title: hasActiveFilters ? "No matching transactions" : "No transactions yet", detail: hasActiveFilters ? "Clear your search and filters to see all transactions." : "Import a statement or add your first transaction.", action: hasActiveFilters ? "Clear filters" : "Add a transaction", perform: {
                        if hasActiveFilters { loadFilter(SavedTransactionFilter(name: "")); reviewOnly = false; selection.removeAll() }
                        else { add = true }
                    })
                } else {
                    Table(rows, selection: $selection, sortOrder: $sortOrder) {
                        TableColumn("Date", value: \.date) { t in Text(tallyShortDate(t.date)).font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary) }.width(min: 60, ideal: compactTable ? 65 : 75, max: 90)
                        TableColumn("Merchant", value: \.merchant) { t in
                            HStack(spacing: 9) {
                                Image(systemName: state.categories.first { $0.id == t.categoryID }?.icon ?? "arrow.left.arrow.right").font(.system(size: 12)).foregroundStyle(TallyBookTheme.forest).frame(width: 29, height: 29).background(TallyBookTheme.raised, in: RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 3) { Text(t.merchant).font(.system(size: 12, weight: .medium)).lineLimit(1); if t.status == .pending { Text("Pending").font(.system(size: 9)).foregroundStyle(TallyBookTheme.ochre) } }
                            }.padding(.vertical, 5)
                        }.width(min: 130, ideal: compactTable ? 170 : 230, max: compactTable ? 230 : 450)
                        TableColumn("Category") { t in Text(t.kind == .transfer ? "Transfer" : !t.splits.isEmpty ? "Split" : FinanceEngine.categoryName(t.categoryID, in: state)).font(.system(size: 10)).foregroundStyle(t.categoryID == nil && t.kind == .expense && t.splits.isEmpty ? TallyBookTheme.coral : TallyBookTheme.secondary).padding(.horizontal, 8).padding(.vertical, 4).background(TallyBookTheme.raised.opacity(0.7), in: Capsule()) }.width(min: 90, ideal: compactTable ? 100 : 135, max: compactTable ? 120 : 170)
                        TableColumn("Account") { t in Text(state.accounts.first { $0.id == t.accountID }?.name ?? "Unknown").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).lineLimit(1) }.width(min: 85, ideal: compactTable ? 100 : 135, max: compactTable ? 120 : 170)
                        TableColumn("Amount", value: \.signedAmount) { t in Text(tallyMoney(t.signedAmount, currency: state.accounts.first { $0.id == t.accountID }?.currency ?? state.currency, decimals: 2)).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(t.kind == .income ? TallyBookTheme.forest : TallyBookTheme.ink).frame(maxWidth: .infinity, alignment: .trailing) }.width(min: 100, ideal: 110, max: 130)
                    }.id(compactTable).tableStyle(.inset(alternatesRowBackgrounds: false)).scrollContentBackground(.hidden)
                    .background(TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                    .contextMenu(forSelectionType: String.self) { ids in
                        if ids.count == 1 { Button("Edit transaction") { editing = rows.first { ids.contains($0.id) } } }
                        Menu("Categorize") { ForEach(state.categories) { c in Button(c.name) { selection = ids; categorize(c.id) } } }
                    } primaryAction: { ids in editing = rows.first { ids.contains($0.id) } }
                }
                HStack { Text("\(rows.count) transactions"); Spacer(); Label("Changes saved locally", systemImage: "checkmark.circle") }.font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
            }.padding(32)
            .onChange(of: model.transactionFilter, initial: true) { _, filter in
                if let filter { loadFilter(filter); reviewOnly = false; model.transactionFilter = nil }
            }
            .onChange(of: rows.map(\.id)) { _, ids in selection.formIntersection(ids) }
            .onGeometryChange(for: Bool.self) { $0.size.width < 1000 } action: { compactTable=$0 }
            .sheet(item: $editing) { TransactionEditor(transaction: $0) }
            .sheet(isPresented: $add) { TransactionEditor(transaction: nil) }
            .sheet(isPresented: $moreFilters) { filterEditor(state) }
            .sheet(isPresented: $savingFilter) {
                EditorFrame(title:"Save filter view",subtitle:"Saved only in this environment.",saveTitle:"Save view",canSave:!filterName.trimmingCharacters(in:.whitespaces).isEmpty,cancel:{savingFilter=false},save:{model.saveTransactionFilter(currentFilter(name:filterName));savingFilter=false;filterName=""}) {
                    Field(title:"View name") {TextField("For example, family spending",text:$filterName)}
                }
            }
        }
    }
    private var hasActiveFilters: Bool {
        reviewOnly || [search, account, category, kindFilter, statusFilter, startDate, endDate, ownerFilter, minimumAmount, maximumAmount, tagFilter].contains { !$0.isEmpty }
    }
    private func filtered(_ state: FinanceState) -> [Transaction] {
        let owners=Dictionary(uniqueKeysWithValues:state.accounts.map{($0.id,$0.owner)})
        let minimum=tallyDecimal(minimumAmount),maximum=tallyDecimal(maximumAmount)
        return state.transactions.filter { t in
            let magnitude=t.amount<0 ? -t.amount:t.amount
            return (account.isEmpty || t.accountID == account || t.destinationAccountID == account) &&
            (category.isEmpty || t.categoryID == category || t.splits.contains{$0.categoryID==category}) &&
            (!reviewOnly || (t.kind == .expense && t.categoryID == nil && t.splits.isEmpty)) &&
            (search.isEmpty || t.merchant.localizedCaseInsensitiveContains(search) || t.notes.localizedCaseInsensitiveContains(search) || Money.exactString(t.amount).contains(search) || t.tags.contains{$0.localizedCaseInsensitiveContains(search)}) &&
            (kindFilter.isEmpty || t.kind.rawValue==kindFilter) && (statusFilter.isEmpty || t.status.rawValue==statusFilter) &&
            (startDate.isEmpty || t.date>=startDate) && (endDate.isEmpty || t.date<=endDate) &&
            (ownerFilter.isEmpty || owners[t.accountID]==ownerFilter) &&
            (minimum.map{magnitude >= $0} ?? true) && (maximum.map{magnitude <= $0} ?? true) &&
            (tagFilter.isEmpty || t.tags.contains{$0.localizedCaseInsensitiveContains(tagFilter)})
        }.sorted(using:sortOrder)
    }
    private func currentFilter(name:String)->SavedTransactionFilter{SavedTransactionFilter(name:name,query:search,accountID:account,categoryID:category,kind:kindFilter,status:statusFilter,startDate:startDate,endDate:endDate,owner:ownerFilter,minimumAmount:minimumAmount,maximumAmount:maximumAmount,tag:tagFilter)}
    private func loadFilter(_ f:SavedTransactionFilter){search=f.query;account=f.accountID;category=f.categoryID;kindFilter=f.kind;statusFilter=f.status;startDate=f.startDate;endDate=f.endDate;ownerFilter=f.owner;minimumAmount=f.minimumAmount;maximumAmount=f.maximumAmount;tagFilter=f.tag;selection=[]}
    private func filterEditor(_ state:FinanceState)->some View{
        EditorFrame(title:"Filters",subtitle:"Combine filters to focus your transaction history.",saveTitle:"Apply filters",canSave:(startDate.isEmpty || ImportEngine.isISODate(startDate)) && (endDate.isEmpty || ImportEngine.isISODate(endDate)) && (minimumAmount.isEmpty || tallyDecimal(minimumAmount) != nil) && (maximumAmount.isEmpty || tallyDecimal(maximumAmount) != nil),cancel:{loadFilter(previousFilter);reviewOnly=previousReview;moreFilters=false},save:{moreFilters=false}){
            VStack(alignment:.leading,spacing:18){
                HStack{Field(title:"From · YYYY-MM-DD"){TextField("Any date",text:$startDate)};Field(title:"Through · YYYY-MM-DD"){TextField("Any date",text:$endDate)}}
                HStack{Field(title:"Type"){Picker("Type",selection:$kindFilter){Text("All types").tag("");ForEach(TransactionKind.allCases,id:\.self){Text($0.rawValue.capitalized).tag($0.rawValue)}}.labelsHidden()};Field(title:"Status"){Picker("Status",selection:$statusFilter){Text("All statuses").tag("");Text("Posted").tag("posted");Text("Pending").tag("pending")}.labelsHidden()}}
                HStack{Field(title:"Minimum amount"){TextField("No minimum",text:$minimumAmount)};Field(title:"Maximum amount"){TextField("No maximum",text:$maximumAmount)}}
                Field(title:"Account owner"){Picker("Owner",selection:$ownerFilter){Text("All owners").tag("");ForEach(Array(Set(state.accounts.map(\.owner))).sorted(),id:\.self){Text($0).tag($0)}}.labelsHidden()}
                Field(title:"Tag contains"){TextField("For example, family",text:$tagFilter)}
                Button("Clear all filters"){loadFilter(SavedTransactionFilter(name:""));reviewOnly=false}.buttonStyle(.plain).foregroundStyle(TallyBookTheme.forest)
                Text("Amount filters compare magnitude. Table headings sort by date, merchant, and signed amount.").font(.system(size:11)).foregroundStyle(TallyBookTheme.secondary)
            }
        }
    }
    private func categorize(_ categoryID: String) {
        let ids=selection
        let revisions=Dictionary(uniqueKeysWithValues:(model.state?.transactions.filter{ids.contains($0.id)} ?? []).map{($0.id,$0.revision)})
        model.mutate(label: "Categorized \(ids.count) transactions") { state in
            for index in state.transactions.indices where ids.contains(state.transactions[index].id) {
                guard state.transactions[index].splits.isEmpty else{throw FinanceError.invalid("Edit split categories within the transaction; bulk categorization would hide its allocation.")}
                guard revisions[state.transactions[index].id]==state.transactions[index].revision else{throw FinanceError.invalid("A selected transaction changed. Review the selection and try again.")}
                state.transactions[index].categoryID=categoryID
            }
        }
    }
}

struct TransactionEditor: View {
    let transaction: Transaction?
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var merchant = ""
    @State private var amount = ""
    @State private var accountID = ""
    @State private var destination = ""
    @State private var categoryID = ""
    @State private var date = Date()
    @State private var kind = TransactionKind.expense
    @State private var status = TransactionStatus.posted
    @State private var notes = ""
    @State private var tags = ""
    @State private var environmentID = ""
    @State private var splitDrafts: [SplitDraft] = []
    @State private var showNotes = false
    @FocusState private var amountFocused: Bool
    private var currency: String {
        model.state?.accounts.first { $0.id == accountID }?.currency ?? model.state?.currency ?? "USD"
    }
    private var usesSplits: Bool { kind == .expense || kind == .income }
    private var guidance: String? {
        if accountID.isEmpty && model.state?.accounts.contains(where: { !$0.isArchived }) != true {
            return "Add an account in Accounts before recording a transaction."
        }
        guard let value = tallyDecimal(amount) else {
            return amount.isEmpty ? "Enter an amount to get started." : "Use a number like 1,234.56."
        }
        if merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Add a merchant or description." }
        if accountID.isEmpty { return "Choose an account." }
        if kind == .transfer {
            if value < 0 { return "Enter the transfer as a positive amount." }
            if destination.isEmpty || destination == accountID { return "Choose a different destination account." }
            if model.state?.accounts.first(where: { $0.id == destination })?.currency != currency {
                return "Choose a destination in \(currency)."
            }
        }
        if usesSplits && !splitDrafts.isEmpty {
            let amounts = splitDrafts.compactMap { tallyDecimal($0.amount) }
            if amounts.count != splitDrafts.count || splitDrafts.contains(where: { $0.category.isEmpty }) {
                return "Choose a category and amount for each split."
            }
            let allocated = amounts.reduce(Decimal.zero, +)
            if allocated != value {
                return "Splits total \(Money.exactString(allocated)) of \(Money.exactString(value)) \(currency)."
            }
        }
        return nil
    }
    private struct SplitDraft: Identifiable { let id = UUID().uuidString; var category = ""; var amount = "" }
    var body: some View {
        EditorFrame(title: transaction == nil ? "New transaction" : "Edit transaction", subtitle: model.activeEnvironment?.name ?? "", saveTitle: transaction == nil ? "Add transaction" : "Save changes", canSave: guidance == nil, guidance: guidance, cancel: { dismiss() }, save: save) {
            VStack(alignment: .leading, spacing: 20) {
                Picker("Transaction type", selection: $kind) {
                    Text("Spending").tag(TransactionKind.expense)
                    Text("Income").tag(TransactionKind.income)
                    Text("Transfer").tag(TransactionKind.transfer)
                    Text("Adjustment").tag(TransactionKind.adjustment)
                }.pickerStyle(.segmented).labelsHidden()

                HStack(alignment: .center, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Amount · \(currency)").font(.subheadline.weight(.semibold))
                        TextField("0.00", text: $amount)
                            .accessibilityLabel("Amount in \(currency)")
                            .textFieldStyle(.plain).font(.system(size: 32, weight: .medium))
                            .monospacedDigit().focused($amountFocused)
                        Rectangle().fill(amountFocused ? TallyBookTheme.forest : TallyBookTheme.line)
                            .frame(height: amountFocused ? 2 : 1).accessibilityHidden(true)
                        if kind == .expense {
                            Text("Use a minus sign for a refund.").font(.caption).foregroundStyle(TallyBookTheme.secondary)
                        }
                    }
                    Field(title: "Date") { DatePicker("Transaction date", selection: $date, displayedComponents: .date).labelsHidden() }
                }
                .padding(16).background(TallyBookTheme.mint.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))

                Field(title: "Merchant or description") {
                    TextField("e.g. Farmers market", text: $merchant)
                }
                HStack(alignment: .top, spacing: 16) {
                    Field(title: kind == .transfer ? "From account" : "Account") {
                        Picker("Account", selection: $accountID) {
                            ForEach(model.state?.accounts.filter { !$0.isArchived || $0.id == transaction?.accountID } ?? []) {
                                Text($0.name).tag($0.id)
                            }
                        }.labelsHidden()
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if kind == .transfer {
                        Field(title: "To account") {
                            Picker("Destination", selection: $destination) {
                                Text("Choose an account").tag("")
                                ForEach(model.state?.accounts.filter { $0.id != accountID && (!$0.isArchived || $0.id == transaction?.destinationAccountID) } ?? []) {
                                    Text($0.name).tag($0.id)
                                }
                            }.labelsHidden()
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Field(title: "Category") {
                            Picker("Category", selection: $categoryID) {
                                Text("Uncategorized").tag("")
                                ForEach(model.state?.categories ?? []) { Text($0.name).tag($0.id) }
                            }.labelsHidden()
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                HStack { Text("Status").font(.system(size: 12)); Spacer(); Picker("Status", selection: $status) { Text("Posted").tag(TransactionStatus.posted); Text("Pending").tag(TransactionStatus.pending) }.labelsHidden().frame(width: 155) }
                if usesSplits {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack { Text("Split across categories").font(.system(size: 12, weight: .medium)); Spacer(); Button { splitDrafts.append(SplitDraft(category: categoryID, amount: "")) } label: { Label("Add split", systemImage: "plus") }.buttonStyle(.borderless) }
                        ForEach($splitDrafts) { $draft in
                            HStack {
                                Picker("Category", selection: $draft.category) { Text("Choose category").tag(""); ForEach(model.state?.categories ?? []) { Text($0.name).tag($0.id) } }.labelsHidden()
                                TextField("Amount", text: $draft.amount).textFieldStyle(.roundedBorder).frame(width: 105)
                                Button { splitDrafts.removeAll { $0.id == draft.id } } label: { Image(systemName: "minus.circle").foregroundStyle(TallyBookTheme.coral) }.buttonStyle(.plain).accessibilityLabel("Remove split")
                            }
                        }
                        if !splitDrafts.isEmpty { Text("Split amounts must add up exactly to the transaction amount.").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary) }
                    }
                }
                Divider()
                DisclosureGroup("Notes and tags", isExpanded: $showNotes) {
                    VStack(alignment: .leading, spacing: 12) {
                        Field(title: "Notes") { TextField("Add a note", text: $notes, axis: .vertical).lineLimit(2...5) }
                        Field(title: "Tags · comma-separated") { TextField("family, reimbursable", text: $tags) }
                    }.padding(.top, 10)
                }
                if let transaction, transaction.importBatchID != nil {
                    VStack(alignment: .leading, spacing: 5) { Eyebrow(text: "Original imported information"); Text(transaction.originalDescription ?? transaction.merchant).font(.system(size: 11)); Text("Source row: \(transaction.sourceRow.map(String.init) ?? "—") · Page: \(transaction.sourcePage.map(String.init) ?? "—")").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary) }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(TallyBookTheme.raised, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }.onAppear {
            environmentID = model.activeEnvironment?.id ?? ""
            accountID = transaction?.accountID ?? model.state?.accounts.first(where: { !$0.isArchived })?.id ?? ""
            showNotes = transaction.map { !$0.notes.isEmpty || !$0.tags.isEmpty } ?? false
            if transaction == nil { amountFocused = true }
            if let t = transaction { merchant=t.merchant; amount=Money.exactString(t.amount); destination=t.destinationAccountID ?? ""; categoryID=t.categoryID ?? ""; date=tallyDate(t.date); kind=t.kind; status=t.status; notes=t.notes; tags=t.tags.joined(separator:", "); splitDrafts=t.splits.map { SplitDraft(category: $0.categoryID, amount: Money.exactString($0.amount)) } }
        }
    }
    private func save() {
        guard environmentID == model.activeEnvironment?.id else { model.error = "The environment changed. Reopen this draft in its original environment."; return }
        guard guidance == nil, let value = tallyDecimal(amount) else { return }
        let splits = splitDrafts.map { TransactionSplit(categoryID: $0.category, amount: tallyDecimal($0.amount) ?? 0) }
        model.mutate(label: transaction == nil ? "Added transaction" : "Edited transaction") { state in
            if let original = transaction {
                guard let current = state.transactions.first(where: { $0.id == original.id }), current.revision == original.revision else { throw FinanceError.invalid("This transaction changed while you were editing. Reopen it to review the latest version.") }
            }
            var t = transaction ?? Transaction(accountID: accountID, date: tallyISODate(date), merchant: merchant, amount: value)
            t.accountID=accountID; t.date=tallyISODate(date); t.merchant=merchant; t.amount=value; t.kind=kind; t.categoryID=categoryID.isEmpty ? nil : categoryID; t.destinationAccountID=kind == .transfer ? destination : nil; t.notes=notes; t.tags=Array(Set(tags.split(separator:",").map{String($0).trimmingCharacters(in:.whitespaces)}.filter{!$0.isEmpty})).sorted(); t.status=status; t.splits=usesSplits ? splits : []; t.revision += 1
            if let index = state.transactions.firstIndex(where: { $0.id == t.id }) { state.transactions[index] = t } else { state.transactions.append(t) }
        }
        if model.error == nil { dismiss() }
    }
}
