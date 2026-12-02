//
//  CarCutout.swift
//  ClearDrive
//
//  Turns a picture into the finished car photo: choose the subject, remove the
//  background, then size it to match every other car. Everything here is pixels in,
//  pixels out. Nothing checks that the subject is a car or that the angle is right.
//

import CoreGraphics
import Foundation

/// Why a picture could not be used.
nonisolated enum CarCutoutError: String, Error, Equatable, CaseIterable {
    /// No subject near the middle of the picture.
    case nothingFound
    /// Too few pixels across to be sharp at the finished size.
    case tooSmall
    /// The subject runs off the picture.
    case touchesEdge
    /// Taller than it is wide, so not a view of a car from a front corner.
    case tooTall
    case tooBlurry
    case tooDark
    /// The picture could not be opened.
    case unreadable
    /// The system could not separate the subject.
    case cannotProcess
}

/// Coverage for every pixel of a picture, 0 to 255, rows from the top.
nonisolated struct AlphaMask: Equatable, Sendable {
    let width: Int
    let height: Int
    let values: [UInt8]
}

/// Which subject each pixel belongs to: 0 is background, 1 and up are subjects.
/// Usually coarser than the picture it describes.
nonisolated struct InstanceMap: Equatable, Sendable {
    let width: Int
    let height: Int
    let labels: [UInt8]
}

/// Finds the subjects in a picture. Vision on a device; a fake in tests and the demo.
nonisolated protocol ForegroundSegmenting: Sendable {
    func segment(_ image: CGImage) throws -> any SegmentedImage
}

nonisolated protocol SegmentedImage {
    var instances: InstanceMap { get }
    /// Full-resolution coverage for one subject, the same size as the picture.
    func mask(for label: Int) throws -> AlphaMask
}

nonisolated enum CarCutout {
    /// Blocking work, run off the main actor. `image` must already be upright.
    @concurrent
    static func finish(_ image: CGImage, with segmenter: any ForegroundSegmenting) async throws -> FinishedCarPhoto {
        try make(from: image, with: segmenter)
    }

    static func make(from image: CGImage, with segmenter: any ForegroundSegmenting) throws -> FinishedCarPhoto {
        let mask: AlphaMask
        do {
            let segmented = try segmenter.segment(image)
            guard let label = chooseInstance(in: segmented.instances) else { throw CarCutoutError.nothingFound }
            mask = try segmented.mask(for: label)
        } catch let error as CarCutoutError {
            throw error
        } catch {
            throw CarCutoutError.cannotProcess
        }
        try Task.checkCancellation()

        let cutout = try apply(mask, to: image)
        let finished = try CarPhotoNormalizer.normalize(cutout)
        try CarPhotoQuality.check(finished, in: image)
        return finished
    }

    // MARK: - Choosing the subject

    /// The subject covering the most of the picture, with pixels counting for less the
    /// farther they are from the middle. Nil when nothing is near the middle.
    static func chooseInstance(in map: InstanceMap) -> Int? {
        guard map.width > 0, map.height > 0, map.labels.count == map.width * map.height else { return nil }
        var scores = [Double](repeating: 0, count: 256)
        let halfWidth = Double(map.width) / 2
        let halfHeight = Double(map.height) / 2
        for y in 0..<map.height {
            let dy = (Double(y) + 0.5 - halfHeight) / halfHeight
            for x in 0..<map.width {
                let label = Int(map.labels[y * map.width + x])
                guard label != 0 else { continue }
                let dx = (Double(x) + 0.5 - halfWidth) / halfWidth
                scores[label] += max(0, 1 - (dx * dx + dy * dy).squareRoot())
            }
        }
        guard let best = scores.indices.max(by: { scores[$0] < scores[$1] }) else { return nil }
        // A fleck of a few pixels is not a subject.
        let smallest = Double(map.width * map.height) * 0.002
        return scores[best] >= smallest ? best : nil
    }

    // MARK: - Removing the background

    static func apply(_ mask: AlphaMask, to image: CGImage) throws -> CGImage {
        guard mask.width == image.width, mask.height == image.height,
              mask.values.count == mask.width * mask.height else { throw CarCutoutError.cannotProcess }
        return try CarPhotoBitmap.render(width: image.width, height: image.height) { context in
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        } edit: { pixels, bytesPerRow in
            mask.values.withUnsafeBufferPointer { coverage in
                for y in 0..<mask.height {
                    for x in 0..<mask.width {
                        let alpha = Int(coverage[y * mask.width + x])
                        guard alpha < 255 else { continue }
                        let i = y * bytesPerRow + x * 4
                        for channel in 0..<4 {
                            pixels[i + channel] = UInt8((Int(pixels[i + channel]) * alpha + 127) / 255)
                        }
                    }
                }
            }
        }
    }
}

/// One place that makes 8-bit sRGB bitmaps, premultiplied RGBA, rows from the top.
nonisolated enum CarPhotoBitmap {
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func render(
        width: Int, height: Int,
        draw: (CGContext) -> Void,
        edit: (UnsafeMutablePointer<UInt8>, Int) -> Void = { _, _ in }
    ) throws -> CGImage {
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let data = context.data else { throw CarCutoutError.cannotProcess }
        context.interpolationQuality = .high
        draw(context)
        edit(data.assumingMemoryBound(to: UInt8.self), context.bytesPerRow)
        guard let image = context.makeImage() else { throw CarCutoutError.cannotProcess }
        return image
    }

    /// The picture's bytes as premultiplied RGBA, tightly packed, rows from the top.
    static func pixels(of image: CGImage) throws -> [UInt8] {
        var out = [UInt8](repeating: 0, count: image.width * image.height * 4)
        _ = try render(width: image.width, height: image.height) { context in
            // Copied exactly, so nothing is resampled.
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        } edit: { bytes, bytesPerRow in
            out.withUnsafeMutableBufferPointer { target in
                for y in 0..<image.height {
                    (target.baseAddress! + y * image.width * 4)
                        .update(from: bytes + y * bytesPerRow, count: image.width * 4)
                }
            }
        }
        return out
    }
}
