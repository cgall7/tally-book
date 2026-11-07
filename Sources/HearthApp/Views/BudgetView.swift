import SwiftUI
import Charts
import FinanceCore

struct BudgetView: View {
    @EnvironmentObject var model: AppModel
    @State private var month = String(hearthToday().prefix(7))
    @State private var proposal = false
    @State private var editBudget = false
    @State private var detailCategory: FinanceCore.Category?
    @State private var detailMonth = String(hearthToday().prefix(7))
    var body: some View {
        if let state = model.state {
            let overview = FinanceEngine.overview(state, month: month)
            let lines = state.budgets.filter { $0.month == month }
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    HStack {
                        VStack(alignment: .leading, spacing: 7) { Text("Budget").font(.system(size: 30, weight: .medium)).tracking(-0.9); Text("Plan vs. actual by category").font(.system(size: 13)).foregroundStyle(HearthTheme.secondary) }
                        Spacer()
                        Button { proposal = true } label: { Label("Build from my spending", systemImage: "sparkles") }.buttonStyle(HearthButtonStyle(prominent: true))
                    }
                    HStack { Button { changeMonth(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(.plain).help("Previous month"); Text(hearthMonthLabel(month)).font(.system(size: 16, weight: .medium)).frame(width: 170, alignment: .leading); Button { changeMonth(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(.plain).help("Next month"); if month != String(hearthToday().prefix(7)) { Button("This month") { month = String(hearthToday().prefix(7)) }.buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(HearthTheme.forest) }; Spacer(); Button("Edit monthly plan") { editBudget = true }.buttonStyle(HearthButtonStyle()) }
                    if overview.spending == 0, let latest = latestMonthWithSpending(state) {
                        Button { month = latest } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "info.circle").font(.system(size: 11))
                                Text(overview.incomeKnown ? "No expenses recorded in \(hearthMonthLabel(month)) yet. Show \(hearthMonthLabel(latest))." : "No transactions recorded in \(hearthMonthLabel(month)) yet. Show \(hearthMonthLabel(latest)).").font(.system(size: 11))
                            }.foregroundStyle(HearthTheme.secondary)
                        }.buttonStyle(.plain).help("Jump to the most recent month with spending")
                    }
                    HStack(spacing: 18) {
                        budgetMetric("TAKE-HOME INCOME", amount: overview.incomeKnown ? overview.income : nil, note: overview.incomeKnown ? "Recorded this month" : "Add income to complete your plan", color: HearthTheme.forest)
                        budgetMetric("SPENDING", amount: overview.spending, note: "Transfers and card payments excluded", color: HearthTheme.ink)
                        budgetMetric("PLAN REMAINING", amount: overview.budgetRemaining, note: "Of \(hearthMoney(overview.budgetTotal)) planned", color: overview.budgetRemaining >= 0 ? HearthTheme.forest : HearthTheme.coral)
                    }
                    BudgetOverspendCard(month: month, onSelect: { category, cardMonth in detailMonth = cardMonth; detailCategory = category })
                    HearthCard {
                        VStack(alignment: .leading, spacing: 23) {
                            HStack { SectionHeading(title: "Monthly plan", subtitle: "Planned and spent by category"); Spacer(); Pill(text: "No rollover", icon: "calendar") }
                            if lines.isEmpty { EmptyState(icon: "chart.bar", title: "No plan for this month", detail: "Build one from your spending history, then adjust each category.", action: "Create a plan", perform: { proposal = true }).frame(height: 220) }
                            else {
                                HStack { Text("CATEGORY").frame(maxWidth: .infinity, alignment: .leading); Text("SPENT").frame(width: 90, alignment: .trailing); Text("PLANNED").frame(width: 90, alignment: .trailing); Text("REMAINING").frame(width: 100, alignment: .trailing) }.font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(HearthTheme.secondary)
                                ForEach(lines.sorted { $0.planned > $1.planned }) { line in budgetRow(line, state: state) }
                                let unplanned = state.categories.filter { category in
                                    !lines.contains { $0.categoryID == category.id } && FinanceEngine.categorySpending(state, categoryID: category.id, month: month) > 0
                                }
                                if !unplanned.isEmpty {
                                    Divider().padding(.vertical, 4)
                                    HStack { Text("SPENT WITHOUT A PLAN").frame(maxWidth: .infinity, alignment: .leading); Text("SPENT").frame(width: 90, alignment: .trailing) }.font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(HearthTheme.secondary)
                                    ForEach(unplanned) { category in
                                        let spent = FinanceEngine.categorySpending(state, categoryID: category.id, month: month)
                                        HStack(spacing: 15) {
                                            Image(systemName: category.icon).font(.system(size: 13)).frame(width: 37, height: 37).background(HearthTheme.raised, in: RoundedRectangle(cornerRadius: 11))
                                            VStack(alignment: .leading, spacing: 5) { Text(category.name).font(.system(size: 13, weight: .medium)); Text("No plan this month").font(.system(size: 10)).foregroundStyle(HearthTheme.secondary) }.frame(maxWidth: .infinity, alignment: .leading)
                                            AmountText(amount: spent, size: 13).frame(width: 90, alignment: .trailing)
                                        }.padding(.vertical, 2).contentShape(Rectangle()).onTapGesture { detailMonth = month; detailCategory = category }.help("View the transactions and set a plan for this category")
                                    }
                                }
                            }
                        }
                    }
                    HStack(alignment: .top, spacing: 22) {
                        HearthCard {
                            VStack(alignment: .leading, spacing: 17) {
                                SectionHeading(title: "Upcoming", subtitle: "Confirmed · next 30 days")
                                let upcoming = FinanceEngine.upcoming(state)
                                if upcoming.isEmpty { Text("No upcoming items. Add recurring items in Settings.").font(.system(size: 12)).foregroundStyle(HearthTheme.secondary) }
                                ForEach(Array(upcoming.prefix(6))) { item in HStack { VStack(alignment: .leading, spacing: 4) { Text(item.name).font(.system(size: 12)); Text(hearthShortDate(item.date)).font(.system(size: 10)).foregroundStyle(HearthTheme.secondary) }; Spacer(); Text("\(item.isIncome ? "+" : "−")\(hearthMoney(item.amount,currency:state.accounts.first{$0.id==item.accountID}?.currency ?? state.currency,decimals:2))").font(.system(size: 12, weight: .medium)).monospacedDigit() } }
                            }
                        }
                        HearthCard {
                            VStack(alignment: .leading, spacing: 15) {
                                Image(systemName: "leaf").font(.system(size: 24, weight: .light)).foregroundStyle(HearthTheme.forest)
                                SectionHeading(title: "Left after the plan")
                                let plannedGoals = state.goals.reduce(Decimal(0)) { $0 + $1.monthlyContribution }
                                Text("\(hearthMoney(plannedGoals)) planned toward your goals each month.").font(.system(size: 13)).lineSpacing(4)
                                if overview.incomeKnown { let headroom = overview.income - overview.budgetTotal - plannedGoals; Text(headroom >= 0 ? "\(hearthMoney(headroom)) remains after your spending plan and goal contributions." : "Your plan needs \(hearthMoney(-headroom)) more income or lower commitments.").font(.system(size: 12)).foregroundStyle(headroom >= 0 ? HearthTheme.secondary : HearthTheme.coral).lineSpacing(4) }
                                else { Text("Income is incomplete, so available savings can't yet be estimated.").font(.system(size: 12)).foregroundStyle(HearthTheme.secondary) }
                                Button("View goals →") { model.selectedPage = "Goals" }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold))
                            }
                        }.frame(width: 295)
                    }
                }.padding(32)
            }.sheet(item: $detailCategory) { BudgetCategoryDetail(category: $0, month: $detailMonth) }.sheet(isPresented: $proposal) { BudgetEditor(month: month, useProposal: true) }.sheet(isPresented: $editBudget) { BudgetEditor(month: month, useProposal: false) }
        }
    }
    private func changeMonth(_ offset: Int) { month = String(FinanceDate.addingMonths(offset, to: month + "-01").prefix(7)) }
    /// The newest month at or before now that actually has posted spending.
    private func latestMonthWithSpending(_ state: FinanceState) -> String? {
        let months = Set(state.transactions.filter { $0.kind == .expense && $0.status == .posted }.map { String($0.date.prefix(7)) })
        return months.filter { $0 <= String(hearthToday().prefix(7)) }.max()
    }
    private func budgetMetric(_ label: String, amount: Decimal?, note: String, color: Color) -> some View {
        HearthCard { VStack(alignment: .leading, spacing: 12) { Eyebrow(text: label); if let amount { AmountText(amount: amount, size: 30, weight: .medium).foregroundStyle(color) } else { Text("Not yet known").font(.system(size: 24, weight: .medium)).foregroundStyle(HearthTheme.secondary) }; Text(note).font(.system(size: 10)).foregroundStyle(HearthTheme.secondary) } }
    }
    private func budgetRow(_ line: BudgetLine, state: FinanceState) -> some View {
        let spent = FinanceEngine.categorySpending(state, categoryID: line.categoryID, month: month)
        let cat = state.categories.first { $0.id == line.categoryID }
        return VStack(spacing: 12) {
            HStack(spacing: 15) {
                Image(systemName: cat?.icon ?? "tag").font(.system(size: 15)).frame(width: 37, height: 37).background(HearthTheme.raised, in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 7) {
                        Text(cat?.name ?? "Category").font(.system(size: 13, weight: .medium))
                        if line.items.count > 1 { Text("\(line.items.count) line items").font(.system(size: 9, weight: .semibold)).foregroundStyle(HearthTheme.secondary).padding(.horizontal, 6).padding(.vertical, 2).background(HearthTheme.raised, in: Capsule()) }
                    }
                    GeometryReader { geo in ZStack(alignment: .leading) { Capsule().fill(HearthTheme.raised); Capsule().fill(spent > line.planned ? HearthTheme.coral : HearthTheme.chart.opacity(0.7)).frame(width: max(0, geo.size.width * min(line.planned > 0 ? hearthNumber(spent / line.planned) : 0, 1))) } }.frame(height: 4, alignment: .leading).frame(maxWidth: 220)
                }.frame(maxWidth: .infinity, alignment: .leading)
                AmountText(amount: spent, size: 13).frame(width: 90, alignment: .trailing)
                AmountText(amount: line.planned, size: 13).foregroundStyle(HearthTheme.secondary).frame(width: 90, alignment: .trailing)
                AmountText(amount: line.planned - spent, size: 13).foregroundStyle(spent > line.planned ? HearthTheme.coral : HearthTheme.forest).frame(width: 100, alignment: .trailing)
            }
            Divider().overlay(HearthTheme.line.opacity(0.5))
        }.contentShape(Rectangle()).onTapGesture { detailMonth = month; detailCategory = cat }.help("View the transactions behind this category")
    }
}

