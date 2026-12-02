//
//  ToolsLogbookTests.swift
//  ClearDriveTests
//

import XCTest
@testable import ClearDrive

private let us = LogbookUnits(locale: Locale(identifier: "en_US"))
private let metric = LogbookUnits(locale: Locale(identifier: "de_DE"))
private let metricInTheUS = LogbookUnits(locale: Locale(identifier: "en_US"), useMetric: true)
private let milesInGermany = LogbookUnits(locale: Locale(identifier: "de_DE"), useMetric: false)
private let uk = LogbookUnits(locale: Locale(identifier: "en_GB"))

private func day(_ offset: Int) -> Date { Date(timeIntervalSinceReferenceDate: 700_000_000 + Double(offset) * 86_400) }

/// Economy compared to a tiny tolerance: it is a division.
private func assertEconomy(_ actual: LogbookMath.Economy, per100: Double, km: Double, liters: Double, file: StaticString = #filePath, line: UInt = #line) {
    guard case .value(let p, let d, let l) = actual else { return XCTFail("\(actual)", file: file, line: line) }
    XCTAssertEqual(p, per100, accuracy: 1e-9, file: file, line: line)
    XCTAssertEqual(d, km, accuracy: 1e-9, file: file, line: line)
    XCTAssertEqual(l, liters, accuracy: 1e-9, file: file, line: line)
}

private func fill(_ dayOffset: Int, km: Double?, liters: Double?, full: Bool, cost: Decimal? = nil) -> LogEntry {
    LogEntry(kind: .fillUp, date: day(dayOffset), odometerKm: km,
             cost: cost.map { Money(amount: $0, currencyCode: "USD") }, fuelLiters: liters, isFullTank: full)
}

final class LogbookMathTests: XCTestCase {
    func testTheAppsUnitsSwitchDecidesNotTheRegion() {
        XCTAssertEqual(metricInTheUS.distance, .kilometers)
        XCTAssertEqual(metricInTheUS.volume, .liters)
        XCTAssertTrue(metricInTheUS.economyText(litersPer100Km: 8).hasSuffix("L/100 km"))
        XCTAssertEqual(milesInGermany.distance, .miles)
        XCTAssertEqual(milesInGermany.volume, .gallons)
        XCTAssertEqual(milesInGermany.number(from: "12,5"), 12.5, "Numbers are still written as the region writes them")
    }

    func testEconomyBetweenTwoFullFillUps() {
        let entries = [fill(0, km: 1000, liters: 40, full: true), fill(10, km: 1500, liters: 35, full: true)]
        assertEconomy(LogbookMath.latestEconomy(entries), per100: 7, km: 500, liters: 35)
    }

    func testPartialFillBetweenIsCounted() {
        let entries = [fill(0, km: 1000, liters: 40, full: true), fill(5, km: 1200, liters: 10, full: false), fill(10, km: 1500, liters: 25, full: true)]
        assertEconomy(LogbookMath.latestEconomy(entries), per100: 7, km: 500, liters: 35)
        // The partial one has no economy of its own.
        XCTAssertNil(LogbookMath.economyBetweenFullFillUps(entries)[entries[1].id])
    }

    func testOneFullFillUpIsUnavailable() {
        XCTAssertEqual(LogbookMath.latestEconomy([fill(0, km: 1000, liters: 40, full: true)]), .unavailable(.needsTwoFullFillUps))
        XCTAssertEqual(LogbookMath.latestEconomy([fill(0, km: 1000, liters: 40, full: false), fill(9, km: 1500, liters: 30, full: false)]), .unavailable(.needsTwoFullFillUps))
        XCTAssertEqual(LogbookMath.latestEconomy([]), .unavailable(.needsTwoFullFillUps))
    }

    func testMissingMileageOrFuelOrBackwardsMileageIsUnavailableWithTheReason() {
        XCTAssertEqual(LogbookMath.latestEconomy([fill(0, km: nil, liters: 40, full: true), fill(9, km: 1500, liters: 30, full: true)]), .unavailable(.missingMileage))
        XCTAssertEqual(LogbookMath.latestEconomy([fill(0, km: 1000, liters: 40, full: true), fill(9, km: nil, liters: 30, full: true)]), .unavailable(.missingMileage))
        XCTAssertEqual(LogbookMath.latestEconomy([fill(0, km: 1000, liters: 40, full: true), fill(9, km: 1500, liters: nil, full: true)]), .unavailable(.missingFuel))
        XCTAssertEqual(LogbookMath.latestEconomy([fill(0, km: 1000, liters: 40, full: true), fill(4, km: 1200, liters: nil, full: false), fill(9, km: 1500, liters: 30, full: true)]), .unavailable(.missingFuel))
        XCTAssertEqual(LogbookMath.latestEconomy([fill(0, km: 1500, liters: 40, full: true), fill(9, km: 1500, liters: 30, full: true)]), .unavailable(.mileageNotIncreasing))
        XCTAssertEqual(LogbookMath.latestEconomy([fill(0, km: 1500, liters: 40, full: true), fill(9, km: 1000, liters: 30, full: true)]), .unavailable(.mileageNotIncreasing))
    }

