import SwiftUI
import FinanceCore

struct AgentConnectionEditor: View {
    let initiallyReadOnly: Bool
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var environmentID = ""
    @State private var name = ""
    @State private var readOnly = true
    @State private var scopes: Set<String> = ["transactions", "budgets", "goals", "valuations"]
    @State private var restrictAccounts = false
    @State private var accountIDs = Set<String>()
    @State private var maxBatch = 25
    private let scopeChoices = [("transactions", "Transactions & categorization"), ("budgets", "Monthly budgets"), ("goals", "Goals & allocations"), ("valuations", "Investment records & valuations"), ("imports", "Statement imports")]
    var body: some View {
        EditorFrame(title: "New agent connection", subtitle: "Bound to \(model.activeEnvironment?.name ?? "this environment")", saveTitle: "Create connection", canSave: !name.trimmingCharacters(in: .whitespaces).isEmpty && (!restrictAccounts || !accountIDs.isEmpty) && (readOnly || !scopes.isEmpty), cancel: { dismiss() }, save: save) {
            VStack(alignment: .leading, spacing: 20) {
                Field(title: "Connection name") { TextField("My financial assistant", text: $name) }
                Picker("Access", selection: $readOnly) { Text("Read-only").tag(true); Text("Read & selected edits").tag(false) }.pickerStyle(.segmented)
                Text("The agent can read information within the account boundary below. Your AI provider receives returned data; Tally Book itself stores your finances locally.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                if !readOnly {
                    VStack(alignment: .leading, spacing: 11) {
                        Eyebrow(text: "Allowed edits")
                        ForEach(scopeChoices, id: \.0) { value, label in Toggle(label, isOn: Binding(get: { scopes.contains(value) }, set: { enabled in if enabled { scopes.insert(value) } else { scopes.remove(value) } })).font(.system(size: 12)) }
                    }
                    Stepper("Maximum records per bulk edit: \(maxBatch)", value: $maxBatch, in: 1...500, step: 1).font(.system(size: 12))
                    Text("Edits within these grants run without repeated approval. Access never allows transfers of real money, trading, vault deletion, or permission changes.").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                }
                Divider()
                Toggle("Limit this connection to selected accounts", isOn: $restrictAccounts).font(.system(size: 12))
                if restrictAccounts {
                    ForEach(model.state?.accounts.filter { !$0.isArchived } ?? []) { account in Toggle(account.name, isOn: Binding(get: { accountIDs.contains(account.id) }, set: { value in if value { accountIDs.insert(account.id) } else { accountIDs.remove(account.id) } })).font(.system(size: 12)) }
                    Text("Household-wide goals, budgets, and audit history require full-environment access and are unavailable to account-restricted profiles.").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                } else {
                    Text("All accounts in this environment, including accounts you add later. Other environments stay inaccessible.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
                }
                Label("Switching environments in the app never redirects this connection.", systemImage: "lock.shield").font(.system(size: 11)).foregroundStyle(TallyBookTheme.forest)
            }
        }.onAppear { environmentID=model.activeEnvironment?.id ?? ""; readOnly=initiallyReadOnly; name=initiallyReadOnly ? "Read-only assistant":"Finance assistant" }
    }
    private func save() {
        guard environmentID == model.activeEnvironment?.id else { model.error="Create this connection from its intended environment."; return }
        model.createAgentConnection(name:name.trimmingCharacters(in:.whitespaces),readOnly:readOnly,scopes:readOnly ? []:Array(scopes).sorted(),accountIDs:restrictAccounts ? Array(accountIDs).sorted():[],maxBatch:maxBatch)
        if model.error == nil { dismiss() }
    }
}
