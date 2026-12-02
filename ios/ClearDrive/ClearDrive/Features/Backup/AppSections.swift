//
//  AppSections.swift
//  ClearDrive
//
//  Everything kept outside the saved cars and scans, as parts of a backup and of Delete everything.
//

import Foundation

@MainActor
enum AppSections {
    static func all(store: VehicleStore) -> [any BackupSection] {
        [LogbookSection(), ReminderSection(store: store),
         JSONFileSection(key: "advanced", name: "Advanced readings kept with scans", folder: AdvancedStore.shared.folder)]
    }

    /// What can be made or fetched again, so it is deleted and never backed up.
    static var remade: EraseStep {
        EraseStep("Saved recall lists, reports and the sample car") {
            for url in [RecallsCache().url, FileManager.default.temporaryDirectory.appending(path: "ClearDrive-reports")] {
                do { try FileManager.default.removeItem(at: url) } catch CocoaError.fileNoSuchFile {}
            }
            // Set aside because they could not be read.
            try SetAsideFile.removeAll(in: AdvancedStore.shared.folder)
            try SetAsideFile.removeAll(in: LogbookStore.shared.fileURL.deletingLastPathComponent())
            try SetAsideFile.removeAll(in: RecallsCache().url.deletingLastPathComponent())
            SampleVisit.forget()
        }
    }
}

/// The logbook, entry by entry, under each car's id.
struct LogbookSection: BackupSection {
    let key = "logbook"
    let name = "Logbook"
    var store: LogbookStore = .shared

    func read() throws -> JSONValue? {
        let backup = store.backup()
        return backup.cars.isEmpty ? nil : try JSONValue.parse(backup.encoded())
    }

    func check(_ value: JSONValue) throws {
        do { _ = try LogbookBackup.decode(value.data()) } catch { throw ArchiveProblem.unknownRecords }
    }

    func replace(with value: JSONValue?) throws {
        guard let value else {
            store.removeEverything()
            // Files set aside because they could not be read.
            let folder = store.fileURL.deletingLastPathComponent()
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where file.hasPrefix("logbook-unreadable-") {
                try FileManager.default.removeItem(at: folder.appending(path: file))
            }
            return
        }
        try store.restore(LogbookBackup.decode(value.data()))
    }

    /// A car in the backup can be a car already here under another id.
    func moved(_ value: JSONValue, cars: [UUID: UUID]) -> JSONValue {
        guard var fields = value.object, let held = fields["cars"]?.object else { return value }
        var moved: [String: JSONValue] = [:]
        for (id, entries) in held {
            let to = UUID(uuidString: id).flatMap { cars[$0] }?.uuidString ?? id
            moved[to] = moved[to]?.filled(from: entries) ?? entries
        }
        fields["cars"] = .object(moved)
        return .object(fields)
    }
}

/// What other stores set aside as files because it could not be read. `VehicleStore` lists its own.
enum SetAsideFiles {
    static func all() -> [SetAsideCopy] {
        (SetAsideFile.copies(.logbook, in: LogbookStore.shared.fileURL.deletingLastPathComponent())
            + SetAsideFile.copies(.advanced, in: AdvancedStore.shared.folder)
            + SetAsideFile.copies(.restored, in: UnknownFields().file.deletingLastPathComponent())
            + SetAsideFile.copies(.recalls, in: RecallsCache().url.deletingLastPathComponent()))
            .sorted { $0.date > $1.date }
    }
}

/// Whether reminders are on. What they say is worked out again from the cars.
struct ReminderSection: BackupSection {
    let key = "reminders"
    let name = "Whether reminders are on"
    let store: VehicleStore
    var defaults: UserDefaults = .standard

    func read() throws -> JSONValue? { defaults.bool(forKey: ServiceNotifications.key) ? .object(["on": .bool(true)]) : nil }

    func check(_ value: JSONValue) throws {
        guard case .bool? = value["on"] else { throw ArchiveProblem.unknownRecords }
    }

    func replace(with value: JSONValue?) throws {
        let isOn = value?["on"] == .bool(true)
        if isOn { defaults.set(true, forKey: ServiceNotifications.key) } else { defaults.removeObject(forKey: ServiceNotifications.key) }
        // The cars are put in place after this; the app refreshes reminders when they are.
        if !isOn { ServiceNotifications.removeAll() }
    }
}
