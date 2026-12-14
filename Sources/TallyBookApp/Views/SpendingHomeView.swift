import SwiftUI
import FinanceCore

struct SpendingHomeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Binding var showAsk: Bool
    @State private var today = FinanceDate.today
    @State private var summary: SpendingHome?
    @State private var loadedKey = ""
    @State private var sources = false
    @State private var weekly = false
    @State private var editing: Transaction?
    @State private var reviewIndex = 0

    private var month: String { model.spendingMonth ?? FinanceDate.month(today) }
    private var currentMonth: String { FinanceDate.month(today) }
    private var key: String {
        "\(model.activeEnvironment?.id ?? ""):\(model.currentStore?.document.revision ?? -1):\(today):\(month)"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                heading
                if let home = summary, let state = model.state, let environment = model.activeEnvironment,
                   loadedKey == key {
                    if !model.inboxExceptions.isEmpty && !weekly {
                        Button {
                            weekly = true
                        } label: {
                            Label("Review \(model.inboxExceptions.count) statement \(model.inboxExceptions.count == 1 ? "file" : "files") below", systemImage: "tray.full")
                        }.buttonStyle(.link)
                    }
                    SpendingTotalCard(home: home, latest: { model.spendingMonth = $0 }, sources: $sources)
                        .id(home.month)
                    if !home.review.isEmpty {
                        let index = min(reviewIndex, home.review.count - 1)
                        let entry = home.review[index]
                        PurchaseReviewCard(review: SpendingReview(entry: entry, state: state, environmentID: environment.id),
                                           count: home.review.count, included: home.total != nil,
                                           next: { reviewIndex = (index + 1) % home.review.count },
                                           edit: { editing = entry })
                            .id(entry.id + ":" + String(entry.revision))
                    }
                    quickActions(home)
                    if weekly {
                        WeeklyReviewView(embedded: true)
                    }
                    if !environment.isDemo { BackupStatusView(showCurrentStatus: false) }
                } else {
                    ProgressView("Reading your book…").frame(maxWidth: .infinity, minHeight: 260)
                }
            }
            .frame(maxWidth: 1050, alignment: .leading)
            .padding(.horizontal, 48).padding(.vertical, 26)
            .frame(maxWidth: .infinity)
        }
        .task(id: key) {
            guard let state = model.state else { return }
            let requested = key, month = month, day = today
            let result = await Task.detached(priority: .userInitiated) {
                SpendingHome(state: state, month: month, today: day)
            }.value
            guard !Task.isCancelled, requested == key else { return }
            summary = result
            loadedKey = requested
        }
        .sheet(item: $editing) { TransactionEditor(transaction: $0) }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in today = FinanceDate.today }
        .onChange(of: month) { _, _ in reviewIndex = 0; sources = false }
    }

    private var heading: some View {
        HStack(spacing: 12) {
            Text("Spending").font(.system(size: 34, weight: .medium, design: .serif)).tracking(-0.9)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if month != currentMonth {
                Button("This month") { model.spendingMonth = nil }.buttonStyle(.link)
            }
            MonthNavigator(title: "Spending month", month: Binding(get: { month }, set: {
                model.spendingMonth = $0 >= currentMonth ? nil : $0
            }), latest: currentMonth, showReset: false)
            if model.hasActiveAccounts {
                Divider().frame(height: 22)
                Button { model.showingImport = true } label: {
                    Label("Import statement", systemImage: "arrow.down.doc")
                }.buttonStyle(TallyBookButtonStyle())
            }
        }
    }

    private func quickActions(_ home: SpendingHome) -> some View {
        HStack(spacing: 22) {
            Button {
                withAnimation(reducedMotion ? nil : .easeInOut(duration: 0.18)) { weekly.toggle() }
            } label: {
                Label(weekly ? "Hide weekly review" : "Weekly review", systemImage: weekly ? "chevron.up" : "checklist")
            }
            if home.pendingCount > 0 {
                Button("\(home.pendingCount) pending · excluded") { model.openTransactions(home.filter(pending: true)) }
            }
            if model.inboxPath != nil {
                Button("Check statement folder") { model.checkInbox(); weekly = true }
            } else {
                Button("Statement inbox") { model.openSettings(.statements) }
            }
            Spacer()
            if model.hasActiveAccounts {
                Button {
                    showAsk.toggle()
                } label: {
                    Label(showAsk ? "Close Ask" : "Ask Tally Book", systemImage: "bubble.left")
                }.keyboardShortcut("j", modifiers: .command)
            }
        }
        .font(.system(size: 13, weight: .medium)).foregroundStyle(TallyBookTheme.forest)
        .buttonStyle(.plain).padding(.horizontal, 5).padding(.vertical, 3)
    }
}

