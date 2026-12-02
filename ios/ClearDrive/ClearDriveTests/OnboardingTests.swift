//
//  OnboardingTests.swift
//  ClearDriveTests
//

import CoreBluetooth
import SwiftUI
import UIKit
import XCTest
@testable import ClearDrive

@MainActor
final class OnboardingTests: XCTestCase {
    private let suite = "OnboardingTests"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func model(_ access: BluetoothAccess = .notAsked, answer: BluetoothAccess = .allowed, at page: OnboardingModel.Page = .welcome,
                       finished: @escaping (OnboardingModel.Outcome) -> Void = { _ in }) -> (OnboardingModel, FakeBluetoothPermission) {
        let permission = FakeBluetoothPermission(access, answer: answer)
        return (OnboardingModel(permission: permission, gate: OnboardingGate(defaults: defaults), startingAt: page, onFinish: finished), permission)
    }

    // MARK: Who sees it

    func testNewPeopleSeeItOnce() {
        let gate = OnboardingGate(defaults: defaults)
        XCTAssertTrue(gate.shouldShow())
        XCTAssertTrue(gate.shouldShow(), "looking does not use it up")
        gate.finish()
        XCTAssertFalse(gate.shouldShow())
        XCTAssertFalse(OnboardingGate(defaults: defaults).shouldShow())
    }

    func testSomeoneWithACarOrAScanNeverSeesIt() throws {
        for key in ["savedVehicles", "scanHistory"] {
            defaults.removePersistentDomain(forName: suite)
            defaults.set(Data("[{\"any\":1}]".utf8), forKey: key)
            XCTAssertFalse(OnboardingGate(defaults: defaults).shouldShow(), key)
            defaults.removeObject(forKey: key)
            XCTAssertFalse(OnboardingGate(defaults: defaults).shouldShow(), "not after deleting it either")
        }
    }

    func testTheStoresOwnDataCounts() async {
        let store = VehicleStore(defaults: defaults, photos: CarPhotoStore(directory: .temporaryDirectory.appending(path: "OnboardingTests")))
        store.saveVehicle(VehicleInfo(year: "2012", make: "Honda", model: "Accord"))
        XCTAssertFalse(OnboardingGate(defaults: defaults).shouldShow())
    }

    func testEmptyStoresAreNewAndUnreadableOnesAreNot() {
        defaults.set(Data("[]".utf8), forKey: "savedVehicles")
        XCTAssertTrue(OnboardingGate(defaults: defaults).shouldShow())
        defaults.set(Data("not json".utf8), forKey: "savedVehicles")
        XCTAssertFalse(OnboardingGate(defaults: defaults).shouldShow())
    }

    // MARK: Moving

    func testFourScreensInOrder() {
        let (model, _) = model()
        XCTAssertEqual(OnboardingModel.Page.allCases, [.welcome, .port, .bluetooth, .ready])
        for page in OnboardingModel.Page.allCases {
            XCTAssertEqual(model.page, page)
            model.advance()
        }
        XCTAssertEqual(model.page, .ready, "the last screen goes nowhere")
    }

    func testSkippingFromEveryScreenEndsItAndIsRemembered() {
        for page in OnboardingModel.Page.allCases {
            defaults.removePersistentDomain(forName: suite)
            var outcomes: [OnboardingModel.Outcome] = []
            let (model, permission) = model(at: page) { outcomes.append($0) }
            model.finish(.skipped)
            model.finish(.scan)
            XCTAssertEqual(outcomes, [.skipped], "it ends once")
            XCTAssertTrue(OnboardingGate(defaults: defaults).isDone)
            XCTAssertEqual(permission.asked, 0, "skipping asks for nothing")
        }
    }

    func testScanFinishes() {
        var outcome: OnboardingModel.Outcome?
        let (model, _) = model(at: .ready) { outcome = $0 }
        XCTAssertEqual(model.mainAct(.ready), .scan)
        model.finish(.scan)
        XCTAssertEqual(outcome, .scan)
    }

    func testOpeningTheSampleDoesNotEndIt() {
        var outcome: OnboardingModel.Outcome?
        let (model, _) = model(at: .ready) { outcome = $0 }
        XCTAssertEqual(model.secondAct(.ready), .sample)
        model.openSample()
        XCTAssertTrue(model.showsSample)
        XCTAssertNil(outcome)
        XCTAssertTrue(OnboardingGate(defaults: defaults).isDone, "leaving the app in the sample does not start over")
    }

