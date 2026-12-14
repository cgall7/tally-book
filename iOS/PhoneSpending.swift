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
    var label: String { slice?.name ?? (pending ? "Pending purchases" : "Posted purchases") }
    func includes(_ row: FinanceCore.Transaction) -> Bool {
        guard row.kind == .expense, row.status == (pending ? .pending : .posted),
              (query.startDate...query.endDate).contains(row.date) else { return false }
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
    @State private var sourcesOpen = false
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize = 48
    private let heading = Font.system(.title2, design: .serif, weight: .medium)

    var body: some View {
        let home = SpendingHome(state: session.state, month: month)
        ScrollView {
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
                    if let row = home.review.first {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(home.review.count == 1 ? "Needs a category" : "Needs a category · 1 of \(home.review.count)").font(heading).accessibilityAddTraits(.isHeader)
                            Button { selection = ReviewSelection(row, session) } label: {
                                PhoneRow(row: row, compact: true)
                            }.buttonStyle(.plain).accessibilityIdentifier("home.review")
                                .accessibilityHint("Choose category")
                            if home.total != nil { Text("Already included in your total.").font(.subheadline).foregroundStyle(PhoneStyle.muted) }
                            if home.review.count > 1 {
                                Button("Review all \(home.review.count)") {
                                    show(home, slice: home.slices.first { $0.category == nil })
                                }
                            }
                        }.paper()
                    } else if home.postedCount > 0 {
                        Label("All posted purchases categorized", systemImage: "checkmark.circle")
                            .font(.subheadline.weight(.medium)).foregroundStyle(PhoneStyle.accent)
                    }
                    if !home.slices.isEmpty { breakdown(home) }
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
        .background(PhoneStyle.page).foregroundStyle(PhoneStyle.ink)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $selection) { PurchaseEditor(selection: $0) }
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
                if let comparison = home.comparison {
                    let delta = abs(comparison.change).formatted(.currency(code: home.currency))
                    let phrase = comparison.change == 0 ? "Same as" : "\(delta) \(comparison.change < 0 ? "less" : "more") than"
                    Text("\(phrase) \(BookDate.rangeLabel(comparison.start, comparison.end))").font(.subheadline)
                } else if !home.isCovered {
                    Text("Recorded so far · Coverage incomplete").foregroundStyle(PhoneStyle.muted).font(.subheadline)
                }
                if home.canChart {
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

    private func evidence(_ home: SpendingHome) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            DisclosureGroup("Account activity", isExpanded: $sourcesOpen) {
                ForEach(home.sources) { source in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(source.account.name).font(.headline)
                        Text(source.latestImport.map { "Last import \(BookDate.label($0))" } ?? "No recorded import")
                        Text(source.latestPosting.map { "Last posting through this period \(BookDate.label($0))" } ?? "No postings through this period")
                        Text(source.covered ? "Period verified" : "Coverage incomplete")
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                }
            }.frame(minHeight: 44)
            Text("Transfers, including card payments, are excluded. Refunds reduce spending.")
            if home.total != nil {
                Button("Import a statement", action: openAccounts).frame(minHeight: 44)
            }
        }.font(.subheadline).foregroundStyle(PhoneStyle.muted).padding(.horizontal, 6)
    }
}

private struct ReviewSelection: Identifiable {
    let review: SpendingReview
    let token: UUID
    let id = UUID()

    @MainActor init(_ row: FinanceCore.Transaction, _ session: MobileSession) {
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

    var body: some View {
        let account = session.state.accounts.first { $0.id == row.accountID }
        let currency = account?.currency ?? session.state.currency
        let amount = Text(compact ? row.amount : row.signedAmount, format: .currency(code: currency))
            .font(.body.weight(.semibold)).monospacedDigit()
        let info = VStack(alignment: .leading, spacing: 4) {
            Text(row.merchant).font(.headline)
            Text("\(BookDate.label(row.date, year: !compact)) · \(account?.name ?? "Account")")
                .font(.subheadline).foregroundStyle(PhoneStyle.muted)
            if !compact {
                Text(description).font(.subheadline).foregroundStyle(PhoneStyle.accent)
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
            Section {
                PhoneHeading(title: "Transactions")
                if let filter {
                    Text("\(filter.label) · \(BookDate.monthLabel(filter.month))").font(.headline)
                    Button("Clear filter") { self.filter = nil }
                }
                Text("\(matches.count) \(matches.count == 1 ? "match" : "matches")")
                    .font(.subheadline).foregroundStyle(PhoneStyle.muted)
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
                    } else { PhoneRow(row: row, editable: false) }
                }
            }.listRowBackground(PhoneStyle.card)
        }
        .phonePage()
        .searchable(text: $search, prompt: "Merchant or date")
        .onChange(of: filter?.query.id) { search = "" }
        .sheet(item: $selection) { PurchaseEditor(selection: $0) }
    }
}

private struct PurchaseEditor: View {
    @EnvironmentObject private var session: MobileSession
    @Environment(\.dismiss) private var dismiss
    let selection: ReviewSelection
    @State private var category: FinanceCore.Category?
    @State private var remember = false
    @State private var failure: String?

    var body: some View {
        let review = selection.review
        NavigationStack {
            Form {
                Section {
                    PhoneRow(row: review.entry, compact: true, editable: false)
                    Picker("Category", selection: Binding<String?>(
                        get: { category?.id },
                        set: { id in category = session.state.spendingCategories.first { $0.id == id } }
                    )) {
                        Text("Choose").tag(nil as String?)
                        ForEach(session.state.spendingCategories) { option in
                            Text(option.name).tag(Optional(option.id))
                        }
                    }.accessibilityIdentifier("review.category")
                }.listRowBackground(PhoneStyle.card)
                if review.canRemember {
                    Section {
                        Toggle("Remember for future imports", isOn: $remember).accessibilityIdentifier("review.remember")
                    } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Match the full name “\(review.entry.merchant)” on future purchases in this phone ledger, ignoring case and extra spaces. A statement category takes priority.").foregroundStyle(PhoneStyle.muted)
                            if let rule = review.existingRule {
                                let previous = FinanceEngine.categoryName(rule.categoryID, in: session.state)
                                if remember, let category {
                                    Text("Change future purchases from \(previous) to \(category.name).").foregroundStyle(PhoneStyle.muted)
                                } else {
                                    Text("Future purchases currently use \(previous).").foregroundStyle(PhoneStyle.muted)
                                }
                            }
                        }
                    }.listRowBackground(PhoneStyle.card)
                }
            }
            .phonePage().navigationTitle("Choose category")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let category else { return }
                        do {
                            try session.categorize(review, category: category, remember: remember, token: selection.token)
                            dismiss()
                        } catch { failure = error.localizedDescription }
                    }.disabled(category == nil || (category?.id == review.entry.categoryID && !remember))
                }
            }
            .onAppear {
                category = session.state.spendingCategories.first { $0.id == review.entry.categoryID }
            }
            .alert("Couldn’t save", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK") { failure = nil }
            } message: { Text(failure ?? "") }
        }
    }
}

struct QuickPurchase: View {
    @EnvironmentObject private var session: MobileSession
    @Environment(\.dismiss) private var dismiss
    let token: UUID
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
                if session.purchaseAccounts.count == 1 { accountID = session.purchaseAccounts[0].id }
                focused = true
            }
        }
    }
}
