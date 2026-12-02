//
//  FeatureFixtures.swift
//  ClearDriveTests
//
//  SYNTHETIC test data for the recalls and report features. Nothing here describes a real
//  vehicle, code, recall or repair. Every string says so.
//

import Foundation
@testable import ClearDrive

enum FeatureFixtures {
    static let synthetic = "SYNTHETIC TEST TEXT"

    static var vehicle: VehicleInfo {
        VehicleInfo(vin: "SYNTHVIN000000001", year: "1999", make: "Synthmake", model: "Samplemodel",
                    trim: "Test Trim", engine: "Synthetic 0.0L test engine")
    }

    /// A scan whose every field is fake text, marked synthetic.
    static func scan(vin: Bool = true, rating: SafetyRating = .caution, withCodes: Bool = true,
                     long: Int = 0) -> ScanResult {
        var v = vehicle
        if !vin { v.vin = nil }
        var r = ScanResult(
            vehicle: v,
            codes: withCodes ? [
                DTCCode(code: "P9990", description: "SYNTHETIC code description one", severity: "CAUTION"),
                DTCCode(code: "P9991", description: "SYNTHETIC code description two", severity: nil),
            ] : [],
            safetyRating: rating,
            timestamp: Date(timeIntervalSince1970: 1_800_000_000))
        r.isSynthetic = true
        let filler = long > 0 ? "\n" + (1...long).map { "Line \($0): \(synthetic) filler sentence to make this section run long." }.joined(separator: "\n") : ""
        r.dontPanic = "\(synthetic): what is happening, first paragraph.\n\nSecond paragraph with a \"quoted\" word, an apostrophe\u{2019}s and 100% symbols." + filler
        r.likelyCauses = "1. \(synthetic) cause one\n2. \(synthetic) cause two" + filler
        r.symptoms = "\(synthetic): symptoms text."
        r.ifIgnored = "\(synthetic): if ignored text."
        r.quickChecks = "- \(synthetic) quick check A\n- \(synthetic) quick check B"
        r.diyFix = "\(synthetic): do it yourself text."
        r.urgency = "\(synthetic): when to see a mechanic."
        r.repairCost = "Parts: $1 (synthetic)\nLabor: $2 (synthetic)\nTotal: $3 (synthetic)"
        r.serviceRecommendations = "\(synthetic): service notes."
        r.knownIssues = nil
        r.ownerReports = "   "
        r.safetyMeaning = "\(synthetic): what the verdict means."
        r.recommendedChecks = ["SYNTHETIC check before parts"]
        r.notAssessed = [NotAssessedItem(rule: "synthetic_rule", reason: "SYNTHETIC reason a reading was not taken.", missing: ["synthetic_pid"])]
        r.capabilityLimitations = ["SYNTHETIC limit: this fake car cannot report something."]
        r.rpm = 800
        r.mileage = 123_456
        r.dataSources = ["SYNTHETIC source"]
        return r
    }

    static func recall(_ n: Int) -> RecallRecord {
        RecallRecord(campaign: "SYNTH-\(n)", component: "SYNTHETIC COMPONENT \(n)",
                     summary: "SYNTHETIC recall summary \(n). Not a real recall.",
                     consequence: "SYNTHETIC consequence \(n).", remedy: "SYNTHETIC remedy \(n).",
                     reportDate: "01/01/2000", manufacturer: "Synthmake")
    }

    static func snapshot(_ count: Int, at date: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> RecallsSnapshot {
        RecallsSnapshot(make: "Synthmake", model: "Samplemodel", year: "1999",
                        source: "NHTSA recalls by vehicle (api.nhtsa.gov), SYNTHETIC fixture",
                        retrievedAt: date, records: count == 0 ? [] : (1...count).map(recall))
    }
}
