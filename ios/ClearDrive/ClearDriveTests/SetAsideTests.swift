//
//  SetAsideTests.swift
//  ClearDriveTests
//
//  Saved data that cannot be read is kept as it was, what can be read of it is used, and nothing
//  is saved over the copy.
//

import XCTest
@testable import ClearDrive

// Store tests are async on purpose: destroying a main-actor store outside a task aborts in the Swift runtime.
@MainActor
final class SetAsideTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private var directory: URL!

    override func setUp() async throws {
        suite = "SetAsideTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        directory = FileManager.default.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore() -> VehicleStore { VehicleStore(defaults: defaults, photos: CarPhotoStore(directory: directory.appending(path: "photos"))) }
    private func car(_ model: String) -> VehicleInfo { VehicleInfo(year: "2025", make: "Audi", model: model) }
    private func scan(_ model: String) -> ScanResult { ScanResult(vehicle: car(model), codes: [], safetyRating: .safe, timestamp: Date(timeIntervalSince1970: 1_790_000_000)) }
    private func bytes(_ json: Any) throws -> Data { try JSONSerialization.data(withJSONObject: json) }
    private func json(_ value: some Encodable) throws -> [[String: Any]] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [[String: Any]])
    }
    private var kept: [Data] { SetAsideKeys.keys(in: defaults).compactMap { defaults.data(forKey: $0) } }

    // MARK: Whole

    func testAGarageThatCannotBeReadIsKeptByteForByte() async {
        let bad = Data("{not a garage".utf8)
        defaults.set(bad, forKey: "savedVehicles")
        let store = makeStore()
        XCTAssertTrue(store.savedVehicles.isEmpty)
        XCTAssertEqual(kept, [bad])
        XCTAssertEqual(store.setAside.map(\.kind), [.garage])
        XCTAssertEqual(store.unseenSetAside.count, 1)
        XCTAssertNil(store.setAside[0].found)
        XCTAssertTrue(store.setAside[0].detail.contains("Nothing was deleted"))

        // Saving, again and again, never touches the copy.
        store.saveVehicle(car("A4"))
        store.updateMileage(for: store.savedVehicles[0].id, mileage: 5)
        XCTAssertEqual(kept, [bad])
        XCTAssertEqual(makeStore().savedVehicles.map(\.vehicle.model), ["A4"])
        XCTAssertEqual(kept, [bad])
    }

    func testAHistoryThatCannotBeReadIsKeptByteForByte() async {
        let bad = Data([0xFF, 0x00, 0x12])
        defaults.set(bad, forKey: "scanHistory")
        let store = makeStore()
        store.addScanResult(scan("A4"))
        XCTAssertEqual(kept, [bad])
        XCTAssertEqual(makeStore().scanHistory.count, 1)
        XCTAssertEqual(store.setAside.map(\.kind), [.history])
    }

    func testSomethingThatIsNotEvenDataIsKept() async {
        defaults.set(["a": 1], forKey: "savedVehicles")
        defaults.set("cars", forKey: "carsNotMine")
        let store = makeStore()
        store.saveVehicle(car("A4"))
        store.rememberNotMine(car("Q5"))
        XCTAssertEqual(Set(store.setAside.map(\.kind)), [.garage, .notMine])
        XCTAssertEqual(defaults.dictionary(forKey: SetAsideKeys.keys(.garage, in: defaults)[0]) as? [String: Int], ["a": 1])
        XCTAssertEqual(defaults.string(forKey: SetAsideKeys.keys(.notMine, in: defaults)[0]), "cars")
        XCTAssertTrue(makeStore().isNotMine(car("Q5")))
    }

    func testTwoFailuresAreTwoCopies() async {
        let first = Data("first".utf8), second = Data("second".utf8)
        defaults.set(first, forKey: "savedVehicles")
        _ = makeStore()
        defaults.set(second, forKey: "savedVehicles")
        _ = makeStore()
        XCTAssertEqual(Set(kept), [first, second])
        // The same bytes again are not kept twice.
        defaults.set(second, forKey: "savedVehicles")
        _ = makeStore()
        XCTAssertEqual(kept.count, 2)
    }

    func testGoodDataMakesNoCopyAndNoNotice() async {
        let store = makeStore()
        store.saveVehicle(car("A4"))
        store.addScanResult(scan("A4"))
        let again = makeStore()
        XCTAssertTrue(again.setAside.isEmpty)
        XCTAssertTrue(again.unseenSetAside.isEmpty)
        XCTAssertTrue(kept.isEmpty)
    }

    // MARK: Parts

    func testReadableCarsStayWhenOneIsBad() async throws {
        var cars = try json([SavedVehicle(vehicle: car("A4"), currentMileage: 7), SavedVehicle(vehicle: car("Q5")), SavedVehicle(vehicle: car("A6"))])
        cars[1]["vehicle"] = "gone"
        let whole = try bytes(cars)
        defaults.set(whole, forKey: "savedVehicles")
        let store = makeStore()
        XCTAssertEqual(store.savedVehicles.map(\.vehicle.model), ["A4", "A6"])
        XCTAssertEqual(store.savedVehicles[0].currentMileage, 7)
        XCTAssertEqual(kept, [whole])
        XCTAssertEqual(store.setAside[0].found, 2)
        XCTAssertEqual(store.setAside[0].lost, 1)
        XCTAssertTrue(store.setAside[0].detail.hasPrefix("2 could be read and are still here; 1 could not."))
        XCTAssertEqual(makeStore().savedVehicles.map(\.vehicle.model), ["A4", "A6"], "saved as read, and not set aside again")
        XCTAssertEqual(kept.count, 1)
    }

    func testReadableScansStayWhenOneIsBad() async throws {
        var scans = try json([scan("A4"), scan("Q5"), scan("A6")])
        scans[0]["safetyRating"] = "PURPLE?"
        scans[2].removeValue(forKey: "timestamp")
        let whole = try bytes(scans)
        defaults.set(whole, forKey: "scanHistory")
        let store = makeStore()
        XCTAssertTrue(store.scanHistory.map(\.vehicle.model).contains("Q5"))
        XCTAssertFalse(store.scanHistory.map(\.vehicle.model).contains("A6"))
        XCTAssertEqual(kept, [whole])
    }

    func testACarWithABadPartKeepsItsOtherParts() async throws {
        var saved = SavedVehicle(vehicle: car("A4"), lastScanResult: scan("A4"), currentMileage: 47_832)
        saved.serviceHistory = [ServiceRecord(type: .oilChange, date: Date(), mileage: 1), ServiceRecord(type: .coolant, date: Date(), mileage: 2)]
        var cars = try json([saved])
        var services = try XCTUnwrap(cars[0]["serviceHistory"] as? [[String: Any]])
        services[0]["type"] = "Timing Belt"     // from a newer version
        cars[0]["serviceHistory"] = services
        cars[0]["lastScanResult"] = ["vehicle": 3]
        let whole = try bytes(cars)
        defaults.set(whole, forKey: "savedVehicles")
        let store = makeStore()
        XCTAssertEqual(store.savedVehicles.count, 1)
        XCTAssertEqual(store.savedVehicles[0].id, saved.id)
        XCTAssertEqual(store.savedVehicles[0].currentMileage, 47_832)
        XCTAssertEqual(store.savedVehicles[0].serviceHistory.map(\.type), [.coolant])
        XCTAssertNil(store.savedVehicles[0].lastScanResult)
        XCTAssertEqual(kept, [whole], "what was left out is still on the phone")
    }

    func testAListCutOffKeepsWhatCameBefore() async throws {
        let whole = try JSONEncoder().encode([SavedVehicle(vehicle: car("A4")), SavedVehicle(vehicle: car("Q5"))])
        let cut = whole.prefix(whole.count - 40)
        defaults.set(Data(cut), forKey: "savedVehicles")
        let store = makeStore()
        XCTAssertEqual(store.savedVehicles.map(\.vehicle.model), ["A4"])
        XCTAssertNil(store.setAside[0].lost, "nobody can say how many more there were")
        XCTAssertEqual(kept, [Data(cut)])
    }

    func testTheListIsCutIntoItsElements() {
        func cut(_ text: String) -> [String]? { Salvage.elements(of: Data(text.utf8))?.items.map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespaces) } }
        XCTAssertEqual(cut("[]"), [])
        XCTAssertEqual(cut(#" [1, {"a":"],}\"["}, [2,3] ] "#), ["1", #"{"a":"],}\"["}"#, "[2,3]"])
        XCTAssertEqual(cut(#"[{"a":1},{"b""#), [#"{"a":1}"#])
        XCTAssertNil(cut("{}"))
        XCTAssertNil(cut(""))
        XCTAssertEqual(Salvage.elements(of: Data("[1".utf8))?.isClosed, false)
    }

    // MARK: Getting it back

    func testTryingAgainBringsBackWhatCanBeReadAndChangesNothingHere() async throws {
        let store = makeStore()
        store.saveVehicle(car("A4"))
        store.updateMileage(for: store.savedVehicles[0].id, mileage: 9)
        let mine = store.savedVehicles[0]
        // What an app update can now read: this car with another mileage, and one more.
        var older = mine
        older.currentMileage = 1
        older.trimId = "t"
        let cars = try JSONEncoder().encode([older, SavedVehicle(vehicle: car("Q5"))]), scans = try JSONEncoder().encode([scan("A4"), scan("Q5")])
        let key = try XCTUnwrap(SetAsideKeys.keep(cars, .garage, in: defaults))
        XCTAssertNotNil(SetAsideKeys.keep(scans, .history, in: defaults))
        let again = makeStore()
        XCTAssertEqual(again.readSetAsideAgain(), 3)
        XCTAssertEqual(Set(again.savedVehicles.map(\.vehicle.model)), ["A4", "Q5"])
        XCTAssertEqual(again.savedVehicles.first { $0.id == mine.id }?.currentMileage, 9, "what is here wins")
        XCTAssertEqual(again.savedVehicles.first { $0.id == mine.id }?.trimId, "t", "what is missing is filled in")
        XCTAssertEqual(again.scanHistory.count, 2)
        // All of it read and saved, so the copies are no longer needed.
        XCTAssertNil(defaults.object(forKey: key))
        XCTAssertTrue(again.setAside.isEmpty)
        XCTAssertEqual(makeStore().savedVehicles.count, 2)
        XCTAssertEqual(again.readSetAsideAgain(), 0)
    }

    func testTryingAgainKeepsACopyThatIsStillBad() async {
        let bad = Data("[{\"id\":3}]".utf8)
        defaults.set(bad, forKey: "savedVehicles")
        let store = makeStore()
        XCTAssertEqual(store.readSetAsideAgain(), 0)
        XCTAssertEqual(kept, [bad])
        XCTAssertEqual(store.setAside.count, 1)
        XCTAssertEqual(SetAsideView.words(back: 0, isAllRead: false).title, "It still cannot be read")
    }

    /// A restore puts cars back and leaves the copy where it is.
    func testRestoringFromABackupLeavesTheCopy() async throws {
        let good = makeStore()
        good.saveVehicle(car("A4"))
        let backup = try VehicleRecordStore(store: good, defaults: defaults).read()
        let bad = Data("?".utf8)
        defaults.set(bad, forKey: "savedVehicles")
        let store = makeStore(), records = VehicleRecordStore(store: store, defaults: defaults)
        XCTAssertTrue(store.savedVehicles.isEmpty)
        try records.replace(with: AppData.merged(try records.read(), backup).0)
        XCTAssertEqual(store.savedVehicles.map(\.vehicle.model), ["A4"])
        XCTAssertEqual(kept, [bad])
    }

    func testTheNoticeIsShownOnceAndAgainForSomethingNew() async {
        defaults.set(Data("a".utf8), forKey: "savedVehicles")
        let store = makeStore()
        store.rememberSetAsideSeen()
        XCTAssertTrue(makeStore().unseenSetAside.isEmpty)
        XCTAssertEqual(makeStore().setAside.count, 1, "still listed in Your data")
        defaults.set(Data("b".utf8), forKey: "scanHistory")
        XCTAssertEqual(makeStore().unseenSetAside.map(\.kind), [.history])
    }

    func testDeleteEverythingDeletesTheCopiesToo() async {
        defaults.set(Data("a".utf8), forKey: "savedVehicles")
        let store = makeStore()
        store.clearAllData()
        XCTAssertTrue(kept.isEmpty)
        XCTAssertTrue(store.setAside.isEmpty)
        XCTAssertFalse(EraseStep.isSetting(SetAsideKeys.key(.garage, .now)), "the settings sweep takes it as well")
    }

    func testTheNameSaysWhatAndWhen() throws {
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let key = SetAsideKeys.key(.history, date, 2)
        let parsed = try XCTUnwrap(SetAsideKeys.parse(key))
        XCTAssertEqual(parsed.kind, .history)
        XCTAssertEqual(parsed.date, date)
        XCTAssertNil(SetAsideKeys.parse("setAside.other.x"))
    }

    // MARK: Files

    func testExtraDetailsThatCannotBeReadAreMovedNotWrittenOver() throws {
        let file = directory.appending(path: "unknown.json"), bad = Data("{".utf8)
        try bad.write(to: file)
        let unknown = UnknownFields(file: file)
        XCTAssertTrue(unknown.read().isEmpty)
        try unknown.write(UnknownFields.Fields(content: ["a": .bool(true)]))
        XCTAssertEqual(unknown.read().content, ["a": .bool(true)])
        let copies = SetAsideFile.copies(.restored, in: directory)
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(try Data(contentsOf: URL(filePath: copies[0].id)), bad)
        // Writing nothing does not lose it either.
        try bad.write(to: file)
        try unknown.write(.init())
        XCTAssertEqual(SetAsideFile.copies(.restored, in: directory).count, 2)
        // Delete everything does.
        try unknown.remove()
        XCTAssertTrue(SetAsideFile.copies(.restored, in: directory).isEmpty)
    }

    func testAFeatureFileThatCannotBeReadDoesNotStopABackupAndIsNotLostByARestore() throws {
        let section = JSONFileSection(key: "x", name: "X", folder: directory)
        let bad = Data("{".utf8)
        try bad.write(to: directory.appending(path: "bad.json"))
        try Data(#"{"a":1}"#.utf8).write(to: directory.appending(path: "good.json"))
        XCTAssertEqual(try section.read(), .object(["good.json": .object(["a": .int(1)])]))
        try section.replace(with: .object(["bad.json": .object(["b": .int(2)])]))
        XCTAssertEqual(try section.read(), .object(["bad.json": .object(["b": .int(2)])]))
        let copies = SetAsideFile.copies(.advanced, in: directory)
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(try Data(contentsOf: URL(filePath: copies[0].id)), bad)
    }

    func testTwoFilesSetAsideAtOnceAreTwo() throws {
        let file = directory.appending(path: "a.json"), now = Date()
        for text in ["1", "2"] {
            try Data(text.utf8).write(to: file)
            try SetAsideFile.move(file, now: now)
        }
        XCTAssertEqual(SetAsideFile.copies(.advanced, in: directory).count, 2)
        XCTAssertThrowsError(try SetAsideFile.move(file))
    }
}
