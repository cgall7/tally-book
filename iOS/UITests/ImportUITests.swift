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
        let purchase = app.buttons["accounts.purchase"]
        let statement = app.buttons["accounts.import"]
        XCTAssertTrue(purchase.waitForExistence(timeout: 5))
        XCTAssertTrue(statement.waitForExistence(timeout: 5))
        XCTAssertFalse(name.exists)
        XCTAssertFalse(app.buttons["import.destination"].exists)
        for action in [purchase, statement] {
            XCTAssertTrue(action.isHittable)
            XCTAssertTrue(action.isEnabled)
            XCTAssertGreaterThanOrEqual(action.frame.height, 44)
            XCTAssertLessThan(action.frame.maxY, app.tabBars.firstMatch.frame.minY)
            XCTAssertGreaterThan(action.frame.minY, app.navigationBars.firstMatch.frame.maxY)
        }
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
        let grocery = app.buttons["choice.groceries"]
        XCTAssertTrue(grocery.waitForExistence(timeout: 5))
        XCTAssertFalse(save.exists)
        let remember = app.switches["review.remember"]
        XCTAssertFalse(remember.exists)
        capture("Category choices", app)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        grocery.tap()
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertEqual(remember.value as? String, "0")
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
        let firstMatch = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Millstone Market")).firstMatch
        XCTAssertTrue(firstMatch.isHittable)
        XCTAssertLessThanOrEqual(firstMatch.frame.maxY, app.tabBars.firstMatch.frame.minY)
        XCTAssertTrue(app.staticTexts["transactions.total"].label.contains("435.90"))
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
        app.buttons["choice.groceries"].tap()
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
        let another = app.buttons["Add another account"]
        XCTAssertTrue(another.waitForExistence(timeout: 15))
        another.tap()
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
        let destination = app.buttons["import.destination"]
        XCTAssertTrue(destination.waitForExistence(timeout: 5), app.debugDescription)
        capture("Selected account after saving", app)
        XCTAssertEqual(destination.value as? String, "Holiday fund", destination.debugDescription)
        destination.tap()
        app.buttons["Fictional checking"].tap()
        XCTAssertEqual(destination.value as? String, "Fictional checking", destination.debugDescription)
        capture("Switched destination", app)
        let shown = date.formatted(.dateTime.month(.abbreviated).day().year())
        let balance = app.staticTexts["Starting balance · \(shown)"]
        for _ in 0..<3 where !balance.isHittable { app.swipeUp() }
        XCTAssertTrue(balance.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts[Decimal(1250.5).formatted(.currency(code: "USD"))].exists)
        for _ in 0..<3 where !another.isHittable { app.swipeUp() }
        another.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertEqual(picker.value as? String, now.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
    }

    func testCalendarCancelWithAccessibilityText() {
        let app = XCUIApplication(bundleIdentifier: "xyz.tallybook.mobile")
        app.launchArguments = ["--mobile-evidence", "--reset-evidence", "--screen-accounts",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15))
        let another = app.buttons["Add another account"]
        for _ in 0..<8 where !another.isHittable { app.swipeUp() }
        XCTAssertTrue(another.isHittable)
        another.tap()
        let picker = app.buttons["account.balance-date"]
        let bottom = app.tabBars.firstMatch.frame.minY
        let top = app.navigationBars.firstMatch.frame.maxY
        for _ in 0..<10 {
            if picker.exists && picker.isHittable && picker.frame.minY >= top && picker.frame.maxY < bottom { break }
            let upward = !picker.exists || picker.frame.maxY >= bottom
            let origin = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: upward ? 0.63 : 0.40))
            origin.press(forDuration: 0.08, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: upward ? 0.42 : 0.61)))
        }
        capture("Before opening accessible calendar", app)
        XCTAssertTrue(picker.isHittable)
        XCTAssertGreaterThanOrEqual(picker.frame.minY, top)
        XCTAssertLessThan(picker.frame.maxY, bottom)
        let before = picker.value as? String
        picker.tap()
        let cancel = app.buttons["account.calendar-cancel"]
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
        let statement = app.buttons["accounts.import"]
        XCTAssertTrue(statement.waitForExistence(timeout: 5))
        XCTAssertTrue(statement.isEnabled)
        XCTAssertFalse(app.buttons["import.destination"].exists)
        statement.tap()
        XCTAssertTrue(app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 10)); app.buttons["Cancel"].firstMatch.tap()
        XCTAssertFalse(app.alerts.firstMatch.exists)
        func pickFile() {
        statement.tap()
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
        XCTAssertTrue(app.staticTexts["Fictional checking"].exists)
        capture(format + " review destination", app)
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
    func testCSVSettingsRequireReview() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "xyz.tallybook.mobile")
        app.launchArguments = ["--mobile-evidence", "--screen-review", "--reset-evidence"]
        app.launch()
        let settings = app.buttons["import.settings"]
        let submit = app.buttons["Import 1 transaction"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Fictional checking"].isHittable)
        XCTAssertTrue(submit.isEnabled)
        let row = app.switches.matching(NSPredicate(format: "identifier BEGINSWITH %@", "import.include.")).firstMatch
        XCTAssertTrue(row.label.contains("Oct 1, 2026"))
        XCTAssertTrue(row.label.contains("12.50"))
        XCTAssertLessThan(row.frame.maxY, submit.frame.minY)
        settings.tap()
        let apply = app.buttons["Apply mapping and review"]
        XCTAssertTrue(app.textFields["Date column"].waitForExistence(timeout: 5))
        XCTAssertFalse(submit.exists)
        capture("CSV column settings", app)
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Date order")).firstMatch.tap()
        app.buttons["Day first · 31/12/2026"].tap()
        apply.tap()
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("Jan 10, 2026"), row.label)
        XCTAssertTrue(app.staticTexts["Fictional checking"].exists)
        capture("Revised date for review", app)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 5))
    }

    func testFlaggedEntryNeedsExplicitExclusion() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "xyz.tallybook.mobile")
        app.launchArguments = ["--mobile-evidence", "--screen-review", "--reset-evidence", "--invalid-row-evidence"]
        app.launch()
        let blocked = app.buttons["Import 2 transactions"]
        XCTAssertTrue(blocked.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(blocked.isEnabled)
        let invalid = app.switches.matching(NSPredicate(format: "label CONTAINS %@", "Invalid row")).firstMatch
        for _ in 0..<4 where !invalid.exists || invalid.frame.maxY >= blocked.frame.minY - 15 { app.swipeUp() }
        XCTAssertTrue(invalid.isHittable)
        capture("Invalid entry", app)
        invalid.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let save = app.buttons["Import 1 transaction"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue(save.isEnabled)
        XCTAssertFalse(invalid.isEnabled)
        save.tap()
        XCTAssertTrue(app.alerts.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "2 transactions")).firstMatch.waitForExistence(timeout: 6))
    }

    private func exercise(size: String) {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "xyz.tallybook.mobile")
        app.launchArguments = ["--mobile-evidence", "--screen-review", "--reset-evidence", "-UIPreferredContentSizeCategoryName", size]
        app.launch()
        let toggle = app.switches.matching(NSPredicate(format: "identifier BEGINSWITH %@", "import.include.")).firstMatch
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 15))
        let submit = app.buttons["Import 1 transaction"]
        let list = app.collectionViews.firstMatch
        let isLarge = size.contains("Accessibility")
        if !isLarge {
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            XCTAssertLessThan(toggle.frame.maxY, submit.frame.minY - 8)
        }
        let control = toggle.switches.firstMatch
        for _ in 0..<9 {
            if control.exists && control.frame.maxY < submit.frame.minY - 10 && control.isHittable { break }
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.57)).press(forDuration: 0.1, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.36)))
        }
        XCTAssertTrue(control.isHittable, app.debugDescription)
        XCTAssertLessThan(control.frame.maxY, submit.frame.minY - 8)
        XCTAssertGreaterThan(control.frame.minY, app.navigationBars["Review import"].frame.maxY)
        capture(isLarge ? "Accessible review" : "Review before import", app)
        control.tap()
        XCTAssertTrue(app.buttons["Import 0 transactions"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["Import 0 transactions"].isEnabled)
        control.tap()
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

extension ImportUITests {
    private func openSpending(_ extra: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "xyz.tallybook.mobile")
        app.launchArguments = ["--mobile-evidence", "--reset-evidence", "--spending-evidence", extra]
        app.launch()
        XCTAssertTrue(app.buttons["home.review"].waitForExistence(timeout: 20))
        return app
    }

    private func reveal(_ control: XCUIElement, in app: XCUIApplication, down: Bool = false) {
        for _ in 0..<8 {
            if control.exists && control.isHittable { return }
            if down { app.swipeDown() } else { app.swipeUp() }
        }
        XCTAssertTrue(control.isHittable, app.debugDescription)
    }

    func testMatchedComparisonAndBothPeriods() {
        let app = openSpending("--matched-evidence")
        let compare = app.buttons["home.comparison"]
        XCTAssertTrue(compare.label.contains("143.00 less"))
        capture("Paired periods", app)
        for (id, value, merchant) in [("prior", "296.40", "Park Café"), ("current", "196.40", "Oak Street Café")] {
            compare.tap()
            let detail = app.buttons["compare.dining." + id]
            XCTAssertTrue(detail.waitForExistence(timeout: 5))
            XCTAssertTrue(detail.label.contains(value))
            capture("Change by category " + id, app)
            detail.tap()
            XCTAssertTrue(app.staticTexts["1 match"].waitForExistence(timeout: 6))
            XCTAssertTrue(app.staticTexts["transactions.total"].label.contains(value))
            XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", merchant)).firstMatch.exists)
            capture("Transactions " + id, app)
            app.tabBars.buttons["Home"].tap()
        }
    }

    func testEverydayBudgetPersistsAndUndoRestoresReview() {
        let app = openSpending("--matched-evidence")
        let review = app.buttons["home.review"]
        let target = app.buttons["home.target"]
        review.tap()
        app.buttons["choice.groceries"].tap()
        app.buttons["Save"].tap()
        let undo = app.buttons["checkin.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        review.tap()
        app.buttons["choice.groceries"].tap()
        app.buttons["Save"].tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        reveal(target, in: app)
        target.tap()
        let field = app.textFields["budget.amount"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("1000")
        app.buttons["Choose categories"].tap()
        for category in ["groceries", "dining", "shopping"] {
            let choice = app.buttons["choice." + category]
            reveal(choice, in: app)
            choice.tap()
        }
        let save = app.buttons["Save target"]
        XCTAssertTrue(save.isHittable)
        XCTAssertTrue(save.isEnabled)
        capture("Budget selection", app)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        reveal(target, in: app, down: true)
        XCTAssertTrue(target.label.contains("240.40"), target.label)
        XCTAssertTrue(target.label.contains("759.60"), target.label)
        capture("Budget remainder", app)
        app.terminate()
        app.launchArguments = ["--mobile-evidence", "--spending-evidence"]
        app.launch()
        XCTAssertTrue(target.waitForExistence(timeout: 15))
        XCTAssertTrue(target.label.contains("240.40"))
        XCTAssertFalse(undo.exists)
        XCTAssertFalse(review.exists)
        target.tap()
        let remove = app.buttons["Remove this month’s target"]
        reveal(remove, in: app)
        remove.tap()
        app.buttons["Remove target"].tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertFalse(target.label.contains("240.40"))
        undo.tap()
        XCTAssertTrue(target.label.contains("240.40"))
    }

    func testPhoneStatementRequiresClosingBalanceAndExplicitConfirmation() {
        let app = openSpending("--partial-evidence")
        let gap = app.buttons["home.coverage"]
        XCTAssertTrue(gap.label.contains("Credit card"))
        XCTAssertFalse(app.buttons["home.comparison"].exists)
        capture("Account gap", app)
        gap.tap()
        let check = app.buttons["check.card"]
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        capture("Account evidence", app)
        check.tap()
        let field = app.textFields["check.amount"]
        let match = app.buttons["Match statement"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("1")
        let review = app.buttons["Review balance"]
        XCTAssertTrue(review.waitForExistence(timeout: 4))
        if app.keyboards.firstMatch.exists {
            XCTAssertLessThanOrEqual(review.frame.maxY, app.keyboards.firstMatch.frame.minY - 43)
        }
        capture("Statement while typing", app)
        review.tap()
        XCTAssertTrue(match.waitForExistence(timeout: 5))
        XCTAssertFalse(match.isEnabled)
        field.tap()
        field.typeText(XCUIKeyboardKey.delete.rawValue + "0")
        review.tap()
        XCTAssertTrue(match.waitForExistence(timeout: 5))
        XCTAssertFalse(match.isEnabled)
        let confirm = app.switches["check.confirm"]
        reveal(confirm, in: app)
        confirm.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertTrue(match.isEnabled)
        capture("Confirm statement", app)
        match.tap()
        XCTAssertTrue(app.buttons["home.comparison"].waitForExistence(timeout: 5))
        app.buttons["checkin.undo"].tap()
        XCTAssertTrue(gap.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["home.comparison"].exists)
    }

    func testFilteredSplitAndRefundAmounts() {
        let app = openSpending("--split-evidence")
        let groceries = app.buttons["slice.category-groceries"]
        reveal(groceries, in: app)
        groceries.tap()
        let amount = app.staticTexts["transactions.total"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertTrue(amount.label.contains("396.50"))
        let split = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Whole purchase")).firstMatch
        XCTAssertTrue(split.exists, app.debugDescription)
        XCTAssertTrue(split.label.contains("21.30") && split.label.contains("9.30"))
        capture("Split detail", app)
        app.tabBars.buttons["Home"].tap()
        let shopping = app.buttons["slice.category-shopping"]
        reveal(shopping, in: app)
        shopping.tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertTrue(amount.label.contains("127.30"))
        capture("Refund detail", app)
    }
}
