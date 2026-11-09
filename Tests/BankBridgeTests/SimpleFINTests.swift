import XCTest
@testable import BankBridge
import FinanceCore

final class SimpleFINTests: XCTestCase {
    // MARK: - The host rule

    func testOnlyHTTPSOnSimpleFINIsPermitted() {
        XCTAssertTrue(SimpleFINPolicy.permits(try! XCTUnwrap(URL(string: "https://bridge.simplefin.org/simplefin"))))
        XCTAssertTrue(SimpleFINPolicy.permits(try! XCTUnwrap(URL(string: "https://beta-bridge.simplefin.org/simplefin"))))
        XCTAssertTrue(SimpleFINPolicy.permits(try! XCTUnwrap(URL(string: "https://simplefin.org/simplefin"))))
        XCTAssertFalse(SimpleFINPolicy.permits(try! XCTUnwrap(URL(string: "http://bridge.simplefin.org/simplefin"))))
        XCTAssertFalse(SimpleFINPolicy.permits(try! XCTUnwrap(URL(string: "https://bridge.simplefin.org.evil.test/simplefin"))))
        XCTAssertFalse(SimpleFINPolicy.permits(try! XCTUnwrap(URL(string: "https://notsimplefin.org/"))))
        XCTAssertFalse(SimpleFINPolicy.permits(try! XCTUnwrap(URL(string: "file:///etc/passwd"))))
        XCTAssertFalse(SimpleFINPolicy.permits(try! XCTUnwrap(URL(string: "http://127.0.0.1:8080"))))
    }

    func testAccessURLSplitsCredentialsOutOfTheAddress() throws {
        let raw = try XCTUnwrap(URL(string: "https://user123:pass456@bridge.simplefin.org/simplefin"))
        let access = try XCTUnwrap(SimpleFINAccess(accessURL: raw))
        XCTAssertEqual(access.url.absoluteString, "https://bridge.simplefin.org/simplefin")
        XCTAssertEqual(access.authorization, "Basic " + Data("user123:pass456".utf8).base64EncodedString())
        XCTAssertFalse(SimpleFINPolicy.redacted(raw).absoluteString.contains("pass456"))
    }

    func testAnAccessURLWithoutCredentialsIsRefused() throws {
        XCTAssertNil(SimpleFINAccess(accessURL: try XCTUnwrap(URL(string: "https://bridge.simplefin.org/simplefin"))))
        XCTAssertNil(SimpleFINAccess(accessURL: try XCTUnwrap(URL(string: "https://bridge.simplefin.org/simplefin") )).map { $0 })
    }

    // MARK: - Reading the payload

    private let payloadJSON = """
    {
      "errors": [],
      "connections": ["conn-1"],
      "accounts": [
        {
          "id": "ACT-9012",
          "name": "Everyday Checking",
          "currency": "USD",
          "balance": "1500.25",
          "balance-date": 1762300000,
          "org": {"name": "Example Bank", "domain": "example.com"},
          "transactions": [
            {"id": "TX-1", "posted": 1762261200, "amount": "-42.19", "description": "WHOLE FOODS #123", "payee": "Whole Foods Market", "memo": null, "pending": false},
            {"id": "TX-2", "posted": 1762174800, "amount": "2500.00", "description": "PAYROLL", "pending": false}
          ]
        }
      ]
    }
    """

    func testPayloadDecodesAccountsAndTransactions() throws {
        let payload = try JSONDecoder().decode(SimpleFINPayload.self, from: Data(payloadJSON.utf8))
        XCTAssertNil(payload.problem)
        XCTAssertEqual(payload.accounts.count, 1)
        XCTAssertEqual(payload.accounts[0].name, "Everyday Checking")
        XCTAssertEqual(payload.accounts[0].transactions.count, 2)
        XCTAssertEqual(payload.accounts[0].transactions[0].payee, "Whole Foods Market")
        XCTAssertEqual(payload.accounts[0].transactions[1].amount, "2500.00")
    }

