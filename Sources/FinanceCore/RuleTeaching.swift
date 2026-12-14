import Foundation

/// A rule expressed as a sentence, resolved against this environment's own
/// categories and transactions.
///
/// Teaching Tally Book is deterministic on purpose. The sentence is parsed here, not
/// by a model, so a rule can never be invented from context that is not in the
/// ledger, and teaching still works with no AI runtime running. Nothing is
/// written until the user confirms the proposal.
public struct RuleProposal: Identifiable, Equatable, Sendable {
    public var id: String
    /// The literal, case-insensitive phrase matched against the description
    /// (merchant plus the original statement text).
    public var phrase: String
    public var categoryID: String
    public var categoryName: String
    /// The sentence the user typed, quoted back in the confirmation.
    public var sentence: String
    /// Existing transactions this rule would reclassify, newest first.
    public var affected: [Transaction]
    /// How many of `affected` already sit in the target category.
    public var alreadyCorrect: Int
    /// Where the affected rows sit now, most common first, for the preview.
    public var currentCategories: [String]
    public var note: String?

    public init(id: String = UUID().uuidString, phrase: String, categoryID: String, categoryName: String, sentence: String, affected: [Transaction] = [], alreadyCorrect: Int = 0, currentCategories: [String] = [], note: String? = nil) {
        self.id = id; self.phrase = phrase; self.categoryID = categoryID; self.categoryName = categoryName
        self.sentence = sentence; self.affected = affected; self.alreadyCorrect = alreadyCorrect
        self.currentCategories = currentCategories; self.note = note
    }

    /// What the rule means, in the app's own words.
    public var summary: String {
        "Any transaction whose description contains “\(phrase)” is \(categoryName)."
    }

    /// Rows that would actually change.
    public var changes: Int { max(0, affected.count - alreadyCorrect) }

    public var sample: [Transaction] { Array(affected.prefix(4)) }
}

/// Turns “anything with parking in the label should be transportation” into a
/// rule Tally Book can apply, and applies it to rows that already exist.
public enum RuleTeaching {
    public enum Parse: Equatable {
        case rule(RuleProposal)
        /// The sentence is a rule, but the category name is not one of ours.
        case unknownCategory(String)
        /// Not a rule. Callers should treat the text as a question.
        case notARule
    }

    // MARK: Parsing

    /// Words people use to describe the left-hand side of a rule.
    private static let leadIns: [String] = [
        "any transaction whose description contains", "any transaction whose merchant contains",
        "any transaction that contains", "any transaction with", "any transaction from",
        "any transaction mentioning", "any transactions with", "any transactions from",
        "anything whose description contains", "anything that contains", "anything mentioning",
        "anything with", "anything from", "everything with", "everything from",
        "all transactions with", "all transactions from", "all charges with", "all charges from",
        "transactions with", "transactions from", "every transaction with", "every transaction from",
        "if the label contains", "if the description contains", "if the merchant contains",
        "when the label contains", "when the description contains", "when the merchant contains",
        "if it says", "when it says", "that says", "that mentions", "that contains",
        "the label contains", "the description contains", "the merchant contains",
        "label contains", "description contains", "merchant contains",
        "the label", "the description", "the merchant", "the payee", "merchant name", "payee name",
        "merchant", "payee", "label", "description", "contains", "mentions",
        "treat", "call", "count", "classify", "label", "mark", "file", "put",
        "with", "from", "any", "all", "every"
    ]

    private static let connectors: [String] = [
        " should be considered as ", " should be considered ", " should be counted as ",
        " should count as ", " should be categorized as ", " should be classified as ",
        " should be ", " should go to ", " should go in ", " should go under ",
        " belongs in ", " belongs under ", " goes to ", " goes in ", " goes under ",
        " counts as ", " is considered ", " is counted as ", " is categorized as ",
        " is classified as ", " is treated as ", " treat as ", " as a ", " as an ", " as ",
        " is a ", " is an ", " is ", " → ", " -> ", " => ", " into ", " to "
    ]

    private static let trailOff: [String] = [
        " in the label", " in the description", " in the merchant name", " in the merchant",
        " in the name", " on the statement", " on my statement", " in the payee name",
        " in the payee", " in the text", " in it", " please", " always", " instead", " ok", " okay"
    ]

    private static let rightNoise: [String] = [
        "the category", "a category", "considered", "counted as", "classified as",
        "categorized as", "treated as", "filed under", "the", "a", "an", "my", "it", "be"
    ]

    /// Words that only decorate the end of the category name.
    private static let rightTrailOff: [String] = ["category", "please", "instead", "always", "then", "for now"]

