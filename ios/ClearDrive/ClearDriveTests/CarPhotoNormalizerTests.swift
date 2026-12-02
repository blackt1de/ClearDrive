import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import ClearDrive

final class CarPhotoNormalizerTests: XCTestCase {
    /// Every usable subject ends up the same width, on the same line, the right shape.
    private func check(_ cutout: CGImage, box: CGRect, file: StaticString = #filePath, line: UInt = #line) throws {
        let photo = try CarPhotoNormalizer.normalize(cutout)
        XCTAssertEqual(photo.image.width, 1200, file: file, line: line)
        XCTAssertEqual(photo.image.height, 760, file: file, line: line)
        XCTAssertEqual(photo.source, box, file: file, line: line)

        let bounds = try XCTUnwrap(CarPhotoNormalizer.alphaBounds(of: photo.image), file: file, line: line)
        XCTAssertEqual(bounds.minX, 120, file: file, line: line)
        XCTAssertEqual(bounds.width, 960, file: file, line: line)
        XCTAssertEqual(bounds.maxY, 748, "tires on the line", file: file, line: line)
        XCTAssertEqual(bounds.height, box.height * 960 / box.width, accuracy: 1, "not stretched", file: file, line: line)
        XCTAssertGreaterThanOrEqual(bounds.minY, 12, "not cropped", file: file, line: line)
    }

    func testInputsOfEveryShapeGetTheSameWidthAndBaseline() throws {
        let inputs: [(Int, Int, CGRect)] = [
            (2400, 1800, CGRect(x: 300, y: 600, width: 1800, height: 700)),   // ordinary
            (4000, 1000, CGRect(x: 100, y: 200, width: 3600, height: 600)),   // wide picture, long subject
            (1500, 4000, CGRect(x: 100, y: 1500, width: 1300, height: 500)),  // tall picture
            (1600, 1200, CGRect(x: 200, y: 300, width: 960, height: 736)),    // tallest at full width
            (2400, 1800, CGRect(x: 20, y: 20, width: 700, height: 300)),      // off center, top left
            (2400, 1800, CGRect(x: 1600, y: 1400, width: 750, height: 350)),  // off center, bottom right
            (1200, 900, CGRect(x: 300, y: 300, width: 480, height: 200)),     // enlarged
            (2401, 1801, CGRect(x: 301, y: 603, width: 1777, height: 691))    // odd sizes
        ]
        for (width, height, box) in inputs {
            try check(try TestImage.cutout(width, height, box: box), box: box)
        }
    }

