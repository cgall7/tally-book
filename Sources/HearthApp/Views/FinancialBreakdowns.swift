import SwiftUI
import FinanceCore

struct NetWorthBreakdown: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack { VStack(alignment: .leading, spacing: 6) { Text("Every number has a story.").font(.system(size: 25, weight: .medium)); Text("Net worth · as of \(hearthToday())").font(.system(size: 12)).foregroundStyle(HearthTheme.secondary) }; Spacer(); Button { dismiss() } label: { Image(systemName: "xmark") }.buttonStyle(.plain) }
            if let state = model.state {
                Text("Included asset balances minus liabilities. Investment balances include cash and current holdings once. Each valuation uses its recorded date.").font(.system(size: 12)).foregroundStyle(HearthTheme.secondary).lineSpacing(3)
                ScrollView {
                    VStack(spacing: 16) {
                        ForEach(state.accounts.filter { $0.includedInNetWorth }) { account in
                            let value=FinanceEngine.balance(account,in:state)
                            let converted=FinanceEngine.converted(value,from:account.currency,in:state,asOf:hearthToday())
                            HStack { Image(systemName:account.kind.symbol).frame(width:25).foregroundStyle(HearthTheme.forest); VStack(alignment:.leading,spacing:4){ Text(account.name).font(.system(size:12,weight:.medium)); Text(account.valuationMode == .manual ? "Dated valuation" : account.valuationMode == .holdings ? "Cash + holdings" : "Opening balance + posted movements").font(.system(size:10)).foregroundStyle(HearthTheme.secondary) };Spacer();if let converted { AmountText(amount:converted,size:14,currency:state.currency) }else{Text("Exchange rate missing").font(.system(size:11)).foregroundStyle(HearthTheme.coral)} }
                        }
                    }.padding(.vertical,4)
                }.frame(maxHeight:350)
                Divider()
                HStack { Text("Total net worth").font(.system(size:14,weight:.semibold));Spacer();AmountText(amount:FinanceEngine.overview(state).netWorth,size:29,currency:state.currency) }
                let excluded=state.accounts.filter{!$0.includedInNetWorth}
                if !excluded.isEmpty { Text("Excluded: " + excluded.map(\.name).joined(separator:", ")).font(.system(size:10)).foregroundStyle(HearthTheme.secondary) }
                ForEach(FinanceEngine.overview(state).warnings,id:\.self) { Text($0).font(.system(size:10)).foregroundStyle(HearthTheme.coral) }
            }
            HStack{Spacer();Button("Open accounts"){model.selectedPage="Accounts";dismiss()}.buttonStyle(HearthButtonStyle());Button("Done"){dismiss()}.buttonStyle(HearthButtonStyle(prominent:true)).keyboardShortcut(.defaultAction)}
        }.padding(28).frame(width:600).background(HearthTheme.canvas)
    }
}

struct BudgetItemDraft: Identifiable, Equatable {
    var id: String
    var name: String
    var amount: String
}

