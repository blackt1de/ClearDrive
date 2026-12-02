//
//  AppScreensTests.swift
//  ClearDriveTests
//

import SwiftUI
import XCTest
@testable import ClearDrive

private func vehicle(_ model: String = "A4", trim: String? = "Prestige", vin: String? = nil, make: String = "Audi", year: String = "2025") -> VehicleInfo {
    VehicleInfo(vin: vin, year: year, make: make, model: model, trim: trim)
}

@MainActor
private func scan(_ car: VehicleInfo, _ rating: SafetyRating = .safe, _ codes: [String] = [], at seconds: Double = 0, image: String? = nil) -> ScanResult {
    var result = ScanResult(vehicle: car, codes: codes.map { DTCCode(code: $0, description: "", severity: nil) }, safetyRating: rating,
                            timestamp: Date(timeIntervalSince1970: 1_790_000_000 + seconds))
    result.vehicleImageURL = image
    return result
}

/// A store and photos of its own, thrown away after each test.
@MainActor
class StoreTestCase: XCTestCase {
    var defaults: UserDefaults!
    var photos: CarPhotoStore!
    var folder: URL!
    private var suite = ""

    override func setUp() async throws {
        suite = "AppScreensTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        folder = FileManager.default.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        photos = CarPhotoStore(directory: folder)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    func makeStore() -> VehicleStore { VehicleStore(defaults: defaults, photos: photos) }

    /// A picture a car photo can be, saved as a file.
    func picture(_ name: String, canvas: CGSize = CGSize(width: 900, height: 420), car: CGRect = CGRect(x: 60, y: 60, width: 780, height: 340)) throws -> URL {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: canvas, format: format).image { context in
            UIColor.gray.setFill()
            context.cgContext.fill(car)
        }
        let file = folder.appending(path: "\(name).png")
        try image.pngData()!.write(to: file)
        return file
    }
}

// MARK: - A scan's progress

@MainActor
final class ScanProgressTests: XCTestCase {
    func testNothingIsDoneUntilAStageReturns() async {
        let progress = ScanProgress(stages: ScanProgress.throughAdapter)
        XCTAssertEqual(progress.fraction, 0)
        XCTAssertEqual(progress.current, .adapter)
        XCTAssertFalse(progress.isComplete)
    }

    func testOnlyTheStageUnderWayFinishesAndOnlyOnce() async {
        var progress = ScanProgress(stages: ScanProgress.throughAdapter)
        XCTAssertFalse(progress.finish(.codes, "2 found"))
        XCTAssertEqual(progress.fraction, 0)
        XCTAssertTrue(progress.finish(.adapter, "Connected"))
        XCTAssertFalse(progress.finish(.adapter, "Again"))
        XCTAssertEqual(progress.found(.adapter), "Connected")
        XCTAssertEqual(progress.fraction, 0.2, accuracy: 0.0001)
    }

    func testTheScaleIsFullOnlyWithEveryStageDone() async {
        var progress = ScanProgress(stages: ScanProgress.throughAdapter)
        for stage in ScanProgress.throughAdapter.dropLast() { progress.finish(stage, "") }
        XCTAssertLessThan(progress.fraction, 1)
        progress.finish(.diagnosis, "Done")
        XCTAssertEqual(progress.fraction, 1)
        XCTAssertTrue(progress.isComplete)
    }

    func testAnyListOfStagesWorks() async {
        var progress = ScanProgress(stages: [.codes, .readings, .diagnosis])
        progress.finish(.codes, "")
        XCTAssertEqual(progress.fraction, 1 / 3, accuracy: 0.0001)
    }

    func testChoosingTheCarIsLeftOutOfTheTime() async {
        let start = Date(timeIntervalSince1970: 0)
        var progress = ScanProgress(stages: ScanProgress.throughAdapter, started: start)
        progress.leaveOut(20)
        XCTAssertEqual(progress.started, start.addingTimeInterval(20))
        progress.leaveOut(-5)
        XCTAssertEqual(progress.started, start.addingTimeInterval(20))
    }

    func testElapsedTime() async {
        XCTAssertEqual(ScanProgress.elapsed(0), "0:00")
        XCTAssertEqual(ScanProgress.elapsed(74.9), "1:14")
        XCTAssertEqual(ScanProgress.elapsed(-3), "0:00")
        XCTAssertTrue(ScanProgress.note(for: .diagnosis, elapsed: 40).contains("2 minutes"))
    }
}

/// The adapter and the server, saying what a test tells them to.
@MainActor
private final class FakeCar: ScanAdapter, ScanServer {
    var ready = true
    var vin: String? = "WAUTESTVIN0000001"
    var codes: [String]? = []
    var pending: [String]? = []
    var readings: CarReadings?
    var sentReadings: CarReadings?
    var error: Error?
    var engine: String? = "2.0L"
    var trims: [TrimOption] = []
    var calls: [String] = []
    var sent: [String] = []
    nonisolated deinit {}

    var isReady: Bool { ready }
    func readVIN() async -> String? { calls.append("vin"); return vin }
    func readDTCs() async -> [String]? { calls.append("stored"); return codes }
    func readPendingDTCs() async -> [String]? { calls.append("pending"); return pending }
    func readLiveData() async -> (rpm: Int?, speed: Int?, coolant: Int?, odometer: Double?, fuelLevel: Int?) { calls.append("live"); return (700, 0, nil, nil, nil) }
    func captureReadings(hasCodes: Bool, pendingCodes: [String]?, rpm: Int?, speed: Int?) async -> CarReadings? {
        calls.append("readings")
        return readings
    }
    func decodeVIN(_ vin: String) async throws -> VehicleInfo {
        calls.append("decode")
        var car = vehicle(vin: vin)
        car.engine = engine
        return car
    }
    func getTrims(year: String, make: String, model: String) async throws -> [TrimOption] { calls.append("trims"); return trims }
    func interpretOBDData(vehicle: VehicleInfo, trimId: String?, codes: [String], rpm: Int?, speed: Int?, coolantTemp: Int?,
                          readings: CarReadings?, color: String?, transmission: String?) async throws -> ScanResult {
        calls.append("interpret")
        sent = codes.sorted()
        sentReadings = readings
        if let error { throw error }
        return scan(vehicle, .caution, codes)
    }
    func performFullScan(vehicle: VehicleInfo, trimId: String?, color: String?, transmission: String?) async throws -> ScanResult {
        calls.append("full")
        if let error { throw error }
        return scan(vehicle)
    }
}

