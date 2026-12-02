//
//  ResultPage.swift
//  ClearDrive
//
//  The parts of a report, which of them a scan has something for, and the line each answers
//  with. At most four stand on the results screen as rows; the rest are together on one page.
//  A row's line is the report's own words or a count of what is stored; a row never adds a
//  finding.
//

import Foundation

enum ResultPage: String, Hashable, CaseIterable, Identifiable {
    case cost, ifIgnored, symptoms, quickChecks, diy, codes, why, gaps, checked, lastScan, service, car, mechanic, ask
    /// Every part that has no row of its own, on one page.
    case more

    var id: Self { self }

    func title(_ result: ScanResult) -> String {
        switch self {
        case .cost: "Estimated cost"
        case .ifIgnored: "If you ignore it"
        case .symptoms: "What you might notice"
        case .quickChecks: "Quick checks"
        case .diy: "Doing it yourself"
        case .codes: "Codes found"
        case .why: result.safetyRating == .insufficientData ? "What the scan saw" : "Why we think so"
        case .gaps: result.safetyRating == .insufficientData ? "What was missing" : "What could not be checked"
        case .checked: "What was checked"
        case .lastScan: "Since your last scan"
        case .service: "Service"
        case .car: "About this car"
        case .mechanic: "Show my mechanic"
        case .ask: "Ask a question"
        case .more: "More from this scan"
        }
    }

    /// A few words for the part, where the parts are listed together.
    var shortName: String {
        switch self {
        case .cost: "cost"
        case .ifIgnored: "what happens if ignored"
        case .symptoms: "symptoms"
        case .quickChecks: "quick checks"
        case .diy: "doing it yourself"
        case .codes: "codes"
        case .why: "the evidence"
        case .gaps: "what was not checked"
        case .checked: "readings"
        case .lastScan: "your last scan"
        case .service: "service"
        case .car: "your car"
        case .mechanic: "a note for your mechanic"
        case .ask, .more: ""
        }
    }

    /// How a row answers a touch: the evidence and the rest are pages, two are sheets, and
    /// every other part is short enough to open where it stands.
    enum Opening { case inPlace, page, sheet }

    var opening: Opening {
        switch self {
        case .why, .more: .page
        case .mechanic, .ask: .sheet
        default: .inPlace
        }
    }

    /// The row's line is the start of what opens under it, so it steps aside when that is shown.
    func previewIsExcerpt(_ result: ScanResult) -> Bool {
        switch self {
        // A price's row keeps its label; with no price its line is the first of the text.
        case .cost: Estimate.headline(ReportText.parse(result.repairCost, pairs: true)) == nil
        case .checked, .lastScan, .car: false
        default: true
        }
    }

    /// The line under a row's title.
    func preview(_ result: ScanResult, previous: ScanResult?) -> String? {
        func first(_ text: String?) -> String? { ReportText.parse(text).first?.text }
        switch self {
        case .cost:
            let blocks = ReportText.parse(result.repairCost, pairs: true)
            return Estimate.headline(blocks)?.label ?? blocks.first?.text
        case .ifIgnored: return first(result.ifIgnored)
        case .symptoms: return first(result.symptoms)
        case .quickChecks: return result.distinctQuickChecks.first?.text
        case .diy: return first(result.diyFix)
        case .codes: return result.codes.map(\.code).joined(separator: ", ")
        case .why:
            // The first cause is already under the verdict.
            return result.differential.dropFirst().first?.conclusion
                ?? result.differential.first?.evidence.first?.restatement
                ?? (result.safetyRating == .insufficientData ? result.plainSummary.first?.text : nil)
                ?? first(result.remainingCauses)
                ?? result.safetyMeaning
        case .gaps: return result.notAssessed.first?.reason ?? result.capabilityLimitations.first
        case .checked:
            // "0 of 4" reads as a result. With nothing read the row says so on its page instead.
            let count = result.readingCount
            return count.have == 0 ? nil : "\(count.have) of \(count.of) readings reported"
        case .lastScan: return previous.map { ScanComparison(then: $0, now: result).line }
        case .service: return first(result.serviceRecommendations)
        case .car: return [result.engine ?? result.vehicle.engine, result.drive ?? result.vehicle.driveType]
            .compactMap { $0 }.filter { !$0.isEmpty && $0 != "--" }.first
        case .mechanic, .ask, .more: return nil
        }
    }

    /// The answer at the end of a row.
    func value(_ result: ScanResult) -> String? {
        guard self == .cost, let line = Estimate.headline(ReportText.parse(result.repairCost, pairs: true)) else { return nil }
        return Estimate.split(line.value).price.trimmingCharacters(in: .whitespaces)
    }
}

extension ScanResult {
    /// What stands under the verdict as the main button.
    enum MainAction { case mechanic, scanAgain }

    func mainAction(canScanAgain: Bool) -> MainAction? {
        switch safetyRating {
        case .critical, .caution: .mechanic
        case .insufficientData: canScanAgain ? .scanAgain : .mechanic
        case .safe: nil
        }
    }

