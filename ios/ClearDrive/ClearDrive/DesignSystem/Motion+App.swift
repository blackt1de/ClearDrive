//
//  Motion+App.swift
//  ClearDrive
//
//  The app's movements, in the results screen's vocabulary. Nothing here waits for anything:
//  every one of them can be interrupted and turned around where it is.
//

import SwiftUI

nonisolated extension Motion {
    /// The needle going to its mark: the same swing the results screen draws.
    static let needle = Animation.spring(duration: 0.66, bounce: 0.3)
    /// A live reading. Never passes the value it is going to.
    static let reading = Animation.smooth(duration: 0.45, extraBounce: 0)
    /// Ticks lighting as a stage is done.
    static let fill = Animation.smooth(duration: 0.7, extraBounce: 0)
    /// The shot changing: Home to scan, scan to verdict.
    static let shot = Animation.smooth(duration: 0.55, extraBounce: 0)
    /// Words leaving and arriving.
    static let leave = Animation.easeOut(duration: 0.16)
    static let arrive = Animation.smooth(duration: 0.42, extraBounce: 0)
    /// One screen's words giving way to another's: gone before the next are there, so two are
    /// never read through each other.
    static let giveWay = Animation.easeOut(duration: 0.08)
    /// The next begin as the last of the old go (under a fifth of their strength, for three frames),
    /// so no frame between them is empty.
    static let takePlace = Animation.easeOut(duration: 0.24).delay(0.05)
    /// The tab marker.
    static let marker = Animation.spring(duration: 0.42, bounce: 0.28)
    /// The capsule sliding away and back.
    static let capsule = Animation.smooth(duration: 0.32, extraBounce: 0)
    /// A car going from one screen's place to another's.
    static let travel = Animation.spring(duration: 0.58, bounce: 0.08)
    /// Cars on the garage floor.
    static let park = Animation.interpolatingSpring(duration: 0.62, bounce: 0.04)

    /// The room lighting up, and the car being set down in it.
    static let lightsUp = Animation.easeOut(duration: 0.55)
    static let setDown = park
    /// The garage's light coming up.
    static let garageLight = Animation.easeOut(duration: 0.75)
    /// The light going over the paint.
    static let pass = Animation.timingCurve(0.35, 0, 0.25, 1, duration: 0.72)
    /// The light drawn in on the car as a scan starts, and let out again.
    static let focus = Animation.easeInOut(duration: 0.35)
    /// Light and ground following a finger across the car, and going back.
    static let shear = settle

    /// One thing after another, only the first few.
    static func cascade(_ index: Int) -> Animation { arrive.delay(0.05 * Double(min(index, 6))) }

    /// A movement, or a plain fade when the person asked for less of it.
    static func calm(_ animation: Animation, _ reduce: Bool) -> Animation { reduce ? fade : animation }
}

/// Comes in once, rising a little, a moment after the one before it. It can be read and tapped
/// from the first frame.
struct Cascade: ViewModifier {
    let index: Int
    let isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(isOn ? 1 : 0.001)
            .offset(y: isOn || reduceMotion ? 0 : 16)
            .animation(isOn ? Motion.calm(Motion.cascade(index), reduceMotion) : Motion.leave, value: isOn)
    }
}

extension View {
    func cascade(_ index: Int, _ isOn: Bool) -> some View { modifier(Cascade(index: index, isOn: isOn)) }
}
