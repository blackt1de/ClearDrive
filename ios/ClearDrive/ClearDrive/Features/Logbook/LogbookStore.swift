//
//  LogbookStore.swift
//  ClearDrive
//
//  The logbook's own file, apart from the saved cars: one JSON file in Application Support,
//  entries keyed by the car's id. A file that cannot be read is set aside and never overwritten,
//  and a file from a newer version is left alone and the logbook shows as read only.
//

import Foundation
import Observation

nonisolated enum LogbookError: Error, Equatable, LocalizedError {
    case newerVersion(Int)
    case unreadable

    var errorDescription: String? {
        switch self {
        case .newerVersion: "This logbook was saved by a newer version of ClearDrive. Update the app to read it."
        case .unreadable: "The logbook file could not be read."
        }
    }
}

@MainActor
@Observable
final class LogbookStore {
    // Swift's isolated deinit aborts in the iOS 26.2 runtime (TaskLocal::StopLookupScope).
    nonisolated deinit {}

    static let shared = LogbookStore()

    private(set) var data: LogbookBackup
    /// A plain sentence when something is wrong with the file, for the screen to show.
    private(set) var notice: String?
    /// True when the file is from a newer version: nothing is written over it.
    private(set) var isReadOnly = false
    /// Set when the last save failed.
    private(set) var saveFailed = false

    @ObservationIgnored let fileURL: URL

    init(fileURL: URL = LogbookStore.defaultFileURL) {
        self.fileURL = fileURL
        data = LogbookBackup()
        load()
    }

    nonisolated static var defaultFileURL: URL {
        URL.applicationSupportDirectory.appending(path: "ClearDrive", directoryHint: .isDirectory)
            .appending(path: "logbook.json")
    }

    // MARK: Reading

    /// Newest first.
    func entries(for carID: UUID) -> [LogEntry] {
        (data.cars[carID.uuidString] ?? []).sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            return ($0.odometerKm ?? -1) > ($1.odometerKm ?? -1)
        }
    }

    var carCount: Int { data.cars.values.filter { !$0.isEmpty }.count }

    // MARK: Changing

    func add(_ entry: LogEntry, to carID: UUID) {
        guard !isReadOnly else { return }
        data.cars[carID.uuidString, default: []].append(entry)
        save()
    }

    func update(_ entry: LogEntry, for carID: UUID) {
        guard !isReadOnly, var list = data.cars[carID.uuidString], let index = list.firstIndex(where: { $0.id == entry.id }) else { return }
        list[index] = entry
        data.cars[carID.uuidString] = list
        save()
    }

    func delete(_ id: UUID, from carID: UUID) {
        guard !isReadOnly else { return }
        data.cars[carID.uuidString]?.removeAll { $0.id == id }
        if data.cars[carID.uuidString]?.isEmpty == true { data.cars[carID.uuidString] = nil }
        save()
    }

    /// For when a car is removed from the garage.
    func removeAll(for carID: UUID) {
        guard !isReadOnly, data.cars[carID.uuidString] != nil else { return }
        data.cars[carID.uuidString] = nil
        save()
    }

    /// For "Delete everything".
    func removeEverything() {
        data = LogbookBackup()
        isReadOnly = false
        notice = nil
        try? FileManager.default.removeItem(at: fileURL)
    }

    // MARK: Backup

    func backup() -> LogbookBackup { data }

    /// Replaces the logbook with a backup's. A backup from a newer version is refused.
    func restore(_ backup: LogbookBackup) throws {
        guard backup.version <= LogbookBackup.currentVersion else { throw LogbookError.newerVersion(backup.version) }
        if isReadOnly, FileManager.default.fileExists(atPath: fileURL.path) { try SetAsideFile.move(fileURL) }
        data = LogbookBackup(version: LogbookBackup.currentVersion, cars: backup.cars.filter { !$0.value.isEmpty })
        isReadOnly = false
        notice = nil
        save()
    }

    // MARK: File

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        guard let bytes = try? Data(contentsOf: fileURL) else {
            isReadOnly = true
            notice = "The saved logbook cannot be opened right now. Nothing was changed. Unlock the phone and open ClearDrive again."
            return
        }
        do {
            let decoded = try JSONDecoder.logbook.decode(LogbookBackup.self, from: bytes)
            if decoded.version > LogbookBackup.currentVersion {
                isReadOnly = true
                notice = LogbookError.newerVersion(decoded.version).errorDescription
                data = decoded
            } else {
                data = decoded
            }
        } catch {
            // Keep the unreadable file beside the new one so nothing is lost.
            do { try SetAsideFile.move(fileURL) } catch {
                isReadOnly = true
                notice = "The saved logbook could not be read. Nothing was changed, and nothing new can be added until it can be."
                return
            }
            notice = "The saved logbook could not be read. It was set aside in the app's files and you are starting a new one."
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder.logbook.encode(data).write(to: fileURL, options: [.atomic, .completeFileProtection])
            saveFailed = false
        } catch {
            saveFailed = true
        }
    }
}

nonisolated extension JSONEncoder {
    static var logbook: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

nonisolated extension JSONDecoder {
    static var logbook: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

nonisolated extension LogbookBackup {
    /// Reads a backup from bytes, refusing a newer version.
    static func decode(_ bytes: Data) throws -> LogbookBackup {
        let value = try JSONDecoder.logbook.decode(LogbookBackup.self, from: bytes)
        guard value.version <= currentVersion else { throw LogbookError.newerVersion(value.version) }
        return value
    }

    func encoded() throws -> Data { try JSONEncoder.logbook.encode(self) }
}
