//
//  ServiceIntervalTests.swift
//  ClearDriveTests
//
//  A service is due only by an interval the owner set for that car.
//

import XCTest
@testable import ClearDrive

// Store tests are async on purpose: destroying a main-actor store outside a task aborts in the Swift runtime.
@MainActor
final class ServiceIntervalTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private var directory: URL!

    override func setUp() async throws {
        suite = "ServiceIntervalTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        directory = FileManager.default.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore() -> VehicleStore { VehicleStore(defaults: defaults, photos: CarPhotoStore(directory: directory)) }
    private let a4 = VehicleInfo(year: "2025", make: "Audi", model: "A4", trim: "Prestige")
    private let day: TimeInterval = 86_400
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let miles = UnitConverter(useMetric: false), km = UnitConverter(useMetric: true)

    /// Everything logged, long ago and far away, and no interval.
    private var worn: SavedVehicle {
        var car = SavedVehicle(vehicle: a4, currentMileage: 200_000, lastOilChangeDate: now.addingTimeInterval(-4000 * day), lastOilChangeMileage: 10)
        car.serviceHistory = ServiceType.allCases.map { ServiceRecord(type: $0, date: now.addingTimeInterval(-4000 * day), mileage: 10) }
        return car
    }

    // MARK: None set

    func testNothingIsDueWithoutAnInterval() {
        let car = worn
        XCTAssertNil(car.nextOilChangeMileage)
        XCTAssertNil(car.nextOilChangeDate)
        XCTAssertNil(car.milesUntilOilChange)
        XCTAssertFalse(car.isOilChangeOverdue)
        let list = ServiceReminder.list(for: car, currentMileage: 200_000, now: now)
        XCTAssertEqual(list.map(\.type), ServiceReminder.common)
        for reminder in list {
            XCTAssertEqual(reminder.due, .noInterval)
            XCTAssertNil(reminder.zone(for: car, now: now))
            XCTAssertEqual(reminder.text(for: car, units: miles, now: now), "No interval set")
        }
        XCTAssertNil(ServiceReminder.mostPressing(for: car, currentMileage: 200_000, now: now))
        XCTAssertEqual(ServiceNotice.all(for: car, useMetric: false, now: now), [])
        XCTAssertTrue(ServiceNotifications.reminders(for: car, useMetric: false, now: now).isEmpty)
        XCTAssertEqual(ServiceReminder.emptyWords(for: car, currentMileage: 200_000, now: now)?.title, "No intervals set")
        XCTAssertTrue(ServiceReminder.emptyWords(for: car, currentMileage: 200_000, now: now)!.detail.contains("owner's manual"))
        XCTAssertTrue(car.oilSentence(miles).contains("manual"))
        XCTAssertEqual(car.oilFigure(miles).value, "Set interval")
        XCTAssertTrue(car.oilFigure(miles).isAsking)
        XCTAssertNil(SavedVehicle(vehicle: a4).interval(for: .oilChange))
        XCTAssertEqual(SavedVehicle(vehicle: a4).oilFigure(miles).value, "Log one")
    }

    func testAnEmptyIntervalIsNone() async {
        XCTAssertFalse(ServiceInterval().isSet)
        XCTAssertFalse(ServiceInterval(miles: 0, months: 0).isSet)
        let store = makeStore()
        store.saveVehicle(a4)
        store.setInterval(ServiceInterval(miles: 0), for: .oilChange, of: store.savedVehicles[0].id)
        XCTAssertTrue(store.savedVehicles[0].serviceIntervals.isEmpty)
    }

    // MARK: Bands

    private func due(_ interval: ServiceInterval?, last: Double? = 40_000, lastDaysAgo: Double? = nil, current: Double? = nil) -> ServiceDue {
        .status(interval: interval, lastMileage: last, lastDate: lastDaysAgo.map { now.addingTimeInterval(-$0 * day) }, currentMileage: current, now: now)
    }

    func testBandsByMiles() {
        let each = ServiceInterval(miles: 5000)
        XCTAssertEqual(due(each, current: 41_000), .ok(miles: 4000, date: nil))
        XCTAssertEqual(due(each, current: 44_600), .dueSoon(miles: 400, date: nil))
        XCTAssertEqual(due(each, current: 45_000), .overdue(miles: 0, since: nil))
        XCTAssertEqual(due(each, current: 45_300), .overdue(miles: 300, since: nil))
        XCTAssertEqual(due(each, last: nil, current: 45_300), .notLogged)
        XCTAssertEqual(due(each, current: nil), .noMileage)
        // The same car by another owner's interval.
        XCTAssertEqual(due(ServiceInterval(miles: 10_000), current: 45_300), .ok(miles: 4700, date: nil))
    }

    func testBandsByMonths() throws {
        let each = ServiceInterval(months: 6)
        let on = try XCTUnwrap(Calendar.current.date(byAdding: .month, value: 6, to: now.addingTimeInterval(-30 * day)))
        XCTAssertEqual(due(each, lastDaysAgo: 30), .ok(miles: nil, date: on))
        guard case .dueSoon(nil, _?) = due(each, lastDaysAgo: 175) else { return XCTFail() }
        guard case .overdue(nil, _?) = due(each, lastDaysAgo: 400) else { return XCTFail() }
        XCTAssertEqual(due(each, last: nil), .notLogged)
    }

    func testWhicheverComesFirst() {
        let each = ServiceInterval(miles: 5000, months: 6)
        guard case .overdue(nil, _?) = due(each, lastDaysAgo: 400, current: 41_000) else { return XCTFail("late by date") }
        guard case .overdue(300?, nil) = due(each, lastDaysAgo: 10, current: 45_300) else { return XCTFail("late by miles") }
        guard case .ok(4000?, _?) = due(each, lastDaysAgo: 10, current: 41_000) else { return XCTFail() }
    }

    /// The miles cannot be counted, so the needle does not stand on OK.
    func testMissingMileageIsSaidAndNeverOK() {
        var car = SavedVehicle(vehicle: a4, lastOilChangeDate: now.addingTimeInterval(-10 * day), lastOilChangeMileage: 40_000)
        car.serviceIntervals[ServiceType.oilChange.rawValue] = ServiceInterval(miles: 5000, months: 6)
        let oil = ServiceReminder.list(for: car, currentMileage: nil, now: now)[0]
        XCTAssertTrue(oil.text(for: car, units: miles, now: now).hasSuffix("by your interval. Mileage unavailable"))
        XCTAssertNil(oil.zone(for: car, now: now))
    }

    // MARK: In words

    func testEveryDueFigureSaysWhoseIntervalItIs() {
        let date = now
        let all: [ServiceDue] = [.ok(miles: 4200, date: nil), .ok(miles: 4200, date: date), .ok(miles: nil, date: date), .dueSoon(miles: 480, date: nil),
                                 .dueSoon(miles: 480, date: date), .dueSoon(miles: nil, date: date), .overdue(miles: 1240, since: nil),
                                 .overdue(miles: nil, since: date), .overdue(miles: 1240, since: date)]
        for due in all { XCTAssertTrue(due.text(units: miles).contains("your interval"), due.text(units: miles)) }
        XCTAssertEqual(all[0].text(units: miles), "4,200 miles left, by your interval")
        XCTAssertEqual(all[3].text(units: miles), "Due in 480 miles, by your interval")
        XCTAssertEqual(all[6].text(units: miles), "1,240 miles past your interval")
        XCTAssertEqual(ServiceDue.dueSoon(miles: 1000, date: nil).text(units: km), "Due in 1,609 km, by your interval")
        // None is told by color alone.
        let states: [ServiceDue] = [.noInterval, .notLogged, .noMileage, .ok(miles: 1, date: nil), .dueSoon(miles: 1, date: nil), .overdue(miles: 1, since: nil)]
        XCTAssertEqual(Set(states.map { $0.text(units: miles) }).count, states.count)
    }

    func testTheOilFigureSaysItToo() {
        var car = SavedVehicle(vehicle: a4, currentMileage: 41_000, lastOilChangeDate: Date(), lastOilChangeMileage: 40_000)
        car.serviceIntervals[ServiceType.oilChange.rawValue] = ServiceInterval(miles: 5000)
        XCTAssertEqual(car.oilFigure(miles).value, "4,000 mi")
        XCTAssertEqual(car.oilFigure(miles).caption, "Left, by your interval")
        XCTAssertEqual(car.oilSentence(miles), "4,000 miles left, by your interval")
        car.currentMileage = 46_000
        XCTAssertEqual(car.oilFigure(miles).caption, "Past your interval")
        XCTAssertTrue(car.isOilChangeOverdue)
    }

    // MARK: Suggestions

    func testACommonIntervalIsOnlyEverASuggestion() async {
        XCTAssertEqual(ServiceInterval.common(for: .oilChange), ServiceInterval(miles: 5000, months: 6, isCommon: true))
        for type in [ServiceType.transmission, .coolant, .sparkPlugs, .other] { XCTAssertNil(ServiceInterval.common(for: type)) }
        let store = makeStore()
        store.saveVehicle(a4)
        ServiceSaving.logOilChange(date: Date(), miles: 1000, for: store.savedVehicles[0].id, in: store)
        XCTAssertTrue(store.savedVehicles[0].serviceIntervals.isEmpty, "Logging a service sets no interval")
    }

    func testTypingOverACommonIntervalMakesItTheOwners() {
        var entry = IntervalEntry(.common(for: .oilChange))
        XCTAssertTrue(entry.interval!.isCommon)
        entry.distance = "7500"
        entry.isCommon = false
        XCTAssertEqual(entry.interval, ServiceInterval(miles: 7500, months: 6))
    }

    // MARK: Typed

    func testTheFormTakesMilesOrMonthsOrBoth() {
        var entry = IntervalEntry()
        XCTAssertNil(entry.interval)
        entry.distance = "7,500"
        XCTAssertEqual(entry.interval, ServiceInterval(miles: 7500))
        entry.months = "12"
        XCTAssertEqual(entry.interval, ServiceInterval(miles: 7500, months: 12))
        entry.distance = ""
        XCTAssertEqual(entry.interval, ServiceInterval(months: 12))
    }

    func testTheFormRefusesTheRest() {
        for bad in ["0", "-1", "1.5", "5k", "999999"] {
            var entry = IntervalEntry()
            entry.distance = bad
            XCTAssertNotNil(entry.distanceError, bad)
            XCTAssertNil(entry.interval, bad)
        }
        for bad in ["0", "1.5", "x", "241"] {
            var entry = IntervalEntry()
            entry.months = bad
            XCTAssertNotNil(entry.monthsError, bad)
            XCTAssertNil(entry.interval, bad)
        }
    }

    func testKilometersComeBackAsTyped() throws {
        var entry = IntervalEntry(useMetric: true)
        entry.distance = "8000"
        let interval = try XCTUnwrap(entry.interval)
        XCTAssertEqual(interval.miles!, 8000 / 1.60934, accuracy: 0.001)
        XCTAssertEqual(interval.text(km), "8,000 km")
        XCTAssertEqual(IntervalEntry(interval, useMetric: true).distance, "8000")
    }

    // MARK: Kept

    func testAnIntervalIsKeptWithItsCarOnly() async {
        let store = makeStore()
        store.saveVehicle(a4)
        store.saveVehicle(VehicleInfo(year: "2014", make: "Toyota", model: "Land Cruiser"))
        let id = store.savedVehicles.first { $0.vehicle.model == "A4" }!.id
        store.setInterval(ServiceInterval(miles: 10_000, months: 12), for: .oilChange, of: id)
        store.saveVehicle(a4)   // a new scan of it
        let again = makeStore()
        XCTAssertEqual(again.savedVehicles.first { $0.id == id }?.interval(for: .oilChange), ServiceInterval(miles: 10_000, months: 12))
        XCTAssertNil(again.savedVehicles.first { $0.id != id }?.interval(for: .oilChange))
        again.setInterval(nil, for: .oilChange, of: id)
        XCTAssertTrue(makeStore().savedVehicles.allSatisfy { $0.serviceIntervals.isEmpty })
    }

    func testCarsSavedBeforeThisStillLoad() async throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode([SavedVehicle(vehicle: a4, currentMileage: 9)])) as? [[String: Any]])
        XCTAssertNotNil(json[0].removeValue(forKey: "serviceIntervals"))
        defaults.set(try JSONSerialization.data(withJSONObject: json), forKey: "savedVehicles")
        let store = makeStore()
        XCTAssertEqual(store.savedVehicles.map(\.currentMileage), [9])
        XCTAssertTrue(store.savedVehicles[0].serviceIntervals.isEmpty)
        XCTAssertTrue(store.setAside.isEmpty)
    }

    func testAServiceThisVersionDoesNotKnowKeepsItsInterval() async throws {
        var car = SavedVehicle(vehicle: a4)
        car.serviceIntervals["Timing Belt"] = ServiceInterval(miles: 90_000)
        defaults.set(try JSONEncoder().encode([car]), forKey: "savedVehicles")
        let store = makeStore()
        store.updateMileage(for: car.id, mileage: 5)
        XCTAssertEqual(makeStore().savedVehicles[0].serviceIntervals["Timing Belt"]?.miles, 90_000)
    }

    func testIntervalsAreInABackupAndComeBack() async throws {
        let store = makeStore(), records = VehicleRecordStore(store: store, defaults: defaults)
        store.saveVehicle(a4)
        store.setInterval(ServiceInterval(months: 12), for: .coolant, of: store.savedVehicles[0].id)
        let held = try records.read()
        XCTAssertEqual(held.vehicles[0]["serviceIntervals"]?["Coolant Flush"]?["months"]?.number, 12)
        store.setInterval(nil, for: .coolant, of: store.savedVehicles[0].id)
        // Added to a car that is here without one.
        let (merged, _) = AppData.merged(try records.read(), held)
        try records.replace(with: merged)
        XCTAssertEqual(makeStore().savedVehicles[0].interval(for: .coolant), ServiceInterval(months: 12))
        // One that is here wins.
        store.setInterval(ServiceInterval(months: 24), for: .coolant, of: store.savedVehicles[0].id)
        XCTAssertEqual(AppData.merged(try records.read(), held).0.vehicles[0]["serviceIntervals"]?["Coolant Flush"]?["months"]?.number, 24)
    }

    // MARK: Notices

    func testNoticesComeOnlyFromTheOwnersInterval() {
        var car = SavedVehicle(vehicle: a4, currentMileage: 44_800, lastOilChangeDate: now.addingTimeInterval(-10 * day), lastOilChangeMileage: 40_000)
        car.serviceHistory = [ServiceRecord(type: .tireRotation, date: now, mileage: 44_700)]
        car.serviceIntervals[ServiceType.oilChange.rawValue] = ServiceInterval(miles: 5000)
        car.serviceIntervals[ServiceType.tireRotation.rawValue] = ServiceInterval(miles: 500)
        let all = ServiceNotice.all(for: car, useMetric: false, now: now)
        XCTAssertEqual(all.map(\.title), ["Oil change coming up", "Tire rotation coming up"])
        XCTAssertTrue(all.allSatisfy { $0.body.contains("by the interval you set") })
        XCTAssertEqual(Set(all.map(\.identifier)).count, 2)
        car.vehicle.isSample = true
        XCTAssertEqual(ServiceNotice.all(for: car, useMetric: false, now: now), [])
    }

    func testADatedNoticeComesAWeekBefore() throws {
        let last = try XCTUnwrap(Calendar.current.date(byAdding: .month, value: -6, to: now.addingTimeInterval(10 * day)))
        var car = SavedVehicle(vehicle: a4, lastOilChangeDate: last, lastOilChangeMileage: 1)
        car.serviceIntervals[ServiceType.oilChange.rawValue] = ServiceInterval(months: 6)
        let all = ServiceNotice.all(for: car, useMetric: false, now: now)
        XCTAssertEqual(all.count, 1)
        XCTAssertNotNil(all[0].date)
    }

    /// No number of miles or months is left in what decides that something is due.
    func testNoFixedIntervalIsLeftInTheSource() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "ClearDrive")
        for file in ["Views/Forms/ServiceLogic.swift", "Services/VehicleStore.swift"] {
            let url = root.appending(path: file)
            try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "The source is not on this machine.")
            let text = try String(contentsOf: url, encoding: .utf8)
            for fixed in ["5000", "5_000", "7500", "7_500", "30000", "30_000", "15000", "15_000"] { XCTAssertFalse(text.contains(fixed), "\(file) \(fixed)") }
        }
    }
}
