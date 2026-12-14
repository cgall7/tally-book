import SwiftUI
import FinanceCore

struct RuleHistoryPreview: Identifiable {
    let id = UUID()
    let environmentID: String
    let phrase: String
    let category: FinanceCore.Category
    let existingRule: CategorizationRule?
    let savesRule: Bool
    let transactions: [FinanceCore.Transaction]

    init?(environmentID: String, phrase: String, categoryID: String, rule: CategorizationRule? = nil, state: FinanceState) {
        guard rule?.exactPurchase != true, let category = state.categories.first(where: { $0.id == categoryID }) else { return nil }
        let transactions = Self.affected(phrase, categoryID: categoryID, state: state)
        guard !transactions.isEmpty else { return nil }
        self.environmentID = environmentID
        self.phrase = phrase
        self.category = category
        self.savesRule = rule == nil
        self.existingRule = rule ?? state.rules.first { $0.exactPurchase != true && $0.contains.caseInsensitiveCompare(phrase) == .orderedSame }
        self.transactions = transactions
    }

    func unlockedState(environmentID: String?, state: FinanceState?) -> FinanceState? {
        guard environmentID == self.environmentID else { return nil }
        return state
    }

    static func affected(_ phrase: String, categoryID: String, state: FinanceState) -> [FinanceCore.Transaction] {
        RuleTeaching.matches(phrase: phrase, categoryID: categoryID, in: state)
            .filter { $0.categoryID != categoryID }
            .sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    func apply(to state: inout FinanceState) throws {
        let currentRule = savesRule
            ? state.rules.first { $0.exactPurchase != true && $0.contains.caseInsensitiveCompare(phrase) == .orderedSame }
            : state.rules.first { $0.id == existingRule?.id }
        let currentTransactions = Self.affected(phrase, categoryID: category.id, state: state)
        guard currentRule == existingRule, state.categories.contains(category), currentTransactions == transactions else {
            throw FinanceError.invalid("The ledger changed while the preview was open. Close it and review the updated matches.")
        }
        if savesRule {
            RuleTeaching.apply(phrase: phrase, categoryID: category.id, reclassifyExisting: true, in: &state)
        } else {
            RuleTeaching.reclassify(phrase: phrase, categoryID: category.id, in: &state)
        }
    }
}

struct RuleHistoryPreviewSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let preview: RuleHistoryPreview
    var onApply: () -> Void = {}

    private var unlockedState: FinanceState? {
        preview.unlockedState(environmentID: model.activeEnvironment?.id, state: model.state)
    }

    var body: some View {
        Group {
            if let state = unlockedState {
                editor(state)
            } else {
                Color.clear.frame(width: 1, height: 1)
            }
        }
        .onChange(of: unlockedState != nil, initial: true) { _, unlocked in
            if !unlocked { dismiss() }
        }
    }

    private func editor(_ state: FinanceState) -> some View {
        EditorFrame(title: "Review category changes",
                    subtitle: "“\(preview.phrase)” → \(preview.category.name) · \(preview.transactions.count) transactions",
                    saveTitle: preview.savesRule ? "Create rule and apply" : "Apply category changes",
                    cancel: { dismiss() }, save: apply) {
            LazyVStack(alignment: .leading, spacing: 0) {
                let accounts = Dictionary(uniqueKeysWithValues: state.accounts.map { ($0.id, $0) })
                ForEach(preview.transactions) { transaction in
                    let account = accounts[transaction.accountID]
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(transaction.merchant).fontWeight(.semibold)
                            Spacer()
                            Text(tallyMoney(transaction.signedAmount, currency: account?.currency ?? state.currency, decimals: 2))
                                .monospacedDigit()
                        }
                        Text("\(BookDate.label(transaction.date)) · \(account?.name ?? "Unknown account")")
                        Text("\(FinanceEngine.categoryName(transaction.categoryID, in: state)) → \(preview.category.name)")
                    }.font(.system(size: 12)).padding(.vertical, 8)
                    Divider()
                }
            }
        }
    }

    private func apply() {
        guard unlockedState != nil else { return }
        model.mutate(label: "Applied “\(preview.phrase)” to \(preview.transactions.count) transactions") {
            try preview.apply(to: &$0)
        }
        guard model.error == nil else { return }
        model.notice = "Updated \(preview.transactions.count) transactions. Use Undo to reverse the changes."
        onApply()
        dismiss()
    }
}