    func testExpensesNeverEnterEconomy() {
        let spend = LogEntry(kind: .expense, category: .repairs, date: day(5), odometerKm: 1200, cost: Money(amount: 100, currencyCode: "USD"))
        let entries = [fill(0, km: 1000, liters: 40, full: true), spend, fill(10, km: 1500, liters: 35, full: true)]
        assertEconomy(LogbookMath.latestEconomy(entries), per100: 7, km: 500, liters: 35)
    }

    func testTotalsAreOnlySums() {
        let entries = [
            fill(0, km: 1000, liters: 40, full: true, cost: 60),
            fill(10, km: 1500, liters: nil, full: true, cost: Decimal(string: "45.50")),
            LogEntry(kind: .expense, category: .tires, date: day(3), odometerKm: nil, cost: Money(amount: 400, currencyCode: "USD")),
            LogEntry(kind: .expense, category: .parking, date: day(4), cost: Money(amount: 12, currencyCode: "EUR")),
            LogEntry(kind: .expense, category: .other, date: day(6), note: "no amount"),
        ]
        let totals = LogbookMath.totals(entries)
        XCTAssertEqual(totals.spent["USD"], Decimal(string: "505.50"))
        XCTAssertEqual(totals.spent["EUR"], 12, "currencies are never added together")
        XCTAssertEqual(totals.spentByCategory[.fuel]?["USD"], Decimal(string: "105.50"))
        XCTAssertEqual(totals.fillUps, 2)
        XCTAssertEqual(totals.expenses, 3)
        XCTAssertEqual(totals.fuelLiters, 40)
        XCTAssertEqual(totals.fillUpsWithoutFuel, 1)
        XCTAssertEqual(totals.distanceKm, 500)
        XCTAssertEqual(totals.entriesWithoutCost, 1)
    }

    func testDistanceNeedsTwoReadings() {
        XCTAssertNil(LogbookMath.totals([fill(0, km: 1000, liters: 1, full: true)]).distanceKm)
        XCTAssertNil(LogbookMath.totals([]).distanceKm)
        XCTAssertNil(LogbookMath.totals([fill(0, km: 1000, liters: 1, full: true), fill(1, km: nil, liters: 1, full: true)]).distanceKm)
    }
}

final class LogbookUnitsTests: XCTestCase {
    func testRegionsPickUnits() {
        XCTAssertEqual(us.distance, .miles)
        XCTAssertEqual(us.volume, .gallons)
        XCTAssertEqual(metric.distance, .kilometers)
        XCTAssertEqual(metric.volume, .liters)
        XCTAssertEqual(uk.distance, .miles)
        XCTAssertEqual(uk.volume, .imperialGallons)
    }

    func testEconomyShownInTheRegionsWay() {
        XCTAssertEqual(metric.economyText(litersPer100Km: 7.0), "7,0 L/100 km")
        XCTAssertEqual(us.economyText(litersPer100Km: 7.0), "33.6 mpg")
        XCTAssertEqual(uk.economyText(litersPer100Km: 7.0), "40.4 mpg")
    }

    func testKeyboardNumbersFollowTheRegion() {
        XCTAssertEqual(us.number(from: "12.5"), 12.5)
        XCTAssertEqual(metric.number(from: "12,5"), 12.5)
        XCTAssertNil(us.number(from: "abc"))
        XCTAssertNil(us.number(from: ""))
        XCTAssertNil(us.number(from: "-3"))
        XCTAssertEqual(us.decimal(from: "45.67"), Decimal(string: "45.67"))
        XCTAssertEqual(metric.decimal(from: "45,67"), Decimal(string: "45.67"))
        XCTAssertNil(us.decimal(from: "4x"))
    }

    func testConversionsRoundTrip() {
        let km = us.kilometers(fromShown: 100)
        XCTAssertEqual(km, 160.9344, accuracy: 0.001)
        XCTAssertEqual(us.shownDistance(km: km), 100, accuracy: 1e-9)
        XCTAssertEqual(us.liters(fromShown: 10), 37.85, accuracy: 0.01)
    }

    func testMoneyAndDatesUseTheRegion() {
        XCTAssertEqual(us.moneyText(Decimal(string: "1234.5")!, code: "USD"), "$1,234.50")
        XCTAssertTrue(metric.moneyText(Decimal(string: "1234.5")!, code: "EUR").contains("1.234,50"))
    }
}

