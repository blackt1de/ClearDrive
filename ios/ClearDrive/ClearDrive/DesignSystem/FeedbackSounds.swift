//
//  FeedbackSounds.swift
//  ClearDrive
//
//  The sound for each moment, and the audio engine that plays them. Every file in
//  Resources/Sounds is made by Tools/make_sounds.py.
//

import AVFAudio
import os
import UIKit

nonisolated enum FeedbackSound: String, CaseIterable, Sendable {
    case opening = "fb-opening"
    case scanStart = "fb-scan-start"
    case stage1 = "fb-stage-1"
    case stage2 = "fb-stage-2"
    case stage3 = "fb-stage-3"
    case stage4 = "fb-stage-4"
    case needleOK = "fb-needle-ok"
    case needleCaution = "fb-needle-caution"
    case needleStop = "fb-needle-stop"
    case scanFailed = "fb-scan-failed"
    case addedToGarage = "fb-added-to-garage"

    /// The scan climbing, one note a stage.
    static let stages: [FeedbackSound] = [.stage1, .stage2, .stage3, .stage4]

    /// Two performances of everything but the opening, used in turn.
    var takes: [String] { self == .opening ? [rawValue] : [rawValue, rawValue + "-take2"] }

    var urls: [URL] { takes.compactMap { Bundle.main.url(forResource: $0, withExtension: "caf") } }

    var duration: TimeInterval { Self.durations[self] ?? 0 }

    private static let durations: [FeedbackSound: TimeInterval] = allCases.reduce(into: [:]) { table, sound in
        guard let url = sound.urls.first, let file = try? AVAudioFile(forReading: url) else { return }
        table[sound] = Double(file.length) / file.fileFormat.sampleRate
    }
}

extension FeedbackSound {
    /// What a moment sounds like, or nil when it is only felt. A stage is the next note of its
    /// phrase; see FeedbackPhrase.
    @MainActor
    static func of(_ moment: Feedback.Moment) -> FeedbackSound? {
        switch moment {
        case .opening: .opening
        case .scanStart: .scanStart
        case .stageDone: .stage1
        case .needle(.safe): .needleOK
        case .needle(.caution): .needleCaution
        case .needle(.critical): .needleStop
        case .scanFailed: .scanFailed
        case .addedToGarage: .addedToGarage
        case .press, .row, .tab, .detent, .needle(.insufficientData), .lightsOn, .park, .photoSaved, .value, .delete: nil
        }
    }
}

/// Every sound rings into the next, so there is a voice for each note of a quick scan. A sound with
/// no voice is dropped: cutting off another one would click.
nonisolated struct VoicePool {
    static let size = 6

    private var busyUntil = [TimeInterval](repeating: 0, count: size)

    mutating func claim(at now: TimeInterval, for duration: TimeInterval) -> Int? {
        guard let free = busyUntil.indices.first(where: { busyUntil[$0] <= now }) else { return nil }
        busyUntil[free] = now + duration
        return free
    }
}

/// The ambient session: quiet with the silent switch, mixed under whatever is already playing.
nonisolated enum FeedbackSession {
    static func configure(_ session: AVAudioSession = .sharedInstance()) throws {
        try session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        try? session.setPreferredIOBufferDuration(0.005)
    }

    /// Wireless and car outputs cannot keep a tick with its haptic, and a car's speakers are no
    /// place for one.
    static func suits(_ ports: [AVAudioSession.Port]) -> Bool {
        let remote: Set<AVAudioSession.Port> = [.bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .airPlay, .carAudio, .HDMI]
        return remote.isDisjoint(with: ports)
    }
}

@MainActor
final class SoundStage: SoundPlaying {
    private let engine = SoundEngine()

    nonisolated deinit {}

    var state: FeedbackAudioState { engine.state }
    func preload() { engine.preload() }
    func play(_ sound: FeedbackSound, offset: TimeInterval) { engine.play(sound, offset: offset) }
    func stop() { engine.stop() }
    func resume() { engine.resume() }

    func start(_ done: @escaping @MainActor (FeedbackAudioState) -> Void) {
        engine.start { state in Task { @MainActor in done(state) } }
    }
}

