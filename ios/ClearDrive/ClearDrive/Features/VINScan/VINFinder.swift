//
//  VINFinder.swift
//  ClearDrive
//
//  Picks VIN-shaped text out of what the reader saw. Pure text in, candidates out, so it can be
//  tested without a camera. It never edits a character of what was read.
//

import Foundation

nonisolated struct VINCandidate: Identifiable, Equatable, Sendable {
    let text: String
    let status: VINRules.Status

    var id: String { text }

    /// How much to trust it, for putting the likeliest first.
    var rank: Int {
        switch status {
        case .accepted(.verified): 3
        case .accepted: 2
        case .checkDigitMismatch, .badCharacters: 1
        default: 0
        }
    }
}

nonisolated enum VINFinder {
    /// Candidates from lines of recognized text. Every alternative the reader offered for a line can
    /// be passed as a line of its own: a reading whose check digit works is ranked first.
    static func candidates(in lines: [String]) -> [VINCandidate] {
        let cleaned = lines.map(clean).filter { !$0.isEmpty }
        var sources = cleaned
        // A VIN printed on two lines.
        for index in cleaned.indices.dropLast() {
            let a = cleaned[index], b = cleaned[index + 1]
            if a.count >= 4, b.count >= 4, a.count + b.count >= VINRules.length, a.count + b.count <= 24 {
                sources.append(a + b)
            }
        }

        var seen = Set<String>()
        var found: [VINCandidate] = []
        func add(_ text: String, windowOnly: Bool) {
            guard text.count == VINRules.length, seen.insert(text).inserted else { return }
            let judged = VINRules.judge(text)
            // A 17-character window cut from a longer line is only believed when its check digit works.
            if windowOnly, judged.status != .accepted(.verified) { seen.remove(text); return }
            found.append(VINCandidate(text: text, status: judged.status))
        }

        for source in sources {
            if source.count == VINRules.length {
                add(source, windowOnly: false)
            } else if source.count > VINRules.length, source.count <= 48 {
                // A label in front ("VIN" cannot start a real VIN: there is no I at position 2 in practice,
                // and a VIN never contains I at all).
                if source.hasPrefix("VIN"), source.count - 3 == VINRules.length { add(String(source.dropFirst(3)), windowOnly: false) }
                let characters = Array(source)
                for start in 0...(characters.count - VINRules.length) {
                    add(String(characters[start..<(start + VINRules.length)]), windowOnly: true)
                }
            }
        }
        return found.enumerated()
            .sorted { ($0.element.rank, -$0.offset) > ($1.element.rank, -$1.offset) }
            .map(\.element)
    }

    /// Capitals and digits only: the reader's stray dots, colons and bars are dropped.
    static func clean(_ line: String) -> String {
        String(line.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) })
    }
}