struct BudgetOverspendCard: View {
    let month: String
    var onSelect: (FinanceCore.Category, String) -> Void
    @EnvironmentObject var model: AppModel
    private var previousMonth: String { String(FinanceDate.addingMonths(-1, to: month + "-01").prefix(7)) }
    var body: some View {
        if let state = model.state {
            let lines = state.budgets.filter { $0.month == previousMonth }
            let rows = lines.compactMap { line -> (category: FinanceCore.Category, planned: Decimal, spent: Decimal)? in
                guard let category = state.categories.first(where: { $0.id == line.categoryID }) else { return nil }
                let spent = FinanceEngine.categorySpending(state, categoryID: line.categoryID, month: previousMonth)
                guard spent > line.planned else { return nil }
                return (category, line.planned, spent)
            }.sorted { ($0.spent - $0.planned) > ($1.spent - $1.planned) }
            let totalOver = rows.reduce(Decimal(0)) { $0 + ($1.spent - $1.planned) }
            if !rows.isEmpty {
                HearthCard {
                    VStack(alignment: .leading, spacing: 17) {
                        HStack(alignment: .top) {
                            SectionHeading(title: "Over budget last month", subtitle: "\(hearthMonthLabel(previousMonth)) · planned vs. actual")
                            Spacer()
                            Pill(text: "\(rows.count) categories over", icon: "exclamationmark.triangle")
                        }
                        ForEach(rows.prefix(4), id: \.category.id) { row in
                            Button { onSelect(row.category, previousMonth) } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: row.category.icon).font(.system(size: 13)).frame(width: 32, height: 32).background(HearthTheme.raised, in: RoundedRectangle(cornerRadius: 10))
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 7) {
                                            Text(row.category.name).font(.system(size: 12, weight: .medium))
                                            Text("\(hearthMoney(row.spent - row.planned, currency: state.currency, decimals: 2)) over").font(.system(size: 10, weight: .semibold)).foregroundStyle(HearthTheme.coral)
                                        }
                                        GeometryReader { geo in
                                            let ratio = row.planned > 0 ? min(hearthNumber(row.spent / row.planned), 2) : 1
                                            let plannedWidth = geo.size.width * (ratio > 1 ? 1 / ratio : 1)
                                            ZStack(alignment: .leading) {
                                                Capsule().fill(HearthTheme.raised)
                                                if ratio > 1 {
                                                    Capsule().fill(HearthTheme.coral.opacity(0.85)).frame(width: max(2, geo.size.width * (1 - plannedWidth)))
                                                    Capsule().fill(HearthTheme.chart.opacity(0.8)).frame(width: plannedWidth)
                                                } else {
                                                    Capsule().fill(HearthTheme.chart.opacity(0.8)).frame(width: max(2, geo.size.width * ratio))
                                                }
                                            }
                                        }.frame(height: 5)
                                    }
                                    Text("\(hearthMoney(row.spent, currency: state.currency, decimals: 0)) of \(hearthMoney(row.planned, currency: state.currency, decimals: 0))").font(.system(size: 10)).foregroundStyle(HearthTheme.secondary).monospacedDigit().frame(width: 130, alignment: .trailing)
                                }
                            }.buttonStyle(.plain).help("Open \(row.category.name) to see the line items and the transactions behind it")
                            Divider().overlay(HearthTheme.line.opacity(0.4))
                        }
                        Text("\(hearthMoney(totalOver, currency: state.currency, decimals: 2)) over plan in \(hearthMonthLabel(previousMonth)). Select a category to see its line items.")
                            .font(.system(size: 10)).foregroundStyle(HearthTheme.secondary).lineSpacing(3)
                    }
                }
            }
        }
    }
}

