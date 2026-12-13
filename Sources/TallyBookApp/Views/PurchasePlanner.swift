import SwiftUI
import FinanceCore

struct PurchasePlanner: View {
    let outlook: CashOutlook
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var purchase = ""
    @State private var offset = 0
    @State private var obligations = ""
    @State private var buffer = ""
    @State private var adjusting = false
    @State private var evidence: Evidence?
    @FocusState private var amountFocused: Bool

    private enum Evidence: Identifiable {
        case transaction(Transaction), account(Account), plan(RecurringItem)
        var id: String {
            switch self {
            case .transaction(let row): "entry-" + row.id
            case .account(let account): "cash-" + account.id
            case .plan(let plan): "plan-" + plan.id
            }
        }
    }

    private var estimate: Affordability { outlook.estimate }

    /// Only movements in this projection get a calendar marker. Pending entries
    /// and unconfirmed suggestions stay out of the date comparison.
    private var purchaseDays: [String: CalendarMark] {
        let days = Dictionary(grouping: outlook.movements.filter { $0.amount != 0 }, by: \.day)
        return days.mapValues { items in
            let lines = items.prefix(2).map { item in
                item.name + " " + (item.amount > 0 ? "+" : "") + outlook.money(item.amount)
            }
            let other = items.count > 2 ? " · \(items.count - 2) more" : ""
            return CalendarMark(moneyIn: items.contains { $0.amount > 0 }, moneyOut: items.contains { $0.amount < 0 },
                                detail: lines.joined(separator: " · ") + other)
        }
    }

