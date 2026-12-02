//
//  BackupJoinTests.swift
//  ClearDriveTests
//
//  The locked backup file, and what the joined features put in a backup and in Delete everything.
//

import XCTest
@testable import ClearDrive

final class BackupLockTests: XCTestCase {
    private func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    /// RFC 7914, section 11: the first 32 bytes of its PBKDF2-HMAC-SHA-256 answers.
    func testTheKeyIsPBKDF2() throws {
        XCTAssertEqual(hex(try BackupLock.key("passwd", salt: Data("salt".utf8), rounds: 1)),
                       "55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc")
        XCTAssertEqual(hex(try BackupLock.key("Password", salt: Data("NaCl".utf8), rounds: 80_000)),
                       "4ddcd8f60b98be21830cee5ef22701f9641a4418d04c0414aeff08876b34ab56")
    }

    func testALockedFileOpensOnlyWithItsPassphrase() throws {
        let body = Data("VIN 1FTFX1FIXTURE4821".utf8)
        let locked = try BackupLock.lock(body, passphrase: "four plain words here")
        XCTAssertTrue(BackupLock.isLocked(locked))
        XCTAssertNil(locked.range(of: Data("FIXTURE".utf8)), "Nothing readable is left")
        XCTAssertEqual(try BackupLock.open(locked, passphrase: "four plain words here"), body)
        XCTAssertThrowsError(try BackupLock.open(locked, passphrase: "Four plain words here")) { XCTAssertEqual($0 as? BackupLock.Problem, .notOpened) }
        XCTAssertNotEqual(try BackupLock.lock(body, passphrase: "four plain words here"), locked, "A new salt every time")
    }

    func testAChangedFileIsRefused() throws {
        let locked = try BackupLock.lock(Data("records".utf8), passphrase: "four plain words here")
        var last = locked
        last[last.endIndex - 1] ^= 1
        XCTAssertThrowsError(try BackupLock.open(last, passphrase: "four plain words here"))
        XCTAssertThrowsError(try BackupLock.open(locked.dropLast(30), passphrase: "four plain words here"))
        // The header is part of what is checked.
        let weaker = Data(String(decoding: locked.prefix(28), as: UTF8.self).replacingOccurrences(of: "600000", with: "100000").utf8) + locked.dropFirst(28)
        XCTAssertThrowsError(try BackupLock.open(weaker, passphrase: "four plain words here"))
        XCTAssertThrowsError(try BackupLock.open(Data("CDLOCK1\npbkdf2-sha256 999999999 AAAA\n".utf8), passphrase: "x")) { XCTAssertEqual($0 as? BackupLock.Problem, .damaged) }
    }

    func testAShortPassphraseIsRefused() {
        XCTAssertThrowsError(try BackupLock.lock(Data(), passphrase: "short")) { XCTAssertEqual($0 as? BackupLock.Problem, .tooShort) }
    }

    func testALockedArchiveSaysItIsLockedThenReads() async throws {
        let archive = BackupArchive(created: .now, app: "1.0", content: ["vehicles": .array([]), "scans": .array([])])
        let locked = try BackupLock.lock(archive.file(), passphrase: "four plain words here")
        XCTAssertThrowsError(try BackupArchive(file: locked)) { XCTAssertEqual($0 as? ArchiveProblem, .locked) }
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).cleardrive")
        defer { try? FileManager.default.removeItem(at: url) }
        try locked.write(to: url)
        let read = try await BackupArchive.read(url, passphrase: "four plain words here")
        XCTAssertEqual(read, archive)
    }
}

@MainActor
final class BackupSectionTests: XCTestCase {
    private var folder: URL!
    private var logbook: LogbookStore!

    override func setUp() async throws {
        folder = URL.temporaryDirectory.appending(path: "BackupSectionTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        logbook = LogbookStore(fileURL: folder.appending(path: "logbook.json"))
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private let entry = LogEntry(kind: .fillUp, date: Date(timeIntervalSince1970: 1_790_000_000), odometerKm: 1_000, fuelLiters: 40, isFullTank: true)

    func testTheLogbookComesBackAsItWas() async throws {
        let car = UUID(), section = LogbookSection(store: logbook)
        XCTAssertNil(try section.read())
        logbook.add(entry, to: car)
        let saved = try XCTUnwrap(section.read())
        try section.check(saved)
        try section.replace(with: nil)
        XCTAssertTrue(logbook.entries(for: car).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: logbook.fileURL.path))
        try section.replace(with: saved)
        XCTAssertEqual(logbook.entries(for: car), [entry])
        XCTAssertThrowsError(try section.check(.object(["version": .int(99), "cars": .object([:])])))
    }

    /// A car in the backup that is already here under another id keeps its entries with it.
    func testTheLogbookFollowsItsCar() async throws {
        let theirs = UUID(), mine = UUID(), section = LogbookSection(store: logbook)
        logbook.add(entry, to: theirs)
        let moved = section.moved(try XCTUnwrap(section.read()), cars: [theirs: mine])
        try section.replace(with: moved)
        XCTAssertEqual(logbook.entries(for: mine), [entry])
        XCTAssertTrue(logbook.entries(for: theirs).isEmpty)
    }

    func testRemindersComeBackOnOrOff() async throws {
        let suite = "BackupSectionTests-\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let section = ReminderSection(store: VehicleStore(defaults: defaults, photos: CarPhotoStore(directory: folder)), defaults: defaults)
        XCTAssertNil(try section.read())
        defaults.set(true, forKey: ServiceNotifications.key)
        let saved = try XCTUnwrap(section.read())
        try section.replace(with: nil)
        XCTAssertFalse(defaults.bool(forKey: ServiceNotifications.key))
        try section.replace(with: saved)
        XCTAssertTrue(defaults.bool(forKey: ServiceNotifications.key))
        XCTAssertThrowsError(try section.check(.object(["on": .string("yes")])))
    }

    func testOwnershipAndNotMineAreInTheBackup() async throws {
        let suite = "BackupSectionTests-\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = VehicleStore(defaults: defaults, photos: CarPhotoStore(directory: folder))
        store.saveVehicle(VehicleInfo(year: "2025", make: "Audi", model: "A4"))
        store.savedVehicles[0].isMine = false
        store.rememberNotMine(VehicleInfo(year: "2016", make: "Buick", model: "Enclave"))
        let held = try VehicleRecordStore(store: store, defaults: defaults).read()
        XCTAssertEqual(held.vehicles.first?["isMine"], .bool(false))
        XCTAssertEqual(held.notMine.count, 1)
    }

    /// Every store the app keeps beside the cars and scans is in a backup, and goes with Delete everything.
    func testEveryFeatureIsRegistered() async {
        let suite = "BackupSectionTests-\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = VehicleStore(defaults: defaults, photos: CarPhotoStore(directory: folder))
        XCTAssertEqual(AppSections.all(store: store).map(\.key), ["logbook", "reminders", "advanced"])
    }

    func testWhatIsMadeAgainIsDeleted() async throws {
        let cache = RecallsCache().url, reports = FileManager.default.temporaryDirectory.appending(path: "ClearDrive-reports", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: cache)
        try FileManager.default.createDirectory(at: reports, withIntermediateDirectories: true)
        try await AppSections.remade.run()
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: reports.path))
        try await AppSections.remade.run()
    }
}
