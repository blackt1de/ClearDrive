//
//  ShellUITests.swift
//  ClearDriveUITests
//
//  What is kept behind is not there to be touched or read, and nothing rests under the capsule.
//  Fixtures only: nothing reaches a server or an adapter.
//

import XCTest

final class ShellUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ scene: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-app", scene, "-serverURL", "http://127.0.0.1:9"] + extra
        app.launch()
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// What tells each screen from the others.
    private enum Part: String, CaseIterable {
        case home, garage, history, settings, vehicle, health, capsule

        var marks: [String] {
            switch self {
            case .home: ["car.hero", "home.verdict", "home.scan", "home.oil", "home.adapter", "home.lastScan", "home.health"]
            case .garage: ["garage.add", "garage.bay", "garage.home"]
            case .history: ["history.row", "history.filter", "history.search"]
            case .settings: ["Adapter and scan problems", "See a sample car", "About ClearDrive", "Contact support"]
            case .vehicle: ["vehicle.done", "vehicle.mileage", "vehicle.log", "vehicle.logbook"]
            case .health: ["health.done", "health.ruler", "health.verdict"]
            case .capsule: ["tab.car", "tab.garage", "tab.history", "tab.settings"]
            }
        }
    }

    /// Nothing that can be read belongs to a part that is not in front.
    @MainActor
    private func assertOnly(_ front: Set<Part>, _ app: XCUIApplication, _ where_: String) {
        let tree = app.debugDescription
        for part in Part.allCases where !front.contains(part) {
            for mark in part.marks {
                XCTAssertFalse(tree.contains("'\(mark)'") || tree.contains("label: '\(mark),"), "\(mark) of \(part.rawValue) is there on \(where_)")
            }
        }
        let nameless = app.buttons.allElementsBoundByIndex.filter { $0.label.trimmingCharacters(in: .whitespaces).isEmpty && $0.identifier.isEmpty && !$0.frame.isEmpty && $0.frame.height < 40 }
        XCTAssertEqual(nameless.map { "\($0.frame)" }, [], "buttons with no name on \(where_)")
    }

    /// Every tab's screen is made by then, behind the one in front.
    @MainActor
    private func waitForTabs() { sleep(5) }

    @MainActor
    func testOnlyTheTabInFrontIsThere() {
        let app = launch("home3")
        XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 15))
        waitForTabs()
        assertOnly([.home, .capsule], app, "Home")
        app.buttons["tab.settings"].tap()
        XCTAssertTrue(app.buttons["Adapter and scan problems"].waitForExistence(timeout: 5))
        sleep(1)
        assertOnly([.settings, .capsule], app, "Settings")
        app.buttons["tab.garage"].tap()
        XCTAssertTrue(app.buttons["garage.add"].waitForExistence(timeout: 5))
        sleep(1)
        assertOnly([.garage, .capsule], app, "Garage")
        app.buttons["tab.history"].tap()
        XCTAssertTrue(app.buttons["history.row"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        assertOnly([.history, .capsule], app, "History")
        app.buttons["tab.car"].tap()
        XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 5))
        sleep(1)
        assertOnly([.home, .capsule], app, "Home again")
    }

    @MainActor
    func testATabIsAsItWasLeft() {
        let app = launch("home3")
        XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 15))
        app.buttons["tab.settings"].tap()
        let help = app.buttons["Adapter and scan problems"]
        XCTAssertTrue(help.waitForExistence(timeout: 5))
        for _ in 0..<3 where help.frame.midY > app.frame.height - 150 { app.swipeUp(velocity: .slow) }
        sleep(1)
        help.tap()
        let topic = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'OBD adapter not'")).firstMatch
        guard topic.waitForExistence(timeout: 5) else { return XCTFail("the help page did not open") }
        sleep(1)
        let y = topic.frame.minY
        app.buttons["tab.history"].tap()
        XCTAssertTrue(app.buttons["history.row"].firstMatch.waitForExistence(timeout: 5))
        sleep(2)
        XCTAssertFalse(topic.exists, "a page of Settings is there on History")
        app.buttons["tab.settings"].tap()
        XCTAssertTrue(topic.waitForExistence(timeout: 5), "the page that was open is not")
        XCTAssertEqual(topic.frame.minY, y, accuracy: 1)
    }

    @MainActor
    func testNothingIsUnderHealth() {
        let app = launch("health")
        XCTAssertTrue(app.buttons["health.done"].waitForExistence(timeout: 15))
        waitForTabs()
        assertOnly([.health], app, "Health")
        app.buttons["health.done"].tap()
        XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 5))
        sleep(1)
        assertOnly([.home, .capsule], app, "Home after Health")
    }

    @MainActor
    func testNothingIsUnderAVehicle() {
        let app = launch("vehicle")
        XCTAssertTrue(app.buttons["vehicle.done"].waitForExistence(timeout: 15))
        waitForTabs()
        assertOnly([.vehicle], app, "Vehicle")
        app.buttons["vehicle.scans"].tap()
        XCTAssertTrue(app.buttons["health.done"].waitForExistence(timeout: 5))
        sleep(1)
        assertOnly([.health], app, "Health over Vehicle")
        app.buttons["health.done"].tap()
        XCTAssertTrue(app.buttons["vehicle.done"].waitForExistence(timeout: 5))
        sleep(1)
        assertOnly([.vehicle], app, "Vehicle after Health")
    }

    @MainActor
    func testNothingIsUnderResultsOrAdvanced() {
        let app = launch("result")
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 15))
        waitForTabs()
        assertOnly([], app, "Results")
        let advanced = app.buttons["results.row.advanced"]
        for _ in 0..<4 where !advanced.isHittable { app.swipeUp() }
        sleep(1)
        assertOnly([], app, "Results, scrolled")
        advanced.tap()
        XCTAssertTrue(app.buttons["advanced.tab.0"].waitForExistence(timeout: 8))
        sleep(1)
        assertOnly([], app, "Advanced")
        for id in 0..<5 {
            XCTAssertGreaterThanOrEqual(app.buttons["advanced.tab.\(id)"].frame.width, 43.9)
            XCTAssertGreaterThanOrEqual(app.buttons["advanced.tab.\(id)"].frame.height, 43.9)
        }
    }

    @MainActor
    func testNothingIsUnderAReportFromHistory() {
        let app = launch("history")
        XCTAssertTrue(app.buttons["history.row"].firstMatch.waitForExistence(timeout: 15))
        waitForTabs()
        app.buttons["history.row"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        sleep(1)
        assertOnly([], app, "a report")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["history.row"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        assertOnly([.history, .capsule], app, "History after a report")
    }

    @MainActor
    func testNothingIsUnderAFinishedScan() {
        let app = launch("scan-verdict", ["-appHold", "YES"])
        XCTAssertTrue(element(app, "results.verdict").waitForExistence(timeout: 20))
        waitForTabs()
        assertOnly([], app, "a finished scan")
    }

    // MARK: The capsule

    @MainActor
    private func capsule(_ app: XCUIApplication) -> CGRect {
        ["tab.car", "tab.garage", "tab.history", "tab.settings"].map { app.buttons[$0].frame }.reduce(app.buttons["tab.car"].frame) { $0.union($1) }
            .insetBy(dx: -7, dy: -6)
    }

    /// A row that can be seen is a row that can be touched. What is under the capsule is behind its
    /// own ground and is not seen.
    @MainActor
    private func assertClear(_ app: XCUIApplication, _ where_: String) {
        let capsule = capsule(app)
        for button in app.buttons.allElementsBoundByIndex where !button.identifier.hasPrefix("tab.") {
            let frame = button.frame
            guard !frame.isEmpty, frame.height < 140, frame.midY > 70, !button.label.isEmpty, button.identifier != "history.filter", !button.label.hasPrefix("Units") else { continue }
            let name = "\(button.label) \(frame) on \(where_)"
            if frame.midY < capsule.minY - 12, frame.minX >= 0, frame.maxX <= app.frame.width, button.isEnabled {
                XCTAssertTrue(button.isHittable, "\(name) is seen and cannot be touched")
            }
        }
    }

    @MainActor
    func testNoRowRestsUnderTheCapsule() {
        for scene in ["home3", "connected", "garage", "garage1", "history", "settings", "first"] {
            let app = launch(scene)
            XCTAssertTrue(app.buttons["tab.car"].waitForExistence(timeout: 15))
            waitForTabs()
            assertClear(app, scene)
            guard scene != "first", !scene.hasPrefix("garage") else { continue }
            app.swipeUp()
            app.swipeDown()
            sleep(1)
            if app.buttons["tab.car"].isHittable { assertClear(app, "\(scene), scrolled and back") }
        }
    }

    @MainActor
    func testARowSeenOnHomeDoesItsOwnThing() {
        let opens = [("home.oil", "Cancel"), ("home.adapter", "adapter.done"), ("home.lastScan", "Done"), ("home.health", "health.done"), ("home.verdict", "Done")]
        for (row, what) in opens {
            let app = launch("home3")
            XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 15))
            waitForTabs()
            let button = app.buttons[row].firstMatch
            // The whole row is above the capsule, or it is not seen and has to be scrolled to.
            let top = capsule(app).minY
            for _ in 0..<6 where button.frame.midY > top - 12 {
                app.swipeUp(velocity: .slow)
                sleep(1)
            }
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(app.buttons[what].waitForExistence(timeout: 5), "\(row) did not open its own")
        }
    }

    /// How light the lightest part of what is drawn there is, 0 to 1: words are near 1, the room is not.
    @MainActor
    private func brightest(_ element: XCUIElement) -> Double {
        guard let cut = element.screenshot().image.cgImage else { return 0 }
        let attachment = XCTAttachment(image: UIImage(cgImage: cut))
        attachment.lifetime = .keepAlways
        add(attachment)
        var pixels = [UInt8](repeating: 0, count: cut.width * cut.height)
        let context = CGContext(data: &pixels, width: cut.width, height: cut.height, bitsPerComponent: 8, bytesPerRow: cut.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
        context?.draw(cut, in: CGRect(x: 0, y: 0, width: cut.width, height: cut.height))
        return Double(pixels.max() ?? 0) / 255
    }

    /// With the capsule at the side it is over nothing, so nothing is kept back for it.
    @MainActor
    func testOnItsSideTheVerdictAndEveryRowAreDrawn() {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch("home3")
        XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 15))
        waitForTabs()
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        for row in ["home.verdict", "home.scan", "row.advanced"] {
            let frame = app.buttons[row].frame
            XCTAssertLessThanOrEqual(frame.maxY, app.frame.maxY, row)
            XCTAssertGreaterThan(brightest(app.buttons[row]), 0.8, "\(row) \(frame) is not drawn")
        }
        app.buttons["tab.history"].tap()
        XCTAssertTrue(app.buttons["history.row"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        let rows = app.buttons.matching(identifier: "history.row").allElementsBoundByIndex.filter { $0.frame.minY + 40 < app.frame.maxY }
        XCTAssertGreaterThan(rows.count, 1)
        for row in rows { XCTAssertGreaterThan(brightest(row), 0.6, "a row of History at \(row.frame) is not drawn") }
    }

    /// What is folded away, is another car's or is a page's name said twice is not there to be read.
    @MainActor
    func testOnlyWhatIsSeenIsRead() {
        let home = launch("home3")
        XCTAssertTrue(home.buttons["home.scan"].waitForExistence(timeout: 15))
        waitForTabs()
        XCTAssertEqual(home.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Land Cruiser'")).count, 0)
        XCTAssertLessThan(home.staticTexts.matching(NSPredicate(format: "label == 'A4 Prestige'")).count, 2)
        let result = launch("result")
        XCTAssertTrue(result.buttons["Done"].waitForExistence(timeout: 15))
        sleep(4)
        let tree = result.debugDescription
        for folded in ["Readings at scan", "label: 'Engine speed", "label: 'Then, "] { XCTAssertFalse(tree.contains(folded), "\(folded) is folded away and read") }
        for _ in 0..<3 { result.swipeUp() }
        sleep(1)
        for button in result.buttons.allElementsBoundByIndex where button.label.contains("Add a photo") {
            XCTAssertGreaterThanOrEqual(button.frame.height, 43, "a photo button as small as \(button.frame)")
        }
        let garage = launch("garage")
        XCTAssertTrue(garage.buttons["tab.garage"].waitForExistence(timeout: 15))
        XCTAssertEqual(garage.buttons["tab.garage"].descendants(matching: .button).count, 0, "a button inside the Garage tab")
    }

    /// Across the words, as across the cars: the next car comes, and no car is opened.
    @MainActor
    func testASidewaysFingerOverTheWordsTurnsTheGarage() {
        for extra in [[], ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]] {
            let app = launch("garage", extra)
            let bay = element(app, "garage.bay")
            XCTAssertTrue(bay.waitForExistence(timeout: 15))
            waitForTabs()
            let first = bay.label, y = min(bay.frame.maxY + 70, capsule(app).minY - 40)
            let at = app.coordinate(withNormalizedOffset: .zero)
            at.withOffset(CGVector(dx: 320, dy: y)).press(forDuration: 0.02, thenDragTo: at.withOffset(CGVector(dx: 70, dy: y)), withVelocity: .fast, thenHoldForDuration: 0)
            sleep(2)
            XCTAssertFalse(app.buttons["vehicle.done"].exists, "a swipe opened a car")
            XCTAssertNotEqual(bay.label, first, "the garage did not turn")
            // And a tap there still opens it.
            at.withOffset(CGVector(dx: 80, dy: y)).tap()
            XCTAssertTrue(app.buttons["vehicle.done"].waitForExistence(timeout: 5))
        }
    }

    // MARK: A vehicle

    @MainActor
    func testDoneStaysOnAVehicleAndItsPagesOpenFromTheirRows() {
        let app = launch("vehicle")
        let done = app.buttons["vehicle.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 15))
        sleep(2)
        let place = done.frame
        for (row, close) in [("vehicle.logbook", "Done"), ("vehicle.readiness", "Done"), ("vehicle.specs", "Done")] {
            let button = app.buttons[row]
            for _ in 0..<4 where !button.isHittable { app.swipeUp() }
            button.tap()
            XCTAssertTrue(app.buttons[close].firstMatch.waitForExistence(timeout: 5), row)
            sleep(1)
            // The one in front.
            let buttons = app.buttons.matching(NSPredicate(format: "label == %@", close)).allElementsBoundByIndex
            buttons.first { $0.isHittable && $0.identifier != "vehicle.done" }?.tap()
            sleep(1)
            XCTAssertTrue(done.isHittable, "\(row) did not close")
        }
        XCTAssertEqual(done.frame.minY, place.minY, accuracy: 1)
        done.tap()
        XCTAssertTrue(app.buttons["garage.add"].waitForExistence(timeout: 5))
    }
}
