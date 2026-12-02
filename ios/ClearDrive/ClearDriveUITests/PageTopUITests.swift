//
//  PageTopUITests.swift
//  ClearDriveUITests
//
//  The one top of every quieter page, by touch, and forms over the keyboard at the largest text.
//

import XCTest

final class PageTopUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
    }

    @MainActor
    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    @MainActor
    private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    /// Privacy Policy and Terms are left out: they are on the web, and a test opens nothing there.
    /// Every page Settings opens has Back in one place, a full-size target, its row's own name, and
    /// nothing reaches the clock however far it is scrolled.
    @MainActor
    func testEveryPageOfSettingsHasTheSameTop() {
        let app = launch(["-app", "settings"])
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Units'")).firstMatch.waitForExistence(timeout: 20))
        var place: CGRect?
        for title in ["Service", "Adapter and scan problems", "About ClearDrive", "Your privacy", "Your data"] {
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
            for _ in 0..<8 where !row.isHittable { app.swipeUp(velocity: .slow) }
            for _ in 0..<8 where !row.isHittable { app.swipeDown(velocity: .slow) }
            sleep(1)
            row.tap()
            let back = app.buttons["page.back"]
            XCTAssertTrue(back.waitForExistence(timeout: 8), title)
            sleep(1)
            XCTAssertTrue(app.staticTexts[title].exists || app.navigationBars[title].exists, title)
            XCTAssertGreaterThanOrEqual(back.frame.width, 44, title)
            XCTAssertGreaterThanOrEqual(back.frame.height, 44, title)
            if let place { XCTAssertEqual(back.frame.midY, place.midY, accuracy: 1, title); XCTAssertEqual(back.frame.minX, place.minX, accuracy: 1, title) }
            place = back.frame
            app.swipeUp()
            sleep(1)
            shoot("scrolled \(title)")
            XCTAssertEqual(back.frame.midY, place!.midY, accuracy: 1, "\(title) keeps its top")
            back.tap()
            XCTAssertTrue(back.waitForNonExistence(timeout: 5), title)
        }
    }

    /// A pushed page goes back with a drag from its edge, as anywhere on the phone.
    @MainActor
    func testAPageIsDraggedBack() {
        let app = launch(["-app", "settings"])
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Service'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        sleep(1)
        row.tap()
        let back = app.buttons["page.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        sleep(1)
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
        XCTAssertTrue(back.waitForNonExistence(timeout: 5))
    }

    /// The field and the button are both in sight over the keyboard, at the largest text.
    @MainActor
    private func checkTyping(_ fixture: String, field id: String, save: String, _ extra: [String] = largest) throws {
        let app = launch(["-formsFixture", fixture] + extra)
        let field = app.textFields[id].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), id)
        sleep(1)
        for _ in 0..<6 where !field.isHittable || field.frame.midY > app.buttons[save].firstMatch.frame.minY - 24 { app.swipeUp(velocity: .slow) }
        field.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        sleep(2)
        let intro = app.buttons["Continue"]
        if intro.exists { intro.tap(); sleep(1) }
        shoot("typing \(fixture)")
        // A simulator with the Mac's keyboard attached shows none of its own, so Done is rightly not there.
        try XCTSkipIf(keyboard.frame.minY >= app.frame.maxY - 1 || keyboard.frame.height < 60, "No keyboard on the screen: a hardware one is attached to this simulator")
        let button = app.buttons[save].firstMatch, top = app.buttons["page.close"]
        XCTAssertTrue(button.exists, save)
        XCTAssertLessThanOrEqual(button.frame.maxY, keyboard.frame.minY + 1, "\(fixture): the button is over the keyboard")
        XCTAssertGreaterThanOrEqual(button.frame.height, 44)
        XCTAssertLessThanOrEqual(field.frame.maxY, button.frame.minY + 4, "\(fixture): the field is over the button")
        XCTAssertGreaterThanOrEqual(field.frame.minY, top.frame.maxY - 4, "\(fixture): the field is under the bar")
        XCTAssertTrue(app.buttons["keyboard.done"].isHittable)
        app.buttons["keyboard.done"].tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertTrue(button.isHittable)
    }

    @MainActor func testMileageOverTheKeyboard() throws { try checkTyping("mileage", field: "mileage.field", save: "sheet.save") }
    @MainActor func testOilOverTheKeyboard() throws { try checkTyping("oil", field: "mileage.field", save: "sheet.save") }
    @MainActor func testServiceOverTheKeyboard() throws { try checkTyping("log", field: "log.cost", save: "sheet.save") }
    @MainActor func testIntervalOverTheKeyboard() throws { try checkTyping("interval", field: "interval.months", save: "interval.save") }
    @MainActor func testEntryOverTheKeyboard() throws { try checkTyping("entry", field: "logbook.amount", save: "logbook.save") }

    /// The pages a car opens have Done in one place, and it closes them.
    @MainActor
    func testEveryPageOfACarHasTheSameTop() {
        let app = launch(["-app", "vehicle", "-serverURL", "http://127.0.0.1:1"])
        var place: CGRect?
        for (id, title) in [("vehicle.history", "Service"), ("vehicle.log", "Log a service"), ("vehicle.readings", "Readings over time"), ("vehicle.readiness", "Emissions readiness"),
                            ("vehicle.recalls", "Recalls"), ("vehicle.logbook", "Logbook")] {
            let row = app.buttons[id]
            XCTAssertTrue(row.waitForExistence(timeout: 20), id)
            for _ in 0..<6 where !row.isHittable { app.swipeUp(velocity: .slow) }
            sleep(1)
            row.tap()
            let close = app.buttons["page.close"]
            XCTAssertTrue(close.waitForExistence(timeout: 8), title)
            sleep(2)
            shoot("car \(title)")
            XCTAssertTrue(app.staticTexts[title].exists, title)
            XCTAssertGreaterThanOrEqual(close.frame.height, 44)
            if let place { XCTAssertEqual(close.frame.midY, place.midY, accuracy: 1, title); XCTAssertEqual(close.frame.maxX, place.maxX, accuracy: 1, title) }
            place = close.frame
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5), title)
        }
    }

    /// A question is written on one line over the keyboard. Nothing is sent.
    @MainActor
    func testAQuestionIsWrittenOverTheKeyboard() {
        let app = launch(["-resultsFixture", "everything", "-serverURL", "http://127.0.0.1:1"])
        let row = app.descendants(matching: .any)["results.row.ask"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        sleep(2)
        for _ in 0..<10 where !row.isHittable { app.swipeUp() }
        row.tap()
        let field = app.descendants(matching: .any)["ask.field"].firstMatch, send = app.buttons["Send question"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        sleep(1)
        shoot("ask")
        XCTAssertEqual(field.label, "Your question")
        XCTAssertFalse(send.isEnabled)
        field.tap()
        sleep(1)
        field.typeText("Can I drive home?")
        shoot("ask typed")
        XCTAssertTrue(send.isEnabled)
        XCTAssertGreaterThanOrEqual(send.frame.width, 44)
        XCTAssertLessThanOrEqual(send.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
    }

    /// On its side: the way out is in reach on every page, and the button over the keyboard.
    @MainActor
    func testPagesOnTheirSide() {
        XCUIDevice.shared.orientation = .landscapeLeft
        for page in ["log", "entry", "interval", "mileage", "recalls-list", "logbook", "report", "vin", "vin-typed", "service", "intervals", "readings", "readiness", "service-none", "history", "support", "setaside"] {
            let app = launch(["-formsFixture", page])
            sleep(3)
            let close = app.buttons[page.hasPrefix("vin") ? "vin.cancel" : "page.close"]
            if close.waitForExistence(timeout: 2) { XCTAssertTrue(close.isHittable, page) }
            shoot("side \(page)")
            let save = app.buttons["sheet.save"]
            if page == "log" {
                let field = app.textFields["log.mileage"]
                field.tap()
                sleep(2)
                shoot("side typing \(page)")
                XCTAssertTrue(save.isHittable)
                XCTAssertTrue(field.isHittable, "the field is in sight")
            }
            app.terminate()
        }
        XCUIDevice.shared.orientation = .portrait
    }

    /// The button says what is missing until it is there.
    @MainActor
    func testTheButtonSaysWhatIsMissing() {
        let app = launch(["-formsFixture", "due-none"])
        let row = app.buttons["service.due.Oil Change"]
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        sleep(1)
        row.tap()
        let button = app.buttons["interval.save"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        let miles = app.textFields["interval.distance"], months = app.textFields["interval.months"]
        sleep(1)
        XCTAssertEqual(miles.label, "Miles between services")
        months.tap()
        sleep(1)
        XCTAssertFalse(button.isEnabled)
        XCTAssertEqual(button.label, "Enter miles or months")
        XCTAssertEqual(months.value as? String, "Not set")
        months.typeText("6")
        XCTAssertTrue(button.isEnabled)
        XCTAssertEqual(button.label, "Save")
    }
}