    func testPixelsStayInTheirPlace() throws {
        // Left half red, right half blue, with a green strip along the bottom.
        let cutout = try CarPhotoBitmap.render(width: 1600, height: 1200) { context in
            context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 200, y: 400, width: 600, height: 500))
            context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
            context.fill(CGRect(x: 800, y: 400, width: 600, height: 500))
            context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
            context.fill(CGRect(x: 200, y: 400, width: 1200, height: 100))
        }
        let pixels = try CarPhotoBitmap.pixels(of: CarPhotoNormalizer.normalize(cutout).image)
        func color(_ x: Int, _ y: Int) -> [UInt8] { Array(pixels[(y * 1200 + x) * 4..<(y * 1200 + x) * 4 + 4]) }
        XCTAssertEqual(color(300, 460), [255, 0, 0, 255])
        XCTAssertEqual(color(900, 460), [0, 0, 255, 255])
        XCTAssertEqual(color(600, 720), [0, 255, 0, 255])
        XCTAssertEqual(color(60, 460), [0, 0, 0, 0])
        XCTAssertEqual(color(600, 755), [0, 0, 0, 0])
    }

    func testSoftEdgesStillMeasureTheSame() throws {
        // A faint fringe under the threshold is background.
        let box = CGRect(x: 300, y: 600, width: 1800, height: 700)
        let cutout = try CarPhotoBitmap.render(width: 2400, height: 1800) { context in
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 0.03)
            context.fill(CGRect(x: 250, y: 450, width: 1900, height: 800))
            context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: box.minX, y: 1800 - box.maxY, width: box.width, height: box.height))
        }
        try check(cutout, box: box)
    }

    func testEmptyIsNothingFound() throws {
        assertThrows(.nothingFound, try CarPhotoNormalizer.normalize(TestImage.cutout(2400, 1800, box: nil)))
    }

    func testTinyIsTooSmall() throws {
        // Too few pixels.
        assertThrows(.tooSmall, try CarPhotoNormalizer.normalize(
            TestImage.cutout(1200, 900, box: CGRect(x: 400, y: 400, width: 479, height: 200))))
        // Enough pixels, but a small part of a large picture.
        assertThrows(.tooSmall, try CarPhotoNormalizer.normalize(
            TestImage.cutout(4000, 3000, box: CGRect(x: 1500, y: 1400, width: 900, height: 350))))
    }

    func testEachEdgeIsRefused() throws {
        let boxes = [
            CGRect(x: 0, y: 600, width: 1800, height: 700), CGRect(x: 600, y: 600, width: 1800, height: 700),
            CGRect(x: 300, y: 0, width: 1800, height: 700), CGRect(x: 300, y: 1100, width: 1800, height: 700)
        ]
        for box in boxes {
            assertThrows(.touchesEdge, try CarPhotoNormalizer.normalize(TestImage.cutout(2400, 1800, box: box)))
        }
    }

    /// The width each shape gets. From 1.31 up every car is 960 wide; below that it is as tall as
    /// the canvas allows; taller than wide is refused.
    func testTheWidthOfEveryRatio() throws {
        let widths: [(ratio: CGFloat, width: CGFloat?)] = [
            (0.8, nil), (0.9, nil), (0.99, nil),
            (1.0, 736), (1.1, 809.6), (1.2, 883.2), (1.3, 956.8),
            (1.31, 960), (1.4, 960), (1.5, 960), (1.667, 960), (1.8, 960), (2.0, 960), (2.5, 960), (3.0, 960)
        ]
        for (ratio, width) in widths {
            let box = CGRect(x: 300, y: 250, width: 1200, height: (1200 / ratio).rounded())
            let cutout = try TestImage.cutout(1800, 2000, box: box)
            guard let width else {
                assertThrows(.tooTall, try CarPhotoNormalizer.normalize(cutout))
                continue
            }
            let photo = try CarPhotoNormalizer.normalize(cutout)
            let bounds = try XCTUnwrap(CarPhotoNormalizer.alphaBounds(of: photo.image))
            XCTAssertEqual(photo.image.height, 760)
            XCTAssertEqual(bounds.width, width, accuracy: 2, "ratio \(ratio)")
            XCTAssertEqual(bounds.midX, 600, accuracy: 1, "centered at ratio \(ratio)")
            XCTAssertEqual(bounds.maxY, 748, "tires on the line at ratio \(ratio)")
            XCTAssertGreaterThanOrEqual(bounds.minY, 12, "not cropped at ratio \(ratio)")
            XCTAssertEqual(photo.subject.width / photo.subject.height, box.width / box.height,
                           accuracy: 0.0001, "not stretched at ratio \(ratio)")
            XCTAssertEqual(photo.source, box)
        }
    }

    // MARK: - Orientation

    /// Stored with each orientation, all eight come out upright and measure the same.
    func testEveryStoredOrientationComesOutTheSame() throws {
        let box = CGRect(x: 300, y: 900, width: 1800, height: 700)
        let upright = try TestImage.cutout(2400, 1800, box: box)
        let expected = try CarPhotoBitmap.pixels(of: upright)
        for raw in UInt32(1)...8 {
            let orientation = try XCTUnwrap(CGImagePropertyOrientation(rawValue: raw))
            let stored = try CarPhotoInput.upright(upright, orientation: Self.inverse[orientation] ?? orientation)
            let turned = raw >= 5
            XCTAssertEqual(stored.width, turned ? 1800 : 2400)
            let restored = try CarPhotoInput.upright(stored, orientation: orientation)
            XCTAssertEqual(restored.width, 2400)
            XCTAssertTrue(try CarPhotoBitmap.pixels(of: restored) == expected, "orientation \(raw)")
            try check(restored, box: box)
        }
    }

    /// The turns above must agree with ImageIO's reading of a real EXIF tag.
    func testExifOrientationInAFileMatchesOurTurns() throws {
        let stored = try TestImage.scene(800, 600, box: CGRect(x: 60, y: 40, width: 500, height: 200))
        for raw in UInt32(1)...8 {
            let data = try Self.encode(stored, as: .png, properties: [kCGImagePropertyOrientation: raw])
            let decoded = try CarPhotoInput.decode(data)
            let ours = try CarPhotoInput.upright(stored, orientation: XCTUnwrap(CGImagePropertyOrientation(rawValue: raw)))
            XCTAssertEqual(decoded.width, ours.width, "orientation \(raw)")
            let a = try CarPhotoBitmap.pixels(of: decoded), b = try CarPhotoBitmap.pixels(of: ours)
            XCTAssertEqual(a.count, b.count)
            let far = zip(a, b).filter { abs(Int($0) - Int($1)) > 8 }.count
            XCTAssertLessThan(Double(far) / Double(a.count), 0.01, "orientation \(raw)")
        }
    }

    @MainActor
    func testUIImageOrientationIsApplied() async throws {
        let box = CGRect(x: 300, y: 600, width: 1800, height: 700)
        let scene = try TestImage.scene(2400, 1800, box: box)
        let stored = try CarPhotoInput.upright(scene, orientation: .left)
        let photo = try await CarCutout.finish(
            UIImage(cgImage: stored, scale: 1, orientation: .right), with: FakeSegmenter(boxes: [box]))
        XCTAssertEqual(photo.source, box)
        XCTAssertEqual(photo.subject.maxY, 748)
    }

    func testUnreadableData() {
        assertThrows(.unreadable, try CarPhotoInput.decode(Data("not a picture".utf8)))
    }

    func testHugePicturesAreCapped() throws {
        let data = try Self.encode(TestImage.scene(5000, 3000, box: CGRect(x: 500, y: 500, width: 900, height: 400)),
                                   as: .jpeg, properties: [:])
        XCTAssertEqual(try CarPhotoInput.decode(data).width, 4096)
    }

    func testOnlyWhatTheViewfinderShowedIsUsed() throws {
        let portrait = try TestImage.scene(3024, 4032, box: .zero)
        let cropped = CarPhotoInput.cropToViewfinder(portrait, aspect: 4 / 3)
        XCTAssertEqual(cropped.width, 3024)
        XCTAssertEqual(cropped.height, 2268)
        let landscape = try TestImage.scene(4032, 3024, box: .zero)
        XCTAssertEqual(CarPhotoInput.cropToViewfinder(landscape, aspect: 4 / 3).width, 4032)
    }

    static func encode(_ image: CGImage, as type: UTType, properties: [CFString: Any]) throws -> Data {
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private static let inverse: [CGImagePropertyOrientation: CGImagePropertyOrientation] = [.left: .right, .right: .left]
}
