//
//  StageScale.swift
//  ClearDrive
//
//  The same scale as the results screen's, drawn from one set of numbers, so it can go from a
//  verdict to engine speed to a scan's progress and back without ever being replaced. The
//  ticks, the needle and the labels stand exactly where the results screen draws them.
//

import SwiftUI

/// Everything the scale can show at once. Moving from one look to another moves every number.
nonisolated struct ScaleLook: Equatable, Sendable {
    /// How much of the scale is drawn.
    var drawn = 1.0
    var needle = ScaleMeasure.rest
    var needleShown = 0.0
    /// How lit each zone is: OK, Caution, Stop.
    var ok = 0.0, caution = 0.0, stop = 0.0
    /// The zones' names, and 0 to 8 in their place.
    var names = 0.0, numbers = 0.0
    /// The ticks between zones, there only when there are no zones.
    var joined = 0.0
    /// Lit from the left up to here, 0 to 1.
    var filled = 0.0, fillShown = 0.0
    /// 0 lights the fill in green, 1 in ink.
    var fillInk = 0.0
    /// A lit stretch, for searching: its middle and its strength.
    var band = 0.5, bandShown = 0.0
    /// How wide that stretch is, as a share of the scale.
    var bandWidth = 0.15

    static func verdict(_ rating: SafetyRating?) -> ScaleLook {
        var look = ScaleLook()
        look.names = 1
        guard let rating, let angle = VerdictScale.needleAngle(for: rating) else { return look }
        look.needle = angle
        look.needleShown = 1
        look.light(rating, 1)
        return look
    }

    /// Engine speed in rpm. Nil when the car is not saying.
    static func engine(_ rpm: Double?) -> ScaleLook {
        var look = ScaleLook()
        look.joined = 1
        look.numbers = 1
        look.fillInk = 1
        guard let rpm else { return look }
        look.needle = EngineGauge.angle(rpm)
        look.needleShown = 1
        look.filled = EngineGauge.place(rpm)
        look.fillShown = 1
        return look
    }

    /// A scan, with this much really done. `next` is as far as what is being done now will take it:
    /// that stretch is faintly lit, and still.
    static func scanning(_ fraction: Double, next: Double? = nil) -> ScaleLook {
        var look = ScaleLook()
        look.joined = 1
        look.filled = fraction
        look.fillShown = 1
        if let next, next > fraction {
            look.band = (fraction + next) / 2
            look.bandWidth = next - fraction
            look.bandShown = 0.22
        }
        return look
    }

    /// Nothing to show: gray ticks, no needle.
    static let blank: ScaleLook = {
        var look = ScaleLook()
        look.joined = 1
        return look
    }()

    static func searching(_ place: Double) -> ScaleLook {
        var look = blank
        look.band = place
        look.bandShown = 1
        return look
    }

    mutating func light(_ rating: SafetyRating, _ amount: Double) {
        switch rating {
        case .safe: ok = amount
        case .caution: caution = amount
        case .critical: stop = amount
        case .insufficientData: break
        }
    }

    func lit(_ zone: SafetyRating) -> Double {
        switch zone {
        case .safe: ok
        case .caution: caution
        case .critical: stop
        case .insufficientData: 0
        }
    }

    /// Between two looks, for a finger. The zone fades out before the next one lights, and a
    /// needle that only one look has fades where it stands.
    static func between(_ a: ScaleLook, _ b: ScaleLook, _ t: Double) -> ScaleLook {
        let t = min(max(t, 0), 1)
        func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * t }
        func late(_ x: Double, _ y: Double) -> Double { x * max(0, 1 - t * 2.4) + y * max(0, (t - 0.58) / 0.42) }
        var look = a
        look.needle = a.needleShown == 0 ? b.needle : b.needleShown == 0 ? a.needle : mix(a.needle, b.needle)
        look.needleShown = mix(a.needleShown, b.needleShown)
        look.ok = a.ok == b.ok ? a.ok : late(a.ok, b.ok)
        look.caution = a.caution == b.caution ? a.caution : late(a.caution, b.caution)
        look.stop = a.stop == b.stop ? a.stop : late(a.stop, b.stop)
        look.names = mix(a.names, b.names)
        look.numbers = mix(a.numbers, b.numbers)
        look.joined = mix(a.joined, b.joined)
        look.filled = mix(a.filled, b.filled)
        look.fillShown = mix(a.fillShown, b.fillShown)
        look.fillInk = mix(a.fillInk, b.fillInk)
        return look
    }

    // MARK: As numbers to animate

    typealias Numbers = AnimatablePair<AnimatablePair<AnimatablePair<Double, AnimatablePair<Double, Double>>, AnimatablePair<Double, AnimatablePair<Double, Double>>>,
                                       AnimatablePair<AnimatablePair<Double, AnimatablePair<Double, Double>>, AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>>>>

    var numbersToAnimate: Numbers {
        get {
            .init(.init(.init(drawn, .init(needle, needleShown)), .init(ok, .init(caution, stop))),
                  .init(.init(names, .init(numbers, joined)), .init(.init(filled, fillShown), .init(band, bandShown))))
        }
        set {
            drawn = newValue.first.first.first
            needle = newValue.first.first.second.first
            needleShown = newValue.first.first.second.second
            ok = newValue.first.second.first
            caution = newValue.first.second.second.first
            stop = newValue.first.second.second.second
            names = newValue.second.first.first
            numbers = newValue.second.first.second.first
            joined = newValue.second.first.second.second
            filled = newValue.second.second.first.first
            fillShown = newValue.second.second.first.second
            band = newValue.second.second.second.first
            bandShown = newValue.second.second.second.second
        }
    }
}

