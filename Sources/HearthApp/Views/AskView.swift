import SwiftUI
import AppKit
import FinanceCore
import LocalAI

/// Ask a question about this environment and have a model on this Mac answer it.
/// Read-only by construction: Hearth sends a summary and renders text. Nothing
/// the model writes is executed, and no request leaves the loopback interface.
struct AskView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var ask: AskModel
    @State private var draft = ""
    @State private var suggestions: [String] = []
    @FocusState private var focused: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    if ask.isReady {
                        if ask.messages.isEmpty { emptyState } else { transcript }
                        composer
                    } else {
                        setupPanel
                    }
                }
                .padding(32).frame(maxWidth: 980)
            }
            .onChange(of: ask.messages.count) { _, _ in scrollToEnd(proxy) }
            .onChange(of: ask.messages.last?.text) { _, _ in scrollToEnd(proxy) }
        }
        .task {
            if ask.lastChecked == nil { await ask.refresh() }
            buildSuggestions()
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow(text: "Private AI")
                Text("Ask").font(.system(size: 30, weight: .medium)).tracking(-0.9)
                Text(subtitle).font(.system(size: 13)).foregroundStyle(HearthTheme.secondary)
            }
            Spacer()
            providerMenu.padding(.top, 6)
        }
    }

    private var subtitle: String {
        if let service = ask.readyService {
            return ask.selectedModel.isEmpty
            ? "Answered by \(service.provider.displayName) on this Mac"
            : "Answered by \(service.provider.displayName) on this Mac · \(ask.selectedModel)"
        }
        return "Hearth needs a local AI app to answer questions."
    }

    private var providerMenu: some View {
        Menu {
            ForEach(ask.detected) { service in
                Button {
                    ask.choose(service.provider)
                } label: {
                    Label("\(service.provider.displayName) · \(statusWord(service.status))", systemImage: service.provider == ask.provider ? "checkmark" : "")
                }
            }
            if let ready = ask.readyService, ready.models.count > 1 {
                Divider()
                ForEach(ready.models, id: \.self) { name in
                    Button { ask.choose(model: name) } label: { Label(name, systemImage: name == ask.selectedModel ? "checkmark" : "") }
                }
            }
            Divider()
            Button("Check again") { Task { await ask.refresh() } }
        } label: {
            HStack(spacing: 7) {
                Circle().fill(ask.isReady ? HearthTheme.chart : HearthTheme.ochre).frame(width: 7, height: 7)
                Text(ask.isReady ? (ask.readyService?.provider.displayName ?? "Local AI") : "No local AI")
                    .font(.system(size: 11, weight: .medium))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(HearthTheme.secondary)
            }
            .padding(.horizontal, 11).padding(.vertical, 7)
            .background(HearthTheme.surface, in: Capsule())
            .overlay(Capsule().stroke(HearthTheme.line, lineWidth: 1))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    // MARK: Setup (no runtime reachable)

    private var setupPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            HearthCard {
                VStack(alignment: .leading, spacing: 18) {
                    SectionHeading(title: ask.checking ? "Looking for a local AI…" : "Open an app to answer questions",
                                   subtitle: "Hearth sends the question to a model running on this Mac. It never calls the internet.")
                    if ask.checking {
                        HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Checking 127.0.0.1 for Maple, Ollama, and LM Studio").font(.system(size: 12)).foregroundStyle(HearthTheme.secondary) }
                    } else {
                        VStack(spacing: 0) {
                            ForEach(ask.detected) { service in row(service) }
                        }
                    }
                    customRow
                }
            }
            disclosureCard
        }
    }

    private func row(_ service: LocalAIService) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Circle().fill(color(service.status)).frame(width: 7, height: 7).padding(.top, 6)
            VStack(alignment: .leading, spacing: 4) {
                Text(service.provider.displayName).font(.system(size: 13, weight: .semibold))
                Text(service.detail).font(.system(size: 11)).foregroundStyle(HearthTheme.secondary).fixedSize(horizontal: false, vertical: true)
                if service.status == .ready {
                    Text(service.provider.setupHint).font(.system(size: 11)).foregroundStyle(HearthTheme.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            if service.status == .ready {
                Button("Use \(service.provider.displayName)") { ask.choose(service.provider) }.buttonStyle(HearthButtonStyle(prominent: true))
            } else if isInstalled(service) {
                Button("Open \(service.provider.appName)") { ask.openApp(service) }.buttonStyle(HearthButtonStyle()).disabled(ask.openingApp)
            } else {
                Text("Not installed").font(.system(size: 11)).foregroundStyle(HearthTheme.secondary)
            }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .top) { if service.id != ask.detected.first?.id { Rectangle().fill(HearthTheme.line.opacity(0.7)).frame(height: 1) } }
    }

    private var customRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(text: "Another local AI")
            HStack(spacing: 8) {
                TextField("127.0.0.1:8080", text: Binding(get: { ask.customAddress }, set: { ask.saveAddress($0) }))
                    .textFieldStyle(.plain).font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(HearthTheme.canvas, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(HearthTheme.line, lineWidth: 1))
                Button("Check") { Task { await ask.refresh() } }.buttonStyle(HearthButtonStyle())
            }
            Text("Any OpenAI-compatible server on this Mac. Addresses off this Mac are refused.")
                .font(.system(size: 10)).foregroundStyle(HearthTheme.secondary)
            if buzzInstalled {
                Text("Buzz records speech on this Mac; it does not serve a chat model, so Hearth cannot send questions to it.")
                    .font(.system(size: 10)).foregroundStyle(HearthTheme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 4)
    }

    private var disclosureCard: some View {
        HearthCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading(title: "What leaves Hearth", subtitle: "One question and a read-only summary. Nothing else.")
                bullet("The question you type.")
                bullet("Balances, budget, recent transactions, goals, and known gaps for \(model.activeEnvironment?.name ?? "this environment").")
                bullet("That is all. No account numbers, no notes, no files, no vault. The model cannot change anything.")
                Text("The request goes to an address on this Mac only: 127.0.0.1. Hearth has no other network code.")
                    .font(.system(size: 11)).foregroundStyle(HearthTheme.secondary).padding(.top, 2)
            }
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(HearthTheme.secondary.opacity(0.5)).frame(width: 3, height: 3).padding(.top, 7)
            Text(text).font(.system(size: 12)).foregroundStyle(HearthTheme.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Empty state

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 16) {
            HearthCard {
                VStack(alignment: .leading, spacing: 14) {
                    SectionHeading(title: "Ask about your money", subtitle: "Answers come from the figures already in Hearth, not from anything online.")
                    if suggestions.isEmpty {
                        Text("Examples: Where did I go over budget last month? What changed in my net worth? Where can I cut spending?")
                            .font(.system(size: 12)).foregroundStyle(HearthTheme.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(suggestions, id: \.self) { question in
                                Button { draft = question; send() } label: {
                                    HStack(spacing: 8) {
                                        Text(question).font(.system(size: 12)).multilineTextAlignment(.leading)
                                        Spacer()
                                        Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(HearthTheme.secondary)
                                    }
                                    .padding(.horizontal, 12).padding(.vertical, 10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(HearthTheme.canvas, in: RoundedRectangle(cornerRadius: 9))
                                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(HearthTheme.line.opacity(0.8), lineWidth: 1))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            disclosureCard
        }
    }

    // MARK: Transcript

    private var transcript: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(ask.messages) { message in
                if message.role == .question {
                    HStack { Spacer(minLength: 60)
                        Text(message.text).font(.system(size: 13)).padding(.horizontal, 14).padding(.vertical, 10)
                            .background(HearthTheme.mint, in: RoundedRectangle(cornerRadius: 14))
                    }
                } else {
                    answerCard(message).id(message.id)
                }
            }
            if ask.messages.count > 1 {
                HStack { Spacer(); Button("Clear conversation") { ask.clear(); draft = "" }.buttonStyle(HearthButtonStyle()) }
            }
        }
    }

    private func answerCard(_ message: AskMessage) -> some View {
        HearthCard(padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text(message.providerName).font(.system(size: 10, weight: .semibold)).tracking(0.4).foregroundStyle(HearthTheme.secondary)
                    Text(message.modelName).font(.system(size: 10, design: .monospaced)).foregroundStyle(HearthTheme.secondary)
                    Spacer()
                    if message.isStreaming {
                        HStack(spacing: 6) { ProgressView().controlSize(.small); Button("Stop") { ask.stop() }.buttonStyle(.plain).font(.system(size: 10, weight: .semibold)).foregroundStyle(HearthTheme.coral) }
                    } else if message.seconds > 0 {
                        Text(String(format: "%.1fs", message.seconds)).font(.system(size: 10)).foregroundStyle(HearthTheme.secondary)
                    }
                }
                if let error = message.error {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle").font(.system(size: 11))
                        Text(error).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    }.foregroundStyle(HearthTheme.coral)
                }
                if !message.text.isEmpty {
                    Text(attributed(message.text)).font(.system(size: 13)).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                } else if message.isStreaming && message.reasoning.isEmpty {
                    Text("Reading the ledger…").font(.system(size: 12)).foregroundStyle(HearthTheme.secondary)
                }
                if !message.reasoning.isEmpty { reasoning(message) }
                if !message.isStreaming && !message.text.isEmpty {
                    HStack(spacing: 12) {
                        if !message.disclosure.isEmpty {
                            Text(message.disclosure).font(.system(size: 10)).foregroundStyle(HearthTheme.secondary)
                        }
                        Spacer()
                        Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(message.text, forType: .string) }
                            .buttonStyle(.plain).font(.system(size: 10, weight: .semibold)).foregroundStyle(HearthTheme.forest)
                    }
                }
            }
        }
    }

    @State private var expandedReasoning: Set<UUID> = []

    private func reasoning(_ message: AskMessage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                if expandedReasoning.contains(message.id) { expandedReasoning.remove(message.id) } else { expandedReasoning.insert(message.id) }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: expandedReasoning.contains(message.id) ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .semibold))
                    Text("Model reasoning").font(.system(size: 10, weight: .medium))
                }.foregroundStyle(HearthTheme.secondary)
            }.buttonStyle(.plain)
            if expandedReasoning.contains(message.id) {
                Text(message.reasoning).font(.system(size: 11, design: .monospaced)).foregroundStyle(HearthTheme.secondary)
                    .lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(HearthTheme.canvas, in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    // MARK: Composer

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Ask about \(model.activeEnvironment?.name ?? "this environment")", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 13)).lineLimit(1...6)
                    .focused($focused)
                    .onSubmit(send)
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background(HearthTheme.surface, in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(HearthTheme.line, lineWidth: 1))
                if ask.streaming {
                    Button("Stop") { ask.stop() }.buttonStyle(HearthButtonStyle(prominent: true))
                } else {
                    Button("Ask") { send() }.buttonStyle(HearthButtonStyle(prominent: true)).disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.state == nil)
                }
            }
            HStack(spacing: 6) {
                Image(systemName: "lock.shield").font(.system(size: 9))
                Text(disclosure).font(.system(size: 10)).foregroundStyle(HearthTheme.secondary)
            }
        }
    }

    private var disclosure: String {
        guard let state = model.state, let service = ask.readyService else { return "" }
        let address = service.baseURL.map(LocalAIPolicy.label(for:)) ?? "127.0.0.1"
        let posted = state.transactions.filter { $0.status == .posted }.count
        let listed = min(Advisor.recentTransactionLimit, posted)
        let tx = posted <= Advisor.recentTransactionLimit
            ? "all \(posted) \(posted == 1 ? "transaction" : "transactions")"
            : "the \(listed) most recent of \(posted) transactions, plus totals"
        let accounts = state.accounts.filter { !$0.isArchived }.count
        return "Sends your question, \(tx), \(accounts) \(accounts == 1 ? "account" : "accounts"), and the budget to \(service.provider.displayName) at \(address). Nothing leaves this Mac."
    }

    // MARK: Actions

    private func send() {
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, let state = model.state else { return }
        draft = ""
        ask.ask(question, state: state, environmentName: model.activeEnvironment?.name ?? "this environment")
    }

    private func buildSuggestions() {
        guard let state = model.state else { return }
        suggestions = ask.suggestions(for: state)
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        guard let last = ask.messages.last else { return }
        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last.id, anchor: .bottom) }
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

    private func color(_ status: LocalAIStatus) -> Color {
        switch status {
        case .ready: return HearthTheme.chart
        case .needsKey, .noModels: return HearthTheme.ochre
        case .notRunning, .unsupported: return HearthTheme.secondary.opacity(0.5)
        }
    }

    private func isInstalled(_ service: LocalAIService) -> Bool {
        guard let bundleID = service.bundleIdentifier else { return false }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    private var buzzInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "xyz.block.buzz.app") != nil
    }

    private func attributed(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

/// Compact Settings entry point for the private AI connection.
struct PrivateAICard: View {
    @EnvironmentObject var model: AppModel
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
        HearthCard {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    SectionHeading(title: "Private AI", subtitle: "Answers questions about this environment using a model on this Mac")
                    Spacer()
                    Button("Open Ask") { model.selectedPage = "Ask" }.buttonStyle(HearthButtonStyle(prominent: ask.isReady))
                }
                HStack(spacing: 9) {
                    Circle().fill(ask.isReady ? HearthTheme.chart : HearthTheme.ochre).frame(width: 6, height: 6)
                    Text(status).font(.system(size: 12, weight: .medium))
                    Spacer()
                    Button("Check again") { Task { await ask.refresh() } }.buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(HearthTheme.forest)
                }
                Text("Hearth sends your question and a read-only summary of this environment to a local app at 127.0.0.1. It is the only outbound connection in the app, and it refuses any address that is not this Mac.")
                    .font(.system(size: 11)).foregroundStyle(HearthTheme.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
