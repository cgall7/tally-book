import SwiftUI
import AppKit
import FinanceCore
import LocalAI

/// One turn in an Ask panel.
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
    /// The egress ledger row for this answer, so the footer can show what left.
    var egressID: String?
}

/// One page's conversation. Each page keeps its own, so asking about balances
/// does not push transaction questions out of view.
struct AskThread {
    var messages: [AskMessage] = []
    var streaming = false
}

/// Drives Ask: which local runtime is available, which model it should use, and
/// one conversation per page. Nothing here writes to the vault.
@MainActor final class AskModel: ObservableObject {
    @Published var services: [LocalAIService] = []
    @Published var checking = false
    @Published var provider: LocalAIProvider = .maple
    @Published var model = ""
    @Published var customAddress = ""
    @Published private(set) var threads: [AskFocus: AskThread] = [:]
    @Published var lastChecked: Date?
    @Published var openingApp = false

    private var tasks: [AskFocus: Task<Void, Never>] = [:]
    private let defaults = UserDefaults.standard
    private static let providerKey = "tallybook.privateAI.provider"
    private static let modelKey = "tallybook.privateAI.model"
    private static let addressKey = "tallybook.privateAI.address"

    /// Where an egress ledger row goes. Set by AppModel: the ledger lives in the
    /// encrypted vault for this environment, which AskModel does not own.
    var recordEgress: ((EgressRecord) -> Void)?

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

    /// The runtime Tally Book will actually use: only the one the person chose.
    /// Tally Book never silently falls back to a different AI, because a different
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

    /// Everything Tally Book probed, in a stable order, for the setup panel.
    var detected: [LocalAIService] { services }

    // MARK: Conversation per page

    func messages(_ focus: AskFocus) -> [AskMessage] { threads[focus]?.messages ?? [] }

    func isStreaming(_ focus: AskFocus) -> Bool { threads[focus]?.streaming ?? false }

    /// True when any page is mid-answer, for a quiet global indicator.
    var anyStreaming: Bool { threads.values.contains { $0.streaming } }

    /// Pages that hold a conversation, for the sidebar count.
    func hasConversation(_ focus: AskFocus) -> Bool { !messages(focus).isEmpty }

    private func update(_ focus: AskFocus, _ change: (inout AskThread) -> Void) {
        var thread = threads[focus] ?? AskThread()
        change(&thread)
        threads[focus] = thread
    }

    func clear(_ focus: AskFocus) {
        stop(focus)
        threads[focus] = nil
    }

    func clearAll() {
        for focus in Array(threads.keys) { stop(focus) }
        threads = [:]
    }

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

    func ask(_ question: String, focus: AskFocus, state: FinanceState, environmentName: String) {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let service = readyService, let baseURL = service.baseURL else { return }
        let key = service.provider == .maple ? MapleConfig.read()?.apiKey : nil
        let chosen = selectedModel

        var answer = AskMessage(role: .answer, isStreaming: true)
        answer.providerName = service.provider.displayName
        answer.modelName = chosen
        let answerID = answer.id
        update(focus) { thread in
            thread.messages.append(AskMessage(role: .question, text: trimmed))
            thread.messages.append(answer)
            thread.streaming = true
        }

        let client: LocalAIClient
        do {
            client = try LocalAIClient(baseURL: baseURL, apiKey: key, model: chosen, appName: service.provider.displayName)
        } catch {
            finish(focus, answerID, error: error.localizedDescription)
            return
        }

        let started = Date()
        // Prior turns come from this page's conversation only.
        let history = messages(focus).dropLast(2).suffix(6).filter { !$0.text.isEmpty }
        let priorTurns: [LocalAIMessage] = history.map {
            LocalAIMessage(role: $0.role == .question ? .user : .assistant, content: $0.text)
        }

        tasks[focus] = Task { @MainActor [weak self] in
            // Building the brief reads the whole ledger, so it runs off the main actor.
            let brief = await Task.detached(priority: .userInitiated) {
                Advisor.brief(state, focus: focus, asOf: FinanceDate.today)
            }.value
            guard let self else { return }
            self.setDisclosure(focus, answerID, brief.disclosure)

            var messages: [LocalAIMessage] = [LocalAIMessage(role: .system, content: Advisor.systemPrompt)]
            messages += priorTurns
            messages.append(LocalAIMessage(role: .user, content: "LEDGER BRIEF for \(environmentName)\n\n\(brief.text)\n\nQUESTION: \(trimmed)"))

            // The exact bytes Tally Book is about to hand over, kept verbatim so the
            // ledger can show what left rather than describe it.
            let destination = LocalAIPolicy.label(for: baseURL)
            let requestText = messages
                .map { "\($0.role.rawValue.uppercased()):\n\($0.content)" }
                .joined(separator: "\n\n")

            do {
                for try await event in client.stream(messages) {
                    switch event {
                    case .reasoning(let piece):
                        self.appendReasoning(focus, answerID, piece)
                    case .content(let piece):
                        self.appendContent(focus, answerID, piece)
                    }
                }
                self.logEgress(focus, answerID, destination: destination, service: service, model: chosen, question: trimmed, request: requestText, outcome: "ok", detail: "", started: started)
                self.finish(focus, answerID, error: nil, seconds: Date().timeIntervalSince(started))
            } catch let error as LocalAIError where error == .cancelled {
                self.logEgress(focus, answerID, destination: destination, service: service, model: chosen, question: trimmed, request: requestText, outcome: "stopped", detail: "", started: started)
                self.finish(focus, answerID, error: nil, seconds: Date().timeIntervalSince(started), stopped: true)
            } catch {
                self.logEgress(focus, answerID, destination: destination, service: service, model: chosen, question: trimmed, request: requestText, outcome: "failed", detail: error.localizedDescription, started: started)
                self.finish(focus, answerID, error: error.localizedDescription, seconds: Date().timeIntervalSince(started))
            }
        }
    }

