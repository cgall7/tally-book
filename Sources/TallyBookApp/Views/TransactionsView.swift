import SwiftUI
import FinanceCore

extension SavedTransactionFilter {
    var needsCategory: Bool {
        get { reviewOnly == true }
        set { reviewOnly = newValue }
    }

    var filterIssue: String? {
        if !startDate.isEmpty && !ImportEngine.isISODate(startDate) { return "Choose a valid start date." }
        if !endDate.isEmpty && !ImportEngine.isISODate(endDate) { return "Choose a valid end date." }
        if !endDate.isEmpty && endDate < startDate { return "End date must be on or after the start date." }
        let low = tallyDecimal(minimumAmount), high = tallyDecimal(maximumAmount)
        if (!minimumAmount.isEmpty && low == nil) || (!maximumAmount.isEmpty && high == nil) {
            return amountExample
        }
        if (low ?? 0) < 0 || (high ?? 0) < 0 { return "Enter positive amounts or zero. Refunds match by size." }
        if let low, let high, low > high { return "Maximum amount must be at least the minimum." }
        return nil
    }

    var additionalCriteria: String {
        var criteria = [kind.capitalized, status.capitalized].filter { !$0.isEmpty }
        if !startDate.isEmpty && !endDate.isEmpty {
            criteria.append(BookDate.rangeLabel(startDate, endDate))
        } else if !startDate.isEmpty {
            criteria.append("From \(BookDate.label(startDate))")
        } else if !endDate.isEmpty {
            criteria.append("Through \(BookDate.label(endDate))")
        }
        if !minimumAmount.isEmpty { criteria.append("Min \(minimumAmount)") }
        if !maximumAmount.isEmpty { criteria.append("Max \(maximumAmount)") }
        if !owner.isEmpty { criteria.append(owner) }
        if !tag.isEmpty { criteria.append("Tag “\(tag)”") }
        return criteria.joined(separator: " · ")
    }

    var isFiltering: Bool { needsCategory || hasCriteria }

    var hasCriteria: Bool {
        !query.isEmpty || !accountID.isEmpty || !categoryID.isEmpty || !additionalCriteria.isEmpty
    }

    func amountShown(for transaction: Transaction) -> Decimal {
        if transaction.kind == .transfer && transaction.destinationAccountID == accountID {
            return transaction.amount
        }
        if !categoryID.isEmpty, transaction.kind == .expense, !transaction.splits.isEmpty {
            return -transaction.expenseShare(categoryID: categoryID)
        }
        return transaction.signedAmount
    }

