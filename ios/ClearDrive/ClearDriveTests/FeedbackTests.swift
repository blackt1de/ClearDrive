//
//  FeedbackTests.swift
//  ClearDriveTests
//
//  Nothing here makes a sound: the center runs on spies and the engine is only started.
//

import AVFAudio
import CoreHaptics
import XCTest
@testable import ClearDrive

private let everyMoment: [Feedback.Moment] = [
    .press, .row, .tab, .detent, .scanStart, .stageDone, .scanFailed, .opening, .lightsOn, .park,
    .addedToGarage, .photoSaved, .value, .delete,
] + SafetyRating.allCases.map { .needle($0) }

@MainActor
private final class HapticSpy: HapticPlaying {
    var played: [Feedback.Moment] = []
    var delays: [TimeInterval] = []
    var prepares = 0, stops = 0
    var isReady = true
    var sleeping: [@MainActor () -> Void] = []
    func wake(_ done: @escaping @MainActor () -> Void) { isReady ? done() : sleeping.append(done) }
    func finishWaking() { isReady = true; sleeping.forEach { $0() }; sleeping = [] }
    func prepare() { prepares += 1 }
    func play(_ moment: Feedback.Moment, after delay: TimeInterval) { played.append(moment); delays.append(delay) }
    func stop() { stops += 1 }
}

@MainActor
private final class SoundSpy: SoundPlaying {
    var state: FeedbackAudioState
    var played: [FeedbackSound] = []
    var offsets: [TimeInterval] = []
    var preloads = 0, stops = 0, starts = 0
    var pending: [@MainActor (FeedbackAudioState) -> Void] = []
    init(_ state: FeedbackAudioState) { self.state = state }
    func preload() { preloads += 1 }
    func start(_ done: @escaping @MainActor (FeedbackAudioState) -> Void) { starts += 1; pending.append(done) }
    func play(_ sound: FeedbackSound, offset: TimeInterval) { played.append(sound); offsets.append(offset) }
    func stop() { stops += 1 }
    func resume() {}
    func finish(_ to: FeedbackAudioState) { state = to; pending.forEach { $0(to) }; pending = [] }
}

@MainActor
private final class Rig {
    let haptics = HapticSpy()
    let sounds: SoundSpy
    var conditions = FeedbackConditions()
    var now: TimeInterval = 100
    private(set) var center: FeedbackCenter!

    init(_ state: FeedbackAudioState = .ready(FeedbackSync(lead: 0.011, outputLatency: 0.010)!)) {
        sounds = SoundSpy(state)
        center = FeedbackCenter(haptics: haptics, sounds: sounds,
                                conditions: { [unowned self] in conditions }, clock: { [unowned self] in now })
    }

    func play(_ moment: Feedback.Moment) { center.play(moment); now += 2 }
}

@MainActor
final class FeedbackMomentTests: XCTestCase {
    func testEveryMomentButAnUnknownVerdictIsFelt() {
        for moment in everyMoment where moment != .needle(.insufficientData) {
            XCTAssertFalse(moment.haptic.isEmpty, "\(moment)")
            XCTAssertNotEqual(moment.fallback, .none, "\(moment)")
        }
    }

    func testUnknownVerdictIsSilent() {
        let moment = Feedback.Moment.needle(.insufficientData)
        XCTAssertTrue(moment.haptic.isEmpty)
        XCTAssertEqual(moment.fallback, .none)
        XCTAssertNil(FeedbackSound.of(moment))
        let rig = Rig()
        rig.play(moment)
        XCTAssertTrue(rig.sounds.played.isEmpty)
        // The real engine drops an empty pattern; HapticStage checks for it first.
        XCTAssertEqual(rig.haptics.played.filter { !$0.haptic.isEmpty }, [])
    }

    func testFeltButNotHeard() {
        for moment in [Feedback.Moment.press, .row, .tab, .detent, .value, .lightsOn, .park, .photoSaved, .delete] {
            XCTAssertNil(FeedbackSound.of(moment), "\(moment)")
            XCTAssertFalse(moment.haptic.isEmpty, "\(moment)")
            let rig = Rig()
            rig.play(moment)
            XCTAssertEqual(rig.haptics.played, [moment])
            XCTAssertTrue(rig.sounds.played.isEmpty)
        }
    }