/// All engine and session work happens on one queue, so a slow session never holds a frame.
nonisolated final class SoundEngine: @unchecked Sendable {
    /// Seconds without a sound before the engine stops and the session is let go.
    private static let idle: TimeInterval = 60
    /// Seconds before trying again after the session refuses to start.
    private static let retry: TimeInterval = 10

    private struct Shared {
        var state = FeedbackAudioState.cold
        var lead: TimeInterval = 0
        var blockedUntil: TimeInterval = 0
    }

    private let shared = OSAllocatedUnfairLock(initialState: Shared())
    private let queue = DispatchQueue(label: "ClearDrive.feedback", qos: .userInteractive)

    // On the queue only.
    private var buffers: [FeedbackSound: [AVAudioPCMBuffer]] = [:]
    private var turns: [FeedbackSound: Int] = [:]
    private var engine: AVAudioEngine?
    private var voices: [AVAudioPlayerNode] = []
    private var pool = VoicePool()
    private var interrupted = false
    private var held = false
    private var lastUse: TimeInterval = 0
    private var observing = false

    private static let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    var state: FeedbackAudioState {
        let now = now
        return shared.withLock { $0.blockedUntil > now ? .unavailable : $0.state }
    }

    func preload() { queue.async { self.load() } }

    func start(_ done: @escaping @Sendable (FeedbackAudioState) -> Void) {
        queue.async {
            self.open()
            done(self.state)
        }
    }

    func play(_ sound: FeedbackSound, offset: TimeInterval) {
        // The time is fixed here, not on the queue, so the haptic can be held to it.
        let lead = shared.withLock { $0.lead }
        let host = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: lead)
        queue.async { self.schedule(sound, at: host, offset: offset) }
    }

    func stop() { queue.async { self.close() } }

    func resume() {
        queue.async {
            self.interrupted = false
            self.shared.withLock { $0.blockedUntil = 0 }
            if self.engine == nil { self.set(.cold) }
        }
    }

    private func load() {
        for sound in FeedbackSound.allCases where buffers[sound] == nil {
            buffers[sound] = sound.urls.compactMap(Self.read)
        }
    }

    static func read(_ url: URL) -> AVAudioPCMBuffer? {
        guard let file = try? AVAudioFile(forReading: url),
              file.processingFormat.sampleRate == format.sampleRate,
              file.processingFormat.channelCount == format.channelCount,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buffer)) != nil else { return nil }
        return buffer
    }

    /// The next performance of a sound.
    private func take(of sound: FeedbackSound) -> AVAudioPCMBuffer? {
        guard let all = buffers[sound], !all.isEmpty else { return nil }
        let turn = turns[sound, default: 0]
        turns[sound] = turn + 1
        return all[turn % all.count]
    }

    private func open() {
        guard engine == nil, !interrupted else { return }
        observe()
        load()
        let session = AVAudioSession.sharedInstance()
        do {
            try FeedbackSession.configure(session)
            // Headphones and cars are left alone: even silence can pull them off another source.
            guard FeedbackSession.suits(session.currentRoute.outputs.map(\.portType)) else { return refuse() }
            try session.setActive(true)
            held = true
            let engine = AVAudioEngine()
            let voices = (0..<VoicePool.size).map { _ in AVAudioPlayerNode() }
            for voice in voices {
                engine.attach(voice)
                engine.connect(voice, to: engine.mainMixerNode, format: Self.format)
            }
            engine.prepare()
            try engine.start()
            voices.forEach { $0.play() }
            self.engine = engine
            self.voices = voices
            pool = VoicePool()
            measure()
            touch()
        } catch {
            refuse()
        }
    }

    private func refuse() {
        close()
        let until = now + Self.retry
        shared.withLock { $0.blockedUntil = until }
    }

    /// The render thread works up to two buffers ahead of now.
    private func measure() {
        let session = AVAudioSession.sharedInstance()
        let lead = session.ioBufferDuration * 2 + 0.001
        let sync = FeedbackSync(lead: lead, outputLatency: session.outputLatency)
        guard let sync, FeedbackSession.suits(session.currentRoute.outputs.map(\.portType)) else { return refuse() }
        shared.withLock {
            $0.lead = lead
            $0.state = .ready(sync)
        }
    }

    private func schedule(_ sound: FeedbackSound, at host: UInt64, offset: TimeInterval) {
        guard let engine, engine.isRunning, let whole = take(of: sound),
              let buffer = offset > 0 ? Self.tail(of: whole, from: offset) : whole else { return }
        let length = Double(buffer.frameLength) / Self.format.sampleRate
        guard let voice = pool.claim(at: now, for: length + shared.withLock { $0.lead }) else { return }
        voices[voice].scheduleBuffer(buffer, at: AVAudioTime(hostTime: host), options: [])
        touch()
    }

    /// The rest of a sound that is already under way, eased in so the cut does not click.
    static func tail(of buffer: AVAudioPCMBuffer, from offset: TimeInterval) -> AVAudioPCMBuffer? {
        let skip = Int(offset * buffer.format.sampleRate)
        let count = Int(buffer.frameLength) - skip
        guard skip >= 0, count > 0, let source = buffer.floatChannelData,
              let rest = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: AVAudioFrameCount(count)),
              let target = rest.floatChannelData else { return nil }
        rest.frameLength = AVAudioFrameCount(count)
        let ease = Int(0.03 * buffer.format.sampleRate)
        for channel in 0..<Int(buffer.format.channelCount) {
            for i in 0..<count {
                target[channel][i] = source[channel][skip + i] * min(Float(i) / Float(ease), 1)
            }
        }
        return rest
    }

    private func touch() {
        let used = now
        lastUse = used
        queue.asyncAfter(deadline: .now() + Self.idle) { [weak self] in
            guard let self, self.lastUse == used else { return }
            self.close()
        }
    }

    private func close() {
        voices.forEach { $0.stop() }
        engine?.stop()
        voices = []
        engine = nil
        set(interrupted ? .unavailable : .cold)
        guard held else { return }
        held = false
        try? AVAudioSession.sharedInstance().setActive(false)
    }

    private func set(_ state: FeedbackAudioState) { shared.withLock { $0.state = state } }

    private func observe() {
        guard !observing else { return }
        observing = true
        let center = NotificationCenter.default
        func on(_ name: Notification.Name, _ work: @escaping @Sendable (SoundEngine, Notification) -> Void) {
            center.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                guard let self else { return }
                work(self, note)
            }
        }
        on(AVAudioSession.interruptionNotification) { stage, note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let began = raw == AVAudioSession.InterruptionType.began.rawValue
            stage.queue.async {
                stage.interrupted = began
                stage.close()
            }
        }
        on(AVAudioSession.mediaServicesWereResetNotification) { stage, _ in
            stage.queue.async {
                stage.held = false
                stage.close()
            }
        }
        on(AVAudioSession.routeChangeNotification) { stage, _ in
            stage.queue.async {
                stage.shared.withLock { $0.blockedUntil = 0 }
                if stage.engine != nil { stage.measure() }
            }
        }
        on(.AVAudioEngineConfigurationChange) { stage, _ in
            // The engine has stopped itself. The next sound builds a new one.
            stage.queue.async { if stage.engine?.isRunning == false { stage.close() } }
        }
    }
}