    // MARK: Bluetooth

    func testReachingTheBluetoothScreenAsksForNothing() {
        let (model, permission) = model()
        model.advance()
        model.advance()
        XCTAssertEqual(model.page, .bluetooth)
        model.refreshBluetooth()
        model.advance()
        XCTAssertEqual(permission.asked, 0)
    }

    func testTheButtonAsksOnceAndShowsTheAnswer() async {
        let (model, permission) = model(at: .bluetooth)
        XCTAssertEqual(model.mainAct(.bluetooth), .askBluetooth)
        XCTAssertEqual(model.title(.askBluetooth, isMain: true), "Allow Bluetooth")
        async let first: Void = model.askBluetooth()
        async let second: Void = model.askBluetooth()
        _ = await (first, second)
        XCTAssertEqual(permission.asked, 1)
        XCTAssertEqual(model.bluetooth, .allowed)
        XCTAssertEqual(model.mainAct(.bluetooth), .next)
        XCTAssertNil(model.secondAct(.bluetooth))
    }

    func testDeniedOffersSettingsAndAWayOn() async {
        let (model, permission) = model(answer: .denied, at: .bluetooth)
        await model.askBluetooth()
        XCTAssertEqual(model.mainAct(.bluetooth), .openSettings)
        XCTAssertEqual(model.title(.openSettings, isMain: true), "Open Settings")
        XCTAssertEqual(model.secondAct(.bluetooth), .next)
        XCTAssertEqual(model.title(.next, isMain: false), "Continue without it")
        await model.askBluetooth()
        XCTAssertEqual(permission.asked, 1, "the system only asks once")
        // Back from Settings with it turned on.
        permission.current = .allowed
        model.refreshBluetooth()
        XCTAssertEqual(model.mainAct(.bluetooth), .next)
    }

    func testEveryAnswerHasWordsAndAWayOn() {
        var lines: Set<String> = [], advice: Set<String> = []
        for access in [BluetoothAccess.notAsked, .allowed, .off, .denied, .restricted, .unavailable] {
            let (model, _) = model(access)
            lines.insert(model.bluetoothLine)
            advice.insert(model.bluetoothAdvice)
            XCTAssertTrue(model.mainAct(.bluetooth) == .next || model.secondAct(.bluetooth) == .next, "\(access)")
        }
        XCTAssertEqual(lines.count, 6)
        XCTAssertEqual(advice.count, 6)
    }

    func testSystemAnswersAreReadAsTheyAre() {
        XCTAssertEqual(SystemBluetoothPermission.access(.notDetermined, nil), .notAsked)
        XCTAssertEqual(SystemBluetoothPermission.access(.notDetermined, .unsupported), .unavailable)
        XCTAssertEqual(SystemBluetoothPermission.access(.denied, .unauthorized), .denied)
        XCTAssertEqual(SystemBluetoothPermission.access(.restricted, nil), .restricted)
        XCTAssertEqual(SystemBluetoothPermission.access(.allowedAlways, nil), .allowed)
        XCTAssertEqual(SystemBluetoothPermission.access(.allowedAlways, .poweredOn), .allowed)
        XCTAssertEqual(SystemBluetoothPermission.access(.allowedAlways, .poweredOff), .off)
        XCTAssertEqual(SystemBluetoothPermission.access(.allowedAlways, .unsupported), .unavailable)
    }

