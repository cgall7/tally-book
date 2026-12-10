import XCTest
@testable import TallyBookApp

final class GitHubReleaseCheckTests: XCTestCase {
    func testComparesStableTagsNumerically() throws {
        func check(_ tag: String) throws -> GitHubReleaseCheck {
            let data = try JSONEncoder().encode(["tag_name": tag])
            return try GitHubReleaseCheck.evaluate(status: 200, data: data, installed: "1.2.9")
        }
        XCTAssertEqual(try check("v1.2.10").message, "Version 1.2.10 is available.")
        XCTAssertTrue(try check("1.10.0").showReleases)
        XCTAssertFalse(try check("1.2.9").showReleases)
        XCTAssertFalse(try check("1.1.0").showReleases)
        XCTAssertEqual(try check("preview").message, "Check the release notes to compare versions.")
    }

    func testMissingReleaseAndFailedRequests() throws {
        XCTAssertEqual(try GitHubReleaseCheck.evaluate(status: 404, data: Data(), installed: "1.0.1").message,
                       "No published release is available on GitHub.")
        for status in [200, 301, 403, 500] {
            XCTAssertThrowsError(try GitHubReleaseCheck.evaluate(status: status, data: Data(), installed: "1.0.1"))
        }
    }
}
