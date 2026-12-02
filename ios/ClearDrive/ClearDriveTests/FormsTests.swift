//
//  FormsTests.swift
//  ClearDriveTests
//
//  The plain screens' rules: what is due, what can be saved, what the version says, and that
//  the buttons reach the store.
//

import XCTest
@testable import ClearDrive

// Store tests are async on purpose: destroying a main-actor store outside a task aborts in the Swift runtime.
@MainActor
final class FormsTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private var directory: URL!
    private var photos: CarPhotoStore!

    override func setUp() async throws {
        suite = "FormsTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        directory = FileManager.default.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
        photos = CarPhotoStore(directory: directory)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore() -> VehicleStore { VehicleStore(defaults: defaults, photos: photos) }

    private func storeWithCar() -> (VehicleStore, UUID) {
        let store = makeStore()
        store.saveVehicle(VehicleInfo(year: "2025", make: "Audi", model: "A4", trim: "Prestige"))
        return (store, store.savedVehicles[0].id)
    }

    // MARK: Due status

    func testRemindersReadTheCarsLastServicesByTheOwnersIntervals() async {
        let (store, id) = storeWithCar()
        store.updateServiceInfo(for: id, date: Date(), mileage: 43_800)
        store.addServiceRecord(for: id, record: ServiceRecord(type: .tireRotation, date: Date(), mileage: 40_000))
        store.setInterval(ServiceInterval(miles: 5000), for: .oilChange, of: id)
        store.setInterval(ServiceInterval(miles: 7500), for: .tireRotation, of: id)
        store.setInterval(ServiceInterval(miles: 60_000), for: .sparkPlugs, of: id)
        let list = ServiceReminder.list(for: store.savedVehicles[0], currentMileage: 47_832)
        XCTAssertEqual(list.map(\.type), [.oilChange, .tireRotation, .brakeService, .airFilter, .sparkPlugs])
        XCTAssertEqual(list[0].due, .ok(miles: 968, date: nil))
        XCTAssertEqual(list[1].due, .overdue(miles: 332, since: nil))
        XCTAssertEqual(list[2].due, .noInterval)
        XCTAssertEqual(list[4].due, .notLogged)
    }

    // MARK: Typed values

    func testMileageFieldAcceptsWholeNumbers() {
        XCTAssertEqual(MileageField(text: "47832").miles, 47_832)
        XCTAssertEqual(MileageField(text: "47,832").miles, 47_832)
        XCTAssertEqual(MileageField(text: "0").miles, 0)
        XCTAssertNil(MileageField(text: "47,832").error)
    }

    func testMileageFieldRejectsTheRest() {
        for text in ["", " ", "47k", "-5", "1.5", "1e3", "12 34", "1000000", "abc"] {
            XCTAssertNil(MileageField(text: text).miles, text)
        }
        XCTAssertNil(MileageField(text: "").error, "Empty is not an error until the field has been left")
        XCTAssertNotNil(MileageField(text: "47k").error)
        XCTAssertEqual(MileageField(text: "1000000").error, "That is more than any car has driven. Check the miles.")
    }

    func testMileageFieldStoresMilesWhenTypedInKilometers() throws {
        let miles = try XCTUnwrap(MileageField(text: "1609", useMetric: true).miles)
        XCTAssertEqual(miles, 1609 / 1.60934, accuracy: 0.001)
        XCTAssertEqual(MileageField.text(forMiles: 1000, useMetric: true), "1609")
        XCTAssertEqual(MileageField.text(forMiles: 47_832, useMetric: false), "47832")
    }

    func testEntryIsNotValidUntilMileageIs() {
        var entry = ServiceEntry()
        XCTAssertFalse(entry.isValid())
        XCTAssertNil(entry.record())
        entry.mileage.text = "47832"
        XCTAssertTrue(entry.isValid())
        XCTAssertEqual(entry.record()?.mileage, 47_832)
    }

    func testCostIsOptionalButMustBeANumber() {
        var entry = ServiceEntry()
        entry.mileage.text = "100"
        XCTAssertNil(entry.costError)
        XCTAssertNil(entry.record()?.cost)
        entry.cost = "84.50"
        XCTAssertEqual(entry.record()?.cost, 84.5)
        entry.cost = "$1,200"
        XCTAssertEqual(entry.costValue, 1200)
        for bad in ["eighty", "-3", "1.2.3", "12abc"] {
            entry.cost = bad
            XCTAssertNotNil(entry.costError, bad)
            XCTAssertFalse(entry.isValid(), bad)
        }
    }

    func testAServiceCannotBeInTheFuture() {
        var entry = ServiceEntry()
        entry.mileage.text = "100"
        entry.date = Date().addingTimeInterval(3 * 86_400)
        XCTAssertNotNil(entry.dateError())
        XCTAssertFalse(entry.isValid())
        entry.date = Date().addingTimeInterval(-86_400)
        XCTAssertTrue(entry.isValid())
    }

    func testNotesAreTrimmedAndLimited() {
        var entry = ServiceEntry()
        entry.mileage.text = "100"
        entry.notes = "  \n "
        XCTAssertNil(entry.record()?.notes)
        entry.notes = " new filter "
        XCTAssertEqual(entry.record()?.notes, "new filter")
        entry.notes = String(repeating: "a", count: ServiceEntry.longestNote + 1)
        XCTAssertNotNil(entry.notesError)
        XCTAssertFalse(entry.isValid())
    }

    func testServiceTypeTitlesReadAsSentences() {
        XCTAssertEqual(ServiceType.oilChange.title, "Oil change")
        XCTAssertEqual(ServiceType.sparkPlugs.title, "Spark plugs")
        XCTAssertEqual(ServiceType.other.title, "Other")
    }

    // MARK: Version

    func testVersionTextComesFromTheInfoDictionary() {
        let info: [String: Any] = ["CFBundleShortVersionString": "1.4", "CFBundleVersion": "27"]
        XCTAssertEqual(AppVersion(info: info).text, "Version 1.4 (27)")
        XCTAssertEqual(AppVersion(info: info).buildText, "27")
    }

    func testMissingVersionIsUnavailableNotInvented() {
        XCTAssertEqual(AppVersion(info: nil).text, "Version unavailable")
        XCTAssertEqual(AppVersion(info: ["CFBundleShortVersionString": "1.0"]).text, "Version 1.0")
        XCTAssertEqual(AppVersion(info: ["CFBundleShortVersionString": " "]).versionText, Reading.unavailable)
    }

    func testTheRealBundleHasAVersion() {
        XCTAssertNotNil(AppVersion.current.version)
        XCTAssertNotNil(AppVersion.current.build)
    }

    // MARK: Store calls

    func testClearAllDataCallsTheStore() async {
        let (store, _) = storeWithCar()
        store.addScanResult(ScanResult(vehicle: store.savedVehicles[0].vehicle, codes: [], safetyRating: .safe, timestamp: Date()))
        XCTAssertFalse(store.savedVehicles.isEmpty)
        XCTAssertFalse(store.scanHistory.isEmpty)
        ServiceSaving.clearAllData(in: store)
        XCTAssertTrue(store.savedVehicles.isEmpty)
        XCTAssertTrue(store.scanHistory.isEmpty)
        XCTAssertTrue(makeStore().savedVehicles.isEmpty, "It must not come back on the next launch")
    }

    func testLoggingAnOilChangeSetsTheOilDatesAndHistory() async {
        let (store, id) = storeWithCar()
        var entry = ServiceEntry()
        entry.mileage.text = "47832"
        let record = entry.record()!
        ServiceSaving.log(record, for: id, in: store)
        XCTAssertEqual(store.savedVehicles[0].lastOilChangeMileage, 47_832)
        XCTAssertEqual(store.savedVehicles[0].serviceHistory.map(\.id), [record.id])
    }

    func testLoggingAnotherServiceLeavesTheOilDatesAlone() async {
        let (store, id) = storeWithCar()
        var entry = ServiceEntry()
        entry.type = .airFilter
        entry.mileage.text = "100"
        ServiceSaving.log(entry.record()!, for: id, in: store)
        XCTAssertNil(store.savedVehicles[0].lastOilChangeMileage)
        XCTAssertEqual(store.savedVehicles[0].serviceHistory.count, 1)
    }

    func testSettingMileageAndLoggingAnOilChangeWithoutHistory() async {
        let (store, id) = storeWithCar()
        ServiceSaving.setMileage(12_345, for: id, in: store)
        XCTAssertEqual(store.savedVehicles[0].currentMileage, 12_345)
        ServiceSaving.logOilChange(date: Date(), miles: 12_000, for: id, in: store)
        XCTAssertEqual(store.savedVehicles[0].lastOilChangeMileage, 12_000)
        XCTAssertTrue(store.savedVehicles[0].serviceHistory.isEmpty, "The old oil-change sheet kept no history record")
    }

    func testDeletingARecordSurvivesRelaunchWithNothingElseOnFile() async {
        let (store, id) = storeWithCar()
        let drop = ServiceRecord(type: .coolant, date: Date(), mileage: 2)
        store.addServiceRecord(for: id, record: drop)
        store.deleteServiceRecord(drop.id, for: id)
        XCTAssertTrue(makeStore().savedVehicles[0].serviceHistory.isEmpty)
        XCTAssertNil(makeStore().savedVehicles[0].currentMileage)
    }

    func testDeletingARecordSurvivesRelaunchWhenMileageIsOnFile() async {
        let (store, id) = storeWithCar()
        store.updateMileage(for: id, mileage: 50_000)
        let keep = ServiceRecord(type: .airFilter, date: Date(), mileage: 1)
        let drop = ServiceRecord(type: .coolant, date: Date(), mileage: 2)
        store.addServiceRecord(for: id, record: keep)
        store.addServiceRecord(for: id, record: drop)
        store.deleteServiceRecord(drop.id, for: id)
        XCTAssertEqual(store.savedVehicles[0].serviceHistory.map(\.id), [keep.id])
        XCTAssertEqual(makeStore().savedVehicles[0].serviceHistory.map(\.id), [keep.id])
        XCTAssertEqual(makeStore().savedVehicles[0].currentMileage, 50_000, "Nothing else changes")
    }

    // MARK: Support, Help

    func testContactSupportOpensMailWhenItCan() {
        var opened: URL?
        var copied: String?
        let didCopy = SupportContact.perform(canOpen: { _ in true }, open: { opened = $0 }, copy: { copied = $0 })
        XCTAssertFalse(didCopy)
        XCTAssertEqual(opened?.absoluteString, "mailto:support@cleardriveapp.com")
        XCTAssertNil(copied)
    }

    func testContactSupportCopiesTheAddressWhenItCannot() {
        var opened: URL?
        var copied: String?
        let didCopy = SupportContact.perform(canOpen: { _ in false }, open: { opened = $0 }, copy: { copied = $0 })
        XCTAssertTrue(didCopy)
        XCTAssertNil(opened)
        XCTAssertEqual(copied, "support@cleardriveapp.com")
    }

    func testHelpKeepsEveryTroubleshootingTopic() {
        XCTAssertEqual(HelpGroup.all.map(\.title), ["Adapter", "Scan", "Live data"])
        XCTAssertEqual(HelpGroup.all.flatMap(\.topics).count, 8)
        XCTAssertTrue(HelpGroup.all.flatMap(\.topics).allSatisfy { !$0.answer.isEmpty })
        XCTAssertEqual(Set(HelpGroup.all.flatMap(\.topics).map(\.id)).count, 8)
    }
}
