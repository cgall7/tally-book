import SwiftUI
import AppKit
import FinanceCore
import LocalAI

/// One turn in the Ask panel.
struct AskMessage: Identifiable, Equatable {
    enum Role: Equatable { case question, answer }
    var id = UUID()
    var role: Role
    var text = ""
    /// The model's own reasoning, when the runtime exposes it (Maple does).
    var reasoning = ""
    var isStreaming = false
    var error: String?
    var providerName = ""
    var modelName = ""
    var seconds: Double = 0
    var disclosure = ""
}

/// Drives the Ask panel: which local runtime is available, which model it should
/// use, and the conversation. Nothing here writes to the vault.
@MainActor final class AskModel: ObservableObject {
    @Published var services: [LocalAIService] = []
    @Published var checking = false
    @Published var provider: LocalAIProvider = .maple
    @Published var model = ""
    @Published var customAddress = ""
    @Published var messages: [AskMessage] = []
    @Published var streaming = false
    @Published var lastChecked: Date?
    @Published var openingApp = false

    private var task: Task<Void, Never>?
    private let defaults = UserDefaults.standard
    private static let providerKey = "hearth.privateAI.provider"
    private static let modelKey = "hearth.privateAI.model"
    private static let addressKey = "hearth.privateAI.address"

    init() {
        if let raw = defaults.string(forKey: Self.providerKey), let value = LocalAIProvider(rawValue: raw) {
            provider = value
        }
        model = defaults.string(forKey: Self.modelKey) ?? ""
        customAddress = defaults.string(forKey: Self.addressKey) ?? ""
    }

    // MARK: Derived state

    var activeService: LocalAIService? {
        services.first { $0.provider == provider }
    }

    /// The runtime Hearth will actually use: only the one the person chose.
    /// Hearth never silently falls back to a different AI, because a different
    /// app means a different trust boundary.
    var readyService: LocalAIService? {
        guard let active = activeService, active.isUsable else { return nil }
        return active
    }

    /// A different runtime that is up and could answer instead, offered as a
    /// button rather than chosen for the person.
    var alternative: LocalAIService? {
        services.first { $0.isUsable && $0.provider != provider }
    }

    var selectedModel: String {
        if !model.isEmpty, readyService?.models.contains(model) == true { return model }
        return readyService?.suggestedModel ?? model
    }

    var isReady: Bool { readyService != nil }

    var unavailableReason: String {
        if checking && lastChecked == nil { return "Looking for a local AI on this Mac…" }
        guard let active = activeService else { return "No local AI is running." }
        return active.detail
    }

    /// Everything Hearth probed, in a stable order, for the setup panel.
    var detected: [LocalAIService] { services }

    // MARK: Discovery

    func refresh() async {
        checking = true
        let address = LocalAIPolicy.endpoint(from: customAddress, defaultPort: LocalAIProvider.custom.defaultPort)
        services = await LocalAIDiscovery.probeAll(customEndpoint: address)
        if model.isEmpty, let service = readyService { model = service.suggestedModel }
        checking = false
        lastChecked = Date()
    }

    func choose(_ provider: LocalAIProvider) {
        self.provider = provider
        defaults.set(provider.rawValue, forKey: Self.providerKey)
        model = services.first(where: { $0.provider == provider })?.suggestedModel ?? ""
        if !model.isEmpty { defaults.set(model, forKey: Self.modelKey) }
    }

    func choose(model name: String) {
        model = name
        defaults.set(name, forKey: Self.modelKey)
    }

    func saveAddress(_ text: String) {
        customAddress = text
        defaults.set(text, forKey: Self.addressKey)
    }

    /// Opens the app the person needs, then watches for it to come up.
    func openApp(_ service: LocalAIService) {
        guard let bundleID = service.bundleIdentifier,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        openingApp = true
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { [weak self] _, _ in
            Task { @MainActor in
                await self?.waitUntilReady()
                self?.openingApp = false
            }
        }
    }

    /// Polls for up to ~40 seconds after launching an app, so the panel flips to
    /// ready without the person having to hit "Check again".
    private func waitUntilReady() async {
        for _ in 0..<20 {
            try? await Task.sleep(for: .seconds(2))
            await refresh()
            if isReady { return }
        }
    }