    /// Nothing in these folders can ask about notifications.
    func testNotificationsAreNeverAskedForHere() throws {
        let features = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "ClearDrive/Features")
        for folder in ["Onboarding", "Sample", "History"] {
            let files = try FileManager.default.contentsOfDirectory(at: features.appending(path: folder), includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "swift" }
            XCTAssertFalse(files.isEmpty)
            for file in files {
                let text = try String(contentsOf: file, encoding: .utf8)
                XCTAssertFalse(text.contains("UNUserNotificationCenter"), file.lastPathComponent)
                XCTAssertFalse(text.contains("URLSession"), file.lastPathComponent)
            }
        }
    }

    // MARK: The scale

    func testLooksMeetAtTheirEnds() {
        let a = ThreadLook.verdict(.safe), b = ThreadLook.blank
        XCTAssertEqual(ThreadLook.between(a, b, 0), a)
        XCTAssertEqual(ThreadLook.between(a, b, 1).numbers.lanes[5], b.ok)
        XCTAssertEqual(ThreadLook.between(a, b, -3), a, "a bounce past the end draws the end")
        // The needle of one look fades where it stands.
        XCTAssertEqual(ThreadLook.between(a, b, 0.5).needle, a.needle)
        XCTAssertEqual(ThreadLook.between(b, a, 0.5).needle, a.needle)
    }

    func testTheNeedlesZonesAreTheResultsScreens() {
        for zone in VerdictScale.zones {
            let range = VerdictScale.range(zone)!
            XCTAssertEqual(ThreadMeasure.zone(at: range.lowerBound), zone)
            XCTAssertEqual(ThreadMeasure.zone(at: range.upperBound), zone)
            XCTAssertEqual(ThreadLook.verdict(zone).needle, VerdictScale.needleAngle(for: zone))
        }
        XCTAssertEqual(ThreadLook.verdict(.insufficientData).needleShown, 0)
        XCTAssertEqual(ThreadMeasure.sweep.lowerBound, VerdictScale.range(.safe)!.lowerBound)
        XCTAssertEqual(ThreadMeasure.sweep.upperBound, VerdictScale.range(.critical)!.upperBound)
    }

    func testAFingerAnywhereStaysOnTheScale() {
        for unit in [0.5, 1.0] as [CGFloat] {
            for zone in VerdictScale.zones {
                let angle = VerdictScale.needleAngle(for: zone)!
                let point = ThreadMeasure.point(angle, ScaleMeasure.radius, unit)
                XCTAssertEqual(ThreadMeasure.angle(of: point, unit: unit)!, angle, accuracy: 0.01)
            }
            XCTAssertEqual(ThreadMeasure.angle(of: CGPoint(x: 0, y: 290 * unit), unit: unit), 212)
            XCTAssertEqual(ThreadMeasure.angle(of: CGPoint(x: 400 * unit, y: 290 * unit), unit: unit), 328)
            XCTAssertNil(ThreadMeasure.angle(of: CGPoint(x: 201 * unit, y: 258 * unit), unit: unit))
        }
    }

    func testThePlaceFollowsTheExample() {
        let place = OnboardingPlace()
        place.drawn = 1
        place.lit = 1
        for zone in VerdictScale.zones {
            let look = place.look(.welcome, example: zone)
            XCTAssertEqual(VerdictScale.zones.filter { look.lit($0) == 1 }, [zone])
        }
        XCTAssertEqual(place.look(.bluetooth, example: .safe).needleShown, 0)
        XCTAssertEqual(place.look(.ready, example: .critical).stop, 0, "no verdict is shown for a car not scanned")
    }

    // MARK: Contrast

    /// Every text color these screens use, on every ground they use, in light appearance.
    func testTextContrastInLightAppearance() {
        let light = UITraitCollection(userInterfaceStyle: .light)
        func color(_ color: Color) -> UIColor { UIColor(color).resolvedColor(with: light) }
        // The wall, and the wall under the middle of these screens' light: half of 13% white.
        let wall = color(Palette.wall), page = color(Palette.page), surface = color(Palette.surface)
        let lit = mix(.white, wall, 0.13 * 0.5)
        for (name, ground) in [("wall", wall), ("lit wall", lit), ("page", page), ("surface", surface)] {
            for (text, value) in [("ink", Palette.ink), ("subtext", Palette.subtext), ("link", Palette.link), ("caution", Palette.zoneCaution), ("ok", Palette.zoneOK)] {
                XCTAssertGreaterThanOrEqual(ratio(color(value), ground), 4.5, "\(text) on \(name)")
            }
        }
        XCTAssertGreaterThanOrEqual(ratio(color(Palette.onFill), color(Palette.fill)), 4.5)
        for ground in [wall, page] { XCTAssertGreaterThanOrEqual(ratio(color(Palette.zoneStop), ground), 4.5) }
    }

    private func mix(_ a: UIColor, _ b: UIColor, _ t: CGFloat) -> UIColor {
        let x = parts(a), y = parts(b)
        return UIColor(red: x[0] * t + y[0] * (1 - t), green: x[1] * t + y[1] * (1 - t), blue: x[2] * t + y[2] * (1 - t), alpha: 1)
    }

    private func parts(_ color: UIColor) -> [CGFloat] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b]
    }

    private func ratio(_ a: UIColor, _ b: UIColor) -> Double {
        func luminance(_ color: UIColor) -> Double {
            let linear = parts(color).map { c -> Double in c <= 0.03928 ? Double(c) / 12.92 : pow((Double(c) + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
