import SwiftUI
import FinanceCore

extension FinanceEngine.MonthlyActivity {
    /// A net zero needs posted evidence. Never present a partial converted amount as the total.
    func budgetSpent(_ categoryID: String) -> Decimal? {
        recordedSpending == nil ? nil : spendingByCategory[categoryID]
    }
}

struct BudgetView: View {
    @EnvironmentObject var model: AppModel
    @State private var month = String(tallyToday().prefix(7))
    @State private var proposal = false
    @State private var hasSuggestions = false
    @State private var editBudget = false
    @State private var detailCategory: FinanceCore.Category?
    @State private var detailMonth = String(tallyToday().prefix(7))
    var body: some View {
        if let state = model.state {
            let overview = FinanceEngine.overview(state, month: month)
            let activity = FinanceEngine.monthlyActivity(state, months: [month], through: overview.asOf)[month]
            let lines = state.budgets.filter { $0.month == month }
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    HStack {
                        PageHeading(title: "Budget", subtitle: "Plan vs. actual by category")
                        Spacer()
                        if hasSuggestions {
                            Button { proposal = true } label: { Label("Build from my spending", systemImage: "sparkles") }
                                .buttonStyle(TallyBookButtonStyle(prominent: true))
                        }
                    }
                    HStack(spacing: 12) {
                        Button { changeMonth(-1) } label: { Image(systemName: "chevron.left") }
                            .accessibilityLabel("Previous month")
                        Text(tallyMonthLabel(month)).font(.system(size: 16, weight: .medium)).fixedSize().frame(minWidth: 135)
                        Button { changeMonth(1) } label: { Image(systemName: "chevron.right") }
                            .accessibilityLabel("Next month")
                        if month != FinanceDate.currentMonth {
                            Button("This month") { month = FinanceDate.currentMonth }.buttonStyle(.link)
                        }
                        Spacer()
                        Button(lines.isEmpty ? "Create monthly plan" : "Edit monthly plan") { editBudget = true }
                            .buttonStyle(TallyBookButtonStyle(prominent: !hasSuggestions))
                    }
                    if (activity?.expenseCount ?? 0) == 0, let latest = latestMonthWithSpending(state, through: overview.asOf), latest != month {
                        Button { month = latest } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "info.circle").font(.system(size: 11))
                                Text("No posted expenses in \(tallyMonthLabel(month)). Show \(tallyMonthLabel(latest)) →")
                                    .font(.callout)
                            }.foregroundStyle(TallyBookTheme.secondary)
                        }.buttonStyle(.plain).help("Jump to the most recent month with spending")
                    }
                    if !lines.isEmpty || (activity?.expenseCount ?? 0) > 0 || activity?.income != nil {
                        BudgetBreakdownCard(state: state, overview: overview, activity: activity).id(month)
                    }
                    if activity?.missingConversion == true {
                        Button("Open exchange rates →") { model.openSettings(.currency) }.buttonStyle(.link)
                    }
                    monthlyPlan(state, lines: lines, activity: activity)
                    BudgetOverspendCard(month: month, onSelect: { category, cardMonth in
                        detailMonth = cardMonth
                        detailCategory = category
                    })
                    if month == FinanceDate.currentMonth && (model.hasActiveAccounts || !lines.isEmpty) {
                        HStack(alignment: .top, spacing: 22) {
                            TallyBookCard {
                                VStack(alignment: .leading, spacing: 17) {
                                    SectionHeading(title: "Upcoming", subtitle: "Confirmed · next 30 days")
                                    let upcoming = FinanceEngine.upcoming(state)
                                    if upcoming.isEmpty {
                                        Text("No upcoming items.").foregroundStyle(TallyBookTheme.secondary)
                                        if model.hasActiveAccounts {
                                            Button("Manage recurring items →") { model.openSettings(.recurring) }.buttonStyle(.link)
                                        } else {
                                            Button("Add an account →") { model.selectedPage = "Accounts" }.buttonStyle(.link)
                                        }
                                    }
                                    ForEach(Array(upcoming.prefix(6))) { item in HStack { VStack(alignment: .leading, spacing: 4) { Text(item.name).font(.system(size: 12)); Text(tallyShortDate(item.date)).font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary) }; Spacer(); Text("\(item.isIncome ? "+" : "−")\(tallyMoney(item.amount,currency:state.accounts.first{$0.id==item.accountID}?.currency ?? state.currency,decimals:2))").font(.system(size: 12, weight: .medium)).monospacedDigit() } }
                                }
                            }
                            TallyBookCard {
                                VStack(alignment: .leading, spacing: 15) {
                                    Image(systemName: "leaf").font(.system(size: 24, weight: .light)).foregroundStyle(TallyBookTheme.forest)
                                    SectionHeading(title: "Income vs. commitments")
                                    let plannedGoals = state.goals.reduce(Decimal(0)) { $0 + $1.monthlyContribution }
                                    Text("\(tallyMoney(plannedGoals, currency: state.currency, decimals: 2)) planned toward your goals each month.").font(.system(size: 13)).lineSpacing(4)
                                    if lines.isEmpty {
                                        Text("Create a monthly plan to compare your commitments with recorded income.").font(.callout)
                                    } else if overview.incomeKnown {
                                        let headroom = overview.income - overview.budgetTotal - plannedGoals
                                        let difference = tallyMoney(abs(headroom), currency: state.currency, decimals: 2)
                                        Text(headroom == 0 ? "Recorded income exactly covers the plan and goal contributions." : headroom > 0
                                             ? "Recorded income exceeds the plan and goal contributions by \(difference)."
                                             : "Recorded income is \(difference) short of the plan and goal contributions.")
                                            .font(.callout)
                                            .foregroundStyle(headroom >= 0 ? TallyBookTheme.secondary : TallyBookTheme.coral)
                                    } else {
                                        Text("Record income to compare it with your plan.")
                                            .font(.callout).foregroundStyle(TallyBookTheme.secondary)
                                    }
                                    Button("View goals →") { model.selectedPage = "Goals" }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold))
                                }
                            }.frame(width: 295)
                        }
                    }
                }.padding(32)
            }
            .task(id: "\(model.currentStore?.document.revision ?? 0)-\(overview.asOf)-\(month)") {
                let selected = month
                let available = await Task.detached(priority: .userInitiated) {
                    MonthlyPlanDraft(state: state, month: selected, useProposal: true).hasSuggestions
                }.value
                if !Task.isCancelled { hasSuggestions = available }
            }
            .sheet(item: $detailCategory) { BudgetCategoryDetail(category: $0, month: $detailMonth) }
            .sheet(isPresented: $proposal) { BudgetEditor(month: month, useProposal: true) }
            .sheet(isPresented: $editBudget) { BudgetEditor(month: month, useProposal: false) }
        }
    }
    private func changeMonth(_ offset: Int) { month = String(FinanceDate.addingMonths(offset, to: month + "-01").prefix(7)) }
    /// The newest month at or before now that actually has posted spending.
    private func latestMonthWithSpending(_ state: FinanceState, through day: String) -> String? {
        state.transactions.lazy.filter { $0.kind == .expense && $0.status == .posted && $0.date <= day }
            .map { FinanceDate.month($0.date) }.max()
    }

    private func monthlyPlan(_ state: FinanceState, lines: [BudgetLine], activity: FinanceEngine.MonthlyActivity?) -> some View {
        let planned = Set(lines.map(\.categoryID))
        let unplanned = state.categories.filter { !planned.contains($0.id) && activity?.spendingByCategory[$0.id] != nil }
        return TallyBookCard {
            VStack(alignment: .leading, spacing: 17) {
                SectionHeading(title: "Monthly plan", subtitle: lines.isEmpty ? nil : "Select a category to see transactions or edit line items.")
                if lines.isEmpty {
                    Text("Set an amount for each category you want to track. You can start before adding any transactions.")
                    if !hasSuggestions {
                        Text("Spending suggestions use categorized expenses from the last three completed months.")
                            .font(.callout).foregroundStyle(TallyBookTheme.secondary)
                    }
                } else {
                    HStack(spacing: 15) {
                        Text("Category").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Spent").frame(width: 90, alignment: .trailing)
                        Text("Planned").frame(width: 90, alignment: .trailing)
                        Text("Remaining").frame(width: 100, alignment: .trailing)
                    }.font(.caption.weight(.semibold)).foregroundStyle(TallyBookTheme.secondary)
                    ForEach(lines.sorted { $0.planned > $1.planned }) { line in
                        budgetRow(line, state: state, spent: activity?.budgetSpent(line.categoryID))
                    }
                }
                if !unplanned.isEmpty {
                    SectionHeading(title: "Activity without a plan", subtitle: "Select a category to see its spending or set a target.")
                    ForEach(unplanned) { category in
                        Button {
                            detailMonth = month
                            detailCategory = category
                        } label: {
                            HStack(spacing: 15) {
                                Image(systemName: category.icon).frame(width: 37, height: 37)
                                    .background(TallyBookTheme.raised, in: RoundedRectangle(cornerRadius: 11))
                                Text(category.name).font(.body.weight(.medium))
                                Spacer()
                                if let amount = activity?.budgetSpent(category.id) {
                                    AmountText(amount: amount, size: 13, currency: state.currency)
                                } else { Text("—") }
                                Image(systemName: "chevron.right").foregroundStyle(TallyBookTheme.secondary)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                if let count = activity?.uncategorizedCount, count > 0 {
                    Button("Review posted expenses · \(count) without a category") {
                        var filter = SavedTransactionFilter(name: "", kind: "expense", status: "posted",
                            startDate: month + "-01", endDate: min(FinanceDate.today, FinanceDate.endOfMonth(month)))
                        filter.reviewOnly = true
                        model.openTransactions(filter)
                    }.buttonStyle(.link)
                }
                if activity?.missingExpenseConversion == true || lines.contains(where: { activity?.budgetSpent($0.categoryID) == nil }) {
                    Text("A dash means there are no posted expenses in that category or the month needs exchange rates.")
                        .font(.callout).foregroundStyle(TallyBookTheme.secondary)
                }
            }
        }
    }

    private func budgetRow(_ line: BudgetLine, state: FinanceState, spent: Decimal?) -> some View {
        let cat = state.categories.first { $0.id == line.categoryID }
        return Button {
            detailMonth = month
            detailCategory = cat
        } label: {
            VStack(spacing: 12) {
                HStack(spacing: 15) {
                    Image(systemName: cat?.icon ?? "tag").font(.system(size: 15)).frame(width: 37, height: 37).background(TallyBookTheme.raised, in: RoundedRectangle(cornerRadius: 11))
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 7) {
                            Text(cat?.name ?? "Category").font(.system(size: 13, weight: .medium))
                            if !line.items.isEmpty { Text(line.items.count == 1 ? "1 line item" : "\(line.items.count) line items").font(.system(size: 9, weight: .semibold)).foregroundStyle(TallyBookTheme.secondary).padding(.horizontal, 6).padding(.vertical, 2).background(TallyBookTheme.raised, in: Capsule()) }
                        }
                        if let spent, line.planned > 0 { GeometryReader { geo in ZStack(alignment: .leading) { Capsule().fill(TallyBookTheme.raised); Capsule().fill(spent > line.planned ? TallyBookTheme.coral : TallyBookTheme.chart.opacity(0.7)).frame(width: max(0, geo.size.width * min(line.planned > 0 ? tallyNumber(spent / line.planned) : 0, 1))) } }.frame(height: 4, alignment: .leading).frame(maxWidth: 220) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Group {
                        if let spent { AmountText(amount: spent, size: 13, currency: state.currency) }
                        else { Text("—").foregroundStyle(TallyBookTheme.secondary) }
                    }.frame(width: 90, alignment: .trailing)
                    AmountText(amount: line.planned, size: 13, currency: state.currency).foregroundStyle(TallyBookTheme.secondary).frame(width: 90, alignment: .trailing)
                    Group {
                        if let spent {
                            AmountText(amount: line.planned - spent, size: 13, currency: state.currency)
                                .foregroundStyle(spent > line.planned ? TallyBookTheme.coral : TallyBookTheme.forest)
                        } else { Text("—").foregroundStyle(TallyBookTheme.secondary) }
                    }.frame(width: 100, alignment: .trailing)
                }
                Divider().overlay(TallyBookTheme.line.opacity(0.5))
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help("View the transactions behind this category")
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
            let activity = FinanceEngine.monthlyActivity(state, months: [previousMonth], through: FinanceDate.today)[previousMonth]
            let rows = lines.compactMap { line -> (category: FinanceCore.Category, planned: Decimal, spent: Decimal)? in
                guard let category = state.categories.first(where: { $0.id == line.categoryID }) else { return nil }
                guard let spent = activity?.budgetSpent(line.categoryID), spent > line.planned else { return nil }
                return (category, line.planned, spent)
            }.sorted { ($0.spent - $0.planned) > ($1.spent - $1.planned) }
            let totalOver = rows.reduce(Decimal(0)) { $0 + ($1.spent - $1.planned) }
            if !rows.isEmpty {
                TallyBookCard {
                    VStack(alignment: .leading, spacing: 17) {
                        HStack(alignment: .top) {
                            SectionHeading(title: "Over plan in \(tallyMonthLabel(previousMonth))", subtitle: "Categories above their targets")
                            Spacer()
                            Pill(text: rows.count == 1 ? "1 category over" : "\(rows.count) categories over", icon: "exclamationmark.triangle")
                        }
                        ForEach(rows, id: \.category.id) { row in
                            Button { onSelect(row.category, previousMonth) } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: row.category.icon).font(.system(size: 13)).frame(width: 32, height: 32).background(TallyBookTheme.raised, in: RoundedRectangle(cornerRadius: 10))
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 7) {
                                            Text(row.category.name).font(.system(size: 12, weight: .medium))
                                            Text("\(tallyMoney(row.spent - row.planned, currency: state.currency, decimals: 2)) over").font(.system(size: 10, weight: .semibold)).foregroundStyle(TallyBookTheme.coral)
                                        }
                                        GeometryReader { geo in
                                            let portion = tallyNumber(row.planned / row.spent)
                                            ZStack(alignment: .leading) {
                                                Capsule().fill(TallyBookTheme.coral.opacity(0.85))
                                                Capsule().fill(TallyBookTheme.chart)
                                                    .frame(width: geo.size.width * portion)
                                            }
                                        }.frame(height: 5)
                                    }
                                    Text("\(tallyMoney(row.spent, currency: state.currency, decimals: 2)) of \(tallyMoney(row.planned, currency: state.currency, decimals: 2))").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary).monospacedDigit().frame(width: 130, alignment: .trailing)
                                }
                            }.buttonStyle(.plain).help("Open \(row.category.name) to see the line items and the transactions behind it")
                            Divider().overlay(TallyBookTheme.line.opacity(0.4))
                        }
                        Text("\(tallyMoney(totalOver, currency: state.currency, decimals: 2)) over across these categories in \(tallyMonthLabel(previousMonth)).")
                            .font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                    }
                }
            }
        }
    }
}

