//
//  LuxRoom.swift
//  ClearDrive
//
//  The room every screen is in: graphite, one light on the wall behind the car and three over it,
//  a floor that goes on into the dark of the page. It is one drawing, a weighted sum of rendered
//  light plates, and it is only drawn again when a weight changes.
//

import ImageIO
import SwiftUI

extension EnvironmentValues {
    /// The studio's light is on. Off only while the app opens, for as long as it takes to come up.
    @Entry var isRoomLit = true
}

/// How much of each light is on.
nonisolated struct RoomLight: Hashable, Sendable {
    var ambient = 1.0
    /// Over the car, from its left to its right.
    var left = 0.8, center = 1.0, right = 0.8
    /// On the wall behind it.
    var wall = 1.0

    /// Home, results and the car's own screens.
    static let home = RoomLight()
    /// While a scan is made.
    static let scanning = RoomLight(ambient: 0.65, left: 0.2, center: 0.6, right: 0.2, wall: 0.55)

    /// The light goes over the car with what is really done, from its left to its right.
    static func scanning(_ fraction: Double) -> RoomLight {
        func near(_ place: Double) -> Double { exp(-pow((fraction - place) / 0.36, 2)) }
        return RoomLight(ambient: 0.65, left: 0.8 * (0.22 + 0.78 * near(0.08)), center: 0.34 + 0.6 * near(0.5), right: 0.8 * (0.22 + 0.78 * near(0.95)), wall: 0.5)
    }
    /// Something went wrong, or nothing is connected.
    static let waiting = RoomLight(ambient: 0.6, left: 0, center: 0.5, right: 0, wall: 0.42)
    /// Forms, History, Settings.
    static let quiet = RoomLight(ambient: 1, left: 0, center: 0.5, right: 0, wall: 0.5)
    /// A name on the wall, where there is no photo: lit, and still read.
    static let sign = RoomLight(ambient: 0.9, left: 0.5, center: 0.8, right: 0.5, wall: 0.5)

    static func between(_ a: RoomLight, _ b: RoomLight, _ t: Double) -> RoomLight {
        guard t > 0 else { return a }
        func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * t }
        return RoomLight(ambient: mix(a.ambient, b.ambient), left: mix(a.left, b.left), center: mix(a.center, b.center), right: mix(a.right, b.right),
                         wall: mix(a.wall, b.wall))
    }

    /// The same light, this much of it.
    func times(_ share: Double) -> RoomLight {
        RoomLight(ambient: ambient * (0.4 + 0.6 * share), left: left * share, center: center * share, right: right * share, wall: wall * share)
    }

    /// Leaning with the phone or a finger, -1 to 1. Only a part of it: words stand on this wall.
    func leaning(_ lean: Double) -> RoomLight {
        var light = self
        let t = min(max(lean, -1), 1) * 0.5
        light.left *= 1 - 0.95 * t
        light.right *= 1 + 0.95 * t
        light.center *= 1 - 0.35 * abs(t)
        return light
    }

    /// What each plate is multiplied by.
    func weights(lean: Double) -> (keys: SIMD3<Double>, walls: SIMD3<Double>) {
        let on = leaning(lean)
        return (SIMD3(on.left, on.center, on.right) * LuxStrength.key,
                SIMD3(on.wall * LuxStrength.wall * (1 - 0.4 * lean), on.wall * LuxStrength.wall * (1 + 0.4 * lean), on.ambient * LuxStrength.fill))
    }

    /// Coming up, 0 to 1: the wall first, so the car is a shape against it, then the light over it.
    func comingUp(_ lit: Double) -> RoomLight {
        guard lit < 1 else { return self }
        func ease(_ from: Double, _ to: Double) -> Double {
            let x = min(max((lit - from) / (to - from), 0), 1)
            return x * x * (3 - 2 * x)
        }
        return RoomLight(ambient: ambient * ease(0, 0.8), left: left * ease(0.35, 1), center: center * ease(0.25, 0.9), right: right * ease(0.4, 1),
                         wall: wall * ease(0, 0.6))
    }
}

