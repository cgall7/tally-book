import SwiftUI
import FinanceCore

struct BudgetBreakdownCard: View {
    let state: FinanceState
    let overview: FinancialOverview
    let activity: FinanceEngine.MonthlyActivity?
    @State private var mode = Mode.spending

    private enum Mode { case spending, plan }

    private struct Slice {
        var label: String
        var amount: Decimal
        var color: Color
        var remaining = false
    }

    private var lines: [BudgetLine] { state.budgets.filter { $0.month == overview.month } }

    private var slices: [Slice] {
        let total: Decimal
        let values: [(id: String, name: String, amount: Decimal)]
        switch mode {
        case .plan:
            total = overview.budgetTotal
            values = lines.map { ($0.categoryID, FinanceEngine.categoryName($0.categoryID, in: state), $0.planned) }
        case .spending:
            total = overview.spending
            guard activity?.recordedSpending != nil else { return [] }
            values = state.categories.map { ($0.id, $0.name, activity?.spendingByCategory[$0.id] ?? 0) }
        }
        let unassigned = mode == .spending ? activity?.uncategorizedSpending ?? 0 : 0
        let sorted = values.filter { $0.amount != 0 }.sorted {
            $0.amount == $1.amount ? $0.id < $1.id : $0.amount > $1.amount
        }
        // Like Home, show up to five bands and never group a single category by itself.
        let limit = unassigned == 0 ? 5 : 4
        let visible = sorted.count > limit ? limit - 1 : sorted.count
        var rows = sorted.prefix(visible).map {
            Slice(label: $0.name, amount: $0.amount, color: TallyBookTheme.color(LedgerTheme.categoryID($0.id)))
        }
        // Keep the review amount separate from smaller categories and net credits.
        let other = total - unassigned - rows.reduce(Decimal.zero) { $0 + $1.amount }
        if other != 0 {
            let label = mode == .plan ? "Other categories" : (other < 0 ? "Other spending, net credit" : "Other spending")
            rows.append(Slice(label: label, amount: other, color: TallyBookTheme.color(LedgerTheme.combined)))
        }
        if unassigned != 0 {
            rows.append(Slice(label: "Uncategorized", amount: unassigned, color: TallyBookTheme.ochre))
        }
        if mode == .spending, overview.budgetRemaining > 0, !lines.isEmpty {
            rows.append(Slice(label: "Remaining budget", amount: overview.budgetRemaining, color: TallyBookTheme.raised, remaining: true))
        }
        return rows
    }

    private func money(_ amount: Decimal) -> String {
        tallyMoney(amount, currency: state.currency, decimals: amount == amount.rounded(scale: 0) ? 0 : 2)
    }

    private var summary: String {
        if activity?.missingExpenseConversion == true { return "Spending and remaining amounts need a dated exchange rate." }
        if activity?.recordedSpending == nil { return "No posted expenses this month." }
        if overview.spending == 0 { return "Posted expenses and refunds net to zero." }
        let spending = overview.spending >= 0 ? "You spent \(money(overview.spending))" : "You recorded a net credit of \(money(-overview.spending))"
        if lines.isEmpty { return "\(spending). No budget is set for this month." }
        if overview.budgetRemaining < 0 { return "\(spending), which puts you \(money(-overview.budgetRemaining)) over budget." }
        if overview.budgetRemaining == 0 { return "\(spending). You’ve used the full monthly budget." }
        return "\(spending). You have \(money(overview.budgetRemaining)) left in this month’s budget."
    }

    var body: some View {
        let rows = slices
        TallyBookCard {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Eyebrow(text: tallyMonthLabel(overview.month))
                        Text(lines.isEmpty && activity?.recordedSpending == nil ? "Monthly spending" : lines.isEmpty ? "\(money(overview.spending)) net spending" : "\(money(overview.budgetTotal)) monthly budget")
                            .font(.system(size: 25, weight: .semibold)).monospacedDigit()
                    }
                    Spacer()
                    if !lines.isEmpty { Picker("Budget breakdown", selection: $mode) {
                        Text("Spending").tag(Mode.spending)
                        Text("Plan").tag(Mode.plan)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize() }
                }
                if !rows.isEmpty {
                    if mode == .plan || activity?.spendingByCategory.values.contains(where: { $0 < 0 }) != true {
                        SpendingBar(parts: rows.map { .init(amount: $0.amount, color: $0.color, remaining: $0.remaining) })
                    }
                    VStack(spacing: 9) {
                        ForEach(rows.indices, id: \.self) { index in
                            let row = rows[index]
                            HStack(spacing: 10) {
                                CategoryDot(color: row.color, remaining: row.remaining)
                                Text(row.label)
                                Spacer()
                                Text(money(row.amount)).fontWeight(.semibold).monospacedDigit()
                            }.accessibilityElement(children: .combine)
                        }
                    }.font(.system(size: 13))
                } else if mode == .plan || !lines.isEmpty {
                    Text(mode == .plan ? "No amounts planned for this month." : "Select Plan to see your allocations.")
                        .foregroundStyle(TallyBookTheme.secondary)
                }
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text(summary).font(.system(size: 14, weight: .medium)).foregroundStyle(TallyBookTheme.ink)
                    Text(overview.incomeKnown ? "Recorded take-home income · \(money(overview.income))" : "Take-home income is incomplete for this month.")
                    Text("Spending excludes transfers and card payments.")
                    if activity?.missingIncomeConversion == true { Text("Income needs a dated exchange rate.").foregroundStyle(TallyBookTheme.ochre) }
                }.font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
            }.foregroundStyle(TallyBookTheme.ink)
        }.onChange(of: lines.isEmpty) { _, empty in if empty { mode = .spending } }
    }
}
