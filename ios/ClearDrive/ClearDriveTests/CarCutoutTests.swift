import CoreGraphics
import CoreImage
import XCTest
@testable import ClearDrive

final class CarCutoutTests: XCTestCase {
    private let box = CGRect(x: 300, y: 600, width: 1800, height: 700)

    // MARK: - Choosing the subject

    private func map(_ boxes: [(UInt8, CGRect)]) -> InstanceMap {
        InstanceMap(width: 100, height: 100, labels: (0..<10_000).map { i in
            boxes.last { $0.1.contains(CGPoint(x: i % 100, y: i / 100)) }?.0 ?? 0
        })
    }

    func testTheCenteredSubjectBeatsALargerOneAtTheSide() {
        let chosen = CarCutout.chooseInstance(in: map([
            (1, CGRect(x: 0, y: 0, width: 25, height: 100)),
            (2, CGRect(x: 35, y: 40, width: 45, height: 25))
        ]))
        XCTAssertEqual(chosen, 2)
    }

    func testTheLargerOfTwoCenteredSubjectsWins() {
        let chosen = CarCutout.chooseInstance(in: map([
            (1, CGRect(x: 20, y: 35, width: 60, height: 30)),
            (2, CGRect(x: 45, y: 45, width: 5, height: 20))
        ]))
        XCTAssertEqual(chosen, 1)
    }

    func testAnOffCenterSubjectOnItsOwnIsChosen() {
        XCTAssertEqual(CarCutout.chooseInstance(in: map([(3, CGRect(x: 5, y: 60, width: 50, height: 30))])), 3)
    }

    func testNothingIsChosenFromAnEmptyMapAFleckOrACorner() {
        XCTAssertNil(CarCutout.chooseInstance(in: map([])))
        XCTAssertNil(CarCutout.chooseInstance(in: map([(1, CGRect(x: 50, y: 50, width: 3, height: 3))])))
        XCTAssertNil(CarCutout.chooseInstance(in: map([(1, CGRect(x: 0, y: 0, width: 12, height: 12))])))
        XCTAssertNil(CarCutout.chooseInstance(in: InstanceMap(width: 0, height: 0, labels: [])))
        XCTAssertNil(CarCutout.chooseInstance(in: InstanceMap(width: 2, height: 2, labels: [1])))
    }

    // MARK: - The whole path

    func testOnlyTheChosenSubjectIsKept() throws {
        let scene = try TestImage.scene(2400, 1800, box: box)
        let photo = try CarCutout.make(from: scene, with: FakeSegmenter(boxes: [
            CGRect(x: 0, y: 0, width: 2400, height: 200), box
        ]))
        XCTAssertEqual(photo.source, box)
        let pixels = try CarPhotoBitmap.pixels(of: photo.image)
        XCTAssertEqual(pixels[(100 * 1200 + 600) * 4 + 3], 0, "background is clear")
        XCTAssertEqual(pixels[(660 * 1200 + 600) * 4 + 3], 255, "subject is solid")
    }

    func testPartialCoverageIsKept() throws {
        let scene = try TestImage.scene(4, 1, box: .zero, brightness: 1)
        let cut = try CarCutout.apply(AlphaMask(width: 4, height: 1, values: [0, 128, 255, 64]), to: scene)
        XCTAssertEqual(try CarPhotoBitmap.pixels(of: cut),
                       [0, 0, 0, 0, 128, 128, 128, 128, 255, 255, 255, 255, 64, 64, 64, 64])
    }

    // MARK: - Failures

    private func make(_ scene: CGImage, _ segmenter: FakeSegmenter) throws -> FinishedCarPhoto {
        try CarCutout.make(from: scene, with: segmenter)
    }

