//
//  VINTextRecognizer.swift
//  ClearDrive
//
//  Reads text from a picture with Apple's on-device Vision. The picture is handled in memory and
//  is never written anywhere or sent anywhere.
//

import CoreVideo
import ImageIO
import Vision

nonisolated enum VINTextRecognizer {
    /// Every line seen, each with the reader's best few readings of it.
    static func lines(in image: CGImage, orientation: CGImagePropertyOrientation = .up, smallText: Bool = true) throws -> [String] {
        try run(VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:]), smallText: smallText)
    }

    static func lines(in buffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) throws -> [String] {
        try run(VNImageRequestHandler(cvPixelBuffer: buffer, orientation: orientation, options: [:]), smallText: false)
    }

    private static func run(_ handler: VNImageRequestHandler, smallText: Bool) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // Language correction turns a VIN into words.
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        request.minimumTextHeight = smallText ? 0.006 : 0.015
        try handler.perform([request])
        return (request.results ?? []).flatMap { $0.topCandidates(3).map(\.string) }
    }

    /// A downscaled, upright picture from photo data, in memory only.
    static func image(from data: Data, longestSide: Int = 3000) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