/// Blank fields leave unplanned categories alone. Explicit zeros are intentional targets.
struct MonthlyPlanDraft {
    let month: String
    let original: [String: BudgetLine]
    let proposal: BudgetProposal?
    var amounts: [String: String]

    init(state: FinanceState, month: String, useProposal: Bool, asOf: String = FinanceDate.today) {
        self.month = month
        let existing = Dictionary(uniqueKeysWithValues: state.budgets.filter { $0.month == month }.map { ($0.categoryID, $0) })
        original = existing
        let suggestion = useProposal ? FinanceEngine.budgetProposal(state, asOf: asOf) : nil
        proposal = suggestion
        var values = existing.mapValues { Money.exactString($0.planned) }
        for line in suggestion?.lines ?? [] where existing[line.categoryID] == nil && line.amount > 0 {
            values[line.categoryID] = Money.exactString(line.amount)
        }
        amounts = values
    }

    var hasSuggestions: Bool {
        proposal?.lines.contains { line in
            guard line.amount > 0 else { return false }
            guard let existing = original[line.categoryID] else { return true }
            return existing.items.isEmpty && existing.planned != line.amount
        } == true
    }

    func validField(_ id: String) -> Bool {
        let text = amounts[id] ?? ""
        if text.isEmpty { return original[id] == nil }
        if let existing = original[id], text == Money.exactString(existing.planned) { return true }
        guard let amount = tallyDecimal(text) else { return false }
        return amount >= 0 && amount <= 1_000_000_000_000_000_000 && amount == amount.rounded(scale: 2)
    }