    /// Parses one sentence. Returns `.notARule` whenever the shape is wrong, so a
    /// genuine question never gets turned into a rule by accident.
    public static func parse(_ sentence: String, in state: FinanceState) -> Parse {
        let raw = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.count >= 8, raw.count <= 400 else { return .notARule }
        var text = " " + raw.lowercased().replacingOccurrences(of: "’", with: "'") + " "
        text = text.replacingOccurrences(of: "\n", with: " ")

        // A question mark anywhere means the user is asking, not teaching.
        guard !text.contains("?") else { return .notARule }
        // Only imperative/declarative shapes reach the split below.
        guard let (left, right) = split(text) else { return .notARule }
        // A question word on the left means the sentence is a question, whatever
        // connector it happens to contain.
        let opening = left.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? ""
        if ["how", "what", "why", "when", "where", "who", "which", "do", "does", "did", "can", "could", "would", "should", "is", "are", "was", "were", "tell", "show", "list", "find"].contains(opening) { return .notARule }

        var phrase = cleanLeft(left)
        var target = cleanRight(right)
        guard !phrase.isEmpty, !target.isEmpty else { return .notARule }
        // A three-character phrase matches too much to be a rule.
        guard phrase.count >= 3 else { return .notARule }
        // “also”, “and” and friends mean the sentence carries more than one instruction.
        if phrase.contains(" and ") || phrase.contains(" also ") { return .notARule }

        phrase = tidy(phrase)
        target = tidy(target)
        guard !phrase.isEmpty, !target.isEmpty else { return .notARule }

        guard let category = resolveCategory(target, in: state) else {
            return looksLikeRule(text) ? .unknownCategory(target) : .notARule
        }

        let matched = matches(phrase: phrase, categoryID: category.id, in: state)
        let current = state.categories.map { ($0.id, $0.name) }
        let names = Dictionary(current, uniquingKeysWith: { first, _ in first })
        let counts = Dictionary(grouping: matched, by: { $0.categoryID ?? "" }).mapValues(\.count)
        let ordered = counts.sorted { $0.value > $1.value }.map { key, _ -> String in
            key.isEmpty ? "No category" : (names[key] ?? "No category")
        }
        let already = matched.filter { $0.categoryID == category.id }.count
        var note: String?
        if matched.count == state.transactions.count && state.transactions.count > 0 {
            note = "“\(phrase)” appears in every transaction in this environment."
        } else if matched.count > state.transactions.count / 2 && state.transactions.count > 12 {
            note = "“\(phrase)” appears in \(matched.count) of \(state.transactions.count) transactions. Check that it is specific enough."
        }

        return .rule(RuleProposal(phrase: phrase, categoryID: category.id, categoryName: category.name,
                                  sentence: raw, affected: matched, alreadyCorrect: already,
                                  currentCategories: ordered, note: note))
    }

    /// Split on the strongest connector, preferring the rightmost “should be” so
    /// “anything with parking in the label should be transportation” splits once.
    private static func split(_ text: String) -> (String, String)? {
        var best: (range: Range<String.Index>, length: Int)?
        for connector in connectors {
            var search = text.startIndex..<text.endIndex
            while let found = text.range(of: connector, range: search) {
                if best == nil || found.lowerBound > best!.range.lowerBound {
                    best = (found, connector.count)
                }
                search = found.upperBound..<text.endIndex
            }
        }
        guard let best else { return nil }
        let left = String(text[text.startIndex..<best.range.lowerBound])
        let right = String(text[best.range.upperBound..<text.endIndex])
        return (left, right)
    }