struct BudgetCategoryDetail: View {
    let category: FinanceCore.Category
    let month: String
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var drafts: [BudgetItemDraft] = []
    @State private var plannedRevision = -1
    @State private var loaded = false
    @State private var environmentID = ""
    private func portion(_ transaction: Transaction) -> Decimal {
        if !transaction.splits.isEmpty { return transaction.splits.filter{$0.categoryID==category.id}.reduce(Decimal(0)){$0+$1.amount} }
        return transaction.categoryID==category.id ? transaction.amount:0
    }
    private var draftTotal: Decimal { drafts.reduce(Decimal(0)) { $0 + (hearthDecimal($1.amount) ?? 0) } }
    private var namedDrafts: [BudgetItemDraft] { drafts.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (hearthDecimal($0.amount) ?? 0) != 0 } }
    /// A row is fine either way: a row with a name needs a valid amount, an unnamed row must be empty.
    private var canSave: Bool {
        drafts.allSatisfy { draft in
            let amount = hearthDecimal(draft.amount) ?? -1
            if draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return draft.amount.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || amount == 0 }
            return amount >= 0
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:20){
            HStack{VStack(alignment:.leading,spacing:6){Text(category.name).font(.system(size:25,weight:.medium));Text(hearthMonthLabel(month)).font(.system(size:12)).foregroundStyle(HearthTheme.secondary)};Spacer();Button{dismiss()}label:{Image(systemName:"xmark")}.buttonStyle(.plain)}
            if let state=model.state{
                let line = state.budgets.first { $0.month == month && $0.categoryID == category.id }
                let spent = FinanceEngine.categorySpending(state, categoryID: category.id, month: month)
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        VStack(alignment: .leading, spacing: 13) {
                            HStack { Text("WHAT MAKES UP THIS PLAN").font(.system(size:9,weight:.semibold)).tracking(1).foregroundStyle(HearthTheme.secondary); Spacer(); Text("\(drafts.count) line \(drafts.count == 1 ? "item":"items")").font(.system(size:10)).foregroundStyle(HearthTheme.secondary) }
                            Text("Name each commitment — the mortgage, the car payment, the phone bill. The category total is the sum of these, so editing an amount here changes the plan.").font(.system(size:11)).foregroundStyle(HearthTheme.secondary).lineSpacing(3)
                            VStack(spacing: 8) {
                                ForEach($drafts) { $draft in
                                    HStack(spacing: 9) {
                                        TextField("Line item name", text: $draft.name).textFieldStyle(.plain).font(.system(size:12)).padding(.horizontal, 9).padding(.vertical, 7).background(HearthTheme.raised, in: RoundedRectangle(cornerRadius: 8))
                                        TextField("0.00", text: $draft.amount).textFieldStyle(.plain).font(.system(size:12)).monospacedDigit().multilineTextAlignment(.trailing).padding(.horizontal, 9).padding(.vertical, 7).background(HearthTheme.raised, in: RoundedRectangle(cornerRadius: 8)).frame(width: 105)
                                        Button { drafts.removeAll { $0.id == draft.id } } label: { Image(systemName: "minus.circle").font(.system(size:12)) }.buttonStyle(.plain).foregroundStyle(HearthTheme.secondary).help("Remove this line item").disabled(drafts.count <= 1)
                                    }
                                }
                            }
                            Button { drafts.append(BudgetItemDraft(id: UUID().uuidString, name: "", amount: "")) } label: { Label("Add line item", systemImage: "plus") }.buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(HearthTheme.forest)
                        }
                        Divider()
                        VStack(alignment: .leading, spacing: 15) {
                            HStack { Text("PLANNED").frame(maxWidth: .infinity, alignment: .leading); Text("ACTUAL").frame(width: 90, alignment: .trailing) }.font(.system(size:9,weight:.semibold)).tracking(1).foregroundStyle(HearthTheme.secondary)
                            HStack { Text("This category").font(.system(size:12,weight:.medium)).frame(maxWidth: .infinity, alignment: .leading); AmountText(amount: draftTotal, size: 13).frame(width: 90, alignment: .trailing); AmountText(amount: spent, size: 13).frame(width: 90, alignment: .trailing) }
                            if line?.planned != nil && line?.planned != draftTotal { Text("Saving moves this category from \(hearthMoney(line?.planned ?? 0, currency: state.currency, decimals: 2)) to \(hearthMoney(draftTotal, currency: state.currency, decimals: 2)).").font(.system(size:10)).foregroundStyle(HearthTheme.coral) }
                        }
                        Divider()
                        VStack(alignment: .leading, spacing: 13) {
                            Text("POSTED IN THIS CATEGORY").font(.system(size:9,weight:.semibold)).tracking(1).foregroundStyle(HearthTheme.secondary)
                            let rows=state.transactions.filter{$0.kind == .expense && $0.status == .posted && String($0.date.prefix(7))==month && portion($0) != 0}.sorted{$0.date>$1.date}
                            if rows.isEmpty { Text("No posted expenses here yet. Once transactions are imported they appear beside the plan they belong to.").font(.system(size:11)).foregroundStyle(HearthTheme.secondary) }
                            ForEach(rows){transaction in HStack{VStack(alignment:.leading,spacing:4){Text(transaction.merchant).font(.system(size:12,weight:.medium));Text(hearthShortDate(transaction.date)+(transaction.splits.isEmpty ? "":" · Split purchase")).font(.system(size:10)).foregroundStyle(HearthTheme.secondary)};Spacer();Text(hearthMoney(portion(transaction),currency:state.accounts.first{$0.id==transaction.accountID}?.currency ?? state.currency,decimals:2)).font(.system(size:13,weight:.medium)).monospacedDigit()}}
                        }
                    }
                }.frame(maxHeight: 430)
            }
            HStack{
                Button("Open transactions"){model.selectedPage="Transactions";dismiss()}.buttonStyle(HearthButtonStyle())
                Spacer()
                Button("Cancel"){dismiss()}.buttonStyle(HearthButtonStyle())
                Button("Save breakdown"){save()}.buttonStyle(HearthButtonStyle(prominent:true)).disabled(!canSave || !loaded).keyboardShortcut(.defaultAction)
            }
        }.padding(28).frame(width:600).background(HearthTheme.canvas).onAppear(perform: load)
    }
    private func load() {
        guard !loaded, let state = model.state else { return }
        environmentID = model.activeEnvironment?.id ?? ""
        let line = state.budgets.first { $0.month == month && $0.categoryID == category.id }
        plannedRevision = line?.revision ?? -1
        let items = line?.items ?? []
        if items.isEmpty {
            // A lump sum starts as one editable row so the owner can name it or split it apart.
            drafts = [BudgetItemDraft(id: UUID().uuidString, name: category.name, amount: Money.exactString(line?.planned ?? 0))]
        } else {
            drafts = items.map { BudgetItemDraft(id: $0.id, name: $0.name, amount: Money.exactString($0.amount)) }
        }
        loaded = true
    }
    private func save() {
        guard environmentID == model.activeEnvironment?.id else { model.error = "Reopen this category in its original environment."; return }
        var items: [BudgetItem] = []
        for draft in namedDrafts {
            guard let amount = hearthDecimal(draft.amount), amount >= 0 else { model.error = "Enter a valid amount for every line item."; return }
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