    func rows(in state: FinanceState, sortedBy sort: [KeyPathComparator<Transaction>] = []) -> [Transaction] {
        let owners = Dictionary(uniqueKeysWithValues: state.accounts.map { ($0.id, $0.owner) })
        let low = tallyDecimal(minimumAmount), high = tallyDecimal(maximumAmount)
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let number = tallyDecimal(search)
        // A short amount such as 20 must not match every date in the 2000s.
        let searchDateText = number == nil || (search.count == 4 && search.allSatisfy(\.isNumber))
        let searchedDate = number == nil && !search.isEmpty
            ? BookDate.parse(search, monthOnly: false, currentYear: Int(FinanceDate.today.prefix(4)) ?? 0) : nil
        let matches = state.transactions.filter { t in
            if !accountID.isEmpty && t.accountID != accountID && t.destinationAccountID != accountID { return false }
            if !categoryID.isEmpty {
                if t.kind == .transfer { return false }
                if t.splits.isEmpty ? t.categoryID != categoryID : !t.splits.contains(where: { $0.categoryID == categoryID }) { return false }
            }
            if needsCategory && !(t.kind == .expense && t.categoryID == nil && t.splits.isEmpty) { return false }
            if !kind.isEmpty && t.kind.rawValue != kind { return false }
            if !status.isEmpty && t.status.rawValue != status { return false }
            if !startDate.isEmpty && t.date < startDate || !endDate.isEmpty && t.date > endDate { return false }
            let displayedAccount = accountID.isEmpty ? t.accountID : accountID
            if !owner.isEmpty && owners[displayedAccount] != owner { return false }
            let displayedAmount = amountShown(for: t)
            if let low, abs(displayedAmount) < low { return false }
            if let high, abs(displayedAmount) > high { return false }
            if !tag.isEmpty && !t.tags.contains(where: { $0.localizedCaseInsensitiveContains(tag) }) { return false }
            return search.isEmpty || t.merchant.localizedCaseInsensitiveContains(search) ||
                t.notes.localizedCaseInsensitiveContains(search) || (searchDateText && t.date.contains(search)) || t.date == searchedDate ||
                number == abs(t.amount) || number == displayedAmount || number == abs(displayedAmount) ||
                (number != nil && Money.exactString(t.amount).contains(search)) ||
                t.tags.contains { $0.localizedCaseInsensitiveContains(search) }
        }
        guard !sort.isEmpty else { return matches }
        guard !accountID.isEmpty || !categoryID.isEmpty, sort.contains(where: { $0.keyPath == \Transaction.signedAmount }) else {
            return matches.sorted(using: sort)
        }
        // Sort the displayed share of a split and the correct side of a transfer.
        return matches.sorted { lhs, rhs in
            for comparator in sort {
                if comparator.keyPath == \Transaction.signedAmount {
                    let a = amountShown(for: lhs), b = amountShown(for: rhs)
                    if a != b { return comparator.order == .forward ? a < b : a > b }
                } else {
                    let order = comparator.compare(lhs, rhs)
                    if order != .orderedSame { return order == .orderedAscending }
                }
            }
            return false
        }
    }
}

/// The preview freezes the exact rows and category the person chose, including their revisions.
struct TransactionCategoryChange {
    let selected: [Transaction]
    let category: Category
    let environmentID: String

    static func eligibleKind(_ rows: [Transaction]) -> TransactionKind? {
        guard let kind = rows.first?.kind, kind == .expense || kind == .income,
              rows.allSatisfy({ $0.kind == kind && $0.splits.isEmpty }) else { return nil }
        return kind
    }

    func apply(to state: inout FinanceState, environment: String?) throws {
        let byID = Dictionary(selected.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let indices = state.transactions.indices.filter { byID[state.transactions[$0].id] != nil }
        guard environment == environmentID, state.categories.contains(category),
              let kind = Self.eligibleKind(selected), category.isIncome == (kind == .income),
              indices.count == selected.count, indices.allSatisfy({ byID[state.transactions[$0].id] == state.transactions[$0] }) else {
            throw FinanceError.invalid("The selection changed. Review these transactions and their category before trying again.")
        }
        for index in indices { state.transactions[index].categoryID = category.id }
    }
}

// AppKit-backed Table does not publish the user's scroll offset to SwiftUI's
// ScrollPosition. Keep the central visible receipt instead. Scrolling should
// not trigger the full ledger filter or sort on every frame.
@MainActor
private final class TransactionViewport {
    private var current = Set<String>()
    private var visible = Set<String>()
    private var pending = false

    func track(_ id: String, displayed: Bool) {
        if displayed { current.insert(id) } else { current.remove(id) }
        // Table tears its rows down before the page's onDisappear. Snapshot
        // once per layout pass, retaining the last populated set on teardown.
        guard !pending else { return }
        pending = true
        Task { @MainActor in
            if !current.isEmpty { visible = current }
            pending = false
        }
    }

