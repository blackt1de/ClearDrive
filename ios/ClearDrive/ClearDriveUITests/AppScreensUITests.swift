//
//  AppScreensUITests.swift
//  ClearDriveUITests
//
//  The app's own screens on fixtures, by touch. Nothing reaches a server or an adapter.
//

import XCTest

final class AppScreensUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ scene: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-app", scene] + extra
        app.launch()
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @MainActor
    func testEveryTabOpensAndKeepsItsPlace() {
        let app = launch("home3")
        XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 15))
        app.buttons["tab.garage"].tap()
        XCTAssertTrue(app.buttons["garage.add"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["home.scan"].exists && app.buttons["home.scan"].isHittable)
        app.buttons["tab.history"].tap()
        XCTAssertTrue(app.buttons["history.row"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["tab.settings"].tap()
        XCTAssertTrue(app.staticTexts["Settings"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["tab.car"].tap()
        XCTAssertTrue(app.buttons["home.scan"].isHittable)
        for id in ["tab.car", "tab.garage", "tab.history", "tab.settings"] {
            XCTAssertGreaterThanOrEqual(app.buttons[id].frame.width, 44)
            XCTAssertGreaterThanOrEqual(app.buttons[id].frame.height, 44)
        }
        XCTAssertTrue(app.buttons["tab.car"].isSelected)
    }

    @MainActor
    func testAScanEndsInItsReportAndDoneGoesHome() {
        let app = launch("scan-verdict", ["-appHold", "YES"])
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 20))
        let verdict = element(app, "results.verdict")
        XCTAssertTrue(verdict.waitForExistence(timeout: 5))
        XCTAssertTrue(verdict.label.contains("Stop driving"))
        XCTAssertTrue(verdict.label.contains("A4"))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tab.garage"].isHittable)
    }

    @MainActor
    func testCancelKeepsNothing() {
        let app = launch("scan")
        XCTAssertTrue(app.buttons["scan.cancel"].waitForExistence(timeout: 15))
        XCTAssertTrue(element(app, "scan.stage").exists)
        app.buttons["scan.cancel"].tap()
        XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tab.car"].isHittable)
    }

    @MainActor
    func testACarOpensFromTheGarageAndComesBack() {
        let app = launch("garage")
        let bay = element(app, "garage.bay")
        XCTAssertTrue(bay.waitForExistence(timeout: 15))
        sleep(2)
        // With no photo the middle of the bay adds one. The sign over it opens the car, as a car would.
        XCTAssertTrue(app.buttons["garage.addPhoto"].isHittable)
        XCTAssertGreaterThanOrEqual(app.buttons["garage.addPhoto"].frame.height, 43.9)
        bay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        XCTAssertTrue(app.buttons["vehicle.done"].waitForExistence(timeout: 5))
        app.buttons["vehicle.scans"].tap()
        XCTAssertTrue(app.buttons["health.done"].waitForExistence(timeout: 5))
        app.buttons["health.done"].tap()
        XCTAssertTrue(app.buttons["vehicle.done"].waitForExistence(timeout: 5))
        app.buttons["vehicle.done"].tap()
        XCTAssertTrue(app.buttons["garage.add"].waitForExistence(timeout: 5))
        sleep(1)
        bay.swipeLeft()
        sleep(1)
        XCTAssertTrue(bay.label.contains("Land Cruiser"), bay.label)
        XCTAssertTrue(app.buttons["garage.home"].exists)
        app.buttons["garage.home"].tap()
        app.buttons["tab.car"].tap()
        XCTAssertTrue(element(app, "car.hero").label.contains("Land Cruiser"))
    }

    @MainActor
    func testHomeTurnsBetweenCars() {
        let app = launch("home3")
        let hero = element(app, "car.hero")
        XCTAssertTrue(hero.waitForExistence(timeout: 15))
        XCTAssertTrue(hero.label.contains("A4"))
        hero.swipeLeft()
        sleep(1)
        XCTAssertTrue(hero.label.contains("Land Cruiser"), hero.label)
        XCTAssertTrue(element(app, "home.verdict").label.contains("Caution"))
    }

    @MainActor
    func testTheRulerIsAdjustable() {
        let app = launch("health")
        let ruler = element(app, "health.ruler")
        XCTAssertTrue(ruler.waitForExistence(timeout: 15))
        sleep(1)
        let before = ruler.value as? String
        ruler.swipeRight()
        sleep(2)
        XCTAssertNotEqual(ruler.value as? String, before)
        XCTAssertTrue(element(app, "health.verdict").exists)
    }

    @MainActor
    func testScrollingDownHidesTheCapsule() {
        let app = launch("history")
        XCTAssertTrue(app.buttons["history.row"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["tab.history"].isHittable)
        app.scrollViews.firstMatch.swipeUp()
        sleep(1)
        XCTAssertFalse(app.buttons["tab.history"].exists && app.buttons["tab.history"].isHittable)
        app.scrollViews.firstMatch.swipeDown()
        sleep(1)
        XCTAssertTrue(app.buttons["tab.history"].isHittable)
        app.buttons["history.row"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["tab.history"].waitForExistence(timeout: 5))
    }
}
