//
//  VerdictScale.swift
//  ClearDrive
//
//  The fine tick scale over the car: OK, Caution, Stop. Only the verdict's zone has color.
//  With no verdict there is no needle and every tick is gray. Pictures only; the words say
//  the same thing.
//

import SwiftUI

/// Where the scale sits, for a hero 402 points wide. Angles run clockwise from three o'clock.
nonisolated enum ScaleMeasure {
    static let width: CGFloat = 402
    static let height: CGFloat = 300
    static let center = CGPoint(x: 201, y: 258)
    static let radius: CGFloat = 206
    static let tick: (major: CGFloat, minor: CGFloat) = (13, 7)
    static let tickWidth: (lit: CGFloat, unlit: CGFloat) = (1.6, 1)
    static let needle: (outer: CGFloat, inner: CGFloat, width: CGFloat) = (5, 34, 2)
    static let rest = 212.0
    static let labelGap: CGFloat = 14
    static let label: CGFloat = 12

    // The same scale drawn for the bar, where it is about a sixth of the size.
    static let mini: (arc: CGFloat, needle: CGFloat) = (13, 13)
    static let miniNeedle: (outer: CGFloat, inner: CGFloat) = (4, 78)
}

enum VerdictScale {
    static let zones: [SafetyRating] = [.safe, .caution, .critical]

    nonisolated static func range(_ rating: SafetyRating) -> ClosedRange<Double>? {
        switch rating {
        case .safe: 212...249
        case .caution: 252...288
        case .critical: 291...328
        case .insufficientData: nil
        }
    }

    /// Nil without a verdict: there is nothing to point at.
    nonisolated static func needleAngle(for rating: SafetyRating) -> Double? {
        range(rating).map { ($0.lowerBound + $0.upperBound) / 2 }
    }

    nonisolated static func name(_ rating: SafetyRating) -> String {
        switch rating {
        case .safe: "OK"
        case .caution: "Caution"
        case .critical: "Stop"
        case .insufficientData: ""
        }
    }

    /// Every tick of a zone and whether it is a long one.
    nonisolated static func ticks(_ rating: SafetyRating) -> [(angle: Double, isMajor: Bool)] {
        guard let range = range(rating) else { return [] }
        let length = range.upperBound - range.lowerBound
        let count = Int(length / 1.5)
        return (0...count).map { index -> (angle: Double, isMajor: Bool) in
            (range.lowerBound + length * Double(index) / Double(count), index % 5 == 0)
        }
    }
}

nonisolated private func onArc(_ angle: Double, _ radius: CGFloat, _ unit: CGFloat) -> CGPoint {
    let radians = CGFloat(angle * .pi / 180)
    let x = ScaleMeasure.center.x + radius * CoreGraphics.cos(radians)
    let y = ScaleMeasure.center.y + radius * CoreGraphics.sin(radians)
    return CGPoint(x: x * unit, y: y * unit)
}

private struct ZoneArc: Shape {
    let zone: SafetyRating
    let unit: CGFloat

    nonisolated func path(in rect: CGRect) -> Path {
        guard let range = VerdictScale.range(zone) else { return Path() }
        return Path {
            $0.addArc(center: CGPoint(x: ScaleMeasure.center.x * unit, y: ScaleMeasure.center.y * unit),
                      radius: (ScaleMeasure.radius - ScaleMeasure.mini.arc / 2) * unit,
                      startAngle: .degrees(range.lowerBound), endAngle: .degrees(range.upperBound), clockwise: false)
        }
    }
}

/// A needle at twelve o'clock; its layer is turned to the verdict.
private struct NeedleShape: Shape {
    let outer: CGFloat, inner: CGFloat
    let unit: CGFloat

    nonisolated func path(in rect: CGRect) -> Path {
        Path {
            $0.move(to: onArc(270, ScaleMeasure.radius + outer, unit))
            $0.addLine(to: onArc(270, ScaleMeasure.radius - inner, unit))
        }
    }
}

private nonisolated let hub = UnitPoint(x: 0.5, y: ScaleMeasure.center.y / ScaleMeasure.height)

/// The full scale. It draws on, the needle swings, then the zone lights.
struct ScaleView: View, Animatable {
    let rating: SafetyRating
    let unit: CGFloat
    var clock: ArrivalClock

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(clock.seconds, clock.skip) }
        set { clock.seconds = newValue.first; clock.skip = newValue.second }
    }

    var body: some View {
        let drawn = clock.value(Motion.easeOut(Motion.draw.at(clock.seconds)))
        let lit = clock.value(Motion.easeOut(Motion.light.at(clock.seconds)))
        LuxArc(look: look(drawn, lit), unit: unit)
            .frame(width: ScaleMeasure.width * unit, height: ScaleMeasure.height * unit)
    }

    private func look(_ drawn: Double, _ lit: Double) -> ScaleLook {
        var look = ScaleLook()
        look.drawn = drawn
        look.light(rating, lit)
        if let angle = VerdictScale.needleAngle(for: rating) {
            look.needle = ScaleMeasure.rest + (angle - ScaleMeasure.rest) * clock.value(Motion.swing(Motion.sweep.at(clock.seconds)))
            look.needleShown = 1
        }
        return look
    }
}

