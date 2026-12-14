import Foundation

/// A dated view of one book. Posted expenses (including negative refunds) are
/// the only entries that contribute. Statement evidence and recency are distinct.
public struct SpendingHome: Sendable {
    public struct Slice: Identifiable, Sendable {
        public let category: Category?
        public let amount: Decimal
        public var id: String { category.map { "category-" + $0.id } ?? "uncategorized" }
        public var name: String { category?.name ?? "Uncategorized" }
        public var icon: String { category?.icon ?? "tag" }
    }

    public struct Source: Identifiable, Sendable {
        public let account: Account
        public let latestPosting: String?
        public let latestImport: String?
        public let covered: Bool
        public var id: String { account.id }
    }

    public struct Comparison: Sendable {
        public let start: String
        public let end: String
        public let change: Decimal
    }

    public let start: String
    public let end: String
    public let currency: String
    public let total: Decimal?
    public let comparison: Comparison?
    public let slices: [Slice]
    public let sources: [Source]
    public let missingCurrencies: [String]
    public let postedCount: Int
    public let pendingCount: Int
    public let review: [Transaction]
    public let latestExpense: String?

    public var month: String { FinanceDate.month(start) }
    public var isCovered: Bool { !sources.isEmpty && sources.allSatisfy(\.covered) }
    public var range: String { BookDate.rangeLabel(start, end) }
    public var latestPosting: String? { sources.compactMap(\.latestPosting).max() }

    /// Positive shares only. A bar that silently omits a refund or a rounding
    /// remainder would misstate the share of the displayed net total.
    public var canChart: Bool {
        guard let total, total > 0 else { return false }
        return slices.allSatisfy { $0.amount >= 0 } && slices.reduce(Decimal.zero) { $0 + $1.amount } == total
    }

    public func filter(for slice: Slice? = nil, pending: Bool = false) -> SavedTransactionFilter {
        var filter = SavedTransactionFilter(name: "", categoryID: slice?.category?.id ?? "",
                                            kind: TransactionKind.expense.rawValue,
                                            status: pending ? TransactionStatus.pending.rawValue : TransactionStatus.posted.rawValue,
                                            startDate: start, endDate: end)
        if let slice, slice.category == nil { filter.reviewOnly = true }
        return filter
    }