    private static func cleanLeft(_ text: String) -> String {
        var value = text.trimmingCharacters(in: .whitespaces)
        var changed = true
        while changed {
            changed = false
            for lead in leadIns.sorted(by: { $0.count > $1.count }) {
                let lower = value.lowercased()
                if lower == lead || lower.hasPrefix(lead + " ") {
                    value = String(value.dropFirst(min(lead.count + 1, value.count))).trimmingCharacters(in: .whitespaces)
                    changed = true
                    break
                }
            }
        }
        for trail in trailOff.sorted(by: { $0.count > $1.count }) {
            let lower = value.lowercased()
            if lower.hasSuffix(trail) {
                value = String(value.dropLast(trail.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return tidy(value)
    }

    private static func cleanRight(_ text: String) -> String {
        var value = text.trimmingCharacters(in: .whitespaces)
        var changed = true
        while changed {
            changed = false
            for noise in (rightNoise + rightTrailOff).sorted(by: { $0.count > $1.count }) {
                let lower = value.lowercased()
                if lower == noise || lower.hasPrefix(noise + " ") {
                    value = String(value.dropFirst(min(noise.count + 1, value.count))).trimmingCharacters(in: .whitespaces)
                    changed = true
                    break
                }
                if lower.hasSuffix(" " + noise) {
                    value = String(value.dropLast(noise.count + 1)).trimmingCharacters(in: .whitespaces)
                    changed = true
                    break
                }
            }
        }
        return tidy(value)
    }

    /// Trims punctuation and quotes, and collapses runs of whitespace.
    private static func tidy(_ text: String) -> String {
        let trimmed = text
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t\u{201c}\u{201d}\"'`.,:;!()[]{}<>-"))
            .split(whereSeparator: { $0 == " " || $0 == "\t" })
            .joined(separator: " ")
        return trimmed
    }

    /// A sentence is rule-shaped when it uses one of the connectors and mentions a
    /// trailing category-looking phrase. Used only to distinguish “I don't know that
    /// category” from “that was not a rule”.
    private static func looksLikeRule(_ text: String) -> Bool {
        connectors.contains { text.contains($0) }
    }

    /// The phrase half of a rule sentence, even when the category is unknown, so the
    /// UI can still show a proposal the user only has to finish.
    public static func phrase(in sentence: String) -> String {
        let text = " " + sentence.lowercased().replacingOccurrences(of: "\u{2019}", with: "'") + " "
        guard let (left, _) = split(text.replacingOccurrences(of: "\n", with: " ")) else { return "" }
        return cleanLeft(left)
    }

    /// Exact name first, then singular/plural, then a single unambiguous substring.
    public static func resolveCategory(_ name: String, in state: FinanceState) -> Category? {
        let target = name.lowercased()
        guard !target.isEmpty else { return nil }
        if let exact = state.categories.first(where: { $0.name.lowercased() == target }) { return exact }
        func stem(_ value: String) -> String {
            value.hasSuffix("ies") ? String(value.dropLast(3)) + "y" : (value.hasSuffix("s") ? String(value.dropLast()) : value)
        }
        if let singular = state.categories.first(where: { stem($0.name.lowercased()) == stem(target) }) { return singular }
        guard target.count >= 4 else { return nil }
        let contained = state.categories.filter {
            let candidate = $0.name.lowercased()
            return candidate.contains(target) || target.contains(candidate)
        }
        return contained.count == 1 ? contained[0] : nil
    }

    // MARK: Matching

    /// Transactions a phrase-based rule would touch: description matches, the
    /// transaction carries no splits, and its direction fits the category.
    public static func matches(phrase: String, categoryID: String, in state: FinanceState) -> [Transaction] {
        let needle = phrase.lowercased()
        guard needle.count >= 3 else { return [] }
        let category = state.categories.first { $0.id == categoryID }
        let wantsIncome = category?.isIncome ?? false
        return state.transactions
            .filter { transaction in
                guard transaction.splits.isEmpty else { return false }
                if wantsIncome { guard transaction.kind == .income else { return false } }
                else { guard transaction.kind == .expense else { return false } }
                return footprint(transaction).contains(needle)
            }
            .sorted { $0.date > $1.date }
    }

    /// The text a rule reads: the merchant as recorded plus the original statement
    /// description, which is the label the user actually sees.
    public static func footprint(_ transaction: Transaction) -> String {
        let description = transaction.originalDescription ?? ""
        return (transaction.merchant + " " + description).lowercased()
    }

    // MARK: Applying

    /// Creates the rule (or updates the existing one) and optionally reclassifies
    /// the rows that already exist. Returns how many records changed.
    @discardableResult
    public static func apply(phrase: String, categoryID: String, reclassifyExisting: Bool,
                             in state: inout FinanceState) -> Int {
        let cleaned = tidy(phrase)
        guard cleaned.count >= 3, state.categories.contains(where: { $0.id == categoryID }) else { return 0 }
        if let index = state.rules.firstIndex(where: { $0.exactPurchase != true && $0.contains.caseInsensitiveCompare(cleaned) == .orderedSame }) {
            state.rules[index].categoryID = categoryID
        } else {
            state.rules.append(CategorizationRule(contains: cleaned, categoryID: categoryID))
        }
        guard reclassifyExisting else { return 0 }
        return reclassify(phrase: cleaned, categoryID: categoryID, in: &state)
    }

    /// Applies an existing rule to the rows that already exist, skipping rows that
    /// already carry the answer. Each change is a new revision so undo can see it.
    @discardableResult
    public static func reclassify(phrase: String, categoryID: String, in state: inout FinanceState) -> Int {
        guard state.categories.contains(where: { $0.id == categoryID }) else { return 0 }
        let targeted = Set(matches(phrase: phrase, categoryID: categoryID, in: state).map(\.id))
        var changed = 0
        for index in state.transactions.indices where targeted.contains(state.transactions[index].id) {
            guard state.transactions[index].categoryID != categoryID else { continue }
            state.transactions[index].categoryID = categoryID
            state.transactions[index].revision += 1
            changed += 1
        }
        return changed
    }
}
