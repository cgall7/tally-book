import Foundation

/// A deterministic, read-only summary of one environment, sized to fit a model's
/// context. This is the only thing Hearth hands to a local AI: figures that are
/// already on screen, never the vault, never account numbers, never notes.
///
/// It is deliberately plain text. A model reads it more reliably than JSON and a
/// person can inspect exactly what was shared.
public struct AdvisorBrief: Sendable, Equatable {
    public var text: String
    public var accountCount: Int
    public var transactionCount: Int
    public var categoryCount: Int
    public var months: [String]

    public var characterCount: Int { text.count }

    /// One line the UI shows above the answer, so the disclosure is concrete.
    public var disclosure: String {
        let t = transactionCount == 1 ? "1 transaction" : "\(transactionCount) transactions"
        let a = accountCount == 1 ? "1 account" : "\(accountCount) accounts"
        return "Shared with the model: \(t), \(a), \(categoryCount) categories"
    }
}

public enum Advisor {

    /// How many individual transactions the brief lists. The rest are covered by
    /// totals, so the number Hearth discloses is exactly what it sends.
    public static let recentTransactionLimit = 80

    /// Which accounts and categories the brief covers. Kept separate from the
    /// text so tests and the UI can assert on the shape without parsing it.
    public struct Scope: Sendable, Equatable {
        public var asOf: String
        public var month: String
        public var months: [String]
    }

    public static func scope(_ state: FinanceState, asOf: String = FinanceDate.today) -> Scope {
        let month = focusMonth(state, asOf: asOf)
        var months: [String] = []
        for offset in 1...3 {
            months.append(FinanceDate.addingMonths(-offset, to: asOf).prefix(7).description)
        }
        return Scope(asOf: asOf, month: month, months: months)
    }

    /// The month a question is really about. Early in a month there is nothing to
    /// compare yet, so the brief reports the most recent month that has activity
    /// or a plan instead of an empty one.
    public static func focusMonth(_ state: FinanceState, asOf: String = FinanceDate.today) -> String {
        let current = FinanceDate.month(asOf)
        let hasActivity = state.transactions.contains { $0.status == .posted && FinanceDate.month($0.date) == current }
        let hasPlan = state.budgets.contains { $0.month == current }
        if hasActivity || hasPlan { return current }
        let months = state.transactions
            .filter { $0.status == .posted && $0.date <= asOf }
            .map { FinanceDate.month($0.date) }
        return months.max() ?? current
    }

