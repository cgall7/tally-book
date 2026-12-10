import SwiftUI
import Charts
import FinanceCore

struct ReportsView: View {
    @EnvironmentObject var model: AppModel
    private struct MonthFlow: Identifiable { let month: String; let income: Decimal; let spending: Decimal; var id: String { month } }
    var body: some View {
        if let state = model.state {
            let months = (-5...0).map { String(FinanceDate.addingMonths($0, to: tallyToday()).prefix(7)) }
            let flows = months.map { MonthFlow(month: $0, income: FinanceEngine.monthlyIncome(state, month: $0), spending: FinanceEngine.monthlySpending(state, month: $0)) }
            let income = flows.reduce(Decimal(0)) { $0 + $1.income }, spending = flows.reduce(Decimal(0)) { $0 + $1.spending }
            ScrollView {
                VStack(alignment: .leading, spacing: 27) {
                    HStack { PageHeading(title: "Reports", subtitle: "Last six months"); Spacer(); Menu { Button("Export transactions as CSV") { model.exportCSV() }; Button("Export environment as JSON") { model.exportJSON() } } label: { Label("Export data", systemImage: "square.and.arrow.up") }.menuStyle(.borderlessButton).frame(width: 135) }
                    TallyBookCard {
                        VStack(alignment: .leading, spacing: 25) {
                            HStack { SectionHeading(title: "Income and spending", subtitle: "Last six months · recorded transactions"); Spacer(); chartKey("Income", color: TallyBookTheme.chart); chartKey("Spending", color: TallyBookTheme.ochre) }
                            HStack(spacing: 55) { VStack(alignment: .leading, spacing: 7) { Eyebrow(text: "Recorded income"); AmountText(amount: income, size: 31, currency: state.currency) }; VStack(alignment: .leading, spacing: 7) { Eyebrow(text: "Spending"); AmountText(amount: spending, size: 31, currency: state.currency) }; VStack(alignment: .leading, spacing: 7) { Eyebrow(text: "Recorded difference"); AmountText(amount: income - spending, size: 31, currency: state.currency).foregroundStyle(income >= spending ? TallyBookTheme.forest : TallyBookTheme.coral) } }
                            Chart(flows) { flow in
                                BarMark(x: .value("Month", tallyDate(flow.month + "-01"), unit: .month), y: .value("Income", tallyNumber(flow.income))).foregroundStyle(TallyBookTheme.chart).position(by: .value("Series", "Income")).cornerRadius(4)
                                BarMark(x: .value("Month", tallyDate(flow.month + "-01"), unit: .month), y: .value("Spending", tallyNumber(flow.spending))).foregroundStyle(TallyBookTheme.ochre.opacity(0.7)).position(by: .value("Series", "Spending")).cornerRadius(4)
                            }.chartXAxis { AxisMarks(values: .stride(by: .month)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated)) } }.chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { v in AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [4,4])).foregroundStyle(TallyBookTheme.line); AxisValueLabel { if let d = v.as(Double.self) { Text(d, format: .currency(code: state.currency).precision(.fractionLength(0...2))).font(.system(size: 10)) } } } }.frame(height: 230)
                            DisclosureGroup("Monthly amounts") {
                                Grid(alignment: .trailing, horizontalSpacing: 24, verticalSpacing: 9) {
                                    GridRow {
                                        Text("Month").gridColumnAlignment(.leading)
                                        Text("Income")
                                        Text("Spending")
                                    }.foregroundStyle(TallyBookTheme.secondary)
                                    ForEach(flows) { flow in
                                        GridRow {
                                            Text(tallyMonthLabel(flow.month))
                                            Text(tallyMoney(flow.income, currency: state.currency, decimals: 2))
                                            Text(tallyMoney(flow.spending, currency: state.currency, decimals: 2))
                                        }.accessibilityElement(children: .combine)
                                    }
                                }.font(.system(size: 12)).monospacedDigit()
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                            }
                            Text("Spending excludes transfers, credit card payments, and loan principal. The difference is not automatically available cash: debt payments, investments, and goal commitments also matter.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                        }
                    }
                    HStack(alignment: .top, spacing: 22) {
                        TallyBookCard {
                            VStack(alignment: .leading, spacing: 20) {
                                SectionHeading(title: "Spending by category", subtitle: "Last six months · top eight categories")
                                let values = state.categories.filter { !$0.isIncome }.map { category in (category, months.reduce(Decimal(0)) { $0 + FinanceEngine.categorySpending(state, categoryID: category.id, month: $1) }) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
                                ForEach(Array(values.prefix(8)), id: \.0.id) { category, value in
                                    HStack(spacing: 11) { Image(systemName: category.icon).frame(width: 28).foregroundStyle(TallyBookTheme.forest); Text(category.name).font(.system(size: 12)); Spacer(); AmountText(amount: value, size: 12, currency: state.currency); Text(spending > 0 ? "\(Int(tallyNumber(value / spending) * 100))%" : "—").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary).frame(width: 35, alignment: .trailing) }
                                }
                                if values.count > 8 {
                                    HStack { Text("Other categories (\(values.count - 8))").font(.system(size: 12)); Spacer(); AmountText(amount: values.dropFirst(8).reduce(Decimal(0)) { $0 + $1.1 }, size: 12, currency: state.currency) }
                                }
                            }
                        }
                        TallyBookCard {
                            VStack(alignment: .leading, spacing: 19) {
                                SectionHeading(title: "Data coverage", subtitle: "What these numbers include")
                                reportFact("Accounts", value: "\(state.accounts.filter { !$0.isArchived }.count)")
                                reportFact("Recorded movements", value: "\(state.transactions.count)")
                                reportFact("Import batches", value: "\(state.importBatches.count)")
                                reportFact("Uncategorized expenses", value: "\(state.transactions.filter { $0.kind == .expense && $0.categoryID == nil }.count)")
                                reportFact("Reconciliations needing review", value: "\(state.reconciliations.filter { $0.isStale || $0.difference != 0 }.count)")
                                if let first = state.transactions.map(\.date).min(), let last = state.transactions.map(\.date).max() { Text("Recorded history runs from \(first) to \(last). Gaps may exist; an empty period does not prove zero spending.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3) }
                            }
                        }.frame(idealWidth: 300, maxWidth: 330)
                    }
                }.padding(32)
            }
        }
    }
    private func chartKey(_ text: String, color: Color) -> some View { HStack(spacing: 5) { Circle().fill(color).frame(width: 7, height: 7); Text(text).font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary) } }
    private func reportFact(_ name: String, value: String) -> some View { HStack { Text(name).font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary); Spacer(); Text(value).font(.system(size: 12, weight: .medium)).monospacedDigit() } }
}
