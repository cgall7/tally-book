import XCTest
final class ImportUITests: XCTestCase {
    func testCompanionPersistsIndependentlyAfterWrongSource() {
        let app = XCUIApplication(bundleIdentifier: "xyz.tallybook.mobile")
        app.launchArguments = ["--mobile-evidence", "--reset-evidence", "--companion-evidence"]
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 15))
        app.buttons["Settings"].tap()
        let source = app.staticTexts["Source device: Fixture Mac"]
        for _ in 0..<4 where !source.isHittable { app.swipeUp() }
        XCTAssertTrue(source.exists, app.debugDescription)
        let environment = app.staticTexts["Environment: fictional-mac"]
        for _ in 0..<8 where !environment.exists { app.swipeUp() }
        XCTAssertTrue(environment.exists, app.debugDescription)
    }

    func testDefaultScrollSelectCancelAndCommit() { exercise(size: "UICTContentSizeCategoryL") }
    func testAccessibilityScrollSelectCancelAndCommit() { exercise(size: "UICTContentSizeCategoryAccessibilityXXXL") }
    func testFilesCSV() { files(format: "CSV") }
    func testFilesOFX() { files(format: "OFX") }
    func testFilesQFX() { files(format: "QFX") }
    func testPendingReceiptBackgroundReturn() {
        let app = XCUIApplication(bundleIdentifier: "xyz.tallybook.mobile")
        app.launchArguments = ["--mobile-evidence", "--reset-evidence", "--screen-review"]
        app.launch()
        XCTAssertTrue(app.buttons["Import 1 transaction"].waitForExistence(timeout: 15))
        app.buttons["Import 1 transaction"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["Unlock"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.alerts.firstMatch.exists, app.debugDescription)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Ledger contains")).firstMatch.exists)
    }
    private func files(format: String) {
        let app = XCUIApplication(bundleIdentifier: "xyz.tallybook.mobile")
        app.launchArguments = ["--mobile-evidence", "--reset-evidence", "--screen-accounts", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15))
        let destination = app.buttons["import.destination"]
        for _ in 0..<10 { if destination.exists && destination.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(destination.exists, app.debugDescription)
        destination.tap(); app.buttons["Fictional checking"].tap()
        app.buttons["Choose CSV / OFX / QFX"].tap()
        XCTAssertTrue(app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 10)); app.buttons["Cancel"].firstMatch.tap()
        XCTAssertFalse(app.alerts.firstMatch.exists)
        func pickFile() {
        app.buttons["Choose CSV / OFX / QFX"].tap()
        let location = app.cells["DOC.sidebar.item.On My iPhone"]
        for _ in 0..<4 {
            if location.exists { break }
            if app.buttons["BackButton"].exists { app.buttons["BackButton"].tap() }
            else if app.buttons["Browse"].firstMatch.waitForExistence(timeout: 5) { app.buttons["Browse"].firstMatch.tap() }
        }
        XCTAssertTrue(location.waitForExistence(timeout: 5), app.debugDescription)
        location.tap()
        let folder = app.staticTexts["TallyBook"].firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 10), app.debugDescription); folder.tap()
        let file = app.cells.matching(NSPredicate(format: "label CONTAINS %@", format + "_SAMPLE")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 10), app.debugDescription); file.tap()
        if app.buttons["Open"].exists { app.buttons["Open"].tap() }
        }
        pickFile()
        XCTAssertTrue(app.buttons["Import 1 transaction"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Import 1 transaction"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.alerts.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Import saved.")).firstMatch.exists, app.debugDescription)
        app.alerts.buttons["OK"].tap()
        pickFile()
        XCTAssertTrue(app.buttons["Import 0 transactions"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["Import 0 transactions"].isEnabled)
        app.buttons["Cancel"].tap()
        app.terminate(); app.launchArguments = ["--mobile-evidence", "--screen-transactions"]; app.launch()
        XCTAssertTrue(app.staticTexts["2 matches"].waitForExistence(timeout: 10), app.debugDescription)
    }
    private func exercise(size: String) {
        let app = XCUIApplication(bundleIdentifier: "xyz.tallybook.mobile")
        app.launchArguments = ["--mobile-evidence", "--screen-review", "--reset-evidence", "-UIPreferredContentSizeCategoryName", size]
        app.launch()
        let toggle = app.switches.matching(NSPredicate(format: "identifier BEGINSWITH %@", "import.include.")).firstMatch
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 15))
        for _ in 0..<10 {
            if toggle.exists && toggle.frame.maxY < app.buttons["Import 1 transaction"].frame.minY - 25 { break }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)))
        }
        XCTAssertLessThan(toggle.frame.maxY, app.buttons["Import 1 transaction"].frame.minY - 25)
        XCTAssertTrue(toggle.isHittable)
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.lifetime = .keepAlways; add(attachment)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Import 0 transactions"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["Import 0 transactions"].isEnabled)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Import 1 transaction"].isEnabled)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 5))
        app.terminate(); app.launchArguments = ["--mobile-evidence", "--screen-review"]; app.launch()
        XCTAssertTrue(app.buttons["Import 1 transaction"].waitForExistence(timeout: 10))
        app.buttons["Import 1 transaction"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.alerts.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Import saved.")).firstMatch.exists, app.debugDescription)
    }
}
