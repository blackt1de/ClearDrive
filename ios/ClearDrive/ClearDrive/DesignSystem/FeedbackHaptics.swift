//
//  FeedbackHaptics.swift
//  ClearDrive
//
//  The haptic pattern for each moment, and the Core Haptics engine that plays them.
//

import CoreHaptics
import UIKit

/// One tap, or one hum when it has a length. Times in seconds.
struct HapticEvent: Equatable, Sendable {
    var time: TimeInterval
    var intensity: Float
    var sharpness: Float
    var length: TimeInterval = 0
    var attack: TimeInterval = 0

    static func tap(_ time: TimeInterval, _ intensity: Float, _ sharpness: Float) -> HapticEvent {
        HapticEvent(time: time, intensity: intensity, sharpness: sharpness)
    }

    /// Body under a tap. Always dies away.
    static func body(_ time: TimeInterval, _ length: TimeInterval, _ intensity: Float, _ sharpness: Float,
                     attack: TimeInterval = 0) -> HapticEvent {
        HapticEvent(time: time, intensity: intensity, sharpness: sharpness, length: length, attack: attack)
    }

    var isTap: Bool { length == 0 }
}

extension Feedback.Moment {
    /// Empty when the moment is not felt.
    var haptic: [HapticEvent] {
        switch self {
        case .press: [.tap(0, 0.42, 0.55)]
        case .row: [.tap(0, 0.28, 0.45)]
        case .tab: [.tap(0, 0.40, 0.75)]
        case .detent: [.tap(0, 0.26, 0.90)]
        case .needle(.safe): [.tap(0, 0.55, 0.30), .body(0.01, 0.10, 0.22, 0.10)]
        case .needle(.caution): [.tap(0, 0.48, 0.50), .tap(0.16, 0.64, 0.38)]
        case .needle(.critical):
            [.tap(0, 0.80, 0.22), .body(0, 0.12, 0.42, 0.06), .tap(0.28, 1.0, 0.14), .body(0.28, 0.20, 0.50, 0.04)]
        // Not enough data is not a verdict, so the needle has nothing to land on.
        case .needle(.insufficientData): []
        case .scanStart: [.tap(0, 0.42, 0.45), .body(0.02, 0.60, 0.20, 0.12, attack: 0.46)]
        case .stageDone: [.tap(0, 0.38, 0.60)]
        case .scanFailed: [.tap(0, 0.48, 0.12), .body(0, 0.16, 0.30, 0.04)]
        case .opening:
            [.tap(0.24, 0.22, 0.60), .tap(0.30, 0.28, 0.35), .tap(0.66, 0.58, 0.14), .body(0.66, 0.20, 0.28, 0.06)]
        case .lightsOn: [.tap(0, 0.20, 0.70), .tap(0.10, 0.12, 0.60), .tap(0.27, 0.36, 0.55), .body(0.28, 0.32, 0.10, 0.25)]
        case .park: [.body(0, 0.24, 0.16, 0.06, attack: 0.10), .tap(0.24, 0.55, 0.14), .tap(0.39, 0.24, 0.08)]
        case .addedToGarage: [.tap(0, 0.30, 0.45), .tap(0.14, 0.62, 0.20), .body(0.14, 0.12, 0.26, 0.06)]
        case .photoSaved: [.tap(0, 0.34, 0.65), .tap(0.055, 0.40, 0.45)]
        case .value:
            Feedback.Moment.ratchet.enumerated().map { index, time in
                .tap(time, index == Feedback.Moment.ratchet.count - 1 ? 0.34 : 0.14, index == Feedback.Moment.ratchet.count - 1 ? 0.55 : 0.80)
            }
        case .delete: [.tap(0, 0.55, 0.25), .tap(0.07, 0.24, 0.12)]
        }
    }

    /// The odometer's teeth, slowing to the number.
    static let ratchet: [TimeInterval] = [0, 0.0397, 0.0817, 0.1264, 0.1747, 0.2278, 0.2883, 0.3623, 0.5]

    /// For phones that make system haptics but not Core Haptics. Intensity 0 to 1.
    enum Fallback: Equatable {
        case none, selection
        case impact(UIImpactFeedbackGenerator.FeedbackStyle, CGFloat)
    }

    var fallback: Fallback {
        switch self {
        case .press: .impact(.light, 0.7)
        case .row: .impact(.light, 0.5)
        case .tab, .detent: .selection
        case .needle(.safe): .impact(.soft, 0.7)
        case .needle(.caution): .impact(.medium, 0.7)
        case .needle(.critical): .impact(.heavy, 1)
        case .needle(.insufficientData): .none
        case .scanStart: .impact(.rigid, 0.5)
        case .stageDone: .impact(.rigid, 0.4)
        case .scanFailed: .impact(.soft, 0.8)
        case .opening: .impact(.soft, 0.6)
        case .lightsOn: .impact(.light, 0.4)
        case .park: .impact(.soft, 0.7)
        case .addedToGarage: .impact(.medium, 0.6)
        case .photoSaved: .impact(.rigid, 0.5)
        case .value: .selection
        case .delete: .impact(.medium, 0.7)
        }
    }
}

extension [HapticEvent] {
    /// What is left of a pattern that began `late` seconds ago, or all of it if nothing is.
    func joined(late: TimeInterval) -> [HapticEvent] {
        guard late > FeedbackSync.maxSkew else { return self }
        let rest = compactMap { event -> HapticEvent? in
            guard event.time >= late else { return nil }
            var event = event
            event.time -= late
            return event
        }
        return rest.isEmpty ? self : rest
    }
}

