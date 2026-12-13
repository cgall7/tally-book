import SwiftUI
import FinanceCore

struct NetWorthBreakdown: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack { VStack(alignment: .leading, spacing: 6) { SheetHeading(title: "Net worth"); Text("As of \(tallyToday())").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary) }; Spacer(); Button { dismiss() } label: { Image(systemName: "xmark").padding(6) }.buttonStyle(.plain).accessibilityLabel("Close").keyboardShortcut(.cancelAction) }
            if let state = model.state {
                let day = FinanceDate.today
                let amounts = AccountAmounts(state, asOf: day)
                let included = state.accounts.filter(\.includedInNetWorth)
                let missing = amounts.missingRates(included)
                Text("Net worth includes cash and holdings once. Each account uses its latest recorded value through today.")
                    .font(.callout).foregroundStyle(TallyBookTheme.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(included) { account in
                            HStack {
                                Image(systemName: account.kind.symbol).frame(width: 25).foregroundStyle(TallyBookTheme.forest)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(account.name).font(.body.weight(.medium))
                                    Text(account.valuationMode == .manual ? "Dated valuation" : account.valuationMode == .holdings ? "Cash + holdings" : "Opening balance + posted movements")
                                        .font(.caption).foregroundStyle(TallyBookTheme.secondary)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 3) {
                                    if let value = amounts.reporting[account.id] {
                                        AmountText(amount: value, size: 14, currency: state.currency)
                                    } else {
                                        Text("Missing \(account.currency) rate").font(.callout).foregroundStyle(TallyBookTheme.ochre)
                                    }
                                    if account.currency != state.currency, let original = amounts.local[account.id] {
                                        AmountText(amount: original, size: 13, currency: account.currency)
                                    }
                                }
                            }.accessibilityElement(children: .combine)
                        }
                        let excluded = state.accounts.filter { !$0.includedInNetWorth }
                        if !excluded.isEmpty {
                            Text("Excluded accounts · " + excluded.map(\.name).joined(separator: ", "))
                                .font(.caption).foregroundStyle(TallyBookTheme.secondary)
                        }
                        ForEach(included) { account in
                            if account.valuationMode == .manual,
                               account.valuationDate.map({ $0 <= day }) != true,
                               !state.valuations.contains(where: { $0.accountID == account.id && $0.date <= day }) {
                                Text("\(account.name) has no dated valuation.").font(.caption).foregroundStyle(TallyBookTheme.ochre)
                            } else if !FinanceEngine.hasBalanceCoverage(account, in: state, asOf: day) {
                                Text("Balance coverage is incomplete for \(account.name).").font(.caption).foregroundStyle(TallyBookTheme.ochre)
                            }
                        }
                    }.padding(.vertical, 4)
                }.frame(maxHeight: 350)
                Divider()
                if missing.isEmpty {
                    HStack {
                        Text("Total net worth").font(.headline)
                        Spacer()
                        AmountText(amount: FinanceEngine.overview(state, asOf: day).netWorth, size: 29, currency: state.currency)
                    }
                } else {
                    MissingRateNotice(currencies: missing, detail: "Add a dated rate to calculate total net worth.") {
                        dismiss()
                        model.openSettings(.currency)
                    }
                }
            }
            HStack{Spacer();Button("Open accounts"){model.selectedPage="Accounts";dismiss()}.buttonStyle(TallyBookButtonStyle());Button("Done"){dismiss()}.buttonStyle(TallyBookButtonStyle(prominent:true)).keyboardShortcut(.defaultAction)}
        }.padding(28).frame(width:600).background(TallyBookTheme.canvas)
    }
}

struct BudgetItemDraft: Identifiable, Equatable {
    var id: String
    var name: String
    var amount: String
}

