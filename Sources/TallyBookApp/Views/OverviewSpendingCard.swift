import SwiftUI
import FinanceCore

struct OverviewSpendingCard: View {
    @EnvironmentObject private var model: AppModel
    let state: FinanceState
    let overview: FinancialOverview

    private func money(_ value: Decimal) -> String {
        tallyMoney(value, currency: state.currency, decimals: value == value.rounded(scale: 0) ? 0 : 2)
    }

    private var postedExpenses: FinanceState {
        var observed = state
        observed.transactions = state.transactions.filter {
            $0.kind == .expense && $0.status == .posted && $0.date <= overview.asOf && FinanceDate.month($0.date) == overview.month
        }
        return observed
    }

    private var plannedLines: [BudgetLine] {
        let monthly = state.budgets.filter { $0.month == overview.month }
        return monthly.sorted { lhs, rhs in
            if lhs.planned == rhs.planned { return lhs.categoryID < rhs.categoryID }
            return lhs.planned > rhs.planned
        }
    }

    var body: some View {
        let lines = plannedLines
        let observed = postedExpenses
        let hasActivity = !observed.transactions.isEmpty
        TallyBookCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Eyebrow(text: tallyMonthLabel(overview.month))
                    Spacer()
                    Button("Open budget") { model.selectedPage = "Budget" }.buttonStyle(.link)
                }
                SectionHeading(title: hasActivity ? "Recorded spending" : "Spending plan")
                if lines.isEmpty && !hasActivity {
                    Text("No monthly plan yet.").foregroundStyle(TallyBookTheme.secondary)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(money(hasActivity ? overview.spending : overview.budgetTotal))
                            .font(.system(size: 30, weight: .medium)).monospacedDigit()
                        Text(hasActivity && !lines.isEmpty ? "of \(money(overview.budgetTotal)) planned" : hasActivity ? "net spending" : "planned")
                            .font(.callout).foregroundStyle(TallyBookTheme.secondary)
                    }
                }
                if !lines.isEmpty {
                    Divider()
                    HStack {
                        Text("Largest allocations")
                        Spacer()
                        Text(hasActivity ? "Spent / planned" : "Planned")
                    }.font(.caption.weight(.semibold)).foregroundStyle(TallyBookTheme.secondary)
                    ForEach(lines.prefix(3)) { line in
                        let category = state.categories.first { $0.id == line.categoryID }
                        HStack {
                            Image(systemName: category?.icon ?? "tag").frame(width: 18).foregroundStyle(TallyBookTheme.forest)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(category?.name ?? "Uncategorized")
                                if !hasActivity && overview.budgetTotal > 0 {
                                    GeometryReader { geo in
                                        Capsule().fill(TallyBookTheme.raised)
                                            .overlay(alignment: .leading) {
                                                Capsule().fill(TallyBookTheme.chart)
                                                    .frame(width: geo.size.width * tallyNumber(line.planned / overview.budgetTotal))
                                            }
                                    }.frame(maxWidth: 132).frame(height: 4).accessibilityHidden(true)
                                }
                            }
                            Spacer()
                            if hasActivity {
                                Text(money(FinanceEngine.categorySpending(observed, categoryID: line.categoryID, month: overview.month)))
                                Text("/").foregroundStyle(TallyBookTheme.secondary)
                            }
                            Text(money(line.planned)).fontWeight(.medium)
                        }.font(.callout).monospacedDigit().accessibilityElement(children: .combine)
                    }
                }
                if !hasActivity {
                    Label("No expenses posted this month.", systemImage: "tray")
                        .font(.callout).foregroundStyle(TallyBookTheme.secondary)
                    Button("Import statement") { model.showingImport = true }.buttonStyle(TallyBookButtonStyle())
                } else if let warning = overview.warnings.first(where: { $0.contains("dated currency conversions") }) {
                    Text(warning).font(.callout).foregroundStyle(TallyBookTheme.ochre)
                } else if !lines.isEmpty {
                    let over = overview.budgetRemaining < 0
                    Label("\(money(abs(overview.budgetRemaining))) \(over ? "over plan" : "left in the plan")", systemImage: over ? "exclamationmark.circle" : "chart.bar")
                        .font(.callout.weight(.medium)).foregroundStyle(over ? TallyBookTheme.coral : TallyBookTheme.forest)
                } else {
                    Text("No budget set for this month.").font(.callout).foregroundStyle(TallyBookTheme.secondary)
                }
            }
        }
    }
}
