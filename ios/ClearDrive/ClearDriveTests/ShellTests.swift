//
//  ShellTests.swift
//  ClearDriveTests
//
//  What a tab's screen is told, what is carried, and that a turned garage always has a name.
//

import Observation
import SwiftUI
import XCTest
@testable import ClearDrive

final class ShellTests: XCTestCase {
    @MainActor
    private func model() -> AppModel {
        let car = FixtureCar()
        return AppModel(session: ScanSession(adapter: car, server: car))
    }

    @MainActor
    func testEachTabKnowsOnlyWhetherItIsInFront() {
        let model = model()
        XCTAssertTrue(model.sight(.car).isFront)
        model.tabs.select(.garage)
        XCTAssertFalse(model.sight(.car).isFront)
        XCTAssertTrue(model.sight(.garage).isFront)
        XCTAssertFalse(model.sight(.history).isFront)
        model.tabs.set(.page, true, for: .garage)
        XCTAssertFalse(model.sight(.garage).isClear)
        XCTAssertTrue(model.sight(.car).isClear)
        model.tabs.set(.page, false, for: .garage)
        XCTAssertTrue(model.sight(.garage).isClear)
    }

    @MainActor
    func testATabTappedAgainIsToldAndNoOtherIs() {
        let model = model()
        model.tabs.select(.history)
        XCTAssertEqual(model.sight(.history).reselected, 0)
        model.tabs.select(.history)
        XCTAssertEqual(model.sight(.history).reselected, 1)
        XCTAssertEqual(model.sight(.car).reselected, 0)
        model.tabs.select(.car)
        XCTAssertEqual(model.sight(.car).reselected, 0)
    }

    /// Going between two tabs does not wake a third.
    @MainActor
    func testAnotherTabIsNotWoken() {
        let model = model()
        let woken = Woken()
        withObservationTracking { _ = model.sight(.history).isFront; _ = model.sight(.history).isClear; _ = model.sight(.history).reselected } onChange: { woken.count += 1 }
        model.tabs.select(.garage)
        model.tabs.set(.scrolledDown, true, for: .garage)
        model.tabs.select(.settings)
        XCTAssertEqual(woken.count, 0)
        model.tabs.select(.history)
        XCTAssertEqual(woken.count, 1)
    }

    private final class Woken: @unchecked Sendable { var count = 0 }

    @MainActor
    func testOnlyTheCarCarriedLeavesItsPlaceEmpty() async {
        let model = model()
        let car = CarSubject(AppFixtures.a4.vehicle), other = CarSubject(AppFixtures.v70.vehicle)
        XCTAssertFalse(model.isCarried(nil))
        model.flight = CarFlight(subject: car, from: CGRect(x: 0, y: 0, width: 100, height: 2), to: .zero)
        // Not before it is drawn where it is carried from.
        XCTAssertFalse(model.isCarried(car))
        try? await Task.sleep(for: .milliseconds(120))
        XCTAssertTrue(model.isCarried(car))
        XCTAssertFalse(model.isCarried(other))
        XCTAssertFalse(model.isCarried(nil))
        // One that fades into the capsule leaves nothing empty.
        model.flight?.vanishes = true
        XCTAssertFalse(model.isCarried(car))
        model.flight = nil
        XCTAssertFalse(model.isCarried(car))
    }

    @MainActor
    func testATurnedGarageAlwaysHasAName() {
        for calm in [false, true] {
            for step in stride(from: 0.0, through: 1, by: 0.02) {
                let best = max(WithItsCar.shown(step, reduceMotion: calm), WithItsCar.shown(1 - step, reduceMotion: calm))
                XCTAssertGreaterThanOrEqual(best, 0.5, "\(step) \(calm)")
            }
            XCTAssertEqual(WithItsCar.shown(0, reduceMotion: calm), 1)
            XCTAssertEqual(WithItsCar.shown(1, reduceMotion: true), 0)
        }
    }

    /// A row goes out under its first words and never through them, and the capsule's own ground is
    /// what it goes out into.
    @MainActor
    func testARowFadesOutUnderItsFirstWords() {
        XCTAssertEqual(CapsuleLine.begun(end: 700 - CapsuleLine.fade, page: 700), 1)
        XCTAssertEqual(CapsuleLine.begun(end: 700 - CapsuleLine.fade + 2, page: 700), 0)
        XCTAssertTrue((16...24).contains(CapsuleLine.fade))
        // The capsule is 62 tall, 8 above the safe area: no more than a hair of blank ground over it.
        XCTAssertEqual(TabCapsule.zone, 72)
    }
}
