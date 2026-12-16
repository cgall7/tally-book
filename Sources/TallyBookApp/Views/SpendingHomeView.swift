import SwiftUI
import FinanceCore

struct SpendingHomeView: View {
    @EnvironmentObject private var model: AppModel
    @Binding var showAsk: Bool
    @State private var today = FinanceDate.today
    @State private var summary: SpendingHome?
    @State private var loadedKey = ""
    @State private var statementFile: InboxException?
    @State private var editing: Transaction?
    @State private var reviewIndex = 0
    @State private var sheet: Presentation?
    @State private var afterSheet: (() -> Void)?
    @State private var receipt: Receipt?

    private struct Receipt {
        let change: String
        let month: String
        let message: String
    }
    private struct Presentation: Identifiable {
        enum Page { case review(SpendingReview), coverage, comparison, target }
        let id = UUID()
        let page: Page
        let home: SpendingHome
        let state: FinanceState
        let key: String
        let storeID: ObjectIdentifier
    }

    private var month: String { model.spendingMonth ?? FinanceDate.month(today) }
    private var currentMonth: String { FinanceDate.month(today) }
    private var key: String {
        "\(model.activeEnvironment?.id ?? ""):\(model.currentStore?.document.revision ?? -1):\(today):\(month)"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let home = summary, let state = model.state, loadedKey == key {
                    if !model.inboxExceptions.isEmpty {
                        DisclosureGroup("Statement files needing attention (\(model.inboxExceptions.count))") {
                            ForEach(model.inboxExceptions) { item in
                                VStack(alignment: .leading) {
                                    Text(item.file.lastPathComponent).font(.headline)
                                    Text(item.reason)
                                    Text(state.accounts.first { $0.id == item.accountID && !$0.isArchived }?.name ?? "Choose destination during review")
                                    if item.fingerprint != nil {
                                        Button("Review file") { statementFile = item }
                                    } else {
                                        Text("Check the folder again after correcting the file.")
                                    }
                                }.font(.caption)
                            }
                        }
                    }
                    HStack(alignment: .top, spacing: 24) {
                        VStack(alignment: .leading, spacing: 22) {
                            HomeMonthPicker(month: Binding(get: { month }, set: {
                                model.spendingMonth = $0 >= currentMonth ? nil : $0
                            }), latest: currentMonth)
                            amount(home)
                            if let receipt, receipt.change == model.recentChanges.first?.id, receipt.month == month {
                                confirmation(receipt)
                            }
                            if !home.review.isEmpty {
                                reviewRow(home, state: state)
                            }
                            if model.hasActiveAccounts {
                                target(home, state: state)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        if home.slices.isEmpty {
                            firstSteps(home)
                        } else {
                            CategoryList(home: home).id(home.month)
                        }
                    }
                    Divider()
                    quickActions
                    if model.activeEnvironment?.isDemo == false { BackupStatusView(showCurrentStatus: false) }
                } else {
                    ProgressView("Reading your book…").frame(maxWidth: .infinity, minHeight: 260)
                }
            }
            .frame(maxWidth: 1080, alignment: .leading)
            .padding(.horizontal, 24).padding(.vertical, 34).frame(maxWidth: .infinity)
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
        .sheet(item: $sheet, onDismiss: {
            let action = afterSheet
            afterSheet = nil
            action?()
        }) { context in panel(context) }
        .sheet(item: $statementFile) { ImportWizard(inboxException: $0) }
        .sheet(item: $editing) { TransactionEditor(transaction: $0) }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in today = FinanceDate.today }
        .onChange(of: month) { reviewIndex = 0; sheet = nil; afterSheet = nil; receipt = nil }
    }

