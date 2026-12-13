import SwiftUI
import AppKit
import FinanceCore
import LocalAI

/// The question bar docked under every page. It asks about the page you are on:
/// on Transactions the brief carries the year's largest expenses and top
/// merchants, on Accounts the balances and their dates, and so on.
///
/// Historical calculations with a user-selected account run locally in this panel.
struct AskBar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var ask: AskModel
    let focus: AskFocus

    @State private var draft = ""
    @State private var allowWeb = false
    @State private var allowWrites = false
    @State private var setup = false
    @State private var panelHeight: CGFloat = 100
    @State private var hidden = false
    @State private var expandedReasoning: Set<UUID> = []
    @State private var suggestions: [String] = []
    @State private var teach: TeachDraft?
    @State private var ruleHistoryPreview: RuleHistoryPreview?
    @State private var historicalScope: EnvironmentInfo?
    @State private var supportingStatement: SupportingRecord?
    @State private var supportingRecord: SupportingRecord?
    @State private var inspecting: SupportingRecord?
    @FocusState private var focused: Bool

    private struct SupportingRecord: Identifiable {
        let id: String
        let environmentID: String
    }

    private var messages: [AskMessage] { ask.messages(focus, environmentID: model.activeEnvironment?.id) }
    private var streaming: Bool { ask.isStreaming(focus) }
    private var showsPanel: Bool { !messages.isEmpty && !hidden }

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(TallyBookTheme.line).frame(height: 1)
            if showsSuggestions { suggestionsRow }
            if let teach { teachCard(teach) }
            if showsPanel { panel }
            bar
        }
        .background(TallyBookTheme.canvas)
        .sheet(item: $historicalScope) { environment in
            HistoricalSpendingSheet(environmentID: environment.id, focus: focus)
        }
        .sheet(item: $supportingStatement) { record in
            if model.activeEnvironment?.id == record.environmentID,
               let state = model.state, let comparison = state.reconciliations.first(where: { $0.id == record.id }),
               let account = state.accounts.first(where: { $0.id == comparison.accountID }) {
                ReconciliationHistory(account: account, reconciliationID: record.id)
            }
        }
        .sheet(item: $supportingRecord) { record in
            if model.activeEnvironment?.id == record.environmentID,
               let state = model.state, let transaction = state.transactions.first(where: { $0.id == record.id }) {
                let account = state.accounts.first { $0.id == transaction.accountID }
                EditorFrame(title: transaction.merchant, subtitle: account?.name ?? "Ledger transaction",
                            saveTitle: "Done", canSave: true, cancel: { supportingRecord = nil }, save: { supportingRecord = nil }) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(BookDate.label(transaction.date))
                        Text(tallyMoney(transaction.amount, currency: account?.currency ?? state.currency, decimals: 2))
                        Text(FinanceEngine.categoryName(transaction.categoryID, in: state))
                        if let batch = state.importBatches.first(where: { $0.id == transaction.importBatchID }) {
                            Text(batch.fileName)
                            if let row = transaction.sourceRow { Text("Source row \(row)") }
                        }
                        if !transaction.notes.isEmpty { Text(transaction.notes) }
                    }.textSelection(.enabled)
                }
            }
        }
        .sheet(item: $ruleHistoryPreview) { preview in
            RuleHistoryPreviewSheet(preview: preview, onApply: { teach = nil })
        }
        .sheet(isPresented: $setup) { AskSetupSheet(ask: ask) }
        .sheet(item: $inspecting) { selection in
            if model.activeEnvironment?.id == selection.environmentID,
               let record = model.egress.first(where: { $0.id == selection.id }) {
                EgressRecordDetail(record: record)
            }
        }
        .task(id: focus) {
            if ask.lastChecked == nil { await ask.refresh() }
            buildSuggestions()
        }
        .onChange(of: focused) { _, isFocused in if isFocused { buildSuggestions() } }
        .onChange(of: focus) { _, _ in buildSuggestions(); draft = ""; hidden = false; resetPermissions() }
        .onChange(of: messages.count) { _, _ in hidden = false }
        .onChange(of: model.activeEnvironment?.id) { _, _ in
            draft = ""
            hidden = false
            resetPermissions()
            historicalScope = nil
            teach = nil
            ruleHistoryPreview = nil
            supportingStatement = nil
            supportingRecord = nil
            inspecting = nil
        }
    }

    /// Three questions this page can actually answer, shown the moment the field
    /// is focused and nothing has been asked yet.
    private var showsSuggestions: Bool {
        focused && messages.isEmpty && draft.isEmpty && model.state != nil && !suggestions.isEmpty
    }

    private var suggestionsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(suggestions, id: \.self) { question in
                    Button { draft = question; send() } label: {
                        HStack(spacing: 6) {
                            Text(question).font(.system(size: 11)).lineLimit(1)
                            Image(systemName: "arrow.up.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(TallyBookTheme.secondary)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(TallyBookTheme.surface, in: Capsule())
                        .overlay(Capsule().stroke(TallyBookTheme.line, lineWidth: 1))
                        .foregroundStyle(TallyBookTheme.ink)
                    }.buttonStyle(.plain)
                }
                Button { draft = "Classify anything with parking as Transportation"; focused = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "graduationcap").font(.system(size: 10))
                        Text("Teach a rule").font(.system(size: 11))
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(TallyBookTheme.mint, in: Capsule())
                    .foregroundStyle(TallyBookTheme.forest)
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 32).padding(.top, 12)
        }
    }

    private func buildSuggestions() {
        guard let state = model.state else { return }
        suggestions = ask.suggestions(for: state, focus: focus)
    }

    // MARK: Bar

    private var toolsTitle: String {
        switch (allowWeb, allowWrites) {
        case (true, true): "Web + save"
        case (true, false): "Web lookup on"
        case (false, true): "Saving allowed"
        case (false, false): "Tools"
        }
    }

    private var bar: some View {
        HStack(alignment: .center, spacing: 10) {
            Menu {
                Button("Historical spending…") { historicalScope = model.activeEnvironment }
                Divider()
                Section("For this question only") {
                    Toggle("Look up property values online", isOn: $allowWeb)
                    Toggle("Save a requested valuation", isOn: $allowWrites)
                }
            } label: {
                Label(toolsTitle,
                      systemImage: "slider.horizontal.3")
            }
            .fixedSize()
            .disabled(model.state == nil || streaming)
            .accessibilityLabel("Question tools")
            .accessibilityValue(toolsTitle)
            .help("Historical spending and permissions for this question")
            TextField(focus.placeholder, text: $draft, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 13)).lineLimit(1...4)
                .focused($focused)
                .onSubmit(send)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(focused ? TallyBookTheme.forest.opacity(0.5) : TallyBookTheme.line, lineWidth: 1))
                .disabled(model.state == nil)
            status
            if streaming {
                Button("Stop") { ask.stop(focus) }.buttonStyle(TallyBookButtonStyle(prominent: true))
            } else {
                Button("Ask") { send() }.buttonStyle(TallyBookButtonStyle(prominent: true))
                    .disabled(model.state == nil || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 32).padding(.vertical, 12)
        .background(TallyBookTheme.canvas)
        .help(scopeHelp)
    }

    /// The destination, in one hover.
    private var scopeHelp: String {
        guard let service = ask.readyService else { return "\(focus.scopeLine). Monthly merchant totals work on this Mac. Connect a local AI for other questions." }
        let address = service.baseURL.map(LocalAIPolicy.label(for:)) ?? "127.0.0.1"
        return "\(focus.scopeLine). Answered by \(service.provider.displayName) at \(address). Property web lookups require your permission."
    }

    @ViewBuilder private var status: some View {
        if ask.checking && ask.lastChecked == nil {
            ProgressView().controlSize(.mini)
        } else if let service = ask.readyService {
            askMenu(service)
        } else if let active = ask.activeService, installed(active) {
            HStack(spacing: 6) {
                Text("\(active.provider.appName) is not running").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).fixedSize()
                Button("Open \(active.provider.appName)") { ask.openApp(active) }
                    .buttonStyle(TallyBookButtonStyle()).disabled(ask.openingApp)
            }
        } else {
            Button("Set up a local AI") { setup = true }.buttonStyle(TallyBookButtonStyle())
        }
    }

    private func askMenu(_ service: LocalAIService) -> some View {
        Menu {
            ForEach(ask.detected) { candidate in
                Button {
                    ask.choose(candidate.provider)
                } label: {
                    Label("\(candidate.provider.displayName) · \(statusWord(candidate.status))", systemImage: candidate.provider == ask.provider ? "checkmark" : "")
                }
            }
            if service.models.count > 1 {
                Divider()
                ForEach(service.models, id: \.self) { name in
                    Button { ask.choose(model: name) } label: { Label(name, systemImage: name == ask.selectedModel ? "checkmark" : "") }
                }
            }
            Divider()
            Button("Choose another app…") { setup = true }
            Button("Check again") { Task { await ask.refresh() } }
        } label: {
            HStack(spacing: 6) {
                Circle().fill(TallyBookTheme.chart).frame(width: 6, height: 6)
                Text(ask.selectedModel.isEmpty ? service.provider.displayName : "\(service.provider.displayName) · \(ask.selectedModel)")
                    .font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).lineLimit(1).fixedSize()
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(TallyBookTheme.secondary)
            }
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    // MARK: Teaching

    /// A rule the user just described, shown before anything is written: what it
    /// matches, which category, and exactly which existing rows would change.
    private func teachCard(_ draft: TeachDraft) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "graduationcap").font(.system(size: 11, weight: .medium)).foregroundStyle(TallyBookTheme.forest)
                Text("Teach Tally Book").font(.system(size: 11, weight: .semibold))
                Spacer()
                Button { teach = nil } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(TallyBookTheme.secondary)
                    .help("Cancel").accessibilityLabel("Cancel teaching")
            }
            Text("“\(draft.sentence)”").font(.system(size: 12)).foregroundStyle(TallyBookTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Text("Description contains").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
                Text("“\(draft.phrase)”").font(.system(size: 11, weight: .medium, design: .monospaced))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(TallyBookTheme.line, lineWidth: 1))
                Image(systemName: "arrow.right").font(.system(size: 8)).foregroundStyle(TallyBookTheme.secondary)
                Picker("", selection: Binding(get: { self.teach?.categoryID ?? "" }, set: { self.teach?.categoryID = $0 })) {
                    if draft.categoryID.isEmpty { Text("Choose category").tag("") }
                    ForEach(model.state?.categories ?? []) { category in Text(category.name).tag(category.id) }
                }
                .labelsHidden().frame(width: 170).controlSize(.small)
            }
            if let note = draft.note {
                Text(note).font(.system(size: 10)).foregroundStyle(TallyBookTheme.coral).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Text("Applies to future imports").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                Spacer()
                Button("Cancel") { teach = nil }.buttonStyle(TallyBookButtonStyle())
                Button("Create rule for future imports") { createRule(draft) }
                    .buttonStyle(TallyBookButtonStyle()).disabled(draft.categoryID.isEmpty)
                if let environmentID = model.activeEnvironment?.id, let state = model.state,
                   let preview = RuleHistoryPreview(environmentID: environmentID, phrase: draft.phrase,
                       categoryID: draft.categoryID, state: state) {
                    Button("Review \(preview.transactions.count) existing transactions") { ruleHistoryPreview = preview }
                        .buttonStyle(TallyBookButtonStyle(prominent: true))
                }
            }
        }
        .padding(.horizontal, 32).padding(.vertical, 14)
        .background(TallyBookTheme.mint.opacity(0.35))
    }

    private func createRule(_ draft: TeachDraft) {
        guard !draft.categoryID.isEmpty else { return }
        guard let category = model.state?.categories.first(where: { $0.id == draft.categoryID }) else { return }
        model.mutate(label: "Taught Tally Book to categorize “\(draft.phrase)” as \(category.name)") { state in
            RuleTeaching.apply(phrase: draft.phrase, categoryID: draft.categoryID, reclassifyExisting: false, in: &state)
        }
        guard model.error == nil else { return }
        teach = nil
        model.notice = "Rule saved for future imports. Use Undo to reverse it."
    }

    // MARK: Panel

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Ask · " + focus.rawValue.capitalized).font(.system(size: 14, weight: .semibold, design: .serif))
                Spacer()
                Button("New question") { ask.clear(focus); draft = ""; focused = true }.buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(TallyBookTheme.forest)
                Button { hidden = true } label: { Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(TallyBookTheme.secondary)
                    .help("Hide the answer").accessibilityLabel("Hide the answer")
            }
            .padding(.horizontal, 32).padding(.top, 12).padding(.bottom, 6)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(messages) { message in
                            if message.role == .question {
                                Text(message.text)
                                    .font(.system(size: 13, weight: .medium)).textSelection(.enabled)
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(TallyBookTheme.mint, in: RoundedRectangle(cornerRadius: 9))
                                    .accessibilityLabel("Your question: " + message.text)
                            } else {
                                answer(message).id(message.id)
                            }
                        }
                    }
                    .frame(maxWidth: 720, alignment: .leading)
                    .padding(.horizontal, 32).padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { panelHeight = $0 }
                }
                .frame(height: min(284, max(40, panelHeight)))
                .onChange(of: messages.last?.text) { _, _ in scroll(proxy) }
                .onChange(of: messages.count) { _, _ in scroll(proxy) }
            }
        }
        .background(TallyBookTheme.surface.opacity(0.55))
    }

    private func answer(_ message: AskMessage) -> some View {
        let approvalsAreCurrent = message.aliasApprovalsAreCurrent(in: model.currentStore?.document)
        let evidenceIsCurrent = approvalsAreCurrent && message.statementEvidenceIsCurrent(in: model.state)
        return VStack(alignment: .leading, spacing: 8) {

            if let error = message.error {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 10))
                    Text(error).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                }.foregroundStyle(TallyBookTheme.coral)
            }
            if !evidenceIsCurrent {
                Label(approvalsAreCurrent ? "Statement evidence has changed. Calculate again to refresh this answer."
                      : "A merchant alias approval was revoked. Calculate again to refresh this answer.", systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12)).foregroundStyle(TallyBookTheme.coral)
            } else if !message.text.isEmpty {
                if message.localCalculation, let split = message.text.firstIndex(of: "\n") {
                    Text(String(message.text[..<split]))
                        .font(.system(size: 18, weight: .medium, design: .serif))
                        .textSelection(.enabled).accessibilityAddTraits(.isHeader)
                    Text(String(message.text[message.text.index(after: split)...]))
                        .font(.callout).lineSpacing(3).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(message.text).font(.system(size: 14)).lineSpacing(3)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            } else if message.isStreaming && message.reasoning.isEmpty {
                Text("Reading the ledger…").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary)
            }
            if let environmentID = message.environmentID, environmentID == model.activeEnvironment?.id, let state = model.state {
                if !message.merchantChoices.isEmpty {
                    merchantChoices(message, environmentID: environmentID, state: state)
                }
            }
            if evidenceIsCurrent, let environmentID = message.environmentID,
               environmentID == model.activeEnvironment?.id,
               let state = model.state, !message.supportingTransactionIDs.isEmpty {
                DisclosureGroup("Supporting transactions (\(message.supportingTransactionIDs.count))") {
                    let ids = Set(message.supportingTransactionIDs)
                    let records = state.transactions.filter { ids.contains($0.id) }.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
                    ForEach(records) { transaction in
                        let currency = state.accounts.first { $0.id == transaction.accountID }?.currency ?? state.currency
                        Button("\(BookDate.label(transaction.date)) · \(transaction.merchant) · \(tallyMoney(transaction.amount, currency: currency, decimals: 2))") {
                            supportingRecord = SupportingRecord(id: transaction.id, environmentID: environmentID)
                        }.buttonStyle(TallyBookButtonStyle())
                    }
                    if records.count < ids.count { Text("Some supporting records are no longer in this ledger.").font(.caption) }
                }.font(.system(size: 11))
            }
            if evidenceIsCurrent, let environmentID = message.environmentID, environmentID == model.activeEnvironment?.id,
               let state = model.state, !message.supportingReconciliationIDs.isEmpty {
                DisclosureGroup("Supporting statement reconciliations") {
                    let ids = Set(message.supportingReconciliationIDs)
                    ForEach(state.reconciliations.filter { ids.contains($0.id) }) { comparison in
                        Button("Statement ending \(BookDate.label(comparison.date))") {
                            supportingStatement = SupportingRecord(id: comparison.id, environmentID: environmentID)
                        }.buttonStyle(TallyBookButtonStyle())
                    }
                }.font(.system(size: 11))
            }
            if evidenceIsCurrent && !message.evidence.isEmpty {
                DisclosureGroup("Evidence · \(message.evidence.count) \(message.evidence.count == 1 ? "query" : "queries")") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(message.evidence.enumerated()), id: \.offset) { _, item in
                            Text(item).textSelection(.enabled)
                        }
                    }.font(.callout).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                }.font(.callout)
            }
            if !message.reasoning.isEmpty { reasoning(message) }
            if message.isStreaming {
                HStack {
                    ProgressView().controlSize(.mini)
                    Button("Stop") { ask.stop(focus) }.buttonStyle(.link)
                }
            } else {
                HStack(spacing: 12) {
                    if !message.disclosure.isEmpty || message.egressID != nil {
                        DisclosureGroup("Sharing details") {
                            VStack(alignment: .leading, spacing: 5) {
                                if !message.disclosure.isEmpty { Text(message.disclosure) }
                                if let id = message.egressID, let environmentID = message.environmentID,
                                   let record = model.egress.first(where: { $0.id == id }) {
                                    Button("View request to \(record.provider) · \(tallyBytes(record.requestBytes))") {
                                        inspecting = SupportingRecord(id: id, environmentID: environmentID)
                                    }.buttonStyle(.link)
                                }
                                if message.seconds > 0 { Text(String(format: "Response time %.1fs", message.seconds)) }
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                        }
                    } else if !message.providerName.isEmpty {
                        Text(message.providerName)
                    }
                    Spacer()
                    if evidenceIsCurrent && !message.text.isEmpty {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(message.text, forType: .string)
                        } label: { Label("Copy", systemImage: "doc.on.doc") }.buttonStyle(.link)
                    }
                }.font(.caption).foregroundStyle(TallyBookTheme.secondary)
            }
        }
    }

    private func merchantChoices(_ message: AskMessage, environmentID: String, state: FinanceState) -> some View {
        let buttons = ForEach(message.merchantChoices, id: \.self) { choice in
            Button {
                guard let context = try? model.makeAskActionContext(question: choice.prompt, allowWeb: false, allowWrites: false) else { return }
                ask.chooseMerchant(choice, from: message.id, focus: focus, state: state, environmentID: environmentID, context: context)
                resetPermissions()
            } label: {
                HStack(spacing: 6) {
                    Text(choice.merchant)
                    Image(systemName: "chevron.right").font(.caption2).accessibilityHidden(true)
                }
            }.buttonStyle(TallyBookButtonStyle())
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { buttons }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 6) { buttons }
        }.disabled(streaming)
    }

    private func reasoning(_ message: AskMessage) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Button {
                if expandedReasoning.contains(message.id) { expandedReasoning.remove(message.id) } else { expandedReasoning.insert(message.id) }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: expandedReasoning.contains(message.id) ? "chevron.down" : "chevron.right").font(.system(size: 7, weight: .semibold))
                    Text("Model reasoning").font(.system(size: 9, weight: .medium))
                }.foregroundStyle(TallyBookTheme.secondary)
            }.buttonStyle(.plain)
            if expandedReasoning.contains(message.id) {
                Text(message.reasoning).font(.system(size: 10, design: .monospaced)).foregroundStyle(TallyBookTheme.secondary)
                    .lineSpacing(2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(TallyBookTheme.canvas, in: RoundedRectangle(cornerRadius: 7))
            }
        }
    }

    // MARK: Actions

    private func resetPermissions() {
        allowWeb = false
        allowWrites = false
    }

    private func send() {
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, let state = model.state else { return }
        // A sentence that describes a rule is taught, not sent to a model. This is
        // deterministic, so it works with Maple closed and cannot invent a category.
        switch RuleTeaching.parse(question, in: state) {
        case .rule(let proposal):
            draft = ""
            resetPermissions()
            teach = TeachDraft(phrase: proposal.phrase, sentence: proposal.sentence, categoryID: proposal.categoryID, note: proposal.note)
            return
        case .unknownCategory(let name):
            draft = ""
            let phrase = RuleTeaching.phrase(in: question)
            resetPermissions()
            teach = TeachDraft(phrase: phrase, sentence: question, categoryID: "", note: "No category is called “\(name)”. Choose the one this rule should use.")
            return
        case .notARule:
            break
        }
        guard let environment = model.activeEnvironment,
              let context = try? model.makeAskActionContext(question: question, allowWeb: allowWeb, allowWrites: allowWrites) else { return }
        guard ask.ask(question, focus: focus, state: state, environmentName: environment.name,
                      environmentID: environment.id, context: context) else { setup = true; return }
        draft = ""
        hidden = false
        resetPermissions()
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        guard let last = messages.last else { return }
        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(last.id, anchor: last.isStreaming ? .bottom : .top) }
    }

    private func installed(_ service: LocalAIService) -> Bool {
        guard let bundleID = service.bundleIdentifier else { return false }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    private func statusWord(_ status: LocalAIStatus) -> String {
        switch status {
        case .ready: return "ready"
        case .needsKey: return "needs its key"
        case .notRunning: return "not running"
        case .noModels: return "no model loaded"
        case .unsupported: return "unsupported"
        }
    }
}

