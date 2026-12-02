//
//  HeardTests.swift
//  ClearDriveTests
//
//  What VoiceOver is told: what hides itself stays hidden on a screen that is kept, and each thing is
//  there once.
//

import SwiftUI
import XCTest
@testable import ClearDrive

@MainActor
final class HeardTests: XCTestCase {
    /// Windows are kept: a hosting view taken down while it is read stops the test run.
    private static var kept: [UIWindow] = []

    private func heard(_ view: some View, after seconds: Double = 0.5) async -> [Heard.Part] {
        Heard.turnOn()
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        try? await Task.sleep(for: .seconds(seconds))
        let parts = Heard.all(in: window)
        window.isHidden = true
        Self.kept.append(window)
        return parts
    }

    /// A screen in front does not show what is hidden inside it.
    func testWhatHidesItselfStaysHiddenOnAKeptScreen() async {
        let parts = await heard(ScrollView {
            VStack { Text("seen"); Text("unseen").accessibilityHidden(true) }.hearsOutOfSight()
        }.outOfSight(false))
        XCTAssertEqual(parts.map(\.label), ["seen"])
        let gone = await heard(ScrollView { Text("seen").hearsOutOfSight() }.outOfSight(true))
        XCTAssertEqual(gone.map(\.label), [])
    }

    func testAFoldedPartIsHeardOnlyOnceItIsOpen() async {
        func row(_ isOpen: Bool) -> some View {
            ScrollView { VStack { Text("row"); Unfolds(isOpen: isOpen) { Text("folded") } }.hearsOutOfSight() }
        }
        let folded = await heard(row(false), after: Motion.arrivalLength + 1)
        XCTAssertEqual(folded.map(\.label), ["row"])
        let open = await heard(row(true))
        XCTAssertEqual(open.map(\.label), ["row", "folded"])
    }

    /// The verdict says which car it is; the header's letters are drawn and not read.
    func testACarsHeaderIsNotRead() async {
        let parts = await heard(ScrollView { CarHeader(vehicle: AppFixtures.a4.vehicle, showsMark: true, isEmpty: false).hearsOutOfSight() })
        XCTAssertEqual(parts.map(\.label), [])
    }

    func testEachTabIsOneButtonWithItsName() async {
        let car = FixtureCar()
        let model = AppModel(session: ScanSession(adapter: car, server: car))
        for tab in AppTab.allCases {
            model.tabs.select(tab)
            let parts = await heard(TabCapsule(model: model, deck: CarDeck()), after: 0.4)
            let buttons = parts.filter(\.isButton)
            XCTAssertEqual(buttons.map(\.label), AppTab.allCases.map(\.name), "\(parts)")
        }
    }
}

/// What VoiceOver, or anything that reads the screen, is told of a window.
@MainActor
enum Heard {
    struct Part { let label: String, isElement: Bool, isButton: Bool, frame: CGRect, identifier: String }

    /// SwiftUI makes its accessibility elements only when something asks.
    static func turnOn() {
        let root = ProcessInfo.processInfo.environment["IPHONE_SIMULATOR_ROOT"] ?? ""
        guard let library = dlopen(root + "/usr/lib/libAccessibility.dylib", RTLD_NOW), let symbol = dlsym(library, "_AXSSetAutomationEnabled") else { return }
        typealias Set = @convention(c) (Int32) -> Void
        unsafeBitCast(symbol, to: Set.self)(1)
    }

    static func all(in root: NSObject) -> [Part] {
        var seen: Set<ObjectIdentifier> = [], found: [Part] = []
        func walk(_ node: NSObject, _ depth: Int) {
            guard depth < 90, seen.insert(ObjectIdentifier(node)).inserted else { return }
            if let view = node as? UIView, view.isHidden || view.accessibilityElementsHidden { return }
            let label = node.accessibilityLabel ?? "", isButton = node.accessibilityTraits.contains(.button)
            if !(node is UIView), node.isAccessibilityElement || isButton, !label.isEmpty || isButton {
                found.append(Part(label: label, isElement: node.isAccessibilityElement, isButton: isButton, frame: node.accessibilityFrame,
                                  identifier: (node as? UIAccessibilityIdentification)?.accessibilityIdentifier ?? ""))
            }
            var children: [NSObject] = (node.accessibilityElements ?? []).compactMap { $0 as? NSObject }
            if children.isEmpty {
                let count = node.accessibilityElementCount()
                if count != NSNotFound, count > 0, count < 500 { children = (0..<count).compactMap { node.accessibilityElement(at: $0) as? NSObject } }
            }
            if children.isEmpty, let view = node as? UIView { children = view.subviews }
            if let more = node.automationElements { children += more.compactMap { $0 as? NSObject } }
            for child in children { walk(child, depth + 1) }
        }
        walk(root, 0)
        return found
    }
}
