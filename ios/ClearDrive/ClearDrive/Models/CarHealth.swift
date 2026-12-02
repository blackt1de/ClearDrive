//
//  CarHealth.swift
//  ClearDrive
//
//  One car's scans over time. Only what was recorded: the verdict at each scan, the codes it
//  had, and readings taken more than once. No score, no trend, no prediction. A code missing
//  from a later scan is "not found", never "fixed". Test data is kept apart from real scans,
//  and readings from different sources are never put together.
//

import Foundation

/// The person cleared the car's codes. A code missing after this means less.
nonisolated struct CodeClear: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    let date: Date
}

nonisolated struct CarHealth: Equatable {
    /// One scan.
    struct Point: Equatable, Identifiable {
        let id: UUID
        let date: Date
        let rating: SafetyRating
        let codes: [String]
        let mileage: Int?
        /// Where the readings came from. Nil when the scan did not say.
        let source: String?
        let coolant: Int?
        let rpm: Int?
        let speed: Int?
    }

    /// One unbroken time a code was being found.
    struct Span: Equatable {
        let first: Date
        /// The last scan it was in.
        let last: Date
        /// The first later scan that looked and did not have it. Nil while it is still there.
        let notFoundOn: Date?
        /// Codes were cleared between those two scans.
        var clearedOn: Date?
        /// How many scans it was in.
        let scans: Int

        init(first: Date, last: Date, notFoundOn: Date?, clearedOn: Date? = nil, scans: Int) {
            self.first = first
            self.last = last
            self.notFoundOn = notFoundOn
            self.clearedOn = clearedOn
            self.scans = scans
        }
    }

    struct CodeTimeline: Equatable, Identifiable {
        let code: String
        let source: String?
        let spans: [Span]
        /// The verdict of the last scan that had it.
        let lastRating: SafetyRating
        var id: String { code + "|" + (source ?? "") }
        var isStillThere: Bool { spans.last?.notFoundOn == nil }
    }

    enum Reading: String, CaseIterable { case coolant, rpm, speed }

    struct ReadingRange: Equatable, Identifiable {
        let reading: Reading
        let source: String?
        let lowest: Int
        let highest: Int
        let count: Int
        var id: String { reading.rawValue + "|" + (source ?? "") }
    }

    /// Oldest first.
    let points: [Point]
    /// The scans here are test data.
    let isTest: Bool
    /// Times the person cleared the codes, oldest first.
    let clears: [CodeClear]
    let codes: [CodeTimeline]
    let readings: [ReadingRange]

    // MARK: Making one

    /// Real scans and test data, apart.
    @MainActor
    static func split(_ scans: [ScanResult], clears: [CodeClear] = []) -> (real: CarHealth?, test: CarHealth?) {
        var seen: Set<UUID> = []
        let unique = scans.filter { seen.insert($0.id).inserted }
        let real = unique.filter { !$0.isTestData }, test = unique.filter(\.isTestData)
        return (real.isEmpty ? nil : CarHealth(points: real.map(Point.init), isTest: false, clears: clears),
                test.isEmpty ? nil : CarHealth(points: test.map(Point.init), isTest: true))
    }

    init(points: [Point], isTest: Bool, clears: [CodeClear] = []) {
        let ordered = points.sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date < $1.date }
        self.points = ordered
        self.isTest = isTest
        let clears = clears.sorted { $0.date < $1.date }
        self.clears = clears
        var bySource: [(source: String?, points: [Point])] = []
        for point in ordered {
            if let index = bySource.firstIndex(where: { $0.source == point.source }) { bySource[index].points.append(point) }
            else { bySource.append((point.source, [point])) }
        }
        codes = bySource.flatMap { Self.timelines($0.points, source: $0.source, clears: clears) }
            .sorted { ($0.isStillThere ? 0 : 1, $1.spans.last!.last, $0.code) < ($1.isStillThere ? 0 : 1, $0.spans.last!.last, $1.code) }
        readings = Reading.allCases.flatMap { reading in
            bySource.compactMap { Self.range(reading, $0.points, source: $0.source) }
        }
    }

    private static func timelines(_ points: [Point], source: String?, clears: [CodeClear]) -> [CodeTimeline] {
        var order: [String] = []
        for code in points.flatMap(\.codes) where !order.contains(code) { order.append(code) }
        return order.map { code in
            var spans: [Span] = []
            var open: (first: Date, last: Date, scans: Int)?
            var lastRating = SafetyRating.insufficientData
            for point in points {
                if point.codes.contains(code) {
                    open = (open?.first ?? point.date, point.date, (open?.scans ?? 0) + 1)
                    lastRating = point.rating
                } else if point.rating != .insufficientData, let found = open {
                    // A scan that could not measure enough says nothing about a code it lacks.
                    spans.append(Span(first: found.first, last: found.last, notFoundOn: point.date,
                                      clearedOn: cleared(clears, after: found.last, upTo: point.date), scans: found.scans))
                    open = nil
                }
            }
            if let found = open { spans.append(Span(first: found.first, last: found.last, notFoundOn: nil, scans: found.scans)) }
            return CodeTimeline(code: code, source: source, spans: spans, lastRating: lastRating)
        }
    }

    /// The last time codes were cleared between two moments.
    private static func cleared(_ clears: [CodeClear], after: Date, upTo: Date) -> Date? {
        clears.last { $0.date > after && $0.date <= upTo }?.date
    }

    /// Nil unless the same reading was recorded more than once.
    private static func range(_ reading: Reading, _ points: [Point], source: String?) -> ReadingRange? {
        let values = points.compactMap { point in
            switch reading {
            case .coolant: point.coolant
            case .rpm: point.rpm
            case .speed: point.speed
            }
        }
        guard values.count > 1, let low = values.min(), let high = values.max() else { return nil }
        return ReadingRange(reading: reading, source: source, lowest: low, highest: high, count: values.count)
    }

    // MARK: Reading it

    /// Codes cleared since the scan before this one.
    func clears(before id: UUID) -> [CodeClear] {
        guard let index = points.firstIndex(where: { $0.id == id }) else { return [] }
        let from = index > 0 ? points[index - 1].date : .distantPast
        return clears.filter { $0.date > from && $0.date <= points[index].date }
    }

    /// Scans joined by a line: neighbors with a verdict, from one source. A scan with no
    /// verdict, or a change of source, breaks it.
    var runs: [[Point]] {
        var runs: [[Point]] = []
        var current: [Point] = []
        for point in points {
            if point.rating == .insufficientData {
                if !current.isEmpty { runs.append(current); current = [] }
                continue
            }
            if let last = current.last, last.source != point.source { runs.append(current); current = [] }
            current.append(point)
        }
        if !current.isEmpty { runs.append(current) }
        return runs
    }

    /// Every source the scans name, oldest first.
    var sources: [String?] {
        points.reduce(into: []) { found, point in if !found.contains(point.source) { found.append(point.source) } }
    }

    var hasSeveralSources: Bool { sources.count > 1 }

    /// Mileage as recorded, oldest first.
    var mileages: [Int] { points.compactMap(\.mileage) }

    /// What one scan says about one code.
    enum Change: Equatable {
        case firstFound
        /// It was there at the scan before too. The number of scans in a row it has been in.
        case stillThere(Int)
        /// It had gone missing, and is back.
        case foundAgain
        /// This scan looked and did not have it.
        case notFound(clearedOn: Date?)
        /// This scan could not measure enough to say.
        case cannotTell
    }

    struct Entry: Equatable, Identifiable {
        let code: String
        let change: Change
        var id: String { code }
    }

    /// The codes a scan had, then the ones it was expected to have and did not. Set against
    /// earlier scans from the same source only.
    func entries(at id: UUID) -> [Entry] {
        guard let index = points.firstIndex(where: { $0.id == id }) else { return [] }
        let now = points[index]
        let earlier = points[..<index].filter { $0.source == now.source }
        /// How many scans up to now a code has been in without a scan that looked and lacked it.
        func run(_ code: String) -> Int {
            var count = 0
            for point in earlier.reversed() {
                if point.codes.contains(code) { count += 1 } else if point.rating != .insufficientData { break }
            }
            return count
        }
        var seen: Set<String> = []
        let found = now.codes.filter { seen.insert($0).inserted }.map { code in
            let before = run(code)
            if before > 0 { return Entry(code: code, change: .stillThere(before + 1)) }
            return Entry(code: code, change: earlier.contains { $0.codes.contains(code) } ? .foundAgain : .firstFound)
        }
        var missing: [String] = []
        for code in earlier.reversed().flatMap(\.codes) where !seen.contains(code) && run(code) > 0 {
            seen.insert(code)
            missing.append(code)
        }
        func clearedOn(_ code: String) -> Date? {
            earlier.last { $0.codes.contains(code) }.flatMap { Self.cleared(clears, after: $0.date, upTo: now.date) }
        }
        return found + missing.map { Entry(code: $0, change: now.rating == .insufficientData ? .cannotTell : .notFound(clearedOn: clearedOn($0))) }
    }
}

