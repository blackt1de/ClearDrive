//
//  CarPhotoNormalizer.swift
//  ClearDrive
//
//  Makes every car the same width, standing on the same line, on the same canvas. One too tall
//  for that width is made smaller until it fits, centered on the same line. Never stretched and
//  never cropped.
//

import CoreGraphics

/// A finished photo. The normalizer makes these, so one is always on the standard canvas.
nonisolated struct FinishedCarPhoto: Equatable, @unchecked Sendable {
    let image: CGImage

    /// Where the subject sits in the canvas, from the top left.
    let subject: CGRect
    /// Where the subject was in the picture it came from, from the top left.
    let source: CGRect

    fileprivate init(image: CGImage, subject: CGRect, source: CGRect) {
        self.image = image
        self.subject = subject
        self.source = source
    }
}

nonisolated enum CarPhotoNormalizer {
    static let canvas = CGSize(width: 1200, height: 760)
    /// The width of every subject at least 1.31 times as wide as it is tall, which is room for
    /// vans and off-roaders seen from a front corner.
    static let subjectWidth: CGFloat = 960
    /// The row the tires stand on, from the top.
    static let baseline: CGFloat = 748
    /// The least space kept above the tallest subject.
    static let headroom: CGFloat = 12
    /// The tallest a subject is drawn.
    static var tallest: CGFloat { baseline - headroom }

    /// Coverage below this is treated as background (5 percent).
    static let alphaThreshold: UInt8 = 13
    /// Fewer pixels than this across would be enlarged more than twice.
    static let smallestWidth = 480
    /// A subject narrower than this share of the picture was taken from too far away.
    static let smallestShare = 0.25

    static func normalize(_ cutout: CGImage) throws -> FinishedCarPhoto {
        guard let bounds = try alphaBounds(of: cutout) else { throw CarCutoutError.nothingFound }

        let margin = max(2, CGFloat(min(cutout.width, cutout.height)) * 0.004)
        guard bounds.minX >= margin, bounds.minY >= margin,
              bounds.maxX <= CGFloat(cutout.width) - margin,
              bounds.maxY <= CGFloat(cutout.height) - margin else { throw CarCutoutError.touchesEdge }

        guard Int(bounds.width) >= smallestWidth,
              bounds.width >= CGFloat(cutout.width) * smallestShare else { throw CarCutoutError.tooSmall }

        // No car seen from a front corner is taller than it is wide.
        guard bounds.height <= bounds.width else { throw CarCutoutError.tooTall }
        let scale = min(subjectWidth / bounds.width, tallest / bounds.height)
        let width = bounds.width * scale, height = bounds.height * scale
        guard let trimmed = cutout.cropping(to: bounds) else { throw CarCutoutError.cannotProcess }

        let subject = CGRect(x: (canvas.width - width) / 2, y: baseline - height,
                             width: width, height: height)
        let image = try CarPhotoBitmap.render(width: Int(canvas.width), height: Int(canvas.height)) { context in
            // CoreGraphics counts rows from the bottom.
            context.draw(trimmed, in: CGRect(x: subject.minX, y: canvas.height - baseline,
                                             width: subject.width, height: subject.height))
        }
        return FinishedCarPhoto(image: image, subject: subject, source: bounds)
    }

    /// The smallest box holding every visible pixel, from the top left. Nil when there are none.
    static func alphaBounds(of image: CGImage) throws -> CGRect? {
        let pixels = try CarPhotoBitmap.pixels(of: image)
        var minX = image.width, minY = image.height, maxX = -1, maxY = -1
        for y in 0..<image.height {
            let row = y * image.width * 4
            for x in 0..<image.width where pixels[row + x * 4 + 3] >= alphaThreshold {
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = y
            }
        }
        guard maxX >= 0 else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }
}

/// Two cheap checks, set to refuse only what is plainly unusable. They judge light and
/// sharpness, nothing about what is in the picture.
nonisolated enum CarPhotoQuality {
    /// Below this, even the brightest twentieth of the picture is nearly black (0 to 255).
    static let darkestHighlight = 46
    /// Variance of the Laplacian at the finished size. Low on purpose: smooth, sharp objects
    /// measure about 17 and a plainly blurred one under 2. Not yet checked on real cars.
    static let leastSharpness = 3.0

    static func check(_ finished: FinishedCarPhoto, in original: CGImage) throws {
        guard try highlight(of: original) >= darkestHighlight else { throw CarCutoutError.tooDark }
        guard try sharpness(of: finished) >= leastSharpness else { throw CarCutoutError.tooBlurry }
    }

    /// The 95th percentile brightness of the whole picture. Not the subject's, so a black car in
    /// daylight is not called dark.
    static func highlight(of image: CGImage) throws -> Int {
        let side = 96
        let small = try CarPhotoBitmap.render(width: side, height: side) { context in
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        let luma = luma(try CarPhotoBitmap.pixels(of: small)).sorted()
        return luma[luma.count * 95 / 100]
    }

    /// Edge energy inside the subject, away from the cut line, measured at the size it is shown.
    static func sharpness(of finished: FinishedCarPhoto) throws -> Double {
        let image = finished.image
        let pixels = try CarPhotoBitmap.pixels(of: image)
        let luma = luma(pixels)
        let w = image.width, inset = 6
        func solid(_ x: Int, _ y: Int) -> Bool { pixels[(y * w + x) * 4 + 3] == 255 }

        var count = 0.0, sum = 0.0, squares = 0.0
        for y in inset..<(image.height - inset) {
            for x in inset..<(w - inset)
            where solid(x, y) && solid(x - inset, y) && solid(x + inset, y) && solid(x, y - inset) && solid(x, y + inset) {
                let i = y * w + x
                let value = Double(4 * luma[i] - luma[i - 1] - luma[i + 1] - luma[i - w] - luma[i + w])
                count += 1
                sum += value
                squares += value * value
            }
        }
        // Too little of it is solid to judge, so it is not called blurry.
        guard count > 500 else { return .infinity }
        let mean = sum / count
        return squares / count - mean * mean
    }

    private static func luma(_ rgba: [UInt8]) -> [Int] {
        stride(from: 0, to: rgba.count, by: 4).map {
            (Int(rgba[$0]) * 54 + Int(rgba[$0 + 1]) * 183 + Int(rgba[$0 + 2]) * 19) >> 8
        }
    }
}
