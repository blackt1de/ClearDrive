//
//  SafetyVerdict.swift
//  ClearDrive
//

import SwiftUI

/// The server's safety verdict. Raw values are persisted in saved scans, so the
/// three original cases keep theirs.
enum SafetyRating: String, CaseIterable, Codable {
    case safe
    case caution
    case critical
    case insufficientData = "insufficient_data"

    /// The server sends "UNKNOWN" when it could not measure enough to judge.
    /// Anything unrecognised is treated the same way: an unassessed vehicle must
    /// never be presented as safe.
    init(from string: String) {
        switch string.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "SAFE", "GREEN", "OK":
            self = .safe
        case "CAUTION", "YELLOW", "WARNING":
            self = .caution
        case "CRITICAL", "RED", "STOP", "DANGER", "STOP DRIVING":
            self = .critical
        default:
            self = .insufficientData
        }
    }

    /// A saved value this build does not know also decodes as not enough data,
    /// rather than losing the scan.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = SafetyRating(rawValue: raw) ?? SafetyRating(from: raw)
    }

    /// Value sent in follow-up context. Unchanged for the original three.
    var apiValue: String {
        self == .insufficientData ? "UNKNOWN" : rawValue
    }

    var title: String {
        switch self {
        case .safe: return "OK to drive"
        case .caution: return "Caution"
        case .critical: return "Stop driving"
        case .insufficientData: return "Not enough data"
        }
    }

    var icon: String {
        switch self {
        case .safe: return "checkmark.circle.fill"
        case .caution: return "exclamationmark.triangle.fill"
        case .critical: return "xmark.octagon.fill"
        case .insufficientData: return "questionmark.circle.fill"
        }
    }
}
