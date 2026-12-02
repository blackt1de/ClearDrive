//
//  Feedback.swift
//  ClearDrive
//
//  What the app feels and sounds like. A moment has one haptic pattern and at most one sound,
//  and the two land together. Most moments are only felt.
//

import CallKit
import SwiftUI

@MainActor
enum Feedback {
    enum Moment: Equatable, Sendable {
        /// A button, a list row.
        case press, row
        /// The tab needle arriving.
        case tab
        /// One mark passing under a scrubbing finger or the tab needle.
        case detent
        /// The verdict needle coming to rest.
        case needle(SafetyRating)
        case scanStart, stageDone, scanFailed
        /// The app coming up, from its first frame: the needle at 0.25, the light at 0.40, the car down at 0.52.
        case opening
        case lightsOn, park, addedToGarage, photoSaved
        /// Digits rolling to their value.
        case value
        case delete
    }

    static func play(_ moment: Feedback.Moment) { center.play(moment) }

    /// Loads sounds and readies the haptic engine. Does not touch the audio session.
    static func prepare() { center.prepare() }

    static let hapticsKey = "feedbackHaptics"
    static let soundsKey = "feedbackSounds"

    static let center = FeedbackCenter(haptics: HapticStage(), sounds: SoundStage())
}

/// What is true of the phone right now.
struct FeedbackConditions: Equatable {
    var hapticsOn = true
    var soundsOn = true
    var voiceOver = false
    var inCall = false
    var background = false

    var allowsHaptics: Bool { hapticsOn && !background }
    var allowsSounds: Bool { soundsOn && !voiceOver && !inCall && !background }

    @MainActor
    static func current(defaults: UserDefaults = .standard) -> FeedbackConditions {
        FeedbackConditions(
            hapticsOn: defaults.object(forKey: Feedback.hapticsKey) as? Bool ?? true,
            soundsOn: defaults.object(forKey: Feedback.soundsKey) as? Bool ?? true,
            voiceOver: UIAccessibility.isVoiceOverRunning,
            inCall: calls.calls.contains { !$0.hasEnded },
            background: UIApplication.shared.applicationState == .background
        )
    }

    @MainActor private static let calls = CXCallObserver()
}

/// Keeps a fast finger or a busy screen from turning ticks into a buzz.
struct FeedbackLimiter {
    private var last: [String: TimeInterval] = [:]

    mutating func allows(_ moment: Feedback.Moment, at now: TimeInterval) -> Bool {
        if let then = last[moment.name], now - then < moment.spacing { return false }
        last[moment.name] = now
        return true
    }
}

extension Feedback.Moment {
    var name: String {
        switch self {
        case .press: "press"
        case .row: "row"
        case .tab: "tab"
        case .detent: "detent"
        case .needle: "needle"
        case .scanStart: "scanStart"
        case .stageDone: "stageDone"
        case .scanFailed: "scanFailed"
        case .opening: "opening"
        case .lightsOn: "lightsOn"
        case .park: "park"
        case .addedToGarage: "addedToGarage"
        case .photoSaved: "photoSaved"
        case .value: "value"
        case .delete: "delete"
        }
    }

    /// The shortest time between two of the same moment, in seconds.
    var spacing: TimeInterval {
        switch self {
        case .detent: 0.045
        case .press, .row, .tab: 0.06
        case .stageDone, .delete, .photoSaved: 0.15
        case .scanStart, .scanFailed, .addedToGarage, .needle: 0.4
        case .park, .value: 0.5
        case .lightsOn, .opening: 0.8
        }
    }

    /// What to do when the moment comes before the audio engine is running.
    enum ColdStart { case hapticAlone, waitTogether, joinLate }

    var coldStart: ColdStart {
        switch self {
        // Under a finger: the tap cannot wait.
        case .press, .row, .detent, .delete: .hapticAlone
        // Already on screen, so it is joined part way.
        case .lightsOn, .opening: .joinLate
        default: .waitTogether
        }
    }

    /// Where the opening may still be joined: before the light comes up. After that it is let go.
    static let latestJoin: TimeInterval = 0.40

    /// How long a moment waits for a cold engine before its haptic goes alone, in seconds.
    var patience: TimeInterval { self == .tab ? 0.08 : 0.15 }

    /// A finger coming down. Whatever it sets off is about to be heard, so audio starts now.
    var wakesSound: Bool { self == .press || self == .row }
}

/// Where a sound lands after it is asked for, and how long its haptic waits to land with it.
nonisolated struct FeedbackSync: Equatable, Sendable {
    /// From asking to hearing, in seconds.
    var soundDelay: TimeInterval
    var hapticDelay: TimeInterval

    static let maxSkew: TimeInterval = 0.020
    static let maxHapticDelay: TimeInterval = 0.045

    /// Nil when the route is too slow to keep the two within 20 ms, which rules out Bluetooth.
    init?(lead: TimeInterval, outputLatency: TimeInterval) {
        soundDelay = lead + outputLatency
        hapticDelay = min(soundDelay, Self.maxHapticDelay)
        guard soundDelay - hapticDelay <= Self.maxSkew else { return nil }
    }
}

enum FeedbackAudioState: Equatable, Sendable {
    /// Not started. Starting it activates the audio session.
    case cold
    case ready(FeedbackSync)
    /// Interrupted, or on a route where a sound could not land with its haptic.
    case unavailable
}