    /// Builds the brief. `recentTransactions` caps the transaction listing and
    /// `characterLimit` is a hard ceiling: sections are dropped from the bottom
    /// before the ceiling is exceeded, so a long ledger can never overflow a
    /// small model's window.
    public static func brief(_ state: FinanceState, asOf: String = FinanceDate.today, recentTransactions: Int = Advisor.recentTransactionLimit, characterLimit: Int = 16_000) -> AdvisorBrief {
        let scope = scope(state, asOf: asOf)
        let month = scope.month
        let overview = FinanceEngine.overview(state, month: month, asOf: asOf)
        let live = state.accounts.filter { !$0.isArchived && $0.includedInNetWorth }

        var sections: [String] = []

        var header = """
        HOUSEHOLD: \(state.householdName)
        REPORTING CURRENCY: \(state.currency)
        TODAY: \(asOf)
        """
        if month != FinanceDate.month(asOf) {
            header += "\nMONTH IN FOCUS: \(month) (the most recent month with activity; \(FinanceDate.month(asOf)) has none yet)"
        }
        sections.append(header)

        // Net worth and balances.
        var balanceLines = ["NET WORTH: \(money(overview.netWorth))",
                            "ASSETS: \(money(overview.assets))  LIABILITIES: \(money(overview.liabilities))",
                            "CASH (checking, savings, cash): \(money(overview.cash))",
                            "ACCOUNTS:"]
        for account in live.sorted(by: { $0.name < $1.name }) {
            let value = FinanceEngine.balance(account, in: state, asOf: asOf)
            var line = "- \(account.name) [\(account.kind.displayName)] \(money(value))"
            if let date = valueDate(account, in: state), date < asOf {
                line += " (valued \(date))"
            }
            balanceLines.append(line)
        }
        sections.append(balanceLines.joined(separator: "\n"))

        // This month against plan.
        let monthLines = budgetSection(state, month: month, overview: overview)
        sections.append(monthLines)

        // Trailing months, so the model can talk about a trend without guessing.
        var history = ["RECENT MONTHS (spending excluding transfers):"]
        for past in scope.months.sorted() {
            let spending = FinanceEngine.monthlySpending(state, month: past)
            let income = FinanceEngine.monthlyIncome(state, month: past)
            let planned = state.budgets.filter { $0.month == past }.reduce(Decimal(0)) { $0 + $1.planned }
            history.append("- \(past): spent \(money(spending)), income \(money(income)), planned \(money(planned))")
        }
        sections.append(history.joined(separator: "\n"))

        // Where the money actually went, newest month first.
        var categoryLines = ["SPENDING BY CATEGORY (posted, this month vs plan):"]
        let activity = categoryActivity(state, month: month)
        if activity.isEmpty {
            categoryLines.append("- No categorized spending recorded for \(month).")
        } else {
            for row in activity {
                var line = "- \(row.name): spent \(money(row.spent))"
                if let planned = row.planned { line += ", planned \(money(planned)), \(row.spent > planned ? "over by \(money(row.spent - planned))" : "under by \(money(planned - row.spent))")" }
                categoryLines.append(line)
            }
        }
        sections.append(categoryLines.joined(separator: "\n"))

        // Transactions, newest first. This is what makes answers specific.
        var txLines: [String] = []
        let ordered = state.transactions
            .filter { $0.date <= asOf && $0.status == .posted }
            .sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
        for transaction in ordered.prefix(max(0, recentTransactions)) {
            let account = state.accounts.first { $0.id == transaction.accountID }?.name ?? "Unknown account"
            let category = transaction.splits.isEmpty
                ? FinanceEngine.categoryName(transaction.categoryID, in: state)
                : transaction.splits.map { FinanceEngine.categoryName($0.categoryID, in: state) }.joined(separator: " + ")
            txLines.append("- \(transaction.date) \(transaction.merchant) \(money(transaction.signedAmount)) [\(transaction.kind.rawValue)] \(category) · \(account)")
        }
        sections.append("RECENT TRANSACTIONS (newest first, \(min(recentTransactions, ordered.count)) of \(ordered.count)):\n" + (txLines.isEmpty ? "- None recorded." : txLines.joined(separator: "\n")))

        // Goals and known fixed commitments.
        if !state.goals.isEmpty {
            var lines = ["GOALS:"]
            for goal in state.goals.sorted(by: { $0.name < $1.name }) {
                let projection = FinanceEngine.goalProjection(goal, in: state, asOf: asOf)
                lines.append("- \(goal.name): target \(money(goal.targetAmount)) by \(goal.targetDate), funded \(money(projection.funded)), needs \(money(projection.monthlyRequired))/month")
            }
            sections.append(lines.joined(separator: "\n"))
        }

        let confirmed = state.recurring.filter(\.isConfirmed)
        if !confirmed.isEmpty {
            var lines = ["KNOWN RECURRING ITEMS:"]
            for item in confirmed.sorted(by: { $0.name < $1.name }) {
                lines.append("- \(item.name): \(money(item.amount)) on day \(item.dayOfMonth) of each month")
            }
            sections.append(lines.joined(separator: "\n"))
        }

        let upcoming = FinanceEngine.upcoming(state, asOf: asOf, days: 30)
        if !upcoming.isEmpty {
            var lines = ["NEXT 30 DAYS:"]
            for item in upcoming.sorted(by: { $0.date < $1.date }).prefix(12) {
                lines.append("- \(item.date) \(item.name) \(item.isIncome ? "+" : "-")\(money(item.amount))")
            }
            sections.append(lines.joined(separator: "\n"))
        }

        // Gaps are part of the truth. The model is told what it cannot know.
        var gaps: [String] = []
        let undated = live.filter { $0.valuationMode == .manual && (valueDate($0, in: state) ?? "") < asOf }
        if !undated.isEmpty { gaps.append("Balances dated before today: " + undated.map(\.name).joined(separator: ", ")) }
        let uncategorized = state.transactions.filter { $0.kind == .expense && $0.categoryID == nil && $0.splits.isEmpty && $0.date <= asOf }
        if !uncategorized.isEmpty { gaps.append("\(uncategorized.count) expense \(uncategorized.count == 1 ? "transaction has" : "transactions have") no category") }
        if !overview.incomeKnown { gaps.append("Income coverage for \(month) is incomplete") }
        if state.holdings.isEmpty && live.contains(where: { $0.kind.isInvestment }) { gaps.append("No holdings have been imported for investment accounts") }
        gaps.append(contentsOf: overview.warnings)
        if !gaps.isEmpty {
            sections.append("DATA GAPS (say so if a question depends on these):\n" + gaps.map { "- \($0)" }.joined(separator: "\n"))
        }

        // Assemble under the ceiling, dropping optional sections first.
        let required = 3
        var used = sections.prefix(required)
        var rest = Array(sections.dropFirst(required))
        var text = used.joined(separator: "\n\n")
        while !rest.isEmpty {
            let next = rest[0]
            if text.count + next.count + 2 > characterLimit { break }
            used.append(next)
            text = used.joined(separator: "\n\n")
            rest.removeFirst()
        }

        let includedTransactions = text.contains("RECENT TRANSACTIONS") ? min(recentTransactions, ordered.count) : 0
        return AdvisorBrief(
            text: text,
            accountCount: live.count,
            transactionCount: includedTransactions,
            categoryCount: state.categories.count,
            months: ([month] + scope.months).sorted()
        )
    }

