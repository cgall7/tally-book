import Foundation
import FinanceCore

/// A spending total for one named merchant and one calendar month.
struct MerchantSpendingQuestion: Equatable, Hashable {
    let merchant: String
    let month: String
    var exactName = false

    var prompt: String { "How much did I spend at \(merchant) in \(month)?" }

    private static let subjects = [
        "how much did i spend", "how much did we spend", "how much have i spent", "how much have we spent",
        "what did i spend", "what did we spend", "what was my spending", "what was our spending",
        "show my spending", "show our spending", "total spending"
    ]
    private static let monthNames: [String] = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar.monthSymbols
    }()
    private static let pattern: NSRegularExpression = {
        let namedMonths = monthNames.flatMap { [$0, String($0.prefix(3))] }.joined(separator: "|")
        let period = #"(?:last month|previous month|this month|\d{4}-(?:0[1-9]|1[0-2])|(?:"# + namedMonths + #")(?: \d{4})?)"#
        let intro = subjects.joined(separator: "|")
        let when = #"(?:(?:in|during|for) )?("# + period + ")"
        let whereAt = #"(?:at|with) (.+?)"#
        return try! NSRegularExpression(pattern: "^(?:" + intro + ") (?:" + whereAt + " " + when + "|" + when + " " + whereAt + ")$", options: .caseInsensitive)
    }()

    static func parse(_ question: String, asOf: String) -> Self? {
        let input = question.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: "?!."))
        guard input.count <= 600,
              let match = pattern.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)) else { return nil }
        func capture(_ index: Int) -> String? {
            Range(match.range(at: index), in: input).map { String(input[$0]) }
        }
        guard let merchant = capture(1) ?? capture(4), let period = capture(2) ?? capture(3),
              let month = resolveMonth(period.lowercased(), asOf: asOf) else { return nil }
        let name = merchant.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”").union(.whitespaces))
        // A card, date or exclusion in the merchant slot changes the requested
        // total. Let the general Ask flow handle those additional filters.
        guard !name.isEmpty,
              name.range(of: #"\b(?:on my|on our|with my|with our|from my|from our|using my|using our|excluding|except|versus|compared to|last month|this month)\b"#,
                         options: [.caseInsensitive, .regularExpression]) == nil else { return nil }
        return Self(merchant: name, month: month)
    }

    private static func resolveMonth(_ period: String, asOf: String) -> String? {
        let current = FinanceDate.month(asOf)
        if period == "this month" { return current }
        if period == "last month" || period == "previous month" {
            return FinanceDate.month(FinanceDate.addingMonths(-1, to: current + "-01"))
        }
        if FinanceDate.date(period + "-01") != nil { return period }
        let parts = period.split(separator: " ")
        guard let name = parts.first,
              let index = monthNames.firstIndex(where: { $0.lowercased() == name || $0.lowercased().prefix(3) == name }),
              let currentYear = Int(current.prefix(4)), let currentNumber = Int(current.suffix(2)) else { return nil }
        let year = parts.count == 2 ? Int(parts[1]) : currentYear - (index + 1 > currentNumber ? 1 : 0)
        guard let year, year > 0 else { return nil }
        return String(format: "%04d-%02d", year, index + 1)
    }

    struct Answer {
        var text: String
        var choices: [MerchantSpendingQuestion] = []
        var transactionIDs: [String] = []
        var approvalIDs: [String] = []
    }

    /// Read the initiating vault snapshot off the UI actor. Return only exact, dated
    /// ledger evidence. Short names with several possible matches require a choice.
    func answer(in state: FinanceState, asOf: String, aliases: [HistoricalMerchantAlias]) async -> Answer {
        let period = tallyMonthLabel(month)
        let expenses = state.transactions.filter { $0.kind == .expense && $0.date <= asOf }
        let monthAliases = aliases.filter { $0.startMonth <= month && month <= $0.endMonth }
        let names = Set(expenses.map(\.merchant)).union(monthAliases.map(\.merchant))
        let exact = names.filter { $0.caseInsensitiveCompare(merchant) == .orderedSame }.sorted().first
        let selected: String
        if let exact {
            selected = exact
        } else if exactName {
            return Answer(text: "That ledger name has changed. Ask again to refresh the matches for \(period).")
        } else {
            let literal = names.filter { $0.localizedCaseInsensitiveContains(merchant) }
            let candidates = literal.isEmpty
                ? HistoricalQueries.merchantCandidates(for: merchant, among: names)
                : literal.sorted()
            var seen = Set<String>()
            let distinct = candidates.filter { seen.insert($0.lowercased()).inserted }
            guard let first = distinct.first else {
                return Answer(text: "I couldn’t find “\(merchant)” in your ledger.\nCheck the name in Transactions or import the statement for \(period).")
            }
            let wordMatch = #"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: merchant) + #"(?![\p{L}\p{N}])"#
            guard distinct.count == 1, first.range(of: wordMatch, options: [.caseInsensitive, .regularExpression]) != nil else {
                let choices = distinct.prefix(6).map { Self(merchant: $0, month: month, exactName: true) }
                let more = choices.count < distinct.count ? " Enter a longer name to narrow the list." : ""
                return Answer(text: "Which ledger name did you mean?\nChoose a match for “\(merchant)” to see spending in \(period).\(more)", choices: choices)
            }
            selected = first
        }

        let approvals = monthAliases.filter { $0.merchant.caseInsensitiveCompare(selected) == .orderedSame }
        let rows = HistoricalQueries.postedExpenses(in: expenses, from: month, through: month, merchant: selected, approvedAliases: approvals)
        guard !rows.isEmpty else {
            return Answer(text: "No posted expenses at \(selected) in \(period) appear in your ledger.\nIf you expected a purchase, check its posting date or import the statement for that month.")
        }
        let currencies = Dictionary(uniqueKeysWithValues: state.accounts.map { ($0.id, $0.currency) })
        let groups = Dictionary(grouping: rows) { currencies[$0.accountID] ?? state.currency }
        var lines: [String] = []
        if groups.count > 1 { lines.append("Recorded spending at \(selected) in \(period)") }
        for currency in groups.keys.sorted() {
            guard let records = groups[currency] else { continue }
            let charges = records.reduce(Decimal.zero) { $0 + max(0, $1.amount) }
            let refunds = records.reduce(Decimal.zero) { $0 - min(0, $1.amount) }
            let net = charges - refunds
            let amount = Money.format(abs(net), currency: currency)
            let label = net < 0 ? "net refund" : "spent"
            lines.append(groups.count == 1
                ? "\(amount) \(label) at \(selected) in \(period)"
                : "\(currency) · \(amount) \(label)")
            if refunds > 0 {
                lines.append("\(Money.format(charges, currency: currency)) in purchases, \(Money.format(refunds, currency: currency)) refunded.")
            }
        }
        let ids = rows.prefix(100).map(\.id)
        var detail = "Based on \(rows.count) posted \(rows.count == 1 ? "transaction" : "transactions") in your ledger."
        let used = approvals.filter { approval in
            rows.contains { $0.accountID == approval.accountID && $0.merchant.caseInsensitiveCompare(approval.alias) == .orderedSame }
        }
        if !used.isEmpty { detail += " Includes " + Set(used.map(\.alias)).sorted().joined(separator: ", ") + " by prior approval." }
        if ids.count < rows.count { detail += " Showing the first \(ids.count)." }
        lines.append(detail)
        return Answer(text: lines.joined(separator: "\n"), transactionIDs: ids, approvalIDs: used.map(\.id))
    }
}
