//
//  CarPhotoInput.swift
//  ClearDrive
//
//  Opens a picture from the camera or the library the right way up, with nothing but its pixels.
//

import CoreGraphics
import Foundation
import ImageIO

nonisolated enum CarPhotoInput {
    /// Full resolution up to 4096 across, so a 48-megapixel picture does not exhaust memory.
    static let longestSide = 4096

    /// Reads encoded picture data off the main actor.
    @concurrent
    static func load(_ data: Data) async throws -> CGImage { try decode(data) }

    /// Reads encoded picture data, applying its orientation.
    static func decode(_ data: Data) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw CarCutoutError.unreadable }
        return image
    }

    /// Redraws a picture so its top row is the top of the scene.
    static func upright(_ image: CGImage, orientation: CGImagePropertyOrientation) throws -> CGImage {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let turned = [.left, .leftMirrored, .right, .rightMirrored].contains(orientation)
        let size = turned ? CGSize(width: h, height: w) : CGSize(width: w, height: h)

        // In CoreGraphics coordinates, which count rows from the bottom.
        let transform: CGAffineTransform = switch orientation {
        case .up: .identity
        case .upMirrored: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0)
        case .down: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)
        case .downMirrored: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)
        case .right: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w)
        case .left: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0)
        case .leftMirrored: CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: h, ty: w)
        case .rightMirrored: CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        }
        return try CarPhotoBitmap.render(width: Int(size.width), height: Int(size.height)) { context in
            context.concatenate(transform)
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
    }

    /// The part of a camera picture the person saw in the viewfinder: the largest centered box of
    /// that shape.
    static func cropToViewfinder(_ image: CGImage, aspect: CGFloat) -> CGImage {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        guard w > 0, h > 0, aspect > 0 else { return image }
        let width = min(w, (h * aspect).rounded(.down))
        let height = min(h, (w / aspect).rounded(.down))
        let box = CGRect(x: ((w - width) / 2).rounded(.down), y: ((h - height) / 2).rounded(.down),
                         width: width, height: height)
        return image.cropping(to: box) ?? image
    }
}

#if canImport(UIKit)
import UIKit

extension CarCutout {
    /// From a UIImage, whichever way up it is stored.
    @concurrent
    nonisolated static func finish(
        _ image: UIImage, with segmenter: any ForegroundSegmenting = VisionSegmenter()
    ) async throws -> FinishedCarPhoto {
        guard let cgImage = image.cgImage else { throw CarCutoutError.unreadable }
        let upright = try CarPhotoInput.upright(cgImage, orientation: image.imageOrientation.exif)
        return try make(from: upright, with: segmenter)
    }
}

extension UIImage.Orientation {
    nonisolated var exif: CGImagePropertyOrientation {
        switch self {
        case .up: .up
        case .upMirrored: .upMirrored
        case .down: .down
        case .downMirrored: .downMirrored
        case .left: .left
        case .leftMirrored: .leftMirrored
        case .right: .right
        case .rightMirrored: .rightMirrored
        @unknown default: .up
        }
    }
}
#endif
