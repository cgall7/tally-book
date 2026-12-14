import XCTest
final class ImportUITests: XCTestCase {
    private func capture(_ name: String, _ app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    func testFirstAccountToPurchase() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "xyz.tallybook.mobile")
        app.launchArguments = ["--mobile-evidence", "--reset-evidence", "--empty-evidence"]
        app.launch()
        let start = app.buttons["Add your first account"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        capture("First account welcome", app)
        start.tap()
        let name = app.textFields["Account name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["import.destination"].exists)
        name.tap()
        name.typeText("Everyday")
        let balance = app.textFields["Starting balance (USD)"]
        balance.tap()
        balance.typeText("1,250.50")
        let submit = app.buttons["Add account"]
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists {
            // On SE the suggestions row extends 43 pt above the keyboard's reported frame.
            XCTAssertLessThanOrEqual(submit.frame.maxY, keyboard.frame.minY - 43)
            XCTAssertGreaterThanOrEqual(submit.frame.minY, app.navigationBars.firstMatch.frame.maxY)
        }
        XCTAssertTrue(submit.isHittable)
        capture("Account before saving", app)
        submit.tap()
        XCTAssertTrue(app.staticTexts["Everyday"].waitForExistence(timeout: 5))
        let savedBalance = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "1,250.50")).firstMatch
        XCTAssertTrue(savedBalance.waitForExistence(timeout: 5))
        let purchase = app.buttons["Add purchase"]
        XCTAssertTrue(purchase.waitForExistence(timeout: 5))
        capture("First account saved", app)
        purchase.tap()
        let amount = app.textFields["Amount (USD)"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        amount.tap()
        amount.typeText("12.30")
        let merchant = app.textFields["Merchant"]
        merchant.tap()
        merchant.typeText("Garden Table")
        app.buttons["Save"].tap()
        let entry = app.buttons["home.review"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertTrue(entry.label.contains("Garden Table"))
        XCTAssertTrue(entry.label.contains("12.30"))
        capture("First purchase", app)
        app.terminate()
        app.launchArguments = ["--mobile-evidence", "--empty-evidence"]
        app.launch()
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        XCTAssertTrue(entry.label.contains("Garden Table"))
    }

    func testHomeReviewAndDrillDown() {
        let app = XCUIApplication(bundleIdentifier: "xyz.tallybook.mobile")
        app.launchArguments = ["--mobile-evidence", "--reset-evidence", "--spending-evidence"]
        app.launch()
        let item = app.buttons["home.review"]
        XCTAssertTrue(item.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(item.isHittable)
        XCTAssertLessThan(item.frame.maxY, app.tabBars.firstMatch.frame.minY)
        let total = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "1,284.60")).firstMatch
        XCTAssertTrue(total.exists, app.debugDescription)
        capture("Home", app)
        item.tap()
        let save = app.buttons["Save"]
        guard save.waitForExistence(timeout: 5) else { return XCTFail(app.debugDescription) }
        XCTAssertFalse(save.isEnabled)
        let remember = app.switches["review.remember"]
        XCTAssertEqual(remember.value as? String, "0")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        app.buttons["review.category"].tap()
        app.buttons["Groceries"].tap()
        XCTAssertTrue(save.isEnabled)
        remember.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(remember.value as? String, "1")
        capture("Remember", app)
        save.tap()
        XCTAssertTrue(item.waitForNonExistence(timeout: 5))
        XCTAssertTrue(total.exists)
        let groceries = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "435.90")).firstMatch
        for _ in 0..<3 where !groceries.isHittable { app.swipeUp() }
        XCTAssertTrue(groceries.isHittable, app.debugDescription)
        groceries.tap()
        XCTAssertTrue(app.staticTexts["2 matches"].waitForExistence(timeout: 5), app.debugDescription)
        capture("Filtered", app)
        app.buttons["Clear filter"].tap()
        XCTAssertTrue(app.staticTexts["9 matches"].waitForExistence(timeout: 5))
        app.terminate()
        app.launchArguments = ["--mobile-evidence", "--spending-evidence"]
        app.launch()
        XCTAssertTrue(total.waitForExistence(timeout: 15))
        XCTAssertFalse(item.exists)
        XCTAssertTrue(app.staticTexts["All posted purchases categorized"].exists)
    }

    func testLargeTextLastCategory() {
        let app = XCUIApplication(bundleIdentifier: "xyz.tallybook.mobile")
        app.launchArguments = ["--mobile-evidence", "--reset-evidence", "--spending-evidence",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15))
        capture("Large Home", app)
        let last = app.buttons["slice.uncategorized"]
        let bottom = app.tabBars.firstMatch.frame.minY
        for _ in 0..<22 {
            if last.isHittable && last.frame.minY > 20 && last.frame.maxY < bottom { break }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.67))
                .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.30)))
        }
        XCTAssertTrue(last.isHittable, app.debugDescription)
        XCTAssertGreaterThan(last.frame.minY, 20)
        XCTAssertLessThan(last.frame.maxY, bottom)
        capture("Last category", app)
        last.tap()
        for _ in 0..<4 where !app.buttons["Clear filter"].isHittable { app.swipeUp() }
        XCTAssertTrue(app.buttons["Clear filter"].waitForExistence(timeout: 5))
    }

    func testStrictLocalAmounts() {
        let app = XCUIApplication(bundleIdentifier: "xyz.tallybook.mobile")
        app.launchArguments = ["--mobile-evidence", "--reset-evidence", "--amount-evidence", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.alerts.staticTexts["Amount checks passed"].waitForExistence(timeout: 20), app.debugDescription)
    }

    func testQuickPurchase() {
        let app = XCUIApplication(bundleIdentifier: "xyz.tallybook.mobile")
        app.launchArguments = ["--mobile-evidence", "--reset-evidence"]
        app.launch()
        let add = app.buttons["Add purchase"]
        XCTAssertTrue(add.waitForExistence(timeout: 15), app.debugDescription)
        add.tap()
        let amount = app.textFields["Amount (USD)"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        amount.tap()
        amount.typeText("1,250.50")
        let save = app.buttons["Save"]
        XCTAssertFalse(save.isEnabled)
        let merchant = app.textFields["Merchant"]
        merchant.tap()
        merchant.typeText("Garden Table")
        XCTAssertTrue(save.isEnabled)
        capture("Quick purchase", app)
        save.tap()
        let item = app.buttons["home.review"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(item.label.contains("Garden Table"))
        XCTAssertTrue(item.label.contains("1,250.50"))
        item.tap()
        app.buttons["review.category"].tap()
        app.buttons["Groceries"].tap()
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["slice.category-groceries"].waitForExistence(timeout: 5))
        app.terminate()
        app.launchArguments = ["--mobile-evidence"]
        app.launch()
        XCTAssertTrue(app.buttons["slice.category-groceries"].waitForExistence(timeout: 15))
        XCTAssertFalse(item.exists)
    }

    func testGroupedSpending() {
        let app = XCUIApplication(bundleIdentifier: "xyz.tallybook.mobile")
        app.launchArguments = ["--mobile-evidence", "--reset-evidence", "--spending-evidence", "--grouped-evidence"]
        app.launch()
        XCTAssertTrue(app.buttons["home.review"].waitForExistence(timeout: 20))
        capture("Grouped Home", app)
        let group = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "3 more")).firstMatch
        for _ in 0..<4 where !group.isHittable { app.swipeUp() }
        guard group.isHittable else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(group.label.contains("177.30"))
        XCTAssertFalse(app.buttons["slice.category-transport"].exists)
        capture("Grouped legend", app)
        group.tap()
        let transport = app.buttons["slice.category-transport"]
        for _ in 0..<3 where !transport.isHittable { app.swipeUp() }
        XCTAssertTrue(transport.isHittable, app.debugDescription)
        capture("Expanded legend", app)
        transport.tap()
        XCTAssertTrue(app.staticTexts["1 match"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "City Bus")).firstMatch.exists)
    }

    func testStartWithEmptyLedger() {
        let app = XCUIApplication(bundleIdentifier: "xyz.tallybook.mobile")
        app.launchArguments = ["--mobile-evidence", "--reset-evidence", "--empty-evidence"]
        app.launch()
        let add = app.buttons["Add your first account"]
        XCTAssertTrue(add.waitForExistence(timeout: 15))
        add.tap()
        XCTAssertTrue(app.textFields["Account name"].waitForExistence(timeout: 5), app.debugDescription)
    }

    func testOpeningBalanceCalendar() {
        let app = XCUIApplication(bundleIdentifier: "xyz.tallybook.mobile")
        app.launchArguments = ["--mobile-evidence", "--reset-evidence", "--screen-accounts"]
        app.launch()
        let picker = app.buttons["account.balance-date"]
        XCTAssertTrue(picker.waitForExistence(timeout: 15), app.debugDescription)
        let initial = XCTAttachment(screenshot: app.screenshot())
        initial.name = "Opening balance"
        initial.lifetime = .keepAlways
        add(initial)
        XCTAssertLessThan(picker.frame.height, 92)
        let clock = Calendar(identifier: .gregorian)
        let now = Date()
        let day = clock.component(.day, from: now) == 1 ? 2 : 1
        var components = clock.dateComponents([.year, .month], from: now)
        components.day = day
        let date = clock.date(from: components)!
        let label = date.formatted(.dateTime.weekday(.wide).month(.wide).day())
        let reset = app.buttons["account.today"]
        func choose() {
            picker.tap()
            let choice = app.buttons[label]
            XCTAssertTrue(choice.waitForExistence(timeout: 5), app.debugDescription)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "Balance calendar"
            shot.lifetime = .keepAlways
            add(shot)
            choice.tap()
            XCTAssertTrue(choice.waitForNonExistence(timeout: 4))
            XCTAssertEqual(picker.value as? String, date.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
        }
        choose()
        picker.tap()
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        reset.tap()
        XCTAssertTrue(reset.waitForNonExistence(timeout: 4))
        choose()
        let name = app.textFields["Account name"]
        name.tap()
        name.typeText("Holiday fund")
        let amount = app.textFields["Starting balance (USD)"]
        amount.tap()
        amount.typeText("1,250.50")
        app.buttons["Add account"].tap()
        let shown = date.formatted(.dateTime.month(.abbreviated).day().year())
        let balance = app.staticTexts["Starting balance · \(shown) · \(Decimal(1250.5).formatted(.currency(code: "USD")))"]
        for _ in 0..<3 where !balance.exists { app.swipeDown() }
        XCTAssertTrue(balance.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(picker.value as? String, now.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
    }

    func testCalendarCancelWithAccessibilityText() {
        let app = XCUIApplication(bundleIdentifier: "xyz.tallybook.mobile")
        app.launchArguments = ["--mobile-evidence", "--reset-evidence", "--screen-accounts",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15))
        let picker = app.buttons["account.balance-date"]
        for _ in 0..<5 where !picker.isHittable { app.swipeUp() }
        XCTAssertTrue(picker.isHittable)
        let before = picker.value as? String
        picker.tap()
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        XCTAssertTrue(cancel.isHittable)
        XCTAssertTrue(app.buttons["account.today"].isHittable)
        XCTAssertTrue(app.buttons["DatePicker.NextMonth"].isHittable)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Large text balance calendar"
        shot.lifetime = .keepAlways
        add(shot)
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        XCTAssertNotNil(before)
        XCTAssertEqual(before, picker.value as? String)
    }

    func testCompanionPersistsIndependentlyAfterWrongSource() {
        let app = XCUIApplication(bundleIdentifier: "xyz.tallybook.mobile")
        app.launchArguments = ["--mobile-evidence", "--reset-evidence", "--companion-evidence"]
        app.launch()
        XCTAssertTrue(app.buttons["More"].waitForExistence(timeout: 15))
        app.buttons["More"].tap()
        app.buttons["Backups"].tap()
        let source = app.staticTexts["Source device: Fixture Mac"]
        for _ in 0..<4 where !source.isHittable { app.swipeUp() }
        XCTAssertTrue(source.exists, app.debugDescription)
        let environment = app.staticTexts["Environment: fictional-mac"]
        for _ in 0..<8 where !environment.exists { app.swipeUp() }
        XCTAssertTrue(environment.exists, app.debugDescription)
        let viewer = app.buttons["View backup"]
        for _ in 0..<5 where !viewer.isHittable { app.swipeUp() }
        XCTAssertTrue(viewer.isHittable)
        viewer.tap()
        XCTAssertTrue(app.staticTexts["Mac backup · Read only"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["Remove saved copy"].exists)
        XCTAssertFalse(app.buttons["Recover into empty phone ledger"].exists)
        capture("Read only", app)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["View backup"].waitForExistence(timeout: 5))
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
            let browse = app.buttons["Browse"].firstMatch
            let back = app.buttons.matching(identifier: "BackButton").allElementsBoundByIndex.first { $0.isHittable }
            if browse.isHittable && !browse.isSelected { browse.tap() }
            else if let back { back.tap() }
            else if app.buttons["Browse"].firstMatch.waitForExistence(timeout: 5) { app.buttons["Browse"].firstMatch.tap() }
        }
        XCTAssertTrue(location.waitForExistence(timeout: 5), app.debugDescription)
        location.tap()
        let folder = app.staticTexts.matching(NSPredicate(format: "label IN %@", ["Tally Book", "TallyBook"])).firstMatch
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
