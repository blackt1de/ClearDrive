//
//  VehiclePhoto.swift
//  ClearDrive
//
//  One standard photo of the car. A photo is used only when it is wide, sharp and has a
//  transparent background. It is then placed by the car itself, not by the file's edges:
//  every car is the same apparent width and stands on the same ground line, however the
//  source was cropped. The car is its solid pixels only, so a soft shadow that came with the
//  photo never moves its center, size or ground line. The app cannot tell the camera angle,
//  so it does not check it. A cut-out with no shadow of its own is given one, traced from
//  where that car meets the ground. A photo that has a shadow keeps it; where the picture
//  cuts the shadow off, its last stretch is faded out.
//  With no acceptable photo the same space letters the car's year, make and model.
//

import CoreImage
import SwiftUI

nonisolated struct VehiclePhoto: @unchecked Sendable {
    enum Phase: @unchecked Sendable {
        /// The slot is held empty, so nothing flashes or moves.
        case loading
        case photo(VehiclePhoto)
        case lettered

        var isLettered: Bool { if case .lettered = self { true } else { false } }
        var isLoading: Bool { if case .loading = self { true } else { false } }
    }

    let image: UIImage
    /// Where the car is in the image, as fractions of its size.
    let car: CGRect
    /// The photo came with a shadow, so none is added.
    let hasOwnShadow: Bool
    /// Other drawings of the photo, made once: small for the bar, out of focus for the arrival,
    /// and its shadow. The last two run past the image by `pad` of its width on every side.
    let small: UIImage
    let soft: UIImage?
    let shadow: UIImage?

    static let pad: CGFloat = 0.06
    /// Alpha from which a pixel is the car. Shadows and soft edges are below it.
    static let solid: UInt8 = 220

    /// Nil when the image does not meet the standard.
    init?(_ image: UIImage, isOwners: Bool = false) {
        guard Self.isAcceptable(image), let car = Self.carBounds(image) else { return nil }
        self.car = car
        hasOwnShadow = !isOwners && Self.carriesShadow(image, car: car)
        let whole = hasOwnShadow ? Self.fadingCutShadow(image) : image
        // As it is in the studio's light. Its outline stays its own.
        let image = LuxBake.graded(whole, car: car, hasOwnShadow: hasOwnShadow) ?? whole
        self.image = image.preparingForDisplay() ?? image
        small = Self.reduced(image, width: 260)
        soft = Self.softened(image)
        shadow = hasOwnShadow ? nil : Self.contactShadow(image, car: car)
    }

    // MARK: Placement

    /// Frame to draw the whole image in, so that the car in it is as wide as the slot,
    /// centred, with its lowest point on the slot's bottom edge. Only a car too tall for
    /// the slot at that width is made narrower.
    static func frame(imageSize: CGSize, car: CGRect, slot: CGSize) -> CGRect {
        let carSize = CGSize(width: imageSize.width * car.width, height: imageSize.height * car.height)
        guard carSize.width > 0, carSize.height > 0 else { return .zero }
        let scale = min(slot.width / carSize.width, slot.height / carSize.height)
        return CGRect(x: slot.width / 2 - car.midX * imageSize.width * scale,
                      y: slot.height - car.maxY * imageSize.height * scale,
                      width: imageSize.width * scale,
                      height: imageSize.height * scale)
    }

    // MARK: Where a photo comes from

    /// The places to look, best first. A photo the owner took of this car is a local file and
    /// goes first; it meets the same standard and is placed the same way.
    @MainActor
    static func sources(for result: ScanResult, owner: URL? = nil) -> [URL] {
        let remote = result.vehicleImageURL.flatMap { $0.isEmpty ? nil : URL(string: $0) }
        return [owner, remote].compactMap { $0 }
    }

    /// The owner's picture of this vehicle, when there is one.
    static func ownerPhoto(of vehicle: UUID?, in store: CarPhotoStore) -> URL? {
        guard let vehicle else { return nil }
        let file = store.file(for: vehicle)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    nonisolated(unsafe) private static let cache = NSCache<NSString, Box>()
    private final class Box { let photo: VehiclePhoto; init(_ photo: VehiclePhoto) { self.photo = photo } }

    /// A file can be replaced by a newer picture, so its date is part of what it is known by.
    private static func key(_ source: URL) -> NSString {
        guard source.isFileURL else { return source.absoluteString as NSString }
        let date = (try? FileManager.default.attributesOfItem(atPath: source.path))?[.modificationDate] as? Date
        return "\(source.absoluteString)|\(date?.timeIntervalSinceReferenceDate ?? 0)" as NSString
    }

    /// What to show before anything has loaded.
    static func initialPhase(_ sources: [URL]) -> Phase {
        guard let first = sources.first else { return .lettered }
        return cache.object(forKey: key(first)).map { .photo($0.photo) } ?? .loading
    }

    /// The first source that meets the standard.
    @concurrent
    static func load(_ sources: [URL], owner: URL? = nil) async -> Phase {
        for source in sources {
            let key = key(source)
            if let known = cache.object(forKey: key) { return .photo(known.photo) }
            guard let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: source, timeoutInterval: 12)),
                  let image = UIImage(data: data),
                  let photo = VehiclePhoto(image, isOwners: source == owner) else { continue }
            cache.setObject(Box(photo), forKey: key)
            return .photo(photo)
        }
        return .lettered
    }

    // MARK: The standard

    /// Wide enough to be a whole car, large enough to be sharp, and transparent at the corners.
    static func isAcceptable(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage, cg.width >= 400 else { return false }
        let ratio = Double(cg.width) / Double(cg.height)
        guard (1.2...2.8).contains(ratio) else { return false }

        let side = 24
        guard let alpha = alphaMap(cg, width: side, height: side) else { return false }
        let corners = [(0, 0), (side - 1, 0), (0, side - 1), (side - 1, side - 1)]
        return corners.allSatisfy { x, y in alpha[y * side + x] < 26 }
    }

    /// The solid part of the image, as fractions of its size. Shadow, however dark, and stray
    /// specks do not count, so they cannot move the car or its ground line.
    static func carBounds(_ image: UIImage) -> CGRect? {
        guard let cg = image.cgImage else { return nil }
        let width = min(cg.width, 800)
        let height = max(1, Int((Double(cg.height) * Double(width) / Double(cg.width)).rounded()))
        guard let alpha = alphaMap(cg, width: width, height: height) else { return nil }

        var rows = [Int](repeating: 0, count: height)
        var columns = [Int](repeating: 0, count: width)
        for y in 0..<height {
            for x in 0..<width where alpha[y * width + x] >= solid {
                rows[y] += 1
                columns[x] += 1
            }
        }
        let enoughInRow = max(2, width / 100), enoughInColumn = max(2, height / 100)
        guard let top = rows.firstIndex(where: { $0 >= enoughInRow }),
              let bottom = rows.lastIndex(where: { $0 >= enoughInRow }),
              let left = columns.firstIndex(where: { $0 >= enoughInColumn }),
              let right = columns.lastIndex(where: { $0 >= enoughInColumn }) else { return nil }
        return CGRect(x: Double(left) / Double(width), y: Double(top) / Double(height),
                      width: Double(right - left + 1) / Double(width),
                      height: Double(bottom - top + 1) / Double(height))
    }

    /// Faint dark pixels along the foot of the car are a shadow that came with the photo. A
    /// cut-out's soft edge is only a pixel or two deep and does not count.
    static func carriesShadow(_ image: UIImage, car: CGRect) -> Bool {
        guard let cg = image.cgImage else { return false }
        let width = 400, height = max(1, Int(Double(cg.height) * 400 / Double(cg.width)))
        guard let alpha = alphaMap(cg, width: width, height: height) else { return false }
        let top = Int((car.maxY - car.height * 0.2) * Double(height))
        let left = Int(car.minX * Double(width)), right = min(width, Int(car.maxX * Double(width)))
        let deep = (left..<right).filter { x in
            (max(0, top)..<height).filter { (8..<150).contains(alpha[$0 * width + x]) }.count >= 5
        }
        return deep.count * 3 > (right - left)
    }

    /// A shadow that came with the photo and runs off the picture ends in a straight cut. The
    /// last stretch before each edge is faded out instead. Solid pixels are never touched.
    static func fadingCutShadow(_ image: UIImage) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let width = cg.width, height = cg.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return image }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        func isSoft(_ x: Int, _ y: Int) -> Bool { (8..<solid).contains(pixels[(y * width + x) * 4 + 3]) }
        let onEdge = (0..<width).filter { isSoft($0, 0) || isSoft($0, height - 1) }.count
            + (0..<height).filter { isSoft(0, $0) || isSoft(width - 1, $0) }.count
        guard onEdge > 0 else { return image }

        let band = max(2, width / 20)
        func fade(_ x: Int, _ y: Int) {
            guard isSoft(x, y) else { return }
            let near = Double(min(x, y, width - 1 - x, height - 1 - y)) / Double(band)
            let kept = near * near * (3 - 2 * near)
            let at = (y * width + x) * 4
            for channel in 0..<4 { pixels[at + channel] = UInt8(Double(pixels[at + channel]) * kept) }
        }
        for y in 0..<height {
            let inBand = y < band || y >= height - band
            for x in 0..<width where inBand || x < band || x >= width - band { fade(x, y) }
        }
        return context.makeImage().map { UIImage(cgImage: $0, scale: image.scale, orientation: .up) } ?? image
    }

    // MARK: Drawings made from the photo

    static func reduced(_ image: UIImage, width: CGFloat, pad: CGFloat = 0) -> UIImage {
        let scale = width / image.size.width
        let edge = pad * width
        let size = CGSize(width: width + edge * 2, height: image.size.height * scale + edge * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.interpolationQuality = .high
            image.draw(in: CGRect(x: edge, y: edge, width: width, height: image.size.height * scale))
        }
    }

    private static func blurred(_ image: UIImage, radius: CGFloat) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let whole = CIImage(cgImage: cg)
        let out = whole.applyingGaussianBlur(sigma: radius).cropped(to: whole.extent)
        return CIContext().createCGImage(out, from: whole.extent).map { UIImage(cgImage: $0) }
    }

    private static func softened(_ image: UIImage) -> UIImage? {
        blurred(reduced(image, width: 320, pad: pad), radius: 4)
    }

    /// The line a car stands on: the underside of its silhouette, pulled straight from tire to
    /// tire. As fractions of the image.
    static func groundLine(_ image: UIImage, car: CGRect) -> [CGPoint] {
        guard let cg = image.cgImage else { return [] }
        let width = 400, height = max(1, Int(Double(cg.height) * 400 / Double(cg.width)))
        guard let alpha = alphaMap(cg, width: width, height: height) else { return [] }
        let lowest = (car.maxY - car.height * 0.45) * Double(height)
        var line: [CGPoint] = []
        for x in Int(car.minX * Double(width))..<min(width, Int((car.maxX * Double(width)).rounded(.up))) {
            guard let y = (0..<height).last(where: { alpha[$0 * width + x] >= solid }), Double(y) >= lowest else { continue }
            let point = CGPoint(x: x, y: y)
            // Drop points above the line between their neighbors.
            while line.count >= 2 {
                let a = line[line.count - 2], b = line[line.count - 1]
                guard (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x) >= 0 else { break }
                line.removeLast()
            }
            line.append(point)
        }
        return line.map { CGPoint(x: $0.x / CGFloat(width), y: $0.y / CGFloat(height)) }
    }

    /// One soft shadow for every cut-out: a wide faint one and a narrow dark one, along the
    /// line the car stands on.
    private static func contactShadow(_ image: UIImage, car: CGRect) -> UIImage? {
        let line = groundLine(image, car: car)
        guard line.count >= 2 else { return nil }
        let width: CGFloat = 600, edge = pad * width
        let height = width * image.size.height / image.size.width
        let unit = width * car.width
        func band(lift: CGFloat, drop: CGFloat, ends: CGFloat, alpha: CGFloat, blur: CGFloat) -> UIImage? {
            let points = line.map { CGPoint(x: edge + width / 2 + ($0.x * width - car.midX * width) * ends + (car.midX - 0.5) * width,
                                            y: edge + $0.y * height + drop * unit) }
            let path = UIBezierPath()
            path.move(to: points[0])
            points.dropFirst().forEach { path.addLine(to: $0) }
            points.reversed().forEach { path.addLine(to: CGPoint(x: $0.x, y: $0.y - lift * unit)) }
            path.close()
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            let drawn = UIGraphicsImageRenderer(size: CGSize(width: width + edge * 2, height: height + edge * 2), format: format).image { _ in
                UIColor(white: 0, alpha: alpha).setFill()
                path.fill()
            }
            return blurred(drawn, radius: blur * unit)
        }
        guard let wide = band(lift: 0.075, drop: 0.010, ends: 0.99, alpha: 0.42, blur: 0.016),
              let narrow = band(lift: 0.035, drop: 0.001, ends: 0.95, alpha: 0.55, blur: 0.005) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: wide.size, format: format).image { _ in
            wide.draw(at: .zero)
            narrow.draw(at: .zero)
        }
    }

    /// Alpha values, top row first.
    private static func alphaMap(_ cg: CGImage, width: Int, height: Int) -> [UInt8]? {
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        return (0..<width * height).map { pixels[$0 * 4 + 3] }
    }
}