nonisolated private func point(_ angle: Double, _ radius: CGFloat, _ unit: CGFloat) -> CGPoint {
    let radians = CGFloat(angle * .pi / 180)
    return CGPoint(x: (ScaleMeasure.center.x + radius * CoreGraphics.cos(radians)) * unit,
                   y: (ScaleMeasure.center.y + radius * CoreGraphics.sin(radians)) * unit)
}

/// The scale. Ticks, needle, light.
struct StageScale: View, Animatable {
    var look: ScaleLook
    let unit: CGFloat
    var zoneNames: (SafetyRating) -> String = VerdictScale.name

    nonisolated var animatableData: ScaleLook.Numbers {
        get { look.numbersToAnimate }
        set { look.numbersToAnimate = newValue }
    }

    var body: some View {
        ZStack {
            LuxArc(look: look, unit: unit)
            names
            numbers
        }
        .frame(width: ScaleMeasure.width * unit, height: ScaleMeasure.height * unit)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var names: some View {
        if look.names > 0.005 {
            ForEach(VerdictScale.zones, id: \.self) { zone in
                if let angle = VerdictScale.needleAngle(for: zone) {
                    let lit = look.lit(zone)
                    let alignment: Alignment = zone == .safe ? .trailing : zone == .critical ? .leading : .center
                    ZStack(alignment: alignment) {
                        label(zoneNames(zone), .regular, Palette.onWall).opacity(1 - lit)
                        if lit > 0.005 { label(zoneNames(zone), .semibold, Palette.ink).opacity(lit) }
                    }
                    .frame(width: 0, height: 0, alignment: alignment)
                    .position(point(angle, ScaleMeasure.radius + ScaleMeasure.labelGap, unit))
                }
            }
            .opacity(look.names * look.drawn)
        }
    }

    @ViewBuilder
    private var numbers: some View {
        if look.numbers > 0.005 {
            ForEach([0, 4, 8], id: \.self) { thousands in
                let angle = EngineGauge.angle(Double(thousands) * 1_000)
                let alignment: Alignment = thousands == 0 ? .trailing : thousands == 8 ? .leading : .center
                label("\(thousands)", .regular, Palette.onWall)
                    .frame(width: 0, height: 0, alignment: alignment)
                    .position(point(angle, ScaleMeasure.radius + (thousands == 4 ? ScaleMeasure.labelGap : 8), unit))
            }
            .opacity(look.numbers * look.drawn)
        }
    }

    private func label(_ text: String, _ weight: Font.Weight, _ color: Color) -> some View {
        Text(text)
            .font(.system(.caption, weight: weight))
            .monospacedDigit()
            .foregroundStyle(color)
            .fixedSize()
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// Only a lit stretch, over a scale drawn by someone else.
struct BandOnly: View {
    let place: Double
    let unit: CGFloat
    var opacity = 0.5

    var body: some View {
        LitStretch(from: max(210, 212 + 116 * place - 9), to: min(330, 212 + 116 * place + 9), unit: unit)
            .opacity(opacity)
            .frame(width: ScaleMeasure.width * unit, height: ScaleMeasure.height * unit)
    }
}

/// A stretch of the strip with light in it, soft at its ends.
private struct LitStretch: View {
    let from: Double, to: Double
    let unit: CGFloat

    var body: some View {
        Circle()
            .trim(from: 0, to: 1)
            .stroke(AngularGradient(stops: [.init(color: Palette.zoneOK.opacity(0), location: max(0, (from - 2) / 360)),
                                            .init(color: Palette.zoneOK.opacity(0.75), location: (from + to) / 720),
                                            .init(color: Palette.zoneOK.opacity(0), location: min(1, (to + 2) / 360))], center: .center),
                    lineWidth: 10 * unit)
            .frame(width: (ScaleMeasure.radius - 6) * 2 * unit, height: (ScaleMeasure.radius - 6) * 2 * unit)
            .position(x: ScaleMeasure.center.x * unit, y: ScaleMeasure.center.y * unit)
    }
}
