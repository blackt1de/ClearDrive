//
//  FeedbackPhrase.swift
//  ClearDrive
//
//  Which sound a moment makes, if any. A scan is one phrase: it starts, climbs a note at a time,
//  and the verdict resolves it. Moments outside a scan that borrow its haptics are only felt.
//

import Foundation

struct FeedbackPhrase {
    /// Long enough for a slow car and a slow answer, short enough that a scan given up on is forgotten.
    static let life: TimeInterval = 300
    /// A verdict rings. One that follows it sooner is felt and not heard.
    static let verdictSpacing: TimeInterval = 1.2

    /// Notes played since the scan began, or nil outside one.
    private var notes: Int?
    private var last: TimeInterval = 0
    private var lastVerdict = -TimeInterval.infinity

    /// Asked for muted moments too, so a phrase keeps its place.
    mutating func sound(for moment: Feedback.Moment, at now: TimeInterval, isHeard: Bool) -> FeedbackSound? {
        if notes != nil, now - last > Self.life { notes = nil }
        switch moment {
        case .scanStart:
            notes = 0
            last = now
            return .scanStart
        case .stageDone:
            guard let played = notes, played < FeedbackSound.stages.count else { return nil }
            notes = played + 1
            last = now
            return FeedbackSound.stages[played]
        case .scanFailed:
            defer { notes = nil }
            return notes == nil ? nil : .scanFailed
        case .needle:
            notes = nil
            guard let sound = FeedbackSound.of(moment), now - lastVerdict >= Self.verdictSpacing else { return nil }
            if isHeard { lastVerdict = now }
            return sound
        default:
            return FeedbackSound.of(moment)
        }
    }
}
