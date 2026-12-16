import SwiftUI
import FinanceCore

struct WeeklyReviewView: View {
    @EnvironmentObject private var model: AppModel
    var embedded = false
    var shownOnHome: Set<String> = []
    @State private var evidence: Evidence?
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
            Group {
                if embedded {
                    inbox(state)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            ViewThatFits(in: .horizontal) {
                                HStack { reviewTitle; Spacer(); CashOutlookView(compact: true) }
                                VStack(alignment: .leading, spacing: 12) { reviewTitle; CashOutlookView(compact: true) }
                            }
                            inbox(state)
                        }.frame(maxWidth: 680).padding(24)
                    }.frame(maxWidth: .infinity)
                }
            }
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
            Text("Weekly review").font(.system(size: 30, weight: .medium, design: .serif))
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var weekRange: String {
        let today = FinanceDate.today
        guard let end = FinanceDate.date(today),
              let start = FinanceDate.calendar.date(byAdding: .day, value: -6, to: end) else { return today }
        return BookDate.rangeLabel(FinanceDate.string(start), today)
    }

    private func inbox(_ state: FinanceState) -> some View {
        let today = FinanceDate.today
        let start = FinanceDate.date(today).flatMap {
            FinanceDate.calendar.date(byAdding: .day, value: -6, to: $0)
        }.map(FinanceDate.string) ?? today
        let review = state.transactions.filter {
            !shownOnHome.contains($0.id) && (($0.kind == .expense && $0.categoryID == nil && $0.splits.isEmpty)
            || ($0.kind == .transfer && $0.status == .pending))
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
                                        Text(item.coverage.balanceEvidenceDate.map { "Balance last verified " + BookDate.label($0) } ?? "Last verification date unknown")
                                    }
                                    ForEach(item.coverage.unverifiedPeriods, id: \.start) { gap in
                                        Text("Statement coverage missing · \(BookDate.rangeLabel(gap.start, gap.end))")
                                    }
                                }.font(.subheadline).foregroundStyle(TallyBookTheme.secondary)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(TallyBookTheme.forest)
                            }.padding(.vertical, 5).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityHint("Opens statement comparisons")
                    }
                } else {
                    Label(quiet ? (shownOnHome.isEmpty ? "Nothing needs review this week" : "No other items to review") : "Needs your attention",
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
                                Text("\(BookDate.label(charge.transaction.date)) · \(charge.plan.name)")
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
        Button("Import statement") { model.showingImport = true }.disabled(!model.hasActiveAccounts)
        Button("Find recurring patterns") { evidence = .patterns }
        if model.inboxPath != nil { Button("Check statement folder") { model.checkInbox() } }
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
                Button("\(BookDate.label(transaction.date)) · \(transaction.merchant) · \(tallyMoney(transaction.signedAmount, currency: currency, decimals: 2))") {
                    evidence = .transaction(transaction)
                }.buttonStyle(TallyBookButtonStyle())
            }
            if rows.count > 15 {
                Button("Open Transactions") { model.selectedPage = "Transactions" }
                    .buttonStyle(TallyBookButtonStyle())
            }
        }.padding(.top, 8)
    }

    private func statementDetail(_ status: ConnectionStatus) -> String {
        switch status.state {
        case .waiting: status.lastFileName ?? "Statement needs review"
        case .overdue: "Statement expected"
        case .noStatement: "No statement imported"
        case .current: "Statement received"
        }
    }
}
