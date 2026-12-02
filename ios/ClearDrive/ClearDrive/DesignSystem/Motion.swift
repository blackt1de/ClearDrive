//
//  Motion.swift
//  ClearDrive
//
//  The results screen's one set of movements. Everything that moves uses these, so the
//  screen has one weight. Only positions, scales, rotations, opacity and path trims move.
//

import SwiftUI

nonisolated enum Motion {
    // MARK: Springs and fades

    /// A thing coming to rest: the car, a value, a page element.
    static let settle = Animation.spring(duration: 0.55, bounce: 0.16)
    /// Under a finger.
    static let press = Animation.spring(duration: 0.22, bounce: 0)
    /// Opening text in place.
    static let unfold = Animation.spring(duration: 0.4, bounce: 0)
    static let fade = Animation.easeOut(duration: 0.22)
    /// Digits rolling to their value.
    static let roll = Animation.spring(duration: 0.7, bounce: 0)
    /// A line drawing itself.
    static let trace = Animation.easeInOut(duration: 0.7)
    /// The fly-in of a new photo.
    static let carry = Animation.spring(duration: 0.75, bounce: 0.12)

    // MARK: Arrival, on one clock in seconds

    struct Beat: Sendable {
        let start: Double, length: Double

        /// 0 before the beat, 1 after it.
        func at(_ clock: Double) -> Double { min(max((clock - start) / length, 0), 1) }
    }

    static let car = Beat(start: 0, length: 0.95)
    static let draw = Beat(start: 0.1, length: 0.55)
    static let sweep = Beat(start: 0.3, length: 0.9)
    static let light = Beat(start: 0.88, length: 0.2)
    static let words = Beat(start: 0.92, length: 0.3)
    static let arrivalLength = 1.55

    static func row(_ index: Int) -> Beat { Beat(start: 1.0 + 0.045 * Double(min(index, 5)), length: 0.3) }

    /// Cutting the arrival short when the screen is touched.
    static let skip = Animation.easeOut(duration: 0.18)

    /// Slows into place without passing it.
    static func easeOut(_ u: Double) -> Double { 1 - pow(1 - u, 3) }

    /// The needle: swings a few degrees past its mark and settles on it.
    static func swing(_ u: Double) -> Double {
        u >= 1 ? 1 : u <= 0 ? 0 : 1 - exp(-6 * u) * cos(6.2 * u)
    }

    // MARK: Scrolling

    static func clamp(_ value: CGFloat) -> CGFloat { min(max(value, 0), 1) }

    static func smooth(_ p: CGFloat) -> CGFloat { p * p * (3 - 2 * p) }

    /// 0 at `from`, 1 at `to`, straight between.
    static func ramp(_ value: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat { clamp((value - from) / (to - from)) }

    static func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    // MARK: Tilt

    /// The furthest the car turns with the phone, in degrees.
    static let tiltDegrees = 3.5
    /// How far the scale slides the other way, in points.
    static let tiltSlide: CGFloat = 5
}

/// Which results have already arrived, so an arrival plays once for each and not on every return.
enum ArrivalLog {
    private static let key = "resultsArrived"
    private static let limit = 100

    static func hasSeen(_ id: UUID, defaults: UserDefaults = .standard) -> Bool {
        (defaults.stringArray(forKey: key) ?? []).contains(id.uuidString)
    }

    /// True the first time it is asked about a result.
    static func isFirst(_ id: UUID, defaults: UserDefaults = .standard) -> Bool {
        var seen = defaults.stringArray(forKey: key) ?? []
        guard !seen.contains(id.uuidString) else { return false }
        seen.append(id.uuidString)
        defaults.set(Array(seen.suffix(limit)), forKey: key)
        return true
    }
}

/// The arrival's clock. Every layer works out where it is from these two numbers.
struct ArrivalClock: Equatable {
    var seconds: Double
    /// 0 while playing, 1 when cut short.
    var skip: Double = 0

    static let finished = ArrivalClock(seconds: Motion.arrivalLength, skip: 1)

    func value(_ raw: Double) -> Double { raw + (1 - raw) * skip }
}

/// A view that arrives on a beat of the clock, rising into place. `floor` is how visible it is
/// before its beat: words are never hidden while the rest arrives.
struct Arrives: ViewModifier, Animatable {
    var clock: ArrivalClock
    let beat: Motion.Beat
    let rise: CGFloat
    let floor: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(clock.seconds, clock.skip) }
        set { clock.seconds = newValue.first; clock.skip = newValue.second }
    }

    func body(content: Content) -> some View {
        let t = clock.value(Motion.easeOut(beat.at(clock.seconds)))
        content
            .opacity(floor + (1 - floor) * t)
            .offset(y: rise * (1 - t))
    }
}

extension View {
    func arrives(_ clock: ArrivalClock, _ beat: Motion.Beat, rise: CGFloat = 12, floor: Double = 0) -> some View {
        modifier(Arrives(clock: clock, beat: beat, rise: rise, floor: floor))
    }
}

/// Tells when a finger goes down, without taking the touch from anything.
struct TouchDown: UIGestureRecognizerRepresentable {
    let action: () -> Void

    func makeUIGestureRecognizer(context: Context) -> Recognizer {
        let recognizer = Recognizer()
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesEnded = false
        recognizer.action = action
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: Recognizer, context: Context) { recognizer.action = action }

    final class Recognizer: UIGestureRecognizer {
        var action: () -> Void = {}

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            action()
            state = .failed
        }
    }
}
