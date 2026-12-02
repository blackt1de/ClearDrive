//
//  ToolsCaptureTests.swift
//  ClearDriveTests
//
//  Contrast checks for the colors the tools screens use, and a capture run that draws each screen
//  into a PNG in the LIGHT system appearance (the owner's black-on-graphite bug shows there), at
//  the normal text size and at the largest accessibility size. The capture only runs when
//  TOOLS_CAPTURE_DIR is set, so a normal test run writes nothing.
//

import SwiftUI
import UIKit
import XCTest
@testable import ClearDrive

final class ToolsContrastTests: XCTestCase {
    private func rgb(_ color: Color, _ style: UIUserInterfaceStyle) -> (CGFloat, CGFloat, CGFloat) {
        let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b)
    }

    private func luminance(_ c: (CGFloat, CGFloat, CGFloat)) -> Double {
        func lin(_ v: CGFloat) -> Double { let d = Double(v); return d <= 0.03928 ? d / 12.92 : pow((d + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.0) + 0.7152 * lin(c.1) + 0.0722 * lin(c.2)
    }

    private func ratio(_ a: Color, _ b: Color, _ style: UIUserInterfaceStyle) -> Double {
        let la = luminance(rgb(a, style)), lb = luminance(rgb(b, style))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// Text colors against every ground the tools screens use, in both system appearances.
    func testTextContrastOnEveryGround() {
        let grounds: [(String, Color)] = [("page", Palette.page), ("surface", Palette.surface), ("wall", Palette.wall)]
        for style in [UIUserInterfaceStyle.light, .dark] {
            for (name, ground) in grounds {
                XCTAssertGreaterThanOrEqual(ratio(Palette.ink, ground, style), 4.5, "ink on \(name), style \(style.rawValue)")
                XCTAssertGreaterThanOrEqual(ratio(Palette.subtext, ground, style), 4.5, "subtext on \(name), style \(style.rawValue)")
                XCTAssertGreaterThanOrEqual(ratio(Palette.link, ground, style), 4.5, "link on \(name), style \(style.rawValue)")
                XCTAssertGreaterThanOrEqual(ratio(Palette.zoneStop, ground, style), 3, "stop red on \(name), style \(style.rawValue)")
                XCTAssertGreaterThanOrEqual(ratio(Palette.zoneOK, ground, style), 3, "ok green on \(name), style \(style.rawValue)")
            }
            XCTAssertGreaterThanOrEqual(ratio(Palette.onFill, Palette.fill, style), 4.5, "label on the main button, style \(style.rawValue)")
            XCTAssertGreaterThanOrEqual(ratio(Palette.accent, Palette.wall, style), 3, "focus edge on a field, style \(style.rawValue)")
        }
    }
}

@MainActor
final class ToolsCaptureTests: XCTestCase {
    private let width: CGFloat = 390

    private func directory() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["TOOLS_CAPTURE_DIR"], !path.isEmpty else {
            throw XCTSkip("TOOLS_CAPTURE_DIR is not set")
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func shoot<V: View>(_ name: String, _ view: V, height: CGFloat, large: Bool) async throws {
        let folder = try directory()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        window.overrideUserInterfaceStyle = .light
        let controller = UIHostingController(rootView: view)
        controller.traitOverrides.preferredContentSizeCategory = large ? .accessibilityExtraExtraExtraLarge : .large
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.frame = window.bounds
        controller.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(900))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try image.pngData()?.write(to: folder.appending(path: "\(name)-\(large ? "ax5" : "normal").png"))
        window.isHidden = true
    }

    private func both<V: View>(_ name: String, tall: CGFloat = 1500, _ view: @autoclosure () -> V) async throws {
        try await shoot(name, view(), height: tall, large: false)
        try await shoot(name, view(), height: min(tall * 2, 2600), large: true)
    }

    func testCaptureVINScreens() async throws {
        _ = try directory()
        try await both("vin-camera-unavailable", tall: 900, VINScanView(onVIN: { _ in }, onCancel: {}))
        try await both("vin-typed-valid", tall: 900, VINScanView(way: .typed, typed: ExampleVIN.northAmericaX, onVIN: { _ in }, onCancel: {}))
        try await both("vin-typed-asks-about-O", tall: 1100, VINScanView(way: .typed, typed: VINRules.replacing(ExampleVIN.northAmericaX, at: 5, with: "O"), onVIN: { _ in }, onCancel: {}))
        try await both("vin-typed-mismatch", tall: 1100, VINScanView(way: .typed, typed: VINRules.replacing(ExampleVIN.northAmericaX, at: 8, with: "5"), onVIN: { _ in }, onCancel: {}))
        try await both("vin-typed-other-region", tall: 900, VINScanView(way: .typed, typed: ExampleVIN.japan, onVIN: { _ in }, onCancel: {}))
        try await both("vin-typed-empty", tall: 800, VINScanView(way: .typed, typed: "", onVIN: { _ in }, onCancel: {}))
        try await both("vin-photo", tall: 800, VINScanView(way: .photo, onVIN: { _ in }, onCancel: {}))
    }

    func testCaptureLogbookScreens() async throws {
        _ = try directory()
        let folder = FileManager.default.temporaryDirectory.appending(path: "ToolsCapture-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let us = LogbookUnits(locale: Locale(identifier: "en_US"))
        let car = UUID()

        let empty = LogbookStore(fileURL: folder.appending(path: "empty.json"))
        try await both("logbook-empty", tall: 800, LogbookView(carID: car, carName: "Your car", store: empty, fixedUnits: us))

        // Capture data only: written by this test, never shipped.
        let store = LogbookStore(fileURL: folder.appending(path: "full.json"))
        let usd: (Decimal) -> Money = { Money(amount: $0, currencyCode: "USD") }
        func date(_ days: Int) -> Date { Calendar.current.date(byAdding: .day, value: -days, to: Date())! }
        store.add(LogEntry(kind: .fillUp, date: date(40), odometerKm: us.kilometers(fromShown: 41_200), cost: usd(52.4), fuelLiters: us.liters(fromShown: 13.2), isFullTank: true), to: car)
        store.add(LogEntry(kind: .fillUp, date: date(20), odometerKm: us.kilometers(fromShown: 41_480), cost: usd(31), fuelLiters: us.liters(fromShown: 8), isFullTank: false), to: car)
        store.add(LogEntry(kind: .fillUp, date: date(6), odometerKm: us.kilometers(fromShown: 41_730), cost: usd(47.9), fuelLiters: us.liters(fromShown: 12), isFullTank: true, note: "Route 9"), to: car)
        store.add(LogEntry(kind: .expense, category: .maintenance, date: date(12), odometerKm: us.kilometers(fromShown: 41_600), cost: usd(89.99), note: "Oil and filter"), to: car)
        store.add(LogEntry(kind: .expense, category: .parking, date: date(2)), to: car)
        try await both("logbook-with-entries", tall: 2000, LogbookView(carID: car, carName: "1999 Synthmake Samplemodel", store: store, fixedUnits: us))

        let sparse = LogbookStore(fileURL: folder.appending(path: "sparse.json"))
        sparse.add(LogEntry(kind: .fillUp, date: date(3), cost: usd(40), fuelLiters: 30, isFullTank: true), to: car)
        try await both("logbook-one-full-fill", tall: 1200, LogbookView(carID: car, carName: "Your car", store: sparse, fixedUnits: us))

        try await both("logbook-form-new", tall: 1400, LogEntryForm(carID: car, existing: nil, store: empty, units: us).graphite())
        let existing = store.entries(for: car)[0]
        try await both("logbook-form-edit", tall: 1500, LogEntryForm(carID: car, existing: existing, store: store, units: us).graphite())
    }

    func testCaptureSupportAndShortcuts() async throws {
        _ = try directory()
        try await both("support", tall: 2200, SupportView())
        try await both("shortcut-notice", tall: 400,
                       ZStack { Palette.page.ignoresSafeArea() }
                        .overlay(alignment: .top) {
                            ShortcutNoticeBanner(text: ShortcutWords.unavailable(.startScan, reason: "Bluetooth is turned off"), dismiss: {})
                        }.graphite())
    }
}
