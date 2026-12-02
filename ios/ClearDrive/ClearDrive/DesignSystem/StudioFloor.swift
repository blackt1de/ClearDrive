//
//  StudioFloor.swift
//  ClearDrive
//
//  The ground the car stands on: where the wall ends behind it, the light that lands under it, and
//  what the polished floor and the light make of that car's own photo. Every drawing is made once;
//  after that only its place, its size and its opacity change.
//

import CoreImage
import SwiftUI

/// The floor, as wide as it is given, its tire line `lift` below its top.
struct StudioFloor: View {
    var unit: CGFloat = 1
    /// How far behind the tire line the wall meets it, in hero units.
    var back = Self.back
    /// How far aside the light on it is, in points.
    var drift: CGFloat = 0
    /// How far the light has been drawn in on the car, 0 to 1.
    var focus: Double = 0
    /// Fades out to both sides, where the page goes on beside it.
    var isInset = false
    @Environment(\.isRoomLit) private var isLit

    /// Where the wall meets it, above the tire line, and how far it comes forward, in hero units.
    static let back: CGFloat = 66
    static let front: CGFloat = 150
    static let seam: CGFloat = 12

    /// From its top to the tire line.
    static func lift(_ unit: CGFloat, _ back: CGFloat = back) -> CGFloat { (back + seam) * unit }
    static func height(_ unit: CGFloat, _ back: CGFloat = back) -> CGFloat { (back + seam + front) * unit }

    var body: some View {
        let height = Self.height(unit, back)
        GeometryReader { proxy in
            RoomPictures(light: .between(.home, .scanning, focus), tire: Self.lift(unit, back), width: proxy.size.width, middle: drift, unit: unit, isLit: isLit)
        }
            .frame(height: height, alignment: .top)
            .clipped()
            // The wall behind it is its own screen's: the two meet softly, as a studio's do.
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: (Self.seam + back * 0.7) / (back + Self.seam + Self.front)),
                                       .init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .modifier(Inset(isOn: isInset))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private struct Inset: ViewModifier {
        let isOn: Bool
        func body(content: Content) -> some View {
            if isOn {
                content.mask {
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18),
                                           .init(color: .black, location: 0.82), .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                }
            } else {
                content
            }
        }
    }
}

extension View {
    /// Puts the floor under a car whose tires are on this view's bottom edge. `bleed` is how far
    /// past this view's sides it goes.
    func onStudioFloor(_ unit: CGFloat, back: CGFloat = StudioFloor.back, bleed: CGFloat = 0, isInset: Bool = false) -> some View {
        background(alignment: .bottom) {
            StudioFloor(unit: unit, back: back, isInset: isInset)
                .padding(.horizontal, -bleed)
                .offset(y: StudioFloor.front * unit)
        }
    }
}

// MARK: - What is made of the car's own photo