@MainActor
final class ScanSessionTests: XCTestCase {
    private func settle(_ session: ScanSession) async {
        for _ in 0..<300 where session.phase == .running || session.isLookingUp { try? await Task.sleep(for: .milliseconds(5)) }
    }

    private func trims(_ json: String) throws -> [TrimOption] { try JSONDecoder().decode([TrimOption].self, from: Data(json.utf8)) }

    func testReadsAndRequestsInTheirOrder() async {
        let car = FakeCar()
        car.codes = ["P0420"]; car.pending = ["P0420", "P0300"]
        let session = ScanSession(adapter: car, server: car)
        session.start(isConnected: true)
        await settle(session)
        XCTAssertEqual(car.calls, ["vin", "decode", "trims", "stored", "pending", "live", "readings", "interpret"])
        XCTAssertEqual(car.sent, ["P0300", "P0420"])
        XCTAssertEqual(session.phase, .finished)
        XCTAssertEqual(session.progress.found(.readings), "2 of 5 read")
        XCTAssertTrue(session.progress.isComplete)
    }

    func testCodesThatCouldNotBeReadAreNeverNoCodes() async {
        let car = FakeCar()
        car.codes = nil
        let session = ScanSession(adapter: car, server: car)
        session.start(isConnected: true)
        await settle(session)
        XCTAssertEqual(session.phase, .failed(.codesUnread))
        XCTAssertEqual(car.calls, ["vin", "decode", "trims", "stored"], "Nothing is sent")
        XCTAssertNil(session.progress.found(.codes))
        XCTAssertNil(session.result)
    }

    func testPendingCodesThatCouldNotBeReadAreNotCalledNone() async {
        let car = FakeCar()
        car.pending = nil
        car.readings = CarReadings()
        car.readings?.mileage = 12
        let session = ScanSession(adapter: car, server: car)
        session.start(isConnected: true)
        await settle(session)
        XCTAssertEqual(session.progress.found(.codes), "None stored")
        XCTAssertEqual(car.sentReadings?.mileage, 12)
        XCTAssertEqual(ScanSession.found(codes: 0, pendingWereRead: true), "None reported")
        XCTAssertEqual(ScanSession.found(codes: 2, pendingWereRead: false), "2 found")
    }

    func testAVINFindsTheCarWithoutTheAdapter() async {
        let car = FakeCar()
        car.ready = false
        let session = ScanSession(adapter: car, server: car)
        session.enterByHand(adding: true)
        session.useVIN("WAUTESTVIN0000001")
        await settle(session)
        XCTAssertEqual(car.calls, ["decode", "trims"], "Adding a car scans nothing")
        guard case .named(let found) = session.phase else { return XCTFail("Should name the car") }
        XCTAssertEqual(found.vin, "WAUTESTVIN0000001")
    }

    func testNoAdapterIsNeverAScan() async {
        let car = FakeCar()
        car.ready = false
        let session = ScanSession(adapter: car, server: car)
        session.start(isConnected: false)
        XCTAssertEqual(session.phase, .failed(.noAdapter))
        XCTAssertTrue(car.calls.isEmpty)
        session.start(isConnected: true)
        XCTAssertEqual(session.phase, .failed(.adapterNotStarted))
    }

