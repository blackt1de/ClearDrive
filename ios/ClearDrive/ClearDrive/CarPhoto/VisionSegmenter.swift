//
//  VisionSegmenter.swift
//  ClearDrive
//
//  Finds foreground subjects with Vision, on the phone. Nothing leaves the device.
//

import CoreGraphics
import CoreVideo
import Vision

nonisolated struct VisionSegmenter: ForegroundSegmenting {
    func segment(_ image: CGImage) throws -> any SegmentedImage {
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up)
        let request = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([request])
        guard let observation = request.results?.first else { throw CarCutoutError.nothingFound }
        return Result(observation: observation, handler: handler,
                      instances: try Self.labels(in: observation.instanceMask))
    }

    private struct Result: SegmentedImage {
        let observation: VNInstanceMaskObservation
        let handler: VNImageRequestHandler
        let instances: InstanceMap

        func mask(for label: Int) throws -> AlphaMask {
            let buffer = try observation.generateScaledMaskForImage(forInstances: [label], from: handler)
            return try VisionSegmenter.mask(in: buffer)
        }
    }

    /// The label buffer is one byte per pixel.
    static func labels(in buffer: CVPixelBuffer) throws -> InstanceMap {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent8 else {
            throw CarCutoutError.cannotProcess
        }
        return try read(buffer, as: UInt8.self) { InstanceMap(width: $0, height: $1, labels: $2) }
    }

    /// The scaled mask is one 32-bit float per pixel, 0 to 1. The outermost part of its soft edge
    /// carries the background's color, so it is dropped to avoid a halo on the pine panel.
    static func mask(in buffer: CVPixelBuffer) throws -> AlphaMask {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent32Float else {
            throw CarCutoutError.cannotProcess
        }
        return try read(buffer, as: Float.self) { width, height, values in
            AlphaMask(width: width, height: height,
                      values: values.map { UInt8((min(max(($0 - 0.4) / 0.6, 0), 1) * 255).rounded()) })
        }
    }

    private static func read<Element, Output>(
        _ buffer: CVPixelBuffer, as type: Element.Type, _ build: (Int, Int, [Element]) -> Output
    ) throws -> Output {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw CarCutoutError.cannotProcess }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        var values: [Element] = []
        values.reserveCapacity(width * height)
        for y in 0..<height {
            let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: Element.self)
            values.append(contentsOf: UnsafeBufferPointer(start: row, count: width))
        }
        return build(width, height, values)
    }
}