    public init(state: FinanceState, month requested: String? = nil, today: String = FinanceDate.today) {
        let today = FinanceDate.date(today) == nil ? FinanceDate.today : today
        let current = FinanceDate.month(today)
        let month = requested.flatMap { $0 <= current && BookDate.supported.contains($0 + "-01") &&
            ImportEngine.isISODate($0 + "-01") ? $0 : nil } ?? current
        let start = month + "-01"
        let end = min(today, FinanceDate.endOfMonth(month))
        let priorStart = BookDate.adding(-1, .month, to: start)
        // During the month compare the same days. Completed months compare full periods.
        let priorEnd = end == FinanceDate.endOfMonth(month)
            ? BookDate.adding(-1, to: start) : BookDate.adding(-1, .month, to: end)
        let currencies = Dictionary(uniqueKeysWithValues: state.accounts.map { ($0.id, $0.currency) })
        var activity = FinanceEngine.MonthlyActivity()
        var previous = FinanceEngine.MonthlyActivity()
        var latest = [String: String]()
        var latestExpense: String?
        var involved = Set<String>()
        var review = [Transaction]()
        var pending = 0
        for row in state.transactions where row.date <= today {
            if row.status == .pending {
                if row.kind == .expense && (start...end).contains(row.date) { pending += 1 }
                continue
            }
            if row.date <= end {
                latest[row.accountID] = max(latest[row.accountID] ?? "", row.date)
                if row.kind == .transfer, let other = row.destinationAccountID {
                    latest[other] = max(latest[other] ?? "", row.date)
                }
            }
            guard row.kind == .expense else { continue }
            latestExpense = max(latestExpense ?? "", row.date)
            let currency = currencies[row.accountID] ?? state.currency
            if (start...end).contains(row.date) {
                involved.insert(row.accountID)
                FinanceEngine.accumulate(row, into: &activity, currency: currency, state: state, includeCategories: true)
                if row.splits.isEmpty && row.categoryID == nil { review.append(row) }
            } else if (priorStart...priorEnd).contains(row.date) {
                involved.insert(row.accountID)
                FinanceEngine.accumulate(row, into: &previous, currency: currency, state: state, includeCategories: false)
            }
        }

        var imported = [String: String]()
        for batch in state.importBatches {
            let day = FinanceDate.timestampDate(batch.createdAt).map { FinanceDate.localDay($0) }
                ?? String(batch.createdAt.prefix(10))
            guard ImportEngine.isISODate(day), day <= today else { continue }
            imported[batch.accountID] = max(imported[batch.accountID] ?? "", day)
        }
        // Do not infer statement completeness from the last record, or from an import date.
        let sources = state.accounts.compactMap { account -> Source? in
            guard (!account.isArchived && account.valuationMode == .ledger && account.openingDate <= end)
                    || involved.contains(account.id) else { return nil }
            let covered = account.valuationMode == .ledger && account.openingDate <= start &&
                FinanceEngine.accountCoverage(account, in: state, from: start, through: end,
                                              evidenceThrough: today).unverifiedPeriods.isEmpty
            return Source(account: account, latestPosting: latest[account.id],
                          latestImport: imported[account.id], covered: covered)
        }
        let verified = !sources.isEmpty && sources.allSatisfy(\.covered)
        let total = activity.missingExpenseConversion ? nil :
            (verified || activity.expenseCount > 0 ? activity.spending : nil)
        if let total, verified, !previous.missingExpenseConversion,
           end == FinanceDate.endOfMonth(month) || end.suffix(2) == priorEnd.suffix(2),
           sources.allSatisfy({ $0.account.openingDate <= priorStart &&
                FinanceEngine.accountCoverage($0.account, in: state, from: priorStart, through: priorEnd,
                                              evidenceThrough: today).unverifiedPeriods.isEmpty }) {
            comparison = Comparison(start: priorStart, end: priorEnd, change: total - previous.spending)
        } else {
            comparison = nil
        }
        let categories = Dictionary(uniqueKeysWithValues: state.categories.map { ($0.id, $0) })
        var slices = activity.spendingByCategory.compactMap { id, amount -> Slice? in
            guard let category = categories[id] else { return nil }
            return Slice(category: category, amount: amount)
        }.sorted { $0.amount == $1.amount ? $0.id < $1.id : $0.amount > $1.amount }
        if !review.isEmpty { slices.append(Slice(category: nil, amount: activity.uncategorizedSpending)) }

        self.start = start
        self.end = end
        self.currency = state.currency
        self.total = total
        self.slices = total == nil ? [] : slices
        self.sources = sources
        self.missingCurrencies = activity.missingCurrencies.sorted()
        self.postedCount = activity.expenseCount
        self.pendingCount = pending
        self.review = review.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
        self.latestExpense = latestExpense
    }
}

public extension SpendingHome {
    /// Keep the uncategorized amount visible even when it is small. The
    /// remainder opens the full list rather than posing as another category.
    struct Band: Identifiable, Sendable {
        public let slices: [Slice]
        public var id: String { slices.count == 1 ? slices[0].id : "combined" }
        public var name: String { slices.count == 1 ? slices[0].name : "\(slices.count) more" }
        public var amount: Decimal { slices.reduce(Decimal.zero) { $0 + $1.amount } }
    }

    func bands(limit: Int = 5) -> [Band] {
        guard slices.count > max(3, limit) else { return slices.map { Band(slices: [$0]) } }
        let trailing = slices.last?.category == nil ? 1 : 0
        let head = max(3, limit) - 1 - trailing
        let tail = slices.count - trailing
        return slices.prefix(head).map { Band(slices: [$0]) }
            + [Band(slices: Array(slices[head..<tail]))]
            + slices.suffix(trailing).map { Band(slices: [$0]) }
    }

    var previousRange: String? { comparison.map { BookDate.rangeLabel($0.start, $0.end) } }

    func money(_ amount: Decimal) -> String {
        amount.formatted(.currency(code: currency).locale(Locale(identifier: "en_US")).precision(.fractionLength(2)))
    }

    var comparisonText: String? {
        guard let comparison, let previousRange else { return nil }
        if comparison.change == 0 { return "The same as \(previousRange)" }
        let direction = comparison.change < 0 ? "less" : "more"
        return "\(money(abs(comparison.change))) \(direction) than \(previousRange)"
    }
}