    func testEachFailureIsNamed() throws {
        let scene = try TestImage.scene(2400, 1800, box: box)
        assertThrows(.nothingFound, try make(scene, FakeSegmenter()))
        assertThrows(.nothingFound, try make(scene, FakeSegmenter(failure: CarCutoutError.nothingFound)))
        assertThrows(.tooSmall, try make(scene, FakeSegmenter(boxes: [CGRect(x: 1000, y: 800, width: 400, height: 200)])))
        assertThrows(.touchesEdge, try make(scene, FakeSegmenter(boxes: [CGRect(x: 0, y: 600, width: 1800, height: 700)])))
        assertThrows(.tooTall, try make(scene, FakeSegmenter(boxes: [CGRect(x: 700, y: 200, width: 900, height: 1400)])))
        assertThrows(.cannotProcess, try make(scene, FakeSegmenter(failure: FakeSegmenter.Broken())))
        assertThrows(.cannotProcess, try make(scene, FakeSegmenter(boxes: [box], maskSize: CGSize(width: 10, height: 10))))
    }

    func testDarkIsNamedAndADarkSubjectInLightIsNot() throws {
        let night = try TestImage.scene(2400, 1800, box: box, brightness: 0.05)
        assertThrows(.tooDark, try make(night, FakeSegmenter(boxes: [box])))

        let blackCar = try CarPhotoBitmap.render(width: 2400, height: 1800) { context in
            context.setFillColor(red: 0.7, green: 0.7, blue: 0.7, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 2400, height: 1800))
            context.setFillColor(red: 0.02, green: 0.02, blue: 0.02, alpha: 1)
            context.fill(CGRect(x: 300, y: 500, width: 1800, height: 700))
            context.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
            for x in stride(from: 400, to: 2000, by: 100) { context.fill(CGRect(x: x, y: 600, width: 8, height: 500)) }
        }
        XCTAssertNoThrow(try make(blackCar, FakeSegmenter(boxes: [box])))
    }

    func testBlurIsNamedAndSharpIsNot() throws {
        let sharp = try TestImage.scene(2400, 1800, box: box)
        XCTAssertNoThrow(try make(sharp, FakeSegmenter(boxes: [box])))

        let soft = CIImage(cgImage: sharp).clampedToExtent().applyingGaussianBlur(sigma: 30)
        let blurred = try XCTUnwrap(CIContext().createCGImage(soft, from: CGRect(x: 0, y: 0, width: 2400, height: 1800)))
        assertThrows(.tooBlurry, try make(blurred, FakeSegmenter(boxes: [box])))
    }

    @MainActor
    func testEveryFailureHasItsOwnWords() {
        XCTAssertEqual(Set(CarCutoutError.allCases.map(\.title)).count, CarCutoutError.allCases.count)
        for error in CarCutoutError.allCases {
            XCTAssertFalse(error.title.isEmpty)
            XCTAssertFalse(error.advice.isEmpty)
        }
    }

    // MARK: - Vision

    /// Says whether Vision runs here, rather than passing without it. It needs a real device or a
    /// simulator that supports it; what it finds in a picture of a car is not tested.
    func testVisionRuns() throws {
        let scene = try TestImage.scene(1600, 1200, box: CGRect(x: 400, y: 400, width: 800, height: 400))
        do {
            let segmented = try VisionSegmenter().segment(scene)
            XCTAssertEqual(segmented.instances.labels.count, segmented.instances.width * segmented.instances.height)
            if let label = CarCutout.chooseInstance(in: segmented.instances) {
                let mask = try segmented.mask(for: label)
                XCTAssertEqual(mask.width, 1600)
                XCTAssertEqual(mask.height, 1200)
            }
        } catch CarCutoutError.nothingFound {
            // Vision ran and found no subject in a drawn box, which is a fair answer.
        } catch {
            throw XCTSkip("Vision does not run here: \(error.localizedDescription)")
        }
    }

    func testVisionBuffersAreReadByRow() throws {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 3, 2, kCVPixelFormatType_OneComponent32Float, nil, &buffer)
        let pixels = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(pixels, [])
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixels))
        let stride = CVPixelBufferGetBytesPerRow(pixels)
        for (y, row) in [[Float(0), 0.4, 1], [0.75, -1, 2]].enumerated() {
            let start = base.advanced(by: y * stride).assumingMemoryBound(to: Float.self)
            for (x, value) in row.enumerated() { start[x] = value }
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])
        XCTAssertEqual(try VisionSegmenter.mask(in: pixels),
                       AlphaMask(width: 3, height: 2, values: [0, 0, 255, 149, 0, 255]))
        assertThrows(.cannotProcess, try VisionSegmenter.labels(in: pixels))
    }
}
