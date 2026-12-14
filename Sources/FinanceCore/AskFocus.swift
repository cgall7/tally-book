import Foundation

/// Where a question was asked. Tally Book has one ledger, but a question typed on
/// Transactions ("what did I spend the most on this year?") needs different
/// detail in front of the model than one typed on Accounts ("which balances are
/// out of date?"). The focus selects one extra section for the brief; the rest
/// of the brief is unchanged, so answers stay consistent wherever you ask.
public enum AskFocus: String, CaseIterable, Sendable, Codable, Identifiable {
    case overview, transactions, budget, accounts, portfolio, goals, reports

    public var id: String { rawValue }

    /// The page this focus belongs to, or nil for pages that do not ask.
    public static func page(_ page: String) -> AskFocus? {
        switch page {
        case "Home", "Overview": return .overview
        case "Transactions": return .transactions
        case "Budget": return .budget
        case "Accounts": return .accounts
        case "Portfolio": return .portfolio
        case "Goals": return .goals
        case "Reports": return .reports
        default: return nil
        }
    }

    /// One line naming what this page's questions are scoped to.
    public var scopeLine: String {
        switch self {
        case .overview: return "Net worth, budget, and recent activity"
        case .transactions: return "Largest expenses, top merchants, and spending by month"
        case .budget: return "Plan versus actual by category, and prior months"
        case .accounts: return "Balances, valuation dates, and reconciliations"
        case .portfolio: return "Holdings, market value, and investment activity"
        case .goals: return "Goal pacing and what each goal still needs"
        case .reports: return "Monthly totals, net worth history, and category trends"
        }
    }

    public var placeholder: String {
        switch self {
        case .overview: return "Ask about your money"
        case .transactions: return "Ask about your transactions"
        case .budget: return "Ask about your budget"
        case .accounts: return "Ask about your balances"
        case .portfolio: return "Ask about your portfolio"
        case .goals: return "Ask about your goals"
        case .reports: return "Ask about your monthly numbers"
        }
    }

    /// The examples shown before the first question. Built from this
    /// environment's own figures, so every one of them is answerable from the
    /// brief that will actually be sent.
    public func suggestions(_ state: FinanceState, asOf: String = FinanceDate.today) -> [String] {
        var out: [String] = []

        switch self {
        case .overview:
            let month = Advisor.focusMonth(state, asOf: asOf)
            let budgets = state.budgets.filter { $0.month == month }
            if !budgets.isEmpty {
                let spending = FinanceEngine.monthlyActivity(state, months: [month], through: asOf)[month]?.spendingByCategory ?? [:]
                let overruns = budgets.map { ($0.categoryID, (spending[$0.categoryID] ?? 0) - $0.planned) }
                if let (categoryID, amount) = overruns.max(by: { $0.1 < $1.1 }), amount > 0 {
                    out.append("Why did \(FinanceEngine.categoryName(categoryID, in: state)) go over budget?")
                }
            }
            out.append("What changed in my net worth over the past three months?")
            out.append("Where can I cut spending without touching fixed costs?")

        case .transactions:
            let posted = state.transactions.filter { $0.status == .posted && $0.date <= asOf }
            out.append("What did I spend the most money on this past year?")
            let firstMonth = Advisor.trailingMonths(12, asOf: asOf).first ?? FinanceDate.month(asOf)
            let spend = posted.lazy.filter { $0.kind == .expense && FinanceDate.month($0.date) >= firstMonth }
            if let biggest = spend.max(by: { $0.amount < $1.amount }) {
                out.append("Tell me about the \(money(biggest.amount)) charge at \(biggest.merchant) on \(biggest.date).")
            }
            if let top = Advisor.topMerchants(posted, in: state, months: 12, asOf: asOf).first {
                out.append("How much do I spend at \(top.name) in a typical month?")
            }
            let uncategorized = posted.lazy.filter { $0.kind == .expense && $0.categoryID == nil && $0.splits.isEmpty }.count
            if uncategorized > 0 { out.append("Which \(uncategorized) uncategorized transactions matter most?") }

        case .budget:
            out.append("Which categories am I over on this month, and by how much?")
            out.append("How does this month compare with the last three?")
            if state.budgets.contains(where: { $0.items.count > 1 }) {
                out.append("Which line items inside Housing are driving the total?")
            }
            out.append("Which category has drifted the most over four months?")

        case .accounts:
            out.append("Which balances are out of date?")
            out.append("What is my net worth, and what moved it?")
            let stale = state.accounts.filter {
                !$0.isArchived && $0.valuationMode != .ledger && (Advisor.valueDate($0, in: state) ?? "") < asOf
            }
            if let first = stale.first { out.append("Should I update \(first.name)? It was last valued \(Advisor.valueDate(first, in: state) ?? "never").") }
            out.append("Which accounts are excluded from net worth?")

        case .portfolio:
            if state.holdings.isEmpty {
                out.append("Which investment accounts have no holdings imported?")
            } else {
                out.append("What are my largest holdings by value?")
                out.append("How much of my portfolio is unrealized gain?")
                out.append("Which positions have not had a price update lately?")
            }

        case .goals:
            if let goal = state.goals.first {
                out.append("Am I on pace for \(goal.name.lowercased())?")
            } else {
                out.append("What would a realistic monthly amount be for a new goal?")
            }
            out.append("What does each goal still need per month?")
            out.append("Which accounts are funding my goals?")

        case .reports:
            out.append("Which month had the highest spending this year?")
            out.append("How have my monthly totals changed over the past year?")
            out.append("Which categories grew the most over the past year?")
        }
        return Array(out.prefix(3))
    }

    /// Two decimals, matching the brief.
    private func money(_ value: Decimal) -> String { Advisor.money(value) }
}
