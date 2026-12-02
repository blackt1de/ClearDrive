//
//  VINScanModel.swift
//  ClearDrive
//
//  What the VIN screen knows: the way it is being entered, what was found, and what the person
//  has confirmed. It returns a VIN and nothing else. Looking the VIN up stays with the app's own
//  decoding code.
//

import Foundation
import Observation

/// What the screen hands back: the VIN, and whether its check digit was verified.
nonisolated struct ScannedVIN: Equatable, Sendable {
    let vin: String
    let checkDigit: VINRules.CheckDigitState
}

enum VINWay: String, CaseIterable, Identifiable {
    case camera, photo, typed
    var id: String { rawValue }

    var title: String {
        switch self {
        case .camera: "Camera"
        case .photo: "Photo"
        case .typed: "Type it"
        }
    }
}

@MainActor
@Observable
final class VINScanModel {
    // Swift's isolated deinit aborts in the iOS 26.2 runtime (TaskLocal::StopLookupScope).
    nonisolated deinit {}

    var way: VINWay = .camera
    /// What the person has typed.
    var typed = ""
    /// The best reading from the camera or a photo, as read. Never edited by the model.
    private(set) var found: VINCandidate?
    /// A plain sentence about the last attempt, when it found nothing.
    private(set) var notice: String?
    private(set) var isReading = false
    /// The person said to use a VIN whose check digit failed.
    private(set) var acceptsMismatch = false

    @ObservationIgnored private var lastSeen: String?

    init() {}

    // MARK: What is on screen

    /// The text being judged: what was found, or what is typed.
    var current: (text: String, status: VINRules.Status)? {
        switch way {
        case .typed:
            return VINRules.judge(typed)
        case .camera, .photo:
            guard let found else { return nil }
            return (found.text, found.status)
        }
    }

    /// True when "Use this VIN" can be pressed.
    var canUse: Bool {
        guard let current else { return false }
        if current.status.isAccepted { return true }
        if case .checkDigitMismatch = current.status { return acceptsMismatch }
        return false
    }

    /// The VIN to hand back, or nil when it cannot be used yet.
    var result: ScannedVIN? {
        guard canUse, let current else { return nil }
        switch current.status {
        case .accepted(let state): return ScannedVIN(vin: current.text, checkDigit: state)
        case .checkDigitMismatch: return ScannedVIN(vin: current.text, checkDigit: .mismatchAcceptedByPerson)
        default: return nil
        }
    }

    // MARK: Reading

    /// Lines from a live frame. The reading is held back until two frames in a row agree, so a
    /// passing blur does not flash a wrong VIN.
    func ingestFrame(_ lines: [String]) {
        guard way == .camera else { return }
        guard let best = VINFinder.candidates(in: lines).first, best.rank >= 1 else { return }
        if best.text == found?.text { return }
        if best.text == lastSeen {
            present(best)
        } else {
            lastSeen = best.text
        }
    }

    /// Lines from one still picture.
    func ingestPhoto(_ lines: [String]) {
        isReading = false
        let candidates = VINFinder.candidates(in: lines)
        if let best = candidates.first {
            notice = nil
            present(best)
        } else {
            found = nil
            notice = "No VIN found in that picture. Try a sharper, closer photo of the VIN, or type it."
        }
    }

    func startReadingPhoto() {
        isReading = true
        notice = nil
    }

    func couldNotReadPhoto() {
        isReading = false
        found = nil
        notice = "That picture could not be opened. Try another, or type the VIN."
    }

    private func present(_ candidate: VINCandidate) {
        found = candidate
        acceptsMismatch = false
        notice = nil
    }

    // MARK: Choices the person makes

    /// Changes one character, only because the person asked to.
    func apply(index: Int, to character: Character) {
        switch way {
        case .typed:
            typed = VINRules.replacing(VINRules.normalize(typed), at: index, with: character)
        case .camera, .photo:
            guard let found else { return }
            let changed = VINRules.replacing(found.text, at: index, with: character)
            let judged = VINRules.judge(changed)
            self.found = VINCandidate(text: judged.text, status: judged.status)
            acceptsMismatch = false
        }
    }

    func useAnywayAfterMismatch() { acceptsMismatch = true }

    /// Starts over, keeping the way of entering.
    func clear() {
        found = nil
        notice = nil
        typed = ""
        acceptsMismatch = false
        lastSeen = nil
    }

    func choose(_ way: VINWay) {
        self.way = way
        notice = nil
    }
}
