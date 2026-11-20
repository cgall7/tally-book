import SwiftUI
import FinanceCore

struct HistoricalSpendingSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let environmentID: String
    let focus: AskFocus

    @State private var accountID = ""
    @State private var merchant = ""
    @State private var alias = ""
    @State private var startMonth = FinanceDate.month(FinanceDate.today)
    @State private var endMonth = FinanceDate.month(FinanceDate.today)
    @State private var useAliases = true
    @State private var confirmingAlias = false
    @State private var confirmingRevoke = false
    @State private var selectedApproval: HistoricalMerchantAlias?
    @State private var approvedAlias = ""
    @State private var error: String?

    var body: some View {
        EditorFrame(title: "Historical spending", subtitle: "Calculate an account’s monthly spending from the ledger.",
                    saveTitle: "Calculate", canSave: validScope, cancel: { dismiss() }, save: calculate) {
            VStack(alignment: .leading, spacing: 16) {
                if let state = model.state, model.activeEnvironment?.id == environmentID {
                    Picker("Account", selection: $accountID) {
                        Text("Choose an account").tag("")
                        ForEach(state.accounts) { account in
                            Text("\(account.name) · \(account.currency)").tag(account.id)
                        }
                    }
                    Field(title: "Exact merchant name") { TextField("Merchant as shown in the ledger", text: $merchant) }
                    HStack {
                        Field(title: "First month") { TextField("YYYY-MM", text: $startMonth).accessibilityLabel("First month") }
                        Field(title: "Last month") { TextField("YYYY-MM", text: $endMonth).accessibilityLabel("Last month") }
                    }
                    if !validMonths {
                        Text("Enter months in YYYY-MM order.").font(.caption).foregroundStyle(TallyBookTheme.coral)
                    }
                    Divider()
                    Toggle("Use approved aliases", isOn: $useAliases)
                    Field(title: "Approve an alias") { TextField("Alternate name as shown in the ledger", text: $alias) }
                    Text("Approve an alternate ledger name only if it belongs to the same merchant. The approval applies to this account and month range in future historical calculations.")
                        .font(.caption).foregroundStyle(TallyBookTheme.secondary)
                    Button("Review alias approval") { confirmingAlias = true }
                        .buttonStyle(TallyBookButtonStyle())
                        .disabled(!validScope || exactAlias.isEmpty || exactAlias.caseInsensitiveCompare(exactMerchant) == .orderedSame)
                    if !accountApprovals.isEmpty {
                        DisclosureGroup("Approved aliases for this account") {
                            ForEach(accountApprovals) { approval in
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text("\(approval.alias) → \(approval.merchant)")
                                        Text("\(approval.startMonth) through \(approval.endMonth)")
                                            .font(.caption).foregroundStyle(TallyBookTheme.secondary)
                                    }
                                    Spacer()
                                    Button("Revoke…") {
                                        selectedApproval = approval
                                        confirmingRevoke = true
                                    }.buttonStyle(TallyBookButtonStyle())
                                }
                            }
                        }
                    }
                    if !approvedAlias.isEmpty {
                        Label("Alias approved for this account and month range", systemImage: "checkmark.circle")
                            .font(.caption).foregroundStyle(TallyBookTheme.forest)
                    }
                } else {
                    Text("Unlock the original environment to calculate spending.")
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.caption).foregroundStyle(TallyBookTheme.coral)
                }
            }.textFieldStyle(.roundedBorder)
        }
        .alert("Approve merchant alias?", isPresented: $confirmingAlias) {
            Button("Cancel", role: .cancel) {}
            Button("Approve alias", action: approve)
        } message: {
            Text("Include transactions recorded as “\(exactAlias)” when calculating spending at “\(exactMerchant)” in \(account?.name ?? "this account") from \(startMonth) through \(endMonth).")
        }
        .confirmationDialog("Revoke merchant alias?", isPresented: $confirmingRevoke, presenting: selectedApproval) { approval in
            Button("Revoke alias", role: .destructive) { revoke(approval) }
        } message: { approval in
            Text("Remove the approval for \(approval.alias) → \(approval.merchant) in \(account?.name ?? "this account") from \(approval.startMonth) through \(approval.endMonth)? Other approvals still apply.")
        }
        .onChange(of: accountID) { _, _ in approvedAlias = "" }
        .onChange(of: merchant) { _, _ in approvedAlias = "" }
        .onChange(of: startMonth) { _, _ in approvedAlias = "" }
        .onChange(of: endMonth) { _, _ in approvedAlias = "" }
    }

    private var accountApprovals: [HistoricalMerchantAlias] {
        guard model.activeEnvironment?.id == environmentID else { return [] }
        return model.currentStore?.document.historicalMerchantAliases.filter { $0.accountID == accountID } ?? []
    }

    private var account: Account? { model.state?.accounts.first { $0.id == accountID } }
    private var exactMerchant: String { merchant.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var exactAlias: String { alias.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var validMonths: Bool {
        let pattern = #"^[0-9]{4}-(0[1-9]|1[0-2])$"#
        return startMonth.range(of: pattern, options: .regularExpression) != nil
            && endMonth.range(of: pattern, options: .regularExpression) != nil && startMonth <= endMonth
    }

    private var validScope: Bool {
        model.activeEnvironment?.id == environmentID && account != nil && !exactMerchant.isEmpty && validMonths
    }

    private func approve() {
        guard validScope, let store = model.currentStore else { return }
        do {
            try store.approveHistoricalMerchantAlias(merchant: exactMerchant, alias: exactAlias, accountID: accountID,
                                                       startMonth: startMonth, endMonth: endMonth)
            model.refresh()
            approvedAlias = exactAlias
            useAliases = true
            alias = ""
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func revoke(_ approval: HistoricalMerchantAlias) {
        guard model.activeEnvironment?.id == environmentID, approval.accountID == accountID,
              let store = model.currentStore else { return }
        do {
            try store.revokeHistoricalMerchantAlias(id: approval.id)
            model.refresh()
            approvedAlias = ""
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func calculate() {
        guard validScope, let store = model.currentStore, let account else { return }
        do {
            let document = store.document
            let answer = try HistoricalAskAnswer.calculate(merchant: exactMerchant, start: startMonth, end: endMonth,
                account: account, state: document.state, aliases: useAliases ? document.historicalMerchantAliases : [])
            model.ask.showHistoricalCalculation(answer, title: "Monthly spending at \(exactMerchant)", focus: focus, environmentID: environmentID)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
