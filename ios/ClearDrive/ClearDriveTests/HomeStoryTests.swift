//
//  HomeStoryTests.swift
//  ClearDriveTests
//
//  Every line Home can say, and what it says when there is nothing recorded.
//

import SwiftUI
import XCTest
@testable import ClearDrive

@MainActor
final class HomeStoryTests: XCTestCase {
    private let car = VehicleInfo(vin: "HOMESTORYTESTCAR1", year: "2014", make: "Toyota", model: "Land Cruiser")
    private let units = UnitConverter(useMetric: false)
    private let now = Date()

    private func scan(_ daysAgo: Double, _ rating: SafetyRating = .caution, _ codes: [String] = [], source: String? = "ELM327") -> ScanResult {
        var scan = ScanResult(vehicle: car, codes: codes.map { DTCCode(code: $0, description: "", severity: nil) }, safetyRating: rating,
                              timestamp: now.addingTimeInterval(-daysAgo * 86_400))
        scan.obdSource = source
        return scan
    }

    private func changes(_ a: ScanResult, _ b: ScanResult, history: [ScanResult] = []) throws -> String {
        HomeWording.changes(try ScanPair.make(a, b, history: history).get())
    }

    // MARK: Advanced

    func testTheDoorsSayWhereTheirReadingsAreFrom() {
        let last = scan(2, .safe)
        XCTAssertEqual(HomeWording.live(isLive: true, scan: last), "Reading now")
        XCTAssertEqual(HomeWording.live(isLive: false, scan: last), "From the scan, \(HomeWording.day(last.timestamp))")
        XCTAssertEqual(HomeWording.live(isLive: false, scan: nil), "Nothing read yet")
        XCTAssertEqual(HomeWording.codes(last), "No codes")
        XCTAssertEqual(HomeWording.codes(scan(2, .caution, ["P0420", "P0300"])), "P0420 and P0300")
        XCTAssertEqual(HomeWording.codes(nil), "Nothing read yet")
    }

    func testCodesThatCouldNotBeReadAreNotNoCodes() {
        XCTAssertEqual(HomeWording.codes(scan(1, .insufficientData)), "No codes reported")
        XCTAssertTrue(HomeWording.lastScan(scan(1, .insufficientData)).hasPrefix("No codes reported."))
    }

    func testTheAdapterIsSaidInWords() {
        XCTAssertEqual(HomeWording.adapter(.disconnected, isLive: false).line, "Adapter not connected")
        XCTAssertEqual(HomeWording.adapter(.disconnected, isLive: false).action, "Connect")
        XCTAssertFalse(HomeWording.adapter(.disconnected, isLive: false).isConnected)
        XCTAssertEqual(HomeWording.adapter(.ready, isLive: false).line, "Adapter connected")
        XCTAssertTrue(HomeWording.adapter(.ready, isLive: false).isConnected)
        XCTAssertEqual(HomeWording.adapter(.connected, isLive: false).line, "Adapter connected, not set up")
        XCTAssertFalse(HomeWording.adapter(.connected, isLive: false).isConnected)
        XCTAssertEqual(HomeWording.adapter(.scanning, isLive: false).line, "Looking for an adapter")
        XCTAssertEqual(HomeWording.adapter(.disconnected, isLive: true).line, "Adapter connected")
    }

    // MARK: Since the scan before

    func testWhatChangedIsSaidAsItWasFound() throws {
        XCTAssertEqual(try changes(scan(9, .safe), scan(2, .safe)), "No codes, same as before")
        XCTAssertEqual(try changes(scan(9, .caution, ["P0420"]), scan(2, .safe)), "P0420 not found this time")
        XCTAssertEqual(try changes(scan(9, .caution, ["P0420"]), scan(2, .caution, ["P0420"])), "P0420 is still there")
        XCTAssertEqual(try changes(scan(9, .caution, ["P0420", "P0300"]), scan(2, .caution, ["P0300", "P0420"])), "The same 2 codes as before")
        XCTAssertEqual(try changes(scan(9, .safe), scan(2, .caution, ["P0171"])), "P0171 found this time")
        XCTAssertEqual(try changes(scan(9, .caution, ["P0420"]), scan(2, .caution, ["P0420", "P0300"])), "P0300 found this time, P0420 still there")
        XCTAssertEqual(try changes(scan(9, .critical, ["P0420", "P0300", "P0171"]), scan(2, .safe)), "3 codes not found this time")
    }

