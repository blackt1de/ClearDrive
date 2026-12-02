//
//  AppData.swift
//  ClearDrive
//
//  Everything ClearDrive keeps on this phone, to back up, restore, export and delete.
//

import Foundation

@MainActor final class AppData {
    let records: any GarageRecordStore
    let pictures: any CarPictureStore
    let sections: [any BackupSection]
    /// Fields from a restored backup that this version does not know, for the next backup.
    let unknown: UnknownFields
    let cloud: any CloudBackup
    let account: AccountModel
    /// The rest of what Delete everything deletes, after records, photos and sections.
    let erasers: [EraseStep]
    private let app: String
    private let now: () -> Date

    init(records: any GarageRecordStore, pictures: any CarPictureStore, sections: [any BackupSection], unknown: UnknownFields,
         cloud: any CloudBackup, account: AccountModel, erasers: [EraseStep], app: String = AppData.appVersion, now: @escaping () -> Date = { .now }) {
        self.records = records
        self.pictures = pictures
        self.sections = sections
        self.unknown = unknown
        self.cloud = cloud
        self.account = account
        self.erasers = erasers
        self.app = app
        self.now = now
    }

    /// The app's own. Other features' files are added here as they join.
    convenience init(store: VehicleStore, photos: CarPhotoStore = .shared, account: AccountModel, sections: [any BackupSection] = []) {
        self.init(records: VehicleRecordStore(store: store), pictures: CarPhotoFiles(store: photos),
                  sections: sections, unknown: UnknownFields(), cloud: CloudBackupFactory.make(), account: account,
                  erasers: [.reminders, AppSections.remade, .caches(), .remembered()])
    }

    nonisolated static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    // MARK: Saving

    func archive(includingPhotos: Bool) async throws -> BackupArchive {
        let held = try records.read(), lost = unknown.read()
        var content: [String: JSONValue] = lost.content
        content[BackupArchive.Key.vehicles] = .array(held.vehicles.map { lost.restoring($0, in: lost.vehicles) })
        content[BackupArchive.Key.scans] = .array(held.scans.map { lost.restoring($0, in: lost.scans) })
        content[BackupArchive.Key.notMine] = .array(held.notMine.map(JSONValue.string))
        var sections = lost.sections
        for section in self.sections { sections[section.key] = try section.read() }
        content[BackupArchive.Key.sections] = .object(sections)
        if includingPhotos {
            var photos: [String: JSONValue] = [:]
            for id in held.vehicles.compactMap(\.id) {
                if let data = try await pictures.data(for: id) { photos[id.uuidString] = .string(data.base64EncodedString()) }
            }
            content[BackupArchive.Key.photos] = .object(photos)
        }
        return BackupArchive(created: now(), app: app, content: content)
    }