    private func amount(_ home: SpendingHome) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { present(.coverage, home) } label: {
                HStack(spacing: 7) {
                    Text("Posted spending · \(home.range)").font(.system(size: 15, weight: .medium))
                    Image(systemName: "info.circle")
                }.foregroundStyle(TallyBookTheme.secondary).contentShape(Rectangle())
            }.buttonStyle(.plain).help("See account activity and statement dates")
            if let total = home.total {
                Button { model.openTransactions(home.filter()) } label: {
                    HStack(spacing: 12) {
                        Text(home.money(total)).font(.system(size: 64, weight: .medium, design: .rounded))
                            .tracking(-2).monospacedDigit().lineLimit(1).minimumScaleFactor(0.34)
                        Image(systemName: "chevron.right").font(.system(size: 15, weight: .medium))
                            .foregroundStyle(TallyBookTheme.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Net spending, \(home.money(total))")
                    .accessibilityHint("Show \(home.purchaseLabel)").help("See posted purchases and refunds")
            } else if !home.missingCurrencies.isEmpty {
                Text("Exchange rate needed").font(.title)
                Text("Add a dated rate for \(home.missingCurrencies.joined(separator: ", ")) to see the full total.")
                Button("Open exchange rates") { model.openSettings(.currency) }.buttonStyle(.link)
            } else {
                Text("No spending recorded").font(.system(size: 29, weight: .medium, design: .serif))
                if let date = home.latestExpense, FinanceDate.month(date) != home.month {
                    Button("Go to \(BookDate.monthLabel(date))") { model.spendingMonth = FinanceDate.month(date) }
                        .buttonStyle(.link)
                }
            }
            if let text = home.comparisonText, let comparison = home.comparison {
                Button { present(.comparison, home) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: comparison.change == 0 ? "equal" : comparison.change < 0 ? "arrow.down.right" : "arrow.up.right")
                        Text(text)
                        Image(systemName: "chevron.right").font(.caption)
                    }.font(.system(size: 15, weight: .medium)).foregroundStyle(TallyBookTheme.forest)
                        .frame(minHeight: 30).contentShape(Rectangle())
                }.buttonStyle(.plain).help("See changes by category")
            } else if !home.sources.isEmpty {
                Button { present(.coverage, home) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "doc.text.magnifyingglass")
                        Text(home.coveragePrompt).lineLimit(2).multilineTextAlignment(.leading)
                        Image(systemName: "chevron.right").font(.caption)
                    }.font(.system(size: 14, weight: .medium)).foregroundStyle(TallyBookTheme.forest)
                        .frame(minHeight: 30).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Check statement periods and the latest posted entries")
            }
        }
    }

    private func firstSteps(_ home: SpendingHome) -> some View {
        TallyBookCard(padding: 26) {
            VStack(alignment: .leading, spacing: 16) {
                Text(home.postedCount > 0 ? "Recorded purchases" : "Where it went")
                    .font(.system(size: 25, weight: .medium, design: .serif))
                if home.postedCount > 0 {
                    Button(home.purchaseLabel) { model.openTransactions(home.filter()) }.buttonStyle(.link)
                } else if home.isCovered {
                    Text("No posted purchases or refunds for \(home.range).")
                } else {
                    Text("Add a purchase or import a statement to see spending by category.")
                        .foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                }
                if model.hasActiveAccounts {
                    HStack(spacing: 14) {
                        Button("Add transaction") { model.showingTransaction = true }.buttonStyle(TallyBookButtonStyle(prominent: true))
                        Button("Import statement") { model.showingImport = true }.buttonStyle(TallyBookButtonStyle())
                    }
                } else {
                    Button("Manage accounts") { model.selectedPage = "Accounts" }.buttonStyle(.link)
                }
                if home.pendingCount > 0 { PendingButton(home: home) }
            }
        }
    }

    private func reviewRow(_ home: SpendingHome, state: FinanceState) -> some View {
        let row = home.review[min(reviewIndex, home.review.count - 1)]
        let account = state.accounts.first { $0.id == row.accountID }
        let label = home.review.count > 1 ? "Needs a category · \(home.review.count) left" : "Needs a category"
        return Button {
            guard let environment = model.activeEnvironment else { return }
            present(.review(.init(entry: row, state: state, environmentID: environment.id)), home)
        } label: {
            TallyBookCard(padding: 19) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(label).font(.system(size: 14, weight: .semibold)).foregroundStyle(TallyBookTheme.ochre)
                    HStack(spacing: 12) {
                        Image(systemName: row.amount < 0 ? "arrow.uturn.left" : "storefront")
                            .font(.system(size: 16)).foregroundStyle(TallyBookTheme.ochre)
                            .frame(width: 38, height: 38).background(TallyBookTheme.raised, in: Circle())
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.merchant).font(.system(size: 16, weight: .semibold)).lineLimit(2)
                            Text("\(BookDate.label(row.date, year: false)) · \(account?.name ?? "Account")")
                                .foregroundStyle(TallyBookTheme.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                        Text(tallyMoney(row.amount, currency: account?.currency ?? state.currency, decimals: 2))
                            .font(.system(size: 16, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
                            .layoutPriority(1)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(TallyBookTheme.secondary)
                    }
                    if home.total != nil {
                        Text("Already included in your total.").font(.callout).foregroundStyle(TallyBookTheme.secondary)
                    }
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help("Choose a category for " + row.merchant)
            .accessibilityHint("Choose category")
    }

    @ViewBuilder private func target(_ home: SpendingHome, state: FinanceState) -> some View {
        if let plan = state.everydayBudgets.first(where: { $0.month == home.month }) {
            Button { present(.target, home) } label: {
                TallyBookCard(padding: 18) { EverydaySummary(home: home, target: plan) }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("Edit monthly target and categories")
        } else {
            Button { present(.target, home) } label: {
                Label("Set an everyday budget", systemImage: "plus.circle")
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(TallyBookTheme.forest)
                    .frame(minHeight: 30).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Choose a target and categories just for this month")
        }
    }

    private func confirmation(_ item: Receipt) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle")
            Text(item.message).lineLimit(3)
            Spacer()
            Button("Undo") {
                guard model.recentChanges.first?.id == item.change else { return }
                model.undoLastChange()
                if model.error == nil { receipt = nil; model.notice = nil }
            }.buttonStyle(.plain).fontWeight(.semibold)
        }.padding(14).foregroundStyle(TallyBookTheme.forest)
            .background(TallyBookTheme.mint, in: RoundedRectangle(cornerRadius: 12))
    }

    private var quickActions: some View {
        HStack(spacing: 22) {
            if model.hasActiveAccounts, summary?.slices.isEmpty == false {
                Button { model.showingImport = true } label: { Label("Import statement", systemImage: "arrow.down.doc") }
            }
            if model.inboxPath != nil {
                Button("Check statement folder") { model.checkInbox() }
            } else {
                Button("Statement inbox") { model.openSettings(.statements) }
            }
            Spacer()
            if model.hasActiveAccounts {
                Button { showAsk.toggle() } label: {
                    Label(showAsk ? "Close Ask" : "Ask Tally Book", systemImage: "bubble.left")
                }.keyboardShortcut("j", modifiers: .command)
            }
        }
        .font(.system(size: 13, weight: .medium)).foregroundStyle(TallyBookTheme.forest)
        .buttonStyle(.plain).padding(.horizontal, 5).padding(.vertical, 3)
    }

    private func present(_ page: Presentation.Page, _ home: SpendingHome) {
        guard let store = model.currentStore, loadedKey == key else { return }
        sheet = Presentation(page: page, home: home, state: store.document.state, key: key, storeID: ObjectIdentifier(store))
    }

    private func finish(_ context: Presentation, action: @escaping () -> Void) {
        afterSheet = {
            guard let store = model.currentStore, ObjectIdentifier(store) == context.storeID, key == context.key else { return }
            action()
        }
        sheet = nil
    }

    @ViewBuilder private func panel(_ context: Presentation) -> some View {
        let home = context.home
        switch context.page {
        case let .review(review):
            PurchaseReviewPanel(review: review, snapshot: context.state, included: home.total != nil, edit: {
                finish(context) { editing = review.entry }
            }, skip: home.review.count > 1 ? {
                finish(context) { reviewIndex = (reviewIndex + 1) % home.review.count }
            } : nil) { category, remember in
                let name = review.entry.merchant
                try commit(context, label: "Categorize \(name)", message: "\(name) · \(category.name)" + (remember ? " · Remembered" : "")) { state in
                    try review.apply(category: category, remember: remember, in: &state, environmentID: model.activeEnvironment?.id)
                }
                reviewIndex = 0
            }
        case .coverage:
            AccountActivityPanel(home: home, snapshot: context.state, importFile: {
                finish(context) { model.showingImport = true }
            }) { statement in
                try commit(context, label: "Match statement", message: "\(statement.account.name) · Statement matched") {
                    try statement.record(in: &$0)
                }
            }
        case .comparison:
            SpendingComparisonPanel(home: home) { row, older in
                finish(context) { model.openTransactions(home.filter(for: row, previous: older)) }
            }
        case .target:
            EverydayBudgetPanel(home: home, snapshot: context.state) { proposed in
                let original = context.state.everydayBudgets.first { $0.month == home.month }
                let message = proposed == nil ? "Everyday budget removed" : "Everyday budget saved"
                try commit(context, label: message, message: message) {
                    try EverydayBudget.replace(original, with: proposed, month: home.month, in: &$0)
                }
            }
        }
    }

    private func commit(_ context: Presentation, label: String, message: String,
                        change: (inout FinanceState) throws -> Void) throws {
        guard let store = model.currentStore, ObjectIdentifier(store) == context.storeID, key == context.key else {
            throw FinanceError.invalid("Your book changed. Reopen this month to see the latest entries.")
        }
        let result = try store.mutate(label: label, change)
        model.refresh()
        model.notice = nil
        receipt = Receipt(change: result.changeID, month: context.home.month, message: message)
    }
}

private struct CategoryList: View {
    @EnvironmentObject private var model: AppModel
    let home: SpendingHome
    @State private var expanded = false
    @State private var hover: String?
    @FocusState private var focus: String?
    private var active: String? { hover ?? focus }

    var body: some View {
        let bands = expanded ? home.bands(limit: home.slices.count) : home.bands()
        TallyBookCard(padding: 25) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Where it went").font(.system(size: 26, weight: .medium, design: .serif))
                    .tracking(-0.5).accessibilityAddTraits(.isHeader).padding(.bottom, 12)
                if home.canChart { bar(bands).padding(.bottom, 6) }
                ForEach(bands) { band in
                    row(band)
                    Divider()
                }
                HStack {
                    Button { model.openTransactions(home.filter()) } label: {
                        HStack { Text(home.purchaseLabel); Image(systemName: "arrow.right") }
                    }.buttonStyle(.plain).foregroundStyle(TallyBookTheme.forest).fontWeight(.medium)
                    Spacer(minLength: 6)
                    if home.pendingCount > 0 { PendingButton(home: home) }
                }.padding(.top, 16)
                if home.slices.count > 5 {
                    Button(expanded ? "Show fewer" : "All \(home.slices.count) categories") {
                        hover = nil; expanded.toggle()
                    }.buttonStyle(.link).padding(.top, 12)
                }
                Text("Refunds reduce spending. Transfers and card payments are excluded.")
                    .font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 12)
            }
        }
    }

    private func open(_ band: SpendingHome.Band) {
        if band.slices.count > 1 { hover = nil; expanded = true }
        else { model.openTransactions(home.filter(for: band.slices.first)) }
    }

    private func bar(_ bands: [SpendingHome.Band]) -> some View {
        let positive = bands.filter { $0.amount > 0 }
        let total = home.total ?? 1
        return GeometryReader { box in
            let gap = min(2, box.size.width / CGFloat(max(1, positive.count * 2)))
            let space = box.size.width - gap * CGFloat(positive.count - 1)
            HStack(spacing: gap) {
                ForEach(positive) { band in
                    Button { open(band) } label: {
                        TallyBookTheme.color(band.tone)
                            .opacity(active == nil || active == band.id ? 1 : 0.32)
                            .frame(width: max(0, space * CGFloat(tallyNumber(band.amount / total))), height: 13)
                            .padding(.vertical, 7).contentShape(Rectangle())
                    }.buttonStyle(.plain).focusable(false)
                        .onHover { hovering($0, id: band.id) }
                        .help("\(band.name) · \(home.money(band.amount))")
                }
            }.mask(Capsule().frame(height: 13))
        }.frame(height: 27).accessibilityHidden(true)
    }

    private func row(_ band: SpendingHome.Band) -> some View {
        Button { open(band) } label: {
            HStack(spacing: 10) {
                CategoryDot(color: TallyBookTheme.color(band.tone))
                Text(band.name).lineLimit(2)
                Spacer(minLength: 2)
                Text(home.money(band.amount)).monospacedDigit().fontWeight(.medium)
                    .lineLimit(1).minimumScaleFactor(0.55).layoutPriority(1)
                Image(systemName: band.slices.count > 1 ? "chevron.down" : "chevron.right")
                    .font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
            }.font(.system(size: 15)).frame(minHeight: 49).padding(.horizontal, 6)
                .background(active == band.id ? TallyBookTheme.mint : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).focused($focus, equals: band.id).onHover { hovering($0, id: band.id) }
            .accessibilityLabel("\(band.name), \(home.money(band.amount))")
            .accessibilityHint(band.slices.count > 1 ? "Show all categories" : "See transactions")
            .help(band.slices.count > 1 ? "Show all categories" : "See " + band.name + " transactions")
    }

    private func hovering(_ inside: Bool, id: String) {
        if inside { hover = id } else if hover == id { hover = nil }
    }
}

private struct PendingButton: View {
    @EnvironmentObject private var model: AppModel
    let home: SpendingHome
    var body: some View {
        Button { model.openTransactions(home.filter(pending: true)) } label: {
            Label("\(home.pendingCount) pending · excluded", systemImage: "clock")
        }.buttonStyle(.plain).foregroundStyle(TallyBookTheme.secondary).font(.callout)
    }
}