    var valid: Bool { amounts.keys.allSatisfy(validField) }
    var hasChanges: Bool {
        amounts.contains { id, text in
            guard !text.isEmpty, let amount = tallyDecimal(text) else { return false }
            return original[id]?.planned != amount
        }
    }

    func apply(to state: inout FinanceState) throws {
        guard valid, hasChanges else { throw FinanceError.invalid("Enter an amount to update your plan.") }
        let current = Dictionary(uniqueKeysWithValues: state.budgets.filter { $0.month == month }.map { ($0.categoryID, $0) })
        guard current == original else { throw FinanceError.invalid("The plan changed while you were editing. Reopen it to review the latest amounts.") }
        for (category, text) in amounts where !text.isEmpty {
            guard let value = tallyDecimal(text), value != original[category]?.planned else { continue }
            if let index = state.budgets.firstIndex(where: { $0.month == month && $0.categoryID == category }) {
                guard state.budgets[index].items.isEmpty else { throw FinanceError.invalid("Edit the line items in this category first.") }
                state.budgets[index].planned = value
                state.budgets[index].revision += 1
            } else {
                state.budgets.append(BudgetLine(month: month, categoryID: category, planned: value))
            }
        }
    }
}

struct BudgetEditor: View {
    let month: String
    let useProposal: Bool
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var draft: MonthlyPlanDraft?
    @State private var environmentID = ""