    func testAScanThatCouldNotLookSaysNothingAboutACode() throws {
        XCTAssertEqual(try changes(scan(9, .caution, ["P0420"]), scan(2, .insufficientData)), "P0420 could not be checked this time")
        XCTAssertEqual(try changes(scan(9, .insufficientData), scan(2, .safe)), "No codes reported, and one scan could not tell")
        XCTAssertEqual(try changes(scan(9, .insufficientData), scan(2, .caution, ["P0420"])), "P0420 found this time")
    }

    func testACodeSeenBeforeIsFoundAgain() throws {
        let first = scan(30, .caution, ["P0420"]), then = scan(9, .safe), last = scan(2, .caution, ["P0420"])
        XCTAssertEqual(try changes(then, last, history: [first, then, last]), "P0420 found again")
    }

    func testNothingIsEverFixedOrATrend() throws {
        let states: [(SafetyRating, [String])] = [(.safe, []), (.caution, ["P0420"]), (.critical, ["P0420", "P0300"]), (.insufficientData, [])]
        for (a, x) in states {
            for (b, y) in states {
                let words = try changes(scan(9, a, x), scan(2, b, y)).lowercased()
                for word in ["fixed", "better", "worse", "improv", "resolved", "gone", "score"] { XCTAssertFalse(words.contains(word), words) }
            }
        }
    }

    func testSinceWithOneScanOrNoneOrNoneAlike() throws {
        let one = scan(2, .safe)
        XCTAssertNil(HomeWording.since(nil, pair: nil, scanCount: 0))
        XCTAssertEqual(HomeWording.since(one, pair: nil, scanCount: 1), .init(title: "The first scan of this car", detail: HomeWording.day(one.timestamp)))
        XCTAssertEqual(HomeWording.since(one, pair: nil, scanCount: 3)?.title, "Nothing to set it against")
        let before = scan(9, .caution, ["P0420"])
        let pair = try ScanPair.make(before, one, clears: [now.addingTimeInterval(-5 * 86_400)]).get()
        let line = try XCTUnwrap(HomeWording.since(one, pair: pair, scanCount: 2))
        XCTAssertTrue(line.detail.contains("Codes were cleared"), line.detail)
        XCTAssertTrue(line.detail.hasPrefix(HomeWording.day(before.timestamp)))
    }

    // MARK: What it needs

    func testOilIsDueOnlyByTheOwnersInterval() {
        var saved = SavedVehicle(vehicle: car)
        saved.currentMileage = 48_000
        saved.lastOilChangeMileage = 44_000
        saved.lastOilChangeDate = now.addingTimeInterval(-40 * 86_400)
        var oil = HomeWording.oil(saved, units)
        XCTAssertEqual(oil.value, "Set interval")
        XCTAssertTrue(oil.isAsking)
        XCTAssertNil(saved.oilShare, "no bar without an interval")
        saved.serviceIntervals[ServiceType.oilChange.rawValue] = ServiceInterval(miles: 5000)
        oil = HomeWording.oil(saved, units)
        XCTAssertEqual(oil.name, "Oil change due in")
        XCTAssertEqual(oil.value, units.distance(1000))
        XCTAssertEqual(oil.caption, "By your interval")
        XCTAssertEqual(try XCTUnwrap(saved.oilShare), 0.8, accuracy: 0.001)
        saved.currentMileage = 49_500
        XCTAssertEqual(HomeWording.oil(saved, units).name, "Oil change overdue by")
        saved.currentMileage = nil
        XCTAssertTrue(HomeWording.oil(saved, units).isAsking)
    }

