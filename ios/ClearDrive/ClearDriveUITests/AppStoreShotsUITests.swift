//
//  AppStoreShotsUITests.swift
//  ClearDriveUITests
//
//  Pictures for the App Store, taken from the app's own screens by touch: first run, the Sample car,
//  Home and Garage with no car, Help and Your privacy. No fixture car and no maker's picture is in them, and the
//  Sample line is in every Sample frame. Only runs when asked: TEST_RUNNER_APP_STORE_SHOTS=1, on a
//  simulator with the app freshly installed.
//

import XCTest

final class AppStoreShotsUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        try XCTSkipIf(ProcessInfo.processInfo.environment["APP_STORE_SHOTS"] == nil, "Only when asked")
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
    }

    @MainActor
    private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot(), quality: .original)
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testTheScreens() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasOnboarded", "NO", "-serverURL", "http://127.0.0.1:1"]
        app.launch()
        let main = app.buttons["onboard.main"].firstMatch
        XCTAssertTrue(main.waitForExistence(timeout: 20))
        sleep(4)
        shoot("01 welcome")
        main.tap()
        XCTAssertTrue(app.staticTexts["Find the port"].waitForExistence(timeout: 10))
        sleep(4)
        shoot("02 port")
        main.tap()
        sleep(3)
        if main.label == "Allow Bluetooth" { app.buttons["onboard.second"].firstMatch.tap(); sleep(2) }
        if main.label == "Continue" { main.tap(); sleep(2) }
        XCTAssertEqual(main.label, "Scan my car")
        shoot("03 ready")

        // The sample, opened the way a person opens it.
        app.buttons["onboard.second"].firstMatch.tap()
        let line = app.descendants(matching: .any)["sample.line"].firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 15))
        XCTAssertTrue(app.descendants(matching: .any)["results.verdict"].waitForExistence(timeout: 10))
        sleep(5)
        XCTAssertTrue(line.isHittable)
        shoot("04 sample verdict")
        let scroll = app.scrollViews.firstMatch
        scroll.swipeUp(velocity: .slow)
        sleep(2)
        XCTAssertTrue(line.isHittable, "Sample is said here too")
        shoot("05 sample scrolled")
        let advanced = app.buttons["results.row.advanced"]
        for _ in 0..<14 where !(advanced.exists && advanced.isHittable) { scroll.swipeUp(velocity: .slow) }
        advanced.tap()
        XCTAssertTrue(app.buttons["sample.advanced.done"].waitForExistence(timeout: 10))
        for page in ["Readings", "Codes", "Tests"] {
            app.buttons[page].tap()
            sleep(2)
            XCTAssertTrue(app.descendants(matching: .any)["sample.line"].firstMatch.exists)
            shoot("06 sample \(page)")
        }
    }

    /// The pages that hold no car at all.
    @MainActor
    func testTheQuietPages() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasOnboarded", "YES", "-serverURL", "http://127.0.0.1:1"]
        app.launch()
        let settings = app.buttons["tab.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        sleep(4)
        shoot("07 home with no car")
        app.buttons["tab.garage"].tap()
        sleep(3)
        shoot("08 garage with no car")
        settings.tap()
        sleep(2)
        for (title, name) in [("Adapter and scan problems", "09 help"), ("Your privacy", "10 privacy")] {
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
            for _ in 0..<8 where !row.isHittable { app.swipeUp(velocity: .slow) }
            sleep(1)
            row.tap()
            XCTAssertTrue(app.buttons["page.back"].waitForExistence(timeout: 8))
            sleep(3)
            shoot(name)
            app.buttons["page.back"].tap()
            sleep(1)
        }
    }
}
