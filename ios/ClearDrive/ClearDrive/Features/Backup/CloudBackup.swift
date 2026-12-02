//
//  CloudBackup.swift
//  ClearDrive
//
//  One backup in the person's own iCloud, which ClearDrive cannot see into. Off until the owner
//  adds the iCloud capability: build with CLOUDKIT_BACKUP. Touching CloudKit without it stops
//  the app, so the code is left out of the build and not only unused.
//

import Foundation
#if CLOUDKIT_BACKUP
import CloudKit
#endif

@MainActor protocol CloudBackup: AnyObject {
    var isConfigured: Bool { get }
    func date() async throws -> Date?
    func save(_ data: Data) async throws
    func load() async throws -> Data?
    func delete() async throws
}

enum CloudBackupFactory {
    static func make() -> any CloudBackup {
        #if CLOUDKIT_BACKUP
        CloudKitBackup()
        #else
        NoCloudBackup()
        #endif
    }
}

final class NoCloudBackup: CloudBackup {
    let isConfigured = false
    func date() async throws -> Date? { nil }
    func save(_ data: Data) async throws {}
    func load() async throws -> Data? { nil }
    func delete() async throws {}
}

#if CLOUDKIT_BACKUP
/// One record in the private database of the app's own container.
final class CloudKitBackup: CloudBackup {
    let isConfigured = true
    private let database = CKContainer.default().privateCloudDatabase
    private let id = CKRecord.ID(recordName: "backup")

    func date() async throws -> Date? { try await record()?.modificationDate }

    func save(_ data: Data) async throws {
        let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).\(BackupArchive.fileExtension)")
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        defer { try? FileManager.default.removeItem(at: file) }
        let record = try await record() ?? CKRecord(recordType: "Backup", recordID: id)
        record["file"] = CKAsset(fileURL: file)
        // Fails when another phone saved in between, and that is not overwritten.
        try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged).saveResults.values.forEach { _ = try $0.get() }
    }

    func load() async throws -> Data? {
        guard let file = (try await record()?["file"] as? CKAsset)?.fileURL else { return nil }
        return try Data(contentsOf: file)
    }

    func delete() async throws {
        do { try await database.deleteRecord(withID: id) } catch let error as CKError where error.code == .unknownItem {}
    }

    private func record() async throws -> CKRecord? {
        do { return try await database.record(for: id) } catch let error as CKError where error.code == .unknownItem { return nil }
    }
}
#endif
