import XCTest
import FinanceCore
@testable import TallyBookApp

final class InboxExceptionTests: XCTestCase {
    func testConflictingProfileAndConnectionRequireChoice() {
        let file = URL(fileURLWithPath: "/fictional/checking.csv")
        var state = FinanceState()
        state.importProfiles = [.init(key: "test", accountID: "a", fileName: "Checking.csv")]
        XCTAssertEqual(InboxException.destinations(for: file, in: state), ["a"])
        state.connections = [.init(name: "Other account", accountID: "b", filePattern: "*.csv")]
        XCTAssertEqual(InboxException.destinations(for: file, in: state), ["a", "b"])
    }

    func testReviewUsesScannedBytesInOriginalVault() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
        defer { try? FileManager.default.removeItem(at: file) }
        let data = Data("date,description,amount\n2026-09-01,Fixture,-1\n".utf8)
        try data.write(to: file)
        let item = InboxException(environmentID: "a", file: file, reason: "Choose destination", accountID: nil,
                                  mapping: nil, fingerprint: ImportEngine.fingerprint(data))
        func preview(_ vault: String) throws -> ImportPreview {
            try ImportEngine.preview(url: file, accountID: "chosen", environmentID: vault)
        }
        XCTAssertNoThrow(try item.validate(preview("a")))
        XCTAssertThrowsError(try item.validate(preview("b")))
        try (data + Data("2026-09-02,Changed,-2\n".utf8)).write(to: file)
        XCTAssertThrowsError(try item.validate(preview("a")))
    }
}