    // MARK: Asking

    func ask(_ question: String, state: FinanceState, environmentName: String) {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let service = readyService, let baseURL = service.baseURL else { return }
        let key = service.provider == .maple ? MapleConfig.read()?.apiKey : nil
        let chosen = selectedModel

        messages.append(AskMessage(role: .question, text: trimmed))
        var answer = AskMessage(role: .answer, isStreaming: true)
        answer.providerName = service.provider.displayName
        answer.modelName = chosen
        messages.append(answer)
        let answerID = answer.id

        let client: LocalAIClient
        do {
            client = try LocalAIClient(baseURL: baseURL, apiKey: key, model: chosen, appName: service.provider.displayName)
        } catch {
            finish(answerID, error: error.localizedDescription)
            return
        }

        streaming = true
        let started = Date()
        task = Task { @MainActor [weak self] in
            // Building the brief reads the whole ledger, so it runs off the main actor.
            let brief = await Task.detached(priority: .userInitiated) { Advisor.brief(state, asOf: FinanceDate.today) }.value
            guard let self else { return }
            if let index = self.messages.firstIndex(where: { $0.id == answerID }) {
                self.messages[index].disclosure = brief.disclosure
            }

            var history: [LocalAIMessage] = [LocalAIMessage(role: .system, content: Advisor.systemPrompt)]
            for message in self.messages.dropLast(2).suffix(6) where !message.text.isEmpty {
                history.append(LocalAIMessage(role: message.role == .question ? .user : .assistant, content: message.text))
            }
            history.append(LocalAIMessage(role: .user, content: "LEDGER BRIEF for \(environmentName)\n\n\(brief.text)\n\nQUESTION: \(trimmed)"))

            do {
                for try await event in client.stream(history) {
                    switch event {
                    case .reasoning(let piece):
                        self.appendReasoning(answerID, piece)
                    case .content(let piece):
                        self.appendContent(answerID, piece)
                    }
                }
                self.finish(answerID, error: nil, seconds: Date().timeIntervalSince(started))
            } catch let error as LocalAIError where error == .cancelled {
                self.finish(answerID, error: nil, seconds: Date().timeIntervalSince(started), stopped: true)
            } catch {
                self.finish(answerID, error: error.localizedDescription, seconds: Date().timeIntervalSince(started))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    func clear() {
        stop()
        messages = []
    }

    private func appendContent(_ id: UUID, _ piece: String) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].text += piece
    }

    private func appendReasoning(_ id: UUID, _ piece: String) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].reasoning += piece
    }

    private func finish(_ id: UUID, error: String?, seconds: Double = 0, stopped: Bool = false) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].isStreaming = false
        messages[index].seconds = seconds
        if let error { messages[index].error = error }
        if stopped && messages[index].text.isEmpty { messages[index].text = "Stopped." }
        streaming = false
        task = nil
    }

    // MARK: Suggested questions

    /// Questions built from this environment's own numbers, so the empty state
    /// asks something Hearth can actually answer from the brief.
    func suggestions(for state: FinanceState) -> [String] {
        let month = Advisor.focusMonth(state, asOf: FinanceDate.today)
        var out: [String] = []
        let over = state.budgets.filter { $0.month == month }.filter {
            FinanceEngine.categorySpending(state, categoryID: $0.categoryID, month: month) > $0.planned
        }
        if let worst = over.max(by: { a, b in
            (FinanceEngine.categorySpending(state, categoryID: a.categoryID, month: month) - a.planned) <
            (FinanceEngine.categorySpending(state, categoryID: b.categoryID, month: month) - b.planned)
        }) {
            out.append("Why did \(FinanceEngine.categoryName(worst.categoryID, in: state)) go over budget this month?")
        }
        out.append("What changed in my net worth over the past three months?")
        let uncategorized = state.transactions.filter { $0.kind == .expense && $0.categoryID == nil && $0.splits.isEmpty }
        if uncategorized.count > 0 {
            out.append("Which \(uncategorized.count) uncategorized transactions matter most?")
        }
        out.append("Where can I cut spending without touching fixed costs?")
        if !state.goals.isEmpty {
            out.append("Am I on pace for \(state.goals[0].name.lowercased())?")
        }
        return Array(out.prefix(4))
    }
}
