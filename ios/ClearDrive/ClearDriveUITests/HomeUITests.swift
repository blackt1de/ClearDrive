//
//  HomeUITests.swift
//  ClearDriveUITests
//
//  Home as the way into everything: each part opens its own page by touch and comes back. Fixtures
//  only: nothing reaches a server or an adapter.
//

import XCTest

final class HomeUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ scene: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-app", scene, "-serverURL", "http://127.0.0.1:9"] + photos + extra
        app.launch()
        return app
    }

    /// The fixture cars' pictures, when the run gives them.
    private var photos: [String] {
        let given = ProcessInfo.processInfo.environment
        return [("APP_PHOTO_A4", "-appPhotoA4"), ("APP_PHOTO_LC", "-appPhotoLC")].flatMap { key, flag in given[key].map { [flag, $0] } ?? [] }
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @MainActor
    private func keep(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name.replacingOccurrences(of: ".", with: "-")
        picture.lifetime = .keepAlways
        add(picture)
    }

    @MainActor
    private func capsuleTop(_ app: XCUIApplication) -> CGFloat {
        let tab = app.buttons["tab.car"]
        return tab.exists && tab.frame.midY > app.frame.height * 0.6 ? tab.frame.minY - 8 : app.frame.maxY - 8
    }

    /// Scrolls until a part is whole above the capsule.
    @MainActor
    private func show(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let part = app.buttons[id].firstMatch
        for _ in 0..<12 where !part.exists || part.frame.maxY > capsuleTop(app) || part.frame.minY < 60 {
            let up = !part.exists || part.frame.maxY > capsuleTop(app)
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: up ? 0.7 : 0.4))
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: up ? 0.45 : 0.65)), withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        return part
    }

    /// The close of whatever is in front.
    @MainActor
    private func close(_ app: XCUIApplication) {
        let words = app.buttons.matching(NSPredicate(format: "label IN {'Done', 'Cancel'}")).allElementsBoundByIndex
        (words.last { $0.isHittable } ?? app.buttons["Done"].firstMatch).tap()
    }

    @MainActor
    func testAdvancedIsSeenWithoutScrollingAndShowsTheSavedScan() {
        let app = launch("home")
        XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 15))
        sleep(2)
        for id in ["row.advanced", "home.codes"] {
            let door = app.buttons[id].firstMatch
            XCTAssertTrue(door.isHittable, id)
            XCTAssertLessThanOrEqual(door.frame.maxY, capsuleTop(app), "\(id) is under the capsule")
            XCTAssertGreaterThanOrEqual(door.frame.height, 44)
            XCTAssertTrue(door.label.contains("Advanced"))
        }
        app.buttons["row.advanced"].firstMatch.tap()
        XCTAssertTrue(app.buttons["advanced.tab.0"].waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertTrue(app.buttons["advanced.tab.0"].isSelected)
        // What the scan recorded, with no adapter.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'coolant' OR label CONTAINS[c] 'engine speed'")).firstMatch.exists
                      || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'coolant'")).firstMatch.exists)
        keep("advanced live")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["home.codes"].waitForExistence(timeout: 5))
        sleep(1)
        app.buttons["home.codes"].firstMatch.tap()
        XCTAssertTrue(app.buttons["advanced.tab.1"].waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertTrue(app.buttons["advanced.tab.1"].isSelected, "Codes and tests opens on the codes")
        keep("advanced codes")
        app.buttons["Done"].firstMatch.tap()
        sleep(1)
        XCTAssertTrue(app.buttons["home.scan"].isHittable)
    }

    @MainActor
    func testEverythingOpensFromHomeAndComesBack() {
        let app = launch("home")
        XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 15))
        sleep(2)
        keep("home 1")
        let pages: [(id: String, says: String)] = [
            ("home.adapter", "Adapter"), ("home.since", "Compare two scans"), ("home.mileage", "mileage"), ("home.oil", "oil change"), ("home.recalls", "Recalls"),
            ("home.readings", "Readings over time"), ("home.readiness", "Emissions readiness"), ("home.health", "scans since"), ("home.lastScan", "OK to drive"),
            ("home.logbook", "Logbook"), ("home.service", "Service")
        ]
        for (id, says) in pages {
            let part = show(app, id)
            XCTAssertTrue(part.isHittable, id)
            XCTAssertGreaterThanOrEqual(part.frame.height, 43.5, id)
            if ["home.recalls", "home.readiness", "home.lastScan", "home.service"].contains(id) {
                sleep(1)
                keep("home at \(id)")
            }
            part.tap()
            let words = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", says)).firstMatch
            XCTAssertTrue(words.waitForExistence(timeout: 6), "\(id) did not open its own")
            sleep(1)
            XCTAssertFalse(app.buttons["home.scan"].exists && app.buttons["home.scan"].isHittable && part.isHittable, "\(id) did not cover Home")
            keep("opened \(id)")
            close(app)
            sleep(1)
            XCTAssertTrue(app.buttons["home.adapter"].waitForExistence(timeout: 5), "\(id) did not come back")
        }
    }

    @MainActor
    func testWithNothingReadTheWayIntoAdvancedIsTheAdapter() {
        let app = launch("unscanned")
        XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 15))
        sleep(2)
        let door = app.buttons["row.advanced"].firstMatch
        XCTAssertTrue(door.isHittable)
        XCTAssertEqual(door.value as? String, "Connect an adapter to read them")
        door.tap()
        XCTAssertTrue(app.buttons["adapter.done"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testTheFirstScreenShowsTheSampleAndSaysSoOnEveryLine() {
        let app = launch("first")
        XCTAssertTrue(app.buttons["first.connect"].waitForExistence(timeout: 15))
        sleep(2)
        keep("first")
        for id in ["first.sample", "first.code", "first.reading"] {
            let line = show(app, id)
            XCTAssertTrue(line.label.contains("Sample"), id)
        }
        app.buttons["first.reading"].firstMatch.tap()
        XCTAssertTrue(element(app, "sample.line").waitForExistence(timeout: 5))
        close(app)
        sleep(1)
        show(app, "first.sample").tap()
        XCTAssertTrue(element(app, "sample.line").waitForExistence(timeout: 5))
        close(app)
        XCTAssertTrue(app.buttons["first.vin"].waitForExistence(timeout: 5))
        show(app, "first.vin").tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'VIN'")).firstMatch.waitForExistence(timeout: 5))
        keep("first vin")
    }

    @MainActor
    func testNoMatchHasEveryWayOn() {
        let app = launch("fail-trims")
        XCTAssertTrue(app.buttons["scan.again"].waitForExistence(timeout: 15))
        sleep(1)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == '2025 Audi A44, not found'")).firstMatch.exists)
        for id in ["scan.vin", "scan.adapter", "scan.sample"] { XCTAssertTrue(app.buttons[id].firstMatch.isHittable, id) }
        keep("no match")
        app.buttons["scan.sample"].firstMatch.tap()
        XCTAssertTrue(element(app, "sample.line").waitForExistence(timeout: 5))
        close(app)
        sleep(1)
        app.buttons["scan.adapter"].firstMatch.tap()
        XCTAssertTrue(app.buttons["adapter.done"].waitForExistence(timeout: 5))
        app.buttons["adapter.done"].tap()
        sleep(1)
        app.buttons["scan.vin"].firstMatch.tap()
        sleep(2)
        keep("no match vin")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'VIN'")).firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    func testTheFormSaysWhatIsMissingAndStandsOnTheKeyboard() {
        let app = launch("enter")
        let year = element(app, "enter.year")
        XCTAssertTrue(year.waitForExistence(timeout: 15))
        let find = app.buttons["enter.find"]
        XCTAssertEqual(find.label, "Enter the year, make and model")
        XCTAssertFalse(find.isEnabled)
        year.tap()
        year.typeText("2014")
        XCTAssertEqual(find.label, "Enter the make and model")
        element(app, "enter.make").tap()
        element(app, "enter.make").typeText("Toyota")
        XCTAssertEqual(find.label, "Enter the model")
        element(app, "enter.model").tap()
        element(app, "enter.model").typeText("Land Cruiser")
        XCTAssertEqual(find.label, "Find my car")
        XCTAssertTrue(find.isEnabled)
        sleep(1)
        keep("enter typed")
        XCTAssertLessThanOrEqual(find.frame.maxY, app.keyboards.firstMatch.frame.minY + 1, "the button is under the keyboard")
        XCTAssertLessThanOrEqual(element(app, "enter.model").frame.maxY, find.frame.minY + 8, "the field is under the button")
        find.tap()
        XCTAssertTrue(app.buttons["scan.again"].waitForExistence(timeout: 6))
    }

    @MainActor
    func testAnEmptyHistoryHasSomethingToDo() {
        let app = launch("history-empty")
        XCTAssertTrue(app.buttons["history.scan"].waitForExistence(timeout: 15))
        sleep(1)
        keep("history empty")
        app.buttons["history.sample"].firstMatch.tap()
        XCTAssertTrue(element(app, "sample.line").waitForExistence(timeout: 5))
        close(app)
        sleep(1)
        app.buttons["history.scan"].tap()
        XCTAssertTrue(app.buttons["scan.cancel"].waitForExistence(timeout: 5) || app.buttons["adapter.done"].waitForExistence(timeout: 3) || app.buttons["scan.again"].exists)
    }

    @MainActor
    func testOnItsSideTheWayIntoAdvancedIsStillThere() {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch("home")
        XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 15))
        sleep(3)
        keep("side home")
        XCTAssertTrue(app.buttons["row.advanced"].firstMatch.isHittable)
        XCTAssertTrue(app.buttons["home.codes"].firstMatch.isHittable)
        app.swipeUp()
        sleep(2)
        keep("side home scrolled")
        app.terminate()
        for scene in ["first", "fail-trims", "history-empty"] {
            let app = launch(scene)
            sleep(4)
            keep("side \(scene)")
            app.terminate()
        }
    }

    @MainActor
    func testAtTheLargestTextEverythingIsStillReached() {
        let app = launch("home", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 15))
        sleep(3)
        keep("large home")
        for id in ["row.advanced", "home.codes", "home.since", "home.oil", "home.recalls", "home.readings", "home.health", "home.lastScan", "home.service"] {
            let part = show(app, id)
            XCTAssertTrue(part.exists, id)
            XCTAssertGreaterThanOrEqual(part.frame.minX, 0, id)
            XCTAssertLessThanOrEqual(part.frame.maxX, app.frame.maxX + 0.5, id)
            keep("large at \(id)")
        }
    }
}