    private func snapshot(_ count: Int) -> RecallsSnapshot {
        RecallsSnapshot(make: "Toyota", model: "Land Cruiser", year: "2014", source: "NHTSA", retrievedAt: now,
                        records: (0..<count).map { RecallRecord(campaign: "\($0)", component: nil, summary: nil, consequence: nil, remedy: nil, reportDate: nil, manufacturer: nil) })
    }

    func testRecallsAreAboutTheModelAndOnlyWhatWasSaved() {
        XCTAssertEqual(HomeWording.recalls(nil, vehicle: car).title, "Recalls not checked yet")
        XCTAssertEqual(HomeWording.recalls(snapshot(0), vehicle: car).title, "No recalls listed for this model and year")
        XCTAssertEqual(HomeWording.recalls(snapshot(1), vehicle: car).title, "1 recall listed for this model and year")
        XCTAssertEqual(HomeWording.recalls(snapshot(2), vehicle: car).title, "2 recalls listed for this model and year")
        XCTAssertTrue(HomeWording.recalls(snapshot(2), vehicle: car).detail.hasPrefix("Checked \(HomeWording.day(now))"))
        XCTAssertEqual(HomeWording.recalls(nil, vehicle: VehicleInfo(year: "", make: "Toyota", model: "Land Cruiser")).title, "Recalls unavailable")
        for count in 0...2 {
            let words = HomeWording.recalls(snapshot(count), vehicle: car)
            XCTAssertFalse((words.title + words.detail).lowercased().contains("your car has"))
            XCTAssertFalse((words.title + words.detail).lowercased().contains("open recall"))
        }
    }

