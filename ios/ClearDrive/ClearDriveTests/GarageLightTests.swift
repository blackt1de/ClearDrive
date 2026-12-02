//
//  GarageLightTests.swift
//  ClearDriveTests
//

import XCTest
@testable import ClearDrive

@MainActor
final class GarageLightTests: XCTestCase {
    /// The light draws in as cars trade places, is whole again on each, and never goes out.
    func testTheLightDrawsInBetweenCars() async {
        XCTAssertEqual(BayPlace.draw(0), 1, accuracy: 0.0001)
        XCTAssertEqual(BayPlace.draw(2), 1, accuracy: 0.0001)
        var last = BayPlace.draw(0)
        for step in stride(from: 0.0, through: 2, by: 0.01) {
            let now = BayPlace.draw(step)
            XCTAssertGreaterThanOrEqual(now, 0.69)
            XCTAssertLessThanOrEqual(now, 1.0001)
            XCTAssertLessThan(abs(now - last), 0.02)
            last = now
        }
    }

    /// It goes after the car that leaves and comes back with the one that arrives, and is at rest over every car.
    func testTheLightFollowsTheCarsAndRestsOnEach() async {
        for car in 0...3 { XCTAssertEqual(GarageLight.follow(Double(car)), 0, accuracy: 0.0001) }
        XCTAssertLessThan(GarageLight.follow(0.25), -0.9, "With the one that leaves to the left")
        XCTAssertGreaterThan(GarageLight.follow(0.75), 0.9, "With the one that comes from the right")
        for step in stride(from: 0.0, through: 3, by: 0.01) {
            XCTAssertLessThan(abs(GarageLight.follow(step + 0.01) - GarageLight.follow(step)), 0.07)
        }
    }
}
