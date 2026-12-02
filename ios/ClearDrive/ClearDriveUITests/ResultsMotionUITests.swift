//
//  ResultsMotionUITests.swift
//  ClearDriveUITests
//
//  The results screen moved by hand: slow and fast scrolling, rows opened and dragged back,
//  a new photo carried in. Each ends where it should. Set OWNER_PHOTO to a cut-out's path to
//  use that picture; otherwise a labelled stand-in is used.
//

import XCTest

final class ResultsMotionUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        // The launch tests can leave the device turned.
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
    }

    private var ownerPhoto: String? { ProcessInfo.processInfo.environment["OWNER_PHOTO"].flatMap { $0.isEmpty ? nil : $0 } }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-resultsFixture", ownerPhoto == nil ? "photo" : "stop-a4"] + extra
        if let ownerPhoto, !extra.contains("-resultsReviewPhoto") { app.launchArguments += ["-resultsOwnerPhoto", ownerPhoto] }
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["results.verdict"].waitForExistence(timeout: 10))
        sleep(2)
        return app
    }

    private func drag(_ app: XCUIApplication, from: CGFloat, to: CGFloat, speed: CGFloat) {
        let window = app.windows.firstMatch
        let x = 0.5
        window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: from))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: to)),
                   withVelocity: XCUIGestureVelocity(speed), thenHoldForDuration: 0.3)
    }

    @MainActor
    func testScrollCollapsesAndExpands() {
        let app = launch()
        let done = app.buttons["Done"]
        drag(app, from: 0.75, to: 0.55, speed: 160)
        drag(app, from: 0.75, to: 0.45, speed: 160)
        XCTAssertTrue(done.isHittable)
        drag(app, from: 0.45, to: 0.85, speed: 200)
        drag(app, from: 0.8, to: 0.3, speed: 2400)
        sleep(1)
        XCTAssertTrue(done.isHittable)
        drag(app, from: 0.3, to: 0.85, speed: 2400)
        drag(app, from: 0.3, to: 0.6, speed: 600)
        sleep(1)
        XCTAssertTrue(app.descendants(matching: .any)["results.verdict"].isHittable)
    }

    @MainActor
    func testRowOpensAndIsDraggedBack() {
        let app = launch()
        // A short part opens under its row, with the car still there, and closes again.
        let short = app.buttons[ownerPhoto == nil ? "results.row.checked" : "results.row.cost"]
        short.tap()
        sleep(2)
        XCTAssertEqual(short.value as? String, "Expanded")
        XCTAssertTrue(app.buttons["Done"].isHittable)
        if ownerPhoto != nil {
            app.buttons["results.row.ifIgnored"].tap()
            sleep(3)
            app.buttons["results.row.ifIgnored"].tap()
            sleep(1)
        }
        short.tap()
        sleep(1)
        XCTAssertEqual(short.value as? String, "Collapsed")
        // A page grows out of its row and is dragged back from the edge.
        let row = app.buttons[ownerPhoto == nil ? "results.row.more" : "results.row.why"]
        row.tap()
        XCTAssertTrue(app.buttons["Back"].waitForExistence(timeout: 5))
        sleep(2)
        app.buttons["Back"].tap()
        sleep(2)
        row.tap()
        sleep(2)
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.55)))
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        sleep(1)
        if ownerPhoto != nil {
            app.buttons["results.main"].tap()
            sleep(2)
            app.buttons["Done"].firstMatch.tap()
            sleep(2)
        }
        XCTAssertTrue(app.descendants(matching: .any)["results.verdict"].isHittable)
    }

    @MainActor
    func testANewPhotoIsCarriedIn() throws {
        guard let picture = ownerPhoto else { throw XCTSkip("Set OWNER_PHOTO to a cut-out to run this.") }
        let app = launch(["-resultsReviewPhoto", picture, "-resultsOpen", "addPhoto"])
        let use = app.buttons["Use this photo"]
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        sleep(1)
        use.tap()
        XCTAssertTrue(app.buttons["results.main"].waitForExistence(timeout: 5))
        sleep(2)
        XCTAssertFalse(app.buttons["Add a photo of your car"].exists)
    }
}
