import Foundation

/// A retained vault alone does not establish that its user session is still
/// unlocked. Validate this ticket after each suspension, before any side effect.
@MainActor
public struct BridgeOperationSession {
    private let sessionID: UUID
    private let store: VaultStore
    private let agentRequest: BrokerRequest?

    public init(sessionID: UUID, store: VaultStore, agentRequest: BrokerRequest? = nil) {
        self.sessionID = sessionID
        self.store = store
        self.agentRequest = agentRequest
    }

    public func validate(sessionID: UUID, activeEnvironmentID: String?, store: VaultStore?) throws {
        guard sessionID == self.sessionID, activeEnvironmentID == self.store.environmentID,
              store === self.store else { throw VaultError.message("STALE_BRIDGE_OPERATION") }
        if let agentRequest {
            _ = try BridgeAgentRouter.authorize(agentRequest, document: self.store.document)
        }
    }
}