    /// Home has no way to ask for anything.
    func testHomeAsksNoServer() throws {
        let views = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "ClearDrive/Views/App")
        for file in ["HomeStory.swift", "HomeWords.swift"] {
            let text = try String(contentsOf: views.appending(path: file), encoding: .utf8)
            for word in ["URLSession", "RecallsClient", ".load()", "performFullScan", "getTrims"] where !(word == ".load()" && file == "HomeWords.swift") {
                XCTAssertFalse(text.contains(word), "\(file): \(word)")
            }
        }
    }

    // MARK: Under the hood and records

    func testReadingsAndHealth() {
        XCTAssertEqual(HomeWording.readings(nil), "No scans yet")
        XCTAssertEqual(HomeWording.health(nil), "Not scanned yet")
        var read = scan(2, .safe), test = scan(1, .safe)
        XCTAssertEqual(HomeWording.readings(CarHealth.split([read]).real), "No scan recorded one")
        read.coolantTemp = 190
        XCTAssertEqual(HomeWording.readings(CarHealth.split([read]).real), "From 1 scan")
        var other = scan(9, .safe)
        other.rpm = 700
        XCTAssertEqual(HomeWording.readings(CarHealth.split([read, other]).real), "From 2 scans")
        test.isSynthetic = true
        test.rpm = 700
        XCTAssertEqual(HomeWording.readings(CarHealth.split([test]).test), "From 1 scan, test data")
        XCTAssertTrue(HomeWording.health(CarHealth.split([test]).test).hasSuffix(", test data"))
    }

    func testReadinessMissingIsSaid() {
        XCTAssertEqual(HomeWording.readiness(nil), "Nothing recorded yet")
        func list(_ answer: ReadinessChecklist.Answer, test: Bool = false) -> String {
            HomeWording.readiness(ReadinessChecklist(answer: answer, date: nil, isSynthetic: test))
        }
        XCTAssertEqual(list(.noScan), "Nothing recorded yet")
        XCTAssertEqual(list(.notAsked), "Not read")
        XCTAssertEqual(list(.notReported), "Not reported")
        XCTAssertEqual(list(.notReadable), "Not readable")
        XCTAssertEqual(list(.notReadable, test: true), "Not readable, test data")
    }

    func testRecordsSayTheLatestOrThatThereIsNone() {
        var saved = SavedVehicle(vehicle: car)
        XCTAssertEqual(HomeWording.service(saved), "Nothing logged yet")
        XCTAssertEqual(HomeWording.logbook([]), "Nothing logged yet")
        let old = ServiceRecord(type: .tireRotation, date: now.addingTimeInterval(-90 * 86_400), mileage: 1), new = ServiceRecord(type: .oilChange, date: now, mileage: 2)
        saved.serviceHistory = [old, new]
        XCTAssertEqual(HomeWording.service(saved), "Oil change, \(HomeWording.day(now))")
        saved.serviceHistory = [new, old]
        XCTAssertEqual(HomeWording.service(saved), "Oil change, \(HomeWording.day(now))")
        XCTAssertEqual(HomeWording.logbook([LogEntry(kind: .fillUp, date: now)]), "Fuel, \(HomeWording.day(now))")
        XCTAssertEqual(HomeWording.lastScan(scan(1, .caution, ["P0420"])), "P0420. Report, PDF and questions")
    }

    // MARK: Marks

    func testAVerdictIsNeverOnlyAColor() {
        let heights = [SafetyRating.safe, .caution, .critical, .insufficientData].map(ScansMark.height)
        XCTAssertEqual(Set(heights).count, 4)
    }

    func testScansStandWhereTheyWereAndNeverPastToday() {
        let first = now.addingTimeInterval(-100), today = now
        XCTAssertEqual(ScansMark.place(first, from: first, to: today), 0)
        XCTAssertEqual(ScansMark.place(now.addingTimeInterval(-50), from: first, to: today), 0.5, accuracy: 0.001)
        XCTAssertEqual(ScansMark.place(now.addingTimeInterval(500), from: first, to: today), 1)
        XCTAssertEqual(ScansMark.place(now, from: now, to: now), 1)
    }

    func testARulerLightsOneTickForEachCode() {
        XCTAssertGreaterThan(RulerTicks.number(in: 180), 24, "room for every code a car is likely to have")
        let one = RulerTicks(count: 1).path(in: CGRect(x: 0, y: 0, width: 120, height: 15)).boundingRect
        XCTAssertEqual(one.maxX, 0, accuracy: 0.5)
        XCTAssertTrue(RulerTicks(upTo: -0.1).path(in: CGRect(x: 0, y: 0, width: 120, height: 15)).isEmpty)
    }

    func testEveryPageHomeOpensIsAPageOrTheWholeScreen() {
        XCTAssertEqual([HomePage.live, .codes, .compare].map(\.isFull), [true, true, true])
        XCTAssertEqual([HomePage.recalls, .readings, .readiness, .logbook, .service].map(\.isFull), [false, false, false, false, false])
    }

    // MARK: The form and what went wrong

    func testTheFormSaysWhatIsMissing() {
        XCTAssertEqual(CarEntry().missing, "Enter the year, make and model")
        XCTAssertEqual(CarEntry(year: "2014").missing, "Enter the make and model")
        XCTAssertEqual(CarEntry(year: "2014", make: "Toyota").missing, "Enter the model")
        XCTAssertEqual(CarEntry(year: " ", make: "Toyota", model: "Land Cruiser").missing, "Enter the year")
        XCTAssertEqual(CarEntry(year: "2014", make: "Toyota", model: "Land Cruiser").missing, "")
    }

    func testOnlyACarThatWasTypedIsReadBack() {
        XCTAssertEqual(ScanSession.Failure.noTrims("2025 Audi A44").typedCar, "2025 Audi A44")
        for other in [ScanSession.Failure.noAdapter, .noVIN, .codesUnread, .notDecoded, .offline, .disconnected, .adapterNotStarted, .server("x")] { XCTAssertNil(other.typedCar) }
    }
}
