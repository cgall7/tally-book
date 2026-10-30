import SwiftUI
import Charts
import FinanceCore

struct ReportsView: View {
    @EnvironmentObject var model: AppModel
    private struct MonthFlow: Identifiable { let month: String; let income: Decimal; let spending: Decimal; var id: String { month } }
    var body: some View {
        if let state = model.state {
            let months = (-5...0).map { String(FinanceDate.addingMonths($0, to: hearthToday()).prefix(7)) }
            let flows = months.map { MonthFlow(month: $0, income: FinanceEngine.monthlyIncome(state, month: $0), spending: FinanceEngine.monthlySpending(state, month: $0)) }
            let income = flows.reduce(Decimal(0)) { $0 + $1.income }, spending = flows.reduce(Decimal(0)) { $0 + $1.spending }
            ScrollView {
                VStack(alignment: .leading, spacing: 27) {
                    HStack { VStack(alignment: .leading, spacing: 7) { Text("Find the patterns.").font(.system(size: 30, weight: .medium)).tracking(-0.8); Text("A little perspective on how your money moves.").font(.system(size: 13)).foregroundStyle(HearthTheme.secondary) }; Spacer(); Menu { Button("Export transactions as CSV") { model.exportCSV() }; Button("Export environment as JSON") { model.exportJSON() } } label: { Label("Export data", systemImage: "square.and.arrow.up") }.menuStyle(.borderlessButton).frame(width: 135) }
                    HearthCard {
                        VStack(alignment: .leading, spacing: 25) {
                            HStack { SectionHeading(title: "Income & spending", subtitle: "Last six months · recorded transactions only"); Spacer(); chartKey("Income", color: HearthTheme.chart); chartKey("Spending", color: HearthTheme.ochre) }
                            HStack(spacing: 55) { VStack(alignment: .leading, spacing: 7) { Eyebrow(text: "Recorded income"); AmountText(amount: income, size: 31) }; VStack(alignment: .leading, spacing: 7) { Eyebrow(text: "Spending"); AmountText(amount: spending, size: 31) }; VStack(alignment: .leading, spacing: 7) { Eyebrow(text: "Recorded difference"); AmountText(amount: income - spending, size: 31).foregroundStyle(income >= spending ? HearthTheme.forest : HearthTheme.coral) } }
                            Chart(flows) { flow in
                                BarMark(x: .value("Month", hearthDate(flow.month + "-01"), unit: .month), y: .value("Income", hearthNumber(flow.income))).foregroundStyle(HearthTheme.chart).position(by: .value("Series", "Income")).cornerRadius(4)
                                BarMark(x: .value("Month", hearthDate(flow.month + "-01"), unit: .month), y: .value("Spending", hearthNumber(flow.spending))).foregroundStyle(HearthTheme.ochre.opacity(0.7)).position(by: .value("Series", "Spending")).cornerRadius(4)
                            }.chartXAxis { AxisMarks(values: .stride(by: .month)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated)) } }.chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { v in AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [4,4])).foregroundStyle(HearthTheme.line); AxisValueLabel { if let d = v.as(Double.self) { Text("$\(Int(d / 1000))k").font(.system(size: 10)) } } } }.frame(height: 230)
                            Text("Spending excludes transfers, credit card payments, and loan principal. The difference is not automatically available cash: debt payments, investments, and goal commitments also matter.").font(.system(size: 11)).foregroundStyle(HearthTheme.secondary).lineSpacing(3)
                        }
                    }
                    HStack(alignment: .top, spacing: 22) {
                        HearthCard {
                            VStack(alignment: .leading, spacing: 20) {
                                SectionHeading(title: "Where it went", subtitle: "Category spending · last six months")
                                let values = state.categories.filter { !$0.isIncome }.map { category in (category, months.reduce(Decimal(0)) { $0 + FinanceEngine.categorySpending(state, categoryID: category.id, month: $1) }) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
                                ForEach(Array(values.prefix(8)), id: \.0.id) { category, value in
                                    HStack(spacing: 11) { Image(systemName: category.icon).frame(width: 28).foregroundStyle(HearthTheme.forest); Text(category.name).font(.system(size: 12)); Spacer(); AmountText(amount: value, size: 12); Text(spending > 0 ? "\(Int(hearthNumber(value / spending) * 100))%" : "—").font(.system(size: 10)).foregroundStyle(HearthTheme.secondary).frame(width: 35, alignment: .trailing) }
                                }
                            }
                        }
                        HearthCard {
                            VStack(alignment: .leading, spacing: 19) {
                                SectionHeading(title: "The story behind the numbers", subtitle: "Data coverage & confidence")
                                reportFact("Accounts", value: "\(state.accounts.filter { !$0.isArchived }.count)")
                                reportFact("Recorded movements", value: "\(state.transactions.count)")
                                reportFact("Import batches", value: "\(state.importBatches.count)")
                                reportFact("Uncategorized expenses", value: "\(state.transactions.filter { $0.kind == .expense && $0.categoryID == nil }.count)")
                                reportFact("Reconciliations needing review", value: "\(state.reconciliations.filter { $0.isStale || $0.difference != 0 }.count)")
                                if let first = state.transactions.map(\.date).min(), let last = state.transactions.map(\.date).max() { Text("Recorded history runs from \(first) to \(last). Gaps may exist; an empty period does not prove zero spending.").font(.system(size: 11)).foregroundStyle(HearthTheme.secondary).lineSpacing(3) }
                            }
                        }.frame(width: 330)
                    }
                }.padding(32)
            }
        }
    }
    private func chartKey(_ text: String, color: Color) -> some View { HStack(spacing: 5) { Circle().fill(color).frame(width: 7, height: 7); Text(text).font(.system(size: 10)).foregroundStyle(HearthTheme.secondary) } }
    private func reportFact(_ name: String, value: String) -> some View { HStack { Text(name).font(.system(size: 11)).foregroundStyle(HearthTheme.secondary); Spacer(); Text(value).font(.system(size: 12, weight: .medium)).monospacedDigit() } }
}
