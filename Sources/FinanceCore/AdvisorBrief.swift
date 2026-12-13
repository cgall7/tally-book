import Foundation

/// A deterministic, read-only summary of one environment, sized to fit a model's
/// context. This is the only thing Tally Book hands to a local AI: figures that are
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
    /// totals, so the number Tally Book discloses is exactly what it sends.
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
        let hasActivity = state.transactions.contains { $0.status == .posted && $0.date <= asOf && FinanceDate.month($0.date) == current }
        let hasPlan = state.budgets.contains { $0.month == current }
        if hasActivity || hasPlan { return current }
        let mostRecentMonth = state.transactions.lazy
            .filter { $0.status == .posted && $0.date <= asOf }
            .map { FinanceDate.month($0.date) }
            .max()
        return mostRecentMonth ?? current
    }

    /// Builds the brief. `recentTransactions` caps the transaction listing and
    /// `characterLimit` is a hard ceiling: sections are dropped from the bottom
    /// before the ceiling is exceeded, so a long ledger can never overflow a
    /// small model's window.
    public static func brief(_ ledger: FinanceState, focus: AskFocus = .overview, asOf: String = FinanceDate.today, recentTransactions: Int = Advisor.recentTransactionLimit, characterLimit: Int = 16_000) -> AdvisorBrief {
        var state = ledger
        state.transactions = ledger.transactions.filter { $0.date <= asOf }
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

        // What this page's questions need, placed high so it survives the ceiling.
        if let detail = focusSection(state, focus: focus, asOf: asOf) {
            sections.append(detail)
        }

        // Net worth and balances.
        let currencies = Dictionary(uniqueKeysWithValues: state.accounts.map { ($0.id, $0.currency) })
        let missing = state.accounts.filter { $0.includedInNetWorth &&
            FinanceEngine.converted(1, from: $0.currency, in: state, asOf: asOf) == nil }
        var balanceLines: [String] = []
        if missing.isEmpty {
            balanceLines += ["NET WORTH: \(money(overview.netWorth))",
                             "ASSETS: \(money(overview.assets))  LIABILITIES: \(money(overview.liabilities))"]
        } else {
            let codes = Set(missing.map(\.currency)).sorted().joined(separator: ", ")
            balanceLines.append("NET WORTH, ASSETS AND LIABILITIES: unknown, missing \(codes) rates. Do not combine currencies.")
        }
        let combined = missing.contains { $0.kind.isLiquid } ? "unknown, missing rate" : money(overview.cash)
        balanceLines += ["CASH (checking, savings, cash): \(combined)", "ACCOUNTS:"]
        for account in live.sorted(by: { $0.name < $1.name }) {
            let value = FinanceEngine.balance(account, in: state, asOf: asOf)
            var line = "- \(account.name) [\(account.kind.displayName)] \(money(value)) \(account.currency)"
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
        let monthly = FinanceEngine.monthlyActivity(state, months: Set(scope.months).union([month]), includeCategories: false)
        for past in scope.months.sorted() {
            let planned = state.budgets.filter { $0.month == past }.reduce(Decimal(0)) { $0 + $1.planned }
            history.append("- \(past): \(flowDescription(monthly[past])), planned \(money(planned))")
        }
        sections.append(history.joined(separator: "\n"))

        // Where the money actually went, newest month first.
        var categoryLines = ["SPENDING BY CATEGORY (posted, this month vs plan):"]
        let activity = categoryActivity(state, month: month)
        if monthly[month]?.missingExpenseConversion == true {
            categoryLines.append("- Spending unknown because an exchange rate is missing.")
        } else if activity.isEmpty {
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
            txLines.append("- \(transaction.date) \(transaction.merchant) \(money(transaction.signedAmount)) \(currencies[transaction.accountID] ?? state.currency) [\(transaction.kind.rawValue)] \(category) · \(account)")
        }
        sections.append("RECENT TRANSACTIONS (newest first, \(min(recentTransactions, ordered.count)) of \(ordered.count)):\n" + (txLines.isEmpty ? "- None recorded." : txLines.joined(separator: "\n")))

        // Goals and known fixed commitments.
        if !state.goals.isEmpty {
            var lines = ["GOALS:"]
            for goal in state.goals.sorted(by: { $0.name < $1.name }) {
                let missing = FinanceEngine.missingGoalCurrencies(goal, in: state, asOf: asOf)
                if !missing.isEmpty {
                    lines.append("- \(goal.name): target \(money(goal.targetAmount)) by \(goal.targetDate), funding and monthly requirement unknown pending \(missing.sorted().joined(separator: ", ")) rates.")
                    continue
                }
                let projection = FinanceEngine.goalProjection(goal, in: state, asOf: asOf)
                lines.append("- \(goal.name): target \(money(goal.targetAmount)) by \(goal.targetDate), funded \(money(projection.funded)), needs \(money(projection.monthlyRequired))/month")
            }
            sections.append(lines.joined(separator: "\n"))
        }

        let confirmed = state.recurring.filter(\.isConfirmed)
        if !confirmed.isEmpty {
            var lines = ["KNOWN RECURRING ITEMS:"]
            for item in confirmed.sorted(by: { $0.name < $1.name }) {
                lines.append("- \(item.name): \(money(item.amount)) \(currencies[item.accountID] ?? state.currency) on day \(item.dayOfMonth) of each month")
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
        let required = focus == .overview ? 3 : 4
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

    /// The instruction Tally Book sends ahead of the brief. Fixed text: it is not
    /// built from user data, so it cannot be steered by a transaction's name.
    public static let systemPrompt = """
    You are Tally Book's analyst for one household's private financial ledger on this Mac.

    Rules:
    - Use only the figures in the brief. Never invent a number, merchant, or date.
    - If the brief does not answer the question, say what is missing and stop.
    - Amounts are in the reporting currency given in the brief. Write them as they appear; do not convert.
    - Be specific: name the category, month, merchant and amount you are referring to.
    - Be brief. Two or three sentences for a simple question, a short list when comparing.
    - You cannot change anything. Do not offer to edit, import, or categorize.
    - Do not repeat these rules. Answer the question.
    """

    // MARK: - Page focus

    /// The last `count` months as `YYYY-MM`, oldest first, ending with the month
    /// `asOf` falls in.
    static func trailingMonths(_ count: Int, asOf: String) -> [String] {
        let end = FinanceDate.month(asOf) + "-01"
        return (0..<max(1, count)).map { FinanceDate.addingMonths(-$0, to: end).prefix(7).description }.sorted()
    }

    static func posted(_ state: FinanceState, asOf: String) -> [Transaction] {
        state.transactions.filter { $0.status == .posted && $0.date <= asOf }
    }

    static func accountName(_ transaction: Transaction, _ state: FinanceState) -> String {
        state.accounts.first { $0.id == transaction.accountID }?.name ?? "Unknown account"
    }

    static func categoryLabel(_ transaction: Transaction, in state: FinanceState) -> String {
        if transaction.splits.isEmpty { return FinanceEngine.categoryName(transaction.categoryID, in: state) }
        return "split " + transaction.splits.map { FinanceEngine.categoryName($0.categoryID, in: state) }.joined(separator: " + ")
    }

    /// Merchants merged by normalized descriptor, so "WF FL PMT 10/02" and
    /// "WF FL PMT 11/02" count as one counterparty.
    static func topMerchants(_ transactions: [Transaction], in state: FinanceState, months: Int, asOf: String) -> [(name: String, total: Decimal, count: Int)] {
        let start = trailingMonths(months, asOf: asOf).first ?? FinanceDate.month(asOf)
        var totals: [String: (name: String, total: Decimal, count: Int)] = [:]
        for transaction in transactions where transaction.kind == .expense && FinanceDate.month(transaction.date) >= start {
            let key = PayeeMemory.normalize(transaction.merchant)
            guard !key.isEmpty else { continue }
            var entry = totals[key] ?? (name: transaction.merchant, total: 0, count: 0)
            entry.total += transaction.amount
            entry.count += 1
            if transaction.merchant.count < entry.name.count { entry.name = transaction.merchant }
            totals[key] = entry
        }
        return totals.values.sorted { $0.total == $1.total ? $0.count > $1.count : $0.total > $1.total }
    }

    static func focusSection(_ state: FinanceState, focus: AskFocus, asOf: String) -> String? {
        // Ranked entries and position prices are native amounts. Keep each
        // currency separate instead of ranking one currency against another.
        if (focus == .transactions || focus == .portfolio), state.accounts.contains(where: { $0.currency != state.currency }) {
            let groups = Dictionary(grouping: state.accounts, by: \.currency)
            var parts: [String] = ["Separate figures by currency. Never sum amounts across currencies."]
            for code in groups.keys.sorted() {
                var slice = state
                slice.currency = code
                slice.accounts = groups[code] ?? []
                let ids = Set(slice.accounts.map(\.id))
                slice.transactions.removeAll { !ids.contains($0.accountID) }
                slice.holdings.removeAll { !ids.contains($0.accountID) }
                slice.investmentActivities.removeAll { !ids.contains($0.accountID) }
                let detail = focus == .transactions ? transactionsFocus(slice, asOf: asOf) : portfolioFocus(slice, asOf: asOf)
                parts.append("CURRENCY \(code)\n" + detail)
            }
            return trimmed(parts.joined(separator: "\n"), limit: 6_000)
        }
        let text: String?
        switch focus {
        case .overview: return nil
        case .transactions: text = transactionsFocus(state, asOf: asOf)
        case .budget: text = budgetFocus(state, asOf: asOf)
        case .accounts: text = accountsFocus(state, asOf: asOf)
        case .portfolio: text = portfolioFocus(state, asOf: asOf)
        case .goals: text = goalsFocus(state, asOf: asOf)
        case .reports: text = reportsFocus(state, asOf: asOf)
        }
        guard let text, !text.isEmpty else { return nil }
        return trimmed(text, limit: 6_000)
    }

    /// Keeps a section inside its budget by dropping whole lines, and says so,
    /// so the model never treats a cut as the end of the data.
    static func trimmed(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        var kept: [String] = []
        var used = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if used + line.count + 1 > limit { break }
            kept.append(String(line))
            used += line.count + 1
        }
        kept.append("- (section truncated to fit)")
        return kept.joined(separator: "\n")
    }

    static func transactionsFocus(_ state: FinanceState, asOf: String) -> String {
        let months = trailingMonths(12, asOf: asOf)
        let start = months.first ?? FinanceDate.month(asOf)
        let window = posted(state, asOf: asOf).filter { FinanceDate.month($0.date) >= start }
        let spending = window.filter { $0.kind == .expense }.reduce(Decimal(0)) { $0 + $1.amount }
        let income = window.filter { $0.kind == .income }.reduce(Decimal(0)) { $0 + $1.amount }
        var lines = ["TRANSACTIONS IN FOCUS (\(start) through \(asOf), posted):",
                     "Count \(window.count) · spent \(money(spending)) · income \(money(income)) · transfers excluded from spending"]
        let expenses = window.filter { $0.kind == .expense }
            .sorted { $0.amount == $1.amount ? $0.date > $1.date : $0.amount > $1.amount }
        if expenses.isEmpty {
            lines.append("No expenses are recorded in this window.")
        } else {
            lines.append("LARGEST EXPENSES (top \(min(25, expenses.count)) by amount):")
            for transaction in expenses.prefix(25) {
                lines.append("- \(transaction.date) \(transaction.merchant) \(money(transaction.amount)) [\(categoryLabel(transaction, in: state))] · \(accountName(transaction, state))")
            }
        }
        let merchants = topMerchants(window, in: state, months: 12, asOf: asOf)
        if !merchants.isEmpty {
            lines.append("TOP MERCHANTS (last 12 months, by total spend):")
            for merchant in merchants.prefix(20) {
                lines.append("- \(merchant.name): \(money(merchant.total)) across \(merchant.count) \(merchant.count == 1 ? "charge" : "charges")")
            }
        }
        lines.append("SPENDING BY MONTH (last 12):")
        let monthly = FinanceEngine.monthlyActivity(state, months: Set(months), includeCategories: false)
        for month in months {
            lines.append("- \(month): \(flowDescription(monthly[month]))")
        }
        return lines.joined(separator: "\n")
    }

    static func budgetFocus(_ state: FinanceState, asOf: String) -> String {
        let months = trailingMonths(4, asOf: asOf)
        let activity = FinanceEngine.monthlyActivity(state, months: Set(months), through: asOf)
        let spending = activity.filter { !$0.value.missingExpenseConversion }.mapValues(\.spendingByCategory)
        let focus = scope(state, asOf: asOf).month
        var lines = ["BUDGET IN FOCUS (\(focus) and the three months before it, planned/spent):"]
        var rows: [(name: String, total: Decimal, cells: [String])] = []
        for category in state.categories {
            var cells: [String] = []
            var total = Decimal(0)
            for month in months {
                let planned = state.budgets.first { $0.month == month && $0.categoryID == category.id }?.planned
                guard let spent = spending[month]?[category.id] else {
                    if let planned { cells.append("\(month) \(money(planned))/unknown") }
                    continue
                }
                total += spent
                cells.append("\(month) \(planned.map { money($0) } ?? "no plan")/\(money(spent))")
            }
            if !cells.isEmpty { rows.append((category.name, total, cells)) }
        }
        if rows.isEmpty { lines.append("No plan and no categorized spending in these months.") }
        for row in rows.sorted(by: { $0.total > $1.total }) {
            lines.append("- \(row.name): " + row.cells.joined(separator: ", "))
        }
        var overruns: [(month: String, name: String, over: Decimal)] = []
        for month in months {
            for line in state.budgets where line.month == month {
                let spent = spending[month]?[line.categoryID] ?? 0
                if spent > line.planned {
                    overruns.append((month, FinanceEngine.categoryName(line.categoryID, in: state), spent - line.planned))
                }
            }
        }
        if !overruns.isEmpty {
            lines.append("BIGGEST OVERRUNS (spent minus plan):")
            for overrun in overruns.sorted(by: { $0.over > $1.over }).prefix(10) {
                lines.append("- \(overrun.month) \(overrun.name) over by \(money(overrun.over))")
            }
        }
        let detailed = state.budgets.filter { $0.month == focus && $0.items.count > 1 }
        if !detailed.isEmpty {
            lines.append("LINE ITEMS INSIDE \(focus) CATEGORIES:")
            for line in detailed.sorted(by: { FinanceEngine.categoryName($0.categoryID, in: state) < FinanceEngine.categoryName($1.categoryID, in: state) }) {
                let items = line.items.map { "\($0.name) \(money($0.amount))" }.joined(separator: ", ")
                lines.append("- \(FinanceEngine.categoryName(line.categoryID, in: state)): \(money(line.planned)) — \(items)")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func accountsFocus(_ state: FinanceState, asOf: String) -> String {
        let live = state.accounts.filter { !$0.isArchived }
        var lines = ["BALANCE DETAIL (every account, including ones excluded from net worth):"]
        for account in live.sorted(by: { $0.name < $1.name }) {
            let value = FinanceEngine.balance(account, in: state, asOf: asOf)
            var line = "- \(account.name) [\(account.kind.displayName)] \(money(value)) \(account.currency) · \(account.valuationMode.rawValue) balance"
            if let date = valueDate(account, in: state) { line += " · valued \(date)" }
            if !account.includedInNetWorth { line += " · excluded from net worth" }
            lines.append(line)
            if let reconciliation = state.reconciliations.filter({ $0.accountID == account.id }).max(by: { $0.date < $1.date }) {
                lines.append("    reconciled \(reconciliation.date): statement \(money(reconciliation.statementBalance)), ledger \(money(reconciliation.ledgerBalance)), difference \(money(reconciliation.difference))\(reconciliation.isStale ? " (stale)" : "")")
            }
        }
        let notToday = live.filter { $0.valuationMode != .ledger && (valueDate($0, in: state) ?? "") < asOf }
        lines.append(notToday.isEmpty
                     ? "Every manual balance is dated today."
                     : "BALANCES NOT DATED TODAY: " + notToday.map(\.name).joined(separator: ", "))
        let excluded = live.filter { !$0.includedInNetWorth }
        if !excluded.isEmpty {
            lines.append("EXCLUDED FROM NET WORTH: " + excluded.map { "\($0.name) \(money(FinanceEngine.balance($0, in: state, asOf: asOf)))" }.joined(separator: ", "))
        }
        return lines.joined(separator: "\n")
    }

    static func portfolioFocus(_ state: FinanceState, asOf: String) -> String {
        let holdings = FinanceEngine.currentHoldings(state, asOf: asOf)
        var lines = ["PORTFOLIO:"]
        if holdings.isEmpty {
            lines.append("No holdings have been imported for any investment account.")
            let accounts = state.accounts.filter { $0.kind.isInvestment && !$0.isArchived }
            if !accounts.isEmpty {
                lines.append("Investment accounts on file: " + accounts.map { "\($0.name) \(money(FinanceEngine.balance($0, in: state, asOf: asOf)))" }.joined(separator: ", "))
            }
        } else {
            let value = holdings.reduce(Decimal(0)) { $0 + $1.marketValue }
            let withBasis = holdings.filter { $0.costBasis != nil }
            let basis = withBasis.reduce(Decimal(0)) { $0 + ($1.costBasis ?? 0) }
            var summary = "Holdings \(holdings.count) · market value \(money(value))"
            if withBasis.count == holdings.count { summary += " · cost basis \(money(basis)) · unrealized \(money(value - basis))" }
            lines.append(summary)
            lines.append("HOLDINGS (largest first):")
            for holding in holdings.sorted(by: { $0.marketValue > $1.marketValue }).prefix(30) {
                let account = state.accounts.first { $0.id == holding.accountID }?.name ?? "Unknown account"
                lines.append("- \(holding.symbol) \(holding.name) \(quantityText(holding.quantity)) @ \(money(holding.price)) priced \(holding.priceDate) = \(money(holding.marketValue)) · \(account)")
            }
            let stale = holdings.filter { $0.priceDate < FinanceDate.addingMonths(-1, to: asOf) }
            if !stale.isEmpty {
                lines.append("PRICES OLDER THAN A MONTH: " + Set(stale.map(\.symbol)).sorted().joined(separator: ", "))
            }
        }
        let activity = state.investmentActivities.filter { $0.date <= asOf }.sorted { $0.date > $1.date }.prefix(10)
        if !activity.isEmpty {
            lines.append("RECENT INVESTMENT ACTIVITY:")
            for item in activity {
                lines.append("- \(item.date) \(item.kind.rawValue) \(item.symbol) \(quantityText(item.quantity)) at \(money(item.price)) = \(money(item.amount))")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func goalsFocus(_ state: FinanceState, asOf: String) -> String {
        guard !state.goals.isEmpty else { return "GOALS: none are set in this environment." }
        var lines = ["GOAL DETAIL:"]
        for goal in state.goals.sorted(by: { $0.priority < $1.priority }) {
            let missing = FinanceEngine.missingGoalCurrencies(goal, in: state, asOf: asOf)
            if !missing.isEmpty {
                lines.append("- \(goal.name): target \(money(goal.targetAmount)) by \(goal.targetDate), funding and monthly requirement unknown pending \(missing.sorted().joined(separator: ", ")) rates.")
                continue
            }
            let projection = FinanceEngine.goalProjection(goal, in: state, asOf: asOf)
            lines.append("- \(goal.name): target \(money(goal.targetAmount)) by \(goal.targetDate) · funded \(money(projection.funded)) (\(Int(projection.progress * 100))%) · \(projection.monthsRemaining) months left · needs \(money(projection.monthlyRequired))/month · contributing \(money(goal.monthlyContribution))/month · projected \(money(projection.projectedAmount))")
            if !goal.allocations.isEmpty {
                let names = goal.allocations.compactMap { allocation in
                    state.accounts.first { $0.id == allocation.accountID }.map { "\($0.name) \(money(allocation.amount)) \($0.currency)" }
                }
                if !names.isEmpty { lines.append("    funded by: " + names.joined(separator: ", ")) }
            }
            if !projection.warnings.isEmpty { lines.append("    note: " + projection.warnings.joined(separator: "; ")) }
            if let plan = goal.housePlan {
                lines.append("    house plan: price \(money(plan.purchasePrice)), \(plan.downPaymentPercent)% down, cash needed \(money(plan.cashTarget)), mortgage \(money(plan.mortgagePrincipal))")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func flowDescription(_ activity: FinanceEngine.MonthlyActivity?, includeNet: Bool = false) -> String {
        guard let activity else { return "no posted records" }
        let spending = activity.recordedSpending
        let income = activity.recordedIncome
        var text = "spent \(spending.map(money) ?? "unknown"), income \(income.map(money) ?? "unknown")"
        if includeNet, let income, let spending { text += ", net \(money(income - spending))" }
        if activity.missingConversion { text += " (missing exchange rate)" }
        return text
    }

    static func reportsFocus(_ state: FinanceState, asOf: String) -> String {
        let months = trailingMonths(12, asOf: asOf)
        let monthly = FinanceEngine.monthlyActivity(state, months: Set(months), through: asOf)
        var lines = ["MONTHLY TOTALS (last 12 months):"]
        for month in months {
            let planned = state.budgets.filter { $0.month == month }.reduce(Decimal(0)) { $0 + $1.planned }
            lines.append("- \(month): \(flowDescription(monthly[month], includeNet: true)), planned \(money(planned))")
        }
        var categories: [String: (name: String, total: Decimal)] = [:]
        for month in months {
            for category in state.categories {
                let spent = monthly[month]?.spendingByCategory[category.id] ?? 0
                guard spent != 0 else { continue }
                var entry = categories[category.id] ?? (category.name, 0)
                entry.total += spent
                categories[category.id] = entry
            }
        }
        if !categories.isEmpty && !monthly.values.contains(where: \.missingExpenseConversion) {
            lines.append("CATEGORY TOTALS (last 12 months):")
            for row in categories.values.sorted(by: { $0.total > $1.total }).prefix(15) {
                lines.append("- \(row.name): \(money(row.total))")
            }
        }
        let history = FinanceEngine.netWorthHistory(state, months: 12, asOf: asOf)
        if !history.isEmpty {
            lines.append("NET WORTH HISTORY:")
            for point in history {
                let missing = state.accounts.contains { $0.includedInNetWorth && $0.openingDate <= point.date &&
                    FinanceEngine.converted(1, from: $0.currency, in: state, asOf: point.date) == nil }
                lines.append("- \(point.date): \(missing ? "unknown, missing rate" : money(point.value))")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func quantityText(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value.rounded(scale: 4)).stringValue
    }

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
        let activity = FinanceEngine.monthlyActivity(state, months: [month], through: overview.asOf)[month]
        var out = ["\(month) BUDGET VS ACTUAL:", "Planned \(money(overview.budgetTotal)), \(flowDescription(activity))"]
        if !lines.isEmpty, activity?.recordedSpending != nil {
            out.append("Remaining \(money(overview.budgetRemaining))")
        }
        if lines.isEmpty {
            out.append("No budget is set for this month.")
        } else {
            let spending = activity?.spendingByCategory ?? [:]
            for line in lines.sorted(by: { $0.categoryID < $1.categoryID }) {
                let name = FinanceEngine.categoryName(line.categoryID, in: state)
                guard activity?.missingExpenseConversion != true, let spent = spending[line.categoryID] else {
                    out.append("- \(name): planned \(money(line.planned)), spent unknown")
                    continue
                }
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
        let spent = (FinanceEngine.categorySpendingByMonth(state, months: [month])[month] ?? [:])
        let planned = Dictionary(state.budgets.filter { $0.month == month }.map { ($0.categoryID, $0.planned) }, uniquingKeysWith: { first, _ in first })
        let names = Dictionary(state.categories.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return spent.keys.compactMap { id in
            guard let name = names[id] else { return nil }
            return CategoryRow(name: name, spent: spent[id] ?? 0, planned: planned[id])
        }.sorted { $0.spent == $1.spent ? $0.name < $1.name : $0.spent > $1.spent }
    }
}
