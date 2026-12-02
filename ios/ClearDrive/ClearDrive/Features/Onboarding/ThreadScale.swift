//
//  ThreadScale.swift
//  ClearDrive
//
//  The results screen's scale, drawn from the same measures, as one set of numbers: it can go
//  from a verdict to an instrument in the dash to a search and back without being replaced.
//  Onboarding runs it through its screens; comparing two scans gives it a second needle.
//

import SwiftUI

/// Everything the scale can show at once.
nonisolated struct ThreadLook: Equatable, Sendable {
    /// One lane per number, so a look animates as a whole.
    private var lanes: SIMD16<Double> = .zero

    init() {
        drawn = 1
        needle = ScaleMeasure.rest
        ghost = ScaleMeasure.rest
        band = 0.5
    }

    /// How much of the scale is drawn.
    var drawn: Double { get { lanes[0] } set { lanes[0] = newValue } }
    var needle: Double { get { lanes[1] } set { lanes[1] = newValue } }
    var needleShown: Double { get { lanes[2] } set { lanes[2] = newValue } }
    /// A second, gray needle: the earlier of two scans.
    var ghost: Double { get { lanes[3] } set { lanes[3] = newValue } }
    var ghostShown: Double { get { lanes[4] } set { lanes[4] = newValue } }
    /// How lit each zone is.
    var ok: Double { get { lanes[5] } set { lanes[5] = newValue } }
    var caution: Double { get { lanes[6] } set { lanes[6] = newValue } }
    var stop: Double { get { lanes[7] } set { lanes[7] = newValue } }
    /// The zones' names.
    var names: Double { get { lanes[8] } set { lanes[8] = newValue } }
    /// The ticks between the zones, there only when there are no zones.
    var joined: Double { get { lanes[9] } set { lanes[9] = newValue } }
    /// Lit from the left up to here, 0 to 1.
    var filled: Double { get { lanes[10] } set { lanes[10] = newValue } }
    /// A lit stretch, for searching: its middle, and how lit it is.
    var band: Double { get { lanes[11] } set { lanes[11] = newValue } }
    var bandShown: Double { get { lanes[12] } set { lanes[12] = newValue } }

    func lit(_ zone: SafetyRating) -> Double {
        switch zone {
        case .safe: ok
        case .caution: caution
        case .critical: stop
        case .insufficientData: 0
        }
    }

    mutating func light(_ zone: SafetyRating) {
        ok = zone == .safe ? 1 : 0
        caution = zone == .caution ? 1 : 0
        stop = zone == .critical ? 1 : 0
    }

    /// Gray ticks and nothing pointed at.
    static let blank: ThreadLook = {
        var look = ThreadLook()
        look.joined = 1
        return look
    }()

    /// The scale with its names, and nothing pointed at.
    static let resting: ThreadLook = {
        var look = ThreadLook()
        look.names = 1
        return look
    }()

    /// A verdict. With not enough data there is no needle.
    static func verdict(_ rating: SafetyRating) -> ThreadLook {
        var look = ThreadLook()
        look.names = 1
        guard let angle = VerdictScale.needleAngle(for: rating) else { return look }
        look.needle = angle
        look.needleShown = 1
        look.light(rating)
        return look
    }

    /// Between two looks, for a finger.
    static func between(_ a: ThreadLook, _ b: ThreadLook, _ t: Double) -> ThreadLook {
        let t = min(max(t, 0), 1)
        var look = a
        look.lanes = a.lanes + (b.lanes - a.lanes) * t
        // A needle only one look has fades where it stands.
        if a.needleShown == 0 { look.needle = b.needle } else if b.needleShown == 0 { look.needle = a.needle }
        if a.ghostShown == 0 { look.ghost = b.ghost } else if b.ghostShown == 0 { look.ghost = a.ghost }
        return look
    }

    struct Numbers: VectorArithmetic, Sendable {
        var lanes: SIMD16<Double> = .zero
        static var zero: Numbers { Numbers() }
        static func + (a: Numbers, b: Numbers) -> Numbers { Numbers(lanes: a.lanes + b.lanes) }
        static func - (a: Numbers, b: Numbers) -> Numbers { Numbers(lanes: a.lanes - b.lanes) }
        mutating func scale(by amount: Double) { lanes *= amount }
        var magnitudeSquared: Double { (lanes * lanes).sum() }
    }

    var numbers: Numbers {
        get { Numbers(lanes: lanes) }
        set { lanes = newValue.lanes }
    }
}

