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
        var shade: Int
    }

    // Ordered light to dark in both appearances, with the deepest teal reserved for remaining funds.
    private static let fills: [Color] = [0xCEEBDD, 0x9FD8C1, 0x67BAA0, 0x398875, 0x205E53].map { (rgb: UInt32) in
        Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }

    private var lines: [BudgetLine] { state.budgets.filter { $0.month == overview.month } }

    private var slices: [Slice] {
        let total: Decimal
        let values: [(name: String, amount: Decimal)]
        switch mode {
        case .plan:
            total = overview.budgetTotal
            values = lines.map { (FinanceEngine.categoryName($0.categoryID, in: state), $0.planned) }
        case .spending:
            total = overview.spending
            guard activity?.recordedSpending != nil else { return [] }
            values = state.categories.map {
                ($0.name, activity?.spendingByCategory[$0.id] ?? 0)
            }
        }
        let largest = values.filter { $0.amount > 0 }.sorted {
            $0.amount == $1.amount ? $0.name < $1.name : $0.amount > $1.amount
        }.prefix(3)
        var rows = largest.enumerated().map { Slice(label: $1.name, amount: $1.amount, shade: $0) }
        // The balance includes unassigned transactions and signed refunds as well as smaller categories.
        let other = total - rows.reduce(Decimal.zero) { $0 + $1.amount }
        if other != 0 {
            let label = mode == .plan ? "Other categories" : (other < 0 ? "Other spending, net credit" : "Other spending")
            rows.append(Slice(label: label, amount: other, shade: 3))
        }
        if mode == .spending, overview.budgetRemaining > 0, !lines.isEmpty {
            rows.append(Slice(label: "Remaining budget", amount: overview.budgetRemaining, shade: 4))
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
                            .font(.system(size: 25, weight: .semibold, design: .serif))
                    }
                    Spacer()
                    if !lines.isEmpty { Picker("Budget breakdown", selection: $mode) {
                        Text("Spending").tag(Mode.spending)
                        Text("Plan").tag(Mode.plan)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize() }
                }
                if !rows.isEmpty {
                    if rows.allSatisfy({ $0.amount > 0 }) {
                        allocationBar(rows)
                    }
                    VStack(spacing: 9) {
                        ForEach(rows, id: \.shade) { row in
                            HStack(spacing: 10) {
                                RoundedRectangle(cornerRadius: 3).fill(Self.fills[row.shade]).frame(width: 13, height: 13)
                                    .accessibilityHidden(true)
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

    private func allocationBar(_ rows: [Slice]) -> some View {
        let total = rows.reduce(Decimal.zero) { $0 + $1.amount }
        return GeometryReader { geometry in
            HStack(spacing: 0) {
                ForEach(rows, id: \.shade) { row in
                    Self.fills[row.shade]
                        .overlay {
                            ViewThatFits(in: .horizontal) {
                                Text(money(row.amount)).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                                    .foregroundStyle(row.shade < 3 ? Color.black : Color.white).fixedSize().padding(.horizontal, 5)
                                Color.clear
                            }
                        }
                        .overlay(alignment: .leading) {
                            if row.shade != rows.first?.shade {
                                Rectangle().fill(TallyBookTheme.surface).frame(width: 1)
                            }
                        }
                        .frame(width: geometry.size.width * tallyNumber(row.amount / total))
                        .clipped()
                }
            }.clipShape(RoundedRectangle(cornerRadius: 7))
        }.frame(height: 38).accessibilityHidden(true)
    }
}
