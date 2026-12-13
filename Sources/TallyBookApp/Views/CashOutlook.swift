import SwiftUI
import FinanceCore

/// A display order for the two sources in the projection. FinanceCore alone
/// determines which records count, how they convert and the resulting balance.
struct CashOutlook {
    struct Movement: Identifiable {
        enum Source {
            case plan(RecurringItem)
            case posting(Transaction)
        }
        let id: String
        let day: String
        let name: String
        let amount: Decimal
        let source: Source

        var isIncome: Bool {
            switch source {
            case .plan(let plan): plan.kind == .income
            case .posting(let entry): entry.kind == .income
            }
        }
    }

    let estimate: Affordability
    let baseline: Affordability.Projection?
    let currency: String
    let movements: [Movement]
    let missingRates: String

    init(estimate: Affordability, state: FinanceState) {
        self.estimate = estimate
        currency = state.currency
        baseline = estimate.project(purchase: 0, purchaseDay: 0, additionalObligations: 0, buffer: 0)
        var rates = Set(estimate.cash.filter { $0.amount == nil }.map(\.account.currency))
        var entries: [Movement] = []
        for flow in estimate.flows {
            let item = flow.item
            if let amount = flow.amount {
                entries.append(Movement(id: "plan-" + item.id, day: item.date, name: item.name,
                                        amount: item.isIncome ? amount : -amount, source: .plan(flow.plan)))
            } else if let account = state.accounts.first(where: { $0.id == item.accountID }) {
                rates.insert(account.currency)
            }
        }
        for posting in estimate.scheduled {
            let entry = posting.transaction
            if let amount = posting.signedAmount {
                entries.append(Movement(id: "entry-" + entry.id, day: entry.date, name: entry.merchant,
                                        amount: amount, source: .posting(entry)))
            } else if let cash = estimate.cash.first(where: {
                $0.account.id == entry.accountID || $0.account.id == entry.destinationAccountID
            }) {
                rates.insert(cash.account.currency)
            }
        }
        movements = entries.sorted { ($0.day, $0.amount, $0.id) < ($1.day, $1.amount, $1.id) }
        missingRates = rates.sorted().joined(separator: ", ")
    }

    func money(_ value: Decimal) -> String {
        tallyMoney(value, currency: currency, decimals: value == value.rounded(scale: 0) ? 0 : 2)
    }

    func date(_ day: String) -> String {
        day == estimate.day ? "Today" : BookDate.label(day, year: false)
    }

    var qualification: String? {
        var notes: [String] = []
        let count = estimate.unverifiedCash.count
        if count > 0 { notes.append(count == 1 ? "1 balance unverified" : "\(count) balances unverified") }
        let pending = estimate.pending.count
        if pending > 0 { notes.append(pending == 1 ? "1 pending item excluded" : "\(pending) pending items excluded") }
        if !movements.contains(where: { $0.amount < 0 }) { notes.append("No upcoming payments recorded") }
        return notes.isEmpty ? nil : notes.joined(separator: " · ")
    }

    func margin(_ projection: Affordability.Projection) -> String {
        let gap = projection.lowestCash - projection.floor
        if projection.lowestCash < 0 {
            let shortfall = "Cash falls \(money(-projection.lowestCash)) below zero"
            return projection.floor == 0 ? shortfall : shortfall + " · \(money(-gap)) below the amount set aside"
        }
        if projection.floor == 0 {
            return gap == 0 ? "Cash reaches zero" : "No cash set aside"
        }
        if gap == 0 { return "Exactly at the amount set aside" }
        return "\(money(abs(gap))) \(gap < 0 ? "below" : "above") the \(money(projection.floor)) set aside"
    }
}

struct CashOutlookView: View {
    @EnvironmentObject private var model: AppModel
    var compact = false
    @State private var presenting = false
    @State private var day = FinanceDate.today
    @State private var loaded: (key: String, outlook: CashOutlook)?

    private var key: String {
        (model.activeEnvironment?.id ?? "") + ":" + String(model.currentStore?.document.revision ?? -1) + ":" + day
    }

