import Foundation

/// A personal monthly spending target for a group of categories. It does not
/// allocate funds, change cash forecasts or create additional BudgetLines.
public struct EverydayBudget: Identifiable, Codable, Sendable, Equatable {
    public let month: String
    public let amount: Decimal
    public let categoryIDs: [String]
    public var id: String { month }

    public init(month: String, amount: Decimal, categoryIDs: Set<String>) {
        self.month = month
        self.amount = amount
        self.categoryIDs = categoryIDs.sorted()
    }

    public func validate(in state: FinanceState) throws {
        guard month.count == 7, BookDate.supported.contains(month + "-01"),
              ImportEngine.isISODate(month + "-01"), !amount.isNaN,
              amount > 0, amount <= 1_000_000_000_000_000_000, amount.rounded(scale: 2) == amount else {
            throw FinanceError.invalid("Choose a month and enter a positive target with up to two decimal places.")
        }
        let ids = Set(categoryIDs)
        guard !ids.isEmpty, ids.count == categoryIDs.count,
              ids.isSubset(of: Set(state.categories.filter { !$0.isIncome }.map(\.id))) else {
            throw FinanceError.invalid("Choose at least one current expense category.")
        }
    }

    /// Compare the draft with the original plan at commit time. Other ledger
    /// edits may proceed while the sheet is open, including a new import.
    public static func replace(_ original: Self?, with proposed: Self?, month: String, in state: inout FinanceState) throws {
        guard state.everydayBudgets.first(where: { $0.month == month }) == original,
              proposed == nil || proposed?.month == month, original != proposed else {
            throw FinanceError.invalid("This target changed. Reopen the month and try again.")
        }
        if let proposed {
            var next = state
            next.installStarterCategoriesIfNeeded()
            try proposed.validate(in: next)
            state.categories = next.categories
        }
        state.everydayBudgets.removeAll { $0.month == month }
        if let proposed { state.everydayBudgets.append(proposed) }
    }

    public struct Progress: Sendable {
        public let spent: Decimal?
        public let remaining: Decimal?
        public let issue: String?
    }

    public func progress(in home: SpendingHome) -> Progress {
        guard month == home.month, home.total != nil else {
            return Progress(spent: nil, remaining: nil, issue: home.missingCurrencies.isEmpty
                            ? "Check this month’s records first." : "Exchange rate needed.")
        }
        let ids = Set(categoryIDs)
        let spent = home.slices.reduce(Decimal.zero) { sum, slice in
            guard let category = slice.category, ids.contains(category.id) else { return sum }
            return sum + slice.amount
        }
        let issue: String?
        if !home.isCovered { issue = "Check statement coverage for the remainder." }
        else if !home.review.isEmpty { issue = "Finish categorizing purchases to see the remainder." }
        else { issue = nil }
        return Progress(spent: spent, remaining: issue == nil ? amount - spent : nil, issue: issue)
    }
}

public extension SpendingHome {
    var coveragePrompt: String {
        let gaps = sources.filter { !$0.covered }
        guard let first = gaps.first else {
            if sources.isEmpty { return "Check account history" }
            if !comparableDates { return "Previous month was shorter" }
            if priorRateMissing { return "Previous month needs an exchange rate" }
            if let prior = sources.first(where: { $0.previousGap != nil }) {
                return "\(prior.account.name) · Check previous month"
            }
            return "Statements matched"
        }
        if gaps.count == 1 { return "\(first.account.name) · Partial records" }
        return "\(first.account.name) + \(gaps.count - 1) more · Partial records"
    }

    var purchaseLabel: String {
        if refundCount > 0 {
            let purchases = postedCount - refundCount
            let credits = refundCount == 1 ? "1 refund" : "\(refundCount) refunds"
            if purchases == 0 { return credits }
            return "\(purchases) \(purchases == 1 ? "purchase" : "purchases") · \(credits)"
        }
        return postedCount == 1 ? "1 posted purchase" : "\(postedCount) posted purchases"
    }

    func filter(for row: CategoryChange, previous: Bool) -> SavedTransactionFilter {
        var result = filter(for: row.current)
        if previous, let comparison {
            result.startDate = comparison.start
            result.endDate = comparison.end
        }
        return result
    }
}

public extension Transaction {
    /// Sum repeated splits before conversion, just as monthly spending does.
    func expenseShare(categoryID: String) -> Decimal {
        guard !categoryID.isEmpty else { return amount }
        guard !splits.isEmpty else { return self.categoryID == categoryID ? amount : 0 }
        return splits.reduce(Decimal.zero) { $0 + ($1.categoryID == categoryID ? $1.amount : 0) }
    }
}

public extension SavedTransactionFilter {
    /// The caller supplies the visible matches after search and all filters.
    /// Never turn a mixed list, pending charges or an unknown rate into spending.
    func postedSpending(_ rows: [Transaction], in state: FinanceState, today: String = FinanceDate.today) -> Decimal? {
        guard kind == TransactionKind.expense.rawValue, status == TransactionStatus.posted.rawValue,
              !rows.isEmpty else { return nil }
        let currencies = Dictionary(uniqueKeysWithValues: state.accounts.map { ($0.id, $0.currency) })
        var total = Decimal.zero
        for row in rows {
            guard row.kind == .expense, row.status == .posted, row.date <= today,
                  let currency = currencies[row.accountID],
                  let amount = FinanceEngine.converted(row.expenseShare(categoryID: categoryID),
                                                       from: currency, in: state, asOf: row.date) else { return nil }
            total += amount
        }
        return total
    }
}
