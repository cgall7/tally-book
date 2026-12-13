import SwiftUI
import Charts
import FinanceCore

struct OverviewView: View {
    @EnvironmentObject var model: AppModel
    @State private var period = "1Y"
    @State private var selectedDate: Date?
    @State private var breakdown = false
    @State private var editing: Transaction?
    @State private var updatingBalances = false
    @State private var cachedOverview: FinancialOverview?
    @State private var cachedHistory: [HistoryPoint] = []
    @State private var calculatedRevision = ""
    private var analyticsKey: String { (model.activeEnvironment?.id ?? "") + ":" + String(model.currentStore?.document.revision ?? -1) + ":" + tallyToday() }
    private var month: String { String(tallyToday().prefix(7)) }
    var body: some View {
        Group {
        if let state = model.state, let overview = cachedOverview {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 8) {
                            Eyebrow(text: tallyMonthLabel(month))
                            Text("Financial overview").font(.system(size: 30, weight: .medium, design: .serif)).tracking(-0.9)
                                .accessibilityAddTraits(.isHeader)
                        }
                        Spacer()
                        if calculatedRevision != analyticsKey { ProgressView().controlSize(.small) } else { Button("Weekly review →") { model.selectedPage = "Weekly Review" }.buttonStyle(.link) }
                    }
                    if state.transactions.isEmpty {
                        Label("Import a statement or add a transaction above to start tracking spending.", systemImage: "tray.and.arrow.down")
                    }
                    if model.activeEnvironment?.isDemo != true { BackupStatusView(showCurrentStatus: false) }
                    CashOutlookView()
                    if let issue = overview.warnings.first(where: { $0.hasPrefix("Missing ") }) {
                        TallyBookCard {
                            VStack(alignment: .leading, spacing: 10) {
                                SectionHeading(title: "Net worth unavailable")
                                Text(issue).foregroundStyle(TallyBookTheme.coral)
                                HStack(spacing: 16) {
                                    Button("Currency & valuation") { model.openSettings(.currency) }
                                    Button("View accounts") { model.selectedPage = "Accounts" }
                                }.buttonStyle(.link)
                            }
                        }
                    } else if state.accounts.contains(where: \.includedInNetWorth) {
                        netWorthCard(state, overview: overview)
                    }
                    HStack(alignment: .top, spacing: 22) {
                        OverviewSpendingCard(state: state, overview: overview).frame(maxWidth: .infinity)
                        goalsCard(state).frame(width: 295)
                    }
                    HStack(alignment: .top, spacing: 22) {
                        recentTransactions(state).frame(maxWidth: .infinity)
                        accountSummary(state).frame(width: 295)
                    }
                    let notes = overview.warnings.filter { !$0.hasPrefix("Missing ") && !(state.transactions.isEmpty && $0.hasPrefix("Import statements")) }
                    if !notes.isEmpty {
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: "info.circle")
                            Text(notes.joined(separator: " · ")).lineSpacing(3)
                        }.font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
                    }
                }.padding(32).frame(maxWidth: 1500)
            }.sheet(isPresented: $breakdown) { NetWorthBreakdown() }
            .sheet(item: $editing) { TransactionEditor(transaction: $0) }
            .sheet(isPresented: $updatingBalances) { BalanceUpdate() }
        } else {
            VStack(spacing: 14) { ProgressView(); Text("Loading…").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary) }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        }.task(id: analyticsKey) {
            guard let state = model.state else { return }
            let key = analyticsKey, currentMonth = month
            let result = await Task.detached(priority: .userInitiated) { (FinanceEngine.overview(state, month: currentMonth), FinanceEngine.netWorthHistory(state, months: 12)) }.value
            guard !Task.isCancelled, key == analyticsKey else { return }
            cachedOverview = result.0; cachedHistory = result.1; calculatedRevision = key
        }
    }
    private func netWorthCard(_ state: FinanceState, overview: FinancialOverview) -> some View {
        let history = Array(cachedHistory.suffix(period == "3M" ? 3 : period == "6M" ? 6 : 12))
        let change = overview.netWorth - (history.first?.value ?? overview.netWorth)
        let chartValues = history.map { tallyNumber($0.value) }
        let low = chartValues.min() ?? 0, high = chartValues.max() ?? 1
        let padding = max((high - low) * 0.18, abs(high) * 0.025, 1)
        let minimum = low - padding, maximum = high + padding
        return TallyBookCard {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 7) { Text("TOTAL NET WORTH").font(.system(size: 10, weight: .semibold)).tracking(1.5); Button { breakdown = true } label: { Image(systemName: "info.circle").font(.system(size: 10)) }.buttonStyle(.plain).accessibilityLabel("Net worth breakdown").help("See exactly how net worth is calculated") }.foregroundStyle(TallyBookTheme.secondary)
                        AmountText(amount: overview.netWorth, size: 36, weight: .medium, currency: state.currency).tracking(-0.8)
                        if history.count > 1 && change != 0 {
                            HStack(spacing: 7) {
                                let delta = tallyMoney(change, currency: state.currency, decimals: change == change.rounded(scale: 0) ? 0 : 2)
                                Pill(text: (change > 0 ? "+" : "") + delta,
                                     color: change > 0 ? TallyBookTheme.forest : TallyBookTheme.coral,
                                     icon: change > 0 ? "arrow.up.right" : "arrow.down.right")
                                Text("since \(tallyMonthLabel(String((history.first?.date ?? month).prefix(7))))")
                                    .font(.callout).foregroundStyle(TallyBookTheme.secondary)
                            }
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 8) {
                        if state.accounts.contains(where: { !$0.isArchived && $0.valuationMode == .manual }) { Button("Update balances") { updatingBalances = true }.buttonStyle(TallyBookButtonStyle()) }
                        if cachedHistory.count > 1 { Picker("Net worth history period", selection: $period) {
                            Text("3M").tag("3M").accessibilityLabel("Three months")
                            Text("6M").tag("6M").accessibilityLabel("Six months")
                            Text("1Y").tag("1Y").accessibilityLabel("One year")
                        }.pickerStyle(.segmented).labelsHidden().fixedSize() }
                        if let staleness = balanceAsOf(state) {
                            Text(staleness).font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                        }
                    }
                }
                if history.count > 1 {
                    Chart(history) { point in
                        AreaMark(x: .value("Date", tallyDate(point.date)), yStart: .value("Baseline", minimum), yEnd: .value("Net worth", tallyNumber(point.value)))
                            .foregroundStyle(LinearGradient(colors: [TallyBookTheme.chart.opacity(0.15), TallyBookTheme.chart.opacity(0.01)], startPoint: .top, endPoint: .bottom)).interpolationMethod(.monotone)
                        LineMark(x: .value("Date", tallyDate(point.date)), y: .value("Net worth", tallyNumber(point.value))).foregroundStyle(TallyBookTheme.chart).lineStyle(StrokeStyle(lineWidth: 2.5)).interpolationMethod(.monotone)
                        if let selectedDate, Calendar.current.isDate(tallyDate(point.date), equalTo: selectedDate, toGranularity: .month) {
                            PointMark(x: .value("Date", tallyDate(point.date)), y: .value("Net worth", tallyNumber(point.value))).foregroundStyle(TallyBookTheme.chart).annotation(position: .top) { Text(tallyMoney(point.value, currency: state.currency)).font(.system(size: 11, weight: .semibold)).padding(7).background(TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 7)) }
                        }
                    }.chartYScale(domain: minimum...maximum).chartXAxis { AxisMarks(values: .stride(by: .month, count: history.count > 6 ? 2 : 1)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated)).foregroundStyle(TallyBookTheme.secondary) } }
                    .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [4, 5])).foregroundStyle(TallyBookTheme.line); AxisValueLabel { if let v = value.as(Double.self) { Text(v, format: .currency(code: state.currency).notation(.compactName)).font(.system(size: 9)).foregroundStyle(TallyBookTheme.secondary) } } } }
                    .chartXSelection(value: $selectedDate).frame(height: 170).accessibilityLabel("Net worth history. Current net worth \(tallyMoney(overview.netWorth, currency: state.currency)). History begins when balance records are available.")
                    Text("Only months with recorded balances appear.").font(.system(size:10)).foregroundStyle(TallyBookTheme.secondary)
                } else {
                    Text("Add dated transactions or valuations to build history.").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary)
                }
                HStack(spacing: 0) {
                    heroMetric("ASSETS", amount: overview.assets, icon: "arrow.up.right")
                    Rectangle().fill(TallyBookTheme.line).frame(width: 1, height: 40).padding(.horizontal, 28)
                    heroMetric("LIABILITIES", amount: overview.liabilities, icon: "arrow.down.right")
                    Rectangle().fill(TallyBookTheme.line).frame(width: 1, height: 40).padding(.horizontal, 28)
                    heroMetric("LIQUID CASH", amount: overview.cash, icon: "drop")
                }.padding(.top, 7)
            }
        }
    }
    /// Names the account holding the oldest dated value, so a stale balance is visible
    /// instead of quietly inflating net worth.
    private func balanceAsOf(_ state: FinanceState) -> String? {
        var oldest: (name: String, date: String)?
        for account in state.accounts where account.includedInNetWorth && !account.isArchived {
            let date: String?
            switch account.valuationMode {
            case .manual: date = account.valuationDate
            case .holdings: date = FinanceEngine.currentHoldings(state, accountID: account.id).filter { $0.quantity > 0 }.map(\.priceDate).min()
            case .ledger: date = nil
            }
            guard let date, date < tallyToday() else { continue }
            if oldest == nil || date < oldest!.date { oldest = (account.name, date) }
        }
        guard let oldest else { return nil }
        let formatter = DateFormatter(); formatter.dateFormat = "MMM d, yyyy"
        formatter.timeZone = FinanceDate.calendar.timeZone
        let then = FinanceDate.date(oldest.date).map { formatter.string(from: $0) } ?? oldest.date
        return "\(oldest.name) · oldest value \(then)"
    }
    private func heroMetric(_ name: String, amount: Decimal, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 7) { HStack(spacing: 5) { Image(systemName: icon).font(.system(size: 9)); Eyebrow(text: name) }.foregroundStyle(TallyBookTheme.secondary); AmountText(amount: amount, size: 21, weight: .medium, currency: model.state?.currency ?? "USD").tracking(-0.5) }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func goalsCard(_ state: FinanceState) -> some View {
        let goal = state.goals.min { $0.priority < $1.priority }
        return VStack(alignment: .leading, spacing: 17) {
            HStack {
                Image(systemName: "sun.horizon").font(.system(size: 24, weight: .light))
                Spacer()
                Eyebrow(text: "Primary goal")
            }.foregroundStyle(TallyBookTheme.forest)
            Text(goal?.name ?? "No goals yet").font(.system(size: 25, weight: .medium, design: .serif)).lineSpacing(2)
            if let goal {
                let funding = Set(goal.allocations.filter { $0.amount > 0 }.map(\.accountID))
                let missing = state.accounts.filter {
                    funding.contains($0.id) && FinanceEngine.converted(1, from: $0.currency, in: state, asOf: FinanceDate.today) == nil
                }
                if missing.isEmpty {
                    let projection = FinanceEngine.goalProjection(goal, in: state)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        AmountText(amount: projection.funded, size: 24, currency: state.currency)
                        Text("saved").font(.callout).foregroundStyle(TallyBookTheme.secondary)
                    }
                    ProgressView(value: projection.progress).tint(TallyBookTheme.forest)
                        .accessibilityLabel("Goal progress")
                    let digits = goal.targetAmount == goal.targetAmount.rounded(scale: 0) ? 0 : 2
                    Text("\(Int(projection.progress * 100))% of \(tallyMoney(goal.targetAmount, currency: state.currency, decimals: digits))")
                        .font(.callout).foregroundStyle(TallyBookTheme.secondary)
                } else {
                    let currencies = Set(missing.map(\.currency)).sorted().joined(separator: ", ")
                    Text("Add a rate for \(currencies) to see how much you’ve saved.")
                        .font(.callout).foregroundStyle(TallyBookTheme.secondary)
                }
            } else {
                Text("Set a target and Tally Book works out the monthly amount.")
                    .font(.callout).foregroundStyle(TallyBookTheme.secondary).lineSpacing(4)
            }
            Button { model.selectedPage = "Goals" } label: {
                HStack { Text("View goals"); Spacer(); Image(systemName: "arrow.right") }
                    .font(.callout.weight(.semibold)).padding(.top, 4).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(TallyBookTheme.forest)
        }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            .background(TallyBookTheme.mint, in: RoundedRectangle(cornerRadius: 16))
    }
    private func recentTransactions(_ state: FinanceState) -> some View {
        TallyBookCard {
            VStack(alignment: .leading, spacing: 18) {
                HStack { SectionHeading(title: "Recent transactions"); Spacer(); Button("View all") { model.selectedPage = "Transactions" }.font(.system(size: 11, weight: .medium)).buttonStyle(.plain).foregroundStyle(TallyBookTheme.secondary) }
                let today = tallyToday()
                let recent = state.transactions.filter { $0.date <= today }.sorted { $0.date > $1.date }.prefix(4)
                ForEach(recent) { transaction in
                    Button { editing = transaction } label: {
                        TransactionRow(transaction: transaction, state: state, showAccount: false).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("Opens transaction details")
                }
                if recent.isEmpty { Text("No transactions through today.").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary) }
            }
        }
    }
    private func accountSummary(_ state: FinanceState) -> some View {
        TallyBookCard {
            VStack(alignment: .leading, spacing: 17) {
                HStack { SectionHeading(title: "Your accounts"); Spacer(); Button { model.selectedPage = "Accounts" } label: { Image(systemName: "arrow.up.right") }.buttonStyle(.plain).accessibilityLabel("Open accounts") }
                ForEach(Array(state.accounts.filter { !$0.isArchived }.prefix(4))) { account in
                    HStack(spacing: 9) {
                        Image(systemName: accountIcon(account.kind)).font(.system(size: 12)).frame(width: 29, height: 29).background(TallyBookTheme.raised, in: RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 3) { Text(account.name).font(.system(size: 11, weight: .medium)).lineLimit(1); Text(account.institution).font(.system(size: 9)).foregroundStyle(TallyBookTheme.secondary).lineLimit(1) }
                        Spacer(minLength: 3)
                        AmountText(amount: FinanceEngine.balance(account, in: state), size: 11, currency: account.currency)
                    }
                }
            }
        }
    }
}

