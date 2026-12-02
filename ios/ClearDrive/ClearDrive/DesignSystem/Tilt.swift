//
//  Tilt.swift
//  ClearDrive
//
//  A few degrees of turn as the phone moves. Off under Reduce Motion, in Low Power Mode,
//  when the screen is not in front, and on devices with no motion sensor.
//

import Combine
import CoreMotion
import SwiftUI

@Observable
final class TiltSource {
    /// How far the phone has turned from where it is being held, -1 to 1.
    private(set) var x = 0.0
    private(set) var y = 0.0
    /// How far a finger has turned it, -1 to 1.
    var pushed = 0.0
    /// Both together.
    var lean: Double { min(max(x + pushed, -1), 1) }

    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private var held: (x: Double, y: Double)?

    // Swift's isolated deinit aborts in the iOS 26.2 runtime (TaskLocal::StopLookupScope).
    nonisolated deinit {}

    func run(_ isOn: Bool) {
        #if DEBUG
        // `-resultsTilt 1` holds the layers at their furthest turn, for pictures.
        if UserDefaults.standard.object(forKey: "resultsTilt") != nil {
            x = UserDefaults.standard.double(forKey: "resultsTilt")
            y = -x / 2
            return
        }
        #endif
        guard isOn, manager.isDeviceMotionAvailable else {
            manager.stopDeviceMotionUpdates()
            held = nil
            if x != 0 || y != 0 { withAnimation(Motion.settle) { x = 0; y = 0 } }
            return
        }
        guard !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1 / 60
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let gravity = motion?.gravity else { return }
            move(gravity.x, gravity.y)
        }
    }

    /// Measures from a slowly following rest position, so any way of holding the phone is level.
    func move(_ gx: Double, _ gy: Double) {
        let rest = held ?? (gx, gy)
        held = (rest.x + (gx - rest.x) * 0.02, rest.y + (gy - rest.y) * 0.02)
        func follow(_ now: Double, _ target: Double) -> Double { now + (min(max(target, -1), 1) - now) * 0.15 }
        let nextX = follow(x, (gx - rest.x) * 4), nextY = follow(y, (gy - rest.y) * 4)
        // A phone lying still draws nothing.
        if abs(nextX - x) > 0.002 || abs(nextY - y) > 0.002 { x = nextX; y = nextY }
    }
}

/// Turns a layer with the phone. The car turns about its tires.
struct Tilted: ViewModifier {
    let source: TiltSource
    let anchor: UnitPoint

    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees((source.x + source.pushed) * Motion.tiltDegrees), axis: (0, 1, 0), anchor: anchor, perspective: 0.4)
            .rotation3DEffect(.degrees(-source.y * Motion.tiltDegrees * 0.6), axis: (1, 0, 0), anchor: anchor, perspective: 0.4)
    }
}

/// Slides a far layer against the turn.
struct Slid: ViewModifier {
    let source: TiltSource
    var share: CGFloat = 1

    func body(content: Content) -> some View {
        content.offset(x: -(source.x + source.pushed) * Motion.tiltSlide * share, y: -source.y * Motion.tiltSlide * share * 0.5)
    }
}

/// Whether the person is saving power now.
struct LowPower: ViewModifier {
    @Binding var isOn: Bool

    func body(content: Content) -> some View {
        content
            .onAppear { isOn = ProcessInfo.processInfo.isLowPowerModeEnabled }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
                isOn = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
    }
}
