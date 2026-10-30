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

struct BudgetCategoryDetail: View {
    let category: FinanceCore.Category
    let month: String
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    private func portion(_ transaction: Transaction) -> Decimal {
        if !transaction.splits.isEmpty { return transaction.splits.filter{$0.categoryID==category.id}.reduce(Decimal(0)){$0+$1.amount} }
        return transaction.categoryID==category.id ? transaction.amount:0
    }
    var body: some View {
        VStack(alignment:.leading,spacing:22){
            HStack{VStack(alignment:.leading,spacing:6){Text(category.name).font(.system(size:25,weight:.medium));Text(hearthMonthLabel(month)).font(.system(size:12)).foregroundStyle(HearthTheme.secondary)};Spacer();Button{dismiss()}label:{Image(systemName:"xmark")}.buttonStyle(.plain)}
            if let state=model.state{
                let rows=state.transactions.filter{$0.kind == .expense && $0.status == .posted && String($0.date.prefix(7))==month && portion($0) != 0}.sorted{$0.date>$1.date}
                Text("Posted expenses and refunds in this category. Split purchases show only this category’s portion.").font(.system(size:12)).foregroundStyle(HearthTheme.secondary).lineSpacing(3)
                ScrollView{VStack(spacing:17){ForEach(rows){transaction in HStack{VStack(alignment:.leading,spacing:4){Text(transaction.merchant).font(.system(size:12,weight:.medium));Text(hearthShortDate(transaction.date)+(transaction.splits.isEmpty ? "":" · Split purchase")).font(.system(size:10)).foregroundStyle(HearthTheme.secondary)};Spacer();Text(hearthMoney(portion(transaction),currency:state.accounts.first{$0.id==transaction.accountID}?.currency ?? state.currency,decimals:2)).font(.system(size:13,weight:.medium)).monospacedDigit()}}}}.frame(minHeight:150,maxHeight:350)
                Divider()
                HStack{Text("Category spending").font(.system(size:13,weight:.semibold));Spacer();Text(hearthMoney(FinanceEngine.categorySpending(state,categoryID:category.id,month:month),currency:state.currency,decimals:2)).font(.system(size:27,weight:.medium)).monospacedDigit()}
            }
            HStack{Spacer();Button("Open transactions"){model.selectedPage="Transactions";dismiss()}.buttonStyle(HearthButtonStyle());Button("Done"){dismiss()}.buttonStyle(HearthButtonStyle(prominent:true)).keyboardShortcut(.defaultAction)}
        }.padding(28).frame(width:590).background(HearthTheme.canvas)
    }
}
