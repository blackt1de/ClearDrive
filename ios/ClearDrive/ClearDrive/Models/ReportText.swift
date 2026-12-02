//
//  ReportText.swift
//  ClearDrive
//
//  Turns a raw report section into uniform blocks. The server mixes "1." and "-"
//  bullets; only those line-start markers (and paired ** emphasis) are removed.
//  Every other character is shown as sent.
//

import Foundation

enum ReportText {
    enum Block: Equatable {
        case paragraph(String)
        case item(String)
        case pair(label: String, value: String)

        var text: String {
            switch self {
            case .paragraph(let text), .item(let text): return text
            case .pair(let label, let value): return "\(label): \(value)"
            }
        }
    }

    /// `pairs` also splits short "Label: value" lines, for cost breakdowns.
    static func parse(_ raw: String?, pairs: Bool = false) -> [Block] {
        guard let raw else { return [] }

        var blocks: [(text: String, isItem: Bool)] = []
        var open = false   // the last block can still take continuation lines

        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                open = false
            } else if let item = strippingMarker(trimmed) {
                blocks.append((item, true))
                open = true
            } else if open, let last = blocks.indices.last,
                      !(pairs && splitPair(trimmed) != nil) {
                blocks[last].text += " " + trimmed
            } else {
                blocks.append((trimmed, false))
                open = true
            }
        }

        return blocks.map { block in
            let text = removingPairedEmphasis(block.text)
            if pairs, let pair = splitPair(text) {
                return .pair(label: pair.label, value: pair.value)
            }
            return block.isItem ? .item(text) : .paragraph(text)
        }
    }

    /// Splits a long paragraph after the first sentences, so a screen can open with the
    /// plain start and keep the rest one tap away. Lead, a space, then rest is the text as sent.
    static func lead(of text: String, minimum: Int = 90, minimumRest: Int = 60) -> (lead: String, rest: String)? {
        for match in text.matches(of: /[.!?](\s+)(?=[A-Z])/) {
            let lead = text[..<match.1.startIndex]
            guard lead.count >= minimum else { continue }
            let rest = text[match.1.endIndex...]
            return rest.count >= minimumRest ? (String(lead), String(rest)) : nil
        }
        return nil
    }

    /// "1. x", "2) x", "- x", "• x". The space is required, so "1.5L" and "-5" are text.
    static func strippingMarker(_ line: String) -> String? {
        guard let match = line.firstMatch(of: /^(?:\d{1,2}[.)]|[-–—•*])\s+/) else { return nil }
        let rest = String(line[match.range.upperBound...])
        return rest.isEmpty ? nil : rest
    }

    private static func splitPair(_ line: String) -> (label: String, value: String)? {
        guard let match = line.firstMatch(of: /^([A-Za-z][A-Za-z \/]{1,30}):\s+(\S.*)$/) else { return nil }
        return (String(match.1), String(match.2))
    }

    private static func removingPairedEmphasis(_ text: String) -> String {
        let parts = text.components(separatedBy: "**")
        return parts.count > 1 && parts.count % 2 == 1 ? parts.joined() : text
    }
}