    func testSoundMapping() {
        let table: [(Feedback.Moment, FeedbackSound)] = [
            (.opening, .opening), (.scanStart, .scanStart), (.stageDone, .stage1), (.scanFailed, .scanFailed),
            (.needle(.safe), .needleOK), (.needle(.caution), .needleCaution), (.needle(.critical), .needleStop),
            (.addedToGarage, .addedToGarage),
        ]
        for (moment, sound) in table { XCTAssertEqual(FeedbackSound.of(moment), sound) }
        let used = Set(everyMoment.compactMap(FeedbackSound.of)).union(FeedbackSound.stages)
        XCTAssertEqual(used, Set(FeedbackSound.allCases), "a file nobody plays")
        for sound in FeedbackSound.allCases { XCTAssertEqual(sound.urls.count, sound == .opening ? 1 : 2) }
    }

    // MARK: The phrase

    func testAScanIsOnePhrase() {
        for (rating, end) in [(SafetyRating.safe, FeedbackSound.needleOK), (.caution, .needleCaution), (.critical, .needleStop)] {
            let rig = Rig()
            rig.play(.scanStart)
            for _ in 0..<5 { rig.play(.stageDone) }
            rig.play(.needle(rating))
            XCTAssertEqual(rig.sounds.played, [.scanStart, .stage1, .stage2, .stage3, .stage4, end])
            XCTAssertEqual(rig.haptics.played.count, 7, "a fifth stage is felt")
        }
    }

    func testAFailedScanStopsThePhraseAndTheNextOneStartsOver() {
        let rig = Rig()
        for moment in [Feedback.Moment.scanStart, .stageDone, .stageDone, .scanFailed, .stageDone, .scanFailed] { rig.play(moment) }
        XCTAssertEqual(rig.sounds.played, [.scanStart, .stage1, .stage2, .scanFailed])
        rig.play(.scanStart)
        rig.play(.stageDone)
        XCTAssertEqual(rig.sounds.played.suffix(2), [.scanStart, .stage1])
    }

    func testBorrowedScanMomentsAreOnlyFelt() {
        let rig = Rig()
        rig.play(.stageDone)
        rig.play(.scanFailed)
        XCTAssertTrue(rig.sounds.played.isEmpty)
        XCTAssertEqual(rig.haptics.played, [.stageDone, .scanFailed])
    }

    func testAMutedStageKeepsItsPlace() {
        let rig = Rig()
        rig.play(.scanStart)
        rig.conditions.soundsOn = false
        rig.play(.stageDone)
        rig.conditions.soundsOn = true
        rig.play(.stageDone)
        XCTAssertEqual(rig.sounds.played, [.scanStart, .stage2])
    }

    func testAScanGivenUpOnIsForgotten() {
        let rig = Rig()
        rig.play(.scanStart)
        rig.now += FeedbackPhrase.life + 1
        rig.play(.stageDone)
        XCTAssertEqual(rig.sounds.played, [.scanStart])
    }

    func testAPreviewIsNoPartOfAScan() {
        let rig = Rig()
        rig.play(.scanStart)
        rig.center.previewSounds()
        rig.now += 1
        rig.play(.stageDone)
        rig.play(.needle(.caution))
        XCTAssertEqual(rig.sounds.played, [.scanStart, .needleOK, .stage1, .needleCaution])
    }

    func testAMutedVerdictDoesNotSilenceTheNext() {
        let rig = Rig()
        rig.conditions.soundsOn = false
        rig.center.play(.needle(.safe))
        rig.conditions.soundsOn = true
        rig.now += 0.5
        rig.center.play(.needle(.safe))
        XCTAssertEqual(rig.sounds.played, [.needleOK])
    }

    func testVerdictsDoNotPileUp() {
        let rig = Rig()
        rig.center.play(.needle(.safe))
        rig.now += 0.5
        rig.center.play(.needle(.critical))
        XCTAssertEqual(rig.sounds.played, [.needleOK])
        XCTAssertEqual(rig.haptics.played.count, 2)
        rig.now += 1.3
        rig.center.play(.needle(.critical))
        XCTAssertEqual(rig.sounds.played, [.needleOK, .needleStop])
    }