/// Full runtime list, a custom loopback address, and the disclosure. Opened from
/// the bar when Tally Book cannot reach a model, so the page itself stays uncluttered.
struct AskSetupSheet: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var ask: AskModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Private AI").font(.system(size: 20, weight: .medium))
                Text("Tally Book sends your question to a model running on this Mac. It never calls the internet.")
                    .font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary)
            }
            if ask.checking {
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Checking 127.0.0.1 for Maple, Ollama, and LM Studio").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary) }
            } else {
                VStack(spacing: 0) { ForEach(ask.detected) { service in row(service) } }
            }
            customRow
            disclosure
            HStack {
                Spacer()
                Button("Check again") { Task { await ask.refresh() } }.buttonStyle(TallyBookButtonStyle())
                Button("Done") { dismiss() }.buttonStyle(TallyBookButtonStyle(prominent: true))
            }
        }
        .padding(26).frame(width: 540).background(TallyBookTheme.canvas)
        .task { if ask.lastChecked == nil { await ask.refresh() } }
    }

    private func row(_ service: LocalAIService) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Circle().fill(color(service.status)).frame(width: 7, height: 7).padding(.top, 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(service.provider.displayName).font(.system(size: 13, weight: .semibold))
                Text(service.detail).font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).fixedSize(horizontal: false, vertical: true)
                if service.status == .ready {
                    Text(service.provider.setupHint).font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            if service.status == .ready {
                Button(service.provider == ask.provider ? "In use" : "Use \(service.provider.displayName)") { ask.choose(service.provider) }
                    .buttonStyle(TallyBookButtonStyle(prominent: service.provider != ask.provider))
                    .disabled(service.provider == ask.provider)
            } else if installed(service) {
                Button("Open \(service.provider.appName)") { ask.openApp(service) }.buttonStyle(TallyBookButtonStyle()).disabled(ask.openingApp)
            } else {
                Text("Not installed").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
            }
        }
        .padding(.vertical, 11)
        .overlay(alignment: .top) { if service.id != ask.detected.first?.id { Rectangle().fill(TallyBookTheme.line.opacity(0.7)).frame(height: 1) } }
    }

    private var customRow: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Another local AI").font(.system(size: 11, weight: .medium)).foregroundStyle(TallyBookTheme.secondary)
            HStack(spacing: 8) {
                TextField("127.0.0.1:8080", text: Binding(get: { ask.customAddress }, set: { ask.saveAddress($0) }))
                    .textFieldStyle(.plain).font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(TallyBookTheme.line, lineWidth: 1))
                Button("Check") { Task { await ask.refresh() } }.buttonStyle(TallyBookButtonStyle())
            }
            Text("Any OpenAI-compatible server on this Mac. Addresses off this Mac are refused.")
                .font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
            if buzzInstalled {
                Text("Buzz records speech on this Mac; it does not serve a chat model, so Tally Book cannot send questions to it.")
                    .font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var disclosure: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("What leaves Tally Book").font(.system(size: 11, weight: .medium)).foregroundStyle(TallyBookTheme.secondary)
            Text("Your question, the figures on the page you are looking at, and the summary every page shares: balances, budget, recent transactions, goals, and known gaps. No account numbers, no notes, no files, no vault.")
                .font(.system(size: 11)).foregroundStyle(TallyBookTheme.ink).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            Text("The request goes to an address on this Mac only: 127.0.0.1. The model cannot change anything, and Tally Book has no other network code.")
                .font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    private func installed(_ service: LocalAIService) -> Bool {
        guard let bundleID = service.bundleIdentifier else { return false }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    private var buzzInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "xyz.block.buzz.app") != nil
    }

    private func color(_ status: LocalAIStatus) -> Color {
        switch status {
        case .ready: return TallyBookTheme.chart
        case .needsKey, .noModels: return TallyBookTheme.ochre
        case .notRunning, .unsupported: return TallyBookTheme.secondary.opacity(0.5)
        }
    }
}