struct BudgetEditor: View {
    let month: String
    let useProposal: Bool
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var amounts: [String: String] = [:]
    @State private var proposal: BudgetProposal?
    @State private var environmentID = ""
    @State private var originalRevisions: [String: Int] = [:]
    private func hasBreakdown(_ categoryID: String) -> Bool { (model.state?.budgets.first { $0.month == month && $0.categoryID == categoryID }?.items.count ?? 0) > 1 }
    private var valid: Bool { !amounts.isEmpty && amounts.values.allSatisfy { (hearthDecimal($0) ?? -1) >= 0 } }
    var body: some View {
        EditorFrame(title: useProposal ? "Start from your spending" : "Edit monthly plan", subtitle: hearthMonthLabel(month) + " · " + (model.activeEnvironment?.name ?? ""), saveTitle: useProposal ? "Accept this plan" : "Save monthly plan", canSave: valid, cancel: { dismiss() }, save: save) {
            VStack(alignment: .leading, spacing: 19) {
                if useProposal { Text("Based on recent complete months. Review each amount before saving.").font(.system(size: 12)).foregroundStyle(HearthTheme.secondary).lineSpacing(3) }
                ForEach(proposal?.warnings ?? [], id: \.self) { Text($0).font(.system(size: 11)).foregroundStyle(HearthTheme.coral) }
                ForEach(model.state?.categories.filter { !$0.isIncome } ?? []) { category in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack { Label(category.name, systemImage: category.icon).font(.system(size: 12)); Spacer(); TextField("0", text: Binding(get: { amounts[category.id] ?? "0" }, set: { amounts[category.id] = $0 })).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 120).disabled(hasBreakdown(category.id)) }
                        if hasBreakdown(category.id) { Text("Broken into line items — open this category to edit them.").font(.system(size: 10)).foregroundStyle(HearthTheme.secondary) }
                        else if let explanation = proposal?.lines.first(where: { $0.categoryID == category.id })?.explanation { Text(explanation).font(.system(size: 10)).foregroundStyle(HearthTheme.secondary).lineSpacing(2) }
                    }
                }
                Divider()
                HStack { Text("Total monthly plan").font(.system(size: 13, weight: .semibold)); Spacer(); AmountText(amount: amounts.values.reduce(Decimal(0)) { $0 + (hearthDecimal($1) ?? 0) }, size: 20) }
                Text("This updates only \(hearthMonthLabel(month)). Other months keep their own plan.").font(.system(size: 11)).foregroundStyle(HearthTheme.secondary)
            }
        }.onAppear {
            environmentID = model.activeEnvironment?.id ?? ""
            guard let state = model.state else { return }
            if useProposal { proposal = FinanceEngine.budgetProposal(state) }
            for category in state.categories where !category.isIncome {
                let planned = useProposal ? proposal?.lines.first { $0.categoryID == category.id }?.amount : state.budgets.first { $0.month == month && $0.categoryID == category.id }?.planned
                amounts[category.id] = Money.exactString(planned ?? 0)
                originalRevisions[category.id] = state.budgets.first { $0.month == month && $0.categoryID == category.id }?.revision ?? -1
            }
        }
    }
    private func save() {
        guard environmentID == model.activeEnvironment?.id else { model.error = "Reopen this plan in its original environment."; return }
        model.mutate(label: "Updated \(month) budget") { state in
            for (category, amount) in amounts where !hasBreakdown(category) {
                let currentRevision = state.budgets.first { $0.month == month && $0.categoryID == category }?.revision ?? -1
                guard currentRevision == originalRevisions[category] else { throw FinanceError.invalid("This month’s budget changed while you were editing. Reopen it to review the latest plan.") }
                guard let value = hearthDecimal(amount) else { throw FinanceError.invalid("Enter a valid amount for every category.") }
                if let index = state.budgets.firstIndex(where: { $0.month == month && $0.categoryID == category }) { state.budgets[index].planned=value; state.budgets[index].revision += 1 }
                else { state.budgets.append(BudgetLine(month: month, categoryID: category, planned: value)) }
            }
        }
        if model.error == nil { dismiss() }
    }
}
