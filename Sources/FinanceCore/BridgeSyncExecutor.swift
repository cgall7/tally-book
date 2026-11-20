import Foundation

/// Shares the vault's agent/key receipt namespace with ordinary mutations.
/// Only successful, still-authorized completions become durable receipts.
@MainActor
public final class BridgeSyncExecutor {
    private struct Pending {
        let fingerprint: String
        let task: Task<BrokerResponse, Never>
    }
    private var pending: [String: Pending] = [:]
    public init() {}

    public func execute(_ request: BrokerRequest, store: VaultStore,
                        validate: @escaping @MainActor () throws -> Void,
                        operation: @escaping @MainActor (BridgeSyncCommit) async -> BrokerResponse) async -> BrokerResponse {
        do {
            try validate()
            guard try BridgeAgentRouter.authorize(request, document: store.document) == .sync else {
                throw VaultError.message("UNKNOWN_TOOL")
            }
            guard let key = request.arguments["idempotency_key"]?.stringValue,
                  !key.isEmpty, key.count <= 200 else {
                throw VaultError.message("INVALID_ARGUMENT: idempotency_key is required and must be at most 200 characters")
            }
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            let canonical = try encoder.encode(JSONValue.object(request.arguments))
            let fingerprint = ImportEngine.fingerprint(Data((request.tool + String(decoding: canonical, as: UTF8.self)).utf8))
            guard let grant = store.document.grants.first(where: { $0.authenticates(request.token) }) else {
                throw VaultError.message("ACCESS_DENIED")
            }
            let receiptKey = "Agent:" + grant.id + ":" + key
            if let receipt = store.document.receipts[receiptKey] {
                guard receipt.fingerprint == fingerprint, let response = receipt.response else {
                    throw VaultError.message("IDEMPOTENCY_CONFLICT")
                }
                return response
            }
            let pendingKey = store.environmentID + ":" + receiptKey
            if let existing = pending[pendingKey] {
                guard existing.fingerprint == fingerprint else { throw VaultError.message("IDEMPOTENCY_CONFLICT") }
                let response = await existing.task.value
                try validate()
                _ = try BridgeAgentRouter.authorize(request, document: store.document)
                return response
            }
            let commit = BridgeSyncCommit(store: store, actor: "Agent:" + grant.id, key: key, fingerprint: fingerprint, request: request, validate: validate)
            // Dry runs validate permissions but never reserve or persist a key.
            if request.arguments["dry_run"]?.boolValue == true {
                let response = await operation(commit)
                try validate()
                _ = try BridgeAgentRouter.authorize(request, document: store.document)
                return response
            }
            let task = Task { @MainActor in
                do {
                    try validate()
                    _ = try BridgeAgentRouter.authorize(request, document: store.document)
                    let response = await operation(commit)
                    try validate()
                    _ = try BridgeAgentRouter.authorize(request, document: store.document)
                    if let receipt = store.document.receipts[receiptKey] {
                        guard receipt.fingerprint == fingerprint, let saved = receipt.response else {
                            throw VaultError.message("IDEMPOTENCY_CONFLICT")
                        }
                        return saved
                    }
                    guard !response.success else { throw VaultError.message("SYNC_RECEIPT_MISSING") }
                    return response
                } catch { return BrokerResponse(success: false, error: error.localizedDescription) }
            }
            pending[pendingKey] = Pending(fingerprint: fingerprint, task: task)
            defer { pending.removeValue(forKey: pendingKey) }
            let response = await task.value
            try validate()
            _ = try BridgeAgentRouter.authorize(request, document: store.document)
            return response
        } catch { return BrokerResponse(success: false, error: error.localizedDescription) }
    }
}
