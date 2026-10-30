import Foundation

public struct RecurringSuggestion: Identifiable, Sendable {
    public var id: String { item.id }
    public var item: RecurringItem
    public var observedMonths: Int
    public var firstDate: String
    public var lastDate: String
}

public enum RecurringDetector {
    /// Conservative monthly candidates. Suggestions never become forecast commitments until confirmed.
    public static func suggestions(in state: FinanceState, asOf: String = FinanceDate.today) -> [RecurringSuggestion] {
        func merchantKey(_ value: String) -> String { value.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        func key(_ account: String, _ kind: TransactionKind, _ merchant: String) -> String { account + "|" + kind.rawValue + "|" + merchantKey(merchant) }
        let start = FinanceDate.addingMonths(-6, to: asOf)
        let accounts = Set(state.accounts.filter { !$0.isArchived }.map(\.id))
        let existing = Set(state.recurring.map { key($0.accountID, $0.kind, $0.name) })
        let transactions = state.transactions.filter { accounts.contains($0.accountID) && $0.status == .posted && [.expense, .income].contains($0.kind) && $0.amount > 0 && $0.date >= start && $0.date <= asOf }
        let groups = Dictionary(grouping: transactions) { key($0.accountID, $0.kind, $0.merchant) }
        return groups.compactMap { identity, records -> RecurringSuggestion? in
            guard !existing.contains(identity) else { return nil }
            let months = Dictionary(grouping: records) { String($0.date.prefix(7)) }
            guard months.count >= 3, months.values.allSatisfy({ $0.count == 1 }) else { return nil }
            let ordered = records.sorted { $0.date < $1.date }
            guard let first = ordered.first, let last = ordered.last else { return nil }
            let amounts = ordered.map(\.amount).sorted(), typical = amounts[amounts.count / 2]
            guard let low = amounts.first, let high = amounts.last, high - low <= typical * Decimal(string: "0.15")! else { return nil }
            let days = ordered.compactMap { Int($0.date.suffix(2)) }.sorted()
            guard let earliest = days.first, let latest = days.last, latest - earliest <= 5 else { return nil }
            // Require consecutive observations so sporadic purchases are not advertised as monthly bills.
            let monthNumbers = months.keys.compactMap { month -> Int? in
                let parts = month.split(separator: "-"); guard parts.count == 2, let year = Int(parts[0]), let number = Int(parts[1]) else { return nil }; return year * 12 + number
            }.sorted()
            guard zip(monthNumbers, monthNumbers.dropFirst()).allSatisfy({ $0.1 - $0.0 == 1 }) else { return nil }
            let categoryCounts = Dictionary(grouping: ordered.compactMap(\.categoryID), by: { $0 }).mapValues(\.count)
            let category = categoryCounts.keys.sorted { categoryCounts[$0] == categoryCounts[$1] ? $0 < $1 : (categoryCounts[$0] ?? 0) > (categoryCounts[$1] ?? 0) }.first
            let item = RecurringItem(id: "suggested:" + identity, name: last.merchant, accountID: last.accountID, amount: typical, kind: last.kind, categoryID: category, dayOfMonth: days[days.count / 2], isConfirmed: false)
            return RecurringSuggestion(item: item, observedMonths: months.count, firstDate: first.date, lastDate: last.date)
        }.sorted { $0.item.name.localizedCaseInsensitiveCompare($1.item.name) == .orderedAscending }
    }
}
