//
//  AdvancedUITests.swift
//  ClearDriveUITests
//
//  The Advanced pages by hand: swiping and tapping between them, charting, scrubbing, pausing
//  and sharing, and how many frames the main thread is late for while traces move.
//

import XCTest

final class AdvancedUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
    }

    @MainActor
    private func launch(_ fixture: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-advancedFixture", fixture] + extra
        app.launch()
        XCTAssertTrue(app.staticTexts["Advanced"].waitForExistence(timeout: 15))
        return app
    }

    @MainActor
    private func swipe(_ app: XCUIApplication, left: Bool) {
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.85 : 0.15, dy: 0.8))
            .press(forDuration: 0.02, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.15 : 0.85, dy: 0.8)),
                   withVelocity: 900, thenHoldForDuration: 0)
    }

    @MainActor
    func testEveryPageBySwipeAndByName() {
        let app = launch("live")
        for (index, name) in ["Live", "Codes", "Tests", "Freeze frame", "Raw"].enumerated() {
            let tab = app.buttons["advanced.tab.\(index)"]
            XCTAssertTrue(tab.isSelected, name)
            XCTAssertEqual(tab.label, name)
            if index < 4 { swipe(app, left: true); sleep(1) }
        }
        swipe(app, left: false)
        sleep(1)
        XCTAssertTrue(app.buttons["advanced.tab.3"].isSelected)
        app.buttons["advanced.tab.0"].tap()
        sleep(1)
        XCTAssertTrue(app.buttons["advanced.tab.0"].isSelected)
        XCTAssertTrue(app.descendants(matching: .any)["advanced.chart"].exists)
    }

    @MainActor
    func testChartPinsScrubsAndPauses() {
        let app = launch("live")
        let chart = app.descendants(matching: .any)["advanced.chart"]
        XCTAssertTrue(chart.waitForExistence(timeout: 5))
        XCTAssertTrue(chart.label.contains("Short-term fuel trim"))
        app.buttons["advanced.reading.0C"].tap()
        XCTAssertTrue(chart.label.contains("Engine speed"))
        sleep(1)
        app.buttons["advanced.reading.0C"].tap()
        XCTAssertFalse(chart.label.contains("Engine speed"))
        app.buttons["advanced.window.120"].tap()
        XCTAssertTrue(app.buttons["advanced.window.120"].isSelected)
        sleep(1)
        // A sideways drag on the chart moves through it, not to the next page.
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.6))
            .press(forDuration: 0.02, thenDragTo: chart.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.6)), withVelocity: 260, thenHoldForDuration: 0.4)
        XCTAssertTrue(app.buttons["advanced.tab.0"].isSelected)
        app.buttons["advanced.pause"].tap()
        XCTAssertEqual(app.buttons["advanced.pause"].label, "Resume")
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.6)).press(forDuration: 0.5)
        sleep(1)
        app.buttons["advanced.pause"].tap()
        XCTAssertEqual(app.buttons["advanced.pause"].label, "Pause")
    }

    @MainActor
    func testShareLeavesTheVINOut() {
        let app = launch("live", ["-useMetricUnits", "NO"])
        app.buttons["advanced.share"].tap()
        let toggle = app.switches["advanced.share.vin"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertTrue(app.buttons["advanced.share.report"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["advanced.share.csv"].exists)
    }

    @MainActor
    func testVINIsHiddenUntilTapped() {
        let app = launch("raw")
        let vin = app.buttons["advanced.vin"]
        for _ in 0..<8 where !(vin.exists && vin.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '1FTFX1'")).count == 0)
        vin.tap()
        sleep(1)
        XCTAssertTrue(vin.label.contains("1FTFX1FIXTURE4821"), vin.label)
        vin.tap()
        sleep(1)
        XCTAssertFalse(vin.label.contains("1FTFX1"))
    }

    @MainActor
    func testClearingIsNotOffered() {
        let app = launch("codes")
        sleep(2)
        for _ in 0..<4 { app.swipeUp() }
        XCTAssertFalse(app.buttons["Clear codes"].exists)
    }

    /// Prints what the display link saw. In a simulator the numbers are the simulator's.
    @MainActor
    func testFrames() {
        let app = launch("live", ["-resultsHitches", "YES", "-advancedPins", "06,0C,04"])
        let hitch = app.buttons["hitch.mark"], trace = app.buttons["trace.mark"]
        XCTAssertTrue(hitch.waitForExistence(timeout: 5))
        func mark(_ name: String) {
            hitch.tap(); trace.tap()
            print("ADVANCED FRAMES \(name): \(hitch.label) | \(trace.label)")
        }
        sleep(2)
        mark("start (ignore)")
        sleep(6)
        mark("streaming, three charts, 30 s")
        app.buttons["advanced.window.600"].tap()
        sleep(6)
        mark("streaming, three charts, 10 min")
        app.buttons["advanced.window.30"].tap()
        mark("(ignore)")
        for _ in 0..<3 { app.swipeUp(velocity: .fast); app.swipeDown(velocity: .fast) }
        mark("scrolling the list")
        for _ in 0..<2 { swipe(app, left: true); swipe(app, left: true); swipe(app, left: false); swipe(app, left: false) }
        mark("swiping between pages")
    }
}