final class LogbookDraftTests: XCTestCase {
    func testAFillUpBuildsInKilometersAndLiters() throws {
        var draft = LogEntryDraft()
        draft.kind = .fillUp
        draft.mileageText = "10000"
        draft.fuelText = "10"
        draft.amountText = "42.50"
        draft.currencyCode = "USD"
        draft.isFullTank = true
        draft.date = day(0)
        guard case .entry(let entry) = draft.build(units: us, now: day(1)) else { return XCTFail() }
        XCTAssertEqual(try XCTUnwrap(entry.odometerKm), 16093.44, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(entry.fuelLiters), 37.854, accuracy: 0.01)
        XCTAssertEqual(entry.cost, Money(amount: Decimal(string: "42.50")!, currencyCode: "USD"))
        XCTAssertEqual(entry.category, .fuel)
        XCTAssertTrue(entry.isFullTank)
    }

    func testBlankStaysMissing() {
        var draft = LogEntryDraft()
        draft.fuelText = "30"
        draft.date = day(0)
        guard case .entry(let entry) = draft.build(units: metric, now: day(1)) else { return XCTFail() }
        XCTAssertNil(entry.odometerKm, "no mileage typed, none made up")
        XCTAssertNil(entry.cost)
    }

    func testProblemsAreSaidInPlainWords() {
        var draft = LogEntryDraft()
        draft.kind = .expense
        draft.date = day(0)
        XCTAssertEqual(draft.build(units: us, now: day(1)), .problems(["Write the amount you spent."]))

        draft.amountText = "12"
        XCTAssertEqual(draft.build(units: us, now: day(1)), .problems(["Choose the currency for the amount."]))

        draft.currencyCode = "USD"
        draft.mileageText = "lots"
        XCTAssertEqual(draft.build(units: us, now: day(1)), .problems(["The mileage must be a number."]))

        draft.mileageText = ""
        draft.date = day(5)
        XCTAssertEqual(draft.build(units: us, now: day(1)), .problems(["The date is in the future."]))

        var fillUp = LogEntryDraft()
        fillUp.date = day(0)
        XCTAssertEqual(fillUp.build(units: us, now: day(1)), .problems(["Write the fuel amount, the cost, or both."]))
        fillUp.fuelText = "0"
        XCTAssertEqual(fillUp.build(units: us, now: day(1)), .problems(["The fuel amount must be a number above zero."]))
    }

    func testEditingShowsWhatWasSaved() {
        let entry = LogEntry(kind: .fillUp, date: day(0), odometerKm: us.kilometers(fromShown: 12345), cost: Money(amount: Decimal(string: "40.25")!, currencyCode: "USD"),
                             fuelLiters: us.liters(fromShown: 11.5), isFullTank: true, note: "Route 9")
        let draft = LogEntryDraft(editing: entry, units: us)
        XCTAssertEqual(draft.mileageText, "12345")
        XCTAssertEqual(draft.fuelText, "11.5")
        XCTAssertEqual(draft.amountText, "40.25")
        XCTAssertTrue(draft.isFullTank)
        guard case .entry(let rebuilt) = draft.build(id: entry.id, units: us, now: day(1)) else { return XCTFail() }
        XCTAssertEqual(rebuilt.odometerKm!, entry.odometerKm!, accuracy: 0.01)
        XCTAssertEqual(rebuilt.id, entry.id)
    }
}

final class LogbookCSVTests: XCTestCase {
    func testRowsAndQuoting() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let entries = [
            LogEntry(kind: .fillUp, date: Date(timeIntervalSince1970: 1_700_000_000), odometerKm: 12345.5,
                     cost: Money(amount: Decimal(string: "45.60")!, currencyCode: "USD"), fuelLiters: 38.25, isFullTank: true, note: "Main St, \"Shell\""),
            LogEntry(kind: .expense, category: .repairs, date: Date(timeIntervalSince1970: 1_700_100_000), note: "=HYPERLINK(\"x\")"),
        ]
        let csv = LogbookCSV.make(entries, calendar: calendar)
        let lines = csv.components(separatedBy: "\r\n")
        XCTAssertEqual(lines[0], "date,type,category,odometer_km,fuel_liters,tank_full,amount,currency,note")
        XCTAssertEqual(lines[1], "2023-11-14,fill-up,Fuel,12345.5,38.25,yes,45.6,USD,\"Main St, \"\"Shell\"\"\"")
        XCTAssertEqual(lines[2], "2023-11-16,expense,Repairs,,,,,,\"'=HYPERLINK(\"\"x\"\")\"")
        XCTAssertEqual(lines.last, "")
    }

    func testWriteMakesASafeFileName() throws {
        let url = try LogbookCSV.write([], carName: "My/Car: A4")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(url.lastPathComponent, "ClearDrive logbook - My-Car- A4.csv")
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).hasPrefix("date,type"))
    }
}

