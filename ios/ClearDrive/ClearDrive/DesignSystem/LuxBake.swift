//
//  LuxBake.swift
//  ClearDrive
//
//  A photo of a car as it is in the studio's light, made once for each photo. The car's outline,
//  size and place are the photo's own. Where there is no Metal the photo is used as it is.
//

import Metal
import UIKit

nonisolated enum LuxBake {
    private struct Grade {
        var box: SIMD4<Float>
        var strength: Float
        var own: Float
        var pad: SIMD2<Float> = .zero
    }

    final class Works: @unchecked Sendable {
        let device: MTLDevice, queue: MTLCommandQueue, grade: MTLComputePipelineState, lean: MTLComputePipelineState, room: MTLComputePipelineState
        private let lock = NSLock()
        private var plates: [LuxPlates: MTLTexture] = [:]

        init?() {
            guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary(),
                  let first = library.makeFunction(name: "luxGrade"), let grade = try? device.makeComputePipelineState(function: first),
                  let second = library.makeFunction(name: "luxLean"), let lean = try? device.makeComputePipelineState(function: second),
                  let third = library.makeFunction(name: "luxRoomPicture"), let room = try? device.makeComputePipelineState(function: third) else { return nil }
            self.device = device
            self.queue = queue
            self.grade = grade
            self.lean = lean
            self.room = room
        }

        func texture(_ which: LuxPlates) -> MTLTexture? {
            lock.lock()
            defer { lock.unlock() }
            if let known = plates[which] { return known }
            guard let image = which.image, let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return nil }
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: image.width, height: image.height, mipmapped: false)
            descriptor.usage = .shaderRead
            guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
            texture.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: image.bytesPerRow)
            plates[which] = texture
            return texture
        }
    }
    static let works = Works()


    static func graded(_ image: UIImage, car: CGRect, hasOwnShadow: Bool, strength: Double = LuxStrength.car) -> UIImage? {
        guard strength > 0, let works, let cg = image.cgImage else { return nil }
        let width = cg.width, height = cg.height
        var grade = Grade(box: box(car, width, height), strength: Float(min(strength, 1)), own: hasOwnShadow ? 1 : 0)
        let made = run(works, works.grade, cg) { pixels, encoder in
            var line = topLine(pixels, width, height)
            encoder.setBytes(&grade, length: MemoryLayout<Grade>.stride, index: 0)
            encoder.setBuffer(works.device.makeBuffer(bytes: &line, length: MemoryLayout<Float>.stride * width), offset: 0, index: 1)
        }
        return made.map { UIImage(cgImage: $0, scale: image.scale, orientation: image.imageOrientation) }
    }

    /// The photo under another light: from its left, its middle and its right, as shares of how it is at
    /// rest, and how much of the light itself is seen in the paint.
    static func lit(_ image: UIImage, car: CGRect, left: Float, center: Float, right: Float, shine: Float = 0) -> UIImage? {
        guard let works, let cg = image.cgImage else { return nil }
        var lean = Lean(box: box(car, cg.width, cg.height), keys: SIMD4(left, center, right, shine))
        return run(works, works.lean, cg) { _, encoder in encoder.setBytes(&lean, length: MemoryLayout<Lean>.stride, index: 0) }.map { UIImage(cgImage: $0) }
    }

    private struct Lean {
        var box: SIMD4<Float>
        var keys: SIMD4<Float>
    }

    private static func box(_ car: CGRect, _ width: Int, _ height: Int) -> SIMD4<Float> {
        SIMD4(Float(car.minX) * Float(width), Float(car.maxX) * Float(width), Float(car.minY) * Float(height), Float(car.maxY) * Float(height))
    }

    private static func run(_ works: Works, _ pipeline: MTLComputePipelineState, _ cg: CGImage,
                            _ prepare: (UnsafeMutablePointer<UInt8>, MTLComputeCommandEncoder) -> Void) -> CGImage? {
        let width = cg.width, height = cg.height, row = width * 4
        guard width <= 4096, height <= 4096,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: row,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        guard let source = works.device.makeTexture(descriptor: descriptor), let target = works.device.makeTexture(descriptor: descriptor) else { return nil }
        source.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: row)
        guard let commands = works.queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else { return nil }
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(source, index: 0)
        encoder.setTexture(target, index: 1)
        prepare(data.assumingMemoryBound(to: UInt8.self), encoder)
        let side = pipeline.threadExecutionWidth
        encoder.dispatchThreads(MTLSize(width: width, height: height, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: side, height: max(1, pipeline.maxTotalThreadsPerThreadgroup / side), depth: 1))
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        guard commands.status == .completed else { return nil }
        target.getBytes(data, bytesPerRow: row, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return context.makeImage()
    }

    /// Where the car's upper edge is in every column, smoothed so that a mast is not a roof.
    private static func topLine(_ pixels: UnsafeMutablePointer<UInt8>, _ width: Int, _ height: Int) -> [Float] {
        var top = [Float](repeating: Float(height), count: width)
        for x in 0..<width {
            var at = pixels + x * 4 + 3
            var y = 0
            // Every other row is near enough for a soft light.
            while y < height, at.pointee < VehiclePhoto.solid { y += 2; at += width * 8 }
            top[x] = Float(min(y, height))
        }
        let reach = max(3, width / 90)
        var sum: Float = 0
        var sums = [Float](repeating: 0, count: width + 1)
        for x in 0..<width { sum += top[x]; sums[x + 1] = sum }
        return (0..<width).map { x in
            let a = max(0, x - reach), b = min(width - 1, x + reach)
            return (sums[b + 1] - sums[a]) / Float(b - a + 1)
        }
    }
}