    var body: some View {
        Group {
            if compact {
                plannerButton
            } else if let loaded, loaded.key == key {
                card(loaded.outlook)
            } else {
                ProgressView("Updating cash outlook…").frame(maxWidth: .infinity, minHeight: 110)
            }
        }
        .task(id: key) {
            guard let state = model.state else { return }
            let request = key, today = day
            let estimate = await Task.detached(priority: .userInitiated) {
                Affordability(state: state, day: today)
            }.value
            guard !Task.isCancelled, request == key else { return }
            loaded = (request, CashOutlook(estimate: estimate, state: state))
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            presenting = false
            day = FinanceDate.today
        }
        .sheet(isPresented: $presenting) {
            if let loaded, model.state != nil {
                PurchasePlanner(outlook: loaded.outlook)
                    .disabled(loaded.key != key)
            }
        }
    }

    private var plannerButton: some View {
        Button { presenting = true } label: {
            Label("Can I afford this?", systemImage: "calendar.badge.clock")
        }
        .buttonStyle(TallyBookButtonStyle(prominent: !compact))
        .disabled(loaded?.key != key)
    }

    private func card(_ outlook: CashOutlook) -> some View {
        TallyBookCard(padding: 20) {
            if let base = outlook.baseline {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        SectionHeading(title: "Cash outlook", subtitle: "Next 30 days · Combined cash accounts")
                        Spacer()
                        plannerButton
                    }
                    if let qualification = outlook.qualification {
                        Label(qualification, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(TallyBookTheme.ochre).font(.callout)
                    }
                    HStack(alignment: .center, spacing: 22) {
                        VStack(alignment: .leading, spacing: 6) {
                            Eyebrow(text: "Projected low · " + outlook.date(base.lowestDate))
                            AmountText(amount: base.lowestCash, size: 32, currency: outlook.currency)
                            Text(outlook.margin(base)).font(.callout)
                                .foregroundStyle(base.lowestCash < base.floor ? TallyBookTheme.coral : TallyBookTheme.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
                        Divider()
                        VStack(alignment: .leading, spacing: 10) {
                            if outlook.movements.isEmpty {
                                Text("Add recurring bills and income to see when cash may run low.")
                                    .font(.callout).foregroundStyle(TallyBookTheme.secondary)
                                Button("Set up recurring items") { model.openSettings(.recurring) }.buttonStyle(.link)
                            } else {
                                next("Next payment", outlook.movements.first { $0.amount < 0 }, outlook)
                                next("Next income", outlook.movements.first { $0.isIncome && $0.amount > 0 }, outlook)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.fixedSize(horizontal: false, vertical: true)
                }
            } else {
                CashSetup(needsAccount: outlook.estimate.cash.isEmpty, currencies: outlook.missingRates)
            }
        }
    }

    private func next(_ title: String, _ movement: CashOutlook.Movement?, _ outlook: CashOutlook) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(TallyBookTheme.secondary)
            if let movement {
                HStack {
                    Text(movement.name).lineLimit(1).help(movement.name)
                    Text(outlook.date(movement.day)).foregroundStyle(TallyBookTheme.secondary).fixedSize()
                    Spacer(minLength: 0)
                    Text(outlook.money(abs(movement.amount))).monospacedDigit().fixedSize()
                }
            } else {
                Text("None recorded").foregroundStyle(TallyBookTheme.secondary)
            }
        }.accessibilityElement(children: .combine)
    }
}

struct CashSetup: View {
    @EnvironmentObject private var model: AppModel
    let needsAccount: Bool
    let currencies: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeading(title: "Cash outlook")
            if needsAccount {
                Text("Use a checking, savings or cash account with an opening balance dated today or earlier to plan a purchase.")
                Button("Open Accounts") { model.selectedPage = "Accounts" }.buttonStyle(.link)
            } else {
                Text("Add exchange rates for \(currencies) to estimate your next 30 days.")
                Button("Open Currency & valuation") { model.openSettings(.currency) }.buttonStyle(.link)
            }
        }
    }
}
