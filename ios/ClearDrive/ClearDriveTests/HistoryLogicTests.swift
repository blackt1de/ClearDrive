//
//  HistoryLogicTests.swift
//  ClearDriveTests
//

import XCTest
@testable import ClearDrive

@MainActor
final class HistoryLogicTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    private func scan(_ day: String, _ rating: SafetyRating = .caution, codes: [String] = [], vin: String? = nil,
                      car: (String, String, String) = ("2014", "Toyota", "Land Cruiser"), trim: String? = nil, source: String? = "ELM327") -> ScanResult {
        var vehicle = VehicleInfo(year: car.0, make: car.1, model: car.2, trim: trim)
        vehicle.vin = vin
        var scan = ScanResult(vehicle: vehicle, codes: codes.map { DTCCode(code: $0, description: "\($0) meaning", severity: nil) },
                              safetyRating: rating, timestamp: date(day))
        scan.obdSource = source
        return scan
    }

    private func found(_ text: String, _ scans: [ScanResult]) -> [UUID] { HistorySearch.find(HistoryQuery(text: text), in: scans).map(\.id) }

    // MARK: Search

    func testSearchByCarCodeWordAndVerdict() {
        var a = scan("2026-11-01T12:00:00Z", .critical, codes: ["P0420", "P0300"])
        a.dontPanic = "The catalytic converter is past its limit."
        var b = scan("2026-11-02T12:00:00Z", .safe, car: ("2004", "Volvo", "V70"))
        b.notAssessed = [NotAssessedItem(rule: "x", reason: "Fuel trims were not reported.", missing: ["short-term trim"])]
        let c = scan("2026-11-03T12:00:00Z", .insufficientData, codes: ["P0421"], car: ("2025", "Audi", "A4"))
        let all = [a, b, c]
        XCTAssertEqual(found("land cruiser", all), [a.id])
        XCTAssertEqual(found("VOLVO", all), [b.id])
        XCTAssertEqual(found("p0420", all), [a.id])
        XCTAssertEqual(found("P042", all), [c.id, a.id], "newest first")
        XCTAssertEqual(found("catalytic", all), [a.id])
        XCTAssertEqual(found("short-term", all), [b.id])
        XCTAssertEqual(found("stop driving", all), [a.id])
        XCTAssertEqual(found("not enough data", all), [c.id])
        XCTAssertEqual(found("cruiser p0300 stop", all), [a.id], "every word has to be found")
        XCTAssertEqual(found("cruiser volvo", all), [])
        XCTAssertEqual(found("  ", all), [c.id, b.id, a.id])
        XCTAssertEqual(found("", []), [])
    }

    func testWordsMatchFromTheirStart() {
        var smoke = scan("2026-11-01T12:00:00Z", .critical)
        smoke.symptoms = "Smoke from the exhaust"
        let ok = scan("2026-11-02T12:00:00Z", .safe)
        XCTAssertEqual(found("ok", [smoke, ok]), [ok.id])
        XCTAssertEqual(found("smo", [smoke, ok]), [smoke.id])
        XCTAssertEqual(found("SMÖKE", [smoke, ok]), [smoke.id])
    }

    func testAllTwelveSectionsAreSearched() {
        let fields: [WritableKeyPath<ScanResult, String?>] = [\.safetyMeaning, \.dontPanic, \.likelyCauses, \.symptoms, \.ifIgnored, \.quickChecks,
                                                              \.diyFix, \.urgency, \.repairCost, \.serviceRecommendations, \.knownIssues, \.ownerReports]
        XCTAssertEqual(fields.count, 12)
        for field in fields {
            var one = scan("2026-11-01T12:00:00Z")
            one[keyPath: field] = "Contains a zebra here"
            XCTAssertEqual(found("zebra", [one, scan("2026-11-01T12:00:00Z")]), [one.id])
        }
    }

    func testReasonsSayWhy() {
        var a = scan("2026-11-01T12:00:00Z", .critical, codes: ["P0420"])
        a.symptoms = "Rough idle"
        func reasons(_ text: String) -> [HistoryMatch.Reason] { HistorySearch.find(HistoryQuery(text: text), in: [a])[0].reasons }
        XCTAssertEqual(reasons("toyota"), [.car])
        XCTAssertEqual(reasons("p0420"), [.code("P0420")])
        XCTAssertEqual(reasons("stop"), [.verdict])
        XCTAssertEqual(reasons("rough"), [.text("Rough idle")])
        XCTAssertEqual(reasons("toyota land rough"), [.car, .text("Rough idle")])
        XCTAssertEqual(reasons(""), [])
    }

    func testVINIsFoundByItsEnd() {
        let a = scan("2026-11-01T12:00:00Z", vin: "TESTVIN0000004821"), b = scan("2026-11-02T12:00:00Z")
        XCTAssertEqual(found("4821", [a, b]), [a.id])
    }

    func testVerdictFilterAndCarFilterNarrowTogether() {
        let a = scan("2026-11-01T12:00:00Z", .critical), b = scan("2026-11-02T12:00:00Z", .safe)
        let c = scan("2026-11-03T12:00:00Z", .critical, car: ("2004", "Volvo", "V70"))
        let cars = HistoryCars.all(in: [a, b, c])
        XCTAssertEqual(cars.map(\.name), ["2004 Volvo V70", "2014 Toyota Land Cruiser"])
        let cruiser = cars[1].id
        XCTAssertEqual(HistorySearch.find(HistoryQuery(car: cruiser), in: [a, b, c]).map(\.id), [b.id, a.id])
        XCTAssertEqual(HistorySearch.find(HistoryQuery(car: cruiser, rating: .critical), in: [a, b, c]).map(\.id), [a.id])
        XCTAssertEqual(HistorySearch.find(HistoryQuery(text: "volvo", car: cruiser), in: [a, b, c]).map(\.id), [])
        XCTAssertEqual(HistorySearch.find(HistoryQuery(car: "gone"), in: [a, b, c]).map(\.id), [])
        XCTAssertTrue(HistoryQuery(text: " , ").isEmpty)
    }

    func testSearchingChangesNothing() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let scans = [scan("2026-11-01T12:00:00Z", .critical, codes: ["P0420"]), scan("2026-10-01T12:00:00Z", .safe)]
        let before = try encoder.encode(scans)
        let matches = HistorySearch.find(HistoryQuery(text: "toyota"), in: scans)
        _ = HistorySearch.months(matches, calendar: calendar)
        _ = HistoryCars.all(in: scans)
        _ = ScanPair.make(scans[0], scans[1])
        XCTAssertEqual(try encoder.encode(scans), before)
        XCTAssertEqual(try encoder.encode(matches.map(\.scan)), before, "what comes back is what was stored")
    }

    // MARK: Months

    func testMonthsFollowTheLocalCalendar() {
        // 03:30 UTC on 1 November is still October in New York.
        let october = scan("2026-11-01T03:30:00Z"), november = scan("2026-11-01T12:00:00Z"), late = scan("2026-11-28T12:00:00Z")
        let old = scan("2025-11-28T12:00:00Z")
        let months = HistorySearch.months(HistorySearch.find(HistoryQuery(), in: [october, old, november, late]), calendar: calendar)
        XCTAssertEqual(months.map { $0.matches.map(\.id) }, [[late.id, november.id], [october.id], [old.id]])
        let now = date("2026-11-30T12:00:00Z"), english = Locale(identifier: "en_US")
        XCTAssertEqual(months.map { $0.title(now: now, calendar: calendar, locale: english) }, ["November", "October", "November 2025"])
    }

    func testSameMomentKeepsOneOrder() {
        let a = scan("2026-11-01T12:00:00Z"), b = scan("2026-11-01T12:00:00Z")
        XCTAssertEqual(HistoryCars.newestFirst([a, b]).map(\.id), HistoryCars.newestFirst([b, a]).map(\.id))
    }

    // MARK: Cars

    func testCarsAreMatchedByVINThenByName() {
        let a = scan("2026-11-01T12:00:00Z", vin: " abc "), b = scan("2026-11-02T12:00:00Z", vin: "ABC", trim: "Base")
        let other = scan("2026-11-03T12:00:00Z", vin: "XYZ")
        XCTAssertTrue(HistoryCars.isSame(a.vehicle, b.vehicle), "one VIN is one car, whatever it is called")
        XCTAssertFalse(HistoryCars.isSame(a.vehicle, other.vehicle), "two VINs are two cars, whatever they are called")
        XCTAssertEqual(HistoryCars.all(in: [a, b, other]).map(\.scans.count), [1, 2])
        let bare = scan("2026-11-04T12:00:00Z")
        XCTAssertTrue(HistoryCars.isSame(a.vehicle, bare.vehicle))
        XCTAssertEqual(HistoryCars.all(in: [a, bare]).count, 1)
        XCTAssertEqual(HistoryCars.all(in: [a, other, bare]).count, 3, "not guessed into either")
        XCTAssertFalse(HistoryCars.isSame(bare.vehicle, scan("2026-11-04T12:00:00Z", trim: "Base").vehicle))
    }

    // MARK: Comparing

    private func pair(_ a: ScanResult, _ b: ScanResult, history: [ScanResult] = [], clears: [Date] = []) throws -> ScanPair {
        try ScanPair.make(a, b, history: history, clears: clears).get()
    }

    func testCodesCodeByCode() throws {
        let then = scan("2026-11-01T12:00:00Z", .critical, codes: ["P0420", "P0300"]), now = scan("2026-11-10T12:00:00Z", codes: ["P0420", "P0171"])
        for made in [try pair(then, now), try pair(now, then)] {
            XCTAssertEqual(made.then.id, then.id, "the earlier is the earlier, whichever is given first")
            XCTAssertEqual(made.codes.map(\.code), ["P0171", "P0420", "P0300"])
            XCTAssertEqual(made.codes.map(\.state), [.firstFound, .stillThere, .notFoundThisTime])
            XCTAssertEqual(made.codes.map(\.state.words), ["First found", "Still there", "Not found this time"])
            XCTAssertEqual(made.codes.map(\.meaning), ["P0171 meaning", "P0420 meaning", "P0300 meaning"])
        }
    }

    func testACodeSeenLongerAgoIsNotFirstFound() throws {
        let old = scan("2026-09-01T12:00:00Z", codes: ["P0171"])
        let then = scan("2026-11-01T12:00:00Z", .safe), now = scan("2026-11-10T12:00:00Z", codes: ["P0171"])
        XCTAssertEqual(try pair(then, now, history: [old, then, now]).codes.map(\.state), [.foundAgain(old.timestamp)])
        XCTAssertEqual(try pair(then, now).codes.map(\.state), [.firstFound])
        // Another car's, or one read another way, is not this car's past.
        let otherCar = scan("2026-09-01T12:00:00Z", codes: ["P0171"], car: ("2004", "Volvo", "V70"))
        let otherSource = scan("2026-09-01T12:00:00Z", codes: ["P0171"], source: "Other")
        XCTAssertEqual(try pair(then, now, history: [otherCar, otherSource]).codes.map(\.state), [.firstFound])
    }

    func testAScanThatCouldNotLookSaysNothing() throws {
        let then = scan("2026-11-01T12:00:00Z", codes: ["P0420"]), blind = scan("2026-11-10T12:00:00Z", .insufficientData)
        XCTAssertEqual(try pair(then, blind).codes.map(\.state), [.couldNotTellNow])
        let after = scan("2026-11-20T12:00:00Z", codes: ["P0420"])
        XCTAssertEqual(try pair(blind, after).codes.map(\.state), [.couldNotTellThen])
        // A verdict with a list of codes that could not be read is the same.
        var unread = scan("2026-11-10T12:00:00Z", .safe)
        unread.capabilityLimitations = ["The stored codes could not be read."]
        XCTAssertEqual(try pair(then, unread).codes.map(\.state), [.couldNotTellNow])
        unread.capabilityLimitations = ["This vehicle's permanent codes could not be read."]
        XCTAssertEqual(try pair(then, unread).codes.map(\.state), [.notFoundThisTime], "another list")
        unread.capabilityLimitations = []
        unread.notAssessed = [NotAssessedItem(rule: "x", reason: "Codes were not readable.", missing: [])]
        XCTAssertEqual(try pair(then, unread).codes.map(\.state), [.couldNotTellNow])
        // What a blind scan did find is still there.
        let some = scan("2026-11-12T12:00:00Z", .insufficientData, codes: ["P0420"])
        XCTAssertEqual(try pair(then, some).codes.map(\.state), [.stillThere])
    }

    func testNoCodesInEither() throws {
        let a = scan("2026-11-01T12:00:00Z", .safe), b = scan("2026-11-02T12:00:00Z", .safe), blind = scan("2026-11-03T12:00:00Z", .insufficientData)
        XCTAssertEqual(try pair(a, b).noCodesLine, "Neither scan found a code")
        XCTAssertEqual(try pair(a, blind).noCodesLine, "No codes were reported, and at least one scan could not tell")
    }

    func testReadingsSideBySideWithUnits() throws {
        var then = scan("2026-11-01T12:00:00Z"), now = scan("2026-11-10T12:00:00Z")
        then.rpm = 1_640
        then.mileage = 84_210
        now.rpm = 0
        now.speed = 34
        now.coolantTemp = 212
        let made = try pair(then, now)
        let imperial = made.readings(UnitConverter(useMetric: false))
        XCTAssertEqual(imperial.map(\.name), ["Engine speed", "Vehicle speed", "Coolant", "Mileage"])
        XCTAssertEqual(imperial.map(\.then), ["\(1_640.formatted()) rpm", "Unavailable", "Unavailable", UnitConverter(useMetric: false).distance(84_210)])
        XCTAssertEqual(imperial.map(\.now), ["0 rpm", "34 mph", "212°F", "Unavailable"], "zero is a reading, missing is not")
        let metric = made.readings(UnitConverter(useMetric: true))
        XCTAssertEqual(metric[2].now, "100°C")
        XCTAssertEqual(metric[1].now, "54 km/h")
        XCTAssertEqual(metric[3].now, "Unavailable")
    }

    func testRefusals() throws {
        let a = scan("2026-11-01T12:00:00Z"), b = scan("2026-11-02T12:00:00Z")
        XCTAssertNil(ScanPair.refusal(a, b))
        XCTAssertEqual(ScanPair.refusal(a, a), .sameScan)
        XCTAssertEqual(ScanPair.refusal(a, scan("2026-11-02T12:00:00Z", car: ("2004", "Volvo", "V70"))), .differentCars)
        XCTAssertEqual(ScanPair.refusal(scan("2026-11-01T12:00:00Z", vin: "A"), scan("2026-11-02T12:00:00Z", vin: "B")), .differentCars)
        XCTAssertEqual(ScanPair.refusal(a, scan("2026-11-02T12:00:00Z", source: "Other")), .differentSources)
        XCTAssertEqual(ScanPair.refusal(a, scan("2026-11-02T12:00:00Z", source: nil)), .sourceMissing)
        XCTAssertEqual(ScanPair.refusal(a, scan("2026-11-02T12:00:00Z", source: " ")), .sourceMissing)
        XCTAssertNil(ScanPair.refusal(scan("2026-11-01T12:00:00Z", source: nil), scan("2026-11-02T12:00:00Z", source: nil)))
        XCTAssertEqual(ScanPair.refusal(a, scan("2026-11-02T12:00:00Z", source: "Demo Mode (Toyota)")), .testAndReal)
        var test = scan("2026-11-02T12:00:00Z")
        test.isSynthetic = true
        XCTAssertEqual(ScanPair.refusal(a, test), .testAndReal)
        var test2 = scan("2026-11-03T12:00:00Z")
        test2.isSynthetic = true
        XCTAssertNil(ScanPair.refusal(test, test2))
        XCTAssertTrue(try pair(test, test2).isTest, "and it says so")
        let sample = try SampleCar.load().result
        XCTAssertEqual(ScanPair.refusal(a, sample), .sample)
        XCTAssertEqual(ScanPair.refusal(sample, test), .sample)
        if case .success = ScanPair.make(a, sample) { XCTFail("a sample was compared") }
        XCTAssertEqual(Set(ScanPair.Refusal.allCases.map(\.reason)).count, ScanPair.Refusal.allCases.count)
    }

    func testPartnerIsTheNewestThatMayBeCompared() {
        let old = scan("2026-10-01T12:00:00Z"), near = scan("2026-11-01T12:00:00Z"), now = scan("2026-11-10T12:00:00Z")
        let other = scan("2026-11-05T12:00:00Z", source: "Other"), later = scan("2026-11-20T12:00:00Z")
        XCTAssertEqual(ScanPair.partner(of: now, in: [old, other, near, now, later])?.id, near.id)
        XCTAssertNil(ScanPair.partner(of: old, in: [old, near]))
    }

    func testClearingBetweenIsSaid() throws {
        let then = scan("2026-11-01T12:00:00Z", codes: ["P0420"]), now = scan("2026-11-10T12:00:00Z", .safe)
        let between = date("2026-11-05T12:00:00Z")
        XCTAssertEqual(try pair(then, now, clears: [between, date("2026-11-12T12:00:00Z")]).clearedOn, between)
        XCTAssertNil(try pair(then, now, clears: [date("2026-10-05T12:00:00Z")]).clearedOn)
    }

    /// Nothing the comparison can say claims a repair or a trend.
    func testNothingSaysFixed() {
        let states: [ScanPair.CodeState] = [.firstFound, .foundAgain(.now), .stillThere, .notFoundThisTime, .couldNotTellNow, .couldNotTellThen]
        let words = states.map(\.words) + ScanPair.Refusal.allCases.flatMap { [$0.title, $0.reason] }
        for text in words {
            for word in ["fix", "fixed", "gone", "resolved", "repaired", "cleared", "better", "worse", "improved"] {
                XCTAssertFalse(HistorySearch.words(text).contains(word), text)
            }
        }
    }

    func testTheScaleShowsBothVerdicts() throws {
        let then = scan("2026-11-01T12:00:00Z", .critical), now = scan("2026-11-10T12:00:00Z", .safe), blind = scan("2026-11-12T12:00:00Z", .insufficientData)
        let look = CompareScansView.look(try pair(then, now))
        XCTAssertEqual(look.ghost, VerdictScale.needleAngle(for: .critical))
        XCTAssertEqual(look.needle, VerdictScale.needleAngle(for: .safe))
        XCTAssertEqual(CompareScansView.look(try pair(now, blind)).needleShown, 0, "no needle without a verdict")
        XCTAssertEqual(CompareScansView.look(try pair(blind, scan("2026-11-14T12:00:00Z", .safe))).ghostShown, 0)
    }
}
