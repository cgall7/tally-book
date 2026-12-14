import Foundation

/// The optional shortcut on Home is intentionally narrower than a text rule.
/// It can only supply a missing category for a purchase. It never changes a
/// transaction's type, matches a substring, or acts on a payment or credit.
public enum PurchaseRules {
    public static func key(_ merchant: String) -> String {
        merchant.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    public static func rule(for merchant: String, in state: FinanceState) -> CategorizationRule? {
        let match = key(merchant)
        return state.rules.first { $0.exactPurchase == true && key($0.contains) == match }
    }

    public static func suggestion(for merchant: String, in state: FinanceState) -> Category? {
        guard let rule = rule(for: merchant, in: state) else { return nil }
        return state.categories.first { $0.id == rule.categoryID && !$0.isIncome }
    }

    static func index(in state: FinanceState) -> [String: String] {
        var result = [String: String]()
        for rule in state.rules where rule.exactPurchase == true {
            result[key(rule.contains)] = rule.categoryID
        }
        return result
    }
}

/// Freeze the row and optional matching rule while the picker is open. Call
/// inside VaultStore.mutate so the category and rule undo as one operation.
public struct SpendingReview: Sendable {
    public let entry: Transaction
    public let existingRule: CategorizationRule?
    public let environmentID: String

    public init(entry: Transaction, state: FinanceState, environmentID: String) {
        self.entry = entry
        self.existingRule = PurchaseRules.rule(for: entry.merchant, in: state)
        self.environmentID = environmentID
    }

    public var canRemember: Bool {
        entry.kind == .expense && entry.amount > 0 && !PurchaseRules.key(entry.merchant).isEmpty &&
            !ImportEngine.isPossiblePayment(entry.merchant)
    }

    public func apply(category: Category, remember: Bool, in state: inout FinanceState,
                      environmentID: String?) throws {
        guard self.environmentID == environmentID, entry.kind == .expense, entry.status == .posted,
              entry.splits.isEmpty, let index = state.transactions.firstIndex(where: { $0.id == entry.id }),
              state.transactions[index] == entry, !category.isIncome else {
            throw FinanceError.invalid("This purchase changed. Reopen it in the original book to review the latest entry.")
        }
        // Older phone books had no categories. Offer the starter list but
        // persist it only on the first explicit save, along with the edit.
        let categories = state.spendingCategories
        guard categories.contains(category) else {
            throw FinanceError.invalid("This category changed. Choose it again.")
        }
        if remember {
            guard canRemember, existingRule == PurchaseRules.rule(for: entry.merchant, in: state) else {
                throw FinanceError.invalid("Review the current merchant rule before saving this choice.")
            }
            if let existingRule, let i = state.rules.firstIndex(of: existingRule) {
                state.rules[i].categoryID = category.id
            } else {
                var rule = CategorizationRule(contains: entry.merchant.trimmingCharacters(in: .whitespacesAndNewlines),
                                              categoryID: category.id)
                rule.exactPurchase = true
                state.rules.append(rule)
            }
        }
        state.installStarterCategoriesIfNeeded()
        state.transactions[index].categoryID = category.id
    }
}

public extension FinanceState {
    var spendingCategories: [Category] {
        (categories.isEmpty ? Category.defaults : categories).filter { !$0.isIncome }
    }

    mutating func installStarterCategoriesIfNeeded() {
        if categories.isEmpty { categories = Category.defaults }
    }
}
