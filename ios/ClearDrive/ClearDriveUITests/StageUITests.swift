//
//  StageUITests.swift
//  ClearDriveUITests
//
//  A finger on Home's one car: sideways it turns in the light, up the page scrolls, a tap opens it.
//

import XCTest

@MainActor
final class StageUITests: XCTestCase {
    private func launch(_ scene: String, _ more: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-app", scene, "-serverURL", "http://127.0.0.1:9"] + more
        app.launch()
        return app
    }

    func testAFingerAcrossTheCarLeavesThePageWorking() {
        let app = launch("home")
        let hero = app.descendants(matching: .any)["car.hero"]
        XCTAssertTrue(hero.waitForExistence(timeout: 10))
        let middle = hero.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        middle.press(forDuration: 0.05, thenDragTo: hero.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.72)))
        XCTAssertFalse(app.buttons["health.done"].exists, "A drag is not a tap")
        // The page scrolls from the car as from anywhere.
        let scan = app.buttons["home.scan"], before = scan.frame.minY
        middle.press(forDuration: 0.01, thenDragTo: hero.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)))
        XCTAssertLessThan(scan.frame.minY, before - 20)
        app.swipeDown()
        app.swipeDown()
        hero.tap()
        XCTAssertTrue(app.buttons["health.done"].waitForExistence(timeout: 6))
    }

    func testEverythingIsThereAfterTheOpening() {
        let app = launch("home3", ["-appOpening", "1"])
        XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["home.scan"].isHittable)
        app.buttons["tab.garage"].tap()
        XCTAssertTrue(app.buttons["tab.garage"].isSelected)
        app.buttons["tab.car"].tap()
        XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 5))
    }
}
