//
//  FeatureCaptureTests.swift
//  ClearDriveTests
//
//  Captures the recalls and report screens in LIGHT system appearance, at the normal text size
//  and at AX5, as PNG files. Runs only when CAPTURE_DIR is set in the test environment, and
//  does nothing otherwise. The contrast test always runs.
//

import PDFKit
import SwiftUI
import XCTest
@testable import ClearDrive

@MainActor
final class FeatureCaptureTests: XCTestCase {
    /// Windows stay alive until the test ends: tearing a hosted screen down mid-test crashed.
    private var windows: [UIWindow] = []
    private var dir: String? { ProcessInfo.processInfo.environment["CAPTURE_DIR"] }

    private func capture(_ view: some View, name: String, tall: CGFloat? = nil, ax5: Bool, light: Bool = true) async throws {
        guard let dir else { throw XCTSkip("CAPTURE_DIR not set") }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let size = CGSize(width: 393, height: tall ?? 852)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = light ? .light : .dark
        let host = UIHostingController(rootView: view)
        host.traitOverrides.preferredContentSizeCategory = ax5 ? .accessibilityExtraExtraExtraLarge : .large
        window.rootViewController = host
        window.makeKeyAndVisible()
        try await Task.sleep(for: .milliseconds(900))
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
        }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appending(path: "\(name)-\(ax5 ? "ax5" : "normal").png"))
        windows.append(window)
    }

    private func recalls(_ state: RecallsState) -> RecallsView {
        RecallsView(model: RecallsModel(fixed: state, year: "1999", make: "Synthmake", model: "Samplemodel"))
    }

    /// Every text color these screens use, on the page and on the sheet, with the system in light
    /// appearance: the app holds the dark scheme, so the colors must resolve to the dark values.
    func testTextContrastInLightAppearance() {
        func luminance(_ c: UIColor) -> Double {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            c.getRed(&r, green: &g, blue: &b, alpha: &a)
            func lin(_ v: CGFloat) -> Double { let v = Double(v); return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
        }
        func ratio(_ a: UIColor, _ b: UIColor) -> Double {
            let (x, y) = (luminance(a), luminance(b)); return (max(x, y) + 0.05) / (min(x, y) + 0.05)
        }
        // The views force the dark scheme, so resolve against dark traits.
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        func ui(_ c: Color) -> UIColor { UIColor(c).resolvedColor(with: dark) }
        let text: [(String, Color, Double)] = [
            ("ink", Palette.ink, 4.5), ("subtext", Palette.subtext, 4.5), ("link", Palette.link, 4.5),
            ("caution", Palette.zoneCaution, 4.5), ("onFill", Palette.onFill, 4.5),
        ]
        for ground in [("page", Palette.page), ("surface", Palette.surface)] {
            for (name, color, need) in text where name != "onFill" {
                XCTAssertGreaterThanOrEqual(ratio(ui(color), ui(ground.1)), need, "\(name) on \(ground.0)")
            }
        }
        XCTAssertGreaterThanOrEqual(ratio(ui(Palette.onFill), ui(Palette.fill)), 4.5, "button label on fill")
    }

    func testCaptureRecalls() async throws {
        for ax5 in [false, true] {
            // Past 8,192 pixels the simulator draws nothing.
            let tall: CGFloat? = ax5 ? 2600 : nil
            try await capture(recalls(.loading), name: "recalls-loading", tall: tall, ax5: ax5)
            try await capture(recalls(.none(FeatureFixtures.snapshot(0))), name: "recalls-none", tall: tall, ax5: ax5)
            try await capture(recalls(.list(FeatureFixtures.snapshot(3))), name: "recalls-list", tall: ax5 ? 2700 : 1500, ax5: ax5)
            try await capture(recalls(.couldNotCheck(.unreachable)), name: "recalls-could-not-check", tall: tall, ax5: ax5)
            try await capture(recalls(.couldNotCheck(.noneUnderThisName)), name: "recalls-none-under-name", tall: tall, ax5: ax5)
            try await capture(recalls(.offline(FeatureFixtures.snapshot(2))), name: "recalls-offline", tall: ax5 ? 2700 : 1300, ax5: ax5)
        }
    }

    func testCaptureReportSheet() async throws {
        for ax5 in [false, true] {
            try await capture(MechanicReportView(result: FeatureFixtures.scan()).environmentObject(VehicleStore(defaults: UserDefaults(suiteName: "FeatureCapture")!)), name: "report-sheet", tall: ax5 ? 2400 : 1250, ax5: ax5)
        }
    }

    func testCaptureReportPages() throws {
        guard let dir else { throw XCTSkip("CAPTURE_DIR not set") }
        let opts = ReportOptions(locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!)
        let data = ReportPDF.render(blocks: MechanicReport.blocks(for: FeatureFixtures.scan(), options: opts), title: "x")
        let doc = try XCTUnwrap(PDFDocument(data: data))
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for index in 0..<doc.pageCount {
            let image = try XCTUnwrap(doc.page(at: index)?.thumbnail(of: CGSize(width: 918, height: 1188), for: .mediaBox))
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appending(path: "report-pdf-page\(index + 1).png"))
        }
        try data.write(to: URL(fileURLWithPath: dir).appending(path: "report-sample.pdf"))
    }
}
