import Foundation

/// Commits all staged bridge imports, their provenance and the response receipt
/// in the vault's single SQL transaction, using the ordinary mutation engine.
@MainActor
public struct BridgeSyncCommit {
    private let store: VaultStore
    private let actor: String
    private let key: String
    private let fingerprint: String
    private let request: BrokerRequest
    private let validate: @MainActor () throws -> Void
    init(store: VaultStore, actor: String, key: String, fingerprint: String, request: BrokerRequest, validate: @escaping @MainActor () throws -> Void) {
        self.store = store; self.actor = actor; self.key = key; self.fingerprint = fingerprint
        self.request = request; self.validate = validate
    }

    public func commit(state: FinanceState, attachments: [StoredAttachment] = [],
                       response: (Int) -> BrokerResponse) throws -> BrokerResponse {
        try validate()
        _ = try BridgeAgentRouter.authorize(request, document: store.document)
        guard request.arguments["dry_run"]?.boolValue != true else { throw VaultError.message("DRY_RUN_CANNOT_COMMIT") }
        let supplied = response(store.document.revision + 1)
        guard supplied.success else { throw VaultError.message("SYNC_SUCCESS_RESPONSE_REQUIRED") }
        let result = try store.mutate(label: "sync bridge", actor: actor, idempotencyKey: key,
            fingerprint: fingerprint, additionalAttachments: attachments,
            receiptResponse: { _ in supplied }) { $0 = state }
        guard let saved = store.document.receipts[actor + ":" + key]?.response else {
            throw VaultError.message("SYNC_RECEIPT_MISSING: \(result.changeID)")
        }
        return saved
    }
}
