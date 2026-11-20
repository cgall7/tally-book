import Foundation

/// The app owns network access; this gate authorizes bridge operations before
/// their callbacks can read connector metadata or start a bank request.
@MainActor
public enum BridgeAgentRouter {
    public enum Operation: String, Sendable {
        case status = "bridge_status"
        case sync = "sync_bridge"
    }

    public static func handles(_ tool: String) -> Bool { Operation(rawValue: tool) != nil }

    public static func dispatch(_ request: BrokerRequest, document: VaultDocument,
                                handler: @MainActor (Operation) async -> BrokerResponse) async -> BrokerResponse {
        do {
            let operation = try authorize(request, document: document)
            return await handler(operation)
        } catch {
            return BrokerResponse(success: false, error: error.localizedDescription)
        }
    }

    public static func authorize(_ request: BrokerRequest, document: VaultDocument) throws -> Operation {
        guard let operation = Operation(rawValue: request.tool) else {
            throw VaultError.message("UNKNOWN_TOOL")
        }
        guard request.environmentID == document.environmentID,
              request.arguments["environment_id"]?.stringValue == document.environmentID else {
            throw VaultError.message("ENVIRONMENT_MISMATCH")
        }
        guard let grant = document.grants.first(where: { $0.authenticates(request.token) }) else {
            throw VaultError.message("ACCESS_DENIED")
        }
        // Bridge metadata includes environment-wide account names and balances.
        guard grant.accountIDs.isEmpty, grant.scopes.contains("imports"),
              operation != .sync || !grant.readOnly else {
            throw VaultError.message("READ_ONLY_OR_SCOPE_DENIED")
        }
        return operation
    }
}
