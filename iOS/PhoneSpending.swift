import SwiftUI
import FinanceCore

enum PhoneStyle {
    static func color(_ tone: LedgerTheme.Tone) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? tone.dark : tone.light
            return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
    static let page = color(LedgerTheme.canvas)
    static let card = color(LedgerTheme.surface)
    static let accent = color(LedgerTheme.forest)
    static let ink = color(LedgerTheme.ink)
    static let muted = color(LedgerTheme.secondary)
    static let onAccent = color(LedgerTheme.onAccent)
    static let gold = color(LedgerTheme.ochre)
}

extension View {
    func phonePage() -> some View {
        scrollContentBackground(.hidden).background(PhoneStyle.page)
            .navigationBarTitleDisplayMode(.inline)
    }
    func primaryPhoneAction() -> some View {
        buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 14))
            .tint(PhoneStyle.accent)
            .foregroundStyle(PhoneStyle.onAccent)
            .font(.headline)
    }

    func paper() -> some View {
        padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(PhoneStyle.card, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(PhoneStyle.muted.opacity(0.2), lineWidth: 0.7))
    }
}

struct PhoneHeading: View {
    let title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("On this iPhone", systemImage: "iphone").font(.subheadline).foregroundStyle(PhoneStyle.muted)
            Text(title).font(.system(.largeTitle, design: .serif, weight: .medium)).accessibilityAddTraits(.isHeader)
        }.foregroundStyle(PhoneStyle.ink)
    }
}

struct PhoneFilter {
    let query: SavedTransactionFilter
    let slice: SpendingHome.Slice?
    var month: String { FinanceDate.month(query.startDate) }
    var pending: Bool { query.status == TransactionStatus.pending.rawValue }
    var label: String { slice?.name ?? (query.reviewOnly == true ? "Uncategorized" : pending ? "Pending purchases" : "Posted purchases") }
    func includes(_ row: FinanceCore.Transaction) -> Bool {
        guard row.kind == .expense, row.status == (pending ? .pending : .posted),
              (query.startDate...query.endDate).contains(row.date) else { return false }
        if query.reviewOnly == true { return row.categoryID == nil && row.splits.isEmpty }
        guard let slice else { return true }
        if row.splits.isEmpty { return row.categoryID == slice.category?.id }
        return row.splits.contains { $0.categoryID == slice.category?.id }
    }
}

struct PhoneHome: View {
    @EnvironmentObject private var session: MobileSession
    @Binding var filter: PhoneFilter?
    @Binding var tab: Int
    let openAccounts: () -> Void
    @Binding var month: String?
    @Binding var adding: Bool
    @State private var selection: ReviewSelection?
    @Environment(\.dynamicTypeSize) private var typeSize
    private struct Panel: Identifiable {
        enum Page { case comparison, target, coverage }
        let id = UUID()
        let page: Page
        let home: SpendingHome
        let state: FinanceState
        let token: UUID
        let revision: Int
    }
    @State private var panel: Panel?
    @State private var afterPanel: (() -> Void)?
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize = 48
    private let heading = Font.system(.title2, design: .serif, weight: .medium)

