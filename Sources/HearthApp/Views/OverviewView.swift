import SwiftUI
import Charts
import FinanceCore

struct OverviewView: View {
    @EnvironmentObject var model: AppModel
    @State private var period = "1Y"
    @State private var selectedDate: Date?
    @State private var breakdown = false
    @State private var updatingBalances = false
    @State private var cachedOverview: FinancialOverview?
    @State private var cachedHistory: [HistoryPoint] = []
    @State private var calculatedRevision = ""
    private var analyticsKey: String { (model.activeEnvironment?.id ?? "") + ":" + String(model.currentStore?.document.revision ?? -1) + ":" + hearthToday() }
    private var month: String { String(hearthToday().prefix(7)) }
    var body: some View {
        Group {
        if let state = model.state, let overview = cachedOverview {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 8) {
                            Eyebrow(text: hearthMonthLabel(month))
                            Text("Overview").font(.system(size: 30, weight: .medium)).tracking(-0.9)
                            Text("Balances as of \(hearthToday())").font(.system(size: 13)).foregroundStyle(HearthTheme.secondary)
                        }
                        Spacer()
                        Pill(text: calculatedRevision == analyticsKey ? "Stored locally" : "Updating…", icon: calculatedRevision == analyticsKey ? "lock.shield" : "arrow.triangle.2.circlepath").padding(.top, 7)
                    }
                    netWorthCard(state, overview: overview)
                    HStack(alignment: .top, spacing: 22) {
                        spendingCard(state, overview: overview).frame(maxWidth: .infinity)
                        goalsCard(state).frame(width: 295)
                    }
                    HStack(alignment: .top, spacing: 22) {
                        recentTransactions(state).frame(maxWidth: .infinity)
                        accountSummary(state).frame(width: 295)
                    }
                    if !overview.warnings.isEmpty {
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: "info.circle")
                            Text(overview.warnings.joined(separator: " · ")).lineSpacing(3)
                        }.font(.system(size: 11)).foregroundStyle(HearthTheme.secondary)
                    }
                }.padding(32).frame(maxWidth: 1500)
            }.sheet(isPresented: $breakdown) { NetWorthBreakdown() }
            .sheet(isPresented: $updatingBalances) { BalanceUpdate() }
        } else {
            VStack(spacing: 14) { ProgressView(); Text("Loading…").font(.system(size: 12)).foregroundStyle(HearthTheme.secondary) }.frame(maxWidth: .infinity, maxHeight: .infinity)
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
        let chartValues = history.map { hearthNumber($0.value) }
        let low = chartValues.min() ?? 0, high = chartValues.max() ?? 1
        let padding = max((high - low) * 0.18, abs(high) * 0.025, 1)
        let minimum = low - padding, maximum = high + padding
        return HearthCard {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 7) { Text("TOTAL NET WORTH").font(.system(size: 10, weight: .semibold)).tracking(1.5); Button { breakdown = true } label: { Image(systemName: "info.circle").font(.system(size: 10)) }.buttonStyle(.plain).help("See exactly how net worth is calculated") }.foregroundStyle(HearthTheme.secondary)
                        AmountText(amount: overview.netWorth, size: 46, weight: .medium, currency: state.currency).tracking(-1.9)
                        HStack(spacing: 7) {
                            Pill(text: "\(change >= 0 ? "+" : "")\(hearthMoney(change))", color: change >= 0 ? HearthTheme.forest : HearthTheme.coral, icon: change >= 0 ? "arrow.up.right" : "arrow.down.right")
                            Text("since \(hearthMonthLabel(String((history.first?.date ?? month).prefix(7))))").font(.system(size: 11)).foregroundStyle(HearthTheme.secondary)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 8) {
                        Button("Update balances") { updatingBalances = true }.buttonStyle(HearthButtonStyle())
                        HStack(spacing: 3) { ForEach(["3M", "6M", "1Y"], id: \.self) { value in
                            Button { period = value } label: { Text(value).font(.system(size: 10, weight: .medium)).padding(.horizontal, 11).padding(.vertical, 7).background(period == value ? HearthTheme.ink : .clear, in: RoundedRectangle(cornerRadius: 7)).foregroundStyle(period == value ? HearthTheme.canvas : HearthTheme.secondary) }.buttonStyle(.plain)
                        }}.padding(4).background(HearthTheme.canvas, in: RoundedRectangle(cornerRadius: 10))
                        if let staleness = balanceAsOf(state) {
                            Text(staleness).font(.system(size: 10)).foregroundStyle(HearthTheme.secondary)
                        }
                    }
                }
                if history.count > 1 {
                    Chart(history) { point in
                        AreaMark(x: .value("Date", hearthDate(point.date)), yStart: .value("Baseline", minimum), yEnd: .value("Net worth", hearthNumber(point.value)))
                            .foregroundStyle(LinearGradient(colors: [HearthTheme.chart.opacity(0.15), HearthTheme.chart.opacity(0.01)], startPoint: .top, endPoint: .bottom)).interpolationMethod(.monotone)
                        LineMark(x: .value("Date", hearthDate(point.date)), y: .value("Net worth", hearthNumber(point.value))).foregroundStyle(HearthTheme.chart).lineStyle(StrokeStyle(lineWidth: 2.5)).interpolationMethod(.monotone)
                        if let selectedDate, Calendar.current.isDate(hearthDate(point.date), equalTo: selectedDate, toGranularity: .month) {
                            PointMark(x: .value("Date", hearthDate(point.date)), y: .value("Net worth", hearthNumber(point.value))).foregroundStyle(HearthTheme.chart).annotation(position: .top) { Text(hearthMoney(point.value)).font(.system(size: 11, weight: .semibold)).padding(7).background(HearthTheme.surface, in: RoundedRectangle(cornerRadius: 7)) }
                        }
                    }.chartYScale(domain: minimum...maximum).chartXAxis { AxisMarks(values: .stride(by: .month, count: history.count > 6 ? 2 : 1)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated)).foregroundStyle(HearthTheme.secondary) } }
                    .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [4, 5])).foregroundStyle(HearthTheme.line); AxisValueLabel { if let v = value.as(Double.self) { Text("$\(Int(v / 1000))k").font(.system(size: 9)).foregroundStyle(HearthTheme.secondary) } } } }
                    .chartXSelection(value: $selectedDate).frame(height: 170).accessibilityLabel("Net worth history. Current net worth \(hearthMoney(overview.netWorth)). History begins when balance records are available.")
                    Text("Only months with recorded balances appear.").font(.system(size:10)).foregroundStyle(HearthTheme.secondary)
                } else {
                    Text("Add dated transactions or valuations to build history.").font(.system(size: 12)).foregroundStyle(HearthTheme.secondary).frame(height: 120)
                }
                HStack(spacing: 0) {
                    heroMetric("ASSETS", amount: overview.assets, icon: "arrow.up.right")
                    Rectangle().fill(HearthTheme.line).frame(width: 1, height: 40).padding(.horizontal, 28)
                    heroMetric("LIABILITIES", amount: overview.liabilities, icon: "arrow.down.right")
                    Rectangle().fill(HearthTheme.line).frame(width: 1, height: 40).padding(.horizontal, 28)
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
            case .holdings: date = state.holdings.filter { $0.accountID == account.id }.map(\.priceDate).max()
            case .ledger: date = nil
            }
            guard let date, date < hearthToday() else { continue }
            if oldest == nil || date < oldest!.date { oldest = (account.name, date) }
        }
        guard let oldest else { return nil }
        let formatter = DateFormatter(); formatter.dateFormat = "MMM d"
        let today = FinanceDate.date(hearthToday()).map { formatter.string(from: $0) } ?? ""
        let then = FinanceDate.date(oldest.date).map { formatter.string(from: $0) } ?? oldest.date
        return "Balances as of \(today) · \(oldest.name) \(then)"
    }
    private func heroMetric(_ name: String, amount: Decimal, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 7) { HStack(spacing: 5) { Image(systemName: icon).font(.system(size: 9)); Eyebrow(text: name) }.foregroundStyle(HearthTheme.secondary); AmountText(amount: amount, size: 21, weight: .medium).tracking(-0.5) }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func spendingCard(_ state: FinanceState, overview: FinancialOverview) -> some View {
        let lines = state.budgets.filter { $0.month == month }.sorted { $0.planned > $1.planned }
        return HearthCard {
            VStack(alignment: .leading, spacing: 21) {
                HStack { SectionHeading(title: "Spending vs. plan", subtitle: hearthMonthLabel(month)); Spacer(); Button { model.selectedPage = "Budget" } label: { Image(systemName: "arrow.up.right").font(.system(size: 14)) }.buttonStyle(.plain).help("Open budget") }
                HStack(alignment: .firstTextBaseline, spacing: 6) { AmountText(amount: overview.spending, size: 28); Text("of \(hearthMoney(overview.budgetTotal)) planned").font(.system(size: 12)).foregroundStyle(HearthTheme.secondary) }
                GeometryReader { geo in
                    let ratio = overview.budgetTotal > 0 ? min(hearthNumber(overview.spending / overview.budgetTotal), 1) : 0
                    ZStack(alignment: .leading) { Capsule().fill(HearthTheme.raised); Capsule().fill(HearthTheme.chart).frame(width: max(0, geo.size.width * ratio)) }
                }.frame(height: 7)
                if lines.isEmpty { Text("No plan for this month yet.").font(.system(size: 12)).foregroundStyle(HearthTheme.secondary) }
                ForEach(Array(lines.prefix(3))) { line in
                    let category = state.categories.first { $0.id == line.categoryID }
                    let spent = FinanceEngine.categorySpending(state, categoryID: line.categoryID, month: month)
                    HStack(spacing: 11) {
                        Image(systemName: category?.icon ?? "tag").font(.system(size: 13)).foregroundStyle(HearthTheme.forest).frame(width: 31, height: 31).background(HearthTheme.raised, in: RoundedRectangle(cornerRadius: 9))
                        Text(category?.name ?? "Uncategorized").font(.system(size: 12))
                        Spacer()
                        AmountText(amount: spent, size: 12)
                        Text("/ \(hearthMoney(line.planned))").font(.system(size: 11)).foregroundStyle(HearthTheme.secondary)
                    }
                }
                HStack { Image(systemName: overview.budgetRemaining >= 0 ? "checkmark.circle" : "exclamationmark.circle"); Text(overview.budgetTotal == 0 ? "No plan for this month yet." : "\(hearthMoney(abs(overview.budgetRemaining))) \(overview.budgetRemaining >= 0 ? "remaining in your plan" : "over your monthly plan")") }.font(.system(size: 11)).foregroundStyle(overview.budgetRemaining >= 0 ? HearthTheme.forest : HearthTheme.coral)
            }
        }
    }
    private func goalsCard(_ state: FinanceState) -> some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack { Image(systemName: "sun.horizon").font(.system(size: 24, weight: .light)); Spacer(); Eyebrow(text: "Primary goal") }.foregroundStyle(HearthTheme.forest)
            Text(state.goals.first?.name ?? "No goals yet").font(.system(size: 25, weight: .medium, design: .serif)).lineSpacing(2)
            if let goal = state.goals.first {
                let p = FinanceEngine.goalProjection(goal, in: state)
                HStack(alignment: .firstTextBaseline, spacing: 4) { AmountText(amount: p.funded, size: 24); Text("saved").font(.system(size: 11)).foregroundStyle(HearthTheme.secondary) }
                ProgressView(value: max(0, min(p.progress, 1))).tint(HearthTheme.forest)
                Text("\(Int(max(0, p.progress) * 100))% of \(hearthMoney(goal.targetAmount))").font(.system(size: 11)).foregroundStyle(HearthTheme.secondary)
            } else { Text("No goals yet. Set a target and Hearth works out the monthly amount.").font(.system(size: 12)).foregroundStyle(HearthTheme.secondary).lineSpacing(4) }
            Button { model.selectedPage = "Goals" } label: { HStack { Text("View goals"); Spacer(); Image(systemName: "arrow.right") }.font(.system(size: 11, weight: .semibold)).padding(.top, 4) }.buttonStyle(.plain)
        }.padding(24).frame(maxWidth: .infinity, minHeight: 300, alignment: .topLeading).background(HearthTheme.mint.opacity(0.6), in: RoundedRectangle(cornerRadius: 20)).overlay(RoundedRectangle(cornerRadius: 20).stroke(HearthTheme.line.opacity(0.5), lineWidth: 1))
    }
    private func recentTransactions(_ state: FinanceState) -> some View {
        HearthCard {
            VStack(alignment: .leading, spacing: 18) {
                HStack { SectionHeading(title: "Recent transactions"); Spacer(); Button("View all") { model.selectedPage = "Transactions" }.font(.system(size: 11, weight: .medium)).buttonStyle(.plain).foregroundStyle(HearthTheme.secondary) }
                ForEach(Array(state.transactions.sorted { $0.date > $1.date }.prefix(4))) { transaction in
                    TransactionRow(transaction: transaction, state: state, showAccount: false)
                }
                if state.transactions.isEmpty { Text("No transactions yet.").font(.system(size: 12)).foregroundStyle(HearthTheme.secondary) }
            }
        }
    }
    private func accountSummary(_ state: FinanceState) -> some View {
        HearthCard {
            VStack(alignment: .leading, spacing: 17) {
                HStack { SectionHeading(title: "Your accounts"); Spacer(); Button { model.selectedPage = "Accounts" } label: { Image(systemName: "arrow.up.right") }.buttonStyle(.plain) }
                ForEach(Array(state.accounts.filter { !$0.isArchived }.prefix(4))) { account in
                    HStack(spacing: 9) {
                        Image(systemName: accountIcon(account.kind)).font(.system(size: 12)).frame(width: 29, height: 29).background(HearthTheme.raised, in: RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 3) { Text(account.name).font(.system(size: 11, weight: .medium)).lineLimit(1); Text(account.institution).font(.system(size: 9)).foregroundStyle(HearthTheme.secondary).lineLimit(1) }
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
            Image(systemName: transaction.kind == .transfer ? "arrow.left.arrow.right" : category?.icon ?? "bag").font(.system(size: 13)).foregroundStyle(HearthTheme.forest).frame(width: 34, height: 34).background(HearthTheme.raised, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) { Text(transaction.merchant).font(.system(size: 12, weight: .medium)).lineLimit(1); Text("\(hearthShortDate(transaction.date)) · \(transaction.kind == .transfer ? "Transfer" : category?.name ?? "Uncategorized")").font(.system(size: 10)).foregroundStyle(HearthTheme.secondary) }
            Spacer()
            if showAccount { Text(state.accounts.first { $0.id == transaction.accountID }?.name ?? "").font(.system(size: 11)).foregroundStyle(HearthTheme.secondary).frame(width: 130, alignment: .leading) }
            Text("\(transaction.signedAmount > 0 ? "+" : "")\(hearthMoney(transaction.signedAmount, currency: state.accounts.first { $0.id == transaction.accountID }?.currency ?? state.currency, decimals: 2))").font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(transaction.signedAmount > 0 ? HearthTheme.forest : HearthTheme.ink)
        }.padding(.vertical, 4)
    }
}