    func anchor(in rows: [Transaction]) -> String? {
        guard let first = rows.first, !visible.contains(first.id) else { return nil }
        let ids = rows.lazy.map(\.id).filter { self.visible.contains($0) }
        let matches = Array(ids)
        return matches.isEmpty ? nil : matches[matches.count / 2]
    }
}

struct TransactionsView: View {
    @EnvironmentObject var model: AppModel
    @State private var filter = SavedTransactionFilter(name: "")
    @State private var draft: SavedTransactionFilter?
    @State private var compactTable = false
    @State private var selection = Set<String>()
    @State private var editing: Transaction?
    @State private var add = false
    @State private var pendingChange: TransactionCategoryChange?
    @State private var viewport = TransactionViewport()
    @State private var restore: String?
    @State private var openedStore: ObjectIdentifier?
    @State private var sortOrder = [KeyPathComparator(\Transaction.date, order: .reverse)]
    @FocusState private var searchFocused: Bool

    var body: some View {
        if let state = model.state {
            let rows = filter.rows(in: state, sortedBy: sortOrder)
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    PageHeading(title: "Transactions", subtitle: subtitle(rows, state: state))
                    Spacer()
                    if selection.isEmpty {
                        Button { model.undoLastChange() } label: { Label("Undo last change", systemImage: "arrow.uturn.backward") }
                            .buttonStyle(TallyBookButtonStyle()).disabled(!model.canUndoFinancialChange).help(model.undoTitle).accessibilityLabel(model.undoTitle)
                    } else {
                        let selected = rows.filter { selection.contains($0.id) }
                        Text("\(selected.count) selected").font(.callout).foregroundStyle(TallyBookTheme.secondary)
                        categoryMenu(selected, state: state)
                        if selected.count == 1 {
                            Button("Edit") { editing = selected.first }.buttonStyle(TallyBookButtonStyle())
                        }
                    }
                }
                controls(state)
                if rows.isEmpty {
                    emptyResults
                } else {
                    ScrollViewReader { proxy in
                        transactionTable(rows, state: state)
                            .task(id: restore) {
                                guard let id = restore else { return }
                                await Task.yield()
                                guard !Task.isCancelled, id == restore else { return }
                                proxy.scrollTo(id, anchor: .center)
                                // Recenter after Table measures its variable-height cells.
                                await Task.yield()
                                guard !Task.isCancelled, id == restore else { return }
                                proxy.scrollTo(id, anchor: .center)
                                restore = nil
                            }
                    }
                }
            }.padding(28)
            .onChange(of: model.transactionFilter, initial: true) { _, incoming in
                let first = openedStore == nil
                openedStore = model.currentStore.map(ObjectIdentifier.init)
                if let incoming {
                    draft = nil
                    loadFilter(incoming)
                    model.transactionFilter = nil
                } else if first, let previous = model.lastTransactionView {
                    filter = previous
                    if !model.transactionSort.isEmpty { sortOrder = model.transactionSort }
                    restore = model.transactionAnchor
                }
            }
            .onDisappear {
                guard let store = model.currentStore, openedStore == ObjectIdentifier(store) else { return }
                model.lastTransactionView = filter
                model.transactionAnchor = viewport.anchor(in: rows)
                model.transactionSort = sortOrder
            }
            .onChange(of: rows.map(\.id)) { _, ids in selection.formIntersection(ids) }
            .onGeometryChange(for: Bool.self) { $0.size.width < 1000 } action: { compactTable = $0 }
            .sheet(item: $editing) { TransactionEditor(transaction: $0) }
            .sheet(isPresented: $add) { TransactionEditor(transaction: nil) }
            .sheet(item: $draft) { initial in TransactionFilterEditor(filter: initial, accounts: state.accounts, categories: state.categories, apply: loadFilter) }
            .confirmationDialog("Update category?", isPresented: Binding(get: { pendingChange != nil }, set: { if !$0 { pendingChange = nil } }), presenting: pendingChange) { change in
                Button("Categorize \(change.selected.count) transactions") { applyChange(change) }
                Button("Cancel", role: .cancel) {}
            } message: { change in
                Text("Assign “\(change.category.name)” to all \(change.selected.count) selected transactions? This replaces any existing categories.")
            }
        }
    }

    private func subtitle(_ rows: [Transaction], state: FinanceState) -> String {
        if let net = filter.postedSpending(rows, in: state) {
            let amount = tallyMoney(net, currency: state.currency, decimals: 2)
            let count = rows.count
            let containsRefunds = rows.contains { $0.amount < 0 }
            let unit = containsRefunds ? (count == 1 ? "entry" : "entries") : (count == 1 ? "purchase" : "purchases")
            return "\(count) \(unit) · \(amount) net spending"
        }
        if filter.isFiltering { return "Showing \(rows.count) of \(state.transactions.count) transactions" }
        return rows.count == 1 ? "1 transaction" : "\(rows.count) transactions"
    }

    @ViewBuilder private func controls(_ state: FinanceState) -> some View {
        HStack(spacing: 12) {
            HStack {
                Button { searchFocused = true } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.plain).keyboardShortcut("f").accessibilityLabel("Find transactions")
                TextField("Merchant, date, amount…", text: $filter.query).textFieldStyle(.plain).focused($searchFocused)
                    .accessibilityLabel("Search merchants, notes, dates, tags and amounts")
                    .onExitCommand { filter.query = ""; searchFocused = false }
                if !filter.query.isEmpty {
                    Button { filter.query = ""; searchFocused = true } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }.font(.system(size: 14)).padding(11)
                .background(TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(TallyBookTheme.line, lineWidth: 1))
            Picker("Transaction view", selection: Binding(get: { filter.needsCategory }, set: { flag in
                filter.needsCategory = flag
                if flag {
                    filter.categoryID = ""
                    if filter.kind != "expense" { filter.kind = "" }
                }
            })) {
                Text("All").tag(false)
                Text(filter.hasCriteria ? "Needs a category" : "Needs a category · \(state.transactions.filter { $0.categoryID == nil && $0.kind == .expense && $0.splits.isEmpty }.count)").tag(true)
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
            Button { draft = filter } label: { Label("Filters", systemImage: "line.3.horizontal.decrease") }
                .buttonStyle(TallyBookButtonStyle()).help("Accounts, categories, dates, amounts and saved views")
        }
        if filter.isFiltering {
            let criteria = [
                filter.accountID.isEmpty ? "" : state.accounts.first { $0.id == filter.accountID }?.name ?? "Unavailable account",
                filter.categoryID.isEmpty ? "" : FinanceEngine.categoryName(filter.categoryID, in: state),
                filter.needsCategory ? "Uncategorized" : "",
                filter.additionalCriteria
            ].filter { !$0.isEmpty }.joined(separator: " · ")
            HStack(spacing: 12) {
                if !criteria.isEmpty {
                    Button { draft = filter } label: {
                        HStack {
                            Image(systemName: "line.3.horizontal.decrease.circle.fill")
                            Text(criteria).lineLimit(2).multilineTextAlignment(.leading)
                            Image(systemName: "chevron.right")
                        }.font(.system(size: 13, weight: .medium)).foregroundStyle(TallyBookTheme.forest)
                    }.buttonStyle(.plain).help(criteria).accessibilityHint("Edit filters")
                }
                Spacer()
                Button("Clear filters") { loadFilter(.init(name: "")) }.buttonStyle(.link)
            }
        }
    }

    private var emptyResults: some View {
        ScrollView {
            EmptyState(icon: "tray", title: filter.isFiltering ? "No matching transactions" : "No transactions yet",
                       detail: filter.isFiltering ? "Clear your search and filters to see all transactions." :
                        model.hasActiveAccounts ? "Import a statement or add your first transaction." : "Add or restore an account to record transactions.",
                       action: filter.isFiltering ? "Show all transactions" : model.hasActiveAccounts ? "Add a transaction" : "Open Accounts", perform: {
                if filter.isFiltering { loadFilter(.init(name: "")) }
                else if model.hasActiveAccounts { add = true }
                else { model.selectedPage = "Accounts" }
            })
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func transactionTable(_ rows: [Transaction], state: FinanceState) -> some View {
        let accounts = Dictionary(uniqueKeysWithValues: state.accounts.map { ($0.id, $0) })
        let today = FinanceDate.today
        return Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Date", value: \.date) { t in
                Text(BookDate.label(t.date)).font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8).accessibilityLabel(BookDate.spoken(t.date))
                    .id(t.id)
                    .onAppear { viewport.track(t.id, displayed: true) }
                    .onDisappear { viewport.track(t.id, displayed: false) }
            }.width(min: 80, ideal: 90, max: 108)
            TableColumn("Merchant", value: \.merchant) { t in
                HStack(spacing: 9) {
                    Image(systemName: state.categories.first { $0.id == t.categoryID }?.icon ?? (t.kind == .transfer ? "arrow.left.arrow.right" : "tag")).font(.system(size: 12)).foregroundStyle(TallyBookTheme.forest).frame(width: 29, height: 29).background(TallyBookTheme.raised, in: RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 3) { Text(t.merchant).font(.system(size: 12, weight: .medium)).lineLimit(1); if t.status == .pending || t.date > today { Text(t.status == .pending ? "Pending" : "Upcoming").font(.system(size: 9)).foregroundStyle(TallyBookTheme.ochre) } }
                }.padding(.vertical, 5)
            }.width(min: 130, ideal: compactTable ? 170 : 230, max: compactTable ? 230 : 450)
            TableColumn("Category") { t in Text(t.kind == .transfer ? "Transfer" : !t.splits.isEmpty ? "Split" : FinanceEngine.categoryName(t.categoryID, in: state)).font(.system(size: 10)).foregroundStyle(t.categoryID == nil && t.kind == .expense && t.splits.isEmpty ? TallyBookTheme.coral : TallyBookTheme.secondary).padding(.horizontal, 8).padding(.vertical, 4).background(TallyBookTheme.raised.opacity(0.7), in: Capsule()) }.width(min: 90, ideal: compactTable ? 100 : 135, max: compactTable ? 120 : 170)
            TableColumn("Account") { t in
                let source = accounts[t.accountID]?.name ?? "Unknown"
                let destination = t.destinationAccountID.flatMap { accounts[$0]?.name }
                let description = destination.map { "\(source) → \($0)" } ?? source
                Text(description).font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
                    .lineLimit(2).help(description)
            }.width(min: 85, ideal: compactTable ? 100 : 135, max: compactTable ? 120 : 170)
            TableColumn("Amount", value: \.signedAmount) { t in
                let amount = filter.amountShown(for: t)
                let value = tallyMoney(amount, currency: accounts[t.accountID]?.currency ?? state.currency, decimals: 2)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(value).font(.system(size: 13, weight: .medium)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7).help(value)
                        .foregroundStyle(amount > 0 ? TallyBookTheme.forest : TallyBookTheme.ink)
                    if !filter.categoryID.isEmpty, !t.splits.isEmpty, t.kind == .expense {
                        let whole = tallyMoney(t.amount, currency: accounts[t.accountID]?.currency ?? state.currency, decimals: 2)
                        Text("Of \(whole)").font(.caption).foregroundStyle(TallyBookTheme.secondary)
                            .lineLimit(1).minimumScaleFactor(0.7).accessibilityLabel("Whole purchase \(whole)")
                    }
                }.frame(maxWidth: .infinity, alignment: .trailing)
            }.width(min: 105, ideal: 120, max: 175)
        }.id(compactTable).tableStyle(.inset(alternatesRowBackgrounds: false)).scrollContentBackground(.hidden)
        .background(TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 14))
            .contextMenu(forSelectionType: String.self) { ids in
                let selected = rows.filter { ids.contains($0.id) }
                if selected.count == 1 { Button("Edit transaction") { editing = selected.first } }
                categoryMenu(selected, state: state)
            } primaryAction: { ids in
                if ids.count == 1 { editing = rows.first { ids.contains($0.id) } }
            }
    }

    @ViewBuilder private func categoryMenu(_ selected: [Transaction], state: FinanceState) -> some View {
        if let kind = TransactionCategoryChange.eligibleKind(selected) {
            let options = state.categories.filter { $0.isIncome == (kind == .income) }
            Menu("Categorize") {
                ForEach(options) { category in
                    Button(category.name) {
                        guard let environmentID = model.activeEnvironment?.id else { return }
                        let change = TransactionCategoryChange(selected: selected, category: category, environmentID: environmentID)
                        if selected.count > 1 { pendingChange = change } else { applyChange(change) }
                    }.disabled(selected.allSatisfy { $0.categoryID == category.id })
                }
            }.frame(width: 115).disabled(options.isEmpty)
        } else if selected.count > 1 {
            Text("Edit individually").font(.callout).foregroundStyle(TallyBookTheme.secondary)
                .help("Select only unsplit expenses or only unsplit income to categorize together.")
        }
    }

    private func applyChange(_ change: TransactionCategoryChange) {
        model.mutate(label: "Categorized \(change.selected.count) as \(change.category.name)") {
            try change.apply(to: &$0, environment: model.activeEnvironment?.id)
        }
        if model.error == nil { selection = [] }
    }

    private func loadFilter(_ next: SavedTransactionFilter) {
        filter = next
        restore = nil
        selection = []
        pendingChange = nil
    }

}

