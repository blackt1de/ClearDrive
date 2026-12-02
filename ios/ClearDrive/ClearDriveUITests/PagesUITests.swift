//
//  PagesUITests.swift
//  ClearDriveUITests
//
//  The quieter pages by touch, on made-up data. Nothing reaches a server, an adapter or a camera.
//

import XCTest

final class PagesUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
    }

    @MainActor
    private func launch(_ page: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-formsFixture", page] + extra
        app.launch()
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// Read with an O in it: asked about, changed by a touch, then usable.
    @MainActor
    func testAMisreadVINIsAskedAboutAndChanged() {
        let app = launch("vin-ask")
        let change = app.buttons["vin.change"]
        XCTAssertTrue(change.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["vin.use"].exists, "it cannot be used as read")
        XCTAssertTrue(app.staticTexts["Is this the number 0?"].exists)
        sleep(1)
        change.tap()
        XCTAssertTrue(app.buttons["vin.use"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "vin.read").label.contains("KP042788"))
    }

    /// A check digit that does not match is never taken without a yes.
    @MainActor
    func testAMismatchNeedsAYes() {
        let app = launch("vin-mismatch")
        let anyway = app.buttons["vin.anyway"]
        XCTAssertTrue(anyway.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["vin.use"].exists)
        sleep(1)
        if !anyway.isHittable { app.swipeUp() }
        anyway.tap()
        XCTAssertTrue(app.buttons["vin.use"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testAVINIsTypedAndUsed() {
        let app = launch("vin-typed")
        XCTAssertTrue(app.buttons["vin.way.camera"].waitForExistence(timeout: 20))
        sleep(2)
        let intro = app.buttons["Continue"]
        if intro.exists { intro.tap(); sleep(1) }
        app.textFields["vin.field"].typeText("1M8GDM9AXKP042788")
        let use = app.buttons["vin.use"]
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["The check digit matches"].exists)
        sleep(1)
        use.tap()
        XCTAssertTrue(use.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testALogbookEntryIsAddedChangedAndDeleted() {
        let app = launch("logbook-empty")
        let add = app.buttons["logbook.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 20))
        sleep(1)
        add.tap()
        let amount = app.textFields["logbook.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        sleep(1)
        app.buttons["Expense"].tap()
        app.buttons["logbook.save"].tap()
        XCTAssertTrue(app.staticTexts["Problem: Write the amount you spent."].waitForExistence(timeout: 3))
        amount.tap()
        amount.typeText("12.50")
        app.buttons["keyboard.done"].tap()
        sleep(1)
        app.buttons["logbook.save"].tap()
        let spent = element(app, "logbook.spent")
        XCTAssertTrue(spent.waitForExistence(timeout: 5))
        XCTAssertTrue(spent.label.contains("$12.50"), spent.label)
        sleep(1)
        let entry = app.buttons["logbook.entry"].firstMatch
        entry.tap()
        let delete = app.buttons["logbook.delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        sleep(1)
        delete.tap()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Add the first entry"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testARecallOpensToWhatItCanCauseAndTheFix() {
        let app = launch("recalls-list")
        let row = app.buttons["recalls.row"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        sleep(1)
        XCTAssertEqual(row.value as? String, "Collapsed")
        row.tap()
        XCTAssertEqual(row.value as? String, "Expanded")
        let cause = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'could leak'")).firstMatch
        XCTAssertTrue(cause.waitForExistence(timeout: 3))
        sleep(1)
        XCTAssertTrue(cause.isHittable)
        row.tap()
        XCTAssertEqual(row.value as? String, "Collapsed")
    }

    @MainActor
    func testTheMileageRulerMovesTheNumber() {
        let app = launch("mileage")
        let field = app.textFields["mileage.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        sleep(1)
        let before = field.value as? String
        let from = field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 60, dy: 60))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: -120, dy: 0)))
        sleep(1)
        let after = field.value as? String
        XCTAssertNotEqual(before, after)
        XCTAssertGreaterThan(Int(after ?? "") ?? 0, Int(before ?? "") ?? 0)
        XCTAssertTrue(app.buttons["Save mileage"].isEnabled)
    }

    @MainActor
    func testPagesGrowFromTheirRowsAndComeBack() {
        let app = launch("pages")
        for (row, title) in [("Logbook", "Spent in"), ("Help", "Adapter"), ("Privacy", "Pictures stay"), ("About", "Reads your car")] {
            let button = app.buttons[row].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 20), row)
            sleep(1)
            button.tap()
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch.waitForExistence(timeout: 5), title)
            sleep(1)
            app.buttons["page.back"].tap()
        }
        XCTAssertTrue(app.buttons["Recalls"].waitForExistence(timeout: 5))
    }

    /// On the app's own root: search, then compare two scans, all by touch.
    @MainActor
    func testHistoryIsSearchedAndComparedByTouch() {
        let app = XCUIApplication()
        app.launchArguments = ["-app", "history"]
        app.launch()
        let search = app.textFields["history.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        sleep(1)
        let all = app.buttons.matching(identifier: "history.row").count
        search.tap()
        search.typeText("P0171")
        sleep(1)
        let found = app.buttons.matching(identifier: "history.row").count
        XCTAssertGreaterThan(found, 0)
        XCTAssertLessThan(found, all)
        app.buttons["Clear the search"].tap()
        app.keyboards.buttons["Search"].firstMatch.tap()
        sleep(1)
        app.buttons["Filter"].tap()
        app.buttons["Compare two scans"].tap()
        XCTAssertTrue(app.staticTexts["Choose two scans of one car."].waitForExistence(timeout: 5))
        let a4 = app.buttons.matching(NSPredicate(format: "identifier == 'history.row' AND label CONTAINS 'A4'"))
        a4.element(boundBy: 0).tap()
        a4.element(boundBy: 1).tap()
        XCTAssertTrue(app.staticTexts["Compare two scans"].waitForExistence(timeout: 8))
        sleep(2)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5))
    }

    @MainActor
    private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// With no connection a legal page is a page like the others, and it can be closed and asked again.
    @MainActor
    func testALegalPageWithNoConnection() {
        let app = launch("legal-offline")
        let close = app.buttons["page.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Privacy Policy"].exists)
        XCTAssertTrue(app.staticTexts["You are offline"].exists)
        XCTAssertGreaterThanOrEqual(close.frame.height, 44)
        let again = app.buttons["legal.again"]
        XCTAssertTrue(again.isHittable)
        sleep(1)
        again.tap()
        XCTAssertTrue(app.staticTexts["You are offline"].waitForExistence(timeout: 5))
        shoot("legal offline")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
    }

    /// The rows that leave the app's own pages say so; every switch can be hit; contact says inline
    /// what it did. No page is opened.
    @MainActor
    func testSettingsRowsSayWhatTheyDo() {
        let app = launch("settings")
        XCTAssertTrue(app.switches.firstMatch.waitForExistence(timeout: 20))
        let switches = app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Sounds' OR label BEGINSWITH 'Haptics' OR label BEGINSWITH 'Reminders'"))
        XCTAssertEqual(switches.count, 3)
        for index in 0..<switches.count {
            XCTAssertGreaterThanOrEqual(switches.element(boundBy: index).frame.height, 44, switches.element(boundBy: index).label)
        }
        for id in ["legal.privacy", "legal.terms"] {
            let row = element(app, id)
            for _ in 0..<8 where !row.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(row.label.contains("Opens a web page"), row.label)
            XCTAssertGreaterThanOrEqual(row.frame.height, 44)
        }
        let contact = element(app, "settings.contact")
        for _ in 0..<8 where !contact.isHittable { app.swipeDown(velocity: .slow) }
        sleep(1)
        contact.tap()
        sleep(2)
        shoot("contact")
        XCTAssertEqual(app.alerts.count, 0)
    }

    /// A number form can be read before a keyboard is over it.
    @MainActor
    func testNoKeyboardBeforeATouch() {
        for (page, id) in [("mileage-none", "mileage.field"), ("mileage", "mileage.field"), ("oil", "mileage.field"), ("log", "log.mileage"), ("interval", "interval.distance"), ("entry", "logbook.amount")] {
            let app = launch(page)
            XCTAssertTrue(app.textFields[id].firstMatch.waitForExistence(timeout: 20), page)
            sleep(2)
            XCTAssertFalse(app.keyboards.firstMatch.exists, page)
            XCTAssertFalse(app.buttons["keyboard.done"].exists, page)
            app.terminate()
        }
    }

    /// At the largest text the figure of a mileage form is clear of its button.
    @MainActor
    func testTheFigureIsClearOfTheButton() {
        for page in ["mileage", "oil"] {
            let app = launch(page, ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
            let field = app.textFields["mileage.field"].firstMatch, save = app.buttons["sheet.save"].firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 20), page)
            sleep(2)
            shoot("largest \(page)")
            XCTAssertLessThanOrEqual(field.frame.maxY, save.frame.minY, page)
            XCTAssertTrue(field.isHittable, page)
            app.terminate()
        }
    }

    /// Only whole cars stand on a data page, and a swipe brings the next one whole.
    @MainActor
    func testOnlyWholeCarsOnYourData() {
        let app = XCUIApplication()
        app.launchArguments = ["-backupDemo", "data"]
        app.launch()
        XCTAssertTrue(app.staticTexts["On this phone"].waitForExistence(timeout: 20))
        sleep(2)
        shoot("cars at rest")
        let first = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '2025 Audi'")).firstMatch
        XCTAssertGreaterThanOrEqual(first.frame.minX, 0)
        XCTAssertLessThanOrEqual(first.frame.maxX, app.frame.maxX)
        first.swipeLeft()
        sleep(2)
        shoot("cars moved")
        XCTAssertLessThanOrEqual(first.frame.maxX, 1, "the first is gone whole, not cut")
    }

    /// The app's real root with nothing stored and no server to reach: first run, end to end.
    @MainActor
    func testFirstRunOnTheRealRoot() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-hasOnboarded", "NO", "-serverURL", "http://127.0.0.1:1"]
        app.launch()
        func main() -> XCUIElement { app.buttons["onboard.main"].firstMatch }
        guard main().waitForExistence(timeout: 20) else { throw XCTSkip("This simulator has a saved car or scan, so first run is over") }
        sleep(2)
        main().tap()
        XCTAssertTrue(app.staticTexts["Find the port"].waitForExistence(timeout: 10))
        sleep(2)
        main().tap()
        sleep(2)
        if main().label == "Allow Bluetooth" {
            main().tap()
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
            if allow.waitForExistence(timeout: 3) { allow.tap() }
            sleep(2)
        }
        // With no Bluetooth to ask for there is still a way on.
        if main().label == "Continue" { main().tap() } else if app.buttons["onboard.second"].exists { app.buttons["onboard.second"].firstMatch.tap() }
        let scan = app.buttons.matching(NSPredicate(format: "identifier == 'onboard.main' AND label == 'Scan my car'")).firstMatch
        XCTAssertTrue(scan.waitForExistence(timeout: 10))
        sleep(1)
        scan.tap()
        let later = app.buttons["account.step.later"]
        if later.waitForExistence(timeout: 5) { later.tap() }
        // No adapter: it says so, and never shows a result.
        XCTAssertTrue(scan.waitForNonExistence(timeout: 10))
        sleep(2)
        XCTAssertFalse(app.descendants(matching: .any)["results.verdict"].exists)
        shoot("after first run")
    }
}
