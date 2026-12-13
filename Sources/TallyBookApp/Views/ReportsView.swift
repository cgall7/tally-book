import SwiftUI
import FinanceCore

struct ReportsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if let state = model.state {
            let today = FinanceDate.today
            let months = (-5...0).map { FinanceDate.month(FinanceDate.addingMonths($0, to: today)) }
            let activity = FinanceEngine.monthlyActivity(state, months: Set(months), through: today)
            let flows = months.compactMap { activity[$0] }
            let income = flows.compactMap(\.recordedIncome)
            let spending = flows.compactMap(\.recordedSpending)
            let missing = Set(flows.flatMap(\.missingCurrencies)).sorted()
            let peak = (income + spending).map { abs($0) }.max() ?? 0
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack {
                        PageHeading(title: "Reports", subtitle: "\(tallyMonthLabel(months[0])) through \(BookDate.label(today)) · posted activity")
                        Spacer()
                        Menu("Export data") {
                            Button("All transactions as CSV") { model.exportCSV() }
                            Button("Entire environment as JSON") { model.exportJSON() }
                        }.fixedSize()
                    }
                    if flows.allSatisfy({ $0.income == nil && $0.expenseCount == 0 }) {
                        if state.accounts.isEmpty { AccountStartView(page: "Reports") }
                        else {
                            EmptyState(icon: "chart.xyaxis.line", title: "No income or spending recorded", detail: "This report covers six months. Transfers and pending transactions are excluded.", action: model.hasActiveAccounts ? "Import statement" : "Open Accounts", perform: {
                                if model.hasActiveAccounts { model.showingImport = true } else { model.selectedPage = "Accounts" }
                            })
                        }
                    } else {
                        TallyBookCard {
                            VStack(alignment: .leading, spacing: 18) {
                                SectionHeading(title: "Income and spending", subtitle: "Select a month to review its posted transactions.")
                                if !missing.isEmpty {
                                    Button { model.openSettings(.currency) } label: {
                                        Label("Missing \(missing.joined(separator: ", ")) rates · Open Currency & valuation", systemImage: "exclamationmark.triangle")
                                    }.buttonStyle(.link)
                                }
                                HStack(spacing: 18) {
                                    metric("Income", income.isEmpty || flows.contains(where: \.missingIncomeConversion) ? nil : income.reduce(0,+), state.currency)
                                    metric("Spending", spending.isEmpty || flows.contains(where: \.missingExpenseConversion) ? nil : spending.reduce(0,+), state.currency)
                                    metric("Difference", income.count == 6 && spending.count == 6 ? income.reduce(0,+) - spending.reduce(0,+) : nil, state.currency)
                                }
                                Divider()
                                HStack(spacing: 16) {
                                    Eyebrow(text: "Month").frame(width: 124, alignment: .leading)
                                    Eyebrow(text: "Income").frame(maxWidth: .infinity, alignment: .leading)
                                    Eyebrow(text: "Spending").frame(maxWidth: .infinity, alignment: .leading)
                                    Image(systemName: "chevron.right").hidden()
                                }
                                ForEach(months.reversed(), id: \.self) { month in
                                    let row = activity[month]
                                    Button {
                                        model.openTransactions(.init(name: "", status: "posted", startDate: month + "-01", endDate: min(today, FinanceDate.endOfMonth(month))))
                                    } label: {
                                        HStack(spacing: 16) {
                                            Text(tallyMonthLabel(month)).frame(width: 124, alignment: .leading)
                                            cell(row?.recordedIncome, peak, state.currency, TallyBookTheme.chart)
                                            cell(row?.recordedSpending, peak, state.currency, TallyBookTheme.ochre)
                                            Image(systemName: "chevron.right").foregroundStyle(TallyBookTheme.secondary)
                                        }.contentShape(Rectangle())
                                    }.buttonStyle(.plain).disabled(row == nil).accessibilityElement(children: .combine)
                                }
                                Divider()
                                Text("A dash means no recorded amount or a missing rate. Difference requires income and expenses in all six months. Spending excludes transfers and card payments.")
                                    .font(.callout).foregroundStyle(TallyBookTheme.secondary)
                            }
                        }
                        if !spending.isEmpty && !flows.contains(where: \.missingExpenseConversion) {
                            categoryCard(state, flows, from: months[0] + "-01", through: today)
                        }
                    }
                }.padding(32)
            }
        }
    }
    private func metric(_ name: String, _ amount: Decimal?, _ currency: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Eyebrow(text: name)
            if let amount { AmountText(amount: amount, size: 25, currency: currency) }
            else { Text("—").foregroundStyle(TallyBookTheme.secondary) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func cell(_ value: Decimal?, _ peak: Decimal, _ currency: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(value.map { tallyMoney($0, currency: currency, decimals: 2) } ?? "—").monospacedDigit()
            GeometryReader { geo in
                Capsule().fill(TallyBookTheme.raised).overlay(alignment: .leading) {
                    if let value, peak > 0 {
                        Capsule().fill(value < 0 ? TallyBookTheme.coral : color).frame(width: geo.size.width * tallyNumber(abs(value) / peak))
                    }
                }
            }.frame(height: 5).accessibilityHidden(true)
        }
    }
    private func categoryCard(_ state: FinanceState, _ flows: [FinanceEngine.MonthlyActivity], from start: String, through end: String) -> some View {
        let totals = flows.reduce(into: [String: Decimal]()) { $0.merge($1.spendingByCategory, uniquingKeysWith: +) }
        let count = flows.reduce(0) { $0 + $1.uncategorizedCount }
        return TallyBookCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeading(title: "Spending by category", subtitle: "Select a row to see posted expenses and refunds, including split transactions.")
                ForEach(totals.keys.sorted { totals[$0, default: 0] > totals[$1, default: 0] }, id: \.self) { id in
                    categoryLink(FinanceEngine.categoryName(id, in: state), totals[id, default: 0], state.currency, id, start, end)
                }
                if count > 0 {
                    categoryLink("Needs a category · \(count)", flows.reduce(0) { $0 + $1.uncategorizedSpending }, state.currency, nil, start, end)
                }
            }
        }
    }
    private func categoryLink(_ title: String, _ amount: Decimal, _ currency: String, _ category: String?, _ start: String, _ end: String) -> some View {
        Button {
            var filter = SavedTransactionFilter(name: "", categoryID: category ?? "", kind: "expense", status: "posted", startDate: start, endDate: end)
            filter.reviewOnly = category == nil
            model.openTransactions(filter)
        } label: {
            HStack {
                Text(title)
                Spacer()
                AmountText(amount: amount, currency: currency)
                Image(systemName: "chevron.right").foregroundStyle(TallyBookTheme.secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
