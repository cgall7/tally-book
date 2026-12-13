import SwiftUI
import FinanceCore

struct ImportHoldingEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var row: ImportHoldingRow
    let save: (ImportHoldingRow) -> Void
    @State private var quantity = ""
    @State private var price = ""
    @State private var basis = ""
    private var valid: Bool {
        !row.symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !row.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        ImportEngine.isISODate(row.priceDate) && (tallyDecimal(quantity) ?? -1) >= 0 && (tallyDecimal(price) ?? -1) >= 0 &&
        (basis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (tallyDecimal(basis) ?? -1) >= 0)
    }
    var body: some View {
        EditorFrame(title: "Review imported position", subtitle: "Source row \(row.sourceRow)", saveTitle: "Confirm position", canSave: valid, cancel: { dismiss() }, save: saveRow) {
            VStack(alignment: .leading, spacing: 17) {
                ForEach(ImportEngine.reviewIssues(row.issues, date: row.priceDate), id: \.self) { issue in
                    Label(issue, systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(TallyBookTheme.coral)
                }
                HStack(spacing: 15) {
                    Field(title: "Symbol") { TextField("VTI", text: $row.symbol) }
                    Field(title: "Snapshot date") { TallyDateField(title: "Snapshot date", value: $row.priceDate, use: .recorded) }
                }
                Field(title: "Investment name") { TextField("Investment name", text: $row.name) }
                HStack(spacing: 15) {
                    Field(title: "Units or shares") { TextField("0", text: $quantity) }
                    Field(title: "Price per unit") { TextField("0.00", text: $price) }
                }
                Field(title: "Total cost basis · optional") { TextField("Leave blank if unknown", text: $basis) }
                Field(title: "Asset class") { TextField("Equity, fixed income, crypto…", text: $row.assetClass) }
                if let q = tallyDecimal(quantity), let p = tallyDecimal(price) {
                    HStack { Text("Position value"); Spacer(); Text(Money.exactString(q * p)).monospacedDigit().fontWeight(.medium) }.font(.system(size: 12)).padding(13).background(TallyBookTheme.raised, in: RoundedRectangle(cornerRadius: 9))
                }
                Text("This adds a dated position snapshot. Earlier history stays intact; a newer snapshot for the same date replaces the position used in totals.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                Text("Original: " + row.originalText).font(.system(size: 10, design: .monospaced)).foregroundStyle(TallyBookTheme.secondary).textSelection(.enabled)
            }
        }.onAppear {
            quantity = row.quantity.map(Money.exactString) ?? ""
            price = row.price.map(Money.exactString) ?? ""
            basis = row.costBasis.map(Money.exactString) ?? ""
        }
    }
    private func saveRow() {
        guard valid else { return }
        row.symbol = row.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        row.name = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
        row.quantity = tallyDecimal(quantity); row.price = tallyDecimal(price); row.costBasis = tallyDecimal(basis)
        row.reviewed = true
        save(row); dismiss()
    }
}

struct ImportActivityEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var row: ImportActivityRow
    let accountID: String
    let state: FinanceState
    let save: (ImportActivityRow) -> Void
    @State private var quantity = ""
    @State private var price = ""
    @State private var amount = ""
    @State private var afterSnapshot = false
    private var changesPosition: Bool {
        guard let kind = row.kind else { return false }
        return [.buy, .sell, .reinvestment, .split, .transferIn, .transferOut].contains(kind)
    }
    private var sameDaySnapshot: Holding? {
        guard changesPosition, ImportEngine.isISODate(row.date) else { return nil }
        return FinanceEngine.currentHoldings(state, accountID: accountID, asOf: row.date).first {
            $0.symbol.caseInsensitiveCompare(row.symbol.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame && $0.snapshotDate == row.date
        }
    }
    private var snapshotKey: String { sameDaySnapshot.map { $0.id + ":" + String($0.revision) } ?? "" }
    private var valid: Bool {
        guard let kind = row.kind, !row.symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              ImportEngine.isISODate(row.date), let q = tallyDecimal(quantity), let p = tallyDecimal(price), let cash = tallyDecimal(amount), q >= 0, p >= 0, cash >= 0 else { return false }
        if [.buy, .sell].contains(kind) && (q <= 0 || p <= 0 || cash <= 0) { return false }
        if changesPosition && q <= 0 { return false }
        return sameDaySnapshot == nil || afterSnapshot
    }
    var body: some View {
        EditorFrame(title: "Review investment activity", subtitle: "Source row \(row.sourceRow)", saveTitle: "Confirm activity", canSave: valid, cancel: { dismiss() }, save: saveRow) {
            VStack(alignment: .leading, spacing: 17) {
                ForEach(ImportEngine.reviewIssues(row.issues, date: row.date), id: \.self) { issue in
                    Label(issue, systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(TallyBookTheme.coral)
                }
                HStack(spacing: 15) {
                    Field(title: "Symbol") { TextField("VTI · CASH for account fees", text: $row.symbol) }
                    Field(title: "Activity date") { TallyDateField(title: "Activity date", value: $row.date, use: .recorded) }
                }
                Field(title: "Activity type") {
                    Picker("Activity type", selection: $row.kind) {
                        Text("Choose activity").tag(InvestmentActivityKind?.none)
                        Text("Purchase").tag(Optional(InvestmentActivityKind.buy))
                        Text("Sale").tag(Optional(InvestmentActivityKind.sell))
                        Text("Dividend").tag(Optional(InvestmentActivityKind.dividend))
                        Text("Dividend reinvestment").tag(Optional(InvestmentActivityKind.reinvestment))
                        Text("Fee").tag(Optional(InvestmentActivityKind.fee))
                        Text("Stock split").tag(Optional(InvestmentActivityKind.split))
                        Text("Transfer in").tag(Optional(InvestmentActivityKind.transferIn))
                        Text("Transfer out").tag(Optional(InvestmentActivityKind.transferOut))
                    }.labelsHidden()
                }
                HStack(spacing: 15) {
                    Field(title: row.kind == .split ? "Split multiplier · 2 = two for one" : "Quantity · 0 for cash-only activity") { TextField("0", text: $quantity) }
                    Field(title: "Execution price per unit") { TextField("0.00", text: $price) }
                }
                Field(title: "Cash amount · always positive or zero") { TextField("0.00", text: $amount) }
                Text("Purchase and fee amounts reduce cash. Sales and dividends add cash. Reinvestments, splits, and holding transfers do not create a separate cash movement.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                if let snapshot = sameDaySnapshot {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("A same-day snapshot contains \(Money.exactString(snapshot.quantity)) \(snapshot.symbol) units.").font(.system(size: 12, weight: .medium))
                        Toggle("This activity happened after that snapshot", isOn: $afterSnapshot).font(.system(size: 11))
                        Text("Only confirm if those units do not already include this activity. Otherwise exclude the import row to avoid counting it twice.").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                    }.padding(14).background(TallyBookTheme.raised, in: RoundedRectangle(cornerRadius: 10))
                }
                Text("Original: " + row.originalText).font(.system(size: 10, design: .monospaced)).foregroundStyle(TallyBookTheme.secondary).textSelection(.enabled)
            }
        }.onAppear {
            quantity = row.quantity.map(Money.exactString) ?? ""
            price = row.price.map(Money.exactString) ?? ""
            amount = row.amount.map(Money.exactString) ?? ""
            afterSnapshot = sameDaySnapshot.map { $0.id == row.afterSnapshotID && $0.revision == row.afterSnapshotRevision } ?? false
        }
        .onChange(of: snapshotKey) { _, _ in afterSnapshot = false }
    }
    private func saveRow() {
        guard valid else { return }
        row.symbol = row.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        row.quantity = tallyDecimal(quantity); row.price = tallyDecimal(price); row.amount = tallyDecimal(amount)
        row.afterSnapshotID = afterSnapshot ? sameDaySnapshot?.id : nil
        row.afterSnapshotRevision = afterSnapshot ? sameDaySnapshot?.revision : nil
        row.reviewed = true
        save(row); dismiss()
    }
}
