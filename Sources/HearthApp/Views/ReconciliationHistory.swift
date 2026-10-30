import SwiftUI
import FinanceCore

struct ReconciliationHistory: View {
    let account:Account
    @EnvironmentObject var model:AppModel
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        VStack(alignment:.leading,spacing:20){
            HStack{VStack(alignment:.leading,spacing:7){Text("A clear record of balances").font(.system(size:25,weight:.semibold));Text(account.name).font(.system(size:12)).foregroundStyle(HearthTheme.secondary)};Spacer();Button("Done"){dismiss()}.buttonStyle(HearthButtonStyle())}
            Text("Each comparison keeps the ledger balance recorded at that moment. Later edits mark affected comparisons for review.").font(.system(size:12)).foregroundStyle(HearthTheme.secondary).lineSpacing(3)
            let records=model.state?.reconciliations.filter{$0.accountID==account.id}.sorted{$0.date > $1.date} ?? []
            if records.isEmpty{EmptyState(icon:"checkmark.seal",title:"Ready for your first comparison.",detail:"Choose Reconcile statement from this account’s menu and enter its closing balance.").frame(height:220)}
            else{ScrollView{LazyVStack(spacing:14){ForEach(records){record in
                VStack(alignment:.leading,spacing:14){
                    HStack{Text(hearthShortDate(record.date)).font(.system(size:13,weight:.semibold));Spacer();Pill(text:record.isStale ? "Records changed" : record.difference == 0 ? "Matched":"Difference",color:record.isStale || record.difference != 0 ? HearthTheme.coral:HearthTheme.forest)}
                    balanceRow("Statement balance",amount:record.statementBalance)
                    balanceRow("Ledger when compared",amount:record.ledgerBalance)
                    balanceRow("Recorded difference",amount:record.difference)
                    if record.isStale,let state=model.state,let current=state.accounts.first(where:{$0.id==account.id}){Divider();balanceRow("Current ledger for that date",amount:FinanceEngine.balance(current,in:state,asOf:record.date))}
                }.padding(18).background(HearthTheme.surface,in:RoundedRectangle(cornerRadius:13))
            }}}.frame(maxHeight:420)}
        }.padding(28).frame(width:620).background(HearthTheme.canvas).foregroundStyle(HearthTheme.ink)
    }
    private func balanceRow(_ label:String,amount:Decimal)->some View{HStack{Text(label).foregroundStyle(HearthTheme.secondary);Spacer();Text(hearthMoney(amount,currency:account.currency,decimals:2)).monospacedDigit()}.font(.system(size:12))}
}