struct BudgetCategoryDetail: View {
    let category: FinanceCore.Category
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @Binding var month: String
    @State private var drafts: [BudgetItemDraft] = []
    @State private var loadedDrafts: [BudgetItemDraft] = []
    @State private var plannedRevision = -1
    @State private var loadedMonth = ""
    @State private var environmentID = ""
    @State private var queuedMonth: String?
    @State private var confirmSwitch = false
    @State private var leavingForTransactions = false
    /// What this category owes on the transaction, honouring splits.
    private func portion(_ transaction: Transaction) -> Decimal {
        if !transaction.splits.isEmpty { return transaction.splits.filter{$0.categoryID==category.id}.reduce(Decimal(0)){$0+$1.amount} }
        return transaction.categoryID==category.id ? transaction.amount:0
    }
    private var dirty: Bool { drafts != loadedDrafts }
    private var draftTotal: Decimal { drafts.reduce(Decimal(0)) { $0 + (tallyDecimal($1.amount) ?? 0) } }
    private var namedDrafts: [BudgetItemDraft] { drafts.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (tallyDecimal($0.amount) ?? 0) != 0 } }
    /// A row is fine either way: a row with a name needs a valid amount, an unnamed row must be empty.
    private var canSave: Bool {
        drafts.allSatisfy { draft in
            let amount = tallyDecimal(draft.amount) ?? -1
            if draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return draft.amount.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || amount == 0 }
            return amount >= 0 && amount <= 1_000_000_000_000_000_000 && amount == amount.rounded(scale: 2)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    SheetHeading(title: category.name)
                    Text("Plan and transactions for this category").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary)
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").padding(6) }.buttonStyle(.plain).accessibilityLabel("Close").keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 8) {
                Button { switchMonth(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(.plain).help("Previous month")
                Text(tallyMonthLabel(month)).font(.system(size: 15, weight: .medium)).frame(width: 120)
                Button { switchMonth(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(.plain).help("Next month")
                if month != String(tallyToday().prefix(7)) {
                    Button("This month") { goTo(String(tallyToday().prefix(7))) }.buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(TallyBookTheme.forest).padding(.leading, 6)
                }
                Spacer()
            }.padding(.top, 16)
            if let state = model.state {
                let line = state.budgets.first { $0.month == month && $0.categoryID == category.id }
                let activity = FinanceEngine.monthlyActivity(state, months: [month], through: FinanceDate.today)[month]
                let spent = activity?.budgetSpent(category.id)
                Divider().padding(.vertical, 16)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack { Text("LINE ITEMS").font(.system(size:9,weight:.semibold)).tracking(1).foregroundStyle(TallyBookTheme.secondary); Spacer(); Text("\(drafts.count) line \(drafts.count == 1 ? "item":"items")").font(.system(size:10)).foregroundStyle(TallyBookTheme.secondary) }
                        Text("The category total is the sum of these lines. Editing an amount changes the plan.").font(.system(size:11)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                        VStack(spacing: 8) {
                            ForEach($drafts) { $draft in
                                HStack(spacing: 9) {
                                    TextField("Line item name", text: $draft.name).textFieldStyle(.plain).font(.system(size:12)).padding(.horizontal, 9).padding(.vertical, 7).background(TallyBookTheme.raised, in: RoundedRectangle(cornerRadius: 8))
                                    TextField("0.00", text: $draft.amount).textFieldStyle(.plain).font(.system(size:12)).monospacedDigit().multilineTextAlignment(.trailing).padding(.horizontal, 9).padding(.vertical, 7).background(TallyBookTheme.raised, in: RoundedRectangle(cornerRadius: 8)).frame(width: 105)
                                    Button { drafts.removeAll { $0.id == draft.id } } label: { Image(systemName: "minus.circle").font(.system(size:12)) }.buttonStyle(.plain).foregroundStyle(TallyBookTheme.secondary).help("Remove this line item").disabled(drafts.count <= 1)
                                }
                            }
                        }
                        Button { drafts.append(BudgetItemDraft(id: UUID().uuidString, name: "", amount: "")) } label: { Label("Add line item", systemImage: "plus") }.buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(TallyBookTheme.forest)
                        HStack { Text("Planned total").font(.system(size:12,weight:.medium)); Spacer(); AmountText(amount: draftTotal, size: 13, currency: state.currency).frame(width: 105, alignment: .trailing) }
                        HStack {
                            Text("Posted spending")
                            Spacer()
                            if let spent { AmountText(amount: spent, size: 13, currency: state.currency) }
                            else if activity?.missingExpenseConversion == true {
                                Text("Missing exchange rate this month").foregroundStyle(TallyBookTheme.ochre)
                            } else { Text("No posted expenses").foregroundStyle(TallyBookTheme.secondary) }
                        }.font(.callout)
                        if !canSave {
                            Text("Give each item a name and a nonnegative amount with up to two decimal places.")
                                .font(.callout).foregroundStyle(TallyBookTheme.coral)
                        }
                        if line?.planned != nil && line?.planned != draftTotal { Text("Saving moves this category from \(tallyMoney(line?.planned ?? 0, currency: state.currency, decimals: 2)) to \(tallyMoney(draftTotal, currency: state.currency, decimals: 2)).").font(.system(size:10)).foregroundStyle(TallyBookTheme.coral) }
                    }
                }.frame(maxHeight: 240)
                Divider().padding(.vertical, 16)
                transactions(state: state, spent: spent)
            }
            Spacer(minLength: 12)
            HStack {
                Button("Open posted expenses") {
                    if dirty { leavingForTransactions = true; confirmSwitch = true }
                    else { openPostedExpenses() }
                }.buttonStyle(TallyBookButtonStyle()).disabled(month > FinanceDate.currentMonth)
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(TallyBookButtonStyle())
                Button("Save breakdown") { save() }.buttonStyle(TallyBookButtonStyle(prominent: true)).disabled(!dirty || !canSave || loadedMonth != month).keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 620, height: 660)
        .background(TallyBookTheme.canvas)
        .task(id: month) { load() }
        .alert("Discard unsaved line items?", isPresented: $confirmSwitch) {
            Button("Discard changes", role: .destructive) {
                if leavingForTransactions { openPostedExpenses() }
                else if let target = queuedMonth { applyMonth(target) }
                queuedMonth = nil
                leavingForTransactions = false
            }
            Button("Keep editing", role: .cancel) { queuedMonth = nil; leavingForTransactions = false }
        } message: {
            Text("Your changes to this month’s plan have not been saved.")
        }
    }
    private func openPostedExpenses() {
        guard month <= FinanceDate.currentMonth else { return }
        model.openTransactions(.init(name: "", categoryID: category.id, kind: "expense", status: "posted",
                                     startDate: month + "-01", endDate: min(FinanceDate.today, FinanceDate.endOfMonth(month))))
        dismiss()
    }

    @ViewBuilder private func transactions(state: FinanceState, spent: Decimal?) -> some View {
        let matches = state.transactions.filter { transaction in
            transaction.kind == .expense && FinanceDate.month(transaction.date) == month &&
            (transaction.splits.isEmpty ? transaction.categoryID == category.id : transaction.splits.contains { $0.categoryID == category.id })
        }.sorted { $0.date > $1.date }
        let today = FinanceDate.today
        let posted = matches.filter { $0.status == .posted && $0.date <= today }
        let pending = matches.filter { $0.status != .posted || $0.date > today }
        let total = spent.map { tallyMoney($0, currency: state.currency, decimals: 2) } ?? "—"
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("TRANSACTIONS").font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(TallyBookTheme.secondary)
                Spacer()
                Text(posted.isEmpty ? "No posted expenses" : "\(posted.count) posted · \(total)").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
            }
            if posted.isEmpty && pending.isEmpty {
                Text("No transactions in this category for \(tallyMonthLabel(month)).").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
                if let other = nearbyMonthWithSpend(state: state) {
                    Button("Show \(tallyMonthLabel(other))") { goTo(other) }.buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(TallyBookTheme.forest)
                }
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(posted) { transaction in row(transaction, state: state, pending: false) }
                        ForEach(pending) { transaction in row(transaction, state: state, pending: true) }
                    }
                }.frame(maxHeight: 200)
                if !pending.isEmpty { Text("Pending and future transactions are excluded from spending through today.").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary) }
            }
        }
    }
    private func row(_ transaction: Transaction, state: FinanceState, pending: Bool) -> some View {
        let currency = state.accounts.first { $0.id == transaction.accountID }?.currency ?? state.currency
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(transaction.merchant).font(.system(size: 12, weight: .medium))
                        if pending { Text(transaction.status == .posted ? "Future" : "Pending").font(.system(size: 9, weight: .semibold)).foregroundStyle(TallyBookTheme.secondary).padding(.horizontal, 5).padding(.vertical, 1).background(TallyBookTheme.raised, in: Capsule()) }
                    }
                    Text(tallyShortDate(transaction.date) + (transaction.splits.isEmpty ? "" : " · Split purchase") + " · " + (state.accounts.first { $0.id == transaction.accountID }?.name ?? "")).font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                }
                Spacer()
                Text(tallyMoney(portion(transaction), currency: currency, decimals: 2)).font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(pending ? TallyBookTheme.secondary : TallyBookTheme.ink)
            }.padding(.vertical, 8)
            Divider().overlay(TallyBookTheme.line.opacity(0.4))
        }
    }
    private func nearbyMonthWithSpend(state: FinanceState) -> String? {
        let today = FinanceDate.today
        for offset in [-1, -2, -3, 1] {
            let candidate = String(FinanceDate.addingMonths(offset, to: month + "-01").prefix(7))
            let has = state.transactions.contains { $0.kind == .expense && $0.status == .posted && $0.date <= today && String($0.date.prefix(7)) == candidate && portion($0) != 0 }
            if has { return candidate }
        }
        return nil
    }
    private func switchMonth(_ offset: Int) { goTo(String(FinanceDate.addingMonths(offset, to: month + "-01").prefix(7))) }
    private func goTo(_ target: String) {
        guard target != month else { return }
        if dirty { queuedMonth = target; confirmSwitch = true } else { applyMonth(target) }
    }
    private func applyMonth(_ target: String) { month = target; loadedMonth = "" }
    private func load() {
        guard let state = model.state else { return }
        environmentID = model.activeEnvironment?.id ?? environmentID
        let line = state.budgets.first { $0.month == month && $0.categoryID == category.id }
        plannedRevision = line?.revision ?? -1
        let items = line?.items ?? []
        if items.isEmpty {
            // A lump sum starts as one editable row so the owner can name it or split it apart.
            drafts = [BudgetItemDraft(id: UUID().uuidString, name: category.name, amount: Money.exactString(line?.planned ?? 0))]
        } else {
            drafts = items.map { BudgetItemDraft(id: $0.id, name: $0.name, amount: Money.exactString($0.amount)) }
        }
        loadedDrafts = drafts
        loadedMonth = month
    }
    private func save() {
        guard dirty && canSave && loadedMonth == month else { return }
        guard environmentID == model.activeEnvironment?.id else { model.error = "Reopen this category in its original environment."; return }
        var items: [BudgetItem] = []
        for draft in namedDrafts {
            guard let amount = tallyDecimal(draft.amount), amount >= 0 else { model.error = "Enter a valid amount for every line item."; return }
            let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { model.error = "Give every line item a name."; return }
            items.append(BudgetItem(id: draft.id, name: name, amount: amount))
        }
        // One item named after the category is just a lump sum, so don't store a redundant breakdown.
        if items.count == 1, items[0].name.caseInsensitiveCompare(category.name) == .orderedSame { items = [] }
        let total = draftTotal
        let revision = plannedRevision
        model.mutate(label: "Updated \(month) \(category.name) breakdown") { state in
            let index = state.budgets.firstIndex { $0.month == month && $0.categoryID == category.id }
            guard (index.map { state.budgets[$0].revision } ?? -1) == revision else { throw FinanceError.invalid("This month’s plan changed while you were editing. Reopen the category to review the latest numbers.") }
            if let index {
                state.budgets[index].items = items
                state.budgets[index].planned = total
                state.budgets[index].revision += 1
            } else {
                state.budgets.append(BudgetLine(month: month, categoryID: category.id, planned: total, items: items))
            }
        }
        if model.error == nil { dismiss() }
    }
}