/// Whose turn it is to show a photo. A load that comes back after the screen has moved on to
/// another scan, or after it was cancelled, is dropped, so a car never stands over another
/// car's report.
@MainActor
final class PhotoTurn {
    private var current: UUID?
    nonisolated init() {}
    nonisolated deinit {}

    func load(for scan: UUID, _ work: () async -> VehiclePhoto.Phase) async -> VehiclePhoto.Phase? {
        current = scan
        let phase = await work()
        return current == scan && !Task.isCancelled ? phase : nil
    }
}

extension VehiclePhoto {
    /// Where the drawings that run past the image go, for a slot.
    static func padded(_ frame: CGRect) -> CGRect { frame.insetBy(dx: -frame.width * pad, dy: -frame.width * pad) }
}

/// The photo standing on the slot's bottom edge, with its shadow.
struct VehiclePhotoView: View {
    let photo: VehiclePhoto
    let slot: CGSize

    var body: some View {
        let frame = VehiclePhoto.frame(imageSize: photo.image.size, car: photo.car, slot: slot)
        ZStack {
            if let shadow = photo.shadow { PhotoLayer(image: shadow, frame: VehiclePhoto.padded(frame), slot: slot) }
            PhotoLayer(image: photo.image, frame: frame, slot: slot)
        }
    }
}

/// One drawing of the photo, placed in the slot. Never clipped.
struct PhotoLayer: View {
    let image: UIImage
    let frame: CGRect
    let slot: CGSize

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
            .frame(width: slot.width, height: slot.height)
            .accessibilityHidden(true)
    }
}

extension VehicleInfo {
    var yearAndMake: String { [year, make].filter { !$0.isEmpty }.joined(separator: " ") }

    var modelAndTrim: String { [model, trim ?? ""].filter { !$0.isEmpty }.joined(separator: " ") }
}
