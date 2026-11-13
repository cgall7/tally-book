import XCTest
@testable import FinanceCore

final class EgressLedgerTests: XCTestCase {
    private func record(_ index: Int, destination: String = "127.0.0.1:8080") -> EgressRecord {
        EgressRecord(
            id: "r\(index)",
            date: "2026-11-08T10:00:\(String(format: "%02d", index % 60))Z",
            destination: destination,
            provider: "Maple",
            model: "gpt-oss-120b",
            question: "Question \(index)",
            request: "REQUEST \(index)",
            response: "RESPONSE \(index)",
            requestBytes: 100
        )
    }

    func testRetentionKeepsTheNewestRecords() {
        var records: [EgressRecord] = []
        for index in 0...EgressLedger.maximumRecords { records = EgressLedger.appending(record(index), to: records) }
        XCTAssertEqual(records.count, EgressLedger.maximumRecords)
        XCTAssertEqual(records.last?.id, "r\(EgressLedger.maximumRecords)")
        XCTAssertEqual(records.first?.id, "r1")
    }

    func testBodiesArePrunedOldestFirstAndSummariesStay() {
        var records: [EgressRecord] = []
        let total = EgressLedger.maximumBodies + 5
        for index in 0..<total { records = EgressLedger.appending(record(index), to: records) }
        XCTAssertEqual(records.count, total)
        // The five oldest lost their text.
        XCTAssertTrue(records[0].bodyPruned)
        XCTAssertTrue(records[4].bodyPruned)
        XCTAssertEqual(records[0].question, "Question 0")
        XCTAssertEqual(records[0].requestBytes, 100)
        // The newest bodies are intact.
        XCTAssertFalse(records[5].bodyPruned)
        XCTAssertEqual(records.last?.response, "RESPONSE \(total - 1)")
    }

    func testSummaryCountsDistinctDestinations() {
        var records: [EgressRecord] = []
        records = EgressLedger.appending(record(0), to: records)
        records = EgressLedger.appending(record(1), to: records)
        records = EgressLedger.appending(record(2, destination: "localhost:1234"), to: records)
        let summary = EgressLedger.summary(records)
        XCTAssertEqual(summary.destinations, ["127.0.0.1:8080", "localhost:1234"])
        XCTAssertEqual(summary.requestCount, 3)
        XCTAssertEqual(summary.bytes, 300)
        XCTAssertEqual(summary.lastDate, "2026-11-08T10:00:02Z")
    }

    func testEmptyLedgerSummarisesToNothing() {
        let summary = EgressLedger.summary([])
        XCTAssertTrue(summary.destinations.isEmpty)
        XCTAssertEqual(summary.requestCount, 0)
        XCTAssertEqual(summary.bytes, 0)
        XCTAssertNil(summary.lastDate)
    }

    func testSensitiveNumberRunsCountLongDigitSequences() {
        XCTAssertEqual(EgressLedger.sensitiveNumberRuns(in: "No numbers here"), 0)
        XCTAssertEqual(EgressLedger.sensitiveNumberRuns(in: "1234-5678-9012-3456"), 1)
        XCTAssertEqual(EgressLedger.sensitiveNumberRuns(in: "4111 1111 1111 1111"), 1)
        XCTAssertEqual(EgressLedger.sensitiveNumberRuns(in: "opened 2026-11-08 for 1,234.56"), 0)
        XCTAssertEqual(EgressLedger.sensitiveNumberRuns(in: "card 4111111111111111 charged"), 1)
        XCTAssertEqual(EgressLedger.sensitiveNumberRuns(in: "12345678901 short"), 0)
        XCTAssertEqual(EgressLedger.sensitiveNumberRuns(in: "one 111111111111 and two 222222222222"), 2)
    }

    func testLedgerSurvivesAVaultRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tallybook-egress-tests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("vault.sqlite")
        let key = Data(repeating: 41, count: 32)
        var store: VaultStore? = try VaultStore(url: url, environmentID: "egress-env", key: key, initial: FinanceState())
        let saved = try store!.appendEgress(record(0))
        XCTAssertEqual(saved.count, 1)
        // Not a change: the ledger never enters history or undo.
        XCTAssertTrue(store!.document.history.isEmpty)
        XCTAssertEqual(store!.document.revision, 0)
        store = nil
        let reopened = try VaultStore(url: url, environmentID: "egress-env", key: key)
        XCTAssertEqual(reopened.document.egress.map(\.id), ["r0"])
    }
}