extension CarHealth.Point {
    @MainActor
    init(_ scan: ScanResult) {
        self.init(id: scan.id, date: scan.timestamp, rating: scan.safetyRating, codes: scan.codes.map(\.code),
                  mileage: scan.mileage, source: scan.obdSource.flatMap { $0.isEmpty ? nil : $0 },
                  coolant: scan.coolantTemp, rpm: scan.rpm, speed: scan.speed)
    }
}

// MARK: - In words

extension CarHealth {
    /// "9 scans since March 4"
    var countLine: String {
        guard let first = points.first else { return "No scans yet" }
        let day = Self.day(first.date)
        return points.count == 1 ? "1 scan, \(day)" : "\(points.count) scans since \(day)"
    }

    static func day(_ date: Date, style: Date.FormatStyle.Symbol.Month = .wide) -> String {
        let isThisYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
        let base = Date.FormatStyle().month(style).day()
        return date.formatted(isThisYear ? base : base.year())
    }

    static func line(_ span: Span) -> String {
        let found = "Found \(day(span.first, style: .abbreviated))"
        if let gone = span.notFoundOn {
            let cleared = span.clearedOn.map { ", after codes were cleared \(day($0, style: .abbreviated))" } ?? ""
            return "\(found), not found on \(day(gone, style: .abbreviated))\(cleared)"
        }
        return span.scans == 1 ? found : "\(found), still there \(day(span.last, style: .abbreviated))"
    }

    static func line(_ change: Change) -> String {
        switch change {
        case .firstFound: "First found"
        case .stillThere(let count): "Still there, \(ordinal(count)) scan"
        case .foundAgain: "Found again"
        case .notFound(nil): "Not found this time"
        case .notFound(let cleared?): "Not found this time. Codes were cleared \(day(cleared, style: .abbreviated))"
        case .cannotTell: "Not enough data to tell"
        }
    }

    private static func ordinal(_ number: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        return formatter.string(from: number as NSNumber) ?? "\(number)"
    }

    static func line(_ codes: CodeTimeline) -> String {
        codes.spans.map(line).joined(separator: ". ")
    }
}
