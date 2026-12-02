//
//  ScanPair.swift
//  ClearDrive
//
//  Two stored scans of one car, side by side: what each recorded, and nothing concluded from
//  the difference. A code a later scan does not have is "not found this time", never "fixed".
//  A scan that could not look says nothing about a code. Scans that would not mean anything
//  together are refused, in words.
//

import Foundation

struct ScanPair {
    enum Refusal: Error, Equatable, CaseIterable {
        case sameScan, sample, testAndReal, differentCars, differentSources, sourceMissing

        var title: String { "These can't be compared" }

        /// Why, in plain words.
        var reason: String {
            switch self {
            case .sameScan: "This is the same scan twice. Choose two different ones."
            case .sample: "The sample car's data is made up, so there is nothing real to compare it with."
            case .testAndReal: "One of these is test data and the other is a real scan."
            case .differentCars: "These scans are of two different cars."
            case .differentSources: "These scans were read in different ways, so a difference between them may not be the car's."
            case .sourceMissing: "One of these scans did not record where its readings came from."
            }
        }
    }

    enum CodeState: Equatable {
        /// Only in the later scan, and in no earlier scan of this car that could look.
        case firstFound
        /// Only in the later scan of the two, and in an earlier scan before them.
        case foundAgain(Date)
        case stillThere
        case notFoundThisTime
        /// In the earlier one; the later one could not measure enough to say.
        case couldNotTellNow
        /// In the later one; the earlier one could not measure enough to say.
        case couldNotTellThen

        var words: String {
            switch self {
            case .firstFound: "First found"
            case .foundAgain: "Found again"
            case .stillThere: "Still there"
            case .notFoundThisTime: "Not found this time"
            case .couldNotTellNow: "Unavailable this time"
            case .couldNotTellThen: "Found this time. Unavailable before"
            }
        }
    }

    struct CodeLine: Equatable, Identifiable {
        let code: String
        let meaning: String
        let state: CodeState
        var id: String { code }
    }

    struct ReadingLine: Equatable, Identifiable {
        let name: String
        let then: String
        let now: String
        var id: String { name }
    }

    let then: ScanResult
    let now: ScanResult
    /// Test data, for both.
    let isTest: Bool
    let codes: [CodeLine]
    /// The person cleared the car's codes between the two.
    let clearedOn: Date?

    /// In either order. `history` is everything stored, to tell "first found" from "found again";
    /// `clears` are the times the person cleared the codes.
    static func make(_ a: ScanResult, _ b: ScanResult, history: [ScanResult] = [], clears: [Date] = []) -> Result<ScanPair, Refusal> {
        if let refusal = refusal(a, b) { return .failure(refusal) }
        return .success(ScanPair(a, b, history: history, clears: clears))
    }

    static func refusal(_ a: ScanResult, _ b: ScanResult) -> Refusal? {
        if a.id == b.id { return .sameScan }
        if a.isSampleCar || b.isSampleCar { return .sample }
        if isTest(a) != isTest(b) { return .testAndReal }
        if !HistoryCars.isSame(a.vehicle, b.vehicle) { return .differentCars }
        switch (source(a), source(b)) {
        case (nil, nil): return nil
        case (nil, _), (_, nil): return .sourceMissing
        case let (x?, y?): return x == y ? nil : .differentSources
        }
    }

    /// The newest scan this one can be compared with.
    static func partner(of scan: ScanResult, in history: [ScanResult]) -> ScanResult? {
        HistoryCars.newestFirst(history).first { $0.timestamp < scan.timestamp && refusal($0, scan) == nil }
    }

    private init(_ a: ScanResult, _ b: ScanResult, history: [ScanResult], clears: [Date]) {
        let isInOrder = a.timestamp == b.timestamp ? a.id.uuidString < b.id.uuidString : a.timestamp < b.timestamp
        let then = isInOrder ? a : b, now = isInOrder ? b : a
        self.then = then
        self.now = now
        isTest = Self.isTest(now)
        let earlier = history.filter { $0.timestamp < then.timestamp && Self.refusal($0, now) == nil }
        codes = Self.lines(then, now, earlier: earlier)
        clearedOn = clears.filter { $0 > then.timestamp && $0 <= now.timestamp }.max()
    }

    // MARK: Codes

    /// A scan that measured too little to judge says nothing about a code it lacks.
    static func couldLook(_ scan: ScanResult) -> Bool {
        guard scan.safetyRating != .insufficientData else { return false }
        let gaps = scan.capabilityLimitations + scan.notAssessed.map(\.reason)
        return !gaps.contains { saysCodesUnread($0) }
    }

    /// The scan's own words that its stored codes could not be read. Pending and permanent codes
    /// are other lists, so a gap about only those does not count.
    private static func saysCodesUnread(_ text: String) -> Bool {
        let words = HistorySearch.words(text)
        guard words.contains(where: { $0 == "code" || $0 == "codes" }), words.contains(where: { $0.hasPrefix("read") || $0.hasPrefix("unread") || $0 == "unavailable" }) else { return false }
        if words.contains("pending") || words.contains("permanent") { return words.contains("stored") }
        return true
    }

    private static func lines(_ then: ScanResult, _ now: ScanResult, earlier: [ScanResult]) -> [CodeLine] {
        func list(_ scan: ScanResult) -> [String] {
            scan.codes.map(\.code).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        }
        let before = list(then), after = list(now)
        func line(_ code: String, _ state: CodeState, _ scan: ScanResult) -> CodeLine {
            let meaning = scan.codes.first { $0.code == code }.map(scan.codeDescription) ?? Reading.unavailable
            return CodeLine(code: code, meaning: meaning, state: state)
        }
        let still = after.filter(before.contains).map { line($0, .stillThere, now) }
        let new = after.filter { !before.contains($0) }.map { code -> CodeLine in
            let last = earlier.filter { $0.codes.contains { $0.code == code } }.map(\.timestamp).max()
            let state: CodeState = last.map { .foundAgain($0) } ?? (couldLook(then) ? .firstFound : .couldNotTellThen)
            return line(code, state, now)
        }
        let gone = before.filter { !after.contains($0) }.map { line($0, couldLook(now) ? .notFoundThisTime : .couldNotTellNow, then) }
        return new + still + gone
    }

    /// What to say when neither scan has a code.
    var noCodesLine: String {
        Self.couldLook(then) && Self.couldLook(now) ? "Neither scan found a code" : "No codes were reported, and at least one scan could not tell"
    }

    // MARK: Readings

    func readings(_ units: UnitConverter) -> [ReadingLine] {
        func line(_ name: String, _ value: (ScanResult) -> String?) -> ReadingLine {
            ReadingLine(name: name, then: Reading.text(value(then)), now: Reading.text(value(now)))
        }
        return [line("Engine speed") { $0.rpm.map { "\($0.formatted()) rpm" } },
                line("Vehicle speed") { $0.speed.map { units.speed($0) } },
                line("Coolant") { $0.coolantTemp.map { units.temperature($0) } },
                line("Mileage") { $0.mileage.map { units.distance(Double($0)) } }]
    }

    var sourceLine: String { "Read from: \(Reading.text(now.obdSource))" }

    // MARK: Sources

    private static func source(_ scan: ScanResult) -> String? {
        guard let source = scan.obdSource?.trimmingCharacters(in: .whitespaces), !source.isEmpty else { return nil }
        return source
    }

    private static func isTest(_ scan: ScanResult) -> Bool { scan.isSynthetic || (scan.obdSource?.hasPrefix("Demo Mode") ?? false) }
}
