import Foundation

public enum FinanceEngine {
    private static let moneyLimit: Decimal = 1_000_000_000_000_000_000

    public static func validate(_ state: FinanceState) throws {
        guard state.schemaVersion == 1 else { throw FinanceError.invalid("This vault schema is not supported by this version of Tally Book.") }
        func unique(_ values: [String], _ label: String) throws { if Set(values).count != values.count { throw FinanceError.invalid("Duplicate \(label) identity.") } }
        try unique(state.accounts.map(\.id), "account"); try unique(state.transactions.map(\.id), "transaction")
        try unique(state.categories.map(\.id), "category"); try unique(state.budgets.map(\.id), "budget")
        try unique(state.holdings.map(\.id), "holding"); try unique(state.goals.map(\.id), "goal")
        try unique(state.investmentActivities.map(\.id), "investment activity"); try unique(state.valuations.map(\.id), "valuation")
        try unique(state.recurring.map(\.id), "recurring item"); try unique(state.rules.map(\.id), "rule")
        try unique(state.reconciliations.map(\.id), "reconciliation"); try unique(state.importBatches.map(\.id), "import batch")
        try unique(state.exchangeRates.map(\.id), "exchange rate")
        try unique(state.payees.map(\.id), "payee"); try unique(state.importProfiles.map(\.id), "import profile")
        let accounts = Dictionary(uniqueKeysWithValues: state.accounts.map { ($0.id, $0) })
        let categories = Set(state.categories.map(\.id))
        func validMoney(_ value: Decimal) -> Bool { !value.isNaN && value >= -moneyLimit && value <= moneyLimit }
        for account in state.accounts {
            guard !account.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, validMoney(account.openingBalance), FinanceDate.date(account.openingDate) != nil else { throw FinanceError.invalid("Account name, opening balance, and opening date must be valid.") }
            if let value = account.manualValue, !validMoney(value) { throw FinanceError.invalid("Account valuation is invalid.") }
            if let date = account.valuationDate, FinanceDate.date(date) == nil { throw FinanceError.invalid("Account valuation date is invalid.") }
        }
        for payee in state.payees {
            let key = payee.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !payee.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw FinanceError.invalid("Every payee needs a match key and a name.") }
            guard payee.timesSeen >= 0 else { throw FinanceError.invalid("A payee cannot be seen a negative number of times.") }
            if let category = payee.categoryID, !categories.contains(category) { throw FinanceError.invalid("Payee \(payee.displayName) refers to a category that no longer exists.") }
            if let account = payee.accountID, accounts[account] == nil { throw FinanceError.invalid("Payee \(payee.displayName) refers to an account that no longer exists.") }
            if let destination = payee.destinationAccountID, accounts[destination] == nil { throw FinanceError.invalid("Payee \(payee.displayName) transfers to an account that no longer exists.") }
            if payee.kind == .transfer {
                guard let destination = payee.destinationAccountID else { throw FinanceError.invalid("A transfer payee needs a destination account.") }
                if let scoped = payee.accountID, scoped == destination { throw FinanceError.invalid("A transfer payee's destination must differ from the account it is scoped to.") }
            }
        }
        for profile in state.importProfiles {
            guard !profile.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw FinanceError.invalid("Every import profile needs a file signature.") }
            guard accounts[profile.accountID] != nil else { throw FinanceError.invalid("Import profile \(profile.key) refers to an account that no longer exists.") }
        }
        for transaction in state.transactions {
            guard let account = accounts[transaction.accountID] else { throw FinanceError.invalid("Transaction refers to a missing account.") }
            guard FinanceDate.date(transaction.date) != nil, validMoney(transaction.amount) else { throw FinanceError.invalid("Transaction date or amount is invalid.") }
            guard !transaction.merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw FinanceError.invalid("Enter a description for the transaction.") }
            if let category = transaction.categoryID, !categories.contains(category) { throw FinanceError.invalid("Transaction category no longer exists.") }
            if transaction.kind == .transfer {
                guard transaction.amount >= 0, let destinationID = transaction.destinationAccountID, let destination = accounts[destinationID], destinationID != account.id else { throw FinanceError.invalid("Transfers need distinct source and destination accounts and a positive amount.") }
                guard account.currency == destination.currency else { throw FinanceError.invalid("Cross-currency transfers require explicit currency conversion; import separate reconciled account adjustments instead.") }
                guard transaction.splits.isEmpty else { throw FinanceError.invalid("Transfers cannot contain spending splits.") }
            }
            if !transaction.splits.isEmpty {
                guard transaction.kind == .expense || transaction.kind == .income else { throw FinanceError.invalid("Only income and expenses support category splits.") }
                guard transaction.splits.reduce(Decimal(0), { $0 + $1.amount }) == transaction.amount else { throw FinanceError.invalid("The split amounts must equal the transaction amount exactly.") }
                guard transaction.splits.allSatisfy({ categories.contains($0.categoryID) && validMoney($0.amount) }) else { throw FinanceError.invalid("A split refers to an invalid category or amount.") }
            }
            guard postings(for: transaction).reduce(Decimal(0), { $0 + $1.amount }) == 0 else { throw FinanceError.invalid("Transaction ledger postings are not balanced.") }
        }
        try unique(state.everydayBudgets.map(\.month), "everyday budget month")
        for target in state.everydayBudgets {
            try target.validate(in: state)
        }
        var monthCategories = Set<String>()
        for budget in state.budgets {
            guard categories.contains(budget.categoryID), budget.planned >= 0, validMoney(budget.planned), FinanceDate.date(budget.month + "-01") != nil else { throw FinanceError.invalid("Budget category, month, and amount must be valid.") }
            guard monthCategories.insert(budget.month + ":" + budget.categoryID).inserted else { throw FinanceError.invalid("Only one budget amount is allowed per category and month.") }
            if !budget.items.isEmpty {
                try unique(budget.items.map(\.id), "budget line item")
                guard budget.items.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.amount >= 0 && validMoney($0.amount) }) else { throw FinanceError.invalid("Every budget line item needs a name and a nonnegative amount.") }
                guard budget.itemsTotal == budget.planned else { throw FinanceError.invalid("The line items for this category add up to \(budget.itemsTotal) but the category is planned at \(budget.planned). Change the items or the total so they agree.") }
            }
        }
        for holding in state.holdings {
            guard accounts[holding.accountID] != nil, holding.quantity >= 0, holding.price >= 0, validMoney(holding.quantity), validMoney(holding.price), validMoney(holding.quantity * holding.price), FinanceDate.date(holding.priceDate) != nil, FinanceDate.date(holding.snapshotDate) != nil else { throw FinanceError.invalid("Holding account, quantity, price, or valuation date is invalid.") }
        }
        for holding in state.holdings { if let basis=holding.costBasis, !validMoney(basis) || basis < 0 { throw FinanceError.invalid("Cost basis must be a finite nonnegative amount.") } }
        for activity in state.investmentActivities {
            guard accounts[activity.accountID] != nil, FinanceDate.date(activity.date) != nil, activity.quantity >= 0, activity.price >= 0, activity.amount >= 0, validMoney(activity.quantity), validMoney(activity.price), validMoney(activity.amount) else { throw FinanceError.invalid("Investment activity values are invalid.") }
            if activity.kind == .split && activity.quantity <= 0 { throw FinanceError.invalid("A split ratio must be positive.") }
            if [.buy, .sell].contains(activity.kind) && (activity.quantity <= 0 || activity.price <= 0 || activity.amount <= 0) { throw FinanceError.invalid("Purchases and sales need positive quantity, execution price, and cash amount.") }
            let sameDaySnapshots = state.holdings.filter { $0.accountID == activity.accountID && $0.symbol.caseInsensitiveCompare(activity.symbol) == .orderedSame && $0.snapshotDate == activity.date }
            let recorded = FinanceDate.timestampDate(activity.recordedAt)
            let laterClosingSnapshot = sameDaySnapshots.contains { snapshot in
                guard let closed=FinanceDate.timestampDate(snapshot.recordedAt) else{return false}
                return recorded == nil || closed > recorded!
            }
            if !sameDaySnapshots.isEmpty && !laterClosingSnapshot && [.buy, .sell, .reinvestment, .split, .transferIn, .transferOut].contains(activity.kind) {
                guard sameDaySnapshots.contains(where: { $0.id == activity.afterSnapshotID && $0.revision == activity.afterSnapshotRevision }) else { throw FinanceError.invalid("This activity shares a date with a position snapshot. Confirm which snapshot it happened after, or correct the snapshot directly.") }
            }
            if let linked = activity.linkedTransactionID, !state.transactions.contains(where: { $0.id == linked && $0.accountID == activity.accountID }) { throw FinanceError.invalid("The investment activity’s linked cash transaction is missing.") }
        }
        if currentHoldings(state).contains(where: { $0.quantity < 0 }) { throw FinanceError.invalid("Investment activity cannot sell or transfer more units than the recorded position.") }
        for goal in state.goals {
            if let house = goal.housePlan {
                let amounts = [house.purchasePrice, house.downPaymentPercent, house.closingCosts, house.movingCosts, house.reserves, house.mortgageRate, house.annualTax, house.annualInsurance, house.monthlyHOA]
                guard amounts.allSatisfy({ validMoney($0) && $0 >= 0 }), house.purchasePrice > 0, house.downPaymentPercent <= 100, house.mortgageRate <= 100, (1...60).contains(house.mortgageYears) else { throw FinanceError.invalid("House assumptions need a positive price, down payment from 0–100%, nonnegative costs, and a mortgage term from 1–60 years.") }
            }
            guard validMoney(goal.targetAmount), validMoney(goal.monthlyContribution), validMoney(goal.annualGrowthRate), validMoney(goal.inflationRate), goal.targetAmount > 0, goal.monthlyContribution >= 0, FinanceDate.date(goal.targetDate) != nil, goal.annualGrowthRate > -100, goal.inflationRate > -100, goal.annualGrowthRate <= 100, goal.inflationRate <= 100, FinanceDate.monthDistance(from:FinanceDate.today,to:goal.targetDate) <= 1200 else { throw FinanceError.invalid("Goal amount, date, contribution, or growth assumptions are invalid.") }
            for allocation in goal.allocations {
                guard let account = accounts[allocation.accountID], allocation.amount >= 0, validMoney(allocation.amount) else { throw FinanceError.invalid("Goal allocation must refer to an existing account and a valid amount.") }
                guard isEligible(account, for: goal) else { throw FinanceError.invalid("\(account.name) is not eligible to fund \(goal.name). Select the account explicitly if those funds are appropriate.") }
            }
        }
        for item in state.recurring {
            guard accounts[item.accountID] != nil, (1...31).contains(item.dayOfMonth), item.amount >= 0, validMoney(item.amount), item.frequency == "monthly", item.kind == .income || item.kind == .expense else { throw FinanceError.invalid("Recurring item account, date, or amount is invalid.") }
        }
        for rule in state.rules { guard categories.contains(rule.categoryID), !rule.contains.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw FinanceError.invalid("A categorization rule needs a matching phrase and an existing category.") } }
        var merchants = Set<String>()
        for rule in state.rules where rule.exactPurchase == true {
            guard merchants.insert(PurchaseRules.key(rule.contains)).inserted,
                  state.categories.contains(where: { $0.id == rule.categoryID && !$0.isIncome }) else {
                throw FinanceError.invalid("Use one spending category per exact merchant rule.")
            }
        }
        for valuation in state.valuations { guard accounts[valuation.accountID] != nil, FinanceDate.date(valuation.date) != nil, validMoney(valuation.value) else { throw FinanceError.invalid("Valuation account, date, or amount is invalid.") } }
        for reconciliation in state.reconciliations { guard accounts[reconciliation.accountID] != nil, FinanceDate.date(reconciliation.date) != nil, validMoney(reconciliation.statementBalance), validMoney(reconciliation.ledgerBalance), reconciliation.statementStartDate.map({ FinanceDate.date($0) != nil && $0 <= reconciliation.date }) ?? true else { throw FinanceError.invalid("Reconciliation account, date, or balances are invalid.") } }
        for batch in state.importBatches { guard accounts[batch.accountID] != nil else { throw FinanceError.invalid("Import history refers to a missing account.") } }
        for rate in state.exchangeRates { guard rate.rateToBase > 0, validMoney(rate.rateToBase), FinanceDate.date(rate.date) != nil else { throw FinanceError.invalid("Exchange rate must be positive and dated.") } }
    }

    /// The financial and category sides are always equal and opposite. Category accounts are internal ledger identities.
    public static func postings(for transaction: Transaction) -> [LedgerPosting] {
        switch transaction.kind {
        case .transfer:
            return [.init(accountID: transaction.accountID, amount: -transaction.amount), .init(accountID: transaction.destinationAccountID ?? "unresolved:transfer", amount: transaction.amount)]
        case .adjustment:
            return [.init(accountID: transaction.accountID, amount: transaction.amount), .init(accountID: "equity:adjustments", amount: -transaction.amount)]
        case .expense, .income:
            let accountAmount = transaction.kind == .expense ? -transaction.amount : transaction.amount
            var result = [LedgerPosting(accountID: transaction.accountID, amount: accountAmount)]
            let prefix = transaction.kind == .expense ? "expense:" : "income:"
            if transaction.splits.isEmpty { result.append(.init(accountID: prefix + (transaction.categoryID ?? "uncategorized"), amount: -accountAmount)) }
            else { result += transaction.splits.map { .init(accountID: prefix + $0.categoryID, amount: transaction.kind == .expense ? $0.amount : -$0.amount) } }
            return result
        }
    }

    /// Account forms accept debt as a positive amount owed; ledger entries remain signed.
    public static func enteredAccountBalance(_ amount: Decimal, kind: AccountKind, isCreditBalance: Bool = false) -> Decimal {
        guard kind.isLiability else { return amount }
        return isCreditBalance ? abs(amount) : -abs(amount)
    }

    public static func latestValuation(_ account: Account, in state: FinanceState, asOf day: String) -> AccountValuation? {
        var values = state.valuations.filter { $0.accountID == account.id && $0.date <= day }
        if let amount = account.manualValue, let date = account.valuationDate, date <= day {
            values.append(.init(id: "current", accountID: account.id, date: date, value: amount))
        }
        return values.sorted { $0.date < $1.date }.last
    }

    public static func balance(_ account: Account, in state: FinanceState, asOf: String? = nil) -> Decimal {
        balance(account, in: state, day: asOf ?? FinanceDate.today, transactions: state.transactions)
    }

    private static func balance(_ account: Account, in state: FinanceState, day: String, transactions: [Transaction]) -> Decimal {
        if account.valuationMode == .manual {
            if let last = latestValuation(account, in: state, asOf: day) { return last.value }
            return account.openingDate <= day ? account.openingBalance : 0
        }
        guard account.openingDate <= day else { return 0 }
        var value = account.openingBalance
        for transaction in transactions where transaction.status == .posted && transaction.date >= account.openingDate && transaction.date <= day {
            if transaction.accountID == account.id { value += transaction.signedAmount }
            if transaction.kind == .transfer && transaction.destinationAccountID == account.id { value += transaction.amount }
        }
        if account.valuationMode == .holdings {
            value += currentHoldings(state, accountID: account.id, asOf: day).reduce(Decimal(0)) { $0 + $1.marketValue }
            for activity in state.investmentActivities where activity.accountID == account.id && activity.date >= account.openingDate && activity.date <= day && activity.linkedTransactionID == nil {
                switch activity.kind {
                case .buy, .fee: value -= activity.amount
                case .sell, .dividend: value += activity.amount
                default: break
                }
            }
        }
        return value.rounded()
    }

    public static func currentHoldings(_ state: FinanceState, accountID: String? = nil, asOf: String? = nil) -> [Holding] {
        let day = asOf ?? FinanceDate.today
        let candidates = state.holdings.filter { (accountID == nil || $0.accountID == accountID) && $0.snapshotDate <= day && $0.priceDate <= day }
        var latest: [String: Holding] = [:]
        for item in candidates.enumerated().sorted(by: { ($0.element.snapshotDate, FinanceDate.timestampDate($0.element.recordedAt) ?? .distantPast, $0.offset) < ($1.element.snapshotDate, FinanceDate.timestampDate($1.element.recordedAt) ?? .distantPast, $1.offset) }) {
            let holding = item.element
            latest[holding.accountID + ":" + holding.symbol.uppercased()] = holding
        }
        // Activity can establish a new position before its first imported holdings snapshot.
        for activity in state.investmentActivities where (accountID == nil || activity.accountID == accountID) && activity.date <= day && !activity.symbol.isEmpty && [.buy, .sell, .reinvestment, .split, .transferIn, .transferOut].contains(activity.kind) {
            let key = activity.accountID + ":" + activity.symbol.uppercased()
            if latest[key] == nil {
                latest[key] = Holding(id: "activity-position:" + key, accountID: activity.accountID, symbol: activity.symbol, name: activity.symbol, quantity: 0, price: 0, priceDate: "0001-01-01", snapshotDate: "0001-01-01")
            }
        }
        for key in Array(latest.keys) {
            guard var holding = latest[key] else { continue }
            let activities = state.investmentActivities.filter { $0.accountID == holding.accountID && $0.symbol.caseInsensitiveCompare(holding.symbol) == .orderedSame && ($0.date > holding.snapshotDate || ($0.date == holding.snapshotDate && $0.afterSnapshotID == holding.id && $0.afterSnapshotRevision == holding.revision)) && $0.date <= day }.sorted { $0.date < $1.date }
            for activity in activities {
                switch activity.kind {
                case .buy, .reinvestment, .transferIn: holding.quantity += activity.quantity
                case .sell, .transferOut: holding.quantity -= activity.quantity
                case .split: holding.quantity *= activity.quantity; if activity.quantity > 0 { holding.price /= activity.quantity }
                default: break
                }
                if activity.price > 0 && activity.date >= holding.priceDate && activity.kind != .split { holding.price = activity.price; holding.priceDate = activity.date }
                // Basis is unavailable after activity without lot-level provenance. Do not fabricate gains.
                if [.buy, .sell, .reinvestment, .transferIn, .transferOut].contains(activity.kind) { holding.costBasis = nil }
            }
            latest[key] = holding
        }
        return latest.values.sorted { $0.marketValue > $1.marketValue }
    }

    public static func converted(_ amount: Decimal, from currency: String, in state: FinanceState, asOf: String) -> Decimal? {
        if currency == state.currency { return amount }
        guard let rate = state.exchangeRates.filter({ $0.currency == currency && $0.date <= asOf }).sorted(by: { $0.date < $1.date }).last else { return nil }
        return (amount * rate.rateToBase).rounded()
    }

    public static func overview(_ state: FinanceState, month: String? = nil, asOf: String? = nil) -> FinancialOverview {
        let day = asOf ?? FinanceDate.today; let period = month ?? FinanceDate.month(day)
        var assets: Decimal = 0; var liabilities: Decimal = 0; var cash: Decimal = 0; var warnings: [String] = []
        for account in state.accounts where account.includedInNetWorth {
            guard let value = converted(balance(account, in: state, asOf: day), from: account.currency, in: state, asOf: day) else { warnings.append("Missing \(account.currency) conversion for \(account.name); totals are incomplete."); continue }
            if !hasBalanceCoverage(account,in:state,asOf:day) { warnings.append("Historical balance coverage is incomplete for \(account.name).") }
            if value >= 0 { assets += value } else { liabilities -= value }
            if account.kind.isLiquid { cash += value }
            if account.valuationMode == .manual && (account.valuationDate == nil || account.valuationDate! > day) && !state.valuations.contains(where: { $0.accountID == account.id && $0.date <= day }) { warnings.append("\(account.name) has no dated valuation.") }
        }
        let activity = monthlyActivity(state, months: [period], through: day, includeCategories: false)[period]
        let income = activity?.income ?? 0, spending = activity?.spending ?? 0
        let known = activity?.income != nil && activity?.missingIncomeConversion == false
        if activity?.missingConversion == true {
            warnings.append("Spending and income totals are incomplete because some dated currency conversions are missing.")
        }
        let total = state.budgets.filter { $0.month == period }.reduce(Decimal(0)) { $0 + $1.planned }
        if !known { warnings.append("Income coverage is incomplete. Savings capacity is unknown until income is recorded.") }
        if state.transactions.isEmpty { warnings.append("Import statements or add transactions to understand your cash flow.") }
        return FinancialOverview(netWorth: assets-liabilities, assets: assets, liabilities: liabilities, cash: cash, income: income, spending: spending, budgetTotal: total, budgetRemaining: total-spending, incomeKnown: known, savingsRate: known && income > 0 && activity?.recordedSpending != nil ? ((income-spending)/income*100).rounded(scale: 1) : nil, month: period, asOf: day, warnings: warnings)
    }

    public static func monthlySpending(_ state: FinanceState, month: String) -> Decimal { periodTotal(state, month: month, kind: .expense) }
    public static func monthlyIncome(_ state: FinanceState, month: String) -> Decimal { periodTotal(state, month: month, kind: .income) }
    private static func periodTotal(_ state: FinanceState, month: String, kind: TransactionKind) -> Decimal {
        let currencies = Dictionary(uniqueKeysWithValues: state.accounts.map { ($0.id, $0.currency) })
        return state.transactions.filter { $0.status == .posted && $0.kind == kind && FinanceDate.month($0.date) == month }.reduce(Decimal(0)) { total, t in total + (converted(t.amount, from: currencies[t.accountID] ?? state.currency, in: state, asOf: t.date) ?? 0) }
    }
    public static func categorySpending(_ state: FinanceState, categoryID: String, month: String) -> Decimal {
        let currencies = Dictionary(uniqueKeysWithValues: state.accounts.map { ($0.id, $0.currency) })
        return state.transactions.filter { $0.status == .posted && $0.kind == .expense && FinanceDate.month($0.date) == month }.reduce(Decimal(0)) { value, transaction in
            let amount: Decimal
            if transaction.splits.isEmpty { amount = transaction.categoryID == categoryID ? transaction.amount : 0 }
            else { amount = transaction.splits.filter { $0.categoryID == categoryID }.reduce(Decimal(0)) { $0 + $1.amount } }
            return value + (converted(amount, from: currencies[transaction.accountID] ?? state.currency, in: state, asOf: transaction.date) ?? 0)
        }
    }

    /// Posted spending by month and category. Missing entries represent zero spending.
    public static func categorySpendingByMonth(_ state: FinanceState, months: Set<String>) -> [String: [String: Decimal]] {
        monthlyActivity(state, months: months).mapValues(\.spendingByCategory)
    }

    public struct MonthlyActivity: Sendable {
        public fileprivate(set) var income: Decimal?
        public fileprivate(set) var spending: Decimal = 0
        public fileprivate(set) var spendingByCategory: [String: Decimal] = [:]
        public fileprivate(set) var expenseCount = 0
        public fileprivate(set) var uncategorizedCount = 0
        public fileprivate(set) var uncategorizedSpending: Decimal = 0
        public fileprivate(set) var missingCurrencies = Set<String>()
        public fileprivate(set) var missingExpenseConversion = false
        public fileprivate(set) var missingIncomeConversion = false
        public var missingConversion: Bool { missingExpenseConversion || missingIncomeConversion }
        public var recordedSpending: Decimal? { expenseCount > 0 && !missingExpenseConversion ? spending : nil }
        public var recordedIncome: Decimal? { missingIncomeConversion ? nil : income }
    }

    /// Includes months with posted activity. Income is nil when no income was recorded.
    public static func monthlyActivity(_ state: FinanceState, months: Set<String>, through day: String? = nil) -> [String: MonthlyActivity] {
        monthlyActivity(state, months: months, through: day, includeCategories: true)
    }

    static func monthlyActivity(_ state: FinanceState, months: Set<String>, through day: String? = nil, includeCategories: Bool) -> [String: MonthlyActivity] {
        guard !months.isEmpty else { return [:] }
        let currencies = Dictionary(uniqueKeysWithValues: state.accounts.map { ($0.id, $0.currency) })
        var result: [String: MonthlyActivity] = [:]
        for transaction in state.transactions where transaction.status == .posted {
            if let day, transaction.date > day { continue }
            let month = FinanceDate.month(transaction.date)
            guard months.contains(month) else { continue }
            accumulate(transaction, into: &result[month, default: MonthlyActivity()],
                       currency: currencies[transaction.accountID] ?? state.currency, state: state, includeCategories: includeCategories)
        }
        return result
    }

    static func accumulate(_ transaction: Transaction, into activity: inout MonthlyActivity, currency: String, state: FinanceState, includeCategories: Bool) {
        guard transaction.kind == .expense || transaction.kind == .income else { return }
        let value = converted(transaction.amount, from: currency, in: state, asOf: transaction.date)
        if value == nil { activity.missingCurrencies.insert(currency) }
        if transaction.kind == .income {
            activity.income = (activity.income ?? 0) + (value ?? 0)
            if value == nil { activity.missingIncomeConversion = true }
            return
        }
        activity.expenseCount += 1
        if transaction.categoryID == nil && transaction.splits.isEmpty {
            activity.uncategorizedCount += 1
            activity.uncategorizedSpending += value ?? 0
        }
        if value == nil { activity.missingExpenseConversion = true }
        activity.spending += value ?? 0
        guard includeCategories else { return }
        if transaction.splits.isEmpty {
            if let id = transaction.categoryID { activity.spendingByCategory[id, default: 0] += value ?? 0 }
        } else {
            // Convert the sum for each category once per transaction, preserving cent rounding.
            var splitTotals: [String: Decimal] = [:]
            for split in transaction.splits { splitTotals[split.categoryID, default: 0] += split.amount }
            for (id, amount) in splitTotals {
                activity.spendingByCategory[id, default: 0] += converted(amount, from: currency, in: state, asOf: transaction.date) ?? 0
            }
        }
    }

    public static func categoryName(_ id: String?, in state: FinanceState) -> String { state.categories.first { $0.id == id }?.name ?? "Uncategorized" }

    public static func netWorthHistory(_ state: FinanceState, months: Int = 12, asOf: String? = nil) -> [HistoryPoint] {
        let day = asOf ?? FinanceDate.today
        let included = state.accounts.filter(\.includedInNetWorth)
        guard !included.isEmpty else { return [] }
        let ledgerAccounts = Set(included.filter { $0.valuationMode != .manual }.map(\.id))
        var transactionsByAccount: [String: [Transaction]] = [:]
        for transaction in state.transactions where transaction.status == .posted && transaction.date <= day {
            if ledgerAccounts.contains(transaction.accountID) {
                transactionsByAccount[transaction.accountID, default: []].append(transaction)
            }
            if transaction.kind == .transfer, let destination = transaction.destinationAccountID,
               destination != transaction.accountID, ledgerAccounts.contains(destination) {
                transactionsByAccount[destination, default: []].append(transaction)
            }
        }
        return (0..<max(1, min(months, 120))).reversed().compactMap { offset in
            let shifted = FinanceDate.addingMonths(-offset, to: day)
            let date = offset == 0 ? day : FinanceDate.endOfMonth(FinanceDate.month(shifted))
            var assets: Decimal = 0
            var liabilities: Decimal = 0
            for account in included {
                guard hasBalanceCoverage(account, in: state, asOf: date),
                      let value = converted(balance(account, in: state, day: date, transactions: transactionsByAccount[account.id] ?? []),
                                            from: account.currency, in: state, asOf: date) else { return nil }
                if value >= 0 { assets += value } else { liabilities -= value }
            }
            return .init(date: date, value: assets - liabilities)
        }
    }

    public static func hasBalanceCoverage(_ account:Account,in state:FinanceState,asOf day:String)->Bool {
        guard account.openingDate <= day else{return false}
        if account.valuationMode == .manual {
            return account.openingBalance != 0 || (account.manualValue != nil && account.valuationDate.map{$0 <= day} == true) || state.valuations.contains{$0.accountID==account.id && $0.date <= day}
        }
        if account.valuationMode == .holdings {
            let positions=state.holdings.filter{$0.accountID==account.id}
            for symbol in Set(positions.map{$0.symbol.uppercased()}) {
                let known=positions.contains{$0.symbol.uppercased()==symbol && $0.snapshotDate <= day && $0.priceDate <= day}
                let activity=state.investmentActivities.contains{$0.accountID==account.id && $0.symbol.uppercased()==symbol && $0.date <= day && [.buy,.transferIn,.reinvestment].contains($0.kind)}
                if !known && !activity{return false}
            }
        }
        return true
    }

    public static func budgetProposal(_ state: FinanceState, months: Int = 3, asOf: String? = nil) -> BudgetProposal {
        let day = asOf ?? FinanceDate.today
        let window = (1...max(1, min(months, 24))).map { FinanceDate.month(FinanceDate.addingMonths(-$0, to: day)) }
        let activity = monthlyActivity(state, months: Set(window))
        let usable = window.filter { activity[$0]?.missingExpenseConversion == false }
        var warnings = ["Proposal uses completed calendar months with recorded activity. Import coverage may be incomplete; review amounts before accepting."]
        if activity.values.contains(where: \.missingConversion) { warnings.append("Missing exchange rates. Months with incomplete expense totals are excluded from the plan.") }
        if usable.isEmpty { warnings.append("No completed months are available. Add a manual plan or import more history.") }
        let lines: [BudgetSuggestion] = state.categories.filter { !$0.isIncome }.compactMap { category in
            let samples = usable.map { max(0, activity[$0]?.spendingByCategory[category.id] ?? 0) }.sorted()
            guard !samples.isEmpty, samples.contains(where: { $0 > 0 }) else { return nil }
            let median = samples.count % 2 == 1 ? samples[samples.count/2] : (samples[samples.count/2-1] + samples[samples.count/2]) / 2
            // Round to whole dollars; zero-activity months in the observed period remain part of the estimate.
            let amount = median.rounded(scale: 0)
            return .init(categoryID: category.id, amount: amount, explanation: "Median of \(samples.count) observed completed months, including zero-spend months. Transfers and card payments excluded; refunds netted.", sampleMonths: samples.count)
        }
        let incomes = usable.compactMap { activity[$0]?.recordedIncome }.sorted()
        let income: Decimal? = incomes.isEmpty ? nil : (incomes.reduce(Decimal(0), +) / Decimal(incomes.count)).rounded()
        if income == nil { warnings.append("No income history is available. This is a spending proposal, not a complete household funding plan.") }
        return BudgetProposal(lines: lines, income: income, warnings: warnings)
    }

    public static func isEligible(_ account: Account, for goal: Goal) -> Bool {
        if !goal.eligibleAccountIDs.isEmpty { return goal.eligibleAccountIDs.contains(account.id) && !account.kind.isLiability }
        return account.kind.isLiquid || (goal.kind == .education && account.kind == .education)
    }
    public static func missingGoalCurrencies(_ goal: Goal, in state: FinanceState, asOf day: String = FinanceDate.today) -> Set<String> {
        let ids = Set(goal.allocations.filter { $0.amount > 0 }.map(\.accountID))
        return Set(state.accounts.compactMap { account in
            guard ids.contains(account.id), converted(1, from: account.currency, in: state, asOf: day) == nil else { return nil }
            return account.currency
        })
    }

    public static func missingAvailableCurrencies(_ state: FinanceState, asOf day: String = FinanceDate.today) -> Set<String> {
        Set(state.accounts.compactMap { account in
            guard !account.isArchived, account.kind.isLiquid, account.openingDate <= day,
                  converted(1, from: account.currency, in: state, asOf: day) == nil else { return nil }
            return account.currency
        })
    }

    public static func availableForGoals(_ state: FinanceState, asOf: String? = nil) -> Decimal {
        let day = asOf ?? FinanceDate.today
        let accounts = state.accounts.filter { !$0.isArchived && $0.kind.isLiquid && $0.openingDate <= day }
        var available: Decimal = 0
        for account in accounts {
            let reserved = state.goals.flatMap(\.allocations).filter { $0.accountID == account.id }.reduce(Decimal(0)) { $0 + $1.amount }
            available += converted(max(0, balance(account, in: state, asOf: day) - reserved), from: account.currency, in: state, asOf: day) ?? 0
        }
        return available
    }
    public static func goalProjection(_ goal: Goal, in state: FinanceState, asOf: String? = nil) -> GoalProjection {
        let day = asOf ?? FinanceDate.today
        let months = min(1200, max(0, FinanceDate.monthDistance(from: day, to: goal.targetDate)))
        var warnings: [String] = []; var funded: Decimal = 0
        for allocation in goal.allocations {
            guard let account = state.accounts.first(where: { $0.id == allocation.accountID }), isEligible(account, for: goal) else { warnings.append("An allocation uses funds that are not eligible for this goal."); continue }
            let balance = max(0, self.balance(account, in: state, asOf: day))
            let total = state.goals.flatMap(\.allocations).filter { $0.accountID == account.id }.reduce(Decimal(0)) { $0 + $1.amount }
            let usable = total > balance && total > 0 ? allocation.amount * balance / total : allocation.amount
            if total > balance { warnings.append("\(account.name) is over-allocated. Progress is capped to its available funds proportionally.") }
            if let value = converted(max(0, usable), from: account.currency, in: state, asOf: day) { funded += value }
            else { warnings.append("Missing \(account.currency) rate. Funding and contribution estimates are incomplete.") }
        }
        let r = goal.annualGrowthRate / 1200
        let factor = power(1 + r, months)
        let annuity = r == 0 ? Decimal(months) : (factor - 1) / r
        let target = goal.targetAmount * power(1 + goal.inflationRate / 1200, months)
        let required = annuity > 0 ? max(0, (target - funded * factor) / annuity) : max(0, target - funded)
        let projected = funded * factor + goal.monthlyContribution * annuity
        if months == 0 && funded < target {
            warnings.append(goal.targetDate <= day ? "The target date is due. The remaining amount is needed now." : "Less than one monthly contribution period remains. The remaining amount needs a separate contribution before the target date.")
        }
        let overview = self.overview(state, asOf: day)
        let commitments = state.goals.reduce(Decimal(0)) { $0 + $1.monthlyContribution }
        if !overview.incomeKnown { warnings.append("Income is incomplete; the contribution plan has not been checked against available cash flow.") }
        else if commitments > max(0, overview.income - overview.spending) { warnings.append("Combined goal contributions exceed this month’s recorded income after spending.") }
        return .init(funded: funded.rounded(), monthlyRequired: required.rounded(), projectedAmount: projected.rounded(), shortfall: max(0, target-projected).rounded(), progress: goal.targetAmount > 0 ? min(1, max(0, (funded/goal.targetAmount).doubleValue)) : 0, monthsRemaining: months, warnings: Array(Set(warnings)).sorted())
    }
    public static func mortgagePayment(principal: Decimal, annualRate: Decimal, years: Int) -> Decimal {
        guard principal > 0, (1...100).contains(years), annualRate >= 0, annualRate <= 100 else { return 0 }
        let periods = years * 12, rate = annualRate / 1200
        if rate == 0 { return (principal / Decimal(periods)).rounded() }
        let factor = power(1+rate, periods)
        return (principal * rate * factor / (factor - 1)).rounded()
    }
    public static func power(_ value: Decimal, _ exponent: Int) -> Decimal {
        guard exponent > 0 else { return 1 }
        var result: Decimal = 1; var base = value; var n = exponent
        while n > 0 { if n % 2 == 1 { result *= base }; n /= 2; if n > 0 { base *= base } }
        return result
    }
    public static func upcoming(_ state: FinanceState, asOf: String? = nil, days: Int = 30) -> [CashForecastItem] {
        let day = asOf ?? FinanceDate.today
        guard let start = FinanceDate.date(day), let end = FinanceDate.calendar.date(byAdding: .day, value: days, to: start) else { return [] }
        let endDay = FinanceDate.string(end)
        var result: [CashForecastItem] = []
        // Match one posting per occurrence, nearest due date first. Keep the
        // past part of this month in the match so an earlier identical bill
        // cannot cancel a later one. Match whole words ("Rent" vs "Parent").
        func words(_ name: String) -> String {
            " " + name.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
        }
        let firstDay = FinanceDate.month(day) + "-01"
        let posted = state.transactions.filter { $0.status == .posted && $0.date <= endDay && $0.date >= firstDay }
        var occurrences = [CashForecastItem]()
        for recurring in state.recurring where recurring.isConfirmed {
            for offset in 0...2 {
                let month = FinanceDate.month(FinanceDate.addingMonths(offset, to: day))
                let last = Int(FinanceDate.endOfMonth(month).suffix(2)) ?? 28
                let date = month + String(format: "-%02d", min(last, recurring.dayOfMonth))
                guard date <= endDay else { continue }
                occurrences.append(.init(id: recurring.id + date, name: recurring.name, date: date, amount: recurring.amount, isIncome: recurring.kind == .income, accountID: recurring.accountID))
            }
        }
        var pairs: [(gap: Int, event: Int, source: String)] = []
        for (i, item) in occurrences.enumerated() {
            let name = words(item.name)
            let due = Int(item.date.suffix(2)) ?? 0
            for row in posted where row.accountID == item.accountID && row.kind == (item.isIncome ? .income : .expense)
                && row.amount == item.amount && row.date.prefix(7) == item.date.prefix(7) && words(row.merchant).contains(name) {
                pairs.append((abs((Int(row.date.suffix(2)) ?? 0) - due), i, row.id))
            }
        }
        var matchedEvents = Set<Int>(), matchedIDs = Set<String>()
        for pair in pairs.sorted(by: { ($0.gap, $0.event, $0.source) < ($1.gap, $1.event, $1.source) }) {
            guard !matchedEvents.contains(pair.event), !matchedIDs.contains(pair.source) else { continue }
            matchedEvents.insert(pair.event)
            matchedIDs.insert(pair.source)
        }
        for (i, item) in occurrences.enumerated() where item.date >= day && !matchedEvents.contains(i) {
            result.append(item)
        }
        return result.sorted { $0.date < $1.date }
    }
}
