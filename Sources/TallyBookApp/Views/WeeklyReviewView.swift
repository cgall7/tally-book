import SwiftUI
import FinanceCore

struct WeeklyReviewView: View {
    @EnvironmentObject private var model: AppModel
    @State private var evidence: Evidence?
    @State private var purchase = ""
    @State private var purchaseDay = 0
    @State private var obligations = "0"
    @State private var buffer = "0"

    private enum Evidence: Identifiable {
        case transaction(FinanceCore.Transaction), account(Account), recurring(RecurringItem), patterns
        case statement(InboxException)
        var id: String {
            switch self {
            case .transaction(let item): "transaction-" + item.id
            case .account(let item): "account-" + item.id
            case .recurring(let item): "recurring-" + item.id
            case .statement(let item): item.file.path
            case .patterns: "patterns"
            }
        }
    }

    private struct RecurringCharge: Identifiable {
        let plan: RecurringItem
        let transaction: FinanceCore.Transaction
        var id: String { plan.id + ":" + transaction.id }
    }

    var body: some View {
        if let state = model.state {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    ViewThatFits(in: .horizontal) {
                        HStack { reviewTitle; Spacer(); importButton }
                        VStack(alignment: .leading, spacing: 12) { reviewTitle; importButton }
                    }
                    inbox(state)
                    scenario(state)
                }.frame(maxWidth: 680).padding(24)
            }.frame(maxWidth: .infinity)
            .sheet(item: $evidence) { item in
                switch item {
                case .transaction(let transaction): TransactionEditor(transaction: transaction)
                case .account(let account): ReconciliationHistory(account: account)
                case .recurring(let plan): RecurringEditor(item: plan)
                case .statement(let item): ImportWizard(inboxException: item)
                case .patterns: RecurringSuggestionsView()
                }
            }
        }
    }

    private var reviewTitle: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(weekRange).font(.subheadline.weight(.medium)).foregroundStyle(TallyBookTheme.forest)
            Text("Weekly review").font(.system(size: 34, weight: .medium, design: .serif))
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var importButton: some View {
        Button { model.showingImport = true } label: { Label("Import statement", systemImage: "tray.and.arrow.down") }
            .buttonStyle(TallyBookButtonStyle())
    }

    private func dateRange(_ first: String, _ last: String) -> String {
        guard let from = FinanceDate.date(first), let to = FinanceDate.date(last) else { return first + " – " + last }
        let formatter = DateIntervalFormatter()
        formatter.timeZone = FinanceDate.calendar.timeZone
        formatter.dateTemplate = "MMMd"
        return formatter.string(from: from, to: to)
    }

    private var weekRange: String {
        let today = FinanceDate.today
        guard let end = FinanceDate.date(today),
              let start = FinanceDate.calendar.date(byAdding: .day, value: -6, to: end) else { return today }
        return dateRange(FinanceDate.string(start), today)
    }

    private func inbox(_ state: FinanceState) -> some View {
        let today = FinanceDate.today
        let start = FinanceDate.date(today).flatMap {
            FinanceDate.calendar.date(byAdding: .day, value: -6, to: $0)
        }.map(FinanceDate.string) ?? today
        let review = state.transactions.filter {
            ($0.kind == .expense && $0.categoryID == nil && $0.splits.isEmpty)
            || ($0.kind == .transfer && $0.status == .pending)
        }.sorted { $0.date > $1.date }
        let imports = state.importBatches.filter {
            (start...today).contains(String($0.createdAt.prefix(10)))
        }.sorted { $0.createdAt > $1.createdAt }
        let accounts = state.accounts.filter { !$0.isArchived && $0.valuationMode == .ledger && $0.openingDate <= today }
        let recentExpenses = Dictionary(grouping: state.transactions.filter {
            $0.status == .posted && $0.kind == .expense && $0.date >= start && $0.date <= today && $0.amount > 0
        }, by: \.accountID)
        let charges = state.recurring.filter { $0.isConfirmed && $0.kind == .expense }.compactMap { plan -> RecurringCharge? in
            let matches = recentExpenses[plan.accountID, default: []].filter {
                $0.merchant.caseInsensitiveCompare(plan.name) == .orderedSame
            }
            guard matches.count == 1, let transaction = matches.first, transaction.amount != plan.amount else { return nil }
            return RecurringCharge(plan: plan, transaction: transaction)
        }
        let snoozes = model.currentStore?.document.reviewSnoozes ?? [:]
        let hidden = charges.filter { (snoozes[$0.id] ?? "") > today }
        let visible = charges.filter { (snoozes[$0.id] ?? "") <= today }
        let environmentID = model.activeEnvironment?.id
        let checks = accounts.compactMap { account -> (account: Account, coverage: AccountCoverage)? in
            let coverage = FinanceEngine.accountCoverage(account, in: state, from: max(account.openingDate, start), through: today)
            guard !coverage.unverifiedPeriods.isEmpty || (coverage.balanceEvidenceDate ?? "") < start else { return nil }
            return (account, coverage)
        }
        let quiet = checks.isEmpty && model.inboxExceptions.isEmpty && review.isEmpty && visible.isEmpty
            && state.recurring.allSatisfy(\.isConfirmed) && state.connections.allSatisfy {
                Connections.status($0, state: state, observation: model.connectionSeen[$0.id]).state == .current
            }
        return TallyBookCard {
            VStack(alignment: .leading, spacing: 14) {
                if !checks.isEmpty {
                    Text(checks.count == 1 ? "1 account to review" : "\(checks.count) accounts to review")
                        .font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    ForEach(checks, id: \.account.id) { item in
                        Divider()
                        Button { evidence = .account(item.account) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "building.columns").foregroundStyle(TallyBookTheme.ochre)
                                    .frame(width: 36, height: 36).background(TallyBookTheme.raised, in: Circle())
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.account.name).font(.headline).foregroundStyle(TallyBookTheme.ink)
                                    if (item.coverage.balanceEvidenceDate ?? "") < start {
                                        Text(item.coverage.balanceEvidenceDate.map { "Balance last verified " + $0 } ?? "Last verification date unknown")
                                    }
                                    ForEach(item.coverage.unverifiedPeriods, id: \.start) { gap in
                                        Text("Statement coverage missing · \(dateRange(gap.start, gap.end))")
                                    }
                                }.font(.subheadline).foregroundStyle(TallyBookTheme.secondary)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(TallyBookTheme.forest)
                            }.padding(.vertical, 5).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityHint("Opens statement comparisons")
                    }
                } else {
                    Label(quiet ? "Nothing needs review this week" : "Needs your attention",
                          systemImage: quiet ? "checkmark.circle" : "tray")
                        .font(.title2.weight(.medium)).foregroundStyle(TallyBookTheme.forest)
                }
                ForEach(state.connections) { connection in
                    let status = Connections.status(connection, state: state, observation: model.connectionSeen[connection.id])
                    if status.state != .current {
                        let name = state.accounts.first { $0.id == connection.accountID }?.name ?? "Account"
                        Text("\(name) · \(statementDetail(status))").font(.caption)
                    }
                }
                ForEach(model.inboxExceptions) { item in
                    VStack(alignment: .leading) {
                        Text(item.file.lastPathComponent).font(.headline)
                        Text(item.reason)
                        Text(state.accounts.first { $0.id == item.accountID && !$0.isArchived }?.name ?? "Choose destination during review")
                        if item.fingerprint != nil {
                            Button("Review file") { evidence = .statement(item) }
                        } else {
                            Text("Check the folder again after correcting the file.")
                        }
                    }.font(.caption)
                }
                if !review.isEmpty {
                    DisclosureGroup("\(review.count) uncategorized expenses or pending transfers") {
                        transactionRows(review, state: state)
                    }
                }
                ForEach(state.recurring.filter { !$0.isConfirmed }) { plan in
                    Button("Review \(plan.name)") { evidence = .recurring(plan) }
                        .buttonStyle(TallyBookButtonStyle())
                }
                ForEach(visible) { charge in
                    let currency = state.accounts.first { $0.id == charge.plan.accountID }?.currency ?? state.currency
                    let observed = tallyMoney(charge.transaction.amount, currency: currency, decimals: 2)
                    let planned = tallyMoney(charge.plan.amount, currency: currency, decimals: 2)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(charge.plan.name) · Recorded \(observed), planned \(planned)")
                        HStack {
                            Button("See transaction") { evidence = .transaction(charge.transaction) }
                            Button("Review recurring plan") { evidence = .recurring(charge.plan) }
                            Button("Hide this charge") { dismissCharge(charge, environmentID: environmentID) }
                        }.buttonStyle(TallyBookButtonStyle())
                    }
                }
                if !hidden.isEmpty {
                    DisclosureGroup("Hidden recurring charges (\(hidden.count))") {
                        ForEach(hidden) { charge in
                            HStack {
                                Text("\(charge.transaction.date) · \(charge.plan.name)")
                                Spacer()
                                Button("Restore to review") { restoreCharge(charge, environmentID: environmentID) }
                                    .buttonStyle(TallyBookButtonStyle())
                                    .accessibilityLabel("Restore \(charge.plan.name) charge to review")
                            }.padding(.top, 6)
                        }
                    }
                }
                Divider()
                if imports.isEmpty {
                    Text("No statements imported this week").foregroundStyle(TallyBookTheme.secondary)
                } else {
                    DisclosureGroup("Recent statement imports (\(imports.count))") {
                        ForEach(imports) { batch in Text(batch.fileName) }
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 18) { secondaryActions }
                    VStack(alignment: .leading, spacing: 10) { secondaryActions }
                }.buttonStyle(.link)
                if model.inboxPath != nil, let summary = model.inboxSummary { Text(summary).font(.caption) }
            }
        }
    }

    @ViewBuilder private var secondaryActions: some View {
        Button("Find recurring patterns") { evidence = .patterns }
        if model.inboxPath != nil { Button("Check statement folder") { model.checkInbox() } }
    }

    private func scenario(_ state: FinanceState) -> some View {
        let estimate = Affordability(state: state)
        let incompleteCash = estimate.cash.contains { cash in
            let coverage = FinanceEngine.accountCoverage(cash.account, in: state, from: estimate.day, through: estimate.day)
            return !coverage.unverifiedPeriods.isEmpty || coverage.balanceEvidenceDate != estimate.day
        }
        let projection = amount(purchase).flatMap { cost in
            amount(obligations).flatMap { extra in
                amount(buffer).flatMap { estimate.project(purchase: cost, purchaseDay: purchaseDay, additionalObligations: extra, buffer: $0) }
            }
        }
        return TallyBookCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeading(title: "Can I afford this?", subtitle: "Compare a purchase against 30 days of known cash flows.")
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .bottom, spacing: 24) { purchaseFields(state) }
                    VStack(alignment: .leading, spacing: 10) { purchaseFields(state) }
                }
                DisclosureGroup {
                    Field(title: "Extra obligations today (\(state.currency))") { TextField("0", text: $obligations) }
                    Field(title: "Additional cash buffer (\(state.currency))") { TextField("0", text: $buffer) }
                    Label("Enter planned debt payments and pending outflows under Extra obligations. Extra obligations apply today. Same-day outflows are applied before inflows.", systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(TallyBookTheme.secondary)
                } label: {
                    VStack(alignment: .leading) {
                        Text("Adjust assumptions")
                        if amount(obligations) != 0 || amount(buffer) != 0 {
                            Text("Extra obligations today \(money(amount(obligations), state)) · Buffer \(money(amount(buffer), state))")
                                .font(.caption).foregroundStyle(TallyBookTheme.secondary)
                        }
                    }
                }
                if incompleteCash {
                    Label("Cash coverage through today is unverified. Treat the calculation as provisional.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(TallyBookTheme.ochre)
                }
                if let projection {
                    Text("Projected low · \(money(projection.lowestCash, state)) on \(projection.lowestDate)")
                        .font(.title3.weight(.semibold)).monospacedDigit()
                    Text("Cash floor \(money(projection.floor, state)) · Ending cash \(money(projection.endingCash, state))")
                    if projection.lowestCash < projection.floor {
                        Text("\(money(projection.floor - projection.lowestCash, state)) below the cash floor")
                            .foregroundStyle(TallyBookTheme.coral)
                    } else if projection.lowestCash == projection.floor {
                        Text("At the cash floor")
                    } else {
                        Text("\(money(projection.lowestCash - projection.floor, state)) above the cash floor")
                    }
                    Label(projection.scopeNotice, systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(TallyBookTheme.secondary)
                } else if estimate.cashTotal == nil || estimate.billsTotal == nil || estimate.incomeTotal == nil || estimate.reserved == nil {
                    Text(estimate.cash.isEmpty ? "Add a ledger-based cash, checking, or savings account to estimate." : "Add missing exchange rates to estimate.")
                } else if !purchase.isEmpty || amount(obligations) == nil || amount(buffer) == nil {
                    Text("Enter nonnegative amounts with up to two decimal places.")
                }
                Divider()
                DisclosureGroup("Calculation details") {
                DisclosureGroup("Posted cash · \(money(estimate.cashTotal, state))") {
                    ForEach(estimate.cash, id: \.account.id) { cash in
                        Button { evidence = .account(cash.account) } label: {
                            VStack(alignment: .leading) {
                                Text("\(cash.account.name) · \(money(cash.amount, state))")
                                Text(comparisonDetail(cash.comparison))
                                    .font(.caption).foregroundStyle(TallyBookTheme.secondary)
                            }
                        }.buttonStyle(TallyBookButtonStyle())
                    }
                }.disabled(estimate.cash.isEmpty)
                DisclosureGroup("Upcoming bills \(money(estimate.billsTotal, state)) · Income \(money(estimate.incomeTotal, state))") {
                    ForEach(estimate.flows, id: \.item.id) { bill in
                        Button("\(bill.item.name) · \(bill.item.date) · \(money(bill.amount, state))") { evidence = .recurring(bill.plan) }
                            .buttonStyle(TallyBookButtonStyle())
                    }
                }.disabled(estimate.flows.isEmpty)
                Button("See goal reserves · \(money(estimate.reserved, state))") { model.selectedPage = "Goals" }
                    .buttonStyle(TallyBookButtonStyle())
                if !estimate.pending.isEmpty {
                    DisclosureGroup("Pending cash transactions · \(estimate.pending.count)") {
                        transactionRows(estimate.pending, state: state)
                    }
                }
                }
            }
        }
    }

    @ViewBuilder private func purchaseFields(_ state: FinanceState) -> some View {
        Field(title: "Purchase amount (\(state.currency))") { TextField("Enter an amount", text: $purchase) }
            .frame(minWidth: 125)
        if let today = FinanceDate.date(FinanceDate.today),
           let end = FinanceDate.calendar.date(byAdding: .day, value: Affordability.days, to: today) {
            let selection = Binding<Date>(
                get: { FinanceDate.calendar.date(byAdding: .day, value: purchaseDay, to: today) ?? today },
                set: { purchaseDay = FinanceDate.calendar.dateComponents([.day], from: today, to: $0).day ?? 0 }
            )
            Field(title: "Purchase date") {
                DatePicker("Purchase date", selection: selection, in: today...end, displayedComponents: .date)
                    .labelsHidden().environment(\.timeZone, FinanceDate.calendar.timeZone)
            }
        }
    }

    private func dismissCharge(_ charge: RecurringCharge, environmentID: String?) {
        let today = FinanceDate.today
        guard environmentID == model.activeEnvironment?.id,
              let store = model.currentStore, let date = FinanceDate.date(charge.transaction.date),
              let expiration = FinanceDate.calendar.date(byAdding: .day, value: 7, to: date) else { return }
        do {
            try store.replaceMetadata {
                $0.reviewSnoozes = $0.reviewSnoozes.filter { $0.value > today }
                $0.reviewSnoozes[charge.id] = FinanceDate.string(expiration)
            }
            model.refresh()
        } catch {
            model.error = error.localizedDescription
        }
    }

    private func restoreCharge(_ charge: RecurringCharge, environmentID: String?) {
        guard environmentID == model.activeEnvironment?.id, let store = model.currentStore else { return }
        do {
            try store.replaceMetadata { $0.reviewSnoozes.removeValue(forKey: charge.id) }
            model.refresh()
            model.notice = "Charge restored to review."
        } catch {
            model.error = error.localizedDescription
        }
    }

    private func transactionRows(_ rows: [FinanceCore.Transaction], state: FinanceState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(rows.prefix(15)) { transaction in
                let currency = state.accounts.first { $0.id == transaction.accountID }?.currency ?? state.currency
                Button("\(transaction.date) · \(transaction.merchant) · \(tallyMoney(transaction.signedAmount, currency: currency, decimals: 2))") {
                    evidence = .transaction(transaction)
                }.buttonStyle(TallyBookButtonStyle())
            }
            if rows.count > 15 {
                Button("Open Transactions") { model.selectedPage = "Transactions" }
                    .buttonStyle(TallyBookButtonStyle())
            }
        }.padding(.top, 8)
    }

    private func amount(_ text: String) -> Decimal? {
        guard let value = tallyDecimal(text), value >= 0, value <= 1_000_000_000_000,
              value == value.rounded() else { return nil }
        return value
    }

    private func money(_ value: Decimal?, _ state: FinanceState) -> String {
        value.map { tallyMoney($0, currency: state.currency, decimals: 2) } ?? "Unavailable"
    }

    private func statementDetail(_ status: ConnectionStatus) -> String {
        switch status.state {
        case .waiting: status.lastFileName ?? "Statement needs review"
        case .overdue: "Statement expected"
        case .noStatement: "No statement imported"
        case .current: "Statement received"
        }
    }

    private func comparisonDetail(_ comparison: Reconciliation?) -> String {
        guard let comparison else { return "No statement comparison" }
        if comparison.isStale || comparison.difference != 0 { return "Comparison needs review · \(comparison.date)" }
        return "Last matched statement · \(comparison.date)"
    }
}
