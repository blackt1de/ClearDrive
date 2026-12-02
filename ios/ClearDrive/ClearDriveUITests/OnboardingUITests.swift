//
//  OnboardingUITests.swift
//  ClearDriveUITests
//
//  The first-run screens, the sample car and comparing, on stand-ins: no Bluetooth, no server.
//

import XCTest

final class OnboardingUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
    }

    @MainActor
    private func launch(_ screen: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-featureDemo", screen] + extra
        app.launch()
        return app
    }

    @MainActor
    private func main(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        let button = app.buttons.matching(NSPredicate(format: "identifier == 'onboard.main' AND label == %@", title)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15), title)
        return button
    }

    /// Straight through: try the needle, continue, allow, look at the sample, come back, scan.
    @MainActor
    func testTheWholeWay() {
        let app = launch("welcome")
        let needle = app.descendants(matching: .any)["onboard.needle"]
        XCTAssertTrue(needle.waitForExistence(timeout: 20))
        sleep(2)
        needle.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.32))
            .press(forDuration: 0.05, thenDragTo: needle.coordinate(withNormalizedOffset: CGVector(dx: 0.84, dy: 0.36)), withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertEqual(needle.value as? String, "Stop driving")
        sleep(1)
        main(app, "Continue").tap()
        XCTAssertTrue(app.staticTexts["Find the port"].waitForExistence(timeout: 10))
        sleep(2)
        main(app, "Continue").tap()
        let allow = main(app, "Allow Bluetooth")
        sleep(2)
        allow.tap()
        let next = main(app, "Continue")
        sleep(2)
        next.tap()
        let scan = main(app, "Scan my car")
        sleep(1)
        app.buttons["onboard.second"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["sample.line"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.descendants(matching: .any)["results.verdict"].waitForExistence(timeout: 10))
        sleep(3)
        // XCTest also lists the covered screen's own Done.
        app.buttons.matching(NSPredicate(format: "label == 'Done' AND identifier != 'onboard.skip'")).firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["sample.line"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(scan.waitForExistence(timeout: 10))
        sleep(1)
        scan.tap()
        XCTAssertTrue(app.staticTexts["Finished: scan"].waitForExistence(timeout: 10))
    }

    /// A finger goes both ways, and turning back half way stays.
    @MainActor
    func testSwiping() {
        let app = launch("welcome")
        let title = app.staticTexts["Know what your car is telling you"]
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        sleep(2)
        title.swipeLeft()
        let port = app.staticTexts["Find the port"]
        XCTAssertTrue(port.waitForExistence(timeout: 10))
        sleep(1)
        port.swipeRight()
        XCTAssertTrue(main(app, "Continue").exists)
        sleep(1)
        XCTAssertTrue(title.isHittable)
    }

    @MainActor
    func testSkipWorksAtOnce() {
        let app = launch("welcome")
        let skip = app.buttons["onboard.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 20))
        skip.tap()
        XCTAssertTrue(app.staticTexts["Finished: skipped"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testDeniedOffersSettingsAndAWayOn() {
        let app = launch("denied")
        _ = main(app, "Open Settings")
        let on = app.buttons["onboard.second"]
        XCTAssertEqual(on.label, "Continue without it")
        on.tap()
        _ = main(app, "Scan my car")
    }

    /// Every page of the sample says Sample, and asking sends nothing.
    @MainActor
    func testTheSampleSaysSoOnEveryScreen() {
        let app = launch("sample")
        let line = app.descendants(matching: .any)["sample.line"]
        XCTAssertTrue(line.waitForExistence(timeout: 20))
        func scroll(to element: XCUIElement) {
            for _ in 0..<20 where !(element.exists && element.isHittable) { app.scrollViews.firstMatch.swipeUp(velocity: .slow) }
            XCTAssertTrue(element.isHittable, "\(element)")
        }
        let advanced = app.buttons["results.row.advanced"]
        scroll(to: advanced)
        XCTAssertTrue(line.isHittable, "scrolled")
        advanced.tap()
        XCTAssertTrue(app.buttons["sample.advanced.done"].waitForExistence(timeout: 10))
        for page in ["Codes", "Tests", "Freeze frame", "Raw", "Readings"] {
            app.buttons[page].tap()
            XCTAssertTrue(app.descendants(matching: .any)["sample.line"].firstMatch.exists, page)
        }
        app.buttons["sample.advanced.done"].tap()
        let more = app.buttons["results.row.more"]
        scroll(to: more)
        more.tap()
        XCTAssertTrue(app.buttons["Back"].waitForExistence(timeout: 10))
        XCTAssertTrue(line.isHittable, "page")
        app.buttons["Back"].tap()
        let ask = app.buttons["results.row.ask"]
        scroll(to: ask)
        ask.tap()
        let question = app.buttons["Can I keep driving?"]
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        question.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'This is the sample car, so nothing was sent'")).firstMatch.waitForExistence(timeout: 10))
    }

    @MainActor
    func testComparingAndRefusing() {
        var app = launch("compare")
        XCTAssertTrue(app.staticTexts["Not found this time"].firstMatch.waitForExistence(timeout: 20)
                      || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Not found this time'")).firstMatch.exists)
        app = launch("compareRefused")
        XCTAssertTrue(app.staticTexts["These scans are of two different cars."].waitForExistence(timeout: 20))
    }
}
