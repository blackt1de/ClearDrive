//
//  AccountUITests.swift
//  ClearDriveUITests
//
//  Sign-in in a development build, from Settings to deleting the account, on the test account:
//  no network, no Apple, nothing typed. Fixture cars only.
//

import XCTest

final class AccountUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
    }

    @MainActor
    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-serverURL", "http://127.0.0.1:9"] + arguments
        app.launch()
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @MainActor
    private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func settings(_ arguments: [String] = []) -> XCUIApplication {
        let app = launch(["-app", "home"] + arguments)
        let tab = app.buttons["tab.settings"]
        XCTAssertTrue(tab.waitForExistence(timeout: 30))
        tab.tap()
        XCTAssertTrue(app.buttons["Adapter"].firstMatch.waitForExistence(timeout: 10) || app.staticTexts["Adapter"].firstMatch.exists)
        sleep(2)
        return app
    }

    @MainActor
    private func text(_ app: XCUIApplication, _ start: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    /// The button, brought into reach if it is further down.
    @MainActor
    private func press(_ app: XCUIApplication, _ start: String) {
        let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), start)
        for _ in 0..<8 where !button.isHittable || button.frame.maxY > app.frame.height - 130 { app.swipeUp(velocity: .slow) }
        button.tap()
    }

    @MainActor
    private func answer(_ app: XCUIApplication, _ title: String) {
        let apple = element(app, "account.apple")
        XCTAssertTrue(apple.waitForExistence(timeout: 10))
        for _ in 0..<6 where !apple.isHittable || apple.frame.maxY > app.frame.height - 130 { app.swipeUp(velocity: .slow) }
        apple.tap()
        let question = app.alerts["Test account"]
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        if title == "Sign in" { shoot("question") }
        question.buttons[title].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testTheWholeWay() {
        let app = settings()
        let row = element(app, "account.row")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("Sign in"), row.label)
        XCTAssertTrue(row.label.contains("Test account, nothing leaves this phone"), row.label)
        XCTAssertLessThan(row.frame.minY, app.frame.height * 0.3, "at the very top")
        shoot("settings signed out")
        row.tap()
        XCTAssertTrue(element(app, "account.apple").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "account.test").exists)
        XCTAssertEqual(app.secureTextFields.count + app.textFields.count, 0, "nothing to type")
        sleep(1)
        shoot("signed out")

        answer(app, "Cancel")
        XCTAssertTrue(text(app, "Sign-in was cancelled").waitForExistence(timeout: 5))
        sleep(1)
        shoot("cancelled")
        answer(app, "Let it fail")
        XCTAssertTrue(text(app, "Sign in with Apple did not finish").waitForExistence(timeout: 5))
        sleep(1)
        shoot("failed")
        answer(app, "Sign in")
        XCTAssertTrue(text(app, "No backup yet").waitForExistence(timeout: 10))
        sleep(1)
        shoot("signed in")

        press(app, "Back up now")
        XCTAssertTrue(text(app, "Backed up").waitForExistence(timeout: 10))
        sleep(1)
        shoot("backed up")

        press(app, "Restore on this phone")
        XCTAssertTrue(app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 10))
        sleep(1)
        shoot("restore")
        app.buttons["Cancel"].firstMatch.tap()
        sleep(1)

        press(app, "Sign out")
        let out = app.alerts["Sign out?"]
        XCTAssertTrue(out.waitForExistence(timeout: 5))
        shoot("sign out")
        out.buttons["Sign out"].tap()
        XCTAssertTrue(element(app, "account.apple").waitForExistence(timeout: 10))
        sleep(1)

        // Back in: the backup is still there.
        answer(app, "Sign in")
        XCTAssertTrue(text(app, "Last backup").waitForExistence(timeout: 10))
        sleep(1)
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertTrue(row.label.contains("Signed in") && row.label.contains("Last backup"), row.label)
        shoot("settings signed in")
        row.tap()
        sleep(1)

        press(app, "Delete account")
        XCTAssertTrue(app.staticTexts["Step 1 of 2"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "account.test").exists)
        sleep(1)
        shoot("delete 1")
        press(app, "Continue")
        XCTAssertTrue(app.staticTexts["This cannot be undone"].waitForExistence(timeout: 5))
        sleep(1)
        shoot("delete 2")
        press(app, "Delete account and backup")
        XCTAssertTrue(text(app, "Your account and its backup are gone").waitForExistence(timeout: 10))
        sleep(1)
        shoot("deleted")
        answer(app, "Sign in")
        XCTAssertTrue(text(app, "No backup yet").waitForExistence(timeout: 10), "the backup went with it")
    }

    @MainActor
    func testTheServerAway() {
        let app = settings()
        element(app, "account.row").tap()
        XCTAssertTrue(element(app, "account.apple").waitForExistence(timeout: 10))
        sleep(1)
        for (state, words) in [("Cannot be reached", "ClearDrive's account server could not be reached"), ("Has no accounts", "Accounts are not working right now")] {
            let server = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Test server'")).firstMatch
            for _ in 0..<8 where !server.isHittable || server.frame.maxY > app.frame.height - 130 { app.swipeUp(velocity: .slow) }
            server.tap()
            app.buttons[state].firstMatch.tap()
            XCTAssertTrue(text(app, words).waitForExistence(timeout: 10), words)
            XCTAssertTrue(element(app, "account.again").waitForExistence(timeout: 5))
            XCTAssertFalse(element(app, "account.apple").exists, "a button that could not work")
            sleep(1)
            shoot(state)
        }
    }

    @MainActor
    func testYourDataLeadsThere() {
        let app = settings()
        press(app, "Your data")
        XCTAssertTrue(text(app, "On this phone").waitForExistence(timeout: 10))
        press(app, "Account")
        XCTAssertTrue(element(app, "account.apple").waitForExistence(timeout: 10))
        shoot("from your data")
    }

    /// What Release shows: nothing of it, anywhere.
    @MainActor
    func testOffShowsNothing() {
        let app = settings(["-accountOff", "YES"])
        XCTAssertFalse(element(app, "account.row").exists)
        XCTAssertFalse(app.debugDescription.contains("Sign in"))
        XCTAssertFalse(app.debugDescription.contains("Test account"))
        shoot("settings off")
        press(app, "Your data")
        XCTAssertTrue(text(app, "On this phone").waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Account'")).firstMatch.exists)
        XCTAssertFalse(app.debugDescription.contains("Test account"))
        shoot("your data off")
    }

    /// The first-run step: skippable, and signed in from it.
    @MainActor
    func testTheStep() {
        var app = launch(["-app", "first", "-accountDemo", "step"])
        let later = app.buttons["account.step.later"]
        XCTAssertTrue(later.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["account.step.skip"].isHittable)
        XCTAssertTrue(element(app, "account.test").exists)
        sleep(2)
        shoot("step")
        later.tap()
        XCTAssertTrue(app.staticTexts["Finished"].waitForExistence(timeout: 5))
        app.terminate()

        app = launch(["-app", "first", "-accountDemo", "step"])
        XCTAssertTrue(app.buttons["account.step.skip"].waitForExistence(timeout: 20))
        app.buttons["account.step.skip"].tap()
        XCTAssertTrue(app.staticTexts["Finished"].waitForExistence(timeout: 5))
        app.terminate()

        app = launch(["-app", "first", "-accountDemo", "step"])
        XCTAssertTrue(app.buttons["account.step.later"].waitForExistence(timeout: 20))
        sleep(1)
        answer(app, "Cancel")
        XCTAssertTrue(text(app, "Sign-in was cancelled").waitForExistence(timeout: 5))
        sleep(1)
        shoot("step cancelled")
        answer(app, "Sign in")
        XCTAssertTrue(app.staticTexts["You're signed in"].waitForExistence(timeout: 10))
        sleep(1)
        shoot("step signed in")
        app.buttons["account.step.done"].tap()
        XCTAssertTrue(app.staticTexts["Finished"].waitForExistence(timeout: 5))
    }

    /// Every screen of it at the largest text.
    @MainActor
    func testLargestText() {
        let large = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        var app = launch(["-app", "first", "-accountDemo", "step"] + large)
        XCTAssertTrue(app.buttons["account.step.later"].waitForExistence(timeout: 20))
        sleep(2)
        shoot("AX5 step")
        app.terminate()
        app = settings(large)
        shoot("AX5 settings")
        let row = element(app, "account.row")
        row.tap()
        XCTAssertTrue(element(app, "account.test").waitForExistence(timeout: 10))
        sleep(2)
        shoot("AX5 signed out")
        answer(app, "Sign in")
        XCTAssertTrue(text(app, "No backup yet").waitForExistence(timeout: 10))
        sleep(1)
        shoot("AX5 signed in")
        press(app, "Back up now")
        XCTAssertTrue(text(app, "Backed up").waitForExistence(timeout: 10))
        sleep(1)
        shoot("AX5 backed up")
        press(app, "Delete account")
        XCTAssertTrue(app.staticTexts["Step 1 of 2"].waitForExistence(timeout: 5))
        sleep(1)
        shoot("AX5 delete")
        press(app, "Continue")
        sleep(1)
        shoot("AX5 delete 2")
    }
}