func accountIcon(_ kind: AccountKind) -> String {
    switch kind { case .checking, .savings, .cash: "building.columns"; case .creditCard: "creditcard"; case .mortgage, .asset: "house"; case .brokerage, .retirement, .education: "chart.line.uptrend.xyaxis"; case .crypto: "bitcoinsign.circle"; case .loan: "banknote" }
}

struct TransactionRow: View {
    let transaction: Transaction
    let state: FinanceState
    var showAccount = true
    var body: some View {
        let category = state.categories.first { $0.id == transaction.categoryID }
        HStack(spacing: 12) {
            Image(systemName: transaction.kind == .transfer ? "arrow.left.arrow.right" : category?.icon ?? "bag").font(.system(size: 13)).foregroundStyle(TallyBookTheme.forest).frame(width: 34, height: 34).background(TallyBookTheme.raised, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) { Text(transaction.merchant).font(.system(size: 12, weight: .medium)).lineLimit(1); Text("\(tallyShortDate(transaction.date)) · \(transaction.kind == .transfer ? "Transfer" : transaction.splits.isEmpty ? category?.name ?? "Uncategorized" : "Split")").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary) }
            Spacer()
            if transaction.status == .pending { Pill(text: "Pending", color: TallyBookTheme.ochre) }
            if showAccount { Text(state.accounts.first { $0.id == transaction.accountID }?.name ?? "").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).frame(width: 130, alignment: .leading) }
            Text("\(transaction.signedAmount > 0 ? "+" : "")\(tallyMoney(transaction.signedAmount, currency: state.accounts.first { $0.id == transaction.accountID }?.currency ?? state.currency, decimals: 2))").font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(transaction.signedAmount > 0 ? TallyBookTheme.forest : TallyBookTheme.ink)
        }.padding(.vertical, 4)
    }
}
