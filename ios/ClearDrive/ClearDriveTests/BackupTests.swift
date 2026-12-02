//
//  BackupTests.swift
//  ClearDriveTests
//
//  Backup files, restoring, exporting and deleting.
//

import SwiftUI
import XCTest
@testable import ClearDrive

// Tests are async on purpose: destroying a main-actor store outside a task aborts in the Swift runtime.
@MainActor
final class BackupTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!
    private var folder: URL!
    private var photos: CarPhotoStore!
    private let when = Date(timeIntervalSince1970: 1_796_000_000)

    override func setUp() async throws {
        suite = "BackupTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        folder = FileManager.default.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        photos = CarPhotoStore(directory: folder.appending(path: "photos"))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Helpers

    private final class Failing: CarPictureStore, @unchecked Sendable {
        let inner: CarPhotoFiles
        var failsWriting = false
        init(_ store: CarPhotoStore) { inner = CarPhotoFiles(store: store) }
        func data(for id: UUID) async throws -> Data? { try await inner.data(for: id) }
        func write(_ data: Data, for id: UUID) async throws {
            if failsWriting { throw CocoaError(.fileWriteOutOfSpace) }
            try await inner.write(data, for: id)
        }
        func delete(for id: UUID) async throws { try await inner.delete(for: id) }
        func removeAll() async throws { try await inner.removeAll() }
    }

    private func store() -> VehicleStore { VehicleStore(defaults: defaults, photos: photos) }

    private var section: JSONFileSection { JSONFileSection(key: "logbook", name: "Logbook", folder: folder.appending(path: "logbook")) }

    private func app(_ store: VehicleStore, pictures: (any CarPictureStore)? = nil, sections: [any BackupSection]? = nil,
                     account: AccountModel? = nil, erasers: [EraseStep] = []) -> AppData {
        AppData(records: VehicleRecordStore(store: store, defaults: defaults), pictures: pictures ?? CarPhotoFiles(store: photos),
                sections: sections ?? [section], unknown: UnknownFields(file: folder.appending(path: "unknown.json")), cloud: NoCloudBackup(),
                account: account ?? AccountModel(isConfigured: false, client: NoAccountServer(), secrets: MemorySecrets(), defaults: defaults),
                erasers: erasers, app: "1.0.0", now: { [when] in when })
    }

    private func car(_ model: String = "A4", vin: String? = nil, year: String = "2025", make: String = "Audi", trim: String? = "Prestige") -> VehicleInfo {
        VehicleInfo(vin: vin, year: year, make: make, model: model, trim: trim)
    }

    private func scan(_ vehicle: VehicleInfo, _ seconds: Double, codes: [String] = ["P0420"]) -> ScanResult {
        var scan = ScanResult(vehicle: vehicle, codes: codes.map { DTCCode(code: $0, description: "Text", severity: "CAUTION") }, safetyRating: .caution,
                              timestamp: Date(timeIntervalSince1970: 1_780_000_000.123456 + seconds))
        scan.dontPanic = "Line one.\n\"Quoted\" / slash \u{1F697} \u{2028}"
        scan.repairCost = "- Total: $450 - $900"
        scan.mileage = 47_832
        scan.isSynthetic = true
        return scan
    }

    private func png(_ red: CGFloat = 1) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20), format: format).image {
            UIColor(red: red, green: 0.2, blue: 0.3, alpha: 1).setFill()
            $0.fill(CGRect(x: 4, y: 4, width: 30, height: 12))
        }
        return CarPhotoFiles.cleaned(image.pngData()!)!
    }

    /// Two cars with everything a car can have, four scans, photos and a logbook.
    private func filled() async throws -> VehicleStore {
        let store = store()
        for (index, vehicle) in [car(), car("Land Cruiser", vin: "FIXTURELANDCRUISE", year: "2014", make: "Toyota", trim: nil)].enumerated() {
            let newest = scan(vehicle, 100 + Double(index) * 200)
            store.addScanResult(scan(vehicle, Double(index) * 200))
            store.saveVehicle(vehicle, imageURL: "https://example.test/a.png", trimId: "t", scanResult: newest)
            store.addScanResult(newest)
            let id = store.savedVehicles[0].id
            store.updateMileage(for: id, mileage: 47_832.4)
            store.updateServiceInfo(for: id, date: Date(timeIntervalSince1970: 1_770_000_000.5), mileage: 44_072)
            store.addServiceRecord(for: id, record: ServiceRecord(type: .oilChange, date: Date(timeIntervalSince1970: 1_770_000_000.5), mileage: 44_072, notes: "5W-30", cost: 89.95))
            try await CarPhotoFiles(store: photos).write(png(vehicle.make == "Audi" ? 1 : 0), for: id)
        }
        defaults.set(["vin:NOTMINE"], forKey: VehicleRecordStore.notMineKey)
        try section.replace(with: .object(["fuel.json": .array([.object(["id": .string(UUID().uuidString), "gallons": .double(11.25)])])]))
        return store
    }

    private func records(_ store: VehicleStore) throws -> GarageRecords { try VehicleRecordStore(store: store, defaults: defaults).read() }

    /// Writes a file with these contents and a true checksum.
    private func archive(_ content: [String: JSONValue]) throws -> Data { try BackupArchive(created: when, app: "1.0.0", content: content).file() }

    private func refusal(_ file: Data) -> ArchiveProblem? {
        do { _ = try BackupArchive(file: file); return nil } catch { return error as? ArchiveProblem }
    }

    private func relabeled(_ file: Data, _ change: (String) -> String) -> Data {
        let newline = file.firstIndex(of: 10)!
        return Data(change(String(decoding: file[..<newline], as: UTF8.self)).utf8) + file[newline...]
    }

    // MARK: Round trips

    func testEverythingComesBackExactly() async throws {
        let store = try await filled(), data = app(store)
        let before = try records(store), logbook = try section.read()
        let pictures = try await photosHeld(before)
        XCTAssertEqual(pictures.count, 2)
        let file = try await data.archive(includingPhotos: true).file()

        _ = await data.eraseEverything()
        XCTAssertEqual(try records(store), GarageRecords())
        await settle()

        try await data.restore(data.plan(BackupArchive(file: file), .replace))
        XCTAssertEqual(try records(store), before)
        XCTAssertEqual(try section.read(), logbook)
        let returned = try await photosHeld(before)
        XCTAssertEqual(returned, pictures)

        // And it is saved, under the names the store loads from.
        let reopened = self.store()
        XCTAssertEqual(try records(reopened), before)
        XCTAssertEqual(reopened.savedVehicles.first?.serviceHistory.first?.cost, 89.95)
        XCTAssertEqual(reopened.scanHistory.first?.dontPanic, "Line one.\n\"Quoted\" / slash \u{1F697} \u{2028}")
        XCTAssertEqual(reopened.savedVehicles.first?.lastOilChangeDate, Date(timeIntervalSince1970: 1_770_000_000.5))
    }

    private func photosHeld(_ records: GarageRecords) async throws -> [UUID: Data] {
        var out: [UUID: Data] = [:]
        for id in records.vehicles.compactMap(\.id) { out[id] = try await CarPhotoFiles(store: photos).data(for: id) }
        return out
    }

    /// The store deletes its photos a moment later, on its own.
    private func settle() async { try? await Task.sleep(for: .milliseconds(200)) }

    func testAFileReadsBackAsItWasWritten() async throws {
        let archive = try await app(filled()).archive(includingPhotos: true)
        let again = try BackupArchive(file: archive.file())
        XCTAssertEqual(again, archive)
        XCTAssertEqual(try again.file(), try archive.file())
        XCTAssertEqual(again.photos?.count, 2)
        XCTAssertEqual(again.created, when)
    }

    func testPhotosAreLeftOutByChoice() async throws {
        let data = app(try await filled())
        let without = try await data.archive(includingPhotos: false), with = try await data.archive(includingPhotos: true)
        XCTAssertNil(without.photos)
        XCTAssertNil(without.content["photos"])
        XCTAssertGreaterThan(try with.file().count, try without.file().count)
    }

    func testAnEmptyPhoneMakesAReadableBackup() async throws {
        let archive = try await app(store()).archive(includingPhotos: true)
        XCTAssertEqual(try BackupArchive(file: archive.file()), archive)
        XCTAssertTrue(DataSummary(archive).isEmpty)
    }

    func testNumbersAreExact() throws {
        for value: JSONValue in [.int(.max), .int(.min), .int(0), .double(0.1), .double(786_123_456.123456), .double(1e-300), .double(-0.5), .bool(true), .bool(false),
                                 .null, .string("1"), .string(""), .array([]), .object([:]), .array([.null, .bool(true), .int(1)])] {
            XCTAssertEqual(try JSONValue.parse(JSONValue.array([value]).data()), .array([value]))
        }
    }

    // MARK: Fields nobody knows yet

    func testUnknownKeysAreKeptInTheFile() async throws {
        var archive = try await app(filled()).archive(includingPhotos: false)
        archive.content["plates"] = .object(["state": .string("NY")])
        XCTAssertEqual(try BackupArchive(file: archive.file()).content["plates"], archive.content["plates"])
    }

    func testUnknownFieldsSurviveRestoringAndTheNextBackup() async throws {
        let store = try await filled(), data = app(store)
        var archive = try await data.archive(includingPhotos: false)
        func adding(_ record: JSONValue, _ fields: [String: JSONValue]) -> JSONValue { .object(record.object!.merging(fields) { $1 }) }
        let clears = JSONValue.array([.object(["id": .string(UUID().uuidString), "date": .double(1.5)])])
        var first = adding(archive.vehicles[0], ["someday": clears, "colour": .string("green")])
        first = adding(first, ["vehicle": adding(first["vehicle"]!, ["doors": .int(5)])])
        archive.content["vehicles"] = .array([first] + archive.vehicles.dropFirst())
        archive.content["scans"] = .array([adding(archive.scans[0], ["mood": .string("calm")])] + archive.scans.dropFirst())
        archive.content["sections"] = .object(["tires": .int(4)].merging(archive.sections) { $1 })
        archive.content["plates"] = .string("NY")
        let whole = try BackupArchive(file: archive.file())

        for mode in RestoreMode.allCases {
            _ = await data.eraseEverything()
            await settle()
            try await data.restore(data.plan(whole, mode))
            let next = try await data.archive(includingPhotos: false)
            for key in Set(next.content.keys).union(whole.content.keys) { XCTAssertEqual(next.content[key], whole.content[key], "\(mode) \(key)") }
        }
        // Once the app is used, the known fields move on and the unknown ones stay.
        store.updateMileage(for: store.savedVehicles[0].id, mileage: 50_000)
        let later = try await data.archive(includingPhotos: false).vehicles[0]
        XCTAssertEqual(later["currentMileage"]?.number, 50_000)
        XCTAssertEqual(later["colour"], .string("green"))
        XCTAssertEqual(later["vehicle"]?["doors"], .int(5))

        _ = await data.eraseEverything()
        XCTAssertTrue(data.unknown.read().isEmpty)
    }

    func testOwnershipAndClearedCodesComeThroughWhicheverStoreThisIs() async throws {
        // The garage store adds these two; this one may not have them. Either way they are kept.
        let data = app(store())
        let saved = try JSONValue.parse(JSONEncoder().encode(SavedVehicle(vehicle: car())))
        let clears = JSONValue.array([.object(["id": .string(UUID().uuidString), "date": .int(800_000_000)])])
        let owned = JSONValue.object(saved.object!.merging(["isMine": .bool(false), "codeClears": clears]) { $1 })
        let file = try archive(["vehicles": .array([owned]), "scans": .array([]), "notMine": .array([.string("vin:X")])])
        try await data.restore(data.plan(BackupArchive(file: file), .replace))
        let next = try await data.archive(includingPhotos: false)
        XCTAssertEqual(next.vehicles[0]["isMine"], .bool(false))
        XCTAssertEqual(next.vehicles[0]["codeClears"], clears)
        XCTAssertEqual(next.notMine, ["vin:X"])
        XCTAssertEqual(defaults.stringArray(forKey: "carsNotMine"), ["vin:X"])
    }

    // MARK: Refusals

    func testOtherVersionsAreRefused() async throws {
        let file = try await app(filled()).archive(includingPhotos: false).file()
        XCTAssertEqual(refusal(relabeled(file) { $0.replacingOccurrences(of: "\"version\":1", with: "\"version\":2") }), .newer)
        XCTAssertEqual(refusal(relabeled(file) { $0.replacingOccurrences(of: "\"version\":1", with: "\"version\":0") }), .older)
        XCTAssertEqual(refusal(relabeled(file) { $0.replacingOccurrences(of: "\"version\":1", with: "\"version\":-4") }), .older)
        for odd in ["\"version\":\"1\"", "\"version\":1.5", "\"version\":null", "\"other\":1"] {
            XCTAssertEqual(refusal(relabeled(file) { $0.replacingOccurrences(of: "\"version\":1", with: odd) }), .damaged, odd)
        }
        // A newer one is named as newer even when nothing else in it can be read.
        XCTAssertEqual(refusal(Data(#"{"format":"cleardrive-backup","version":9,"z":[1]}"#.utf8)), .newer)
        XCTAssertNil(refusal(file))
    }

    func testDamagedFilesAreRefused() async throws {
        let file = try await app(filled()).archive(includingPhotos: false).file()
        for length in [file.count - 1, file.count / 2, file.firstIndex(of: 10)! + 1, file.firstIndex(of: 10)!] {
            XCTAssertEqual(refusal(file.prefix(length)), .damaged, "cut to \(length)")
        }
        XCTAssertEqual(refusal(file + Data([32])), .damaged)
        let start = file.firstIndex(of: 10)! + 1
        for at in stride(from: start, to: file.count, by: max(1, file.count / 60)) {
            var bad = file
            bad[at] ^= 1
            XCTAssertEqual(refusal(bad), .damaged, "byte \(at)")
        }
        for at in stride(from: 0, to: start, by: 5) {
            var bad = file
            bad[at] = 0
            XCTAssertNotNil(refusal(bad), "header byte \(at)")
        }
        XCTAssertEqual(refusal(relabeled(file) { $0.replacingOccurrences(of: "\"created\":\"2", with: "\"created\":\"x") }), .damaged)
    }

    func testOtherFilesAreRefused() async throws {
        XCTAssertEqual(refusal(Data()), .empty)
        for text in ["hello", "{}", "[1,2]", "{\"format\":\"other\"}\n{}", "\n\n", "{\"format\":\"cleardrive-backup\""] {
            XCTAssertEqual(refusal(Data(text.utf8)), .notABackup, text)
        }
        XCTAssertEqual(refusal(png()), .notABackup)
        let export = try await app(filled()).export()
        XCTAssertEqual(refusal(export), .export)
        XCTAssertEqual(refusal(try BackupSeal.seal(Data("x".utf8), with: BackupSeal.newKey())), .sealed)
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            XCTAssertNotNil(refusal(Data((0..<Int.random(in: 1...400)).map { _ in UInt8.random(in: 0...255, using: &generator) })))
        }
    }

    func testRecordsInTheWrongShapeAreRefused() async throws {
        let held = try await records(filled())
        let vehicle = held.vehicles[0], scan = held.scans[0], id = vehicle.id!.uuidString
        func without(_ record: JSONValue, _ key: String) -> JSONValue { .object(record.object!.filter { $0.key != key }) }
        let good: [String: JSONValue] = ["vehicles": .array([vehicle]), "scans": .array([scan])]
        XCTAssertNil(refusal(try archive(good)))
        let bad: [[String: JSONValue]] = [
            [:], ["vehicles": .array([])], ["vehicles": .object([:]), "scans": .array([])],
            ["vehicles": .array([vehicle, vehicle])], ["scans": .array([scan, scan])], ["vehicles": .array([without(vehicle, "id")])],
            ["scans": .array([without(scan, "id")])], ["vehicles": .array([.int(1)])],
            ["photos": .array([])], ["photos": .object([id: .string("not a picture")])], ["photos": .object([id: .string(Data("hello".utf8).base64EncodedString())])],
            ["photos": .object([id: .int(1)])], ["photos": .object(["../../etc": .string(png().base64EncodedString())])],
            ["photos": .object([id: .string(png().dropLast(9).base64EncodedString())])],
            ["sections": .array([])], ["notMine": .string("x")]
        ]
        for (index, change) in bad.enumerated() {
            let content = index < 3 ? change : good.merging(change) { $1 }
            XCTAssertEqual(refusal(try archive(content)), .damaged, "\(index)")
        }
    }

    func testRecordsThisVersionCannotHoldAreRefusedBeforeAnythingChanges() async throws {
        let store = try await filled(), data = app(store), before = try records(store)
        var vehicle = before.vehicles[0].object!
        vehicle["id"] = .string(UUID().uuidString)
        vehicle["serviceHistory"] = .array([.object(["id": .string(UUID().uuidString), "type": .string("Flux Capacitor"), "date": .int(1), "mileage": .int(1)])])
        let odd = try BackupArchive(file: archive(["vehicles": .array([.object(vehicle)]), "scans": .array([])]))
        for mode in RestoreMode.allCases {
            do { _ = try await data.plan(odd, mode); XCTFail("accepted") } catch { XCTAssertEqual(error as? ArchiveProblem, .unknownRecords) }
        }
        XCTAssertEqual(try records(store), before)
    }

    func testEveryRefusalIsInPlainWords() {
        XCTAssertEqual(Set(ArchiveProblem.allCases.map(\.title)).count, ArchiveProblem.allCases.count)
        for problem in ArchiveProblem.allCases {
            let words = "\(problem.title) \(problem.message)"
            XCTAssertTrue(problem.message.hasSuffix("."))
            for jargon in ["JSON", "SHA", "checksum", "decode", "parse", "nil", "error", "invalid", "schema", "corrupt"] {
                XCTAssertFalse(words.lowercased().contains(jargon.lowercased()), "\(problem): \(jargon)")
            }
        }
    }

    func testReadingAFileFromDisk() async throws {
        let file = folder.appending(path: BackupArchive.fileName(when))
        let archive = try await app(filled()).archive(includingPhotos: true)
        try await archive.writing().write(to: file)
        let read = try await BackupArchive.read(file)
        XCTAssertEqual(read, archive)
        do { _ = try await BackupArchive.read(folder.appending(path: "none")); XCTFail("read") } catch { XCTAssertEqual(error as? ArchiveProblem, .unreadable) }
    }

    // MARK: Adding to this phone

    private func incoming(_ cars: [SavedVehicle] = [], scans: [ScanResult] = [], photos: [UUID: Data]? = nil) throws -> BackupArchive {
        func json(_ value: some Encodable) throws -> JSONValue { try JSONValue.parse(JSONEncoder().encode(value)) }
        var content: [String: JSONValue] = ["vehicles": .array(try cars.map(json)), "scans": .array(try scans.map(json))]
        if let photos { content["photos"] = .object(photos.reduce(into: [:]) { $0[$1.key.uuidString] = .string($1.value.base64EncodedString()) }) }
        return try BackupArchive(file: archive(content))
    }

    private func add(_ archive: BackupArchive, to data: AppData) async throws -> RestorePlan {
        let plan = try await data.plan(archive, .merge)
        try await data.restore(plan)
        return plan
    }

    func testAddingItsOwnBackupChangesNothing() async throws {
        let store = try await filled(), data = app(store), before = try records(store)
        let plan = try await data.plan(data.archive(includingPhotos: true), .merge)
        XCTAssertTrue(plan.changesNothing)
        try await data.restore(plan)
        XCTAssertEqual(try records(store), before)
    }

    func testANewCarAndItsScansAreAdded() async throws {
        let store = try await filled(), data = app(store)
        let volvo = SavedVehicle(vehicle: car("V70", year: "2004", make: "Volvo", trim: nil)), picture = png(0.5)
        let plan = try await add(incoming([volvo], scans: [scan(volvo.vehicle, 50), scan(volvo.vehicle, 200)], photos: [volvo.id: picture]), to: data)
        XCTAssertEqual([plan.addedCars.count, plan.addedScans, plan.newPhotos.count, plan.removedCars, plan.removedScans, plan.removedPhotos.count], [1, 2, 1, 0, 0, 0])
        XCTAssertEqual(store.savedVehicles.map(\.vehicle.model), ["Land Cruiser", "A4", "V70"])
        XCTAssertEqual(store.scanHistory.map(\.timestamp), store.scanHistory.map(\.timestamp).sorted(by: >))
        let kept = try await CarPhotoFiles(store: photos).data(for: volvo.id)
        XCTAssertEqual(kept, picture)
        XCTAssertEqual(RestoreView.gain(plan), "New: 1 car, 2 scans, and 1 car photo.")
    }

    func testWhatIsHereWinsAndGapsAreFilled() async throws {
        let store = store(), data = app(store)
        store.saveVehicle(car(vin: "V1"))
        let mine = store.savedVehicles[0].id
        store.updateMileage(for: mine, mileage: 60_000)
        let shared = ServiceRecord(type: .tireRotation, date: when, mileage: 50_000)
        store.addServiceRecord(for: mine, record: shared)

        var theirs = SavedVehicle(vehicle: car(vin: "v1 "), imageURL: "https://example.test/x.png", currentMileage: 40_000, lastOilChangeMileage: 39_000)
        theirs.serviceHistory = [shared, ServiceRecord(type: .oilChange, date: when, mileage: 39_000)]
        theirs.vehicle.engine = "2.0L"
        let plan = try await add(incoming([theirs]), to: data)

        XCTAssertEqual(plan.addedCars.count, 0)
        XCTAssertEqual(plan.addedServices, 1)
        XCTAssertEqual(store.savedVehicles.count, 1)
        let car = store.savedVehicles[0]
        XCTAssertEqual(car.id, mine)
        XCTAssertEqual(car.currentMileage, 60_000)
        XCTAssertEqual(car.lastOilChangeMileage, 39_000)
        XCTAssertEqual(car.vehicle.engine, "2.0L")
        XCTAssertEqual(car.vehicle.vin, "V1")
        XCTAssertEqual(Set(car.serviceHistory.map(\.type)), [.tireRotation, .oilChange])
    }

    func testTheNewerLastScanIsKeptWhole() async throws {
        for isNewer in [true, false] {
            let store = store(), data = app(store)
            store.clearAllData()
            await settle()
            var here = scan(car(), 100)
            here.urgency = "Here"
            store.saveVehicle(car(), scanResult: here)
            store.savedVehicles[0].lastScanned = here.timestamp
            var there = scan(car(), isNewer ? 200 : 0)
            there.ifIgnored = "There"
            let theirs = SavedVehicle(id: store.savedVehicles[0].id, vehicle: car(), lastScanned: there.timestamp, lastScanResult: there)
            _ = try await add(incoming([theirs]), to: data)
            let last = store.savedVehicles[0].lastScanResult
            XCTAssertEqual(last?.urgency, isNewer ? nil : "Here")
            XCTAssertEqual(last?.ifIgnored, isNewer ? "There" : nil)
            XCTAssertEqual(store.savedVehicles[0].lastScanned, isNewer ? there.timestamp : here.timestamp)
        }
    }

    func testWhichCarsAreTheSame() async throws {
        // (this phone's, the backup's, one car after)
        let cases: [(VehicleInfo, VehicleInfo, Bool)] = [
            (car(vin: "A"), car("Renamed", vin: "a"), true), (car(vin: "A"), car(vin: "B"), false), (car(), car(), true),
            (car(), car(vin: "A"), true), (car(vin: "A"), car(), true), (car(), car(trim: "Premium"), false), (car("a4 "), car("A4"), true), (car(vin: ""), car(), true)
        ]
        for (index, (mine, theirs, isSame)) in cases.enumerated() {
            let store = store(), data = app(store)
            store.savedVehicles = [SavedVehicle(vehicle: mine)]
            _ = try await add(incoming([SavedVehicle(vehicle: theirs)]), to: data)
            XCTAssertEqual(store.savedVehicles.count, isSame ? 1 : 2, "case \(index)")
        }
    }

    func testTwoAlikeCarsAreNeverMadeOneByAGuess() async throws {
        let store = store(), data = app(store)
        store.savedVehicles = [SavedVehicle(vehicle: car(vin: "A")), SavedVehicle(vehicle: car(vin: "B"))]
        _ = try await add(incoming([SavedVehicle(vehicle: car())]), to: data)
        XCTAssertEqual(store.savedVehicles.count, 3)
        // Two alike cars in one backup stay two.
        _ = try await add(incoming([SavedVehicle(vehicle: car("Q5")), SavedVehicle(vehicle: car("Q5"))]), to: data)
        XCTAssertEqual(store.savedVehicles.filter { $0.vehicle.model == "Q5" }.count, 2)
    }

    func testAPhotoHereIsKeptAndAMatchedCarGetsOne() async throws {
        let store = store(), data = app(store)
        store.savedVehicles = [SavedVehicle(vehicle: car(vin: "A")), SavedVehicle(vehicle: car("Q5", vin: "B"))]
        let (first, second) = (store.savedVehicles[0].id, store.savedVehicles[1].id)
        let files = CarPhotoFiles(store: photos)
        try await files.write(png(1), for: first)
        let a = SavedVehicle(vehicle: car(vin: "A")), b = SavedVehicle(vehicle: car("Q5", vin: "B"))
        let plan = try await add(incoming([a, b], photos: [a.id: png(0), b.id: png(0.5), UUID(): png(0.2)]), to: data)
        XCTAssertEqual(Set(plan.newPhotos.keys), [second])
        let kept = try await files.data(for: first), gained = try await files.data(for: second)
        XCTAssertEqual(kept, png(1))
        XCTAssertEqual(gained, png(0.5))
    }

    func testPhotosCarryNothingButPixels() async throws {
        let store = store(), data = app(store), id = UUID()
        var tagged = png()
        let text = Data([0, 0, 0, 5]) + Data("tEXtHELLO".utf8) + Data([0, 0, 0, 0])
        tagged.insert(contentsOf: text, at: 33)
        _ = try await add(incoming([SavedVehicle(id: id, vehicle: car())], photos: [id: tagged]), to: data)
        let kept = try await CarPhotoFiles(store: photos).data(for: id)
        XCTAssertEqual(kept, png())
    }

    // MARK: Replacing

    func testReplaceLeavesOnlyTheBackup() async throws {
        let store = try await filled(), data = app(store)
        let before = try records(store)
        let volvo = SavedVehicle(vehicle: car("V70", year: "2004", make: "Volvo", trim: nil))
        let plan = try await data.plan(incoming([volvo], scans: [scan(volvo.vehicle, 1)], photos: [volvo.id: png(0.5)]), .replace)
        XCTAssertEqual([plan.removedCars, plan.removedScans, plan.removedPhotos.count, plan.addedCars.count], [2, 4, 2, 1])
        XCTAssertEqual(RestoreView.loss(plan), "Removes 2 cars, 4 scans, and 2 car photos that are only on this phone.")
        try await data.restore(plan)
        XCTAssertEqual(store.savedVehicles.map(\.id), [volvo.id])
        XCTAssertEqual(store.scanHistory.count, 1)
        XCTAssertNil(try section.read())
        XCTAssertNil(defaults.stringArray(forKey: "carsNotMine"))
        let old = try await photosHeld(before)
        XCTAssertTrue(old.isEmpty)
    }

    func testReplacingFromABackupWithoutPhotosKeepsPhotosOfCarsThatStay() async throws {
        let store = try await filled(), data = app(store)
        var archive = try await data.archive(includingPhotos: false)
        let stays = archive.vehicles[0].id!, goes = archive.vehicles[1].id!
        archive.content["vehicles"] = .array([archive.vehicles[0]])
        let plan = try await data.plan(archive, .replace)
        XCTAssertEqual(plan.removedPhotos, [goes])
        try await data.restore(plan)
        let files = CarPhotoFiles(store: photos)
        let kept = try await files.data(for: stays), gone = try await files.data(for: goes)
        XCTAssertNotNil(kept)
        XCTAssertNil(gone)
        // With photos, a car whose photo is not in it has none after.
        archive.content["photos"] = .object([:])
        let bare = try await data.plan(archive, .replace)
        XCTAssertEqual(bare.removedPhotos, [stays])
    }

    // MARK: When something fails

    private struct BrokenSection: BackupSection {
        let key = "broken", name = "Broken"
        func read() throws -> JSONValue? { nil }
        func replace(with value: JSONValue?) throws { if value != nil { throw CocoaError(.fileWriteOutOfSpace) } }
    }

    func testAFailedRestorePutsEverythingBack() async throws {
        let store = try await filled(), pictures = Failing(photos)
        let before = try records(store), logbook = try section.read(), held = try await photosHeld(before)
        let volvo = SavedVehicle(vehicle: car("V70", year: "2004", make: "Volvo", trim: nil))
        var archive = try incoming([volvo], scans: [scan(volvo.vehicle, 1)], photos: [volvo.id: png(0.5), UUID(): png()])
        archive.content["sections"] = .object(["broken": .int(1), "logbook": .object(["fuel.json": .int(2)])])
        for (mode, fails) in [(RestoreMode.merge, true), (.replace, true), (.merge, false), (.replace, false)] {
            pictures.failsWriting = fails
            let data = app(store, pictures: pictures, sections: fails ? [section] : [section, BrokenSection()])
            let plan = try await data.plan(archive, mode)
            do { try await data.restore(plan); XCTFail("restored") } catch {}
            XCTAssertEqual(try records(store), before)
            XCTAssertEqual(try section.read(), logbook)
            XCTAssertTrue(data.unknown.read().isEmpty)
            let after = try await photosHeld(before), stray = try await CarPhotoFiles(store: photos).data(for: volvo.id)
            XCTAssertEqual(after, held)
            XCTAssertNil(stray)
        }
    }

    func testAScanThatArrivesMeanwhileIsNotLost() async throws {
        let store = try await filled(), data = app(store)
        let plan = try await data.plan(incoming([SavedVehicle(vehicle: car("V70"))]), .replace)
        store.addScanResult(scan(car(), 999))
        do { try await data.restore(plan); XCTFail("restored") } catch { XCTAssertEqual(error as? RestoreFailure, .changedMeanwhile) }
        XCTAssertEqual(store.scanHistory.count, 5)
    }

    // MARK: Other features' files

    func testSectionFilesStayInTheirFolder() async throws {
        for name in ["../escape.json", "a/b.json", ".hidden.json", "note.txt", "..", ""] {
            XCTAssertThrowsError(try section.check(.object([name: .int(1)])), name)
            XCTAssertThrowsError(try section.replace(with: .object([name: .int(1)])), name)
        }
        let only = JSONFileSection(key: "k", name: "n", folder: folder.appending(path: "logbook"), files: ["fuel.json"])
        XCTAssertThrowsError(try only.check(.object(["other.json": .int(1)])))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appending(path: "escape.json").path))
        XCTAssertThrowsError(try section.check(.array([])))
    }

    func testSectionsAreAddedRecordByRecord() async throws {
        let data = app(store()), one = UUID().uuidString, two = UUID().uuidString
        func entry(_ id: String, _ gallons: Double) -> JSONValue { .object(["id": .string(id), "gallons": .double(gallons)]) }
        try section.replace(with: .object(["fuel.json": .array([entry(one, 10.5)])]))
        var archive = try incoming()
        archive.content["sections"] = .object(["logbook": .object(["fuel.json": .array([entry(one, 99.5), entry(two, 8.5)])])])
        _ = try await add(archive, to: data)
        XCTAssertEqual(try section.read(), .object(["fuel.json": .array([entry(one, 10.5), entry(two, 8.5)])]))
    }

    func testChangedFilesTellTheirFeature() async throws {
        var told = 0
        let section = JSONFileSection(key: "k", name: "n", folder: folder.appending(path: "x"), didChange: { told += 1 })
        try section.replace(with: .object(["a.json": .int(1)]))
        try section.replace(with: nil)
        XCTAssertEqual(told, 2)
        XCTAssertNil(try section.read())
    }

    // MARK: Export

    func testExportIsReadableAndWhole() async throws {
        let store = try await filled()
        let data = try app(store).export()
        let export = try JSONValue.parse(data)
        XCTAssertEqual(export["format"], .string("cleardrive-export"))
        XCTAssertEqual(export["vehicles"]?.array?.count, 2)
        XCTAssertEqual(export["scans"]?.array?.count, 4)
        XCTAssertEqual(export["scans"]?.array?.first?["dontPanic"]?.string, store.scanHistory[0].dontPanic)
        XCTAssertEqual(export["scans"]?.array?.first?["timestamp"]?.string, Date(timeIntervalSince1970: 1_780_000_300).formatted(.iso8601))
        XCTAssertEqual(export["carsNotMine"], .array([.string("vin:NOTMINE")]))
        XCTAssertNotNil(export["logbook"])
        XCTAssertNil(export["photos"])
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\n  \"about\""))
        // Nothing recorded is nothing written.
        XCTAssertNil(export["scans"]?.array?.first?["coolantTemp"])
    }

    // MARK: Deleting everything

    private func signedIn(_ server: FakeAccountServer, _ secrets: MemorySecrets) async -> AccountModel {
        let account = AccountModel(isConfigured: true, client: server, secrets: secrets, credentials: FakeCredentials(), defaults: defaults)
        await account.prepare()
        await account.signIn(token: FakeAccountServer.token(challenge: account.challenge!), user: "user-1")
        return account
    }

    func testDeleteEverythingTakesAllOfIt() async throws {
        let store = try await filled(), server = FakeAccountServer(), secrets = MemorySecrets()
        let account = await signedIn(server, secrets)
        await account.backUp(Data("file".utf8))
        var ran: [String] = []
        let caches = folder.appending(path: "caches", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: caches.appending(path: "inner"), withIntermediateDirectories: true)
        try Data([1]).write(to: caches.appending(path: "inner/a"))
        for (key, value) in ["resultsArrived": "x", "hasOnboarded": "y", "useMetricUnits": "z", "feedbackSounds": "w", "NSSystem": "en"] { defaults.set(value, forKey: key) }
        let data = app(store, account: account, erasers: [EraseStep("Reminders") { ran.append("reminders") }, EraseStep("Caches") { try EraseStep.emptied([caches]) },
                                                          .remembered(defaults: defaults, domain: suite)])
        let ids = store.savedVehicles.map(\.id)
        var seen: [EraseOutcome] = []
        let outcomes = await data.eraseEverything { seen.append($0) }
        await settle()

        XCTAssertEqual(outcomes, seen)
        XCTAssertTrue(outcomes.allSatisfy(\.isDone))
        XCTAssertEqual(outcomes.first?.name, "Account and its backup")
        XCTAssertEqual(ran, ["reminders"])
        XCTAssertTrue(store.savedVehicles.isEmpty && store.scanHistory.isEmpty)
        for id in ids {
            let photo = try await CarPhotoFiles(store: photos).data(for: id)
            XCTAssertNil(photo)
        }
        XCTAssertNil(try section.read())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: caches.path), [])
        XCTAssertTrue(server.accounts.isEmpty && server.sessions.isEmpty && secrets.items.isEmpty)
        XCTAssertFalse(account.isSignedIn)
        XCTAssertEqual(Set(defaults.persistentDomain(forName: suite)?.keys.map { $0 } ?? []), ["useMetricUnits", "feedbackSounds", "NSSystem", AccountModel.installedKey])
        XCTAssertTrue(self.store().savedVehicles.isEmpty)
    }

    func testDeletingGoesOnPastAFailureAndSaysWhatIsLeft() async throws {
        let store = try await filled(), server = FakeAccountServer(), secrets = MemorySecrets()
        let account = await signedIn(server, secrets)
        server.fails = .offline
        let data = app(store, account: account, erasers: [EraseStep("Reminders") { throw CocoaError(.featureUnsupported) }])
        let outcomes = await data.eraseEverything()
        XCTAssertEqual(outcomes.filter { !$0.isDone }.map(\.name), ["Account and its backup", "Reminders"])
        XCTAssertTrue(store.savedVehicles.isEmpty)
        // Still signed in, so it can be tried again.
        XCTAssertTrue(account.isSignedIn)
        server.fails = nil
        let again = await data.eraseEverything()
        XCTAssertEqual(again.first, EraseOutcome(name: "Account and its backup", isDone: true))
        XCTAssertTrue(server.accounts.isEmpty)
    }

    func testTheAccountIsNotAskedForWhenOff() async throws {
        let outcomes = await app(store()).eraseEverything()
        XCTAssertFalse(outcomes.contains { $0.name.contains("ccount") || $0.name.contains("iCloud") })
    }

    // MARK: iCloud

    func testICloudIsNotSetUp() async {
        XCTAssertFalse(CloudBackupFactory.make().isConfigured)
    }

    private final class FakeCloud: CloudBackup {
        let isConfigured = true
        var file: Data?
        func date() async throws -> Date? { file.map { _ in .now } }
        func save(_ data: Data) async throws { file = data }
        func load() async throws -> Data? { file }
        func delete() async throws { file = nil }
    }

    func testACloudBackupIsRestoredAndDeletedLikeAnyOther() async throws {
        let store = try await filled(), cloud = FakeCloud()
        let data = AppData(records: VehicleRecordStore(store: store, defaults: defaults), pictures: CarPhotoFiles(store: photos), sections: [section],
                           unknown: UnknownFields(file: folder.appending(path: "u.json")), cloud: cloud,
                           account: AccountModel(isConfigured: false, client: NoAccountServer(), secrets: MemorySecrets(), defaults: defaults), erasers: [], app: "1")
        try await cloud.save(data.archive(includingPhotos: true).file())
        XCTAssertEqual(DataSummary(try BackupArchive(file: cloud.file!)).cars.count, 2)
        let outcomes = await data.eraseEverything()
        XCTAssertTrue(outcomes.contains(EraseOutcome(name: "iCloud backup", isDone: true)))
        XCTAssertNil(cloud.file)
    }

    // MARK: Words and look

    func testCounts() async throws {
        let summary = try await app(filled()).summary()
        XCTAssertEqual(summary.line, "2 cars, 4 scans, 2 services, 2 car photos")
        XCTAssertEqual(DataSummary.count(1, "car"), "1 car")
        XCTAssertEqual(BackupArchive.fileName(Date(timeIntervalSince1970: 0), calendar: { var c = Calendar(identifier: .gregorian); c.timeZone = .gmt; return c }()), "ClearDrive backup 1970-01-01.cleardrive")
    }

    func testTextContrastInLightAppearance() throws {
        func channels(_ color: Color) -> [Double] {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            let light = UITraitCollection(userInterfaceStyle: .light)
            UIColor(color).resolvedColor(with: light).getRed(&r, green: &g, blue: &b, alpha: &a)
            return [r, g, b].map(Double.init)
        }
        func luminance(_ color: Color) -> Double {
            let linear = channels(color).map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        func contrast(_ a: Color, _ b: Color) -> Double {
            let pair = [luminance(a), luminance(b)].sorted()
            return (pair[1] + 0.05) / (pair[0] + 0.05)
        }
        for ground in [Palette.page, Palette.surface, Palette.wall, Palette.wall.mix(with: .white, by: dataLight, in: .device)] {
            for text in [Palette.ink, Palette.subtext, Palette.link, Color.dataDanger] { XCTAssertGreaterThanOrEqual(contrast(text, ground), 4.5, "\(text) on \(ground)") }
            for mark in [Palette.zoneOK, Palette.zoneCaution] { XCTAssertGreaterThanOrEqual(contrast(mark, ground), 3) }
        }
        XCTAssertGreaterThanOrEqual(contrast(Palette.onFill, Palette.fill), 4.5)
    }
}