    /// The rows, in reading order. Every part of the report has exactly one.
    func pages(previous: ScanResult?, canScanAgain: Bool) -> [ResultPage] {
        func has(_ text: String?) -> Bool { !ReportText.parse(text).isEmpty }
        var pages: [ResultPage] = []
        func add(_ page: ResultPage, if isThere: Bool = true) { if isThere { pages.append(page) } }

        switch safetyRating {
        case .insufficientData:
            // With no verdict, what is missing is the answer.
            add(.gaps, if: hasGaps)
            add(.codes, if: !codes.isEmpty)
        case .safe:
            add(.lastScan, if: previous != nil)
            add(.checked)
            add(.gaps, if: hasGaps)
        case .caution, .critical: break
        }
        add(.cost, if: has(repairCost))
        add(.ifIgnored, if: has(ifIgnored))
        add(.why, if: hasEvidence)
        add(.symptoms, if: has(symptoms))
        add(.quickChecks, if: !distinctQuickChecks.isEmpty)
        add(.diy, if: has(diyFix))
        if safetyRating != .insufficientData { add(.codes, if: !codes.isEmpty) }
        if safetyRating != .safe {
            add(.lastScan, if: previous != nil)
            add(.checked)
            if safetyRating != .insufficientData { add(.gaps, if: hasGaps) }
        }
        add(.service, if: serviceLeads && has(serviceRecommendations))
        add(.mechanic, if: mainAction(canScanAgain: canScanAgain) != .mechanic)
        add(.car)
        add(.ask)
        return pages
    }

    static let mostRows = 4

    /// The parts that change what the owner does next, most useful first for this verdict.
    private var leading: [ResultPage] {
        switch safetyRating {
        case .critical, .caution: [.cost, .ifIgnored, .why, .codes, .symptoms]
        case .safe: [.lastScan, .checked, .gaps, .service, .why]
        case .insufficientData: [.gaps, .codes, .mechanic, .why]
        }
    }

    /// The rows on the results screen: at most four, each with its answer, the last one the
    /// way to ask. A part with nothing to say on its row is left for the page of the rest.
    func rows(previous: ScanResult?, canScanAgain: Bool) -> [ResultPage] {
        let all = pages(previous: previous, canScanAgain: canScanAgain)
        let answers = leading.filter { page in
            all.contains(page) && !(page == .checked && readingCount.have == 0)
        }
        return Array(answers.prefix(Self.mostRows - 1)) + [.ask]
    }

    /// Everything else, in reading order, for the one page that holds it.
    func rest(previous: ScanResult?, canScanAgain: Bool) -> [ResultPage] {
        let shown = rows(previous: previous, canScanAgain: canScanAgain)
        return pages(previous: previous, canScanAgain: canScanAgain).filter { !shown.contains($0) }
    }

    /// What the page of the rest holds, as its row's line.
    func restLine(previous: ScanResult?, canScanAgain: Bool) -> String? {
        let names = rest(previous: previous, canScanAgain: canScanAgain).map(\.shortName).filter { !$0.isEmpty }
        guard let first = names.first else { return nil }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + names.dropFirst()).joined(separator: ", ")
    }
}

/// Two stored scans of one vehicle, side by side. Counts and codes only.
struct ScanComparison {
    let then: ScanResult
    let now: ScanResult

    /// The newest stored scan of the same vehicle before this one, read the same way. A test
    /// scenario is never set against a real scan.
    static func previous(to result: ScanResult, in history: [ScanResult]) -> ScanResult? {
        history
            .filter {
                $0.id != result.id && $0.timestamp < result.timestamp
                    && $0.isSynthetic == result.isSynthetic && $0.obdSource == result.obdSource
                    && $0.vehicle.isSameCar(as: result.vehicle)
            }
            .max { $0.timestamp < $1.timestamp }
    }

    var line: String {
        let before = then.codes.count, after = now.codes.count
        // A scan that could not look says nothing about the codes it lacks.
        let sawThen = ScanPair.couldLook(then), sawNow = ScanPair.couldLook(now)
        if before == 0, after == 0 { return sawThen && sawNow ? "No codes then or now" : "No codes reported, and one scan could not tell" }
        let earlier = before == 0 ? (sawThen ? "No codes" : "Codes unavailable") : before == 1 ? "1 code" : "\(before) codes"
        return "\(earlier) then, \(after == 0 ? (sawNow ? "none" : "unavailable") : "\(after)") now"
    }

    /// Codes in both scans, only the earlier one, and only this one.
    var stillStored: [String] { now.codes.map(\.code).filter(Set(then.codes.map(\.code)).contains) }
    var noLongerStored: [String] { !ScanPair.couldLook(now) ? [] : then.codes.map(\.code).filter { !now.codes.map(\.code).contains($0) } }
    var newlyStored: [String] { !ScanPair.couldLook(then) ? [] : now.codes.map(\.code).filter { !then.codes.map(\.code).contains($0) } }
}

extension VehicleInfo {
    /// By VIN when both have one, otherwise the four parts a saved vehicle is known by.
    func isSameCar(as other: VehicleInfo) -> Bool {
        isSameVehicle(as: other)
    }
}

extension Array where Element == SavedVehicle {
    /// The saved vehicle a scan belongs to.
    func vehicle(of result: ScanResult) -> SavedVehicle? {
        first { $0.lastScanResult?.id == result.id } ?? owner(of: result.vehicle)
    }
}