private struct TransactionFilterEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var filter: SavedTransactionFilter
    @EnvironmentObject private var model: AppModel
    let accounts: [Account]
    let categories: [FinanceCore.Category]
    let apply: (SavedTransactionFilter) -> Void
    @State private var saving = false
    @State private var viewName = ""

    private var duplicate: Bool {
        model.savedFilters.contains { $0.name.localizedCaseInsensitiveCompare(viewName.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame }
    }

    private func choice<Options: View>(_ title: String, value: String,
                                       @ViewBuilder options: () -> Options) -> some View {
        Field(title: title) {
            Menu {
                options()
            } label: {
                HStack {
                    Text(value).lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down").font(.caption)
                }
                .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 32)
                .foregroundStyle(TallyBookTheme.ink)
                .background(TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(TallyBookTheme.line))
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            .accessibilityLabel(title).accessibilityValue(value).help(value)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var viewControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                if model.savedFilters.isEmpty {
                    Text("No saved views yet").foregroundStyle(TallyBookTheme.secondary)
                } else {
                    Menu {
                        ForEach(model.savedFilters) { saved in Button(saved.name) { filter = saved } }
                        Divider()
                        Menu("Remove saved view") {
                            ForEach(model.savedFilters) { saved in Button(saved.name) { model.removeTransactionFilter(id: saved.id) } }
                        }
                    } label: {
                        Label("Saved views", systemImage: "bookmark").foregroundStyle(TallyBookTheme.forest)
                    }.menuStyle(.borderlessButton).fixedSize()
                }
                Spacer()
                Button(saving ? "Cancel naming" : "Save this view…") { saving.toggle() }.buttonStyle(.link)
            }
            if saving {
                HStack {
                    TextField("View name", text: $viewName)
                    Button("Save view") {
                        var saved = filter
                        saved.name = viewName.trimmingCharacters(in: .whitespacesAndNewlines)
                        saved.id = UUID().uuidString
                        model.saveTransactionFilter(saved)
                        if model.error == nil { viewName = ""; saving = false }
                    }.disabled(viewName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || duplicate || filter.filterIssue != nil)
                }
                if duplicate { Text("Choose a different name.").font(.callout) }
            }
        }
    }

    var body: some View {
        EditorFrame(title: "Filters", subtitle: "Dates include both endpoints. Amounts match purchases and refunds by size.",
                    saveTitle: "Apply filters", canSave: filter.filterIssue == nil, guidance: filter.filterIssue,
                    cancel: { dismiss() }, save: { apply(filter); dismiss() }) {
            VStack(alignment: .leading, spacing: 12) {
                viewControls
                HStack(spacing: 14) {
                    choice("Account", value: accounts.first { $0.id == filter.accountID }?.name ?? "All accounts") {
                        Picker("Account", selection: $filter.accountID) {
                            Text("All accounts").tag("")
                            ForEach(accounts) { Text($0.name).tag($0.id) }
                        }.pickerStyle(.inline).labelsHidden()
                    }
                    let selected = categories.first { $0.id == filter.categoryID }?.name ?? "All categories"
                    choice("Category", value: filter.needsCategory ? "Needs a category" : selected) {
                        Button("All categories") { filter.needsCategory = false; filter.categoryID = "" }
                        Button("Needs a category") {
                            filter.needsCategory = true
                            filter.categoryID = ""
                            if filter.kind != "expense" { filter.kind = "" }
                        }
                        Divider()
                        ForEach(categories) { category in
                            Button {
                                filter.needsCategory = false
                                filter.categoryID = category.id
                            } label: {
                                if category.id == filter.categoryID { Label(category.name, systemImage: "checkmark") }
                                else { Text(category.name) }
                            }
                        }
                    }
                }
                FilterDateFields(start: $filter.startDate, end: $filter.endDate)
                HStack(spacing: 14) {
                    choice("Type", value: filter.kind.isEmpty ? "All types" : filter.kind.capitalized) {
                        Picker("Type", selection: Binding(get: { filter.kind }, set: { kind in
                            filter.kind = kind
                            if !kind.isEmpty && kind != "expense" { filter.needsCategory = false }
                        })) {
                            Text("All types").tag("")
                            ForEach(TransactionKind.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0.rawValue) }
                        }.pickerStyle(.inline).labelsHidden()
                    }
                    choice("Status", value: filter.status.isEmpty ? "All statuses" : filter.status.capitalized) {
                        Picker("Status", selection: $filter.status) {
                            Text("All statuses").tag("")
                            Text("Posted").tag("posted")
                            Text("Pending").tag("pending")
                        }.pickerStyle(.inline).labelsHidden()
                    }
                }
                HStack(spacing: 14) {
                    Field(title: "Minimum amount") { TextField("No minimum", text: $filter.minimumAmount) }
                    Field(title: "Maximum amount") { TextField("No maximum", text: $filter.maximumAmount) }
                }
                HStack(spacing: 14) {
                    choice("Account owner", value: filter.owner.isEmpty ? "All owners" : filter.owner) {
                        Picker("Owner", selection: $filter.owner) {
                            Text("All owners").tag("")
                            ForEach(Set(accounts.map(\.owner)).subtracting([""]).sorted(), id: \.self) { Text($0).tag($0) }
                        }.pickerStyle(.inline).labelsHidden()
                    }
                    Field(title: "Tag contains") { TextField("For example, family", text: $filter.tag) }
                }
                Button("Clear all filters") { filter = .init(name: "") }.buttonStyle(.link).disabled(!filter.isFiltering)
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
    @State private var date = FinanceDate.today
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
        if let transaction, model.state?.transactions.first(where: { $0.id == transaction.id }) != transaction {
            return "This transaction changed. Reopen it to review the latest version."
        }
        if accountID.isEmpty && model.state?.accounts.contains(where: { !$0.isArchived }) != true {
            return "Add an account in Accounts before recording a transaction."
        }
        guard let value = tallyDecimal(amount) else {
            return amount.isEmpty ? "Enter an amount to get started." : "Use a number like 1,234.56."
        }
        if value != transaction?.amount, value.rounded() != value {
            return "Use at most two decimal places for a transaction."
        }
        if abs(value) > 1_000_000_000_000_000_000 { return "Enter a smaller amount." }
        if merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Add a merchant or description." }
        guard let source = model.state?.accounts.first(where: { $0.id == accountID }),
              !source.isArchived || accountID == transaction?.accountID else { return "Choose an active account." }
        if !usesSplits && !splitDrafts.isEmpty {
            return "Return to Spending or Income and remove the splits before changing the transaction type."
        }
        if kind == .transfer {
            if value <= 0 { return "Enter a transfer amount greater than zero." }
            if destination.isEmpty || destination == accountID { return "Choose a different destination account." }
            guard let target = model.state?.accounts.first(where: { $0.id == destination }),
                  !target.isArchived || destination == transaction?.destinationAccountID else {
                return "Choose an active destination account."
            }
            if target.currency != currency {
                return "Choose a destination in \(currency)."
            }
        }
        if usesSplits && !splitDrafts.isEmpty {
            let amounts = splitDrafts.compactMap { tallyDecimal($0.amount) }
            if amounts.count != splitDrafts.count || splitDrafts.contains(where: { $0.category.isEmpty }) {
                return "Choose a category and amount for each split."
            }
            for (draft, amount) in zip(splitDrafts, amounts) {
                if amount.rounded() != amount && transaction?.splits.first(where: { $0.id == draft.id })?.amount != amount {
                    return "Use at most two decimal places for each split."
                }
            }
            let allocated = amounts.reduce(Decimal.zero, +)
            if allocated != value {
                return "Splits total \(Money.exactString(allocated)) of \(Money.exactString(value)) \(currency)."
            }
        }
        return nil
    }
    private struct SplitDraft: Identifiable { var id = UUID().uuidString; var category = ""; var amount = "" }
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
                    Field(title: "Date") { TallyDateField(title: "Transaction date", value: $date).frame(width: 176) }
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
                    } else if splitDrafts.isEmpty {
                        Field(title: "Category") {
                            Picker("Category", selection: $categoryID) {
                                Text("Uncategorized").tag("")
                                ForEach(model.state?.categories ?? []) { Text($0.name).tag($0.id) }
                            }.labelsHidden()
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if let source = model.state?.accounts.first(where: { $0.id == accountID }),
                   source.valuationMode == .ledger && date < source.openingDate {
                    Label("This entry predates the opening balance on \(BookDate.label(source.openingDate)). It will appear in history without changing that balance.", systemImage: "info.circle")
                        .font(.callout).foregroundStyle(TallyBookTheme.ochre)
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
            if let t = transaction { merchant=t.merchant; amount=Money.exactString(t.amount); destination=t.destinationAccountID ?? ""; categoryID=t.categoryID ?? ""; date=t.date; kind=t.kind; status=t.status; notes=t.notes; tags=t.tags.joined(separator:", "); splitDrafts=t.splits.map { SplitDraft(id: $0.id, category: $0.categoryID, amount: Money.exactString($0.amount)) } }
        }
    }
    private func save() {
        guard environmentID == model.activeEnvironment?.id else { model.error = "The environment changed. Reopen this draft in its original environment."; return }
        guard guidance == nil, let value = tallyDecimal(amount) else { return }
        let splits = splitDrafts.map { TransactionSplit(id: $0.id, categoryID: $0.category, amount: tallyDecimal($0.amount) ?? 0) }
        model.mutate(label: transaction == nil ? "Added transaction" : "Edited transaction") { state in
            if let original = transaction {
                guard let current = state.transactions.first(where: { $0.id == original.id }), current == original else { throw FinanceError.invalid("This transaction changed while you were editing. Reopen it to review the latest version.") }
            }
            var t = transaction ?? Transaction(accountID: accountID, date: date, merchant: merchant, amount: value)
            t.accountID = accountID
            t.date = date
            t.merchant = merchant
            t.amount = value
            t.kind = kind
            t.categoryID = kind == .transfer || !splits.isEmpty || categoryID.isEmpty ? nil : categoryID
            t.destinationAccountID = kind == .transfer ? destination : nil
            t.notes = notes
            t.tags = Array(Set(tags.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })).sorted()
            t.status = status
            t.splits = splits
            t.revision += 1
            if let index = state.transactions.firstIndex(where: { $0.id == t.id }) { state.transactions[index] = t } else { state.transactions.append(t) }
        }
        if model.error == nil { dismiss() }
    }
}