    func testVerdictsFeelDifferent() {
        let ok = Feedback.Moment.needle(.safe).haptic, caution = Feedback.Moment.needle(.caution).haptic, stop = Feedback.Moment.needle(.critical).haptic
        XCTAssertEqual(ok.filter(\.isTap).count, 1)
        XCTAssertEqual(caution.filter(\.isTap).count, 2)
        XCTAssertEqual(stop.filter(\.isTap).count, 2)
        func peak(_ e: [HapticEvent]) -> Float { e.map(\.intensity).max()! }
        func sharp(_ e: [HapticEvent]) -> Float { e.filter(\.isTap).map(\.sharpness).max()! }
        XCTAssertLessThan(peak(ok), peak(caution))
        XCTAssertLessThan(peak(caution), peak(stop))
        XCTAssertLessThan(sharp(stop), sharp(ok), "stop is low, not sharp")
        XCTAssertNotEqual(Feedback.Moment.needle(.safe).fallback, Feedback.Moment.needle(.critical).fallback)
        XCTAssertEqual(Set([FeedbackSound.needleOK, .needleCaution, .needleStop]).count, 3)
    }

    func testPatternsAreValidForCoreHaptics() throws {
        for moment in everyMoment where !moment.haptic.isEmpty {
            XCTAssertNoThrow(try CHHapticPattern(moment.haptic), "\(moment)")
            for event in moment.haptic {
                XCTAssertTrue((0...1).contains(event.intensity) && (0...1).contains(event.sharpness), "\(moment)")
                XCTAssertLessThanOrEqual(event.attack, event.length)
            }
        }
    }
}

@MainActor
final class FeedbackRuleTests: XCTestCase {
    func testTogglesAreReadFromDefaultsAndDefaultOn() {
        let name = "FeedbackTests"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        XCTAssertTrue(FeedbackConditions.current(defaults: defaults).hapticsOn)
        XCTAssertTrue(FeedbackConditions.current(defaults: defaults).soundsOn)
        defaults.set(false, forKey: "feedbackHaptics")
        XCTAssertFalse(FeedbackConditions.current(defaults: defaults).hapticsOn)
        XCTAssertTrue(FeedbackConditions.current(defaults: defaults).soundsOn)
        defaults.set(false, forKey: "feedbackSounds")
        XCTAssertFalse(FeedbackConditions.current(defaults: defaults).soundsOn)
        defaults.removePersistentDomain(forName: name)
    }

    func testTogglesSilenceOneSenseEach() {
        let rig = Rig()
        rig.conditions.hapticsOn = false
        rig.play(.addedToGarage)
        XCTAssertEqual(rig.sounds.played, [.addedToGarage])
        XCTAssertTrue(rig.haptics.played.isEmpty)
        rig.conditions = FeedbackConditions(soundsOn: false)
        rig.play(.addedToGarage)
        XCTAssertEqual(rig.sounds.played, [.addedToGarage])
        XCTAssertEqual(rig.haptics.played, [.addedToGarage])
        rig.conditions = FeedbackConditions(hapticsOn: false, soundsOn: false)
        rig.play(.addedToGarage)
        XCTAssertEqual(rig.sounds.played.count + rig.haptics.played.count, 2)
    }

    func testVoiceOverAndCallsKeepHapticsOnly() {
        for conditions in [FeedbackConditions(voiceOver: true), FeedbackConditions(inCall: true)] {
            let rig = Rig()
            rig.conditions = conditions
            everyMoment.forEach(rig.play)
            XCTAssertTrue(rig.sounds.played.isEmpty)
            XCTAssertEqual(rig.sounds.starts, 0)
            XCTAssertEqual(rig.haptics.played, everyMoment)
        }
    }

    func testBackgroundPlaysNothing() {
        let rig = Rig()
        rig.conditions.background = true
        rig.center.prepare()
        everyMoment.forEach(rig.play)
        XCTAssertEqual(rig.sounds.played.count + rig.haptics.played.count + rig.sounds.starts + rig.haptics.prepares, 0)
    }

    func testEnteringTheBackgroundStopsBothEngines() {
        let rig = Rig()
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertEqual([rig.haptics.stops, rig.sounds.stops], [1, 1])
    }

    func testPreviewsPlayOneSense() {
        let rig = Rig()
        rig.center.previewHaptics()
        XCTAssertEqual(rig.haptics.played, [.needle(.safe)])
        XCTAssertTrue(rig.sounds.played.isEmpty)
        rig.now += 1
        rig.center.previewSounds()
        XCTAssertEqual(rig.sounds.played, [.needleOK])
        XCTAssertEqual(rig.haptics.played.count, 1)
    }