private struct SpendingTotalCard: View {
    @EnvironmentObject private var model: AppModel
    let home: SpendingHome
    let latest: (String) -> Void
    @Binding var sources: Bool
    @State private var expanded = false

    var body: some View {
        TallyBookCard(padding: 28) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow(text: "Net spending  ·  \(home.range)", color: TallyBookTheme.forest)
                        if let amount = home.total {
                            Text(home.money(amount)).font(.system(size: 63, weight: .medium, design: .rounded))
                                .tracking(-2).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
                                .accessibilityLabel("Net spending \(home.money(amount))")
                            if let comparison = home.comparisonText {
                                Text(comparison).font(.system(size: 15, weight: .medium)).foregroundStyle(TallyBookTheme.forest)
                            }
                        } else if !home.missingCurrencies.isEmpty {
                            Text("Exchange rate needed").font(.title)
                            Text("Add a dated rate for \(home.missingCurrencies.joined(separator: ", ")) to see the full total.")
                            Button("Open exchange rates") { model.openSettings(.currency) }.buttonStyle(.link)
                        } else {
                            noActivity
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 14) {
                        if home.postedCount > 0 {
                            Button { model.openTransactions(home.filter()) } label: {
                                HStack { Text("See transactions"); Image(systemName: "arrow.right") }
                            }.buttonStyle(.plain).foregroundStyle(TallyBookTheme.forest).font(.system(size: 14, weight: .semibold))
                        }
                        Button {
                            sources.toggle()
                        } label: {
                            Label(sourceTitle, systemImage: home.isCovered ? "checkmark.seal" : "info.circle")
                        }
                        .foregroundStyle(TallyBookTheme.secondary).buttonStyle(.plain)
                        .help("See account coverage and statement dates")
                        .popover(isPresented: $sources, arrowEdge: .bottom) { sourceDetails }
                    }
                }
                if !home.slices.isEmpty {
                    categories.padding(.top, 24)
                    HStack {
                        Text("Posted purchases minus refunds. Transfers and card payments are excluded.")
                            .font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary)
                        Spacer()
                        if home.slices.count > 5 {
                            Button(expanded ? "Show fewer" : "All \(home.slices.count) categories") { expanded.toggle() }
                                .buttonStyle(.link)
                        }
                    }.padding(.top, 18)
                }
            }
        }
    }

    private var sourceTitle: String {
        if home.isCovered { return "Statements matched" }
        if let day = home.latestPosting { return "Latest entry \(BookDate.label(day)) · Partial records" }
        return "Check account history"
    }

    private var sourceDetails: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                Text("Accounts on file").font(.title2.weight(.medium))
                Text(home.range).font(.headline)
                Text("A recent transaction doesn’t confirm a whole month. Tally Book compares spending only when statements cover both periods.")
                    .foregroundStyle(TallyBookTheme.secondary)
                ForEach(home.sources) { source in
                    Divider()
                    VStack(alignment: .leading, spacing: 5) {
                        Text(source.account.name).font(.headline)
                        Text(source.latestPosting.map { "Latest posted entry · " + BookDate.label($0) } ?? "No posted entry through this period")
                        if let day = source.latestImport { Text("Last import · \(BookDate.label(day))") }
                        Text(source.covered ? "Statement matched" : "Statement coverage incomplete")
                            .foregroundStyle(source.covered ? TallyBookTheme.forest : TallyBookTheme.ochre)
                    }
                }
                Button("Open accounts") { sources = false; model.selectedPage = "Accounts" }
                    .buttonStyle(TallyBookButtonStyle())
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }.frame(width: 360, height: 380).background(TallyBookTheme.surface).foregroundStyle(TallyBookTheme.ink)
    }

    private var noActivity: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("No spending recorded").font(.system(size: 27, weight: .medium, design: .serif))
            if let date = home.latestExpense {
                Button("Go to \(BookDate.monthLabel(date))") { latest(FinanceDate.month(date)) }
                    .buttonStyle(.link)
            } else if model.hasActiveAccounts {
                Text("Add a purchase or import a statement to see where your money goes.")
                Button("Add transaction") { model.showingTransaction = true }.buttonStyle(TallyBookButtonStyle(prominent: true))
            } else {
                Button("Manage accounts") { model.selectedPage = "Accounts" }.buttonStyle(.link)
            }
        }.padding(.top, 12)
    }

    private var categories: some View {
        let bands = home.bands(limit: expanded ? home.slices.count : 5)
        return VStack(alignment: .leading, spacing: 17) {
            if home.canChart, let total = home.total {
                GeometryReader { box in
                    let positive = bands.filter { $0.amount > 0 }
                    let gaps = min(3.0, box.size.width / CGFloat(positive.count * 2))
                    let space = box.size.width - gaps * CGFloat(positive.count - 1)
                    HStack(spacing: gaps) {
                        ForEach(positive) { band in
                            Rectangle().fill(color(band))
                                .frame(width: max(0, space * CGFloat((band.amount / total).doubleValue)))
                        }
                    }.clipShape(RoundedRectangle(cornerRadius: 5))
                }.frame(height: 13).accessibilityHidden(true)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12),
                                    count: min(5, bands.count)), alignment: .leading, spacing: 18) {
                ForEach(bands) { band in
                    Button {
                        if band.slices.count > 1 { expanded = true }
                        else { model.openTransactions(home.filter(for: band.slices.first)) }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 7) {
                                Circle().fill(color(band)).frame(width: 10, height: 10)
                                Text(band.name).lineLimit(2).foregroundStyle(TallyBookTheme.secondary)
                            }
                            Text(home.money(band.amount))
                                .font(.system(size: 20, weight: .medium)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.6).padding(.leading, 17)
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .accessibilityLabel("\(band.name), \(home.money(band.amount))")
                    .accessibilityHint(band.slices.count > 1 ? "Show all categories" : "See transactions")
                    .help(band.slices.count > 1 ? "Show all categories" : "See " + band.name + " transactions")
                }
            }
        }
    }

    private func color(_ band: SpendingHome.Band) -> Color {
        if band.id == "uncategorized" { return TallyBookTheme.ochre }
        if band.id == "combined" { return TallyBookTheme.secondary }
        let colors = TallyBookTheme.palette.filter { $0 != TallyBookTheme.ochre }
        return colors[(home.slices.firstIndex { $0.id == band.id } ?? 0) % colors.count]
    }
}

