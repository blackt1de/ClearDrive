//
//  ResultsUITests.swift
//  ClearDriveUITests
//
//  The results screen on fixed data: one spoken verdict, working controls, every part
//  reachable, and how many frames the main thread is late for.
//

import XCTest

final class ResultsUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        // The launch tests can leave the device turned.
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
    }

    private func launch(_ fixture: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-resultsFixture", fixture] + extra
        app.launch()
        return app
    }

    private func any(_ app: XCUIApplication, _ format: String, _ value: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: format, value)).firstMatch
    }

    private func scroll(_ app: XCUIApplication, to element: XCUIElement) {
        let window = app.windows.firstMatch.frame
        for _ in 0..<40 where !(element.exists && element.isHittable && element.frame.midY < window.maxY - 60 && element.frame.midY > 130) {
            app.scrollViews.firstMatch.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(element.exists && element.isHittable, "\(element)")
    }

    /// Spoken verdicts. XCTest also lists text that VoiceOver skips, so plain matches of the words do not count.
    private func verdicts(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Verdict:'"))
    }

    private func row(_ app: XCUIApplication, _ name: String) -> XCUIElement { app.buttons["results.row.\(name)"] }

    private func back(_ app: XCUIApplication) {
        app.buttons["Back"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testOneVerdictElementAtTheTopAndScrolled() {
        let app = launch("stop")
        let verdict = app.descendants(matching: .any)["results.verdict"]
        XCTAssertTrue(verdict.waitForExistence(timeout: 10))
        XCTAssertEqual(verdict.label, "Verdict: Stop driving. High Urgency - Immediate Attention Required. 2014 Chevrolet Silverado 1500 LT")
        XCTAssertEqual(verdicts(app).count, 1)
        app.scrollViews.firstMatch.swipeUp()
        app.scrollViews.firstMatch.swipeUp()
        XCTAssertEqual(verdicts(app).count, 1)
        XCTAssertTrue(app.buttons["Done"].isHittable)
    }

    /// A control works while the arrival is still playing.
    @MainActor
    func testTheScreenAnswersDuringTheArrival() {
        let app = launch("stop")
        let main = app.buttons["results.main"]
        XCTAssertTrue(main.waitForExistence(timeout: 10))
        main.tap()
        XCTAssertTrue(app.navigationBars["For your mechanic"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testTickBoxesWork() {
        let app = launch("stop")
        app.buttons["results.main"].tap()
        let box = app.switches["Check fuel pressure under load"]
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        scroll(app, to: box)
        XCTAssertEqual(box.value as? String, "0")
        box.tap()
        XCTAssertEqual(box.value as? String, "1")
        box.tap()
        XCTAssertEqual(box.value as? String, "0")
        app.buttons["Done"].firstMatch.tap()
    }

    /// Every part of the report is reachable: under its row, on its page, or on the page of the rest.
    @MainActor
    func testEveryPartIsReachable() {
        let app = launch("everything")
        XCTAssertTrue(app.descendants(matching: .any)["results.verdict"].waitForExistence(timeout: 10))
        func has(_ texts: [String], _ name: String) {
            for text in texts {
                XCTAssertTrue(any(app, "label CONTAINS %@", text).waitForExistence(timeout: 5), "\(name): \(text)")
            }
        }
        // At most four rows, the last one the way to ask; the rest are one row.
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'results.row.'")).count, 5)
        for (name, texts) in [("cost", ["Total at independent shop", "$500 - $1500", "dealers charge more"]),
                              ("ifIgnored", ["Long-term, the engine could suffer more damage from unburned fuel and misfires."])] {
            scroll(app, to: row(app, name))
            XCTAssertEqual(row(app, name).value as? String, "Collapsed")
            row(app, name).tap()
            has(texts, name)
            XCTAssertEqual(row(app, name).value as? String, "Expanded")
            XCTAssertTrue(app.buttons["Done"].exists)
            row(app, name).tap()
            XCTAssertEqual(row(app, name).value as? String, "Collapsed")
        }
        scroll(app, to: row(app, "why"))
        row(app, "why").tap()
        has(["Medium Urgency - Schedule Service Soon", "Causes in plain words", "The full explanation", "Code status"], "why")
        back(app)
        scroll(app, to: row(app, "more"))
        row(app, "more").tap()
        has(["This is a warning from the car's computer that something is wrong.", "Look for a loose gas cap",
             "This repair is NOT recommended for DIY", "P0420", "0 mph", "This vehicle did not report its permanent codes.",
             "Known issues", "Owner reports", "Service", "Vehicle details", "Unavailable"], "more")
        for part in ["symptoms", "quickChecks", "diy", "codes", "checked", "gaps", "car"] {
            XCTAssertTrue(app.descendants(matching: .any)["results.part.\(part)"].exists, part)
        }
        back(app)
        scroll(app, to: any(app, "label == %@", "Was this diagnosis helpful?"))
        scroll(app, to: any(app, "label == %@", "Not a substitute for inspection by a qualified mechanic."))
        XCTAssertTrue(app.staticTexts["Sources: NHTSA, SAE J2012"].exists)
        XCTAssertTrue(app.staticTexts["Test scenario. Synthetic data, not a real vehicle scan."].exists)
    }

    /// The words on the screen are about the car in the picture's place, and no other.
    @MainActor
    func testTheReportIsAboutTheCarShown() {
        let app = launch("caution-a4")
        let verdict = app.descendants(matching: .any)["results.verdict"]
        XCTAssertTrue(verdict.waitForExistence(timeout: 10))
        XCTAssertTrue(verdict.label.hasSuffix("2025 Audi A4 Prestige"))
        XCTAssertTrue(any(app, "label CONTAINS %@", "Your 2025 Audi A4 Prestige is showing code P0420").exists)
        for other in ["Silverado", "Chevrolet", "5.3L"] {
            XCTAssertFalse(any(app, "label CONTAINS %@", other).exists, other)
        }
        XCTAssertTrue(app.staticTexts["Test scenario. Synthetic data, not a real vehicle scan."].exists)
    }

    @MainActor
    func testLongNextStepOpensAndStaysOneElement() {
        let app = launch("everything")
        let step = app.descendants(matching: .any)["results.nextStep"]
        XCTAssertTrue(step.waitForExistence(timeout: 10))
        XCTAssertTrue(step.label.hasSuffix("has been found and repaired."))
        let more = app.buttons["results.readStep"]
        more.tap()
        XCTAssertFalse(more.waitForExistence(timeout: 1))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "results.nextStep").count, 1)
    }

    @MainActor
    func testWorkingsAndFollowUpOpen() {
        let app = launch("everything")
        scroll(app, to: row(app, "why"))
        row(app, "why").tap()
        let workings = app.buttons["How this was worked out"]
        XCTAssertTrue(workings.waitForExistence(timeout: 5))
        scroll(app, to: workings)
        workings.tap()
        XCTAssertTrue(any(app, "label CONTAINS %@", "misfire_random").waitForExistence(timeout: 3))
        back(app)
        scroll(app, to: row(app, "ask"))
        row(app, "ask").tap()
        XCTAssertTrue(app.navigationBars["Ask a question"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["What will it cost?"].exists)
        XCTAssertFalse(app.buttons["Send question"].isEnabled)
    }

    @MainActor
    func testAddAPhotoIsOfferedOnlyForASavedVehicle() {
        var app = launch("stop")
        XCTAssertTrue(app.buttons["Add a photo of your car"].waitForExistence(timeout: 10))
        app.buttons["Add a photo of your car"].tap()
        XCTAssertTrue(app.buttons["Not now"].waitForExistence(timeout: 5))
        app.buttons["Not now"].tap()
        XCTAssertTrue(app.buttons["results.main"].waitForExistence(timeout: 5))
        app.terminate()
        app = launch("stop", ["-resultsNoVehicle", "YES"])
        XCTAssertTrue(app.descendants(matching: .any)["results.verdict"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Add a photo of your car"].exists)
    }

    @MainActor
    func testLandscapeShowsTheVerdict() {
        let app = launch("stop")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let verdict = app.descendants(matching: .any)["results.verdict"]
        XCTAssertTrue(verdict.waitForExistence(timeout: 10))
        sleep(1)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "landscape"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(app.buttons["Done"].isHittable)
    }

    /// Reports frames the main thread was late for. The numbers are the simulator's, so they are
    /// recorded, with only a wide limit.
    @MainActor
    func testFramesDuringArrivalScrollAndZoom() {
        let app = launch("photo", ["-resultsHitches", "YES", "-hx", ProcessInfo.processInfo.environment["HX"] ?? "0"])
        let mark = app.buttons["hitch.mark"]
        XCTAssertTrue(mark.waitForExistence(timeout: 10))
        sleep(3)
        record("arrival and 3 s, with launch", app, mark)
        sleep(1)
        record("still, 1 s", app, mark)
        for _ in 0..<3 {
            app.scrollViews.firstMatch.swipeUp(velocity: .fast)
            app.scrollViews.firstMatch.swipeDown(velocity: .fast)
        }
        record("scroll collapse and expand, 3 times", app, mark)
        for _ in 0..<3 {
            app.scrollViews.firstMatch.swipeUp(velocity: .slow)
            app.scrollViews.firstMatch.swipeDown(velocity: .slow)
        }
        record("slow scroll, 3 times", app, mark)
        // By place and by the clock: looking elements up holds the main thread, which would be counted.
        func place(_ name: String) -> XCUICoordinate {
            let frame = row(app, name).frame
            return app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY))
        }
        let checked = place("checked"), more = place("more")
        let corner = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0)).withOffset(CGVector(dx: 38, dy: 90))
        mark.tap()
        for _ in 0..<6 {
            checked.tap()
            usleep(1_200_000)
        }
        record("row opened and closed in place, 3 times", app, mark)
        for _ in 0..<3 {
            more.tap()
            usleep(1_200_000)
            corner.tap()
            usleep(1_200_000)
        }
        record("page zoom and back, 3 times", app, mark)
    }

    /// The same count with the app opening the page itself: no touch, and no test looking at the screen.
    @MainActor
    func testFramesWhenTheAppOpensAPageItself() {
        let page = ProcessInfo.processInfo.environment["DRIVE"] ?? "why"
        let app = launch("photo", ["-resultsHitches", "YES", "-resultsDrive", page, "-hx", ProcessInfo.processInfo.environment["HX"] ?? "0"])
        let mark = app.buttons["hitch.mark"]
        XCTAssertTrue(mark.waitForExistence(timeout: 10))
        sleep(3)
        mark.tap()
        sleep(12)
        record("\(page) opened and closed by the app, 3 times", app, mark)
    }

    @MainActor
    private func record(_ name: String, _ app: XCUIApplication, _ mark: XCUIElement) {
        mark.tap()
        let line = "HITCH \(name): \(mark.label)"
        print(line)
        let text = XCTAttachment(string: line)
        text.name = name
        text.lifetime = .keepAlways
        add(text)
    }
}
