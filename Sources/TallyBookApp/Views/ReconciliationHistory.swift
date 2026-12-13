import SwiftUI
import FinanceCore

struct ReconciliationHistory: View {
    let account:Account
    var reconciliationID: String? = nil
    @EnvironmentObject var model:AppModel
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        VStack(alignment:.leading,spacing:20){
            HStack{VStack(alignment:.leading,spacing:7){SheetHeading(title: "Reconciliation history");Text(account.name).font(.system(size:12)).foregroundStyle(TallyBookTheme.secondary)};Spacer();Button("Done"){dismiss()}.buttonStyle(TallyBookButtonStyle())}
            Text("Each comparison keeps the ledger balance recorded at that moment. Later edits mark affected comparisons for review.").font(.system(size:12)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
            if let state = model.state {
                let end = tallyToday()
                let coverage = FinanceEngine.accountCoverage(account, in: state, from: FinanceDate.addingMonths(-3, to: end), through: end)
                if !coverage.unverifiedPeriods.isEmpty {
                    DisclosureGroup("Unverified statement periods in the past three months") {
                        ScrollView {
                            VStack(alignment: .leading) {
                                ForEach(coverage.unverifiedPeriods, id: \.start) { period in
                                    Text(BookDate.rangeLabel(period.start, period.end))
                                }
                            }
                        }.frame(maxHeight: 100)
                    }.font(.system(size: 12))
                }
            }
            let records=model.state?.reconciliations.filter{$0.accountID==account.id && (reconciliationID == nil || $0.id == reconciliationID)}.sorted{$0.date > $1.date} ?? []
            if records.isEmpty {
                EmptyState(icon: "checkmark.seal", title: "No comparisons yet",
                           detail: "In the account menu, choose Reconcile statement and enter the closing balance.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            else{ScrollView{LazyVStack(spacing:14){ForEach(records){record in
                VStack(alignment:.leading,spacing:14){
                    HStack{Text(tallyShortDate(record.date)).font(.system(size:13,weight:.semibold));Spacer();Pill(text:record.isStale ? "Records changed" : record.difference == 0 ? "Matched":"Difference",color:record.isStale || record.difference != 0 ? TallyBookTheme.coral:TallyBookTheme.forest)}
                    if let start = record.statementStartDate { Text("Statement period starts \(BookDate.label(start))").font(.system(size: 12)) }
                    balanceRow("Statement balance",amount:record.statementBalance)
                    balanceRow("Ledger when compared",amount:record.ledgerBalance)
                    balanceRow("Recorded difference",amount:record.difference)
                    if record.isStale,let state=model.state,let current=state.accounts.first(where:{$0.id==account.id}){Divider();balanceRow("Current ledger for that date",amount:FinanceEngine.balance(current,in:state,asOf:record.date))}
                }.padding(18).background(TallyBookTheme.surface,in:RoundedRectangle(cornerRadius:13))
            }}}.frame(maxHeight:420)}
        }.padding(28).frame(width:620).background(TallyBookTheme.canvas).foregroundStyle(TallyBookTheme.ink)
    }
    private func balanceRow(_ label:String,amount:Decimal)->some View{HStack{Text(label).foregroundStyle(TallyBookTheme.secondary);Spacer();Text(tallyMoney(amount,currency:account.currency,decimals:2)).monospacedDigit()}.font(.system(size:12))}
}