/// Its reflection in the floor, and the photo under the other lights the room has.
nonisolated struct StageDrawings: @unchecked Sendable {
    let reflection: UIImage
    /// Where the reflection goes, as fractions of the photo's frame.
    let place: CGRect
    /// Lit from its left, from its right, and with the light itself in the paint.
    let fromLeft: UIImage?
    let fromRight: UIImage?
    let shine: UIImage?
    /// Its shape.
    let shape: UIImage

    /// How far down the floor the car can still be seen, of its width.
    static let depth: CGFloat = 0.18

    private final class Kept { let drawings: StageDrawings; init(_ drawings: StageDrawings) { self.drawings = drawings } }
    nonisolated(unsafe) private static let made: NSCache<UIImage, Kept> = {
        let cache = NSCache<UIImage, Kept>()
        cache.countLimit = 6
        return cache
    }()

    /// What has been made of this photo, by whichever screen had it first.
    static func known(_ photo: VehiclePhoto) -> StageDrawings? { made.object(forKey: photo.image)?.drawings }

    @concurrent
    static func made(of photo: VehiclePhoto) async -> StageDrawings? {
        if let known = known(photo) { return known }
        guard let mirror = reflection(of: photo) else { return nil }
        let small = VehiclePhoto.reduced(photo.image, width: 760)
        let drawings = StageDrawings(reflection: mirror.image, place: mirror.place,
                                     fromLeft: LuxBake.lit(small, car: photo.car, left: 1.30, center: 0.50, right: 0.05, shine: 0),
                                     fromRight: LuxBake.lit(small, car: photo.car, left: 0.05, center: 0.50, right: 1.30, shine: 0),
                                     shine: LuxBake.lit(small, car: photo.car, left: 1, center: 1, right: 1, shine: 0.8),
                                     shape: VehiclePhoto.reduced(photo.image, width: 420).withRenderingMode(.alwaysTemplate))
        made.setObject(Kept(drawings), forKey: photo.image)
        return drawings
    }

    /// The line the car stands on, through its lowest solid pixel, where the hero stands it.
    static func groundLine(_ photo: VehiclePhoto) -> [CGPoint] {
        let line = VehiclePhoto.groundLine(photo.image, car: photo.car)
        let low = line.map(\.y).max() ?? 0
        return line.map { CGPoint(x: $0.x, y: $0.y + photo.car.maxY - low) }
    }

    /// The height of the ground under every column, as fractions of the photo, for columns `width`
    /// across. It is the line the car stands on; past its tires that line goes on as it was, so the
    /// bumpers stay as far above the ground as they are.
    static func ground(_ line: [CGPoint], width: Int) -> [CGFloat] {
        guard let low = line.indices.max(by: { line[$0].y < line[$1].y }) else { return [] }
        let steepest: CGFloat = 0.3
        func walk(_ path: [CGPoint]) -> [CGPoint] {
            var out = [path[0]], slope: CGFloat = 0
            for point in path.dropFirst() {
                let run = abs(point.x - out.last!.x)
                guard run > 0 else { continue }
                let rise = (point.y - out.last!.y) / run
                // Nothing under a car climbs that fast: it is the body, not the ground.
                if abs(rise) <= steepest { slope = rise }
                out.append(CGPoint(x: point.x, y: out.last!.y + slope * run))
            }
            return out
        }
        let left = walk(Array(line[0...low].reversed())).reversed(), right = walk(Array(line[low...]))
        let all = Array(left) + right.dropFirst()
        return (0..<width).map { column in
            let x = (CGFloat(column) + 0.5) / CGFloat(width)
            guard let after = all.firstIndex(where: { $0.x >= x }) else { return all.last!.y }
            guard after > 0 else { return all[0].y }
            let a = all[after - 1], b = all[after]
            return a.y + (b.y - a.y) * (x - a.x) / max(b.x - a.x, 0.0001)
        }
    }

    /// Every column of the car turned over about the ground under it, so it meets each tire where
    /// that tire stands. Sharp at the ground, softer and fainter away from it.
    private static func reflection(of photo: VehiclePhoto) -> (image: UIImage, place: CGRect)? {
        guard let cg = photo.image.cgImage else { return nil }
        let width = 720, height = max(1, Int(Double(cg.height) * 720 / Double(cg.width)))
        let line = groundLine(photo)
        guard line.count >= 2, let source = context(width, height) else { return nil }
        source.interpolationQuality = .high
        source.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let sourceData = source.data else { return nil }
        let from = sourceData.bindMemory(to: UInt8.self, capacity: width * height * 4)

        let ground = ground(line, width: width)
        let deep = Int(depth * photo.car.width * CGFloat(width)), edge = 16
        let top = Int((ground.min() ?? 0) * CGFloat(height)) - edge
        let bottom = Int((ground.max() ?? 0) * CGFloat(height)) + deep + edge
        let tall = bottom - top
        guard tall > 0, let raw = context(width, tall), let rawData = raw.data else { return nil }
        let to = rawData.bindMemory(to: UInt8.self, capacity: width * tall * 4)
        let left = max(0, Int(photo.car.minX * CGFloat(width))), right = min(width, Int(photo.car.maxX * CGFloat(width)) + 1)
        let least = photo.hasOwnShadow ? Int(VehiclePhoto.solid) : 1
        for x in left..<right {
            let line = Int(ground[x] * CGFloat(height))
            for d in 0..<deep {
                let y = line - d
                guard y >= 0, y < height, line + d - top < tall else { continue }
                let at = (y * width + x) * 4
                guard Int(from[at + 3]) >= least else { continue }
                let out = ((line + d - top) * width + x) * 4
                for channel in 0..<4 { to[out + channel] = from[at + channel] }
            }
        }
        guard let mirrored = raw.makeImage() else { return nil }
        let whole = CIImage(cgImage: mirrored), ci = CIContext()
        func soft(_ radius: Double) -> CGImage? { ci.createCGImage(whole.applyingGaussianBlur(sigma: radius).cropped(to: whole.extent), from: whole.extent) }
        guard let near = soft(1.4).flatMap({ drawn($0, width, tall) }), let far = soft(6).flatMap({ drawn($0, width, tall) }),
              let nearData = near.data, let farData = far.data else { return nil }
        let a = nearData.bindMemory(to: UInt8.self, capacity: width * tall * 4), b = farData.bindMemory(to: UInt8.self, capacity: width * tall * 4)
        for x in 0..<width {
            let line = Int(ground[x] * CGFloat(height)) - top
            // Never on the car's side of the ground.
            for y in 0..<min(max(line - 2, 0), tall) { for channel in 0..<4 { a[(y * width + x) * 4 + channel] = 0 } }
            for y in max(line - 2, 0)..<tall {
                let away = min(max(Double(y - line) / Double(deep), 0), 1)
                let kept = pow(1 - away, 1.5), blur = min(away * 3.2, 1)
                let at = (y * width + x) * 4
                for channel in 0..<4 {
                    a[at + channel] = UInt8((Double(a[at + channel]) * (1 - blur) + Double(b[at + channel]) * blur) * kept)
                }
            }
        }
        guard let image = near.makeImage() else { return nil }
        return (UIImage(cgImage: image), CGRect(x: 0, y: CGFloat(top) / CGFloat(height), width: 1, height: CGFloat(tall) / CGFloat(height)))
    }

    private static func context(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func drawn(_ image: CGImage, _ width: Int, _ height: Int) -> CGContext? {
        let context = context(width, height)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context
    }
}

/// Makes a car's drawings once its photo is there, whoever it was that loaded it.
struct LoadsStage: ViewModifier {
    let pictures: CarPictures
    let car: CarSubject

    func body(content: Content) -> some View {
        content.task(id: pictures.photo(car) == nil ? nil : car.pictureKey) { await pictures.loadStage(car) }
    }
}

// MARK: - The car on its stage

/// What a car needs to stand on the studio's floor. It is the same for as long as the screen lives.
struct CarStage {
    let opening: Opening
    let tilt: TiltSource
    let drawings: StageDrawings?
    /// This car is the one the light goes over.
    var isFront = true
    /// The floor is there to be reflected in.
    var hasFloor = true
    /// The light over it.
    var light = RoomLight.home
}

/// The car's photo with its shadow, its reflection and the light on its paint. It stands exactly
/// where `VehiclePhotoView` stands it.
struct StagedCar: View {
    let photo: VehiclePhoto
    let slot: CGSize
    let unit: CGFloat
    let stage: CarStage
    @Environment(\.isRoomLit) private var isLit
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let frame = VehiclePhoto.frame(imageSize: photo.image.size, car: photo.car, slot: slot)
        let isUp = !stage.opening.isDown && !reduceMotion
        ZStack {
            if let drawings = stage.drawings {
                PhotoLayer(image: drawings.reflection, frame: drawings.frame(in: frame), slot: slot)
                    .modifier(Shear(tilt: stage.tilt, points: 3))
                    .modifier(GoesWithScroll())
                    .offset(y: isUp ? 12 * unit : 0)
                    .opacity(stage.hasFloor && isLit && !isUp ? LuxStrength.reflection * (photo.hasOwnShadow ? 0.55 : 1) : 0)
                    .animation(Motion.fade, value: stage.hasFloor)
                    .transition(.opacity)
            }
            if let shadow = photo.shadow {
                PhotoLayer(image: shadow, frame: VehiclePhoto.padded(frame), slot: slot)
                    .scaleEffect(x: isUp ? 0.9 : 1, y: 1, anchor: .bottom)
                    .opacity(isLit ? isUp ? 0.35 : 1 : 0)
            }
            ZStack {
                PhotoLayer(image: photo.image, frame: frame, slot: slot)
                if let drawings = stage.drawings { PaintLight(drawings: drawings, frame: frame, slot: slot, stage: stage) }
                Shade(photo: photo, frame: frame, slot: slot, isOn: stage.opening.isShaded, isOver: !stage.opening.isPlaying)
            }
            .scaleEffect(isUp ? 1.035 : 1, anchor: .bottom)
            .offset(y: isUp ? -12 * unit : 0)
            // In the dark there is nothing to see of it, not even its edge.
            .opacity(stage.opening.isShaded && !isLit ? 0 : 1)
        }
    }
}