    func testTheServersRefusalIsNotAResult() async throws {
        XCTAssertNotNil(APIError.refusal(in: Data(#"{"error":"No adapter","error_code":"no_adapter"}"#.utf8)))
        XCTAssertNil(APIError.refusal(in: Data(#"{"codes":[],"vehicle":"A4","safety_level":"SAFE"}"#.utf8)))
        XCTAssertNil(APIError.refusal(in: Data("not json".utf8)))
        let car = FakeCar()
        car.ready = false
        car.error = APIError.noAdapter
        car.trims = try trims(#"[{"id":"1","name":"Prestige"}]"#)
        let session = ScanSession(adapter: car, server: car)
        session.enterByHand(CarEntry(year: "2025", make: "Audi", model: "A4"))
        session.lookUp()
        await settle(session)
        session.chose(.init(trim: car.trims[0]))
        await settle(session)
        XCTAssertEqual(session.phase, .failed(.noAdapter))
        XCTAssertNil(session.result)
    }

    func testFailuresSayWhatHappened() async {
        for (error, failure) in [(URLError(.notConnectedToInternet), ScanSession.Failure.offline), (URLError(.networkConnectionLost), .offline)] {
            let car = FakeCar()
            car.error = error
            let session = ScanSession(adapter: car, server: car)
            session.start(isConnected: true)
            await settle(session)
            XCTAssertEqual(session.phase, .failed(failure))
        }
        let silent = FakeCar()
        silent.vin = nil
        let session = ScanSession(adapter: silent, server: silent)
        session.start(isConnected: true)
        await settle(session)
        XCTAssertEqual(session.phase, .failed(.noVIN))
    }

    func testCancellingKeepsNothing() async {
        let car = FakeCar()
        let session = ScanSession(adapter: car, server: car)
        session.start(isConnected: true)
        session.cancel()
        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(session.phase, .idle)
        XCTAssertNil(session.result)
        XCTAssertFalse(car.calls.contains("interpret"))
    }

    func testTheTrimIsAskedOnlyWhenTheVINDoesNotSay() async throws {
        let car = FakeCar()
        car.engine = nil
        car.trims = try trims(#"[{"id":"1","name":"Prestige"},{"id":"2","name":"Premium"}]"#)
        let session = ScanSession(adapter: car, server: car)
        session.start(isConnected: true)
        await settle(session)
        guard case .choosing(let choice) = session.phase else { return XCTFail("Should ask") }
        XCTAssertTrue(choice.asksTrim)
        XCTAssertFalse(choice.isAnswered(trim: nil, body: nil, transmission: nil))
        session.chose(.init(trim: car.trims[1]))
        await settle(session)
        XCTAssertEqual(session.result?.vehicle.trim, "Premium")
        XCTAssertEqual(session.result?.vehicle.vin, "WAUTESTVIN0000001")
    }
}

// MARK: - Navigation

@MainActor
final class NavigationStateTests: XCTestCase {
    func testATabIsKeptOnceOpened() async {
        var tabs = TabState()
        XCTAssertEqual(tabs.opened, [.car])
        XCTAssertTrue(tabs.select(.history))
        XCTAssertTrue(tabs.select(.car))
        XCTAssertEqual(tabs.opened, [.car, .history])
    }

    func testWarmingATabDoesNotBringItToTheFront() async {
        var tabs = TabState()
        tabs.warm(.history)
        XCTAssertEqual(tabs.selected, .car)
        XCTAssertTrue(tabs.opened.contains(.history))
    }

    func testSelectingTheSameTabAgainIsCounted() async {
        var tabs = TabState()
        XCTAssertFalse(tabs.select(.car))
        XCTAssertEqual(tabs.reselected, 1)
        XCTAssertEqual(tabs.selected, .car)
    }

    func testTheCapsuleIsAwayForEachTabOnItsOwn() async {
        var tabs = TabState()
        tabs.set(.scan, true, for: .car)
        XCTAssertTrue(tabs.isCapsuleAway)
        tabs.select(.garage)
        XCTAssertFalse(tabs.isCapsuleAway)
        tabs.select(.car)
        XCTAssertTrue(tabs.isCapsuleAway)
        tabs.set(.scan, false, for: .car)
        XCTAssertFalse(tabs.isCapsuleAway)
    }

    func testComingBackToATabBringsTheCapsuleBack() async {
        var tabs = TabState()
        tabs.set(.scrolledDown, true, for: .car)
        tabs.select(.garage)
        tabs.select(.car)
        XCTAssertFalse(tabs.isCapsuleAway)
    }

    func testScrollingDownHidesAndUpShows() async {
        var hide = ScrollHide()
        for y in stride(from: CGFloat(0), through: 80, by: 8) { hide.moved(to: y, longest: 600) }
        XCTAssertTrue(hide.isHidden)
        for y in stride(from: CGFloat(80), through: 40, by: -8) { hide.moved(to: y, longest: 600) }
        XCTAssertFalse(hide.isHidden)
    }

    func testAWobbleOrAShortPageHidesNothing() async {
        var hide = ScrollHide()
        for y in [0, 12, 20, 14, 22, 16] as [CGFloat] { hide.moved(to: y, longest: 600) }
        XCTAssertFalse(hide.isHidden)
        for y in [0, 20, 40, 55] as [CGFloat] { hide.moved(to: y, longest: 50) }
        XCTAssertFalse(hide.isHidden)
    }

    func testEveryTabHasAName() async {
        XCTAssertEqual(AppTab.allCases.map(\.name), ["Car", "Garage", "History", "Settings"])
        for tab in AppTab.allCases {
            XCTAssertNotNil(UIImage(systemName: tab.symbol(isSelected: true)))
            XCTAssertNotNil(UIImage(systemName: tab.symbol(isSelected: false)))
        }
    }
}

// MARK: - Engine speed on the scale

@MainActor
final class EngineScaleTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000)

    func testZeroToEightThousandOnTheScale() async {
        XCTAssertEqual(EngineGauge.angle(0), 212)
        XCTAssertEqual(EngineGauge.angle(4_000), 270)
        XCTAssertEqual(EngineGauge.angle(8_000), 328)
        XCTAssertEqual(EngineGauge.angle(12_000), 328)
        XCTAssertEqual(EngineGauge.place(-50), 0)
    }

    func testAnOldReadingIsUnavailable() async {
        var gauge = EngineGauge()
        gauge.receive(750, at: now)
        XCTAssertEqual(gauge.reading(at: now.addingTimeInterval(2)), 750)
        XCTAssertNil(gauge.reading(at: now.addingTimeInterval(3.1)))
        XCTAssertEqual(ScaleLook.engine(nil).needleShown, 0)
    }

    func testAMissedReadingIsNotAStoppedEngine() async {
        var gauge = EngineGauge()
        gauge.receive(750, at: now)
        gauge.receive(nil, at: now.addingTimeInterval(1))
        XCTAssertEqual(gauge.reading(at: now.addingTimeInterval(1)), 750)
        gauge.receive(0, at: now.addingTimeInterval(2))
        XCTAssertEqual(gauge.reading(at: now.addingTimeInterval(2)), 0)
        gauge.receive(.nan, at: now.addingTimeInterval(2.5))
        XCTAssertEqual(gauge.reading(at: now.addingTimeInterval(2.5)), 0)
    }

    func testNotEnoughDataHasNoNeedle() async {
        XCTAssertEqual(ScaleLook.verdict(.insufficientData).needleShown, 0)
        XCTAssertEqual(ScaleLook.verdict(nil).needleShown, 0)
        for rating in [SafetyRating.safe, .caution, .critical] {
            XCTAssertEqual(ScaleLook.verdict(rating).needleShown, 1)
            XCTAssertEqual(ScaleLook.verdict(rating).lit(rating), 1)
        }
    }

    func testBetweenTwoCarsTheNeedleNeverPointsAtAVerdictNeitherHas() async {
        let between = ScaleLook.between(.verdict(.safe), .verdict(nil), 0.5)
        XCTAssertEqual(between.needle, VerdictScale.needleAngle(for: .safe))
        XCTAssertEqual(ScaleLook.between(.verdict(.safe), .verdict(.critical), 0.5).lit(.caution), 0)
    }
}

// MARK: - Ownership, identity and history

@MainActor
final class OwnershipTests: StoreTestCase {
    func testAScanOfAnUnknownCarGoesToHistoryOnly() async {
        let store = makeStore()
        store.recordScan(scan(vehicle()))
        XCTAssertTrue(store.garage.isEmpty)
        XCTAssertEqual(store.scanHistory.count, 1)
        XCTAssertTrue(store.offersToAdd(vehicle()))
    }

    func testAddingAndTurningDown() async {
        let store = makeStore()
        let mine = scan(vehicle()), theirs = scan(vehicle("Golf", trim: nil, make: "Volkswagen"))
        [mine, theirs].forEach { store.recordScan($0) }
        store.addToGarage(mine)
        store.rememberNotMine(theirs.vehicle)
        XCTAssertEqual(store.garage.map(\.vehicle.model), ["A4"])
        XCTAssertFalse(store.offersToAdd(mine.vehicle))
        XCTAssertFalse(store.offersToAdd(theirs.vehicle))
        XCTAssertFalse(makeStore().offersToAdd(theirs.vehicle), "It is remembered")
    }

    func testAddingTwiceIsOneCar() async {
        let store = makeStore()
        let first = store.addToGarage(scan(vehicle(vin: "V1")))
        XCTAssertEqual(store.addToGarage(scan(vehicle(vin: "V1"), at: 10)).id, first.id)
        XCTAssertEqual(store.garage.count, 1)
    }

    func testCarsSavedBeforeOwnershipAreMine() async throws {
        let old = SavedVehicle(vehicle: vehicle())
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode([old])) as? [[String: Any]])
        json[0].removeValue(forKey: "isMine")
        json[0].removeValue(forKey: "codeClears")
        defaults.set(try JSONSerialization.data(withJSONObject: json), forKey: "savedVehicles")
        let store = makeStore()
        XCTAssertEqual(store.garage.map(\.id), [old.id])
        XCTAssertTrue(store.garage[0].codeClears.isEmpty)
    }

    func testVINDecidesWhenBothHaveOne() async {
        XCTAssertTrue(vehicle(vin: "abc ").isSameVehicle(as: vehicle("Other", vin: "ABC")))
        XCTAssertFalse(vehicle(vin: "ABC").isSameVehicle(as: vehicle(vin: "DEF")))
        XCTAssertTrue(vehicle(vin: "ABC").isSameVehicle(as: vehicle()))
        XCTAssertTrue(vehicle(vin: "").isSameVehicle(as: vehicle(vin: "ABC")))
    }

    func testWithoutAVINTheTrimCounts() async {
        XCTAssertFalse(vehicle(trim: "Prestige").isSameVehicle(as: vehicle(trim: "Premium")))
        XCTAssertFalse(vehicle(trim: nil).isSameVehicle(as: vehicle(trim: "Premium")))
        XCTAssertTrue(vehicle(trim: "PRESTIGE ").isSameVehicle(as: vehicle(trim: "prestige")))
    }

    func testTwoAlikeCarsAreNotGuessedBetween() async {
        let store = makeStore()
        store.addToGarage(scan(vehicle(vin: "V1")))
        store.addToGarage(scan(vehicle(vin: "V2")))
        XCTAssertEqual(store.garage.count, 2)
        XCTAssertNil(store.garage.owner(of: vehicle()))
        XCTAssertEqual(store.garage.owner(of: vehicle(vin: "V2"))?.vehicle.vin, "V2")
        XCTAssertNil(store.garage.owner(of: vehicle(vin: "V3")))
        // Nor is a report given one of their photos.
        XCTAssertNil(store.savedVehicles.vehicle(of: scan(vehicle())))
    }

    func testAScanWithoutAVINKeepsTheCarsVIN() async {
        let store = makeStore()
        store.addToGarage(scan(vehicle(vin: "V1")))
        store.recordScan(scan(vehicle(), .caution, at: 5))
        XCTAssertEqual(store.garage.count, 1)
        XCTAssertEqual(store.garage[0].vehicle.vin, "V1")
        XCTAssertEqual(store.garage[0].lastScanResult?.safetyRating, .caution)
    }

    func testOtherCarsNeverPushOutAGarageCarsScans() async {
        let store = makeStore()
        store.addToGarage(scan(vehicle(vin: "MINE")))
        for n in 0..<5 { store.recordScan(scan(vehicle(vin: "MINE"), at: Double(n))) }
        for n in 0..<150 { store.recordScan(scan(vehicle("Golf", vin: "OTHER\(n)"), at: 100 + Double(n))) }
        XCTAssertEqual(store.scanHistory.filter { $0.vehicle.vin == "MINE" }.count, 5)
        XCTAssertEqual(store.scanHistory.filter { $0.vehicle.vin != "MINE" }.count, VehicleStore.keptForOthers)
    }

    func testOneGarageCarsScansDoNotPushOutAnothers() async {
        let store = makeStore()
        store.addToGarage(scan(vehicle(vin: "A")))
        store.addToGarage(scan(vehicle("Q5", vin: "B")))
        store.recordScan(scan(vehicle("Q5", vin: "B")))
        for n in 0..<130 { store.recordScan(scan(vehicle(vin: "A"), at: Double(n))) }
        XCTAssertEqual(store.scanHistory.filter { $0.vehicle.vin == "B" }.count, 1)
        XCTAssertEqual(store.scanHistory.filter { $0.vehicle.vin == "A" }.count, VehicleStore.keptPerCar)
        XCTAssertEqual(store.scanHistory.filter { $0.vehicle.vin == "A" }.first?.timestamp, Date(timeIntervalSince1970: 1_790_000_129), "The newest are kept")
    }

    func testHistoryByMonthAndCar() async {
        let day = 86_400.0
        let scans = [scan(vehicle(vin: "A"), .safe, at: 0), scan(vehicle("Q5", vin: "B"), .critical, at: 20 * day), scan(vehicle(vin: "A"), .caution, at: 21 * day)]
        let months = ScanTimeline.months(scans)
        XCTAssertEqual(months.count, 2)
        XCTAssertEqual(months[0].scans.map(\.safetyRating), [.caution, .critical])
        XCTAssertEqual(ScanTimeline.cars(in: scans).map(\.model), ["A4", "Q5"])
        XCTAssertEqual(ScanTimeline.filter(scans, car: vehicle(vin: "A"), rating: nil).count, 2)
        XCTAssertEqual(ScanTimeline.filter(scans, car: nil, rating: .critical).map(\.vehicle.model), ["Q5"])
        XCTAssertEqual(ScanTimeline.codeLine(scan(vehicle(), .insufficientData)), "No codes reported")
    }
}

// MARK: - One car on screen

@MainActor
final class CarSubjectTests: StoreTestCase {
    private func subject(of result: ScanResult, _ store: VehicleStore) -> CarSubject { CarSubject(result, garage: store.garage, photos: photos) }

    func testAnotherTrimOrVINSharesNoPictureAndNoScan() async throws {
        let store = makeStore()
        store.addToGarage(scan(vehicle(trim: "Prestige", vin: "V1"), .critical, ["P0420"], image: try picture("one").absoluteString))
        try Data([1]).write(to: photos.file(for: store.garage[0].id))
        for other in [vehicle(trim: "Premium"), vehicle(trim: "Prestige", vin: "V2"), vehicle(trim: nil)] {
            let found = subject(of: scan(other), store)
            XCTAssertNil(found.saved)
            XCTAssertNil(found.owner)
            XCTAssertTrue(found.sources.isEmpty)
            XCTAssertEqual(found.vehicle, other)
            XCTAssertTrue(store.scanHistory.allSatisfy { !$0.vehicle.isSameVehicle(as: other) || $0.vehicle == other })
        }
        let same = subject(of: scan(vehicle(trim: "Prestige", vin: "V1")), store)
        XCTAssertNotNil(same.owner)
        XCTAssertEqual(same.sources.count, 2)
    }

    func testASavedCarsPictureScanAndNameAreItsOwn() async throws {
        let store = makeStore()
        store.addToGarage(scan(vehicle(vin: "V1"), .safe, image: try picture("one").absoluteString))
        store.addToGarage(scan(vehicle("Q5", trim: nil, vin: "V2"), .critical, ["P0300"]))
        let deck = CarDeck()
        deck.update(store, photos)
        XCTAssertEqual(deck.garage.count, 2)
        for car in deck.garage {
            XCTAssertEqual(car.vehicle.vin, car.scan?.vehicle.vin)
            XCTAssertEqual(car.vehicle.vin, car.saved?.vehicle.vin)
        }
        XCTAssertTrue(deck.garage.first { $0.vehicle.model == "Q5" }!.sources.isEmpty)
        XCTAssertFalse(deck.garage.first { $0.vehicle.model == "A4" }!.sources.isEmpty)
    }

    func testGoingToACarWithoutAPhotoShowsNoPhoto() async throws {
        let store = makeStore()
        store.addToGarage(scan(vehicle(vin: "V1"), image: try picture("one").absoluteString))
        store.addToGarage(scan(vehicle("Q5", trim: nil, vin: "V2")))
        let deck = CarDeck(), pictures = CarPictures()
        deck.update(store, photos)
        let with = try XCTUnwrap(deck.garage.first { $0.vehicle.model == "A4" }), without = try XCTUnwrap(deck.garage.first { $0.vehicle.model == "Q5" })
        await pictures.load(with)
        XCTAssertNotNil(pictures.photo(with))
        await pictures.load(without)
        XCTAssertNil(pictures.photo(without))
        XCTAssertTrue(pictures.phase(without).isLettered)
        // Nor does the report of the second car get the first one's picture.
        XCTAssertNil(without.illustrated(scan(without.vehicle)).vehicleImageURL)
    }

    func testASlowPhotoDoesNotLandOnAnotherCar() async throws {
        let file = try picture("slow", canvas: CGSize(width: 2400, height: 1100), car: CGRect(x: 100, y: 100, width: 2200, height: 900))
        let a = CarSubject(scan(vehicle(vin: "A"), image: file.absoluteString), garage: [], photos: photos)
        let b = CarSubject(scan(vehicle("Q5", vin: "B")), garage: [], photos: photos)
        XCTAssertNotEqual(a.pictureKey, b.pictureKey)
        let pictures = CarPictures()
        async let loading: Void = pictures.load(a)
        await pictures.load(b)
        XCTAssertNil(pictures.photo(b))
        await loading
        XCTAssertNotNil(pictures.photo(a))
        XCTAssertNil(pictures.photo(b))
    }

    func testANewPhotoOfTheSameCarIsANewPicture() async throws {
        let store = makeStore()
        store.addToGarage(scan(vehicle(vin: "V1")))
        let before = CarSubject(store.garage[0], photos: photos)
        try Data([1]).write(to: photos.file(for: store.garage[0].id))
        let after = CarSubject(store.garage[0], photos: photos)
        XCTAssertNotEqual(before.pictureKey, after.pictureKey)
        XCTAssertEqual(before.id, after.id)
    }

    func testTheVisitorIsShownOnlyWithAnEmptyGarage() async {
        let store = makeStore(), deck = CarDeck()
        store.recordScan(scan(vehicle("Golf", trim: nil)))
        deck.update(store, photos)
        XCTAssertEqual(deck.home.map(\.vehicle.model), ["Golf"])
        XCTAssertFalse(deck.home[0].isMine)
        store.addToGarage(scan(vehicle()))
        deck.update(store, photos)
        XCTAssertNil(deck.visitor)
        XCTAssertEqual(deck.home.map(\.vehicle.model), ["A4"])
    }

    func testEveryFixturesWordsAreOfItsOwnCarAndMarkedSynthetic() async {
        let cars = [AppFixtures.a4, AppFixtures.landCruiser, AppFixtures.v70, AppFixtures.enclave] + AppFixtures.others
        for result in AppFixtures.all {
            XCTAssertTrue(result.isSynthetic)
            XCTAssertTrue(result.isTestData)
            let text = [result.dontPanic, result.likelyCauses, result.symptoms, result.ifIgnored, result.quickChecks, result.diyFix, result.urgency, result.repairCost,
                        result.knownIssues, result.ownerReports, result.safetyMeaning, result.serviceRecommendations]
                .compactMap { $0 }.joined(separator: "\n")
            for car in cars where !car.vehicle.isSameVehicle(as: result.vehicle) {
                XCTAssertFalse(text.localizedCaseInsensitiveContains(car.vehicle.model), "\(result.vehicle.model) mentions \(car.vehicle.model)")
                XCTAssertFalse(text.localizedCaseInsensitiveContains(car.vehicle.make), "\(result.vehicle.model) mentions \(car.vehicle.make)")
            }
            let own = cars.first { $0.vehicle.isSameVehicle(as: result.vehicle) }
            XCTAssertEqual(result.engine, own?.vehicle.engine)
            XCTAssertEqual(result.vehicleImageURL, own?.photo)
        }
    }
}

// MARK: - Car health

@MainActor
final class CarHealthTests: XCTestCase {
    private func point(_ day: Double, _ rating: SafetyRating, _ codes: [String] = [], source: String? = "Bluetooth (iOS)", coolant: Int? = nil) -> CarHealth.Point {
        CarHealth.Point(id: UUID(), date: Date(timeIntervalSince1970: 1_790_000_000 + day * 86_400), rating: rating, codes: codes, mileage: nil,
                        source: source, coolant: coolant, rpm: nil, speed: nil)
    }

    func testACodesLife() async {
        let points = [point(0, .caution, ["P0171"]), point(10, .caution, ["P0171"]), point(20, .safe), point(30, .caution, ["P0171"])]
        let health = CarHealth(points: points, isTest: false)
        XCTAssertEqual(health.entries(at: points[0].id), [.init(code: "P0171", change: .firstFound)])
        XCTAssertEqual(health.entries(at: points[1].id), [.init(code: "P0171", change: .stillThere(2))])
        XCTAssertEqual(health.entries(at: points[2].id), [.init(code: "P0171", change: .notFound(clearedOn: nil))])
        XCTAssertEqual(health.entries(at: points[3].id), [.init(code: "P0171", change: .foundAgain)])
        XCTAssertEqual(health.codes[0].spans.count, 2)
        XCTAssertTrue(health.codes[0].isStillThere)
    }

    func testAMissingCodeIsNeverCalledFixed() async {
        let points = [point(0, .caution, ["P0171"]), point(20, .safe)]
        let health = CarHealth(points: points, isTest: false)
        let words = health.entries(at: points[1].id).map { CarHealth.line($0.change) } + health.codes.map { CarHealth.line($0) }
        for line in words {
            for word in ["fixed", "repaired", "resolved", "gone", "healthy"] { XCTAssertFalse(line.lowercased().contains(word)) }
        }
        XCTAssertEqual(CarHealth.line(.notFound(clearedOn: nil)), "Not found this time")
    }

    func testAScanThatCouldNotMeasureSaysNothingAboutACode() async {
        let points = [point(0, .caution, ["P0171"]), point(10, .insufficientData), point(20, .caution, ["P0171"])]
        let health = CarHealth(points: points, isTest: false)
        XCTAssertEqual(health.entries(at: points[1].id), [.init(code: "P0171", change: .cannotTell)])
        XCTAssertEqual(health.codes[0].spans.count, 1)
        XCTAssertEqual(health.entries(at: points[2].id), [.init(code: "P0171", change: .stillThere(2))])
        XCTAssertEqual(health.runs.map(\.count), [1, 1], "The line is broken there")
    }

    func testClearedCodesAreSaid() async {
        let points = [point(0, .caution, ["P0171"]), point(20, .safe)]
        let clear = CodeClear(date: points[0].date.addingTimeInterval(86_400))
        let health = CarHealth(points: points, isTest: false, clears: [clear])
        XCTAssertEqual(health.clears(before: points[1].id), [clear])
        XCTAssertEqual(health.entries(at: points[1].id), [.init(code: "P0171", change: .notFound(clearedOn: clear.date))])
    }

    func testSourcesAreNotMixed() async {
        let points = [point(0, .caution, ["P0171"], coolant: 190), point(5, .safe, source: "Other", coolant: 150), point(9, .caution, ["P0171"], coolant: 200)]
        let health = CarHealth(points: points, isTest: false)
        XCTAssertTrue(health.hasSeveralSources)
        XCTAssertEqual(health.entries(at: points[1].id), [])
        XCTAssertEqual(health.entries(at: points[2].id), [.init(code: "P0171", change: .stillThere(2))])
        XCTAssertEqual(health.readings.map { [$0.lowest, $0.highest] }, [[190, 200]])
    }

    func testTestDataIsKeptApart() async {
        var fake = scan(vehicle(), .critical, ["P0420"])
        fake.isSynthetic = true
        var demo = scan(vehicle(), .caution, ["P0300"])
        demo.obdSource = "Demo Mode (simulated)"
        let parts = CarHealth.split([scan(vehicle()), fake, demo])
        XCTAssertEqual(parts.real?.points.count, 1)
        XCTAssertEqual(parts.test?.points.count, 2)
        XCTAssertTrue(parts.test!.isTest)
        XCTAssertNil(CarHealth.split([]).real)
    }

    func testTheRulerEndsToday() async {
        let today = Date(timeIntervalSince1970: 1_790_000_000)
        let dates = [-200.0, -30, -30, -2].map { today.addingTimeInterval($0 * 86_400) }
        let ruler = HealthRuler(dates: dates, today: today)
        XCTAssertEqual(ruler.end, today)
        XCTAssertEqual(ruler.place(of: today), ruler.length, accuracy: 0.001)
        XCTAssertTrue(ruler.ticks.allSatisfy { $0.place <= ruler.length + 0.001 })
        XCTAssertTrue(ruler.months(apart: 40).allSatisfy { $0.place <= ruler.length })
    }

    func testScansOnOneDayCanBothBeChosen() async {
        let today = Date(timeIntervalSince1970: 1_790_000_000)
        let dates = [0.0, 60, 120].map { today.addingTimeInterval(-86_400 + $0) }
        let ruler = HealthRuler(dates: dates, today: today)
        for (index, place) in ruler.places.enumerated() {
            XCTAssertEqual(ruler.nearest(to: place), index)
            if index > 0 { XCTAssertGreaterThanOrEqual(place - ruler.places[index - 1], HealthRuler.smallestGap) }
        }
        XCTAssertEqual(ruler.settled(ruler.places[1] + 4, from: 1, velocity: 1), 2)
        XCTAssertEqual(ruler.settled(ruler.places[2], from: 2, velocity: 2), 2)
    }
}

// MARK: - Placement

@MainActor
final class AppPlacementTests: XCTestCase {
    private func image(_ canvas: CGSize, car: CGRect, shadow: CGRect? = nil) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 1
        return UIGraphicsImageRenderer(size: canvas, format: format).image { context in
            if let shadow {
                UIColor(white: 0, alpha: 0.35).setFill()
                context.cgContext.fill(shadow)
            }
            UIColor.gray.setFill()
            context.cgContext.fill(car)
        }
    }

    /// Every car is as wide as the slot, in its middle and on its ground line, within a point.
    func testEveryPictureStandsInTheSamePlace() async throws {
        let slot = CGSize(width: HeroMetrics.slotWidth, height: HeroMetrics.slotHeight)
        let pictures: [(String, CGSize, CGRect, CGRect?)] = [
            ("wide", CGSize(width: 1400, height: 560), CGRect(x: 20, y: 80, width: 1360, height: 440), nil),
            ("tall", CGSize(width: 900, height: 620), CGRect(x: 60, y: 60, width: 780, height: 440), nil),
            ("off-center", CGSize(width: 1400, height: 800), CGRect(x: 600, y: 90, width: 760, height: 330), nil),
            ("padded", CGSize(width: 1600, height: 900), CGRect(x: 500, y: 320, width: 600, height: 260), nil),
            ("shadowed", CGSize(width: 1000, height: 520), CGRect(x: 80, y: 60, width: 840, height: 380), CGRect(x: 40, y: 430, width: 920, height: 40)),
            ("clipped shadow", CGSize(width: 1000, height: 480), CGRect(x: 80, y: 60, width: 840, height: 380), CGRect(x: 90, y: 420, width: 820, height: 60))
        ]
        for (name, canvas, car, shadow) in pictures {
            let photo = try XCTUnwrap(VehiclePhoto(image(canvas, car: car, shadow: shadow)), name)
            let frame = VehiclePhoto.frame(imageSize: photo.image.size, car: photo.car, slot: slot)
            let scale = frame.width / canvas.width
            XCTAssertEqual(car.width * scale, slot.width, accuracy: 1, name)
            XCTAssertEqual(frame.minX + car.midX * scale, slot.width / 2, accuracy: 1, name)
            XCTAssertEqual(frame.minY + car.maxY * scale, slot.height, accuracy: 1, name)
        }
    }

    func testTheGaragesPlaces() async {
        let front = BayPlace(away: 0), right = BayPlace(away: 1), left = BayPlace(away: -1)
        XCTAssertEqual(front.x, 0)
        XCTAssertEqual(front.y, 0)
        XCTAssertEqual(front.scale, 1)
        XCTAssertEqual(right.x, 102, accuracy: 0.01)
        XCTAssertEqual(left.x, -102, accuracy: 0.01)
        XCTAssertEqual(right.y, -92, accuracy: 0.01)
        XCTAssertEqual(right.scale, 0.53, accuracy: 0.001)
        XCTAssertEqual(BayPlace(away: 2).opacity, 0)
        XCTAssertTrue(front.isInFront)
        XCTAssertFalse(right.isInFront)
        // Half way, both cars are the same size, so they change places without a jump.
        XCTAssertEqual(BayPlace(away: 0.5).scale, BayPlace(away: -0.5).scale, accuracy: 0.0001)
    }

    func testTheGarageMovesWithoutJumps() async {
        var last = BayPlace(away: -2.2)
        for step in stride(from: -2.19, through: 2.2, by: 0.01) {
            let next = BayPlace(away: step)
            XCTAssertLessThan(abs(next.x - last.x), 6)
            XCTAssertLessThan(abs(next.scale - last.scale), 0.02)
            XCTAssertLessThan(abs(next.light - last.light), 0.02)
            last = next
        }
        XCTAssertEqual(BayPlace.dip(0), 1)
        XCTAssertEqual(BayPlace.dip(1), 1, accuracy: 0.0001)
        XCTAssertEqual(BayPlace.dip(0.5), 0.25, accuracy: 0.0001)
    }
}

// MARK: - Contrast and color

@MainActor
final class AppContrastTests: XCTestCase {
    private func parts(_ color: Color, _ style: UIUserInterfaceStyle) -> (r: Double, g: Double, b: Double, a: Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b, a)
    }

    private func contrast(_ text: Color, on page: Color, _ style: UIUserInterfaceStyle, opacity: Double = 1) -> Double {
        let back = parts(page, style), over = parts(text, style), alpha = over.a * opacity
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        func luminance(_ r: Double, _ g: Double, _ b: Double) -> Double { 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b) }
        let mixed = luminance(over.r * alpha + back.r * (1 - alpha), over.g * alpha + back.g * (1 - alpha), over.b * alpha + back.b * (1 - alpha))
        let flat = luminance(back.r, back.g, back.b)
        return (max(mixed, flat) + 0.05) / (min(mixed, flat) + 0.05)
    }

    private let pages: [(String, Color)] = [("page", Palette.page), ("wall", Palette.wall), ("surface", Palette.surface), ("bar", Palette.bar),
                                            ("garage wall", Palette.garageWall), ("garage floor", Palette.garageFloor), ("garage deep", Palette.garageDeep)]

    func testTextOnEverySurfaceInBothAppearances() async {
        for style in [UIUserInterfaceStyle.light, .dark] {
            for (name, page) in pages {
                for (what, color) in [("ink", Palette.ink), ("subtext", Palette.subtext), ("link", Palette.link), ("stop", Palette.zoneStop), ("caution", Palette.zoneCaution)] {
                    XCTAssertGreaterThanOrEqual(contrast(color, on: page, style), 4.5, "\(what) on \(name)")
                }
                for zone in [SafetyRating.safe, .caution, .critical] {
                    XCTAssertGreaterThanOrEqual(contrast(Palette.zone(zone), on: page, style), 3, "\(zone) on \(name)")
                }
            }
            XCTAssertGreaterThanOrEqual(contrast(Palette.onFill, on: Palette.fill, style), 4.5)
            // The light behind the car is white at 13 percent at its brightest.
            XCTAssertGreaterThanOrEqual(contrast(Palette.subtext, on: Color(red: 0.245, green: 0.253, blue: 0.257), style), 3)
            // A tab not in front is a drawing, not text.
            XCTAssertGreaterThanOrEqual(contrast(Palette.ink, on: Palette.bar, style, opacity: 0.5), 3)
        }
    }

    /// One dark look: the colors are the same whatever the phone's appearance.
    func testTheColorsDoNotFollowTheAppearance() async {
        for (name, color) in pages + [("ink", Palette.ink), ("subtext", Palette.subtext), ("link", Palette.link)] {
            let light = parts(color, .light), dark = parts(color, .dark)
            XCTAssertEqual(light.r, dark.r, accuracy: 0.001, name)
            XCTAssertEqual(light.g, dark.g, accuracy: 0.001, name)
            XCTAssertEqual(light.b, dark.b, accuracy: 0.001, name)
        }
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "UIUserInterfaceStyle") as? String, "Dark")
    }

    /// No color that turns black on graphite, anywhere in the app's own screens.
    func testNoSystemTextColorsInTheScreens() async throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "ClearDrive/Views/App")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 8)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for banned in ["Color.primary", "foregroundStyle(.primary", "foregroundStyle(.secondary", "foregroundStyle(.black", "Color(.systemBackground", "Color(.label"] {
                XCTAssertFalse(text.contains(banned), "\(file.lastPathComponent) uses \(banned)")
            }
        }
    }
}