    func stop(_ focus: AskFocus) {
        tasks[focus]?.cancel()
        tasks[focus] = nil
        update(focus) { $0.streaming = false }
    }

    func stopAll() {
        for focus in Array(tasks.keys) { stop(focus) }
    }

    private func setDisclosure(_ focus: AskFocus, _ id: UUID, _ text: String) {
        update(focus) { thread in
            guard let index = thread.messages.firstIndex(where: { $0.id == id }) else { return }
            thread.messages[index].disclosure = text
        }
    }

    private func appendContent(_ focus: AskFocus, _ id: UUID, _ piece: String) {
        update(focus) { thread in
            guard let index = thread.messages.firstIndex(where: { $0.id == id }) else { return }
            thread.messages[index].text += piece
        }
    }

    private func appendReasoning(_ focus: AskFocus, _ id: UUID, _ piece: String) {
        update(focus) { thread in
            guard let index = thread.messages.firstIndex(where: { $0.id == id }) else { return }
            thread.messages[index].reasoning += piece
        }
    }

    private func finish(_ focus: AskFocus, _ id: UUID, error: String?, seconds: Double = 0, stopped: Bool = false) {
        update(focus) { thread in
            guard let index = thread.messages.firstIndex(where: { $0.id == id }) else { return }
            thread.messages[index].isStreaming = false
            thread.messages[index].seconds = seconds
            if let error { thread.messages[index].error = error }
            if stopped && thread.messages[index].text.isEmpty { thread.messages[index].text = "Stopped." }
            thread.streaming = false
        }
        tasks[focus] = nil
    }

    /// Records one request in the egress ledger. Called once per answer, whether
    /// it succeeded, failed, or was stopped, so the ledger never quietly drops the
    /// attempts that did not go the way you hoped.
    private func logEgress(_ focus: AskFocus, _ id: UUID, destination: String, service: LocalAIService, model: String, question: String, request: String, outcome: String, detail: String, started: Date) {
        let response = messages(focus).first { $0.id == id }?.text ?? ""
        let record = EgressRecord(
            destination: destination,
            provider: service.provider.displayName,
            model: model,
            question: question,
            request: request,
            response: response,
            outcome: outcome,
            detail: detail,
            requestBytes: request.utf8.count,
            seconds: Date().timeIntervalSince(started),
            sensitiveNumbers: EgressLedger.sensitiveNumberRuns(in: request)
        )
        recordEgress?(record)
        update(focus) { thread in
            guard let index = thread.messages.firstIndex(where: { $0.id == id }) else { return }
            thread.messages[index].egressID = record.id
        }
    }

    // MARK: Suggested questions
    /// empty state asks something the brief can actually answer.
    func suggestions(for state: FinanceState, focus: AskFocus) -> [String] {
        focus.suggestions(state, asOf: FinanceDate.today)
    }
}
