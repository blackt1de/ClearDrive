//
//  BackupStores.swift
//  ClearDrive
//
//  What a backup reads from and writes to, as protocols, and the app's own stores behind them.
//  The records go through as JSON, so a store that gains a field needs nothing changed here.
//

import ImageIO
import SwiftUI
import UserNotifications
import WebKit

// MARK: - Protocols

nonisolated struct GarageRecords: Equatable, Sendable {
    var vehicles: [JSONValue] = []
    /// Newest first.
    var scans: [JSONValue] = []
    /// Cars the person said are not theirs.
    var notMine: [String] = []
}

@MainActor protocol GarageRecordStore {
    func read() throws -> GarageRecords
    /// Throws, changing nothing, when a record is not one this app can hold.
    func check(_ records: GarageRecords) throws
    /// The records as this version of the app would keep them.
    func normalized(_ records: GarageRecords) throws -> GarageRecords
    func replace(with records: GarageRecords) throws
    func erase()
    /// The records as text to read, with dates written out.
    func readable() throws -> JSONValue
}

protocol CarPictureStore: Sendable {
    func data(for id: UUID) async throws -> Data?
    func write(_ data: Data, for id: UUID) async throws
    func delete(for id: UUID) async throws
    func removeAll() async throws
}

/// Another feature's records: the logbook, reminders, readings. Register one in `AppData`.
@MainActor protocol BackupSection {
    /// Its name in the file. Never changes once released.
    var key: String { get }
    /// Its name on the delete page.
    var name: String { get }
    /// Nil when there is nothing.
    func read() throws -> JSONValue?
    func check(_ value: JSONValue) throws
    /// Replaces what is there. Nil empties it.
    func replace(with value: JSONValue?) throws
    /// The same records under the ids the backup's cars have on this phone.
    func moved(_ value: JSONValue, cars: [UUID: UUID]) -> JSONValue
}

extension BackupSection {
    func check(_ value: JSONValue) throws {}
    func moved(_ value: JSONValue, cars: [UUID: UUID]) -> JSONValue { value }
}

// MARK: - Vehicles and scans

/// `VehicleStore`, whichever version. Its lists are set and saved under the names it loads from.
struct VehicleRecordStore: GarageRecordStore {
    let store: VehicleStore
    var defaults: UserDefaults = .standard

    nonisolated static let vehiclesKey = "savedVehicles", scansKey = "scanHistory", notMineKey = "carsNotMine"

    func read() throws -> GarageRecords {
        GarageRecords(vehicles: try Self.json(store.savedVehicles).array ?? [],
                      scans: try Self.json(store.scanHistory).array ?? [],
                      notMine: defaults.stringArray(forKey: Self.notMineKey) ?? [])
    }

    func check(_ records: GarageRecords) throws { _ = try decoded(records) }

    func normalized(_ records: GarageRecords) throws -> GarageRecords {
        let (vehicles, scans) = try decoded(records)
        return GarageRecords(vehicles: try Self.json(vehicles).array ?? [], scans: try Self.json(scans).array ?? [], notMine: records.notMine)
    }

    func replace(with records: GarageRecords) throws {
        guard !store.mustNotSave else { throw ArchiveProblem.unreadable }
        let (vehicles, scans) = try decoded(records)
        let vehicleData = try JSONEncoder().encode(vehicles), scanData = try JSONEncoder().encode(scans)
        defaults.set(vehicleData, forKey: Self.vehiclesKey)
        defaults.set(scanData, forKey: Self.scansKey)
        if records.notMine.isEmpty { defaults.removeObject(forKey: Self.notMineKey) }
        else { defaults.set(records.notMine, forKey: Self.notMineKey) }
        store.savedVehicles = vehicles
        store.scanHistory = scans
    }

    func erase() {
        store.clearAllData()
        // Where restoring wrote, too.
        for key in [Self.vehiclesKey, Self.scansKey, Self.notMineKey] { defaults.removeObject(forKey: key) }
    }

