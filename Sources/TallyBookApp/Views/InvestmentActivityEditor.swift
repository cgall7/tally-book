import SwiftUI
import FinanceCore

struct InvestmentActivityEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var environmentID = ""
    @State private var accountID = ""
    @State private var destinationID = ""
    @State private var symbol = ""
    @State private var kind = InvestmentActivityKind.buy
    @State private var date = Date()
    @State private var quantity = ""
    @State private var price = ""
    @State private var amount = ""
    @State private var linkedTransaction = ""
    @State private var afterSnapshots = false
    private var sameDaySnapshots: [Holding] {
        guard let state = model.state, positionEvent else { return [] }
        let ids = kind == .transferOut ? [accountID, destinationID] : [accountID]
        return FinanceEngine.currentHoldings(state, asOf: tallyISODate(date)).filter { ids.contains($0.accountID) && $0.symbol.caseInsensitiveCompare(symbol) == .orderedSame && $0.snapshotDate == tallyISODate(date) }
    }
    private var snapshotSignature: String { sameDaySnapshots.map { $0.id + ":" + String($0.revision) }.sorted().joined(separator: ",") }
    private var positionEvent: Bool { [.buy, .sell, .reinvestment, .split, .transferOut].contains(kind) }
    private var valid: Bool {
        let cashEvent = [InvestmentActivityKind.buy, .sell, .dividend, .fee].contains(kind)
        return model.state?.accounts.contains(where:{$0.id==accountID && $0.kind.isInvestment && $0.valuationMode == .holdings}) == true && (!positionEvent || (!symbol.isEmpty && (tallyDecimal(quantity) ?? 0) > 0)) && (!positionEvent || kind == .split || (tallyDecimal(price) ?? 0) > 0) && (kind != .transferOut || !destinationID.isEmpty) && (!cashEvent || (tallyDecimal(amount) ?? 0) > 0) && (sameDaySnapshots.isEmpty || afterSnapshots)
    }
    var body: some View {
        EditorFrame(title: "Record investment activity", subtitle: "Track activity that has already happened. Tally Book never places trades.", saveTitle: "Record activity", canSave: valid, cancel: { dismiss() }, save: save) {
            VStack(alignment: .leading, spacing: 19) {
                Field(title: "Investment account") { Picker("Account", selection: $accountID) { Text("Choose an account").tag(""); ForEach(model.state?.accounts.filter { $0.kind.isInvestment && $0.valuationMode == .holdings && !$0.isArchived } ?? []) { Text($0.name).tag($0.id) } }.labelsHidden() }
                if accountID.isEmpty { Text("Configure an account as Investment cash + holdings in Accounts first, with cash-only opening balance.").font(.system(size:11)).foregroundStyle(TallyBookTheme.secondary) }
                Field(title: "Activity") { Picker("Activity", selection: $kind) { Text("Purchase").tag(InvestmentActivityKind.buy); Text("Sale").tag(InvestmentActivityKind.sell); Text("Dividend").tag(InvestmentActivityKind.dividend); Text("Dividend reinvestment").tag(InvestmentActivityKind.reinvestment); Text("Fee").tag(InvestmentActivityKind.fee); Text("Stock split").tag(InvestmentActivityKind.split); Text("Move holdings to another account").tag(InvestmentActivityKind.transferOut) }.labelsHidden() }
                HStack(spacing: 15) { Field(title: "Symbol") { TextField(kind == .fee ? "Optional" : "VTI", text: $symbol) }; Field(title: "Activity date") { DatePicker("", selection: $date, displayedComponents: .date).labelsHidden() } }
                if positionEvent {
                    HStack(spacing: 15) { Field(title: kind == .split ? "Split multiplier · 2 = two for one" : "Quantity") { TextField("0", text: $quantity) }; if kind != .split { Field(title: "Price per unit") { TextField("0.00", text: $price) } } }
                }
                if [.buy, .sell, .dividend, .fee].contains(kind) {
                    Field(title: "Cash moved · positive amount") { TextField("0.00", text: $amount) }
                    Text(kind == .buy ? "Enter the total cash paid, including any fees already charged." : kind == .sell ? "Enter the net cash received. Do not record included fees again." : "This changes investment cash once.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
                    Field(title: "Already imported as a cash transaction? · optional") { Picker("Linked transaction", selection: $linkedTransaction) { Text("No — record the cash movement here").tag(""); ForEach(model.state?.transactions.filter { $0.accountID == accountID } ?? []) { Text("\($0.date) · \($0.merchant) · \(tallyMoney($0.signedAmount, decimals: 2))").tag($0.id) } }.labelsHidden() }
                }
                if kind == .transferOut {
                    Field(title: "Destination investment account") { Picker("Destination", selection: $destinationID) { Text("Choose account").tag(""); ForEach(model.state?.accounts.filter { $0.kind.isInvestment && $0.valuationMode == .holdings && $0.id != accountID && !$0.isArchived && $0.currency == model.state?.accounts.first(where: { $0.id == accountID })?.currency } ?? []) { Text($0.name).tag($0.id) } }.labelsHidden() }
                    Text("Both sides are recorded together. Only accounts with the same currency are shown. Moving holdings is not income or a new return.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
                }
                if !sameDaySnapshots.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("A position snapshot already exists on this date.").font(.system(size: 12, weight: .medium))
                        Toggle("This activity happened after the dated snapshot(s)", isOn: $afterSnapshots).font(.system(size: 11))
                        Text("Confirm only if the position snapshot does not already include this movement. A newer replacement snapshot will supersede these units.").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                    }.padding(14).background(TallyBookTheme.raised, in: RoundedRectangle(cornerRadius: 10))
                }
                Text("Holdings snapshots represent the close of their dated day. Record later activity only when it is not already included in a snapshot. Cost basis becomes unavailable after activity without complete lot history.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
            }
        }
        .onAppear { environmentID=model.activeEnvironment?.id ?? ""; accountID=model.state?.accounts.first { $0.kind.isInvestment && $0.valuationMode == .holdings && !$0.isArchived }?.id ?? "" }
        .onChange(of: quantity) { _, _ in updateCash() }
        .onChange(of: price) { _, _ in updateCash() }
        .onChange(of: snapshotSignature) { _, _ in afterSnapshots = false }
    }
    private func updateCash() { if [.buy, .sell].contains(kind), let q=tallyDecimal(quantity), let p=tallyDecimal(price) { amount=Money.exactString(q*p) } }
    private func save() {
        guard environmentID == model.activeEnvironment?.id else { model.error="Reopen this activity in its original environment."; return }
        let q=tallyDecimal(quantity) ?? 0, p=tallyDecimal(price) ?? 0, cash=tallyDecimal(amount) ?? 0
        let sourceSnapshot = afterSnapshots ? sameDaySnapshots.first { $0.accountID == accountID } : nil
        let destinationSnapshot = afterSnapshots ? sameDaySnapshots.first { $0.accountID == destinationID } : nil
        model.mutate(label: "Recorded investment \(kind.rawValue)") { state in
            guard state.accounts.contains(where:{$0.id==accountID && $0.kind.isInvestment && $0.valuationMode == .holdings}) else{throw FinanceError.invalid("Configure this account as Investment cash + holdings before recording activity.")}
            state.investmentActivities.append(InvestmentActivity(accountID:accountID,symbol:symbol.uppercased(),date:tallyISODate(date),kind:kind,quantity:q,price:p,amount:cash,linkedTransactionID:linkedTransaction.isEmpty ? nil:linkedTransaction,afterSnapshotID:sourceSnapshot?.id,afterSnapshotRevision:sourceSnapshot?.revision))
            if let i=state.accounts.firstIndex(where:{$0.id==accountID}) { state.accounts[i].valuationMode = .holdings }
            if kind == .transferOut {
                state.investmentActivities.append(InvestmentActivity(accountID:destinationID,symbol:symbol.uppercased(),date:tallyISODate(date),kind:.transferIn,quantity:q,price:p,amount:0,afterSnapshotID:destinationSnapshot?.id,afterSnapshotRevision:destinationSnapshot?.revision))
                if let i=state.accounts.firstIndex(where:{$0.id==destinationID}) { state.accounts[i].valuationMode = .holdings }
            }
        }
        if model.error==nil { dismiss() }
    }
}
