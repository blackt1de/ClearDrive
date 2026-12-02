//
//  WideUITests.swift
//  ClearDriveUITests
//
//  The app laid out in containers of given sizes, on fixtures: nothing under the capsule, nothing
//  across the hinge, and nothing lost when the size changes while something is going on. Meant for
//  an iPad, whose window holds every size; on a phone the larger ones are drawn smaller.
//

import XCTest

final class WideUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
    }

    private static let cycle = "678x466,951x669,669x951,466x678,951x669"

    @MainActor
    private func launch(_ arguments: [String], size: String? = nil, cycle: String? = nil, hold: Double = 4, every: Double = 1.2) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        if let size { app.launchArguments += ["-containerSize", size] }
        if let cycle { app.launchArguments += ["-containerSizeCycle", cycle, "-containerSizeHold", "\(hold)", "-containerSizeSeconds", "\(every)"] }
        app.launch()
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// The container on the window, and how much smaller it is drawn.
    @MainActor
    private func container(_ app: XCUIApplication, _ width: CGFloat, _ height: CGFloat) -> (frame: CGRect, scale: CGFloat) {
        let window = app.windows.firstMatch.frame
        let scale = min(1, window.width / width, window.height / height)
        return (CGRect(x: window.midX - width * scale / 2, y: window.midY - height * scale / 2, width: width * scale, height: height * scale), scale)
    }

    /// Everything that can be read or pressed now: by kind, where, and what it says.
    @MainActor
    private func parts(_ app: XCUIApplication, in container: CGRect) throws -> [(frame: CGRect, name: String, isButton: Bool)] {
        var found: [(CGRect, String, Bool)] = []
        func walk(_ element: XCUIElementSnapshot) {
            // The keyboard, and the bar that comes with it, are the system's.
            if element.elementType == .keyboard || element.elementType == .toolbar || element.elementType == .tabBar && element.identifier.isEmpty && element.label == "Toolbar" { return }
            let isButton = element.elementType == .button || element.elementType == .textField || element.elementType == .switch
            let isText = element.elementType == .staticText
            if isButton || isText, !(element.identifier + element.label).isEmpty, !element.identifier.hasPrefix("assistant"), element.label != "Next keyboard", element.frame.width > 1, element.frame.height > 1,
               // A screen behind the one in front is listed as one part as large as all it draws. It is not there to press.
               element.frame.width <= container.width + 2, element.frame.height <= container.height + 2, container.contains(CGPoint(x: element.frame.midX, y: element.frame.midY)) {
                found.append((element.frame, element.identifier.isEmpty ? element.label : element.identifier, isButton))
            }
            // A button's own words are the button's.
            if !isButton { element.children.forEach(walk) }
        }
        walk(try app.snapshot())
        return found
    }

    /// Whether something found can be touched. The screens kept behind the one in front are listed too.
    @MainActor
    private func isInFront(_ app: XCUIApplication, _ part: (frame: CGRect, name: String, isButton: Bool)) -> Bool {
        let all = part.isButton ? app.descendants(matching: .any) : app.staticTexts
        let same = all.matching(NSPredicate(format: "identifier == %@ OR label == %@", part.name, part.name)).allElementsBoundByIndex
        return same.contains { abs($0.frame.midX - part.frame.midX) < 2 && abs($0.frame.midY - part.frame.midY) < 2 && $0.isHittable }
    }

    /// The gutter of a wide container, as the plan has it. Nil for one column.
    private func gutter(_ width: CGFloat, _ height: CGFloat, in frame: CGRect, _ scale: CGFloat) -> CGRect? {
        if width < 640 { return nil }
        if width >= height {
            let isShort = height < 540
            let middle = isShort ? (width - 78) * 0.47 : width / 2, clear: CGFloat = isShort ? 12 : 36
            return CGRect(x: frame.minX + (middle - clear / 2) * scale, y: frame.minY, width: clear * scale, height: frame.height)
        }
        return CGRect(x: frame.minX, y: frame.midY - 18 * scale, width: frame.width, height: 36 * scale)
    }

    private static let screens: [(name: String, arguments: [String], ready: String)] = [
        ("home", ["-app", "home3"], "home.scan"), ("connected", ["-app", "connected"], "home.scan"), ("first", ["-app", "first"], "first.connect"),
        ("scan", ["-app", "scan-wait"], "scan.cancel"), ("enter", ["-app", "enter"], "enter.find"), ("failed", ["-app", "fail-vin"], "scan.again"),
        ("result", ["-app", "result"], "results.verdict"), ("garage", ["-app", "garage"], "garage.add"), ("vehicle", ["-app", "vehicle"], "vehicle.done"),
        ("health", ["-app", "health"], "health.done"), ("history", ["-app", "history"], "history.filter")
    ]

    @MainActor
    private func check(_ width: CGFloat, _ height: CGFloat, extra: [String] = [], turned: Bool = false) throws {
        if turned { XCUIDevice.shared.orientation = .landscapeLeft }
        for screen in Self.screens {
            let app = launch(screen.arguments + extra, size: "\(Int(width))x\(Int(height))")
            XCTAssertTrue(element(app, screen.ready).waitForExistence(timeout: 20), screen.name)
            sleep(3)
            let name = "\(screen.name) \(Int(width))x\(Int(height))"
            let (frame, scale) = container(app, width, height)
            let all = try parts(app, in: frame)
            XCTAssertGreaterThan(all.count, 2, name)
            // A closed Duo turned does not fold across, so its history is one list; and over a level
            // hinge a list that scrolls passes it.
            let isList = screen.name == "history" && (height < 540 || height > width)
            if !isList, let gutter = gutter(width, height, in: frame, scale) {
                for part in all where part.frame.insetBy(dx: 1, dy: 1).intersects(gutter.insetBy(dx: 2 * scale, dy: 2 * scale)) {
                    XCTAssertFalse(isInFront(app, part), "\(name): \(part.name) \(part.frame) is in the gutter \(gutter)")
                }
            }
            // Whatever is in the container is whole across it.
            for part in all where part.isButton && (part.frame.minX < frame.minX - 1 || part.frame.maxX > frame.maxX + 1) {
                XCTAssertFalse(isInFront(app, part), "\(name): \(part.name) \(part.frame)")
            }
            let tabs = all.filter { $0.name.hasPrefix("tab.") }
            if tabs.count == 4, app.buttons["tab.car"].isHittable {
                let capsule = tabs.reduce(tabs[0].frame) { $0.union($1.frame) }
                XCTAssertTrue(frame.insetBy(dx: -1, dy: -1).contains(capsule), name)
                for tab in tabs { XCTAssertGreaterThanOrEqual(min(tab.frame.width, tab.frame.height) / scale, 43.5, "\(name): \(tab.name)") }
                for part in all where !part.name.hasPrefix("tab.") {
                    // Over one column what scrolls may go out under the capsule. At the side nothing may.
                    let isSide = capsule.height > capsule.width
                    if isSide, part.frame.intersects(capsule) { XCTAssertFalse(isInFront(app, part), "\(name): \(part.name) is under the capsule") }
                }
            }
            // The car's name, the verdict and the main button never share a place.
            let main = all.filter { ["home.verdict", "home.scan", "home.engine", "scan.stage", "results.verdict", "results.main", "scan.failure", "scan.again"].contains($0.name) }
            for (index, one) in main.enumerated() {
                for other in main.dropFirst(index + 1) where one.name != other.name && !one.frame.isEmpty && !other.frame.isEmpty {
                    XCTAssertFalse(one.frame.insetBy(dx: 1, dy: 2).intersects(other.frame.insetBy(dx: 1, dy: 2)), "\(name): \(one.name) over \(other.name)")
                }
            }
            let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            picture.name = name
            picture.lifetime = .keepAlways
            add(picture)
            app.terminate()
        }
    }

    @MainActor func testOuterUpright() throws { try check(466, 678) }
    @MainActor func testOuterTurned() throws { try check(678, 466) }
    @MainActor func testInnerTurned() throws { try check(669, 951) }
    @MainActor func testInner() throws { try check(951, 669, turned: true) }
    @MainActor func testTheSmallestPhone() throws { try check(320, 568) }
    @MainActor func testASplitIPad() throws { try check(372, 1100) }

    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    @MainActor func testOuterUprightAtTheLargestText() throws { try check(466, 678, extra: Self.largest) }
    @MainActor func testInnerAtTheLargestText() throws { try check(951, 669, extra: Self.largest, turned: true) }

    /// The whole window of this device, both ways.
    @MainActor
    func testTheWholeWindowBothWays() throws {
        for turned in [false, true] {
            XCUIDevice.shared.orientation = turned ? .landscapeLeft : .portrait
            for screen in Self.screens {
                let app = launch(screen.arguments)
                XCTAssertTrue(element(app, screen.ready).waitForExistence(timeout: 20), screen.name)
                sleep(2)
                let window = app.windows.firstMatch.frame, name = "\(screen.name) window \(turned ? "landscape" : "portrait")"
                let all = try parts(app, in: window)
                let isUpright = window.width >= 640 && window.width >= window.height && window.height >= 540
                for part in all where !part.name.hasPrefix("tab.") {
                    let crosses = isUpright && part.frame.insetBy(dx: 1, dy: 0).contains(CGPoint(x: window.midX, y: part.frame.midY))
                    let isCut = part.isButton && (part.frame.minX < -1 || part.frame.maxX > window.maxX + 1)
                    if crosses || isCut { XCTAssertFalse(isInFront(app, part), "\(name): \(part.name) \(part.frame)") }
                }
                let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                picture.name = name
                picture.lifetime = .keepAlways
                add(picture)
                app.terminate()
            }
        }
        XCUIDevice.shared.orientation = .portrait
    }

    /// At rest no row is under the capsule, and pressing one never goes to a tab.
    @MainActor
    private func checkRest(_ size: String?) throws {
        for (scene, rows) in [("home3", "home.scan"), ("connected", "home.scan"), ("history", "history.row"), ("settings", "")] {
            let app = launch(["-app", scene], size: size)
            XCTAssertTrue(app.buttons["tab.car"].waitForExistence(timeout: 20))
            sleep(3)
            let capsule = ["tab.car", "tab.garage", "tab.history", "tab.settings"].map { app.buttons[$0].frame }.reduce(app.buttons["tab.car"].frame) { $0.union($1) }
            // What scrolls ends above the capsule: what is past its end cannot be pressed there.
            if !rows.isEmpty {
                let page = app.scrollViews.containing(.button, identifier: rows).firstMatch
                XCTAssertTrue(page.exists, scene)
                XCTAssertLessThanOrEqual(page.frame.maxY, capsule.minY + 1, "\(scene) \(size ?? "window")")
            }
            if scene == "home3" {
                app.buttons["home.health"].tap()
                XCTAssertTrue(app.buttons["health.done"].waitForExistence(timeout: 5), "Car health opens, and not a tab")
            }
            if scene == "settings" {
                let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Adapter and scan problems'")).firstMatch
                row.tap()
                XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == 'OBD adapter not connecting'")).firstMatch.waitForExistence(timeout: 5)
                              || app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'OBD adapter not connecting'")).firstMatch.exists)
            }
            let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            picture.name = "rest \(scene) \(size ?? "window")"
            picture.lifetime = .keepAlways
            add(picture)
            app.terminate()
        }
    }

    @MainActor func testNoRowRestsUnderTheCapsule() throws { try checkRest(nil) }
    @MainActor func testNoRowRestsUnderTheCapsuleOnASmallPhone() throws { try checkRest("320x568") }
    @MainActor func testNoRowRestsUnderTheCapsuleOnTheOuterDisplay() throws { try checkRest("466x678") }

    /// On its side, where a phone has safe areas left and right, what turns by the page still lands
    /// on a page.
    @MainActor
    func testPagesLandOnTheirPlaceOnAPhoneOnItsSide() {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        func keep(_ name: String) {
            let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            picture.name = "\(name) landscape"
            picture.lifetime = .keepAlways
            add(picture)
        }
        let app = launch(["-app", "home3"])
        let hero = element(app, "car.hero")
        XCTAssertTrue(hero.waitForExistence(timeout: 15))
        sleep(2)
        hero.swipeLeft()
        sleep(2)
        XCTAssertTrue(hero.label.contains("Land Cruiser"), hero.label)
        keep("home second car")
        app.buttons["tab.garage"].tap()
        let bay = element(app, "garage.bay")
        XCTAssertTrue(bay.waitForExistence(timeout: 5))
        sleep(2)
        bay.swipeLeft()
        sleep(2)
        XCTAssertTrue(bay.label.contains("V70"), bay.label)
        keep("garage third car")
        app.terminate()
        let advanced = launch(["-advancedFixture", "live"])
        let tab = advanced.buttons["advanced.tab.2"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        sleep(2)
        XCTAssertTrue(tab.isSelected)
        keep("advanced tests")
    }

    // MARK: A size that changes

    /// A scan goes on: the same stage, the same clock, nothing asked for again.
    @MainActor
    func testAScanGoesOnAsTheSizeChanges() throws {
        let app = launch(["-app", "scan-wait"], cycle: Self.cycle)
        let stage = element(app, "scan.stage")
        XCTAssertTrue(stage.waitForExistence(timeout: 15))
        sleep(3)
        XCTAssertEqual(stage.label, "Working it out")
        func elapsed() -> Int? {
            for text in try! app.snapshot().texts() {
                if let time = text.split(separator: "\n").last?.split(separator: ":"), time.count == 2, let minutes = Int(time[0]), let seconds = Int(time[1]) { return minutes * 60 + seconds }
            }
            return nil
        }
        let before = try XCTUnwrap(elapsed())
        for _ in 0..<5 {
            sleep(2)
            XCTAssertEqual(stage.label, "Working it out")
            XCTAssertTrue(app.buttons["scan.cancel"].isHittable)
        }
        let after = try XCTUnwrap(elapsed())
        XCTAssertGreaterThanOrEqual(after, before + 9, "The clock was not started again")
        XCTAssertLessThan(after, before + 30)
        // It moves with the size, so a touch can come just where it was.
        for _ in 0..<4 where app.buttons["scan.cancel"].exists { app.buttons["scan.cancel"].tap() }
        XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 5))
    }

    /// A scan that ends while the size is changing ends once, in its own report.
    @MainActor
    func testAScanEndsWhileTheSizeChanges() {
        let app = launch(["-app", "scan-verdict"], cycle: Self.cycle, hold: 0, every: 0.7)
        let verdict = element(app, "results.verdict")
        XCTAssertTrue(verdict.waitForExistence(timeout: 20))
        XCTAssertTrue(verdict.label.contains("Stop driving"))
        sleep(5)
        XCTAssertTrue(verdict.exists)
        XCTAssertEqual(app.buttons.matching(identifier: "results.main").count, 1)
    }

    @MainActor
    func testAnOpenRowAndItsPlaceStay() {
        let app = launch(["-app", "result"], cycle: Self.cycle, hold: 9)
        let row = app.buttons["results.row.checked"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        sleep(2)
        XCTAssertEqual(row.value as? String, "Collapsed")
        row.tap()
        XCTAssertEqual(row.value as? String, "Expanded")
        for _ in 0..<5 {
            sleep(2)
            XCTAssertEqual(row.value as? String, "Expanded")
            XCTAssertTrue(app.buttons["Done"].firstMatch.exists)
        }
    }

    /// Scrolled down, the report stays scrolled in every size it can.
    @MainActor
    func testAScrolledReportStaysScrolled() {
        let app = launch(["-app", "result"], cycle: "678x466,320x568,678x466", hold: 8, every: 2.5)
        let more = app.buttons["results.row.more"], verdict = element(app, "results.verdict")
        XCTAssertTrue(more.waitForExistence(timeout: 15))
        let start = more.frame.minY, wide = verdict.frame
        app.scrollViews.firstMatch.swipeUp()
        sleep(1)
        let scrolled = more.frame.minY
        XCTAssertLessThan(scrolled, start - 40)
        // A row's place in one arrangement says nothing about its place in the other, so each is
        // only measured against itself. In the narrow one, the verdict is in the bar or under it
        // only when the page has scrolled.
        func isWide() -> Bool { verdict.exists && abs(verdict.frame.width - wide.width) < 1 && abs(verdict.frame.minX - wide.minX) < 1 }
        let gone = Date.now.addingTimeInterval(14)
        while isWide(), Date.now < gone { usleep(200_000) }
        XCTAssertFalse(isWide(), "it was never narrow")
        usleep(800_000)
        if !isWide() {
            // 320 by 568 stands in the middle of the screen; the verdict rests under the car, past its middle.
            XCTAssertLessThan(verdict.frame.minY, app.frame.midY, "back at the top in the narrow one")
        }
        let back = Date.now.addingTimeInterval(8)
        while !isWide(), Date.now < back { usleep(200_000) }
        XCTAssertTrue(isWide(), "it was never wide again")
        XCTAssertLessThan(more.frame.minY, start - 20, "back at the top in the wide one")
    }

    @MainActor
    func testASheetStaysOpenWithWhatWasDoneInIt() {
        let app = launch(["-app", "adapter-found"], cycle: Self.cycle, hold: 5)
        let help = app.buttons["adapter.help"]
        XCTAssertTrue(help.waitForExistence(timeout: 15))
        help.tap()
        let step = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Turn the ignition to ON'")).firstMatch
        XCTAssertTrue(step.waitForExistence(timeout: 5))
        for _ in 0..<5 {
            sleep(2)
            XCTAssertTrue(app.buttons["adapter.done"].exists)
            XCTAssertTrue(step.exists)
        }
    }

    @MainActor
    func testTheRulerKeepsItsDay() {
        let app = launch(["-app", "health"], cycle: Self.cycle, hold: 9)
        let ruler = element(app, "health.ruler")
        XCTAssertTrue(ruler.waitForExistence(timeout: 15))
        sleep(1)
        let newest = ruler.value as? String
        ruler.swipeRight()
        sleep(2)
        let day = ruler.value as? String
        XCTAssertNotEqual(day, newest)
        for _ in 0..<5 {
            sleep(2)
            XCTAssertEqual(ruler.value as? String, day)
        }
    }

    /// A finger holding the ruler while the container changes: it lands on a scan, the screen is whole.
    @MainActor
    func testTheRulerUnderAFinger() {
        let app = launch(["-app", "health"], cycle: "951x669,669x951", hold: 2, every: 1.2)
        let ruler = element(app, "health.ruler")
        XCTAssertTrue(ruler.waitForExistence(timeout: 15))
        let start = ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)), end = start.withOffset(CGVector(dx: 130, dy: 0))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: 60, thenHoldForDuration: 2)
        sleep(2)
        XCTAssertTrue(ruler.exists)
        XCTAssertTrue((ruler.value as? String)?.contains("scan") ?? false)
        XCTAssertTrue(element(app, "health.verdict").exists)
        XCTAssertTrue(app.buttons["health.done"].exists)
    }

    @MainActor
    func testWhatWasTypedStays() {
        let app = launch(["-app", "enter"], cycle: "466x678,951x669,678x466", hold: 12, every: 1.5)
        let make = element(app, "enter.make")
        XCTAssertTrue(make.waitForExistence(timeout: 15))
        make.tap()
        make.typeText("Audi")
        for _ in 0..<6 {
            sleep(2)
            XCTAssertEqual(make.value as? String, "Audi")
        }
        XCTAssertTrue(app.buttons["scan.cancel"].exists)
    }

    /// The list and the report: together where there is room, the chosen one over the list where not.
    @MainActor
    func testHistoryKeepsTheChosenScan() {
        let app = launch(["-app", "history"], size: "951x669")
        let rows = app.buttons.matching(identifier: "history.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 15))
        let verdict = element(app, "results.verdict")
        XCTAssertTrue(verdict.waitForExistence(timeout: 5), "The newest scan is beside its list")
        XCTAssertFalse(app.buttons["Done"].exists)
        let first = verdict.label
        rows.element(boundBy: 1).tap()
        sleep(1)
        XCTAssertNotEqual(element(app, "results.verdict").label, first)
        XCTAssertTrue(rows.firstMatch.isHittable)
        XCTAssertTrue(rows.element(boundBy: 1).isSelected)
        app.terminate()

        // Put there by the app, it does not cover the list in one column. Chosen, it does.
        let cycled = launch(["-app", "history"], cycle: "951x669,466x678", hold: 6, every: 5)
        XCTAssertTrue(element(cycled, "results.verdict").waitForExistence(timeout: 15))
        sleep(12)
        XCTAssertTrue(cycled.buttons.matching(identifier: "history.row").firstMatch.isHittable)
    }

    @MainActor
    func testAdvancedKeepsItsPage() {
        let app = launch(["-advancedFixture", "live"], cycle: Self.cycle, hold: 6)
        let tab = app.buttons["advanced.tab.2"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        for _ in 0..<5 {
            sleep(2)
            XCTAssertTrue(tab.isSelected)
            XCTAssertTrue(app.buttons["advanced.share"].exists)
        }
    }

    @MainActor
    func testTheSideCapsuleGoesEverywhere() {
        let app = launch(["-app", "home3"], size: "678x466")
        XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 15))
        app.buttons["tab.garage"].tap()
        XCTAssertTrue(app.buttons["garage.add"].waitForExistence(timeout: 5))
        app.buttons["tab.history"].tap()
        XCTAssertTrue(app.buttons["history.row"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["tab.settings"].tap()
        XCTAssertTrue(app.staticTexts["Settings"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["tab.car"].tap()
        // The report opens beside its car, and its own tab is the way back from it.
        element(app, "home.verdict").tap()
        XCTAssertTrue(element(app, "results.verdict").waitForExistence(timeout: 5))
        app.buttons["tab.car"].tap()
        XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 5))
        // The garage turns in the deep room too.
        app.buttons["tab.garage"].tap()
        let bay = element(app, "garage.bay")
        XCTAssertTrue(bay.waitForExistence(timeout: 5))
        bay.swipeLeft()
        sleep(1)
        XCTAssertTrue(bay.label.contains("Land Cruiser"), bay.label)
    }

    /// What has gone under the car's half cannot be pressed, and what is in sight can, scrolled or not.
    @MainActor
    func testScrolledRowsAnswerBesideAStillCar() {
        let app = launch(["-app", "result"], size: "678x466")
        let verdict = element(app, "results.verdict")
        XCTAssertTrue(verdict.waitForExistence(timeout: 15))
        sleep(1)
        let place = verdict.frame
        let more = app.buttons["results.row.more"]
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.55)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.4)))
        sleep(1)
        XCTAssertEqual(verdict.frame.minY, place.minY, accuracy: 1.5, "The car's side stays")
        XCTAssertTrue(more.isHittable)
        more.tap()
        XCTAssertTrue(app.buttons["Back"].waitForExistence(timeout: 5))
        app.buttons["Back"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["home.scan"].waitForExistence(timeout: 5))
    }
}

private extension XCUIElementSnapshot {
    func texts() -> [String] { (elementType == .staticText ? [label] : []) + children.flatMap { $0.texts() } }
}