    func testBridgeErrorsAreReportedWithoutDumpingTheBody() throws {
        let json = #"{"errors": ["Access denied by account holder"], "accounts": []}"#
        let payload = try JSONDecoder().decode(SimpleFINPayload.self, from: Data(json.utf8))
        XCTAssertEqual(payload.problem, "Access denied by account holder")
    }

    // MARK: - Statements go through the normal import path

    func testStatementBecomesOFXWithStableIdentifiers() throws {
        let payload = try JSONDecoder().decode(SimpleFINPayload.self, from: Data(payloadJSON.utf8))
        let account = payload.accounts[0]
        let text = SimpleFINStatement.ofx(account: account, transactions: account.transactions, startDate: "2026-09-01", endDate: "2026-11-08")
        XCTAssertTrue(text.contains("<ACCTID>ACT-9012"))
        XCTAssertTrue(text.contains("<FITID>TX-1"))
        XCTAssertTrue(text.contains("<TRNAMT>-42.19"))
        XCTAssertTrue(text.contains("<NAME>Whole Foods Market"))
        XCTAssertTrue(text.contains("<CURDEF>USD"))
        // Two transactions, each as its own STMTTRN block.
        XCTAssertEqual(text.components(separatedBy: "<STMTTRN>").count - 1, 2)
    }

    func testStatementIsARealImportTheEngineAccepts() throws {
        let payload = try JSONDecoder().decode(SimpleFINPayload.self, from: Data(payloadJSON.utf8))
        let account = payload.accounts[0]
        let text = SimpleFINStatement.ofx(account: account, transactions: account.transactions, startDate: "2026-09-01", endDate: "2026-11-08")
        let preview = try ImportEngine.previewOFX(
            text: text,
            fileName: SimpleFINStatement.fileName(account: account, startDate: "2026-09-01", endDate: "2026-11-08"),
            accountID: "a",
            environmentID: "env"
        )
        XCTAssertEqual(preview.rows.count, 2)
        XCTAssertEqual(preview.rows.map(\.sourceID).sorted(), ["institution:TX-1", "institution:TX-2"])
        let grocery = try XCTUnwrap(preview.rows.first { $0.sourceID == "institution:TX-1" })
        XCTAssertEqual(grocery.signedAmount, Decimal(string: "-42.19")!)
        XCTAssertEqual(grocery.merchant, "Whole Foods Market")
        let payroll = try XCTUnwrap(preview.rows.first { $0.sourceID == "institution:TX-2" })
        XCTAssertEqual(payroll.signedAmount, Decimal(string: "2500.00")!)
    }

    func testMerchantTextCannotBreakOutOfTheStatement() throws {
        let hostile = SimpleFINPayload.Account(
            id: "A&1", name: "Card", currency: "usd", balance: "0",
            org: nil,
            transactions: [.init(id: "T<1>", posted: 1762261200, amount: "-1.00", description: "x", payee: "AT&T <billing>\nnext", memo: nil, pending: nil)]
        )
        let text = SimpleFINStatement.ofx(account: hostile, transactions: hostile.transactions, startDate: "2026-09-01", endDate: "2026-11-08")
        XCTAssertTrue(text.contains("<NAME>AT&amp;T &lt;billing&gt; next"))
        XCTAssertEqual(text.components(separatedBy: "<STMTTRN>").count - 1, 1)
    }

    func testARepeatedSyncKeepsTheSameIdentity() throws {
        // The same transaction ID on two consecutive days must not look like two
        // purchases: stable FITIDs are what make the engine deduplicate.
        let payload = try JSONDecoder().decode(SimpleFINPayload.self, from: Data(payloadJSON.utf8))
        let account = payload.accounts[0]
        let first = SimpleFINStatement.ofx(account: account, transactions: account.transactions, startDate: "2026-09-01", endDate: "2026-11-08")
        let second = SimpleFINStatement.ofx(account: account, transactions: account.transactions, startDate: "2026-10-01", endDate: "2026-11-09")
        let ids = { (text: String) in text.components(separatedBy: "<FITID>").dropFirst().map { $0.components(separatedBy: "\n").first ?? "" } }
        XCTAssertEqual(ids(first), ids(second))
    }
}