private struct PurchaseReviewCard: View {
    @EnvironmentObject private var model: AppModel
    let review: SpendingReview
    let count: Int
    let included: Bool
    let next: () -> Void
    let edit: () -> Void
    @State private var choosing = false
    @State private var category: FinanceCore.Category?
    @State private var remember = false
    @State private var pendingRule: CategorizationRule?
    @State private var hasDraft = false

    private var entry: Transaction { review.entry }
    private var title: String {
        count == 1 ? (entry.amount < 0 ? "One refund needs a category" : "One purchase needs a category") :
            "\(count) entries need a category"
    }
    private var applyLabel: String {
        if let rule = review.existingRule, rule.categoryID != category?.id,
           let state = model.state {
            return "Replace \(FinanceEngine.categoryName(rule.categoryID, in: state)) for future purchases here"
        }
        return "Remember for future imports"
    }

    var body: some View {
        let account = model.state?.accounts.first { $0.id == entry.accountID }
        return TallyBookCard(padding: 26) {
            VStack(alignment: .leading, spacing: 19) {
                HStack {
                    Text(title).font(.system(size: 24, weight: .medium, design: .serif)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if included {
                        Text("Already included in your total").foregroundStyle(TallyBookTheme.secondary)
                    }
                }
                HStack(spacing: 13) {
                    Image(systemName: entry.amount < 0 ? "arrow.uturn.left" : "storefront")
                        .font(.system(size: 18)).foregroundStyle(TallyBookTheme.ochre)
                        .frame(width: 42, height: 42).background(TallyBookTheme.raised, in: Circle())
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.merchant).font(.system(size: 17, weight: .semibold)).lineLimit(2).textSelection(.enabled)
                        Text("\(BookDate.label(entry.date)) · \(account?.name ?? "Account")")
                            .foregroundStyle(TallyBookTheme.secondary)
                    }
                    Spacer()
                    Button("Edit") { edit() }.buttonStyle(.link)
                    Text(tallyMoney(entry.amount, currency: account?.currency ?? "USD", decimals: 2))
                        .font(.system(size: 20, weight: .medium)).monospacedDigit()
                }
                HStack(spacing: 16) {
                    Button { choosing = true } label: {
                        HStack {
                            Text(category?.name ?? "Choose category").lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                        }.padding(.horizontal, 14).frame(width: 210, height: 36)
                        .background(TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(TallyBookTheme.line))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $choosing) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(model.state?.spendingCategories ?? []) { choice in
                                    Button {
                                        category = choice
                                        pendingRule = review.existingRule
                                        hasDraft = true
                                        choosing = false
                                    } label: {
                                        HStack {
                                            Image(systemName: choice.icon).frame(width: 22).foregroundStyle(TallyBookTheme.forest)
                                            Text(choice.name)
                                            Spacer()
                                            if category?.id == choice.id { Image(systemName: "checkmark") }
                                        }.padding(8).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                                Divider()
                                Button("Manage categories…") { choosing = false; model.openSettings(.rules) }
                                    .buttonStyle(.link).padding(8)
                            }.padding(10)
                        }.frame(width: 248, height: 355).background(TallyBookTheme.surface).foregroundStyle(TallyBookTheme.ink)
                    }
                    .accessibilityLabel("Choose category for " + entry.merchant)
                    if review.canRemember {
                        Toggle(applyLabel, isOn: $remember)
                            .toggleStyle(.checkbox)
                            .onChange(of: remember) { _, enabled in
                                if enabled && !hasDraft { pendingRule = review.existingRule; hasDraft = true }
                            }
                            .help("Matches the entire merchant name on new purchases with no assigned category.")
                    }
                    Spacer()
                    if count > 1 { Button("Next") { next() }.buttonStyle(.link) }
                    Button(count > 1 ? "Save & continue" : "Save") { save() }
                        .buttonStyle(TallyBookButtonStyle(prominent: true)).disabled(category == nil)
                        .keyboardShortcut(.return, modifiers: .command)
                }
                if remember {
                    Text("Only purchases with this full merchant name match, ignoring case and extra spaces. A recognized statement category takes priority.")
                        .font(.callout).foregroundStyle(TallyBookTheme.secondary)
                }
            }
        }
    }

    private func save() {
        guard let category else { return }
        model.mutate(label: remember ? "Categorize purchase and remember merchant" : "Categorize purchase") { state in
            if remember && pendingRule != review.existingRule {
                throw FinanceError.invalid("The merchant rule changed. Choose the category again.")
            }
            try review.apply(category: category, remember: remember, in: &state, environmentID: model.activeEnvironment?.id)
        }
        if model.error == nil {
            model.notice = "Saved to \(category.name)" + (remember ? " · Merchant remembered" : "") + " · ⌘Z to undo"
        }
    }
}