// MARK: - The adapter's words and a car's details

@MainActor
final class AdapterAndSpecTests: XCTestCase {
    func testEveryBluetoothErrorHasWords() async {
        for error in ["Bluetooth is turned off", "Bluetooth permission denied", "Bluetooth not supported", "Bluetooth is not available",
                      "Failed to connect to device", "Failed to discover services", "Failed to initialize adapter"] {
            XCTAssertNotEqual(AdapterState.words(for: error), error)
        }
        XCTAssertEqual(AdapterState.words(for: "Something new"), "Something new")
    }

    func testSignalInWords() async {
        func signal(_ rssi: Int) -> String { AdapterState.Device(id: UUID(), name: "", rssi: rssi, isLikely: true).signal }
        XCTAssertEqual(signal(-50), "Strong signal")
        XCTAssertEqual(signal(-60), "Strong signal")
        XCTAssertEqual(signal(-70), "Fair signal")
        XCTAssertEqual(signal(-95), "Weak signal")
        XCTAssertEqual(signal(127), "Signal unknown")
    }

    func testTheAdapterRowIsTrue() async {
        XCTAssertEqual(AdapterLine.of(.disconnected, isLive: false).line, "Not connected")
        XCTAssertEqual(AdapterLine.of(.connected, isLive: false).line, "Connected, not set up")
        XCTAssertEqual(AdapterLine.of(.ready, isLive: true).line, "Connected")
    }