/// The plates a room is made of.
nonisolated enum LuxPlates: String, CaseIterable, Sendable {
    /// With the shadow of a car on its floor.
    case room = "lux-room"
    /// Nothing standing in it.
    case empty = "lux-empty"

    /// Linear light of a full texel: key left, middle, right, then wall left, wall right, ambient. From lux-plates.json.
    var scales: ([Float], [Float]) {
        switch self {
        case .room: ([0.1719692, 0.19241756, 0.15864405], [0.12371704, 0.110227495, 0.028879995])
        case .empty: ([0.17197357, 0.19241716, 0.1586483], [0.123711646, 0.1102196, 0.028978474])
        }
    }

    private final class Box: @unchecked Sendable {
        let lock = NSLock()
        var images: [LuxPlates: CGImage] = [:]
    }
    private static let box = Box()

    /// Read once, and at once when it has not been read ahead.
    var image: CGImage? {
        Self.box.lock.lock()
        defer { Self.box.lock.unlock() }
        if let known = Self.box.images[self] { return known }
        guard let url = Bundle.main.url(forResource: rawValue, withExtension: "heic"), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let coded = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        // Drawn out once, as the screen's own kind of pixels: from the file it would be decoded again
        // each time the light starts to move.
        let context = CGContext(data: nil, width: coded.width, height: coded.height, bitsPerComponent: 8, bytesPerRow: coded.width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        context?.draw(coded, in: CGRect(x: 0, y: 0, width: coded.width, height: coded.height))
        let image = context?.makeImage() ?? coded
        Self.box.images[self] = image
        return image
    }

    /// Before the first frame needs it.
    @concurrent
    static func warm(_ plates: LuxPlates = .room) async { _ = plates.image }

    /// Gives a plate's memory back while its screen is away.
    static func release(_ plates: LuxPlates) {
        box.lock.lock()
        box.images[plates] = nil
        box.lock.unlock()
    }
}

/// The room, as large as it is given.
struct LuxRoom: View, Animatable {
    var plates = LuxPlates.room
    var light = RoomLight.home
    /// Where the car's tires stand, below the top of this view.
    var tire: CGFloat
    /// Where its middle is. Nil is the middle of this view.
    var center: CGFloat?
    /// The hero's unit.
    var unit: CGFloat = 1
    /// How far aside the wall's light is, in points.
    var aside: CGFloat = 0
    /// -1 to 1.
    var lean = 0.0
    /// How far the light has come up.
    var lit = 1.0
    /// What the floor goes on into.
    var ground: Color = Palette.page
    /// How far in front of the tires it has become that.
    var reach: CGFloat = 262

    nonisolated var animatableData: AnimatablePair<AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>>,
                                                   AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>>>> {
        get {
            .init(.init(.init(light.ambient, light.wall), .init(light.left, light.right)),
                  .init(.init(light.center, lit), .init(aside, .init(tire, unit))))
        }
        set {
            light.ambient = newValue.first.first.first
            light.wall = newValue.first.first.second
            light.left = newValue.first.second.first
            light.right = newValue.first.second.second
            light.center = newValue.second.first.first
            lit = newValue.second.first.second
            aside = newValue.second.second.first
            tire = newValue.second.second.second.first
            unit = newValue.second.second.second.second
        }
    }

    /// The plates were rendered for a car 340 points wide.
    static let size: CGFloat = 380 / 340

    var body: some View {
        if let image = plates.image {
            GeometryReader { proxy in
                // No further than there is light.
                let height = max(1, min(proxy.size.height, tire + reach * unit))
                // Drawn at half its size: nothing in it is finer than that.
                Rectangle().fill(.black)
                    .frame(width: max(1, proxy.size.width / 2), height: height / 2)
                    .colorEffect(shader(image, middle: center ?? proxy.size.width / 2))
                    .drawingGroup()
                    .scaleEffect(2, anchor: .topLeading)
                    .frame(width: proxy.size.width, height: height, alignment: .topLeading)
            }
            .background(alignment: .bottom) { ground }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        } else {
            ground
        }
    }

    private func shader(_ image: CGImage, middle: CGFloat) -> Shader {
        let on = light.comingUp(lit).weights(lean: lean), scales = plates.scales
        return ShaderLibrary.luxRoom(.boundingRect, .image(Image(decorative: image, scale: 1)),
                                     .float4(middle / 2, tire / 2, Self.size * max(unit, 0.62) / 2, reach * unit / 2),
                                     .float3(on.keys.x, on.keys.y, on.keys.z), .float3(on.walls.x, on.walls.y, on.walls.z),
                                     .float3(scales.0[0], scales.0[1], scales.0[2]), .float3(scales.1[0], scales.1[1], scales.1[2]),
                                     .color(ground), .float(aside / 2))
    }
}