    private func day(_ number: Int) -> String { BookDate.adding(number, to: estimate.day) }
    private func dayOffset(_ date: String) -> Int { BookDate.distance(estimate.day, to: date) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    SheetHeading(title: "Can I afford this?")
                    Text("Next 30 days · Changes here won’t record a purchase.")
                        .foregroundStyle(TallyBookTheme.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(TallyBookButtonStyle()).keyboardShortcut(.cancelAction)
            }.padding(20)
            Divider()
            if outlook.baseline == nil {
                CashSetup(needsAccount: estimate.cash.isEmpty, currencies: outlook.missingRates)
                    .padding(24).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        purchaseFields
                        result
                        adjustments
                        if !estimate.pending.isEmpty { pending }
                        schedule
                        accounts
                    }.padding(20)
                }
            }
        }
        .frame(width: 650).frame(maxHeight: 634)
        .background(TallyBookTheme.canvas)
        .foregroundStyle(TallyBookTheme.ink)
        .onAppear { amountFocused = true }
        .sheet(item: $evidence) { item in
            switch item {
            case .transaction(let row): TransactionEditor(transaction: row)
            case .account(let account): ReconciliationHistory(account: account)
            case .plan(let plan): RecurringEditor(item: plan)
            }
        }
    }

    private var purchaseFields: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Purchase amount · \(outlook.currency)").font(.subheadline.weight(.semibold))
                    TextField("0.00", text: $purchase)
                        .accessibilityLabel("Purchase amount in \(outlook.currency)")
                        .font(.system(size: 30, weight: .medium)).monospacedDigit()
                        .textFieldStyle(.plain).focused($amountFocused)
                        .onSubmit { amountFocused = false }
                    Rectangle().fill(amountFocused ? TallyBookTheme.forest : TallyBookTheme.line)
                        .frame(height: 2).accessibilityHidden(true)
                }
                Field(title: "Purchase date") {
                    TallyDateField(title: "Purchase date", value: Binding(
                        get: { day(offset) }, set: { offset = dayOffset($0) }
                    ), use: .purchase, bounds: estimate.day...day(Affordability.days), marks: { purchaseDays })
                }.frame(width: 176, alignment: .leading)
            }
            HStack(spacing: 12) {
                if offset != 0 { Button("Use today") { offset = 0 } }
                if let income = outlook.movements.first(where: { $0.isIncome && $0.amount > 0 }) {
                    let after = dayOffset(income.day) + 1
                    if after <= Affordability.days && offset != after {
                        Button("Try \(BookDate.label(day(after), year: false)), after \(income.name)") {
                            offset = after
                        }.lineLimit(2)
                    }
                }
            }.buttonStyle(.link).foregroundStyle(TallyBookTheme.forest).fontWeight(.medium)
        }.padding(16).background(TallyBookTheme.mint, in: RoundedRectangle(cornerRadius: 12))
    }

    private func amount(_ text: String) -> Decimal? {
        if text.isEmpty { return 0 }
        guard let value = tallyDecimal(text), (0...1_000_000_000_000).contains(value),
              value == value.rounded() else { return nil }
        return value
    }

    @ViewBuilder private var result: some View {
        if let cost = amount(purchase), let extra = amount(obligations), let cushion = amount(buffer),
           let before = estimate.project(purchase: 0, purchaseDay: offset, additionalObligations: extra, buffer: cushion),
           let after = estimate.project(purchase: cost, purchaseDay: offset, additionalObligations: extra, buffer: cushion) {
            TallyBookCard(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    if let warning = outlook.qualification {
                        Label("Estimate · " + warning, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(TallyBookTheme.ochre).font(.callout)
                    }
                    HStack(alignment: .top, spacing: 18) {
                        low("Low without purchase", before)
                        Divider()
                        if cost > 0 {
                            low("Low with purchase", after)
                        } else {
                            Text("Enter a purchase amount to compare your lowest cash balance.")
                                .foregroundStyle(TallyBookTheme.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.fixedSize(horizontal: false, vertical: true)
                    if after.floor > 0 || after.lowestCash <= 0 {
                        Text(outlook.margin(after)).font(.headline)
                            .foregroundStyle(after.lowestCash < after.floor ? TallyBookTheme.coral : TallyBookTheme.ink)
                    }
                    if cost > 0 && after.lowestDate < day(offset) {
                        Text("The lowest balance comes before this purchase.").font(.callout)
                    }
                    Text("Combined cash ends at \(outlook.money(after.endingCash)). Payments count before same-day income.")
                        .font(.callout).foregroundStyle(TallyBookTheme.secondary)
                }
            }
        } else {
            let field = amount(purchase) == nil ? "Purchase amount" : amount(obligations) == nil ? "Extra obligations" : "Cash buffer"
            Label("\(field) must be zero or more. Use up to two decimal places, like 1,234.56.",
                  systemImage: "exclamationmark.circle").foregroundStyle(TallyBookTheme.coral)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func low(_ title: String, _ projection: Affordability.Projection) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Eyebrow(text: title)
            AmountText(amount: projection.lowestCash, size: 26, currency: outlook.currency)
                .foregroundStyle(projection.lowestCash < projection.floor ? TallyBookTheme.coral : TallyBookTheme.ink)
            let payments = outlook.movements.filter { $0.day == projection.lowestDate && $0.amount < 0 }
            let names = payments.prefix(2).map(\.name).joined(separator: ", ")
            let more = payments.count > 2 ? " +\(payments.count - 2)" : ""
            let date = outlook.date(projection.lowestDate)
            Text(names.isEmpty ? date : "\(date) · \(names)\(more)")
                .lineLimit(2).foregroundStyle(TallyBookTheme.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    private var adjustments: some View {
        DisclosureGroup(isExpanded: $adjusting) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Field(title: "Extra obligations today · \(outlook.currency)") { TextField("0.00", text: $obligations) }
                    Field(title: "Additional cash buffer · \(outlook.currency)") { TextField("0.00", text: $buffer) }
                }
                Text("Include any missing outflows once, such as a pending payment or annual bill. Both estimates deduct these today and protect your goal reserves plus the buffer.")
                    .font(.callout).foregroundStyle(TallyBookTheme.secondary)
            }.padding(.top, 8)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Extra obligations and cash buffer").fontWeight(.medium)
                if !adjusting && (!obligations.isEmpty || !buffer.isEmpty) {
                    Text("Extra today \(obligations.isEmpty ? "0" : obligations) · Buffer \(buffer.isEmpty ? "0" : buffer) \(outlook.currency)")
                        .font(.caption).lineLimit(2)
                }
            }
        }
    }

    private var pending: some View {
        DisclosureGroup("Pending items excluded (\(estimate.pending.count))") {
            Text("Only add a pending payment under Extra obligations if it’s missing from Upcoming payments and income.").font(.callout).foregroundStyle(TallyBookTheme.secondary)
            ForEach(estimate.pending.prefix(12)) { row in
                let currency = estimate.cash.first { $0.account.id == row.accountID }?.account.currency ?? outlook.currency
                Button { evidence = .transaction(row) } label: {
                    HStack {
                        Text(BookDate.label(row.date))
                        Text(row.merchant)
                        Spacer()
                        AmountText(amount: row.signedAmount, currency: currency)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).padding(.top, 5)
            }
            if estimate.pending.count > 12 {
                Button("See all pending transactions") {
                    model.openTransactions(.init(name: "", status: "pending"))
                }.buttonStyle(.link)
            }
        }
    }

    private var schedule: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionHeading(title: "Upcoming payments and income")
                Spacer()
                Button("Manage recurring items") { model.openSettings(.recurring) }.buttonStyle(.link)
            }
            if outlook.movements.isEmpty {
                Text("No confirmed bills, income or future cash entries in this period.")
            }
            ForEach(outlook.movements) { movement in
                Button {
                    switch movement.source {
                    case .plan(let plan): evidence = .plan(plan)
                    case .posting(let entry): evidence = .transaction(entry)
                    }
                } label: {
                    HStack(spacing: 10) {
                        Text(outlook.date(movement.day)).frame(width: 62, alignment: .leading)
                        Text(movement.name).fontWeight(.medium)
                        Spacer()
                        switch movement.source {
                        case .plan(let plan):
                            let isCard = model.state?.accounts.first { $0.id == plan.accountID }?.kind == .creditCard
                            Text(isCard ? "Monthly · card payment" : "Monthly").font(.caption).foregroundStyle(TallyBookTheme.secondary)
                        case .posting: Text("Scheduled").font(.caption).foregroundStyle(TallyBookTheme.secondary)
                        }
                        Text((movement.amount > 0 ? "+" : "") + outlook.money(movement.amount))
                            .monospacedDigit().fixedSize()
                        Image(systemName: "chevron.right").foregroundStyle(TallyBookTheme.forest)
                    }.padding(.vertical, 4).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityElement(children: .combine)
                Divider()
            }
            if let baseline = outlook.baseline {
                Text(baseline.scopeNotice).font(.callout).foregroundStyle(TallyBookTheme.secondary)
            }
        }
    }

    private var accounts: some View {
        let count = estimate.cash.count
        return DisclosureGroup("Starting cash · \(outlook.money(estimate.cashTotal ?? 0)) in \(count) \(count == 1 ? "account" : "accounts")") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(estimate.cash, id: \.account.id) { cash in
                    Button { evidence = .account(cash.account) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(cash.account.name).fontWeight(.medium)
                                if estimate.unverifiedCash.contains(where: { $0.account.id == cash.account.id }) {
                                    Text("Check statement coverage").foregroundStyle(TallyBookTheme.ochre)
                                }
                                if let match = cash.comparison {
                                    Text(match.isStale || match.difference != 0 ? "Comparison needs review · \(BookDate.label(match.date))" : "Matched · \(BookDate.label(match.date))")
                                }
                            }
                            Spacer()
                            if let value = cash.amount { AmountText(amount: value, currency: outlook.currency) }
                            Image(systemName: "chevron.right")
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Button("See goal reserves · \(outlook.money(estimate.reserved ?? 0))") { model.selectedPage = "Goals" }
                    .buttonStyle(.link)
                Text("This estimate combines checking, savings and cash. Check the individual account you’ll pay from.")
                    .font(.callout).foregroundStyle(TallyBookTheme.secondary)
            }.padding(.top, 10)
        }
    }
}
