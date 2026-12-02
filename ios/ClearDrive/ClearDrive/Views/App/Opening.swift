//
//  Opening.swift
//  ClearDrive
//
//  Coming into the studio. The room is dark, the scale draws itself, the light comes up, the car is
//  set down in it and its words follow. It is Home's own layers held back and let go, so there is
//  nothing to hand over to. A touch ends it, and nothing waits for it.
//

import SwiftUI

extension EnvironmentValues {
    @Entry var opening: Opening?
}

@Observable
final class Opening {
    /// The room's light is on, the car stands on the floor, the words are there.
    private(set) var isLit = true
    private(set) var isDown = true
    private(set) var hasWords = true
    /// Reduce Motion: the whole screen comes in at once.
    private(set) var isVeiled = false
    /// The car is still the dark shape it was before the light reached it.
    private(set) var isShaded = false
    /// How often the light has gone over the car.
    private(set) var passes = 0
    /// Cut short.
    private(set) var isCut = false

    @ObservationIgnored private(set) var isPlaying = false
    @ObservationIgnored private var run = 0
    @ObservationIgnored private var left: Date?
    /// Once for as long as the app runs.
    @ObservationIgnored private static var hasPlayed = false

    nonisolated deinit {}

    init(plays: Bool = Opening.mayPlay) {
        guard plays else { return }
        isPlaying = true
        if UIAccessibility.isReduceMotionEnabled {
            isVeiled = true
        } else {
            isLit = false
            isDown = false
            hasWords = false
            isShaded = true
        }
    }

    static var mayPlay: Bool {
        if hasPlayed { return false }
        #if DEBUG
        // Fixtures open as they are, unless asked: `-appOpening 1`.
        return !AppFixtures.isOn || UserDefaults.standard.bool(forKey: "appOpening")
        #else
        return true
        #endif
    }

    /// When each thing starts, in seconds from the first frame.
    enum Clock {
        static let needle = 0.24, light = 0.30, car = 0.40, words = 0.62
        /// The opening's sound and haptics are timed to these; the wheels take the weight at 0.66.
        static let end = 1.15
    }

    /// `isReady`: there is a car to set down, or none is coming.
    func play(isReady: @escaping () -> Bool) async {
        guard isPlaying else { return }
        Self.hasPlayed = true
        run += 1
        let run = run
        if isVeiled {
            Feedback.play(.opening)
            withAnimation(Motion.fade) { isVeiled = false }
            return end()
        }
        Feedback.play(.opening)
        await wait(Clock.light)
        guard self.run == run, !isCut else { return }
        withAnimation(Motion.lightsUp) { isLit = true }
        await wait(Clock.car - Clock.light)
        // A picture that is still being read is set down when it is there.
        for _ in 0..<6 where !isReady() { await wait(0.03) }
        guard self.run == run, !isCut else { return }
        passes += 1
        isShaded = false
        withAnimation(Motion.setDown) { isDown = true }
        await wait(Clock.words - Clock.car)
        guard self.run == run, !isCut else { return }
        hasWords = true
        await wait(Clock.end - Clock.words)
        if self.run == run { end() }
    }

    /// A touch: everything is where it was going.
    func cut() {
        guard isPlaying else { return }
        Self.hasPlayed = true
        run += 1
        isCut = true
        withAnimation(Motion.skip) {
            isLit = true
            isDown = true
            hasWords = true
            isVeiled = false
            isShaded = false
        }
        end()
    }

    private func end() {
        isPlaying = false
        if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .screenChanged, argument: nil) }
    }

    /// The light goes over the car once.
    func pass() { passes += 1 }

    // MARK: Coming back

    func wentAway(at date: Date = .now) { if left == nil { left = date } }

    /// The light comes up again after a while away. Nothing else moves.
    func cameBack(at date: Date = .now, reduceMotion: Bool) {
        let away = left.map { date.timeIntervalSince($0) } ?? 0
        left = nil
        guard away >= 30, !isPlaying, isLit else { return }
        run += 1
        let run = run
        withAnimation(.easeOut(duration: reduceMotion ? 0.1 : 0.14)) { isLit = false }
        Task {
            await self.wait(0.16)
            guard self.run == run else { return }
            Feedback.play(.lightsOn)
            withAnimation(Motion.calm(Motion.lightsUp, reduceMotion)) { self.isLit = true }
            await self.wait(0.12)
            if self.run == run, !reduceMotion { self.passes += 1 }
        }
    }

    private func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
}

/// The room as its light is. Read here, so the screens it lights are not made again.
struct Lit: ViewModifier {
    let opening: Opening?
    func body(content: Content) -> some View { content.environment(\.isRoomLit, opening?.isLit ?? true) }
}

/// What comes in with the words: a little from below, and there to be touched from the first frame.
struct ComesWithWords: ViewModifier {
    let opening: Opening?
    var rise: CGFloat = 10
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let isOn = opening?.hasWords ?? true
        content
            .opacity(isOn ? 1 : 0.002)
            .offset(y: isOn || reduceMotion ? 0 : rise)
            .animation(Motion.calm(opening?.isCut == true ? Motion.skip : Motion.arrive, reduceMotion), value: isOn)
    }
}

/// Over everything, under Reduce Motion, for the length of one fade.
struct OpeningVeil: View {
    let opening: Opening?

    var body: some View {
        if opening?.isVeiled == true {
            Palette.page.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true).transition(.opacity)
        }
    }
}

// MARK: - A finger across the car

/// A sideways finger, heard only when it is going sideways, so the page still scrolls under it.
struct SidePan: UIGestureRecognizerRepresentable {
    let isOn: Bool
    /// How far across, and nil when it lets go.
    let moved: (CGFloat?) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = false
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { pan.isEnabled = isOn }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .began, .changed: moved(pan.translation(in: pan.view).x)
        case .ended, .cancelled, .failed: moved(nil)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y) * 1.3
        }
    }
}
