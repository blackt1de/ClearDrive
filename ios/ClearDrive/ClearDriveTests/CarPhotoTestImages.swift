import CoreGraphics
import XCTest
@testable import ClearDrive

/// Pictures made for tests. Boxes are from the top left.
enum TestImage {
    /// A red box with a dark grid, so it has edges to measure, on nothing.
    static func cutout(_ width: Int, _ height: Int, box: CGRect?) throws -> CGImage {
        try CarPhotoBitmap.render(width: width, height: height) { context in
            guard let box else { return }
            draw(box, height: height, in: context)
        }
    }

    /// The same box on a light scene.
    static func scene(_ width: Int, _ height: Int, box: CGRect, brightness: CGFloat = 0.8) throws -> CGImage {
        try CarPhotoBitmap.render(width: width, height: height) { context in
            context.setFillColor(red: brightness, green: brightness, blue: brightness, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            if brightness > 0.2 { draw(box, height: height, in: context) }
        }
    }

    private static func draw(_ box: CGRect, height: Int, in context: CGContext) {
        let flipped = CGRect(x: box.minX, y: CGFloat(height) - box.maxY, width: box.width, height: box.height)
        context.setFillColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 1)
        context.fill(flipped)
        context.setFillColor(red: 0.05, green: 0.05, blue: 0.05, alpha: 1)
        for x in stride(from: flipped.minX + 20, to: flipped.maxX - 20, by: 40) {
            context.fill(CGRect(x: x, y: flipped.minY, width: 12, height: flipped.height))
        }
    }

}

/// Says exactly which boxes are subjects.
nonisolated struct FakeSegmenter: ForegroundSegmenting {
    struct Broken: Error {}
    var boxes: [CGRect] = []
    var failure: (any Error)?
    var maskSize: CGSize?

    func segment(_ image: CGImage) throws -> any SegmentedImage {
        if let failure { throw failure }
        return Segmented(boxes: boxes, width: image.width, height: image.height, maskSize: maskSize)
    }

    private struct Segmented: SegmentedImage {
        let boxes: [CGRect]
        let width: Int
        let height: Int
        let maskSize: CGSize?

        var instances: InstanceMap {
            let w = 100, h = 100
            return InstanceMap(width: w, height: h, labels: (0..<w * h).map { i in
                let point = CGPoint(x: (Double(i % w) + 0.5) * Double(width) / 100,
                                    y: (Double(i / w) + 0.5) * Double(height) / 100)
                return UInt8((boxes.firstIndex { $0.contains(point) } ?? -1) + 1)
            })
        }

        func mask(for label: Int) throws -> AlphaMask {
            let w = Int(maskSize?.width ?? CGFloat(width)), h = Int(maskSize?.height ?? CGFloat(height))
            let box = boxes[label - 1]
            return AlphaMask(width: w, height: h, values: (0..<w * h).map {
                box.contains(CGPoint(x: Double($0 % w) + 0.5, y: Double($0 / w) + 0.5)) ? 255 : 0
            })
        }
    }
}

func assertThrows<T>(
    _ expected: CarCutoutError, _ work: @autoclosure () throws -> T,
    file: StaticString = #filePath, line: UInt = #line
) {
    XCTAssertThrowsError(try work(), file: file, line: line) {
        XCTAssertEqual($0 as? CarCutoutError, expected, file: file, line: line)
    }
}
