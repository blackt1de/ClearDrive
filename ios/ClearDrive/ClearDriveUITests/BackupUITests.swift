//
//  BackupUITests.swift
//  ClearDriveUITests
//
//  The backup by touch, on the fixture root: locked with a passphrase, saved through Files, all
//  of it deleted, opened again with the passphrase and brought back. Nothing leaves the simulator.
//

import XCTest

final class BackupUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
    }

    @MainActor
    private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func element(_ app: XCUIApplication, containing words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    @MainActor
    private func button(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", words)).firstMatch
    }

    /// Scrolls the page until it can be touched.
    @MainActor
    private func reach(_ element: XCUIElement, _ app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), element.description)
        for _ in 0..<8 where !element.isHittable { app.swipeUp(velocity: .slow) }
        for _ in 0..<4 where !element.isHittable { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(element.isHittable, element.description)
    }

    @MainActor
    private func type(_ words: String, into field: XCUIElement, _ app: XCUIApplication) {
        reach(field, app)
        field.tap()
        sleep(1)
        // The phone may offer a password of its own.
        for offer in ["Not Now", "Choose My Own Password", "Close"] where app.buttons[offer].exists { app.buttons[offer].tap(); sleep(1) }
        let intro = app.buttons["Continue"]
        if intro.exists { intro.tap(); sleep(1) }
        field.typeText(words)
    }

    @MainActor
    func testABackupIsSavedLockedAndRestoredByTouch() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-app", "settings"]
        app.launch()
        let data = button(app, "Your data")
        reach(data, app)
        data.tap()
        XCTAssertTrue(element(app, containing: "On this phone").waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["page.back"].exists)
        let held = element(app, containing: " scans").label
        shoot("1 your data")

        // Saved, locked.
        let save = button(app, "Save a backup file")
        reach(save, app)
        save.tap()
        let fields = app.secureTextFields
        XCTAssertTrue(fields["Passphrase"].waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertFalse(app.buttons["backup.save"].isEnabled)
        type("short", into: fields["Passphrase"], app)
        XCTAssertEqual(fields["Passphrase"].value as? String, "5 characters")
        // Return goes on to the second.
        app.typeText(" words make it long\n")
        sleep(1)
        fields["The same again"].typeText("short words make it long")
        shoot("2 typed")
        // The button is over the keyboard.
        let main = app.buttons["backup.save.typing"]
        XCTAssertTrue(main.isEnabled)
        XCTAssertTrue(main.isHittable)
        main.tap()
        let put = app.buttons["Save"].firstMatch
        XCTAssertTrue(put.waitForExistence(timeout: 30), "the Files page did not open")
        sleep(2)
        shoot("3 files")
        let name = app.textFields.firstMatch.exists ? app.textFields.firstMatch.value as? String : nil
        put.tap()
        let replace = app.buttons["Replace"]
        if replace.waitForExistence(timeout: 3) { replace.tap() }
        XCTAssertTrue(element(app, containing: "Backup saved").waitForExistence(timeout: 15))
        sleep(1)
        shoot("4 saved")
        app.buttons["page.back"].tap()

        // All of it deleted.
        let erase = button(app, "Delete everything")
        sleep(1)
        reach(erase, app)
        erase.tap()
        sleep(1)
        let last = app.buttons.matching(NSPredicate(format: "label == 'Delete everything'")).firstMatch
        reach(last, app)
        last.tap()
        let yes = app.alerts.buttons["Delete everything"]
        XCTAssertTrue(yes.waitForExistence(timeout: 5))
        yes.tap()
        XCTAssertTrue(element(app, containing: "Everything is deleted").waitForExistence(timeout: 15))
        shoot("5 deleted")
        app.buttons["page.back"].tap()
        XCTAssertTrue(element(app, containing: "Nothing is saved on this phone yet").waitForExistence(timeout: 10))
        sleep(1)

        // Brought back.
        let restore = button(app, "Restore a backup")
        reach(restore, app)
        restore.tap()
        sleep(3)
        shoot("6 choose")
        let file = app.cells.matching(NSPredicate(format: "label CONTAINS[c] 'cleardrive'")).firstMatch
        if !file.waitForExistence(timeout: 5) {
            for place in ["Browse", "On My iPhone", "On My iPad"] where app.buttons[place].exists { app.buttons[place].tap(); sleep(1) }
            if app.cells["On My iPhone"].exists { app.cells["On My iPhone"].tap(); sleep(1) }
        }
        XCTAssertTrue(file.waitForExistence(timeout: 10), "the saved file \(name ?? "") is not listed")
        file.tap()
        sleep(1)
        if app.buttons["Open"].exists, app.buttons["Open"].isHittable { app.buttons["Open"].tap() }
        XCTAssertTrue(element(app, containing: "This backup is locked").waitForExistence(timeout: 15))
        sleep(1)
        shoot("7 locked")
        type("not the passphrase", into: app.secureTextFields["Passphrase"], app)
        app.buttons["restore.open"].firstMatch.tap()
        XCTAssertTrue(element(app, containing: "That did not open it").waitForExistence(timeout: 30))
        shoot("8 wrong")
        let again = app.secureTextFields["Passphrase"]
        reach(again, app)
        again.tap()
        again.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30))
        again.typeText("short words make it long")
        app.buttons["restore.open"].firstMatch.tap()
        XCTAssertTrue(element(app, containing: "Saved ").waitForExistence(timeout: 30))
        sleep(1)
        shoot("9 what is in it")
        let add = app.buttons["restore.main"].firstMatch
        reach(add, app)
        XCTAssertEqual(add.label, "Add to this phone")
        add.tap()
        XCTAssertTrue(element(app, containing: "Added to this phone").waitForExistence(timeout: 20))
        sleep(1)
        shoot("10 restored")
        app.buttons["page.close"].tap()
        XCTAssertTrue(element(app, containing: "On this phone").waitForExistence(timeout: 10))
        XCTAssertEqual(element(app, containing: " scans").label, held)
        shoot("11 back")

        // Left as it was found.
        reach(erase, app)
        erase.tap()
        sleep(1)
        reach(last, app)
        last.tap()
        XCTAssertTrue(yes.waitForExistence(timeout: 5))
        yes.tap()
        XCTAssertTrue(element(app, containing: "Everything is deleted").waitForExistence(timeout: 15))
    }
}
