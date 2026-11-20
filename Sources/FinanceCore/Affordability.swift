import Foundation

/// A cash-only scenario for a dated purchase and a fixed cash-flow horizon.
public struct Affordability {
    public static let days = 30

    public struct Cash {
        public let account: Account
        public let amount: Decimal?
        public let comparison: Reconciliation?
    }

    public struct Flow {
        public let item: CashForecastItem
        public let amount: Decimal?
        public let plan: RecurringItem
    }

    public let cash: [Cash]
    public let flows: [Flow]
    public let day: String
    public let reserved: Decimal?
    public let pending: [Transaction]

    public init(state: FinanceState, day: String = FinanceDate.today) {
        self.day = day
        let accounts = state.accounts.filter { !$0.isArchived && $0.openingDate <= day }
        let liquid = accounts.filter { $0.kind.isLiquid && $0.valuationMode == .ledger }
        let liquidIDs = Set(liquid.map(\.id))
        let comparisons = Dictionary(grouping: state.reconciliations.filter { $0.date <= day }, by: \.accountID)
        cash = liquid.map { account in
            let comparison = comparisons[account.id]?.reversed().max { $0.date < $1.date }
            return Cash(account: account, amount: FinanceEngine.converted(
                FinanceEngine.balance(account, in: state, asOf: day),
                from: account.currency, in: state, asOf: day
            ), comparison: comparison)
        }

        let allocations = Dictionary(grouping: state.goals.flatMap(\.allocations), by: \.accountID)
        let reserves = liquid.map { account in
            FinanceEngine.converted(allocations[account.id, default: []].reduce(0) { $0 + $1.amount },
                                    from: account.currency, in: state, asOf: day)
        }
        reserved = Self.total(reserves)

        let byID = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })
        var forecast = state
        forecast.recurring = state.recurring.filter {
            ($0.kind == .expense || ($0.kind == .income && liquidIDs.contains($0.accountID)))
                && $0.frequency == "monthly" && byID[$0.accountID] != nil
        }
        // Forecast items use the plan ID followed by the ten-character due date.
        let plans = Dictionary(uniqueKeysWithValues: forecast.recurring.map { ($0.id, $0) })
        flows = FinanceEngine.upcoming(forecast, asOf: day, days: Self.days).compactMap { item in
            guard let plan = plans[String(item.id.dropLast(10))], let account = byID[item.accountID] else { return nil }
            return Flow(item: item, amount: FinanceEngine.converted(item.amount, from: account.currency, in: state, asOf: day), plan: plan)
        }
        pending = state.transactions.filter {
            $0.status == .pending && liquidIDs.contains($0.accountID)
        }.sorted { $0.date > $1.date }
    }

    public var cashTotal: Decimal? { cash.isEmpty ? nil : Self.total(cash.map(\.amount)) }
    public var billsTotal: Decimal? { Self.total(flows.filter { !$0.item.isIncome }.map(\.amount)) }
    public var incomeTotal: Decimal? { Self.total(flows.filter { $0.item.isIncome }.map(\.amount)) }

    public struct Projection {
        public let lowestCash: Decimal
        public let lowestDate: String
        public let endingCash: Decimal
        public let floor: Decimal

        public var scopeNotice: String {
            "This estimate uses included cash accounts and confirmed monthly cash flows. Omitted accounts and annual or other nonmonthly obligations can change the result, even when included balances reconcile. Enter any missing outflows under Extra obligations."
        }
    }

    public func project(purchase: Decimal, purchaseDay: Int, additionalObligations: Decimal, buffer: Decimal) -> Projection? {
        guard let cashTotal, let reserved, billsTotal != nil, incomeTotal != nil,
              (0...Self.days).contains(purchaseDay), let start = FinanceDate.date(day),
              let date = FinanceDate.calendar.date(byAdding: .day, value: purchaseDay, to: start) else { return nil }
        var cash = cashTotal - additionalObligations
        var lowest = cash
        var lowestDate = day
        // At equal dates, apply outflows first because their settlement order is unknown.
        var events: [(date: String, amount: Decimal)] = [(FinanceDate.string(date), -purchase)]
        for flow in flows {
            guard let amount = flow.amount else { return nil }
            events.append((flow.item.date, flow.item.isIncome ? amount : -amount))
        }
        for event in events.sorted(by: { ($0.date, $0.amount) < ($1.date, $1.amount) }) {
            cash += event.amount
            if cash < lowest {
                lowest = cash
                lowestDate = event.date
            }
        }
        return Projection(lowestCash: lowest, lowestDate: lowestDate, endingCash: cash, floor: reserved + buffer)
    }

    private static func total(_ amounts: [Decimal?]) -> Decimal? {
        let known = amounts.compactMap { $0 }
        guard known.count == amounts.count else { return nil }
        return known.reduce(0, +)
    }
}