extension CHHapticPattern {
    convenience init(_ events: [HapticEvent]) throws {
        try self.init(events: events.map { event in
            var parameters = [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: event.intensity),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: event.sharpness),
            ]
            guard !event.isTap else {
                return CHHapticEvent(eventType: .hapticTransient, parameters: parameters, relativeTime: event.time)
            }
            parameters += [
                CHHapticEventParameter(parameterID: .attackTime, value: Float(event.attack)),
                CHHapticEventParameter(parameterID: .decayTime, value: Float(event.length - event.attack)),
                CHHapticEventParameter(parameterID: .sustained, value: 0),
            ]
            return CHHapticEvent(eventType: .hapticContinuous, parameters: parameters,
                                 relativeTime: event.time, duration: event.length)
        }, parameters: [])
    }
}

/// Starts on the first call, stops when idle and in the background, and comes back by itself
/// after a reset or an interruption.
@MainActor
final class HapticStage: HapticPlaying {
    private let supported = CHHapticEngine.capabilitiesForHardware().supportsHaptics
    private var engine: CHHapticEngine?
    private var running = false
    private var starting = false
    private var active = true

    /// Long enough that the needle at the end of a scan does not find the engine asleep.
    private static let idle: TimeInterval = 30

    private var idleTimer: Task<Void, Never>?
    private var wakers: [@MainActor () -> Void] = []
    private var waiting: [(moment: Feedback.Moment, due: TimeInterval)] = []
    private var players: [String: any CHHapticPatternPlayer] = [:]
    private var generators: [Int: UIImpactFeedbackGenerator] = [:]
    private lazy var selection = UISelectionFeedbackGenerator()

    nonisolated deinit {}

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Phones without Core Haptics have nothing to wait for.
    var isReady: Bool { !supported || running }

    func wake(_ done: @escaping @MainActor () -> Void) {
        active = true
        guard !isReady else { return done() }
        touch()
        wakers.append(done)
        start()
    }

    func prepare() {
        active = true
        guard supported else { return }
        touch()
        start()
    }

    func play(_ moment: Feedback.Moment, after delay: TimeInterval) {
        active = true
        guard !moment.haptic.isEmpty else { return }
        guard supported else { return playFallback(moment, after: delay) }
        touch()
        guard running else {
            if waiting.count < 4 { waiting.append((moment, now + delay)) }
            return start()
        }
        do {
            try perform(moment, after: delay)
        } catch {
            // The engine stopped without saying so. Start it for the next one.
            running = false
            playFallback(moment, after: delay)
            start()
        }
    }

    func stop() {
        active = false
        waiting = []
        wakers = []
        rest()
    }

    private func touch() {
        idleTimer?.cancel()
        idleTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.idle))
            guard !Task.isCancelled else { return }
            self?.rest()
        }
    }

    private func rest() {
        running = false
        engine?.stop(completionHandler: nil)
    }

    private func perform(_ moment: Feedback.Moment, after delay: TimeInterval, late: TimeInterval = 0) throws {
        guard let engine else { throw CHHapticError(.engineNotRunning) }
        if moment.coldStart == .joinLate, late > FeedbackSync.maxSkew {
            let rest = try engine.makePlayer(with: CHHapticPattern(moment.haptic.joined(late: late)))
            return try rest.start(atTime: CHHapticTimeImmediate)
        }
        let key = "\(moment)"
        let player = try players[key] ?? engine.makePlayer(with: CHHapticPattern(moment.haptic))
        players[key] = player
        try player.start(atTime: delay > 0 ? engine.currentTime + delay : CHHapticTimeImmediate)
    }

    private func start() {
        guard !running, !starting else { return }
        if engine == nil { engine = makeEngine() }
        guard let engine else { return flush(ok: false) }
        starting = true
        engine.start { @Sendable [weak self] error in
            let ok = error == nil
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.starting = false
                guard self.active else { return self.stop() }
                self.running = ok
                self.flush(ok: ok)
            }
        }
    }

    private func flush(ok: Bool) {
        let queue = waiting
        waiting = []
        let woken = wakers
        wakers = []
        woken.forEach { $0() }
        for item in queue {
            let late = now - item.due
            // A haptic that missed its moment is worse than none.
            guard late < 0.2 else { continue }
            if ok, (try? perform(item.moment, after: max(-late, 0), late: late)) != nil { continue }
            playFallback(item.moment, after: max(-late, 0))
        }
    }

    private func makeEngine() -> CHHapticEngine? {
        players = [:]
        guard let engine = try? CHHapticEngine() else { return nil }
        // No audio through this engine, so it never involves the audio session.
        engine.playsHapticsOnly = true
        engine.isAutoShutdownEnabled = false
        engine.resetHandler = { @Sendable [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.players = [:]
                self.running = false
                if self.active { self.start() }
            }
        }
        engine.stoppedHandler = { @Sendable [weak self] reason in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.running = false
                switch reason {
                case .systemError, .engineDestroyed, .gameControllerDisconnect:
                    self.players = [:]
                    self.engine = nil
                default:
                    break // Idle, background or interrupted: the next moment starts it again.
                }
            }
        }
        return engine
    }

    private func playFallback(_ moment: Feedback.Moment, after delay: TimeInterval) {
        guard delay > 0 else { return playFallback(moment) }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            self?.playFallback(moment)
        }
    }

    private func playFallback(_ moment: Feedback.Moment) {
        switch moment.fallback {
        case .none: break
        case .selection: selection.selectionChanged()
        case .impact(let style, let intensity):
            let generator = generators[style.rawValue] ?? UIImpactFeedbackGenerator(style: style)
            generators[style.rawValue] = generator
            generator.impactOccurred(intensity: intensity)
        }
    }
}
