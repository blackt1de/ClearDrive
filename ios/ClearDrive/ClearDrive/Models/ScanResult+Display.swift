//
//  ScanResult+Display.swift
//  ClearDrive
//
//  Read-only helpers for showing a scan. A missing value is "Unavailable", never a default.
//

import Foundation

enum Reading {
    static let unavailable = "Unavailable"

    static func text(_ value: String?) -> String {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty, value != "--" else { return unavailable }
        return value
    }

    static func text<T>(_ value: T?, _ format: (T) -> String) -> String {
        value.map(format) ?? unavailable
    }
}

extension ScanResult {
    func definition(for code: DTCCode) -> CodeDefinition? {
        codeDefinitions.first { $0.code == code.code }
    }

    func codeDescription(_ code: DTCCode) -> String {
        if let text = definition(for: code)?.description, !text.isEmpty { return text }
        return code.description.isEmpty ? "No definition available" : code.description
    }

    /// Powertrain is separate from fuel. Nil for an ordinary combustion vehicle.
    var powertrain: String? {
        if isElectric { return "Electric" }
        return isHybrid ? "Hybrid" : nil
    }

    var induction: String? {
        switch (isTurbo, isSupercharged) {
        case (true, true): return "Turbocharged and supercharged"
        case (true, false): return "Turbocharged"
        case (false, true): return "Supercharged"
        case (false, false): return nil
        }
    }

    /// Quick checks, unless they only repeat the recommended checks.
    var distinctQuickChecks: [ReportText.Block] {
        let blocks = ReportText.parse(quickChecks)
        func key(_ text: String) -> String {
            text.trimmingCharacters(in: CharacterSet(charactersIn: " .")).lowercased()
        }
        let known = Set(recommendedChecks.map(key))
        return !blocks.isEmpty && blocks.allSatisfy { known.contains(key($0.text)) } ? [] : blocks
    }

    // MARK: The verdict

    static let noVerdictNote = "The scan could not measure enough to judge."
    static let notAllClearNote = "This is not an all-clear."

    /// The shortest honest answer the server gave: its leading cause when it has one,
    /// otherwise its explanation. The rest is on the evidence page.
    var plainSummary: [ReportText.Block] {
        if let cause = differential.first { return [.paragraph(cause.conclusion)] }
        let explanation = ReportText.parse(dontPanic)
        if !explanation.isEmpty { return explanation }
        return ReportText.parse(likelyCauses)
    }

    /// The plain answer is short enough to stand under the verdict in full.
    var summaryIsWhole: Bool {
        let blocks = plainSummary
        return blocks.count == 1 && blocks[0].text.count <= 160
    }

    /// The next step is too long to show whole under the verdict; it opens in place.
    var nextStepIsLong: Bool { ReportText.parse(urgency).map(\.text.count).reduce(0, +) > 140 }

    /// The verdict as one spoken element.
    var spokenVerdict: String {
        var parts = ["Verdict: \(safetyRating.title)"]
        if let safetyMeaning, !safetyMeaning.isEmpty { parts.append(safetyMeaning) }
        if safetyRating == .insufficientData { parts.append(Self.noVerdictNote) }
        parts.append(vehicle.displayName)
        return parts.joined(separator: ". ")
    }

    /// Nothing was found, so service is its own page instead of a note about the car.
    var serviceLeads: Bool { codes.isEmpty && differential.isEmpty }

    /// The explanation, when the verdict did not already show all of it.
    var remainingExplanation: String? {
        let blocks = ReportText.parse(dontPanic)
        guard !blocks.isEmpty else { return nil }
        return plainSummary == blocks && summaryIsWhole && safetyRating != .insufficientData ? nil : dontPanic
    }

    /// The causes section, when the verdict did not already show all of it.
    var remainingCauses: String? {
        let blocks = ReportText.parse(likelyCauses)
        guard !blocks.isEmpty else { return nil }
        return plainSummary == blocks && summaryIsWhole && safetyRating != .insufficientData ? nil : likelyCauses
    }

    /// A cause's checks that the mechanic's list does not already carry.
    func ownChecks(of cause: DiagnosticCause) -> [String] {
        cause.nextChecks.filter { !recommendedChecks.contains($0) }
    }

    /// There is something to read on the evidence page.
    var hasEvidence: Bool {
        !(safetyMeaning ?? "").isEmpty || !differential.isEmpty || !codeStatus.isEmpty || !notAssessed.isEmpty
            || remainingCauses != nil || remainingExplanation != nil
    }

    var hasGaps: Bool { !notAssessed.isEmpty || !capabilityLimitations.isEmpty }

    /// Readings the scan can hold, and how many it has.
    var readingCount: (have: Int, of: Int) {
        let all = [rpm, speed, coolantTemp, mileage]
        return (all.compactMap { $0 }.count, all.count)
    }

    /// Plain text to share with a mechanic.
    var mechanicNote: String {
        var lines = [vehicle.displayName]
        if let mileage { lines.append("Mileage: \(mileage.formatted()) mi") }
        lines.append("Scanned \(timestamp.formatted(date: .abbreviated, time: .shortened)) with ClearDrive")
        if isSynthetic { lines.append("TEST SCENARIO: synthetic data, not a real vehicle") }
        lines += ["", "Codes"]
        lines += codes.isEmpty ? [ScanPair.couldLook(self) ? "No codes stored" : "No codes were reported. This scan could not confirm there are none."] : codes.map { "\($0.code): \(codeDescription($0))" }
        if !differential.isEmpty {
            lines += ["", "What the readings point to"]
            for cause in differential {
                lines.append("- \(cause.conclusion) (\(cause.confidence) confidence)")
                lines += cause.evidence.map { "  Evidence: \($0.restatement)" }
            }
        }
        if !recommendedChecks.isEmpty {
            lines += ["", "Please check before replacing parts"] + recommendedChecks.map { "- \($0)" }
        }
        if hasGaps {
            lines += ["", "Not checked"] + notAssessed.map { "- \($0.reason)" } + capabilityLimitations.map { "- \($0)" }
        }
        return lines.joined(separator: "\n")
    }
}
