import Foundation
import FinanceCore

struct HistoricalAskAnswer: Equatable {
    let text: String
    let transactionIDs: [String]

    init?(question: String, arguments: [String: JSONValue], result: JSONValue, state: FinanceState) throws {
        guard let merchant = arguments["merchant"]?.stringValue,
              let start = arguments["start_month"]?.stringValue,
              let end = arguments["end_month"]?.stringValue,
              Self.matches(question: question, merchant: merchant, start: start, end: end),
              let denominator = result["denominator"]?.intValue, denominator > 0,
              let months = result["months"]?.arrayValue,
              let net = result["net"]?.stringValue, let average = result["average"]?.stringValue else { return nil }

        var evidenceArguments = arguments
        evidenceArguments["limit"] = .number(100)
        let evidence = try HistoricalQueries.execute(tool: "get_supporting_transactions", arguments: evidenceArguments, state: state)
        guard let count = evidence["total"]?.intValue, count > 0,
              let rows = evidence["transactions"]?.arrayValue else { return nil }
        transactionIDs = rows.compactMap { $0["id"]?.stringValue }

        func money(_ value: String) -> String { Money.format(Money.decimal(value), currency: state.currency) }
        let refunds = months.reduce(Decimal.zero) { $0 + Money.decimal($1["refunds"]?.stringValue ?? "") }
        let gross = Money.decimal(net) + refunds
        let breakdown = months.compactMap { month -> String? in
            guard let date = month["month"]?.stringValue, let value = month["net"]?.stringValue else { return nil }
            if month["transaction_count"]?.intValue == 0 { return "\(date) · No matching records observed" }
            let gross = money(month["gross"]?.stringValue ?? "0")
            let refunds = money(month["refunds"]?.stringValue ?? "0")
            return "\(date) · \(gross) gross · \(refunds) refunds · \(money(value)) net"
        }
        let accounts = state.accounts.map(\.name).sorted().joined(separator: ", ")
        let units = denominator == 1 ? "month" : "months"
        var summary = [
            "Observed monthly average for \(merchant): \(money(average))",
            "\(start) through \(end) · \(denominator) calendar \(units)",
            "Gross \(Money.format(gross, currency: state.currency)) · Refunds \(Money.format(refunds, currency: state.currency)) · Net \(money(net))",
            "Accounts searched: \(accounts)",
            "Merchant match: exact ledger descriptor, ignoring case.",
            "Statement completeness is unknown. The denominator includes all requested months, including months without observed records."
        ]
        if breakdown.count <= 12 { summary.append(contentsOf: breakdown) }
        if transactionIDs.count < count {
            summary.append("Showing \(transactionIDs.count) of \(count) supporting transactions.")
        }
        text = summary.joined(separator: "\n")
    }

    private static func matches(question: String, merchant: String, start: String, end: String) -> Bool {
        let normalized = question.lowercased()
        let merchantPhrase = #"(?<![\p{L}\p{N}])(?:at|with)\s+"# + phrasePattern(merchant.lowercased())
        guard normalized.range(of: merchantPhrase, options: .regularExpression) != nil else { return false }
        let scope = normalized.replacingOccurrences(of: merchantPhrase, with: " ", options: .regularExpression)
        guard contains("average", in: scope),
              ["monthly", "per month", "a month", "each month"].contains(where: { contains($0, in: scope) }) else { return false }

        // Only confirm explicit month ranges. A shared year in “September–October
        // 2026” applies to both ends, and ISO months carry their own year.
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        let names = calendar.monthSymbols.map { $0.lowercased() }
        let shortNames = names.map { String($0.prefix(3)) }
        let namesPattern = (names + shortNames).joined(separator: "|")
        let pattern = #"\b(\d{4}-(?:0[1-9]|1[0-2]))\b|\b("# + namesPattern + #")\b(?:\s+(\d{4})\b)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let matches = regex.matches(in: scope, range: NSRange(scope.startIndex..., in: scope))
        guard (1...2).contains(matches.count) else { return false }
        if matches.count == 2 {
            let connectorRange = NSRange(location: NSMaxRange(matches[0].range),
                                         length: matches[1].range.location - NSMaxRange(matches[0].range))
            guard let range = Range(connectorRange, in: scope) else { return false }
            let connector = scope[range].trimmingCharacters(in: .whitespacesAndNewlines)
            guard ["through", "to", "-", "–", "—"].contains(connector) else { return false }
        }
        func capture(_ match: NSTextCheckingResult, _ index: Int) -> String? {
            Range(match.range(at: index), in: scope).map { String(scope[$0]) }
        }
        let years = Set(matches.compactMap { capture($0, 1).map { String($0.prefix(4)) } ?? capture($0, 3) })
        let dates = matches.compactMap { match -> String? in
            if let iso = capture(match, 1) { return iso }
            guard let name = capture(match, 2),
                  let index = names.firstIndex(of: name) ?? shortNames.firstIndex(of: name),
                  let year = capture(match, 3) ?? (years.count == 1 ? years.first : nil) else { return nil }
            return year + String(format: "-%02d", index + 1)
        }
        guard dates.count == matches.count, dates.first == start, dates.last == end else { return false }

        // Additional qualifiers can change the calculation (accounts, categories,
        // days, aliases). Only render a headline for this supported question shape.
        let range = NSRange(scope.startIndex..., in: scope)
        let withoutDates = regex.stringByReplacingMatches(in: scope, range: range, withTemplate: " ")
        let words = withoutDates.split { !$0.isLetter && !$0.isNumber }
        let scopeWords: Set<Substring> = [
            "what", "was", "is", "my", "the", "average", "monthly", "spending", "spend", "expenses",
            "did", "i", "on", "at", "for", "from", "through", "to", "in", "and", "between",
            "how", "much", "per", "month", "a", "of", "calculate", "show", "me", "please", "each"
        ]
        return words.allSatisfy { scopeWords.contains($0) }
    }

    private static func contains(_ phrase: String, in text: String) -> Bool {
        text.range(of: phrasePattern(phrase), options: .regularExpression) != nil
    }

    private static func phrasePattern(_ phrase: String) -> String {
        "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: phrase) + "(?![\\p{L}\\p{N}])"
    }
}