extension StageDrawings {
    func frame(in photo: CGRect) -> CGRect {
        CGRect(x: photo.minX + place.minX * photo.width, y: photo.minY + place.minY * photo.height,
               width: place.width * photo.width, height: place.height * photo.height)
    }
}

extension VehiclePhoto {
    /// The car itself, in a layer its photo is drawn in.
    func place(in frame: CGRect) -> CGRect {
        CGRect(x: frame.minX + car.minX * frame.width, y: frame.minY + car.minY * frame.height, width: car.width * frame.width, height: car.height * frame.height)
    }
}

/// The light on the paint. It leans with the phone or a finger, goes over the car as a scan is made,
/// and passes once as the room lights up. Only opacities and one mask move; at rest there is nothing.
private struct PaintLight: View {
    let drawings: StageDrawings
    let frame: CGRect
    let slot: CGSize
    let stage: CarStage
    /// Where the pass is, from one side of the car to the other.
    @State private var at = -1.0
    @State private var isPassing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let light = stage.light, rest = RoomLight.home
        // How much of its light at rest is gone, and how much of what is left comes from a side.
        let gone = max(0, 1 - (light.left + light.center + light.right) / (rest.left + rest.center + rest.right))
        ZStack {
            PhotoLayer(image: drawings.shape, frame: frame, slot: slot)
                .foregroundStyle(.black)
                .opacity(gone * 0.62)
            if let left = drawings.fromLeft, let right = drawings.fromRight {
                PhotoLayer(image: left, frame: frame, slot: slot).opacity(gone > 0.01 ? min(light.left, 1) * 0.8 : 0)
                PhotoLayer(image: right, frame: frame, slot: slot).opacity(gone > 0.01 ? min(light.right, 1) * 0.8 : 0)
                if stage.isFront, !reduceMotion { Leans(left: left, right: right, frame: frame, slot: slot, tilt: stage.tilt) }
            }
            if isPassing, let shine = drawings.shine { band(shine) }
        }
        .animation(Motion.focus, value: light)
        .onChange(of: stage.opening.passes) { pass() }
    }

    private func band(_ image: UIImage) -> some View {
        PhotoLayer(image: image, frame: frame, slot: slot)
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .white.opacity(0.35), location: 0.25), .init(color: .white, location: 0.5),
                                       .init(color: .white.opacity(0.35), location: 0.75), .init(color: .clear, location: 1)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: slot.width * 0.36, height: slot.height * 2)
                    .rotationEffect(.degrees(18))
                    .offset(x: at * slot.width * 0.72)
            }
            .opacity(LuxStrength.mix(0.45, 0.9))
    }

    private func pass() {
        guard stage.isFront, !reduceMotion else { return }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            at = -1
            isPassing = true
        }
        let count = stage.opening.passes
        withAnimation(Motion.pass) { at = 1 } completion: {
            if stage.opening.passes == count { isPassing = false }
        }
    }
}