/// Where a place on the scale is, and what a place means.
nonisolated enum ThreadMeasure {
    static let sweep = 212.0...328.0
    static let gaps = [250.5, 289.5]

    static func angle(at place: Double) -> Double { sweep.lowerBound + (sweep.upperBound - sweep.lowerBound) * place }

    /// The angle under a finger, in the scale's own space. Nil at its center, where there is none.
    static func angle(of point: CGPoint, unit: CGFloat) -> Double? {
        let x = Double(point.x / unit - ScaleMeasure.center.x), y = Double(point.y / unit - ScaleMeasure.center.y)
        guard x * x + y * y > 100 else { return nil }
        var degrees = atan2(y, x) * 180 / .pi
        if degrees < 0 { degrees += 360 }
        // Below the scale's ends a finger is at whichever end it is nearer.
        if degrees < 90 { return sweep.upperBound }
        return min(max(degrees, sweep.lowerBound), sweep.upperBound)
    }

    static func zone(at angle: Double) -> SafetyRating {
        angle <= gaps[0] ? .safe : angle <= gaps[1] ? .caution : .critical
    }

    static func point(_ angle: Double, _ radius: CGFloat, _ unit: CGFloat) -> CGPoint {
        let radians = CGFloat(angle * .pi / 180)
        return CGPoint(x: (ScaleMeasure.center.x + radius * CoreGraphics.cos(radians)) * unit,
                       y: (ScaleMeasure.center.y + radius * CoreGraphics.sin(radians)) * unit)
    }

    static let everyTick: [(angle: Double, isMajor: Bool)] =
        [SafetyRating.safe, .caution, .critical].flatMap { VerdictScale.ticks($0) } + gaps.map { ($0, false) }
}

nonisolated private struct ThreadNeedle: Shape {
    let unit: CGFloat

    func path(in rect: CGRect) -> Path {
        Path {
            $0.move(to: ThreadMeasure.point(270, ScaleMeasure.radius + ScaleMeasure.needle.outer, unit))
            $0.addLine(to: ThreadMeasure.point(270, ScaleMeasure.radius - ScaleMeasure.needle.inner, unit))
        }
    }
}

struct ThreadScale: View, Animatable {
    var look: ThreadLook
    let unit: CGFloat
    /// The scale is drawn at another size by a transform; its lines keep their own weight.
    var weight: CGFloat = 1

    nonisolated var animatableData: ThreadLook.Numbers {
        get { look.numbers }
        set { look.numbers = newValue }
    }

    private let hub = UnitPoint(x: 0.5, y: ScaleMeasure.center.y / ScaleMeasure.height)

    var body: some View {
        ZStack {
            LuxArc(look: stage, unit: unit)
            if look.ghostShown > 0.01 {
                ThreadNeedle(unit: unit)
                    .stroke(Palette.subtext, style: StrokeStyle(lineWidth: ScaleMeasure.needle.width, lineCap: .round, dash: [5, 4]))
                    .rotationEffect(.degrees(look.ghost - 270), anchor: hub)
                    .opacity(look.ghostShown)
            }
            if look.names > 0.01 { names.opacity(look.names * look.drawn) }
        }
        .frame(width: ScaleMeasure.width * unit, height: ScaleMeasure.height * unit)
        .accessibilityHidden(true)
    }

    /// The same numbers as the one scale knows them.
    private var stage: ScaleLook {
        var stage = ScaleLook()
        stage.drawn = look.drawn
        stage.joined = look.joined
        stage.ok = min(1, max(0, look.lit(.safe)))
        stage.caution = min(1, max(0, look.lit(.caution)))
        stage.stop = min(1, max(0, look.lit(.critical)))
        stage.filled = look.filled
        stage.fillShown = look.filled > 0.001 ? 1 : 0
        stage.band = look.band
        stage.bandShown = look.bandShown
        stage.needle = look.needle
        stage.needleShown = min(1, look.needleShown)
        return stage
    }

    private var names: some View {
        // A small scale keeps its names clear of the needle.
        let gap = max(ScaleMeasure.labelGap, 14 / unit)
        return ZStack {
            ForEach(VerdictScale.zones, id: \.self) { zone in
                if let angle = VerdictScale.needleAngle(for: zone) {
                    let lit = min(max(look.lit(zone), 0), 1)
                    let alignment: Alignment = zone == .safe ? .trailing : zone == .critical ? .leading : .center
                    ZStack(alignment: alignment) {
                        // Each weight only while it is drawn: one name, not two, when it is still.
                        if lit < 1 { name(zone, .regular, Palette.onWall).opacity(1 - lit) }
                        if lit > 0 { name(zone, .semibold, Palette.ink).opacity(lit) }
                    }
                    .frame(width: 0, height: 0, alignment: alignment)
                    .position(ThreadMeasure.point(angle, ScaleMeasure.radius + gap, unit))
                }
            }
        }
    }

    private func name(_ zone: SafetyRating, _ weight: Font.Weight, _ color: Color) -> some View {
        Text(VerdictScale.name(zone))
            .font(.system(.caption, weight: weight))
            .foregroundStyle(color)
            .fixedSize()
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// The wall behind a screen: graphite with a soft light that has no edge, fading to the page.
struct FeatureWall: View {
    /// Where the light's middle is, below the top of the screen.
    var lightAt: CGFloat = 250
    var strength = 1.0

    var body: some View {
        StudioWall(lightAt: lightAt, strength: strength)
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

extension Motion {
    /// A needle going to its mark and settling on it.
    nonisolated static let threadNeedle = Animation.spring(duration: 0.66, bounce: 0.3)
}

extension View {
    /// One dark look for a feature's screens and what they present, with ink as every text's color.
    func featureDark() -> some View {
        environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
            .foregroundStyle(Palette.ink)
            .tint(Palette.link)
    }
}