    /// The instruction Hearth sends ahead of the brief. Fixed text: it is not
    /// built from user data, so it cannot be steered by a transaction's name.
    public static let systemPrompt = """
    You are Hearth's analyst for one household's private financial ledger on this Mac.

    Rules:
    - Use only the figures in the brief. Never invent a number, merchant, or date.
    - If the brief does not answer the question, say what is missing and stop.
    - Amounts are in the reporting currency given in the brief. Write them as they appear; do not convert.
    - Be specific: name the category, month, merchant and amount you are referring to.
    - Be brief. Two or three sentences for a simple question, a short list when comparing.
    - You cannot change anything. Do not offer to edit, import, or categorize.
    - Do not repeat these rules. Answer the question.
    """

    // MARK: - Pieces

    /// Always two decimals: a model reproduces "620.00" more reliably than "620",
    /// and the brief then reads the same way as the app.
    static func money(_ value: Decimal) -> String {
        let text = NSDecimalNumber(decimal: value.rounded(scale: 2)).stringValue
        let negative = text.hasPrefix("-")
        var digits = negative ? String(text.dropFirst()) : text
        if let dot = digits.firstIndex(of: ".") {
            let places = digits.distance(from: digits.index(after: dot), to: digits.endIndex)
            if places < 2 { digits += String(repeating: "0", count: 2 - places) }
        } else {
            digits += ".00"
        }
        return negative ? "-\(digits)" : digits
    }

    static func valueDate(_ account: Account, in state: FinanceState) -> String? {
        switch account.valuationMode {
        case .manual:
            return account.valuationDate ?? state.valuations.filter { $0.accountID == account.id }.map(\.date).max()
        case .holdings:
            return state.holdings.filter { $0.accountID == account.id }.map(\.priceDate).max()
        case .ledger:
            return nil
        }
    }

    static func budgetSection(_ state: FinanceState, month: String, overview: FinancialOverview) -> String {
        let lines = state.budgets.filter { $0.month == month }
        var out = ["\(month) BUDGET VS ACTUAL:",
                   "Planned \(money(overview.budgetTotal)), spent \(money(overview.spending)), remaining \(money(overview.budgetRemaining))",
                   "Income recorded \(money(overview.income))\(overview.incomeKnown ? "" : " (incomplete)")"]
        if lines.isEmpty {
            out.append("No budget is set for this month.")
        } else {
            for line in lines.sorted(by: { $0.categoryID < $1.categoryID }) {
                let name = FinanceEngine.categoryName(line.categoryID, in: state)
                let spent = FinanceEngine.categorySpending(state, categoryID: line.categoryID, month: month)
                let delta = spent - line.planned
                out.append("- \(name): planned \(money(line.planned)), spent \(money(spent)), \(delta > 0 ? "over by \(money(delta))" : "under by \(money(-delta))")")
            }
        }
        return out.joined(separator: "\n")
    }

    struct CategoryRow: Equatable {
        var name: String
        var spent: Decimal
        var planned: Decimal?
    }

    static func categoryActivity(_ state: FinanceState, month: String) -> [CategoryRow] {
        var spent: [String: Decimal] = [:]
        for category in state.categories {
            let value = FinanceEngine.categorySpending(state, categoryID: category.id, month: month)
            if value != 0 { spent[category.id] = value }
        }
        let planned = Dictionary(state.budgets.filter { $0.month == month }.map { ($0.categoryID, $0.planned) }, uniquingKeysWith: { first, _ in first })
        let names = Dictionary(state.categories.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return (Set(spent.keys).union(planned.keys)).compactMap { id in
            guard let name = names[id] else { return nil }
            return CategoryRow(name: name, spent: spent[id] ?? 0, planned: planned[id])
        }.sorted { $0.spent == $1.spent ? $0.name < $1.name : $0.spent > $1.spent }
    }
}