    var body: some View {
        EditorFrame(title: useProposal ? "Review spending suggestions" : "Monthly plan",
                    subtitle: tallyMonthLabel(month) + " · " + (model.activeEnvironment?.name ?? ""),
                    saveTitle: "Save monthly plan", canSave: draft?.valid == true && draft?.hasChanges == true,
                    guidance: guidance, cancel: { dismiss() }, save: save) {
            if let draft, let state = model.state {
                VStack(alignment: .leading, spacing: 17) {
                    if let proposal = draft.proposal {
                        Text("Suggestions fill unplanned categories. Your current targets stay in place until you choose a new amount.")
                            .font(.callout)
                        ForEach(proposal.warnings, id: \.self) { warning in
                            Text(warning).font(.callout).foregroundStyle(TallyBookTheme.secondary)
                        }
                    }
                    Text("Plan in \(state.currency). Leave new categories blank to skip them. Enter 0 to set a zero target.")
                        .font(.callout).foregroundStyle(TallyBookTheme.secondary)
                    ForEach(state.categories.filter { !$0.isIncome }) { category in
                        field(category, draft: draft, currency: state.currency)
                    }
                    Divider()
                    HStack {
                        Text("Total monthly plan").font(.headline)
                        Spacer()
                        if draft.valid {
                            AmountText(amount: draft.amounts.values.compactMap(tallyDecimal).reduce(0,+), size: 20, currency: state.currency)
                        } else { Text("—") }
                    }
                }
            }
        }.onAppear {
            guard draft == nil, let state = model.state else { return }
            environmentID = model.activeEnvironment?.id ?? ""
            draft = MonthlyPlanDraft(state: state, month: month, useProposal: useProposal)
        }
    }

