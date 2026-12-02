//
//  LuxTests.swift
//  ClearDriveTests
//
//  The studio's light: words stay readable wherever it leans, it is neutral, it takes nothing of
//  a photo's outline, and nothing is drawn when nothing moves.
//

import SwiftUI
import XCTest
@testable import ClearDrive

@MainActor
final class LuxTests: XCTestCase {
    private let size = CGSize(width: 402, height: 874)
    private let heroTop: CGFloat = 126

    private struct Picture {
        let data: [UInt8]
        let width: Int, height: Int
        func at(_ x: Int, _ y: Int) -> (Double, Double, Double) {
            let i = (y * width + x) * 4
            return (Double(data[i]) / 255, Double(data[i + 1]) / 255, Double(data[i + 2]) / 255)
        }
    }

    private func drawn(_ view: some View, _ size: CGSize? = nil, scale: CGFloat = 1) throws -> Picture {
        let size = size ?? self.size
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = scale
        let cg = try XCTUnwrap(renderer.cgImage)
        var data = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        data.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        }
        return Picture(data: data, width: cg.width, height: cg.height)
    }

    private func luminance(_ c: (Double, Double, Double)) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.0) + 0.7152 * lin(c.1) + 0.0722 * lin(c.2)
    }

    private func parts(_ color: Color) -> (Double, Double, Double, Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b, a)
    }

    /// Against all but the brightest two in a hundred of what is behind it.
    private func contrast(_ color: Color, _ rect: CGRect, _ picture: Picture) -> Double {
        var all: [(Double, (Double, Double, Double))] = []
        for y in Int(rect.minY)..<Int(rect.maxY) { for x in Int(rect.minX)..<Int(rect.maxX) {
            let c = picture.at(x, y)
            all.append((luminance(c), c))
        } }
        all.sort { $0.0 < $1.0 }
        let ground = all[Int(Double(all.count - 1) * 0.98)]
        let (r, g, b, a) = parts(color)
        let text = luminance((r * a + ground.1.0 * (1 - a), g * a + ground.1.1 * (1 - a), b * a + ground.1.2 * (1 - a)))
        return (max(text, ground.0) + 0.05) / (min(text, ground.0) + 0.05)
    }

    private var lights: [(String, RoomLight)] {
        [("home", .home), ("scanning 0", .scanning(0)), ("scanning half", .scanning(0.5)), ("scanning 1", .scanning(1)), ("waiting", .waiting), ("quiet", .quiet)]
    }

    /// Where Home, the scan and the report put their words, on a 402 point screen.
    private var words: [(String, CGRect, [(String, Color)])] {
        let label = ScaleMeasure.radius + ScaleMeasure.labelGap
        func at(_ rating: SafetyRating) -> CGPoint {
            let angle = VerdictScale.needleAngle(for: rating)! * .pi / 180
            return CGPoint(x: ScaleMeasure.center.x + label * cos(angle), y: heroTop + ScaleMeasure.center.y + label * sin(angle))
        }
        let ok = at(.safe), caution = at(.caution), stop = at(.critical)
        let name: [(String, Color)] = [("label", Palette.onWall)]
        return [("OK", CGRect(x: ok.x - 24, y: ok.y - 8, width: 24, height: 16), name), ("Caution", CGRect(x: caution.x - 26, y: caution.y - 8, width: 52, height: 16), name),
                ("Stop", CGRect(x: stop.x, y: stop.y - 8, width: 30, height: 16), name),
                ("header", CGRect(x: 22, y: 70, width: 280, height: 48), [("ink", Palette.ink), ("subtext", Palette.subtext)]),
                ("words", CGRect(x: 22, y: heroTop + 304, width: 358, height: 440),
                 [("ink", Palette.ink), ("subtext", Palette.subtext), ("caution", Palette.zoneCaution), ("link", Palette.link)])]
    }

    func testWordsAreReadableHoweverTheLightLeans() throws {
        for (name, light) in lights {
            for lean in [-1.0, 0, 1] {
                let picture = try drawn(LuxRoom(light: light, tire: heroTop + HeroMetrics.baseline, lean: lean))
                for (place, rect, colors) in words { for (what, color) in colors {
                    let ratio = contrast(color, rect, picture)
                    XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(what) at \(place), \(name), lean \(lean)")
                } }
            }
        }
    }

    /// With no photo the name stands on the wall itself, in its light.
    func testTheSignIsReadableHoweverTheLightLeans() throws {
        let top = heroTop - 24
        for lean in [-1.0, 0, 1] {
            let picture = try drawn(LuxRoom(plates: .empty, light: .sign, tire: top + 125 + 154, lean: lean))
            let name = CGRect(x: 61, y: top + 156, width: 280, height: 40), year = CGRect(x: 100, y: top + 196, width: 200, height: 20)
            let link = CGRect(x: 110, y: top + 222, width: 182, height: 30)
            XCTAssertGreaterThanOrEqual(contrast(Palette.ink, name, picture), 4.5, "name, \(lean)")
            XCTAssertGreaterThanOrEqual(contrast(Palette.onWall, year, picture), 4.5, "year, \(lean)")
            XCTAssertGreaterThanOrEqual(contrast(Palette.link, link, picture), 4.5, "link, \(lean)")
        }
    }

    /// The room has no color of its own, and its floor ends in the page exactly.
    func testTheRoomIsNeutralAndEndsInThePage() throws {
        let picture = try drawn(LuxRoom(tire: heroTop + HeroMetrics.baseline)), page = parts(Palette.page)
        for y in stride(from: 10, to: 860, by: 25) { for x in stride(from: 10, to: 400, by: 30) {
            let c = picture.at(x, y)
            XCTAssertLessThan(max(c.0, c.1, c.2) - min(c.0, c.1, c.2), 0.025, "\(x), \(y)")
        } }
        for x in stride(from: 5, to: 400, by: 20) {
            let c = picture.at(x, 868)
            XCTAssertEqual(c.0, page.0, accuracy: 0.008)
            XCTAssertEqual(c.1, page.1, accuracy: 0.008)
            XCTAssertEqual(c.2, page.2, accuracy: 0.008)
        }
    }

    /// The picture of the room is the room.
    func testThePictureIsTheSameRoom() throws {
        let tire = heroTop + HeroMetrics.baseline
        let live = try drawn(LuxRoom(tire: tire)), kept = try drawn(StudioWall(tire: tire))
        for y in stride(from: 10, to: 660, by: 37) { for x in stride(from: 8, to: 396, by: 41) {
            XCTAssertEqual(live.at(x, y).1, kept.at(x, y).1, accuracy: 0.02, "\(x), \(y)")
        } }
    }

    /// There is light on the wall, and none when the room is dark.
    func testTheLightIsThere() throws {
        let tire = heroTop + HeroMetrics.baseline
        let lit = try drawn(LuxRoom(tire: tire)), dark = try drawn(LuxRoom(tire: tire, lit: 0))
        XCTAssertGreaterThan(luminance(lit.at(201, 250)), luminance(lit.at(20, 60)) * 2)
        XCTAssertLessThan(luminance(dark.at(201, 250)), 0.004)
    }

    /// One zone is lit and it is the verdict's. Without one there is no needle and no color.
    func testOnlyTheVerdictsZoneIsLit() throws {
        func color(_ rating: SafetyRating?, at zone: SafetyRating) throws -> Double {
            let picture = try drawn(LuxArc(look: .verdict(rating), unit: 1).background(.black), CGSize(width: 402, height: 300), scale: 2)
            let angle = (VerdictScale.range(zone)!.lowerBound + 9.4) * .pi / 180, r = ScaleMeasure.radius - 7
            let c = picture.at(Int((ScaleMeasure.center.x + r * cos(angle)) * 2), Int((ScaleMeasure.center.y + r * sin(angle)) * 2))
            return max(c.0, c.1, c.2) - min(c.0, c.1, c.2)
        }
        for rating in VerdictScale.zones { for zone in VerdictScale.zones {
            let chroma = try color(rating, at: zone)
            if zone == rating { XCTAssertGreaterThan(chroma, 0.08, "\(rating)") } else { XCTAssertLessThan(chroma, 0.04, "\(rating) at \(zone)") }
        } }
        for zone in VerdictScale.zones { XCTAssertLessThan(try color(.insufficientData, at: zone), 0.04) }
        XCTAssertEqual(ScaleLook.verdict(.insufficientData).needleShown, 0)
        XCTAssertEqual(ScaleLook.verdict(nil).needleShown, 0)
    }

    /// Relighting a photo takes nothing from its outline.
    func testAPhotoKeepsItsOutline() throws {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 1
        for paint in [UIColor.red, .white, .black, UIColor(red: 0.1, green: 0.2, blue: 0.6, alpha: 1)] {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 560), format: format).image { context in
                paint.setFill()
                context.cgContext.fillEllipse(in: CGRect(x: 140, y: 90, width: 900, height: 380))
            }
            let photo = try XCTUnwrap(VehiclePhoto(image))
            func alpha(_ image: UIImage) throws -> [UInt8] {
                let cg = try XCTUnwrap(image.cgImage)
                var data = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
                data.withUnsafeMutableBytes { buffer in
                    CGContext(data: buffer.baseAddress, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                        .draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
                }
                return stride(from: 3, to: data.count, by: 4).map { data[$0] }
            }
            let before = try alpha(image), after = try alpha(photo.image)
            XCTAssertEqual(before.count, after.count)
            XCTAssertEqual(zip(before, after).filter { abs(Int($0) - Int($1)) > 1 }.count, 0)
        }
    }

    func testAScansLightGoesWithWhatIsDone() {
        XCTAssertGreaterThan(RoomLight.scanning(0).left, RoomLight.scanning(0).right)
        XCTAssertGreaterThan(RoomLight.scanning(1).right, RoomLight.scanning(1).left)
        var progress = ScanProgress(stages: ScanProgress.throughAdapter)
        XCTAssertEqual(progress.nextFraction ?? 0, 0.2, accuracy: 0.001)
        progress.finish(.adapter, "Connected")
        XCTAssertEqual(progress.nextFraction ?? 0, 0.4, accuracy: 0.001)
        XCTAssertEqual(ScaleLook.scanning(1, next: nil).bandShown, 0)
    }
}