    /// The records as text to read. Not for restoring, and it says so.
    func export() throws -> Data {
        var content = try records.readable().object ?? [:]
        content["format"] = .string(BackupArchive.exportFormat)
        content["about"] = .string("Everything ClearDrive keeps on this phone, as text. It is for reading and cannot be restored. A missing value was never recorded.")
        content["created"] = .string(now().formatted(.iso8601))
        content["app"] = .string(app)
        let notMine = try records.read().notMine
        if !notMine.isEmpty { content["carsNotMine"] = .array(notMine.map(JSONValue.string)) }
        for section in sections { content[section.key] = try section.read() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(JSONValue.object(content))
    }

    func summary() async -> DataSummary {
        let held = (try? records.read()) ?? GarageRecords()
        var pictured: [UUID: Data] = [:]
        for id in held.vehicles.compactMap(\.id) { pictured[id] = try? await pictures.data(for: id) }
        return DataSummary(vehicles: held.vehicles, scans: held.scans, photos: pictured)
    }

    // MARK: Restoring

    /// What restoring would leave on this phone. Nothing changes.
    func plan(_ archive: BackupArchive, _ mode: RestoreMode) async throws -> RestorePlan {
        let before = try records.read()
        let incoming = GarageRecords(vehicles: archive.vehicles, scans: archive.scans, notMine: archive.notMine)
        try records.check(incoming)
        let photos = archive.photos
        var plan = RestorePlan(mode: mode, archive: archive, before: before, after: incoming)

        switch mode {
        case .replace:
            let kept = Set(incoming.vehicles.compactMap(\.id))
            for id in Set(before.vehicles.compactMap(\.id)) where try await pictures.data(for: id) != nil {
                // A backup without photos takes none away from a car that stays.
                if photos?[id] == nil, photos != nil || !kept.contains(id) { plan.removedPhotos.insert(id) }
            }
            plan.newPhotos = (photos ?? [:]).filter { kept.contains($0.key) }
            for section in sections { plan.sections[section.key] = archive.sections[section.key] ?? .null }
        case .merge:
            var match: [UUID: UUID] = [:]
            (plan.after, match) = Self.merged(before, incoming)
            for (id, data) in photos ?? [:] {
                guard let owner = match[id], plan.newPhotos[owner] == nil, try await pictures.data(for: owner) == nil else { continue }
                plan.newPhotos[owner] = data
            }
            for section in sections {
                guard let theirs = archive.sections[section.key].map({ section.moved($0, cars: match) }) else { continue }
                let mine = try section.read(), joined = mine?.filled(from: theirs) ?? theirs
                if joined != mine { plan.sections[section.key] = joined }
            }
        }
        try records.check(plan.after)
        for section in sections {
            if let value = plan.sections[section.key], value != .null { try section.check(value) }
        }
        return plan
    }

    /// What is on the phone wins; what is missing is added. Also which car each car in the
    /// backup turned out to be.
    static func merged(_ mine: GarageRecords, _ theirs: GarageRecords) -> (GarageRecords, [UUID: UUID]) {
        var out = mine, match: [UUID: UUID] = [:]
        for car in theirs.vehicles {
            guard let id = car.id else { continue }
            let found = mine.vehicles.first { $0.id == id } ?? sameCar(as: car, in: mine.vehicles)
            if let found, let index = out.vehicles.firstIndex(where: { $0.id == found.id }) {
                out.vehicles[index] = joined(out.vehicles[index], car)
                match[id] = found.id
            } else {
                out.vehicles.append(car)
                match[id] = id
            }
        }
        let known = Set(mine.scans.compactMap(\.id)), new = theirs.scans.filter { $0.id.map { !known.contains($0) } ?? false }
        out.scans = new.isEmpty ? mine.scans : (mine.scans + new)
            .enumerated()
            // Newest first; scans of the same moment stay in the order they were.
            .sorted { ($1.element["timestamp"]?.number ?? 0, $0.offset) < ($0.element["timestamp"]?.number ?? 0, $1.offset) }
            .map(\.element)
        out.notMine += theirs.notMine.filter { !mine.notMine.contains($0) }
        return (out, match)
    }

    /// By VIN when both have one, otherwise by year, make, model and trim. Nil when it could be
    /// more than one: two cars are never made into one by a guess.
    private static func sameCar(as car: JSONValue, in cars: [JSONValue]) -> JSONValue? {
        func text(_ car: JSONValue, _ key: String) -> String {
            (car["vehicle"]?[key]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        let vin = text(car, "vin")
        if !vin.isEmpty, let exact = cars.first(where: { text($0, "vin") == vin }) { return exact }
        let alike = cars.filter { other in
            (vin.isEmpty || text(other, "vin").isEmpty) && ["year", "make", "model", "trim"].allSatisfy { text(car, $0) == text(other, $0) }
        }
        return alike.count == 1 ? alike[0] : nil
    }

    /// One car from two records of it. The last scan is the newer of the two, whole.
    private static func joined(_ mine: JSONValue, _ theirs: JSONValue) -> JSONValue {
        let scanned = ["lastScanned", "lastScanResult"]
        guard case .object(var fields) = mine.filled(from: .object((theirs.object ?? [:]).filter { !scanned.contains($0.key) })) else { return mine }
        let isNewer = theirs["lastScanResult"] != nil && (mine["lastScanResult"] == nil
            || (theirs["lastScanned"]?.number ?? 0) > (mine["lastScanned"]?.number ?? 0))
        if isNewer { for key in scanned { fields[key] = theirs[key] ?? fields[key] } }
        return .object(fields)
    }

    /// Does what the plan says. If any part fails, everything is put back as it was.
    func restore(_ plan: RestorePlan) async throws {
        let recordsBefore = try records.read(), unknownBefore = unknown.read()
        guard recordsBefore == plan.before else { throw RestoreFailure.changedMeanwhile }
        var photosBefore: [UUID: Data?] = [:], sectionsBefore: [(any BackupSection, JSONValue?)] = []
        for id in Set(plan.newPhotos.keys).union(plan.removedPhotos) { photosBefore.updateValue(try await pictures.data(for: id), forKey: id) }
        for section in sections where plan.sections[section.key] != nil { sectionsBefore.append((section, try section.read())) }
        do {
            for (id, data) in plan.newPhotos { try await pictures.write(data, for: id) }
            for section in sections {
                guard let value = plan.sections[section.key] else { continue }
                try section.replace(with: value == .null ? nil : value)
            }
            try unknown.write(plan.unknown(before: unknownBefore, keys: Set(sections.map(\.key)), types: records.normalized(plan.after)))
            try records.replace(with: plan.after)
            for id in plan.removedPhotos { try await pictures.delete(for: id) }
        } catch {
            // Best effort, one at a time: a part that cannot be put back does not stop the rest.
            try? records.replace(with: recordsBefore)
            try? unknown.write(unknownBefore)
            for (section, value) in sectionsBefore { try? section.replace(with: value) }
            for (id, data) in photosBefore {
                if let data { try? await pictures.write(data, for: id) } else { try? await pictures.delete(for: id) }
            }
            throw error
        }
    }

    // MARK: Deleting

    /// Deletes everything, going on past anything that fails. The result says what did not go.
    func eraseEverything(_ progress: (EraseOutcome) -> Void = { _ in }) async -> [EraseOutcome] {
        var steps: [EraseStep] = []
        // First, while there is still a session to ask with.
        if account.isSignedIn {
            steps.append(EraseStep("Account and its backup") { [account] in try await account.deleteOnServer() })
        }
        if cloud.isConfigured { steps.append(EraseStep("iCloud backup") { [cloud] in try await cloud.delete() }) }
        steps += [
            EraseStep("Cars, scans, services and mileage") { [records] in records.erase() },
            EraseStep("Car photos") { [pictures] in try await pictures.removeAll() }
        ]
        steps += sections.map { section in EraseStep(section.name) { try section.replace(with: nil) } }
        steps.append(EraseStep("Extra details from restored backups") { [unknown] in try unknown.remove() })
        steps += erasers

        var outcomes: [EraseOutcome] = []
        for step in steps {
            var isDone = true
            do { try await step.run() } catch { isDone = false }
            let outcome = EraseOutcome(name: step.name, isDone: isDone)
            outcomes.append(outcome)
            progress(outcome)
        }
        return outcomes
    }
}

struct EraseOutcome: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let isDone: Bool
}

enum RestoreFailure: Error { case changedMeanwhile }

nonisolated enum RestoreMode: CaseIterable, Sendable { case merge, replace }

// MARK: - The plan

nonisolated struct RestorePlan: Sendable {
    let mode: RestoreMode
    let archive: BackupArchive
    let before: GarageRecords
    var after: GarageRecords
    var newPhotos: [UUID: Data] = [:]
    var removedPhotos: Set<UUID> = []
    /// What each section will hold. Null empties it; a section not here is left alone.
    var sections: [String: JSONValue] = [:]

    var addedCars: [JSONValue] { added(\.vehicles) }
    var addedScans: Int { added(\.scans).count }
    var removedCars: Int { before.vehicles.count - (after.vehicles.count - addedCars.count) }
    var removedScans: Int { before.scans.count - (after.scans.count - addedScans) }
    var addedServices: Int { DataSummary.services(after.vehicles).subtracting(DataSummary.services(before.vehicles)).count }
    var changesNothing: Bool { before == after && newPhotos.isEmpty && removedPhotos.isEmpty && sections.isEmpty }

    private func added(_ list: KeyPath<GarageRecords, [JSONValue]>) -> [JSONValue] {
        let known = Set(before[keyPath: list].compactMap(\.id))
        return after[keyPath: list].filter { $0.id.map { !known.contains($0) } ?? true }
    }

    /// The fields this version cannot hold, to go into the next backup.
    func unknown(before held: UnknownFields.Fields, keys: Set<String>, types kept: GarageRecords) -> UnknownFields.Fields {
        func lost(_ whole: [JSONValue], _ kept: [JSONValue]) -> [String: JSONValue] {
            zip(whole, kept).reduce(into: [:]) { out, pair in
                if let id = pair.0.id, let lost = pair.0.lost(in: pair.1) { out[id.uuidString] = lost }
            }
        }
        var out = UnknownFields.Fields(
            vehicles: lost(after.vehicles, kept.vehicles), scans: lost(after.scans, kept.scans),
            sections: archive.sections.filter { !keys.contains($0.key) },
            content: archive.content.filter { !BackupArchive.Key.known.contains($0.key) })
        guard mode == .merge else { return out }
        // What was already being kept stays, and wins.
        func join(_ mine: [String: JSONValue], _ theirs: [String: JSONValue]) -> [String: JSONValue] {
            mine.merging(theirs) { $0.filled(from: $1) }
        }
        out.vehicles = join(held.vehicles, out.vehicles)
        out.scans = join(held.scans, out.scans)
        out.sections = join(held.sections, out.sections)
        out.content = join(held.content, out.content)
        return out
    }
}

/// Fields from a restored backup that this version of the app does not know. Kept beside the
/// records, so the next backup still has them.
struct UnknownFields {
    nonisolated struct Fields: Codable, Equatable, Sendable {
        var vehicles: [String: JSONValue] = [:]
        var scans: [String: JSONValue] = [:]
        var sections: [String: JSONValue] = [:]
        var content: [String: JSONValue] = [:]

        var isEmpty: Bool { vehicles.isEmpty && scans.isEmpty && sections.isEmpty && content.isEmpty }

        func restoring(_ record: JSONValue, in lost: [String: JSONValue]) -> JSONValue {
            record.id.flatMap { lost[$0.uuidString] }.map(record.regaining) ?? record
        }
    }

    var file = URL.applicationSupportDirectory.appending(path: "Backup/unknown.json")

    /// A file that is there and cannot be read gives nothing here, and `write` does not lose it.
    func read() -> Fields { (try? JSONDecoder().decode(Fields.self, from: Data(contentsOf: file))) ?? Fields() }

    func write(_ fields: Fields) throws {
        try keepUnreadable()
        guard !fields.isEmpty else {
            do { try FileManager.default.removeItem(at: file) } catch CocoaError.fileNoSuchFile {}
            return
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(fields).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Moves a file that does not read out of the way. Throws when it cannot, so nothing is written.
    private func keepUnreadable() throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        guard (try? JSONDecoder().decode(Fields.self, from: Data(contentsOf: file))) == nil else { return }
        try SetAsideFile.move(file)
    }

    /// For Delete everything: the file and any set aside.
    func remove() throws {
        do { try FileManager.default.removeItem(at: file) } catch CocoaError.fileNoSuchFile {}
        try SetAsideFile.removeAll(in: file.deletingLastPathComponent())
    }
}

// MARK: - Counting

/// What there is, for a person to read.
nonisolated struct DataSummary: Equatable, Sendable {
    struct Car: Identifiable, Equatable, Sendable {
        let id: UUID
        let year: String, make: String, model: String
        let photo: Data?

        var name: String { [year, make, model].filter { !$0.isEmpty }.joined(separator: " ") }
    }

    var cars: [Car] = []
    var scans = 0
    var services = 0
    var photos = 0
    var photoBytes = 0
    /// Oldest and newest scan.
    var span: ClosedRange<Date>?

    init() {}

    init(vehicles: [JSONValue], scans: [JSONValue], photos: [UUID: Data]) {
        cars = vehicles.compactMap { car in
            guard let id = car.id, let vehicle = car["vehicle"] else { return nil }
            func text(_ key: String) -> String { vehicle[key]?.string ?? "" }
            return Car(id: id, year: text("year"), make: text("make"), model: text("model"), photo: photos[id])
        }
        self.scans = scans.count
        services = Self.services(vehicles).count
        self.photos = photos.count
        photoBytes = photos.values.reduce(0) { $0 + $1.count }
        let dates = scans.compactMap { $0["timestamp"]?.number.map(Date.init(timeIntervalSinceReferenceDate:)) }
        if let first = dates.min(), let last = dates.max() { span = first...last }
    }

    init(_ archive: BackupArchive) {
        self.init(vehicles: archive.vehicles, scans: archive.scans, photos: archive.photos ?? [:])
    }

    var isEmpty: Bool { cars.isEmpty && scans == 0 }

    static func services(_ vehicles: [JSONValue]) -> Set<UUID> {
        Set(vehicles.flatMap { $0["serviceHistory"]?.array ?? [] }.compactMap(\.id))
    }

    /// "3 cars, 11 scans, 1 service"
    var line: String {
        var parts = [Self.count(cars.count, "car"), Self.count(scans, "scan"), Self.count(services, "service")]
        if photos > 0 { parts.append(Self.count(photos, "car photo")) }
        return parts.joined(separator: ", ")
    }

    static func count(_ number: Int, _ word: String) -> String { "\(number.formatted()) \(word)\(number == 1 ? "" : "s")" }
}