    private var guidance: String? {
        guard let draft else { return nil }
        if !draft.valid { return "Check the highlighted amounts. Use a value such as 1,234.56." }
        if !draft.hasChanges { return "Enter or change a category amount to save." }
        return nil
    }

    private func field(_ category: FinanceCore.Category, draft current: MonthlyPlanDraft, currency: String) -> some View {
        let id = category.id
        let breakdown = current.original[id]?.items.isEmpty == false
        let text = current.amounts[id] ?? ""
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label(category.name, systemImage: category.icon)
                Spacer()
                TextField("Unplanned", text: Binding(get: { draft?.amounts[id] ?? "" }, set: { draft?.amounts[id] = $0 }))
                    .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).monospacedDigit()
                    .accessibilityLabel("Monthly target for \(category.name) in \(currency)").frame(width: 128)
                    .disabled(breakdown)
            }
            if !current.validField(id) {
                Text("Enter zero or more with up to two decimal places.").foregroundStyle(TallyBookTheme.coral)
            } else if breakdown {
                Text("Open this category in Budget to edit its line items.").foregroundStyle(TallyBookTheme.secondary)
            } else if let suggestion = current.proposal?.lines.first(where: { $0.categoryID == id && $0.amount > 0 }) {
                let label = tallyMoney(suggestion.amount, currency: currency)
                HStack {
                    Text("Median of \(suggestion.sampleMonths) recorded \(suggestion.sampleMonths == 1 ? "month" : "months") · \(label)")
                        .foregroundStyle(TallyBookTheme.secondary)
                    if tallyDecimal(text) != suggestion.amount {
                        Button("Use \(label)") { draft?.amounts[id] = Money.exactString(suggestion.amount) }.buttonStyle(.link)
                    }
                }.font(.callout)
            }
        }
    }

    private func save() {
        guard let draft, environmentID == model.activeEnvironment?.id else { model.error = "Reopen this plan in its original environment."; return }
        model.mutate(label: "Updated \(month) budget") { state in try draft.apply(to: &state) }
        if model.error == nil { dismiss() }
    }
}