/// The zones' names, outside the ticks.
struct ScaleLabels: View, Animatable {
    let rating: SafetyRating
    let unit: CGFloat
    var clock: ArrivalClock

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(clock.seconds, clock.skip) }
        set { clock.seconds = newValue.first; clock.skip = newValue.second }
    }

    var body: some View {
        let drawn = clock.value(Motion.easeOut(Motion.draw.at(clock.seconds)))
        let lit = clock.value(Motion.easeOut(Motion.light.at(clock.seconds)))
        ZStack {
            ForEach(VerdictScale.zones, id: \.self) { zone in
                if let angle = VerdictScale.needleAngle(for: zone) {
                    let place = onArc(angle, ScaleMeasure.radius + ScaleMeasure.labelGap, unit)
                    let alignment: Alignment = zone == .safe ? .trailing : zone == .critical ? .leading : .center
                    ZStack(alignment: alignment) {
                        label(zone, .regular, Palette.onWall).opacity(zone == rating ? 1 - lit : 1)
                        if zone == rating { label(zone, .semibold, Palette.ink).opacity(lit) }
                    }
                    .frame(width: 0, height: 0, alignment: alignment)
                    .position(place)
                }
            }
        }
        .frame(width: ScaleMeasure.width * unit, height: ScaleMeasure.height * unit)
        .opacity(drawn)
    }

    private func label(_ zone: SafetyRating, _ weight: Font.Weight, _ color: Color) -> some View {
        Text(VerdictScale.name(zone))
            .font(.system(.caption, weight: weight))
            .foregroundStyle(color)
            .fixedSize()
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// The scale as it is in the bar: three bars and a needle heavy enough to read there.
struct MiniScale: View {
    let rating: SafetyRating
    let unit: CGFloat

    var body: some View {
        ZStack {
            ForEach(VerdictScale.zones, id: \.self) { zone in
                ZoneArc(zone: zone, unit: unit)
                    .stroke(zone == rating ? Palette.zone(zone) : Palette.tick, lineWidth: ScaleMeasure.mini.arc * unit)
            }
            if let angle = VerdictScale.needleAngle(for: rating) {
                NeedleShape(outer: ScaleMeasure.miniNeedle.outer, inner: ScaleMeasure.miniNeedle.inner, unit: unit)
                    .stroke(Palette.ink, style: StrokeStyle(lineWidth: ScaleMeasure.mini.needle * unit, lineCap: .round))
                    .rotationEffect(.degrees(angle - 270), anchor: hub)
            }
        }
        .frame(width: ScaleMeasure.width * unit, height: ScaleMeasure.height * unit)
    }
}

/// The car under its scale, still and small, for a page's bar or a sheet's top.
struct SmallHero: View {
    let rating: SafetyRating
    let photo: VehiclePhoto.Phase
    let make: String
    /// Width of the car.
    let width: CGFloat

    private var extra: CGFloat { if case .photo(let photo) = photo { HeroMetrics.extra(for: photo) } else { 0 } }

    var body: some View {
        let unit = width / HeroMetrics.slotWidth
        let baseline = HeroMetrics.baseline + extra
        ZStack(alignment: .top) {
            MiniScale(rating: rating, unit: unit)
            switch photo {
            case .photo(let photo):
                let slot = CGSize(width: width, height: HeroMetrics.slotHeight * unit)
                let frame = VehiclePhoto.frame(imageSize: photo.image.size, car: photo.car, slot: slot)
                PhotoLayer(image: photo.small, frame: frame, slot: slot)
                    .offset(y: (baseline - HeroMetrics.slotHeight) * unit)
            case .lettered:
                BrandMark(make: make, size: 190 * unit)
                    .frame(height: 150 * unit)
                    .offset(y: 135 * unit)
            case .loading:
                EmptyView()
            }
        }
        // Only as tall as the scale and the car.
        .frame(width: ScaleMeasure.width * unit, height: baseline * unit, alignment: .top)
        .padding(.top, -(ScaleMeasure.center.y - ScaleMeasure.radius - ScaleMeasure.miniNeedle.outer) * unit)
        .accessibilityHidden(true)
    }
}
