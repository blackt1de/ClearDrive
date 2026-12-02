//
//  ReleaseTests.swift
//  ClearDriveTests
//
//  What a release is made from: the server's address from the build, no template database, no made-up
//  data outside development builds, and forms that can be read before a keyboard covers them.
//

import XCTest
@testable import ClearDrive

@MainActor
final class ReleaseTests: XCTestCase {
    private func source() throws -> [(name: String, text: String)] {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "ClearDrive")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        try XCTSkipIf(files.isEmpty, "The source is not on this machine.")
        return try files.map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    /// The same address as before, from the build and not from code.
    func testTheServersAddressIsTheBuilds() throws {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: ServerAddress.infoKey) as? String, "https://api.cleardriveapp.com")
        XCTAssertEqual(ServerAddress.standard(), "https://api.cleardriveapp.com")
        XCTAssertEqual(ServerAddress.standard(in: Bundle(for: ReleaseTests.self)), "", "none is made up")
        for file in try source() { XCTAssertFalse(file.text.contains("https://api."), file.name) }
    }

    /// An address somebody set stays, under the same name.
    func testASavedAddressIsKept() {
        let defaults = UserDefaults(suiteName: "ServerAddressTests")!
        defaults.removePersistentDomain(forName: "ServerAddressTests")
        defer { defaults.removePersistentDomain(forName: "ServerAddressTests") }
        XCTAssertEqual(ServerAddress.current(defaults: defaults), ServerAddress.standard())
        defaults.set("http://10.0.0.2:8000", forKey: "serverURL")
        XCTAssertEqual(ServerAddress.current(defaults: defaults), "http://10.0.0.2:8000")
    }

    func testThereIsNoTemplateDatabase() throws {
        XCTAssertNil(Bundle.main.url(forResource: "ClearDrive", withExtension: "momd"))
        for file in try source() {
            XCTAssertFalse(file.text.contains("import CoreData"), file.name)
            // Nothing stops the app on purpose outside development builds.
            if file.text.contains("fatalError(") { XCTAssertTrue(file.text.contains("#if DEBUG"), file.name) }
        }
    }

    /// A field is typed in when it is tapped, not when its form opens. (Entering a car by hand is
    /// the scan's own screen.)
    func testNoFormOpensTheKeyboardByItself() throws {
        for file in try source() where ["FieldParts.swift", "OdometerRuler.swift", "ServiceForms.swift", "LogEntryForm.swift", "ServiceIntervalsView.swift",
                                        "YourDataView.swift", "RestoreView.swift", "AccountView.swift"].contains(file.name) {
            let lines = file.text.components(separatedBy: "\n")
            for (index, line) in lines.enumerated() where line.contains("Focused = true") {
                XCTAssertTrue(line.contains("onTapGesture"), "\(file.name):\(index + 1) \(line)")
            }
            XCTAssertFalse(file.text.contains("autofocus"), file.name)
            XCTAssertFalse(file.text.contains("defaultFocus"), file.name)
        }
    }

    // MARK: Cars on one line

    /// Only whole cars: what is seen is exactly as wide as the wall allows, with nothing over the edge.
    func testOnlyWholeCarsAreSeen() {
        for width in [320.0, 375, 390, 402, 440, 744, 1024] as [CGFloat] {
            for count in 1...8 {
                for large in [false, true] {
                    let plan = LineupPlan(count: count, width: width, isLargeText: large)
                    let seen = plan.slot * CGFloat(plan.shown) + LineupPlan.gap * CGFloat(plan.shown - 1)
                    XCTAssertLessThanOrEqual(plan.shown, count)
                    XCTAssertGreaterThanOrEqual(plan.edge, Measure.margin - 0.01, "\(width) \(count)")
                    XCTAssertEqual(plan.edge * 2 + seen, width, accuracy: 0.01)
                    XCTAssertGreaterThan(plan.slot, 100)
                    if large { XCTAssertEqual(plan.shown, 1) }
                    XCTAssertEqual(plan.waiting(count: count, moved: 0), count - plan.shown)
                    XCTAssertEqual(plan.waiting(count: count, moved: CGFloat(count - plan.shown) * (plan.slot + LineupPlan.gap)), 0)
                }
            }
        }
    }
}
