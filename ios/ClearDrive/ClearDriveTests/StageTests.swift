//
//  StageTests.swift
//  ClearDriveTests
//
//  The studio: its floor, what it makes of a photo, and how the app opens into it.
//

import SwiftUI
import XCTest
@testable import ClearDrive

@MainActor
final class StageTests: XCTestCase {
    private let slot = CGSize(width: HeroMetrics.slotWidth, height: HeroMetrics.slotHeight)

    /// A body with two tires under it, the second standing higher in the picture, as a car seen from its corner.
    private func photo(isOwners: Bool = false) throws -> VehiclePhoto {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1400, height: 640), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 100, y: 120, width: 1200, height: 300))
            UIColor.green.setFill()
            context.fill(CGRect(x: 250, y: 420, width: 140, height: 120))
            context.fill(CGRect(x: 1000, y: 420, width: 140, height: 70))
        }
        return try XCTUnwrap(VehiclePhoto(image, isOwners: isOwners))
    }

    private func pixels(_ image: CGImage) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        data.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return data
    }

    func testTheGroundGoesUnderEveryTire() async throws {
        let photo = try photo()
        let ground = StageDrawings.ground(StageDrawings.groundLine(photo), width: 1400)
        XCTAssertEqual(ground[320] * 640, 540, accuracy: 3)
        XCTAssertEqual(ground[1070] * 640, 490, accuracy: 8)
        // Past the tires the ground stays under the body and never climbs as fast as it.
        for x in 1 ..< 1400 { XCTAssertLessThan(abs(ground[x] - ground[x - 1]) * 1400, 0.31 * 1.0001, "\(x)") }
        XCTAssertEqual(StageDrawings.ground([], width: 10), [])
    }

    func testTheReflectionIsOnlyUnderTheGround() async throws {
        let photo = try photo()
        let made = await StageDrawings.made(of: photo)
        let drawings = try XCTUnwrap(made)
        let cg = try XCTUnwrap(drawings.reflection.cgImage), data = pixels(cg)
        let ground = StageDrawings.ground(StageDrawings.groundLine(photo), width: cg.width)
        let height = CGFloat(cg.height) / drawings.place.height
        for x in stride(from: 0, to: cg.width, by: 7) {
            let line = Int((ground[x] - drawings.place.minY) * height)
            for y in 0 ..< max(line - 4, 0) { XCTAssertEqual(data[(y * cg.width + x) * 4 + 3], 0) }
        }
        // It meets the tire, green on green, and is gone before its end.
        let tire = cg.width * 320 / 1400, line = Int((ground[tire] - drawings.place.minY) * height)
        let touch = ((line + 5) * cg.width + tire) * 4
        XCTAssertGreaterThan(data[touch + 1], 120)
        XCTAssertLessThan(data[touch], 40)
        for x in 0 ..< cg.width { XCTAssertLessThan(data[((cg.height - 2) * cg.width + x) * 4 + 3], 8) }
    }

    /// On its stage a car's own pixels are exactly where they are without one.
    func testTheStageDoesNotMoveTheCar() async throws {
        let photo = try photo()
        let drawings = await StageDrawings.made(of: photo)
        let stage = CarStage(opening: Opening(plays: false), tilt: TiltSource(), drawings: drawings)
        func drawn(_ view: some View) throws -> [UInt8] {
            let renderer = ImageRenderer(content: view.frame(width: 402, height: 330, alignment: .center))
            renderer.scale = 2
            return pixels(try XCTUnwrap(renderer.cgImage))
        }
        let plain = try drawn(PhotoLayer(image: photo.image, frame: VehiclePhoto.frame(imageSize: photo.image.size, car: photo.car, slot: slot), slot: slot))
        let staged = try drawn(StagedCar(photo: photo, slot: slot, unit: 1, stage: stage))
        XCTAssertEqual(plain.count, staged.count)
        var solid = 0, off = 0
        for at in stride(from: 0, to: plain.count, by: 4) where plain[at + 3] == 255 {
            solid += 1
            if abs(Int(plain[at]) - Int(staged[at])) > 3 || abs(Int(plain[at + 1]) - Int(staged[at + 1])) > 3 { off += 1 }
        }
        XCTAssertGreaterThan(solid, 10_000)
        XCTAssertEqual(off, 0)
    }

    func testTheFloorMeetsTheTires() async {
        for unit in [0.42, 1, 1.35] as [CGFloat] {
            XCTAssertEqual(StudioFloor.height(unit) - StudioFloor.lift(unit), StudioFloor.front * unit, accuracy: 0.01)
            XCTAssertGreaterThan(StudioFloor.lift(unit), 0)
            XCTAssertEqual(StudioFloor.lift(unit, 0), StudioFloor.seam * unit, accuracy: 0.01)
        }
    }

    // MARK: Opening

    func testItOpensInUnderOnePointTwoSeconds() async {
        XCTAssertLessThan(Opening.Clock.end, 1.2)
        XCTAssertLessThan(Opening.Clock.light, Opening.Clock.car)
        XCTAssertLessThan(Opening.Clock.car, Opening.Clock.words)
        XCTAssertLessThan(Opening.Clock.words, Opening.Clock.end)
        // The needle and the light on the paint are done by then.
        XCTAssertLessThanOrEqual(Opening.Clock.car + 0.72, 1.2)
    }

    func testATouchEndsIt() async throws {
        try XCTSkipIf(UIAccessibility.isReduceMotionEnabled)
        let opening = Opening(plays: true)
        XCTAssertFalse(opening.isLit)
        XCTAssertFalse(opening.isDown)
        XCTAssertFalse(opening.hasWords)
        let playing = Task { await opening.play { true } }
        try await Task.sleep(for: .milliseconds(60))
        opening.cut()
        XCTAssertTrue(opening.isLit && opening.isDown && opening.hasWords && opening.isCut)
        XCTAssertFalse(opening.isShaded)
        XCTAssertFalse(opening.isPlaying)
        await playing.value
        XCTAssertEqual(opening.passes, 0)
        // Once for as long as the app runs.
        XCTAssertFalse(Opening.mayPlay)
    }

    func testLeftAloneItEndsWithEverythingThere() async throws {
        try XCTSkipIf(UIAccessibility.isReduceMotionEnabled)
        let opening = Opening(plays: true)
        // A picture that never comes holds nothing up.
        await opening.play { false }
        XCTAssertTrue(opening.isLit && opening.isDown && opening.hasWords)
        XCTAssertFalse(opening.isPlaying)
        XCTAssertEqual(opening.passes, 1)
    }

    func testTheLightComesUpAgainOnlyAfterAWhileAway() async throws {
        let opening = Opening(plays: false), start = Date.now
        opening.wentAway(at: start)
        opening.cameBack(at: start.addingTimeInterval(20), reduceMotion: false)
        XCTAssertTrue(opening.isLit)
        opening.wentAway(at: start)
        opening.cameBack(at: start.addingTimeInterval(31), reduceMotion: false)
        XCTAssertFalse(opening.isLit)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(opening.isLit)
        XCTAssertEqual(opening.passes, 1)
    }
}