    func readable() throws -> JSONValue {
        struct Records: Encodable {
            let vehicles: [SavedVehicle], scans: [ScanResult]
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try JSONValue.parse(encoder.encode(Records(vehicles: store.savedVehicles, scans: store.scanHistory)))
    }

    private func decoded(_ records: GarageRecords) throws -> ([SavedVehicle], [ScanResult]) {
        do {
            return (try JSONDecoder().decode([SavedVehicle].self, from: JSONValue.array(records.vehicles).data()),
                    try JSONDecoder().decode([ScanResult].self, from: JSONValue.array(records.scans).data()))
        } catch { throw ArchiveProblem.unknownRecords }
    }

    private static func json(_ value: some Encodable) throws -> JSONValue { try JSONValue.parse(JSONEncoder().encode(value)) }
}

// MARK: - Car photos

/// The files `CarPhotoStore` keeps, under the same protection.
nonisolated struct CarPhotoFiles: CarPictureStore {
    let store: CarPhotoStore

    func data(for id: UUID) async throws -> Data? {
        let file = store.file(for: id)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try Data(contentsOf: file)
    }

    func write(_ data: Data, for id: UUID) async throws {
        guard let clean = Self.cleaned(data) else { throw ArchiveProblem.damaged }
        let file = store.file(for: id)
        var folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try clean.write(to: file, options: [.atomic, .completeFileProtection])
    }

    func delete(for id: UUID) async throws { try await store.delete(for: id) }
    func removeAll() async throws { try await store.removeAll() }

    /// The picture with nothing in it but pixels. Nil when it is not a whole PNG of a sane size.
    static func cleaned(_ data: Data) -> Data? {
        guard let clean = CarPhotoStore.keepingPixelChunks(of: data),
              let source = CGImageSourceCreateWithData(clean as CFData, nil),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = facts[kCGImagePropertyPixelWidth] as? Int, let height = facts[kCGImagePropertyPixelHeight] as? Int,
              (1...6000).contains(width), (1...6000).contains(height),
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else { return nil }
        return clean
    }
}

// MARK: - JSON files

/// Any feature that keeps JSON files in a folder of its own.
struct JSONFileSection: BackupSection {
    let key: String
    let name: String
    let folder: URL
    /// Only these, when the folder holds other things too.
    var files: Set<String>?
    /// Called after the files changed under the feature.
    var didChange: () -> Void = {}

    private func isOurs(_ file: String) -> Bool {
        file.hasSuffix(".json") && !file.contains("/") && !file.hasPrefix(".") && files?.contains(file) ?? true
    }

    private func present() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter(isOurs).sorted()
    }

    func read() throws -> JSONValue? {
        let names = present()
        guard !names.isEmpty else { return nil }
        let read: [String: JSONValue] = names.reduce(into: [:]) { out, file in out[file] = contents(file) }
        return read.isEmpty ? nil : .object(read)
    }

    /// Nil when the file cannot be read. One such file does not stop a backup of the rest.
    private func contents(_ file: String) -> JSONValue? {
        (try? Data(contentsOf: folder.appending(path: file))).flatMap { try? JSONValue.parse($0) }
    }

    func check(_ value: JSONValue) throws {
        guard let named = value.object, named.keys.allSatisfy(isOurs) else { throw ArchiveProblem.damaged }
    }

    func replace(with value: JSONValue?) throws {
        if let value { try check(value) }
        for file in present() {
            let place = folder.appending(path: file)
            // One that cannot be read is set aside, never deleted or written over.
            if contents(file) == nil { try SetAsideFile.move(place) }
            else if value?[file] == nil { try FileManager.default.removeItem(at: place) }
        }
        if let named = value?.object, !named.isEmpty {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (file, contents) in named {
                try contents.data().write(to: folder.appending(path: file), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        }
        didChange()
    }
}

// MARK: - Deleting

/// One thing Delete everything deletes.
struct EraseStep: Identifiable {
    let id: String
    let name: String
    let run: () async throws -> Void

    init(_ name: String, run: @escaping () async throws -> Void) {
        id = name
        self.name = name
        self.run = run
    }

    static var reminders: EraseStep {
        EraseStep("Reminders") {
            let center = UNUserNotificationCenter.current()
            center.removeAllPendingNotificationRequests()
            center.removeAllDeliveredNotifications()
            try? await center.setBadgeCount(0)
        }
    }

    /// Downloaded pictures, web pages and temporary files.
    static func caches(folders: [URL] = [.cachesDirectory, .temporaryDirectory]) -> EraseStep {
        EraseStep("Downloaded and temporary files") {
            URLCache.shared.removeAllCachedResponses()
            await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            try emptied(folders)
        }
    }

    static func emptied(_ folders: [URL]) throws {
        for folder in folders {
            for item in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
                // The system keeps some of its own here and holds on to them.
                try? FileManager.default.removeItem(at: item)
            }
        }
    }

    /// What was remembered in the app's settings file, except how the app is set up.
    static func remembered(defaults: UserDefaults = .standard, domain: String = Bundle.main.bundleIdentifier ?? "") -> EraseStep {
        EraseStep("Everything the app remembered") {
            for key in (defaults.persistentDomain(forName: domain) ?? [:]).keys where !isSetting(key) { defaults.removeObject(forKey: key) }
        }
    }

    /// Units, sound and haptics, the account's own bookkeeping (it clears that
    /// itself, and needs it when its deletion has to be tried again) and the system's.
    static func isSetting(_ key: String) -> Bool {
        key == "useMetricUnits"
            || ["feedback", "account", "haptics", "sounds", "Apple", "NS", "AK", "PK", "INNext", "com.apple", "WebKit"].contains { key.hasPrefix($0) }
    }
}