    var body: some View {
        let home = SpendingHome(state: session.state, month: month)
        ScrollViewReader { reader in
            ScrollView {
                content(home).id("home.top")
            }
            .onChange(of: session.recentCheckIn?.id) { _, change in
                if let change, tab == 0 {
                    if typeSize.isAccessibilitySize { reader.scrollTo(change, anchor: .center) }
                    else { reader.scrollTo("home.top", anchor: .top) }
                }
            }
        }
        .background(PhoneStyle.page).foregroundStyle(PhoneStyle.ink)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $selection) { PurchaseEditor(selection: $0) }
        .sheet(item: $panel, onDismiss: {
            let task = afterPanel
            afterPanel = nil
            task?()
        }) { context in sheet(context) }
    }

    private func content(_ home: SpendingHome) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if session.state.accounts.isEmpty {
                PhoneHeading(title: "Tally Book")
                    .padding(.vertical, 8)
                VStack(alignment: .leading, spacing: 16) {
                    Image(systemName: "building.columns")
                        .font(.title2)
                        .foregroundStyle(PhoneStyle.accent)
                        .frame(width: 48, height: 48)
                        .background(PhoneStyle.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                        .accessibilityHidden(true)
                    Text("Start with one account").font(heading).accessibilityAddTraits(.isHeader)
                    Text("Choose an account you use often. Then add a purchase or import a statement.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button(action: openAccounts) {
                        Text("Add your first account")
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }.primaryPhoneAction()
                }.paper()
                Label("Your book stays on this iPhone. No bank connection needed.", systemImage: "lock")
                    .font(.subheadline).foregroundStyle(PhoneStyle.muted).padding(.horizontal, 6)
            } else {
                period(home)
                summary(home)
                if let change = session.recentCheckIn, change.month == home.month {
                    PhoneReceipt(change: change).id(change.id)
                }
                if let row = home.review.first {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(home.review.count == 1 ? "Needs a category" : "Needs a category · 1 of \(home.review.count)").font(heading).accessibilityAddTraits(.isHeader)
                        Button { selection = ReviewSelection(row, session, included: home.total != nil) } label: {
                            PhoneRow(row: row, compact: true)
                        }.buttonStyle(.plain).accessibilityIdentifier("home.review")
                            .accessibilityHint("Choose category")
                        if home.total != nil { Text("Already included in your total.").font(.subheadline).foregroundStyle(PhoneStyle.muted) }
                        if home.review.count > 1 {
                            Button("Review all \(home.review.count)") {
                                var query = home.filter()
                                query.reviewOnly = true
                                filter = PhoneFilter(query: query, slice: home.slices.first { $0.category == nil })
                                tab = 1
                            }
                        }
                    }.paper()
                } else if home.postedCount > 0 {
                    Label("All posted purchases categorized", systemImage: "checkmark.circle")
                        .font(.subheadline.weight(.medium)).foregroundStyle(PhoneStyle.accent)
                }
                if session.state.everydayBudgets.contains(where: { $0.month == home.month }) { target(home) }
                if !home.slices.isEmpty { breakdown(home) }
                if !session.state.everydayBudgets.contains(where: { $0.month == home.month }) { target(home) }
                if home.pendingCount > 0 {
                    Button { show(home, pending: true) } label: {
                        Label("\(home.pendingCount) pending · excluded from spending", systemImage: "clock")
                    }.frame(minHeight: 44)
                }
                evidence(home)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private func show(_ home: SpendingHome, slice: SpendingHome.Slice? = nil, pending: Bool = false) {
        filter = PhoneFilter(query: home.filter(for: slice, pending: pending), slice: slice)
        tab = 1
    }

    private func period(_ home: SpendingHome) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("On this iPhone").font(.subheadline).foregroundStyle(PhoneStyle.muted)
                Spacer()
                if !session.purchaseAccounts.isEmpty && (home.total != nil || !home.missingCurrencies.isEmpty) {
                    Button { adding = true } label: {
                        Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(PhoneStyle.accent)
                            .frame(width: 44, height: 44)
                    }.accessibilityLabel("Add purchase")
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack { title(home).fixedSize(); Spacer(); controls(home) }
                VStack(alignment: .leading) { title(home); controls(home) }
            }
        }
    }

    private func title(_ home: SpendingHome) -> some View {
        Text(BookDate.monthLabel(home.month, short: typeSize.isAccessibilitySize)).font(.system(.title, design: .serif, weight: .medium))
            .accessibilityAddTraits(.isHeader)
    }

    private func controls(_ home: SpendingHome) -> some View {
        HStack(spacing: 0) {
            Button { month = BookDate.month(home.month, shiftedBy: -1) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }.accessibilityLabel("Previous month").disabled(home.start <= BookDate.supported.lowerBound)
                .opacity(home.start <= BookDate.supported.lowerBound ? 0.3 : 1)
            Button { month = BookDate.month(home.month, shiftedBy: 1) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }.accessibilityLabel("Next month").disabled(home.month >= FinanceDate.month(FinanceDate.today))
                .opacity(home.month >= FinanceDate.month(FinanceDate.today) ? 0.3 : 1)
        }.font(.body.weight(.semibold))
    }

    private func summary(_ home: SpendingHome) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(typeSize.isAccessibilitySize ? "Posted spending" : "Posted spending · \(home.range)").font(.subheadline.weight(.semibold)).foregroundStyle(PhoneStyle.accent)
            if let total = home.total {
                Button { show(home) } label: {
                    HStack {
                        Text(total, format: .currency(code: home.currency)).monospacedDigit()
                            .font(.system(size: amountSize, weight: .medium))
                            .lineLimit(1).minimumScaleFactor(0.15).allowsTightening(true)
                        Spacer(minLength: 4)
                        if !typeSize.isAccessibilitySize {
                            Image(systemName: "chevron.right").foregroundStyle(PhoneStyle.muted)
                        }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel("Posted spending, \(total.formatted(.currency(code: home.currency)))")
                    .accessibilityHint("Show posted purchases")
                if typeSize.isAccessibilitySize {
                    Text(home.range).font(.subheadline).foregroundStyle(PhoneStyle.muted)
                }
                if let text = home.comparisonText {
                    Button { present(.comparison, home) } label: {
                        HStack {
                            Text(text).multilineTextAlignment(.leading)
                            Image(systemName: "chevron.right").font(.caption)
                        }.font(.subheadline.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(PhoneStyle.accent).accessibilityIdentifier("home.comparison")
                        .accessibilityHint("Show changes by category")
                } else {
                    coverageLink(home)
                }
            } else if !home.missingCurrencies.isEmpty {
                Text("Spending unavailable").font(heading)
                Text("Missing exchange rates for \(home.missingCurrencies.joined(separator: ", ")).")
            } else {
                Text("No posted spending recorded").font(heading)
                if let latest = home.latestExpense, FinanceDate.month(latest) != home.month {
                    Button("See \(BookDate.monthLabel(latest))") { month = FinanceDate.month(latest) }.frame(minHeight: 44)
                }
                if !session.purchaseAccounts.isEmpty {
                    Button { adding = true } label: {
                        Text("Add purchase").frame(maxWidth: .infinity, minHeight: 36)
                    }.primaryPhoneAction()
                }
                Button("Import a statement", action: openAccounts)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(PhoneStyle.accent)
            }
        }.paper()
    }

    private func breakdown(_ home: SpendingHome) -> some View {
        let bands = home.bands()
        return VStack(alignment: .leading, spacing: 4) {
            Text("Where it went").font(heading).accessibilityAddTraits(.isHeader).padding(.bottom, 4)
            if home.canChart, let total = home.total {
                let positive = home.bands().filter { $0.amount > 0 }
                GeometryReader { geo in
                    let gap: CGFloat = 2
                    let available = max(0, geo.size.width - CGFloat(max(0, positive.count - 1)) * gap)
                    HStack(spacing: gap) {
                        ForEach(positive) { band in
                            PhoneStyle.color(band.tone)
                                .frame(width: available * CGFloat(truncating: NSDecimalNumber(decimal: band.amount / total)))
                        }
                    }.background(PhoneStyle.card).clipShape(Capsule())
                }.frame(height: 12).padding(.top, 6).accessibilityHidden(true)
            }
            ForEach(Array(bands.enumerated()), id: \.element.id) { index, band in
                if index > 0 { Divider() }
                if band.slices.count == 1, let slice = band.slices.first {
                    categoryRow(slice, home)
                } else {
                    DisclosureGroup {
                        ForEach(band.slices) { slice in
                            Divider()
                            categoryRow(slice, home)
                        }
                    } label: {
                        legend(band.name, amount: band.amount, currency: home.currency, tone: band.tone)
                    }
                    .id(home.month)
                }
            }
        }.paper()
    }

    private func categoryRow(_ slice: SpendingHome.Slice, _ home: SpendingHome) -> some View {
        Button { show(home, slice: slice) } label: {
            HStack {
                legend(slice.name, amount: slice.amount, currency: home.currency, tone: slice.tone)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(PhoneStyle.muted)
                    .accessibilityHidden(true)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("slice." + slice.id)
    }

    private func legend(_ name: String, amount: Decimal, currency: String, tone: LedgerTheme.Tone) -> some View {
        let value = Text(amount, format: .currency(code: currency)).monospacedDigit().fontWeight(.medium)
        return HStack {
            Circle().fill(PhoneStyle.color(tone)).frame(width: 10, height: 10).accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack { Text(name).fixedSize(); Spacer(); value.fixedSize() }
                VStack(alignment: .leading) { Text(name); value }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .foregroundStyle(PhoneStyle.ink)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func coverageLink(_ home: SpendingHome) -> some View {
        Button { present(.coverage, home) } label: {
            HStack(spacing: 7) {
                Image(systemName: "doc.text.magnifyingglass")
                Text(home.coveragePrompt).multilineTextAlignment(.leading)
                Image(systemName: "chevron.right").font(.caption)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).font(.subheadline.weight(.medium)).foregroundStyle(PhoneStyle.accent)
            .accessibilityIdentifier("home.coverage").accessibilityHint("Check account activity and statement dates")
    }

    private func evidence(_ home: SpendingHome) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Transfers, including card payments, are excluded. Refunds reduce spending.")
                .foregroundStyle(PhoneStyle.muted)
            if home.comparison != nil || home.total == nil {
                Button { present(.coverage, home) } label: {
                    Label("Account activity", systemImage: "info.circle").frame(minHeight: 44).contentShape(Rectangle())
                }.accessibilityIdentifier("home.activity")
            }
            if home.total != nil {
                Button("Import a statement", action: openAccounts).frame(minHeight: 44)
            }
        }.font(.subheadline).padding(.horizontal, 6)
    }

    @ViewBuilder private func target(_ home: SpendingHome) -> some View {
        if let plan = session.state.everydayBudgets.first(where: { $0.month == home.month }) {
            Button { present(.target, home) } label: {
                EverydaySummary(home: home, target: plan).paper()
            }.buttonStyle(.plain).accessibilityIdentifier("home.target")
                .accessibilityHint("Edit monthly target and categories")
        } else {
            Button { present(.target, home) } label: {
                Label("Set an everyday budget", systemImage: "plus.circle")
                    .frame(minHeight: 44).contentShape(Rectangle())
            }.foregroundStyle(PhoneStyle.accent).accessibilityIdentifier("home.target")
        }
    }

    private func present(_ page: Panel.Page, _ home: SpendingHome) {
        panel = Panel(page: page, home: home, state: session.state, token: session.sessionToken, revision: session.revision)
    }

    @ViewBuilder private func sheet(_ context: Panel) -> some View {
        let home = context.home
        switch context.page {
        case .comparison:
            SpendingComparisonPanel(home: home) { row, older in
                afterPanel = {
                    guard session.sessionToken == context.token, session.revision == context.revision else { return }
                    filter = PhoneFilter(query: home.filter(for: row, previous: older), slice: row.current)
                    tab = 1
                }
                panel = nil
            }
        case .target:
            EverydayBudgetPanel(home: home, snapshot: context.state) { proposed in
                let original = context.state.everydayBudgets.first { $0.month == home.month }
                try session.saveTarget(original: original, proposed: proposed, month: home.month,
                                       token: context.token, revision: context.revision)
            }
        case .coverage:
            AccountActivityPanel(home: home, snapshot: context.state, importFile: {
                afterPanel = {
                    guard session.sessionToken == context.token else { return }
                    openAccounts()
                }
                panel = nil
            }) { check in
                try session.match(check, month: home.month, token: context.token, revision: context.revision)
            }
        }
    }
}

private struct PhoneReceipt: View {
    @EnvironmentObject private var session: MobileSession
    let change: MobileSession.QuickChange

    var body: some View {
        HStack(spacing: 10) {
            Label(change.label, systemImage: "checkmark.circle").font(.subheadline)
            Spacer(minLength: 2)
            Button { session.undoCheckIn(change) } label: {
                Text("Undo").font(.headline).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("checkin.undo")
        }
        .padding(.horizontal, 14).padding(.vertical, 4).foregroundStyle(PhoneStyle.accent)
        .background(PhoneStyle.color(LedgerTheme.mint), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct ReviewSelection: Identifiable {
    let review: SpendingReview
    let token: UUID
    let id = UUID()

    let snapshot: FinanceState
    let included: Bool

    @MainActor init(_ row: FinanceCore.Transaction, _ session: MobileSession, included: Bool = false) {
        snapshot = session.state
        self.included = included
        review = session.review(row)
        token = session.sessionToken
    }
}

private struct PhoneRow: View {
    @EnvironmentObject private var session: MobileSession
    @Environment(\.dynamicTypeSize) private var typeSize
    let row: FinanceCore.Transaction
    var compact = false
    var editable = true
    var categoryID = ""

    var body: some View {
        let account = session.state.accounts.first { $0.id == row.accountID }
        let currency = account?.currency ?? session.state.currency
        let split = !categoryID.isEmpty && !row.splits.isEmpty && row.kind == .expense
        let value = split ? -row.expenseShare(categoryID: categoryID) : (compact ? row.amount : row.signedAmount)
        let amount = Text(value, format: .currency(code: currency))
            .font(.body.weight(.semibold)).monospacedDigit()
        let info = VStack(alignment: .leading, spacing: 4) {
            Text(row.merchant).font(.headline)
            Text("\(BookDate.label(row.date, year: !compact)) · \(account?.name ?? "Account")")
                .font(.subheadline).foregroundStyle(PhoneStyle.muted)
            if !compact {
                Text(description).font(.subheadline).foregroundStyle(PhoneStyle.accent)
                if split {
                    Text("Whole purchase · \(row.amount.formatted(.currency(code: currency)))")
                        .font(.subheadline).foregroundStyle(PhoneStyle.muted)
                }
            }
        }
        HStack(spacing: 10) {
            if compact && !typeSize.isAccessibilitySize {
                Image(systemName: "storefront").foregroundStyle(PhoneStyle.gold)
                    .frame(width: 36, height: 36).background(PhoneStyle.gold.opacity(0.1), in: Circle())
                    .accessibilityHidden(true)
            }
            ViewThatFits(in: .horizontal) {
                HStack { info.fixedSize(); Spacer(minLength: 6); amount.fixedSize() }
                VStack(alignment: .leading, spacing: 6) { info; amount }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if editable { Image(systemName: "chevron.right").font(.caption).foregroundStyle(PhoneStyle.muted) }
        }
        .frame(minHeight: 44).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }

    private var description: String {
        let label: String
        switch row.kind {
        case .transfer: label = "Transfer"
        case .income: label = "Income"
        case .adjustment: label = "Adjustment"
        case .expense:
            let category = row.splits.isEmpty ? FinanceEngine.categoryName(row.categoryID, in: session.state) : "Split purchase"
            label = row.amount < 0 ? "Refund · " + category : category
        }
        return row.status == .pending ? "Pending · " + label : label
    }
}

struct PhoneTransactions: View {
    @EnvironmentObject private var session: MobileSession
    @Binding var filter: PhoneFilter?
    let openAccounts: () -> Void
    @State private var search = ""
    @State private var localChange: String?
    @State private var selection: ReviewSelection?

    private var rows: [FinanceCore.Transaction] {
        let date = BookDate.parse(search, monthOnly: false, currentYear: Int(FinanceDate.today.prefix(4)) ?? 0)
        return session.state.transactions.filter { row in
            (filter?.includes(row) ?? true) &&
                (search.isEmpty || row.merchant.localizedCaseInsensitiveContains(search) || row.date.contains(search) || row.date == date)
        }.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    var body: some View {
        let matches = rows
        List {
            VStack(alignment: .leading, spacing: 7) {
                PhoneHeading(title: filter?.label ?? "Transactions")
                if let filter {
                    Text(BookDate.rangeLabel(filter.query.startDate, filter.query.endDate))
                        .font(.subheadline).foregroundStyle(PhoneStyle.muted)
                    if let total = filter.query.postedSpending(matches, in: session.state) {
                        Text("\(total.formatted(.currency(code: session.state.currency))) net spending")
                            .font(.title3.weight(.medium)).monospacedDigit().accessibilityIdentifier("transactions.total")
                    }
                }
                HStack(spacing: 12) {
                    Text("\(matches.count) \(matches.count == 1 ? "match" : "matches")")
                        .font(.subheadline).foregroundStyle(PhoneStyle.muted)
                    Spacer(minLength: 0)
                    if filter != nil {
                        Button { filter = nil } label: {
                            Text("Clear filter").frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).foregroundStyle(PhoneStyle.accent)
                    }
                }
                if let change = session.recentCheckIn, change.id == localChange {
                    PhoneReceipt(change: change)
                }
            }.listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets())
            Section {
                if matches.isEmpty {
                    if session.state.transactions.isEmpty {
                        Button(session.state.accounts.isEmpty ? "Add your first account" : "Import your first statement", action: openAccounts).foregroundStyle(PhoneStyle.accent)
                    } else { Text("No matching transactions") }
                }
                ForEach(matches) { row in
                    if row.kind == .expense && row.status == .posted && row.splits.isEmpty {
                        Button { selection = ReviewSelection(row, session) } label: { PhoneRow(row: row) }
                            .buttonStyle(.plain).accessibilityHint("Choose category")
                    } else { PhoneRow(row: row, editable: false, categoryID: filter?.query.categoryID ?? "") }
                }
            }.listRowBackground(PhoneStyle.card)
        }
        .phonePage()
        .searchable(text: $search, prompt: "Merchant or date")
        .onChange(of: filter?.query.id) { search = ""; localChange = nil }
        .sheet(item: $selection) { item in
            PurchaseEditor(selection: item) { localChange = session.recentCheckIn?.id }
        }
    }
}

private struct PurchaseEditor: View {
    @EnvironmentObject private var session: MobileSession
    let selection: ReviewSelection
    var onSave: () -> Void = {}

    var body: some View {
        PurchaseReviewPanel(review: selection.review, snapshot: selection.snapshot, included: selection.included) { category, remember in
            try session.categorize(selection.review, category: category, remember: remember, token: selection.token)
            onSave()
        }
    }
}

struct QuickPurchase: View {
    @EnvironmentObject private var session: MobileSession
    @Environment(\.dismiss) private var dismiss
    let token: UUID
    var suggestedAccount = ""
    let saved: (String) -> Void
    @State private var amount = ""
    @State private var merchant = ""
    @State private var accountID = ""
    @State private var categoryID = ""
    @State private var date = Date()
    @State private var failure: String?
    @FocusState private var focused: Bool

    private var value: Decimal? { PhoneAmount.parse(amount, purchase: true) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Amount (USD)", text: $amount).keyboardType(.decimalPad)
                        .focused($focused).font(.title.monospacedDigit())
                    TextField("Merchant", text: $merchant)
                    if !amount.isEmpty && value == nil {
                        Text("Enter a positive amount with up to two decimal places.").font(.subheadline)
                    }
                }
                Section {
                    Picker("Account", selection: $accountID) {
                        Text("Choose").tag("")
                        ForEach(session.purchaseAccounts) { Text($0.name).tag($0.id) }
                    }
                    DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                    Picker("Category", selection: $categoryID) {
                        Text("Review later").tag("")
                        ForEach(session.state.spendingCategories) { Text($0.name).tag($0.id) }
                    }
                } footer: {
                    Text("Adds one posted purchase on this iPhone. Skip it if you’ll import the same purchase from a statement.").foregroundStyle(PhoneStyle.muted)
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .phonePage().navigationTitle("Add purchase")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let value else { return }
                        do {
                            let day = FinanceDate.localDay(date)
                            try session.addPurchase(amount: value, merchant: merchant, day: day, accountID: accountID,
                                                    categoryID: categoryID, token: token)
                            saved(FinanceDate.month(day))
                            dismiss()
                        } catch { failure = error.localizedDescription; focused = false }
                    }.disabled(value == nil || accountID.isEmpty || merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if session.purchaseAccounts.contains(where: { $0.id == suggestedAccount }) { accountID = suggestedAccount }
                else if session.purchaseAccounts.count == 1 { accountID = session.purchaseAccounts[0].id }
                focused = true
            }
        }
    }
}