    func testMissingFactsAreUnavailableAndRangeIsNeverGuessed() async {
        let car = CarSubject(vehicle())
        let rows = CarSpecs.rows(car, live: nil, units: UnitConverter(useMetric: false))
        XCTAssertEqual(rows.first { $0.label == "Engine" }?.value, Reading.unavailable)
        XCTAssertEqual(rows.first { $0.label == "Tank" }?.value, Reading.unavailable)
        XCTAssertFalse(rows.contains { $0.label.hasPrefix("Range") })
        XCTAssertNil(CarSpecs.range(car, fuel: 50))
        var full = vehicle()
        full.tankCapacity = "10"; full.mpgCombined = "30"
        XCTAssertEqual(CarSpecs.range(CarSubject(full), fuel: 50), 150)
        XCTAssertNil(CarSpecs.range(CarSubject(full), fuel: nil))
    }
}

// MARK: - Codes that could not be read

@MainActor
final class UnreadCodesTests: XCTestCase {
    private func made(_ rating: SafetyRating, _ codes: [String]) -> ScanResult { scan(vehicle(), rating, codes) }

    func testAScanThatCouldNotLookIsNeverNoCodes() async {
        let unread = made(.insufficientData, []), clear = made(.safe, []), one = made(.caution, ["P0420"])
        XCTAssertFalse(unread.mechanicNote.contains("No codes stored"))
        XCTAssertTrue(clear.mechanicNote.contains("No codes stored"))
        XCTAssertEqual(ScanTimeline.codeLine(unread), "No codes reported")
        XCTAssertEqual(ScanComparison(then: one, now: unread).line, "1 code then, unavailable now")
        XCTAssertTrue(ScanComparison(then: one, now: unread).noLongerStored.isEmpty)
        XCTAssertEqual(ScanComparison(then: unread, now: one).line, "Codes unavailable then, 1 now")
        XCTAssertTrue(ScanComparison(then: unread, now: one).newlyStored.isEmpty)
        XCTAssertFalse(MechanicReport.blocks(for: unread).map(\.text).contains("No codes were reported in this scan."))
    }
}
