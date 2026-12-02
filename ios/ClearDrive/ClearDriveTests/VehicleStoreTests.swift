//
//  VehicleStoreTests.swift
//  ClearDriveTests
//

import XCTest
@testable import ClearDrive

// Tests are async on purpose: destroying a main-actor store outside a task aborts in the Swift runtime.
@MainActor
final class VehicleStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private var directory: URL!
    private var photos: CarPhotoStore!

    override func setUp() async throws {
        suite = "VehicleStoreTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        directory = FileManager.default.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
        photos = CarPhotoStore(directory: directory)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore() -> VehicleStore { VehicleStore(defaults: defaults, photos: photos) }

    private func car(_ model: String = "A4") -> VehicleInfo {
        VehicleInfo(year: "2025", make: "Audi", model: model, trim: "Prestige")
    }

    private func writePhoto(for id: UUID) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data([1]).write(to: photos.file(for: id))
    }

    private func hasPhoto(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: photos.file(for: id).path) }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testRescanKeepsIDMileageAndServiceHistory() async {
        let store = makeStore()
        store.saveVehicle(car(), imageURL: "first", trimId: "t1")
        let before = store.savedVehicles[0]
        store.updateMileage(for: before.id, mileage: 47_000)
        store.updateServiceInfo(for: before.id, date: Date(timeIntervalSince1970: 1_000), mileage: 45_000)
        store.addServiceRecord(for: before.id, record: ServiceRecord(type: .oilChange, date: Date(timeIntervalSince1970: 1_000), mileage: 45_000))

        store.saveVehicle(car(), scanResult: ScanResult(vehicle: car(), codes: [], safetyRating: .caution, timestamp: Date()))

        XCTAssertEqual(store.savedVehicles.count, 1)
        let after = store.savedVehicles[0]
        XCTAssertEqual(after.id, before.id)
        XCTAssertEqual(after.currentMileage, 47_000)
        XCTAssertEqual(after.lastOilChangeMileage, 45_000)
        XCTAssertEqual(after.lastOilChangeDate, Date(timeIntervalSince1970: 1_000))
        XCTAssertEqual(after.serviceHistory.count, 1)
        XCTAssertEqual(after.trimId, "t1")
        XCTAssertEqual(after.imageURL, "first")
        XCTAssertEqual(after.dateAdded, before.dateAdded)
        XCTAssertNotNil(after.lastScanResult)
    }

    func testRescanSurvivesRelaunch() async {
        let store = makeStore()
        store.saveVehicle(car())
        let id = store.savedVehicles[0].id
        store.updateMileage(for: id, mileage: 100)
        store.saveVehicle(car())
        let relaunched = makeStore()
        XCTAssertEqual(relaunched.savedVehicles.map(\.id), [id])
        XCTAssertEqual(relaunched.savedVehicles[0].currentMileage, 100)
    }

    func testRescanMovesTheCarToTheTop() async {
        let store = makeStore()
        store.saveVehicle(car("A4")); store.saveVehicle(car("Q5")); store.saveVehicle(car("A4"))
        XCTAssertEqual(store.savedVehicles.map(\.vehicle.model), ["A4", "Q5"])
    }

    func testRescanKeepsThePhoto() async throws {
        let store = makeStore()
        store.saveVehicle(car())
        let id = store.savedVehicles[0].id
        try writePhoto(for: id)
        store.saveVehicle(car())
        XCTAssertTrue(hasPhoto(store.savedVehicles[0].id))
    }

    func testRemovingACarDeletesOnlyItsPhoto() async throws {
        let store = makeStore()
        store.saveVehicle(car("A4")); store.saveVehicle(car("Q5"))
        let (q5, a4) = (store.savedVehicles[0], store.savedVehicles[1])
        try writePhoto(for: q5.id); try writePhoto(for: a4.id)
        store.removeVehicle(a4)
        await waitUntil { !hasPhoto(a4.id) }
        XCTAssertFalse(hasPhoto(a4.id))
        XCTAssertTrue(hasPhoto(q5.id))
        XCTAssertEqual(store.savedVehicles.map(\.id), [q5.id])
    }

    func testClearAllDataDeletesEveryPhoto() async throws {
        let store = makeStore()
        store.saveVehicle(car())
        let id = store.savedVehicles[0].id
        try writePhoto(for: id)
        store.clearAllData()
        await waitUntil { !hasPhoto(id) }
        XCTAssertFalse(hasPhoto(id))
        XCTAssertTrue(store.savedVehicles.isEmpty)
    }

    func testClearingHistoryKeepsCarsAndPhotos() async throws {
        let store = makeStore()
        store.saveVehicle(car())
        let id = store.savedVehicles[0].id
        try writePhoto(for: id)
        store.clearAllHistory()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(hasPhoto(id))
        XCTAssertEqual(store.savedVehicles.count, 1)
    }
}