@MainActor
final class LogbookStoreTests: XCTestCase {
    private var directory: URL!
    private var file: URL { directory.appending(path: "logbook.json") }
    private let carA = UUID()
    private let carB = UUID()

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "LogbookStoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

    func testStartsEmptyWithNoSampleData() async {
        let store = LogbookStore(fileURL: file)
        XCTAssertTrue(store.entries(for: carA).isEmpty)
        XCTAssertTrue(store.backup().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "nothing is written until there is something")
    }

    func testEntriesStayWithTheirCarAndSurviveARestart() async {
        let store = LogbookStore(fileURL: file)
        let entry = LogEntry(kind: .expense, category: .insurance, date: day(0), cost: Money(amount: Decimal(string: "88.10")!, currencyCode: "USD"), note: "Policy")
        store.add(entry, to: carA)
        store.add(fill(2, km: 100, liters: 20, full: true), to: carB)
        XCTAssertEqual(store.entries(for: carA), [entry])
        XCTAssertEqual(store.entries(for: carB).count, 1)

        let again = LogbookStore(fileURL: file)
        XCTAssertEqual(again.entries(for: carA), [entry], "money comes back exactly")
        XCTAssertEqual(again.entries(for: carA).first?.cost?.amount, Decimal(string: "88.10"))
    }

    func testUpdateAndDelete() async {
        let store = LogbookStore(fileURL: file)
        var entry = fill(0, km: 100, liters: 10, full: true)
        store.add(entry, to: carA)
        entry.note = "changed"
        store.update(entry, for: carA)
        XCTAssertEqual(store.entries(for: carA).first?.note, "changed")
        store.delete(entry.id, from: carA)
        XCTAssertTrue(store.entries(for: carA).isEmpty)
        XCTAssertEqual(store.carCount, 0)
    }

    func testRemovingACarRemovesItsEntriesOnly() async {
        let store = LogbookStore(fileURL: file)
        store.add(fill(0, km: 1, liters: 1, full: true), to: carA)
        store.add(fill(0, km: 1, liters: 1, full: true), to: carB)
        store.removeAll(for: carA)
        XCTAssertTrue(store.entries(for: carA).isEmpty)
        XCTAssertEqual(store.entries(for: carB).count, 1)
    }

    func testBackupRoundTrip() async throws {
        let store = LogbookStore(fileURL: file)
        store.add(fill(0, km: 1000, liters: 40, full: true, cost: Decimal(string: "61.99")), to: carA)
        let bytes = try store.backup().encoded()
        let decoded = try LogbookBackup.decode(bytes)
        XCTAssertEqual(decoded, store.backup())

        let other = LogbookStore(fileURL: directory.appending(path: "other.json"))
        try other.restore(decoded)
        XCTAssertEqual(other.entries(for: carA), store.entries(for: carA))
    }

    func testANewerBackupIsRefused() async throws {
        let newer = LogbookBackup(version: LogbookBackup.currentVersion + 1, cars: [carA.uuidString: [fill(0, km: 1, liters: 1, full: true)]])
        XCTAssertThrowsError(try LogbookBackup.decode(try newer.encoded())) { XCTAssertEqual($0 as? LogbookError, .newerVersion(2)) }
        let store = LogbookStore(fileURL: file)
        XCTAssertThrowsError(try store.restore(newer))
        XCTAssertTrue(store.backup().isEmpty)
    }

    func testANewerFileIsLeftAloneAndReadOnly() async throws {
        let newer = LogbookBackup(version: 9, cars: [carA.uuidString: [fill(0, km: 1, liters: 1, full: true)]])
        let bytes = try newer.encoded()
        try bytes.write(to: file)
        let store = LogbookStore(fileURL: file)
        XCTAssertTrue(store.isReadOnly)
        XCTAssertNotNil(store.notice)
        store.add(fill(1, km: 2, liters: 1, full: true), to: carA)
        XCTAssertEqual(try Data(contentsOf: file), bytes, "not overwritten")
    }

    func testAnUnreadableFileIsSetAsideNotDestroyed() async throws {
        try Data("not json".utf8).write(to: file)
        let store = LogbookStore(fileURL: file)
        XCTAssertNotNil(store.notice)
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("logbook-unreadable-") }, "\(names)")
        store.add(fill(0, km: 1, liters: 1, full: true), to: carA)
        XCTAssertEqual(LogbookStore(fileURL: file).entries(for: carA).count, 1)
    }

    func testDeleteEverything() async {
        let store = LogbookStore(fileURL: file)
        store.add(fill(0, km: 1, liters: 1, full: true), to: carA)
        store.removeEverything()
        XCTAssertTrue(store.backup().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