/// Compact Settings entry point for the private AI connection.
struct PrivateAICard: View {
    @ObservedObject var ask: AskModel

    private var status: String {
        if ask.checking { return "Checking…" }
        if let service = ask.readyService {
            return "\(service.provider.displayName) is running · \(ask.selectedModel)"
        }
        if let active = ask.activeService { return active.detail }
        return "No local AI app is running."
    }

    var body: some View {
        TallyBookCard {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    SectionHeading(title: "Private AI", subtitle: "Answers questions about this environment using a model on this Mac")
                    Spacer()
                    Menu {
                        ForEach(ask.detected) { service in
                            Button("\(service.provider.displayName) · \(service.status.rawValue)") { ask.choose(service.provider) }
                        }
                        Divider()
                        Button("Check again") { Task { await ask.refresh() } }
                    } label: {
                        Text("Change").font(.system(size: 11, weight: .medium))
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                }
                HStack(spacing: 9) {
                    Circle().fill(ask.isReady ? TallyBookTheme.chart : TallyBookTheme.ochre).frame(width: 6, height: 6)
                    Text(status).font(.system(size: 12, weight: .medium))
                    Spacer()
                    Button("Check again") { Task { await ask.refresh() } }.buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(TallyBookTheme.forest)
                }
                Text("When you use Private AI, Tally Book sends your question, page figures and a read-only summary of this book to the local app at 127.0.0.1. That app controls how it processes the request. Bank sync, update checks and property lookups use separate connections.")
                    .font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}


/// The rule being confirmed, kept in view state so nothing is written until the
/// user presses Create rule.
private struct TeachDraft {
    var phrase: String
    var sentence: String
    var categoryID: String
    var note: String?
}