/// The light following a turn. Read here, so nothing else is drawn again for it.
private struct Leans: View {
    let left: UIImage, right: UIImage
    let frame: CGRect
    let slot: CGSize
    let tilt: TiltSource

    var body: some View {
        let lean = tilt.lean
        ZStack {
            PhotoLayer(image: left, frame: frame, slot: slot).opacity(max(0, -lean) * 0.6)
            PhotoLayer(image: right, frame: frame, slot: slot).opacity(max(0, lean) * 0.6)
        }
    }
}

/// Before the light reaches it the car is only its own dark shape. The light takes that off it from
/// one side to the other, at the pace it goes over the paint.
private struct Shade: View {
    let photo: VehiclePhoto
    let frame: CGRect
    let slot: CGSize
    let isOn: Bool
    /// It has gone for good.
    let isOver: Bool
    @State private var dark: UIImage?
    @Environment(\.isRoomLit) private var isLit

    var body: some View {
        ZStack {
            if !isOver || isOn {
                // Over itself, so that no light comes through its soft edge.
                ZStack {
                    ForEach(0..<3, id: \.self) { _ in
                        PhotoLayer(image: dark ?? photo.image.withRenderingMode(.alwaysTemplate), frame: frame, slot: slot)
                    }
                }
                    .foregroundStyle(isLit ? Color(white: 0.018) : Palette.page)
                    .mask {
                        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.3), .init(color: .black, location: 1)],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: slot.width * 2.2, height: slot.height * 2)
                            .rotationEffect(.degrees(18))
                            .offset(x: isOn ? slot.width * 0.05 : slot.width * 1.9)
                            .animation(Motion.pass, value: isOn)
                    }
            }
        }
        .onAppear { if dark == nil { dark = photo.image.withRenderingMode(.alwaysTemplate) } }
    }
}

/// Goes against the turn, with the light on the floor.
struct Shear: ViewModifier {
    let tilt: TiltSource
    let points: CGFloat

    func body(content: Content) -> some View { content.offset(x: tilt.lean * points) }
}

/// Leaves as the page goes up.
private struct GoesWithScroll: ViewModifier {
    func body(content: Content) -> some View {
        content.visualEffect { content, proxy in content.opacity(Double(1 - Motion.ramp(proxy.scrolled, 24, 120))) }
    }
}
