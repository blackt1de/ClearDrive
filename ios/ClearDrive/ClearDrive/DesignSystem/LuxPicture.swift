//
//  LuxPicture.swift
//  ClearDrive
//
//  The room as a picture, for screens whose light only changes now and then. A picture is made once
//  for each light, kept, and shared by every screen whose car stands in the same place; changing the
//  light fades one into the next, so nothing is drawn while anything moves.
//

import Metal
import SwiftUI

/// What a picture of the room is of.
nonisolated struct LuxView: Hashable, Sendable {
    var plates: LuxPlates
    var light: RoomLight
    var lean: Double
    /// Width, how far the car's middle is from its own, above the tires, below them, and the hero's unit.
    var width: CGFloat, middle: CGFloat, above: CGFloat, below: CGFloat, unit: CGFloat

    func isSamePlace(as other: LuxView) -> Bool {
        width == other.width && middle == other.middle && above == other.above && below == other.below && unit == other.unit
    }
}

nonisolated enum LuxPictures {
    private final class Kept { let image: CGImage; init(_ image: CGImage) { self.image = image } }
    private final class Key: NSObject {
        let view: LuxView
        init(_ view: LuxView) { self.view = view }
        override var hash: Int { view.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? Key)?.view == view }
    }
    nonisolated(unsafe) private static let cache: NSCache<Key, Kept> = {
        let cache = NSCache<Key, Kept>()
        cache.totalCostLimit = 10_000_000
        return cache
    }()

    static func known(_ view: LuxView) -> CGImage? { cache.object(forKey: Key(view))?.image }

    @concurrent
    static func made(_ view: LuxView, ground: SIMD4<Float>) async -> CGImage? { make(view, ground: ground) }

    static func make(_ view: LuxView, ground: SIMD4<Float>) -> CGImage? {
        if let known = known(view) { return known }
        let width = Int(view.width.rounded(.up)), height = Int((view.above + view.below).rounded(.up))
        guard width > 0, height > 0, width < 4000, height < 4000, let works = LuxBake.works, let plates = works.texture(view.plates) else { return nil }
        struct Values {
            var place: SIMD4<Float>, keys: SIMD4<Float>, walls: SIMD4<Float>, scaleA: SIMD4<Float>, scaleB: SIMD4<Float>, page: SIMD4<Float>
            var aside: Float, texel: Float, pad: SIMD2<Float> = .zero
        }
        let on = view.light.weights(lean: view.lean), scales = view.plates.scales
        func four(_ v: [Float]) -> SIMD4<Float> { SIMD4(v[0], v[1], v[2], 0) }
        var values = Values(place: SIMD4(Float(view.width / 2 + view.middle), Float(view.above), Float(LuxRoom.size * max(view.unit, 0.62)), Float(view.below)),
                            keys: SIMD4(Float(on.keys.x), Float(on.keys.y), Float(on.keys.z), 0), walls: SIMD4(Float(on.walls.x), Float(on.walls.y), Float(on.walls.z), 0),
                            scaleA: four(scales.0), scaleB: four(scales.1), page: ground, aside: Float(view.lean * 10), texel: 1)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderWrite
        guard let target = works.device.makeTexture(descriptor: descriptor), let commands = works.queue.makeCommandBuffer(),
              let encoder = commands.makeComputeCommandEncoder() else { return nil }
        encoder.setComputePipelineState(works.room)
        encoder.setTexture(plates, index: 0)
        encoder.setTexture(target, index: 1)
        encoder.setBytes(&values, length: MemoryLayout<Values>.stride, index: 0)
        let side = works.room.threadExecutionWidth
        encoder.dispatchThreads(MTLSize(width: width, height: height, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: side, height: max(1, works.room.maxTotalThreadsPerThreadgroup / side), depth: 1))
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        guard commands.status == .completed,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let data = context.data
        else { return nil }
        target.getBytes(data, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let image = context.makeImage() else { return nil }
        cache.setObject(Kept(image), forKey: Key(view), cost: width * height * 4)
        return image
    }
}

/// The picture, changing with what it is of.
struct LuxPictureView: View {
    let view: LuxView
    let ground: Color
    /// How far it turns with the phone or a finger. Read here, so nothing else is drawn again for it.
    var tilt: TiltSource?
    /// How far aside cars have been turned.
    var turned: (() -> Double)?
    @State private var under: CGImage?
    @State private var over: CGImage?
    @State private var overShown = 0.0
    @State private var shown: LuxView?
    @State private var leans: (left: CGImage, right: CGImage)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Somewhere else, or another size: that is made at once, so it is never stretched from another.
        let isElsewhere = shown.map { !$0.isSamePlace(as: view) } ?? true
        ZStack(alignment: .top) {
            if let base = isElsewhere ? LuxPictures.make(view, ground: numbers) : under { layer(base) }
            if !isElsewhere, let over { layer(over).opacity(overShown) }
            if !isElsewhere, let leans { Leans(left: leans.left, right: leans.right, tilt: tilt, turned: turned) }
        }
        .frame(width: view.width, height: view.above + view.below, alignment: .top)
        .task(id: view) { await change() }
    }

    private func layer(_ image: CGImage) -> some View {
        Image(decorative: image, scale: 1).resizable().frame(width: view.width, height: view.above + view.below)
    }

    private var numbers: SIMD4<Float> {
        let c = ground.resolve(in: EnvironmentValues())
        return SIMD4(c.red, c.green, c.blue, 1)
    }

    private func change() async {
        if shown.map({ !$0.isSamePlace(as: view) }) ?? true {
            under = LuxPictures.make(view, ground: numbers)
            over = nil
            overShown = 0
            leans = nil
            shown = view
        } else if shown != view {
            guard let next = await LuxPictures.made(view, ground: numbers), !Task.isCancelled else { return }
            shown = view
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                if overShown > 0.5, let over { under = over }
                over = next
                overShown = 0
                leans = nil
            }
            withAnimation(reduceMotion ? Motion.fade : Motion.focus) { overShown = 1 }
        }
        // What it needs to turn, made while nothing does.
        guard tilt != nil || turned != nil, !reduceMotion else { return }
        try? await Task.sleep(for: .seconds(0.5))
        guard !Task.isCancelled else { return }
        var left = view, right = view
        left.lean = -1
        right.lean = 1
        guard let a = await LuxPictures.made(left, ground: numbers), let b = await LuxPictures.made(right, ground: numbers), !Task.isCancelled else { return }
        leans = (a, b)
    }

    private struct Leans: View {
        let left: CGImage, right: CGImage
        let tilt: TiltSource?
        let turned: (() -> Double)?

        var body: some View {
            let lean = min(max((tilt?.lean ?? 0) + (turned?() ?? 0), -1), 1)
            ZStack {
                Image(decorative: left, scale: 1).resizable().opacity(max(0, -lean))
                Image(decorative: right, scale: 1).resizable().opacity(max(0, lean))
            }
        }
    }
}
