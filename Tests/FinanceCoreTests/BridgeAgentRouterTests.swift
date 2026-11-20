import XCTest
@testable import FinanceCore

@MainActor
final class BridgeAgentRouterTests: XCTestCase {
    private let token = "fictional-bridge-token"

    private func document(readOnly: Bool = false, scopes: [String] = ["imports"],
                          accounts: [String] = [], revoked: Bool = false) -> VaultDocument {
        var document = VaultDocument(environmentID: "fixture", state: FinanceState())
        var grant = AgentGrant(name: "Fixture", token: token, readOnly: readOnly,
                               scopes: scopes, accountIDs: accounts)
        grant.isRevoked = revoked
        document.grants = [grant]
        return document
    }

    private func request(_ tool: String, environment: String = "fixture", argumentEnvironment: String = "fixture") -> BrokerRequest {
        BrokerRequest(token: token, environmentID: environment, tool: tool,
                      arguments: ["environment_id": .string(argumentEnvironment)])
    }

    func testBothNamedToolsDispatchToTheirAuthorizedHandlers() async {
        for tool in ["bridge_status", "sync_bridge"] {
            XCTAssertTrue(BridgeAgentRouter.handles(tool))
            var invoked: BridgeAgentRouter.Operation?
            let response = await BridgeAgentRouter.dispatch(request(tool), document: document()) { operation in
                invoked = operation
                return BrokerResponse(success: true, result: .string("fictional-success"))
            }
            XCTAssertEqual(invoked?.rawValue, tool)
            XCTAssertTrue(response.success)
            XCTAssertEqual(response.result, .string("fictional-success"))
        }
        XCTAssertFalse(BridgeAgentRouter.handles("bridge_unknown"))
    }

    func testRestrictedAccountsAndMissingImportScopeCannotReadOrSync() async {
        for tool in ["bridge_status", "sync_bridge"] {
            for denied in [document(accounts: ["one-account"]), document(scopes: []), document(scopes: ["transactions"])] {
                let response = await BridgeAgentRouter.dispatch(request(tool), document: denied) { _ in
                    XCTFail("Denied requests must never read bridge accounts or start a sync")
                    return BrokerResponse(success: true)
                }
                XCTAssertFalse(response.success)
                XCTAssertEqual(response.error, "READ_ONLY_OR_SCOPE_DENIED")
            }
        }
    }

    func testReadOnlyImportGrantCanReadStatusButCannotSyncEvenForDryRun() async {
        let status = await BridgeAgentRouter.dispatch(request("bridge_status"), document: document(readOnly: true)) { _ in
            BrokerResponse(success: true)
        }
        XCTAssertTrue(status.success)
        var sync = request("sync_bridge")
        sync.arguments["dry_run"] = .bool(true)
        let response = await BridgeAgentRouter.dispatch(sync, document: document(readOnly: true)) { _ in
            XCTFail("Read-only grant reached sync")
            return BrokerResponse(success: true)
        }
        XCTAssertEqual(response.error, "READ_ONLY_OR_SCOPE_DENIED")
    }

    func testRevocationAndBothEnvironmentBindingsDenyBeforeDispatch() async {
        for (request, document, error) in [
            (request("bridge_status"), document(revoked: true), "ACCESS_DENIED"),
            (request("sync_bridge", environment: "other"), document(), "ENVIRONMENT_MISMATCH"),
            (request("bridge_status", argumentEnvironment: "other"), document(), "ENVIRONMENT_MISMATCH")
        ] {
            let response = await BridgeAgentRouter.dispatch(request, document: document) { _ in
                XCTFail("Unauthorized request reached bridge handler")
                return BrokerResponse(success: true)
            }
            XCTAssertEqual(response.error, error)
        }
    }
}