@MainActor
protocol HapticPlaying: AnyObject {
    /// False while the engine would have to start first.
    var isReady: Bool { get }
    func prepare()
    /// Starts the engine, then calls back. Right away if it is already running.
    func wake(_ done: @escaping @MainActor () -> Void)
    func play(_ moment: Feedback.Moment, after delay: TimeInterval)
    func stop()
}

@MainActor
protocol SoundPlaying: AnyObject {
    var state: FeedbackAudioState { get }
    /// Reads the files. Never activates the audio session.
    func preload()
    /// Activates the session and starts the engine.
    func start(_ done: @escaping @MainActor (FeedbackAudioState) -> Void)
    /// Skips the first `offset` seconds of the sound.
    func play(_ sound: FeedbackSound, offset: TimeInterval)
    func stop()
    func resume()
}

@MainActor
final class FeedbackCenter {
    private let haptics: any HapticPlaying
    private let sounds: any SoundPlaying
    private let conditions: @MainActor () -> FeedbackConditions
    private let clock: @MainActor () -> TimeInterval
    private var limiter = FeedbackLimiter()
    private var phrase = FeedbackPhrase()
    private var prepared = false

    init(haptics: any HapticPlaying, sounds: any SoundPlaying,
         conditions: @escaping @MainActor () -> FeedbackConditions = { .current() },
         clock: @escaping @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.haptics = haptics
        self.sounds = sounds
        self.conditions = conditions
        self.clock = clock
        observe()
    }

    func prepare() {
        let now = conditions()
        guard !now.background else { return }
        prepared = true
        if now.hapticsOn { haptics.prepare() }
        if now.soundsOn { sounds.preload() }
    }

    func play(_ moment: Feedback.Moment) {
        let now = conditions()
        play(moment, haptic: now.allowsHaptics, sound: now.allowsSounds) { [self] in
            phrase.sound(for: moment, at: clock(), isHeard: now.allowsSounds)
        }
    }

    /// The Settings toggles: one sense at a time, on the needle, and no part of a scan.
    func previewHaptics() { play(.needle(.safe), haptic: conditions().allowsHaptics, sound: false) { nil } }
    func previewSounds() { play(.needle(.safe), haptic: false, sound: conditions().allowsSounds) { .needleOK } }

    private func play(_ moment: Feedback.Moment, haptic: Bool, sound wantsSound: Bool, from next: () -> FeedbackSound?) {
        guard haptic || wantsSound, limiter.allows(moment, at: clock()) else { return }
        let sound = next()
        guard wantsSound, let sound else {
            if haptic { haptics.play(moment, after: 0) }
            if wantsSound, moment.wakesSound, sounds.state == .cold { sounds.start { _ in } }
            return
        }
        switch sounds.state {
        case .unavailable:
            if haptic { haptics.play(moment, after: 0) }
        case .ready(let sync) where !haptic || haptics.isReady || moment.coldStart == .joinLate:
            sounds.play(sound, offset: 0)
            if haptic { haptics.play(moment, after: sync.hapticDelay) }
        case .ready, .cold:
            coldPlay(moment, sound, haptic: haptic)
        }
    }

    /// One engine or both are asleep.
    private func coldPlay(_ moment: Feedback.Moment, _ sound: FeedbackSound, haptic: Bool) {
        switch moment.coldStart {
        case .hapticAlone:
            if haptic { haptics.play(moment, after: 0) }
            sounds.start { _ in }
        case .joinLate:
            let asked = clock()
            if haptic { haptics.play(moment, after: 0) }
            sounds.start { [weak self] state in
                guard let self, case .ready(let sync) = state, conditions().allowsSounds else { return }
                let late = clock() - asked + sync.soundDelay
                if late < Feedback.Moment.latestJoin { sounds.play(sound, offset: late) }
            }
        case .waitTogether:
            playTogether(moment, sound, haptic: haptic)
        }
    }

    private func playTogether(_ moment: Feedback.Moment, _ sound: FeedbackSound, haptic: Bool) {
        let asked = clock()
        var done = false
        let alone: @MainActor () -> Void = { [weak self] in
            guard let self, !done else { return }
            done = true
            if haptic, conditions().allowsHaptics { haptics.play(moment, after: 0) }
        }
        let check: @MainActor () -> Void = { [weak self] in
            guard let self, !done else { return }
            // With no haptic to stay with, a slightly late sound is better than none.
            guard conditions().allowsSounds, clock() - asked <= (haptic ? moment.patience : 0.4) else { return alone() }
            switch sounds.state {
            case .unavailable: alone()
            case .cold: break
            case .ready(let sync):
                guard !haptic || haptics.isReady else { return }
                done = true
                sounds.play(sound, offset: 0)
                if haptic { haptics.play(moment, after: sync.hapticDelay) }
            }
        }
        if haptic {
            haptics.wake(check)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(moment.patience))
                alone()
            }
        }
        sounds.start { _ in check() }
    }

    private func observe() {
        let center = NotificationCenter.default
        _ = center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.haptics.stop()
                self?.sounds.stop()
            }
        }
        _ = center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.sounds.resume()
                if self.prepared { self.prepare() }
            }
        }
    }

    // Isolated deinit aborts on the 26.2 simulator outside a task. The observers hold self weakly.
    nonisolated deinit {}
}