    func testDetentsAreRateLimitedAndSilent() {
        let rig = Rig()
        for _ in 0..<100 { // One second of calls every 10 ms.
            rig.center.play(.detent)
            rig.now += 0.010
        }
        XCTAssertLessThanOrEqual(rig.haptics.played.count, 23)
        XCTAssertGreaterThanOrEqual(rig.haptics.played.count, 18)
        XCTAssertTrue(rig.sounds.played.isEmpty)
    }

    func testEveryMomentHasALimitAndLimitsAreSeparate() {
        for moment in everyMoment {
            var limiter = FeedbackLimiter()
            XCTAssertTrue(limiter.allows(moment, at: 10), "\(moment)")
            XCTAssertFalse(limiter.allows(moment, at: 10 + moment.spacing * 0.9), "\(moment)")
            XCTAssertTrue(limiter.allows(moment, at: 10 + moment.spacing * 1.01), "\(moment)")
        }
        var limiter = FeedbackLimiter()
        XCTAssertTrue(limiter.allows(.detent, at: 1))
        XCTAssertTrue(limiter.allows(.press, at: 1))
    }

    func testOverlapIsBounded() {
        var pool = VoicePool()
        XCTAssertEqual((0..<10).compactMap { _ in pool.claim(at: 0, for: 1) }, [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(pool.claim(at: 1.01, for: 1), 0)
    }

    // MARK: Sync

    func testSoundAndHapticLandWithin20MillisecondsOrTheSoundIsDropped() {
        for lead in stride(from: 0.002, through: 0.060, by: 0.002) {
            for latency in stride(from: 0.0, through: 0.300, by: 0.005) {
                guard let sync = FeedbackSync(lead: lead, outputLatency: latency) else {
                    XCTAssertGreaterThan(lead + latency, 0.064)
                    continue
                }
                XCTAssertLessThanOrEqual(abs(sync.soundDelay - sync.hapticDelay), 0.0201)
                XCTAssertLessThanOrEqual(sync.hapticDelay, 0.045)
            }
        }
        XCTAssertNil(FeedbackSync(lead: 0.011, outputLatency: 0.150), "Bluetooth")
    }

    func testReadySoundHoldsItsHapticToIt() {
        let rig = Rig()
        rig.play(.needle(.critical))
        XCTAssertEqual(rig.sounds.played, [.needleStop])
        XCTAssertEqual(rig.haptics.delays[0], 0.021, accuracy: 0.0001)
        rig.play(.press)
        XCTAssertEqual(rig.haptics.delays[1], 0)
    }

    func testRemoteRoutesAreHapticOnly() {
        for port in [AVAudioSession.Port.bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .carAudio, .airPlay] {
            XCTAssertFalse(FeedbackSession.suits([port]))
        }
        XCTAssertTrue(FeedbackSession.suits([.builtInSpeaker]))
        XCTAssertTrue(FeedbackSession.suits([.headphones]))
        let rig = Rig(.unavailable)
        rig.play(.addedToGarage)
        XCTAssertTrue(rig.sounds.played.isEmpty)
        XCTAssertEqual(rig.haptics.played, [.addedToGarage])
    }

    // MARK: Cold start

    private let ready = FeedbackAudioState.ready(FeedbackSync(lead: 0.011, outputLatency: 0.010)!)

    func testSilentMomentsAndPrepareNeverStartAudio() {
        let rig = Rig(.cold)
        rig.center.prepare()
        [Feedback.Moment.delete, .needle(.insufficientData)].forEach(rig.play)
        XCTAssertEqual(rig.sounds.starts, 0)
        XCTAssertEqual(rig.sounds.preloads, 1)
    }

    func testAFingerComingDownWakesAudioWithoutPlayingIt() {
        for moment in [Feedback.Moment.press, .row] {
            let rig = Rig(.cold)
            rig.play(moment)
            XCTAssertEqual(rig.sounds.starts, 1)
            rig.sounds.finish(ready)
            XCTAssertTrue(rig.sounds.played.isEmpty)
            let quiet = Rig(.cold)
            quiet.conditions.soundsOn = false
            quiet.play(moment)
            XCTAssertEqual(quiet.sounds.starts, 0)
        }
    }

    func testASleepingHapticEngineHoldsTheSoundToo() {
        let rig = Rig()
        rig.haptics.isReady = false
        rig.center.play(.needle(.critical))
        XCTAssertTrue(rig.sounds.played.isEmpty)
        rig.now += 0.06
        rig.haptics.finishWaking()
        XCTAssertEqual(rig.sounds.played, [.needleStop])
        XCTAssertEqual(rig.haptics.delays[0], 0.021, accuracy: 0.0001)
        let tick = Rig()
        tick.haptics.isReady = false
        tick.center.play(.detent)
        XCTAssertEqual(tick.haptics.played, [.detent])
        XCTAssertTrue(tick.sounds.played.isEmpty)
    }

    func testLateLightsKeepTheirPlaceInTheFlicker() {
        let pattern = Feedback.Moment.lightsOn.haptic
        XCTAssertEqual(pattern.filter(\.isTap).map(\.time), [0, 0.10, 0.27])
        let late = pattern.joined(late: 0.08).filter(\.isTap).map(\.time)
        XCTAssertEqual(late.count, 2)
        XCTAssertEqual(late[0], 0.02, accuracy: 0.0001)
        XCTAssertEqual(late[1], 0.19, accuracy: 0.0001)
        XCTAssertEqual(pattern.joined(late: 0.01), pattern)
        let opening = Feedback.Moment.opening.haptic
        XCTAssertEqual(opening.filter(\.isTap).map(\.time), [0.24, 0.30, 0.66], "Opening's beats")
        let single = Feedback.Moment.tab.haptic
        XCTAssertEqual(single.joined(late: 0.1), single)
    }

    func testATapNeverWaitsForAudio() {
        let rig = Rig(.cold)
        rig.center.play(.detent)
        XCTAssertEqual(rig.haptics.played, [.detent])
        XCTAssertEqual(rig.sounds.starts, 0)
    }

    func testAColdNeedleWaitsForItsSound() {
        let rig = Rig(.cold)
        rig.center.play(.needle(.safe))
        XCTAssertTrue(rig.haptics.played.isEmpty)
        rig.now += 0.08
        rig.sounds.finish(ready)
        XCTAssertEqual(rig.sounds.played, [.needleOK])
        XCTAssertEqual(rig.haptics.played, [.needle(.safe)])
    }

    func testAColdNeedleGivesUpOnASlowEngine() async throws {
        let rig = Rig(.cold)
        rig.center.play(.needle(.safe))
        try await Task.sleep(for: .seconds(0.5))
        XCTAssertEqual(rig.haptics.played, [.needle(.safe)])
        rig.sounds.finish(ready)
        XCTAssertTrue(rig.sounds.played.isEmpty, "late and out of step")
        XCTAssertEqual(rig.haptics.played.count, 1)
    }

    func testAFailedEngineStillGivesTheHaptic() {
        let rig = Rig(.cold)
        rig.center.play(.addedToGarage)
        rig.sounds.finish(.unavailable)
        XCTAssertEqual(rig.haptics.played, [.addedToGarage])
        XCTAssertTrue(rig.sounds.played.isEmpty)
    }

    func testTheOpeningIsJoinedPartWay() {
        let rig = Rig(.cold)
        rig.center.play(.opening)
        XCTAssertEqual(rig.haptics.played, [.opening])
        rig.now += 0.08
        rig.sounds.finish(ready)
        XCTAssertEqual(rig.sounds.played, [.opening])
        XCTAssertEqual(rig.sounds.offsets[0], 0.101, accuracy: 0.0001)
        let late = Rig(.cold)
        late.center.play(.opening)
        late.now += 0.4
        late.sounds.finish(ready)
        XCTAssertTrue(late.sounds.played.isEmpty, "the light is already up")
        XCTAssertEqual(late.haptics.played, [.opening])
    }
}

@MainActor
final class FeedbackSoundFileTests: XCTestCase {
    private struct Manifest: Decodable {
        struct Sound: Decodable { let file: String; let seconds: Double; let peak_dbfs: Double; let marks: [Double] }
        let origin: String, source: String, verified_by: String, verified_at: String
        let sounds: [Sound]
        func entry(_ take: String) -> Sound? { sounds.first { $0.file == take + ".caf" } }
    }

    private func manifest() throws -> Manifest {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "fb-sounds", withExtension: "json"))
        return try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: url))
    }

    /// Both sides, left then right.
    private func samples(_ url: URL) throws -> [[Float]] {
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.fileFormat.sampleRate, 48_000)
        XCTAssertEqual(file.fileFormat.channelCount, 2)
        let buffer = try XCTUnwrap(SoundEngine.read(url), url.lastPathComponent)
        return (0..<2).map { Array(UnsafeBufferPointer(start: buffer.floatChannelData![$0], count: Int(buffer.frameLength))) }
    }

    private var everyTake: [(sound: FeedbackSound, take: String, url: URL)] {
        FeedbackSound.allCases.flatMap { sound in zip(sound.takes, sound.urls).map { (sound, $0, $1) } }
    }

    private func db(_ value: Float) -> Float { 20 * log10(max(value, 1e-9)) }
    private func peak(_ x: some Sequence<Float>) -> Float { x.map(abs).max() ?? 0 }

    func testFilesMatchTheManifest() throws {
        let manifest = try manifest()
        XCTAssertEqual(manifest.source, "ios/ClearDrive/Tools/make_sounds.py")
        XCTAssertFalse(manifest.origin.isEmpty || manifest.verified_by.isEmpty || manifest.verified_at.isEmpty)
        XCTAssertEqual(Set(manifest.sounds.map(\.file)), Set(FeedbackSound.allCases.flatMap(\.takes).map { $0 + ".caf" }))
        XCTAssertEqual(everyTake.count, manifest.sounds.count)
        for (sound, take, url) in everyTake {
            let entry = try XCTUnwrap(manifest.entry(take)), x = try samples(url)
            XCTAssertEqual(sound.duration, entry.seconds, accuracy: 0.0001, take)
            XCTAssertEqual(Double(x[0].count) / 48_000, entry.seconds, accuracy: 0.0001, take)
            XCTAssertEqual(Double(db(max(peak(x[0]), peak(x[1])))), entry.peak_dbfs, accuracy: 0.1, take)
        }
    }

    func testOnlyTheSoundsTheAppPlaysAreInTheBundle() {
        let names = ["wav", "caf", "m4a"].flatMap { Bundle.main.urls(forResourcesWithExtension: $0, subdirectory: nil) ?? [] }
            .map { $0.deletingPathExtension().lastPathComponent }
        XCTAssertEqual(names.sorted(), FeedbackSound.allCases.flatMap(\.takes).sorted())
    }

    func testTotalSize() throws {
        let urls = everyTake.map(\.url) + [try XCTUnwrap(Bundle.main.url(forResource: "fb-sounds", withExtension: "json"))]
        let total = try urls.reduce(0) { try $0 + XCTUnwrap($1.resourceValues(forKeys: [.fileSizeKey]).fileSize) }
        XCTAssertLessThan(total, 2_000_000)
    }

    func testPeaksAndEdges() throws {
        for (_, name, url) in everyTake {
            for x in try samples(url) {
                let top = peak(x)
                XCTAssertLessThan(db(top), -6, name)
                XCTAssertGreaterThan(db(top), -30, name)
                XCTAssertEqual(x.first, 0, name)
                XCTAssertEqual(x.last, 0, name)
                // Opening: nothing in the first 0.1 ms above a tenth of the peak. Close: the last
                // 2 ms is inaudible. Between: no jump that would be a click.
                XCTAssertLessThan(peak(x.prefix(5)), top * 0.1, name)
                XCTAssertLessThan(db(peak(x.suffix(96))), -72, name)
                XCTAssertLessThan(peak(zip(x, x.dropFirst()).map { $1 - $0 }), top * 0.3, name)
                XCTAssertLessThan(abs(x.reduce(0, +) / Float(x.count)), 0.001, "\(name) has a DC offset")
            }
        }
    }

    func testStereoSurvivesOneSpeaker() throws {
        for (_, name, url) in everyTake {
            let x = try samples(url)
            func energy(_ v: some Sequence<Float>) -> Float { v.reduce(0) { $0 + $1 * $1 } }
            let both = energy(zip(x[0], x[1]).map { ($0 + $1) / 2 }) * 2, each = energy(x[0]) + energy(x[1])
            XCTAssertGreaterThan(10 * log10(both / each), -1.5, name)
            XCTAssertLessThan(both / each, 0.99, "\(name) is mono")
        }
    }

    func testTakesAreDifferentPerformances() throws {
        for sound in FeedbackSound.allCases where sound.urls.count == 2 {
            let a = try samples(sound.urls[0])[0], b = try samples(sound.urls[1])[0]
            let apart = zip(a, b).reduce(Float(0)) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
            XCTAssertGreaterThan(apart / a.reduce(0) { $0 + $1 * $1 }, 0.02, sound.rawValue)
        }
    }

    /// Every tap in a pattern has a note that starts with it, and the other way round.
    func testTapsLandOnTheNotes() throws {
        let manifest = try manifest()
        for moment in everyMoment {
            guard let sound = FeedbackSound.of(moment) else { continue }
            let taps = moment.haptic.filter(\.isTap).map(\.time)
            let played = moment == .stageDone ? FeedbackSound.stages : [sound]
            for (take, url) in played.flatMap({ zip($0.takes, $0.urls).map { ($0, $1) } }) {
                let marks = try XCTUnwrap(manifest.entry(take)).marks
                XCTAssertEqual(taps.count, marks.count, take)
                let x = try samples(url), step = 96
                let level = stride(from: 0, to: x[0].count - step, by: step).map { i in
                    (x[0][i..<i + step].reduce(0) { $0 + $1 * $1 } + x[1][i..<i + step].reduce(0) { $0 + $1 * $1 }).squareRoot()
                }
                for (tap, mark) in zip(taps, marks) {
                    XCTAssertEqual(tap, mark, accuracy: 0.020, take)
                    let at = Int((mark / 0.002).rounded())
                    let after = level[at..<min(at + 45, level.count)].max()!, before = level[max(at - 10, 0)..<at].max() ?? 0
                    XCTAssertGreaterThan(after, before * 1.15, "\(take) has no note at \(mark)")
                }
            }
        }
    }

    func testVerdictsGetLowerAndHeavier() throws {
        func crossings(_ x: [Float]) -> Double {
            Double(zip(x, x.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count) / Double(x.count)
        }
        func energy(_ x: [Float]) -> Float { x.reduce(0) { $0 + $1 * $1 } }
        let all = try [FeedbackSound.needleOK, .needleCaution, .needleStop].map { sound in
            let x = try samples(XCTUnwrap(sound.urls.first))
            return zip(x[0], x[1]).map { ($0 + $1) / 2 }
        }
        let low = all.map { crossings(Array($0[20_000..<40_000])) }
        XCTAssertGreaterThan(low[0], low[2])
        XCTAssertGreaterThan(low[1], low[2])
        XCTAssertLessThan(energy(all[0]), energy(all[2]))
        XCTAssertLessThan(energy(all[1]), energy(all[2]))
        XCTAssertLessThan(db(peak(all[2])), -9, "heavier, never alarming")
    }

    func testJoiningPartWayDoesNotClick() throws {
        let buffer = try XCTUnwrap(SoundEngine.read(XCTUnwrap(FeedbackSound.opening.urls.first)))
        let rest = try XCTUnwrap(SoundEngine.tail(of: buffer, from: 0.3))
        XCTAssertEqual(rest.frameLength, buffer.frameLength - 14_400)
        for channel in 0..<2 { XCTAssertEqual(rest.floatChannelData![channel][0], 0) }
        XCTAssertEqual(rest.floatChannelData![1][20_000], buffer.floatChannelData![1][34_400])
        XCTAssertNil(SoundEngine.tail(of: buffer, from: 5))
    }

    // MARK: The real engine

    func testPreloadLeavesTheSessionAlone() async throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.soloAmbient)
        let engine = SoundEngine()
        engine.preload()
        try await Task.sleep(for: .seconds(0.3))
        XCTAssertEqual(session.category, .soloAmbient)
        XCTAssertEqual(engine.state, .cold)
    }

    func testTheSessionIsAmbientAndMixes() throws {
        let session = AVAudioSession.sharedInstance()
        try FeedbackSession.configure(session)
        XCTAssertEqual(session.category, .ambient)
        XCTAssertTrue(session.categoryOptions.contains(.mixWithOthers))
    }

    func testTheEngineStartsAndStops() async throws {
        let engine = SoundEngine()
        let state = await withCheckedContinuation { done in engine.start { done.resume(returning: $0) } }
        XCTAssertNotEqual(state, .cold)
        print("FEEDBACK engine state \(state)")
        XCTAssertEqual(AVAudioSession.sharedInstance().category, .ambient)
        engine.stop()
        try await Task.sleep(for: .seconds(0.3))
        if case .ready = engine.state { XCTFail("still ready after stop") }
    }
}
