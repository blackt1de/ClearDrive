//
//  BackupArchive.swift
//  ClearDrive
//
//  A backup file. The first line says what it is, which version, how long the rest is and its
//  SHA-256; the rest is the records as JSON. A file that is cut short, changed, from a version
//  this app cannot read or not a backup at all is refused, in words.
//

import CryptoKit
import Foundation

nonisolated struct BackupArchive: Equatable, Sendable {
    static let format = "cleardrive-backup"
    static let exportFormat = "cleardrive-export"
    static let version = 1
    /// The oldest version this app still reads.
    static let oldest = 1
    static let fileExtension = "cleardrive"
    /// Nothing the app writes comes near this.
    static let largest = 512 * 1024 * 1024
    private static let longestHeader = 4096

    var created: Date
    var app: String
    /// Every key of the records, including ones this version does not know.
    var content: [String: JSONValue]

    enum Key {
        static let vehicles = "vehicles", scans = "scans", notMine = "notMine", photos = "photos", sections = "sections"
        static let known: Set<String> = [vehicles, scans, notMine, photos, sections]
    }

    init(created: Date, app: String, content: [String: JSONValue]) {
        // Whole seconds, as the file keeps it.
        self.created = Date(timeIntervalSince1970: created.timeIntervalSince1970.rounded(.down))
        self.app = app
        self.content = content
    }

    var vehicles: [JSONValue] { content[Key.vehicles]?.array ?? [] }
    var scans: [JSONValue] { content[Key.scans]?.array ?? [] }
    var notMine: [String] { (content[Key.notMine]?.array ?? []).compactMap(\.string) }
    var sections: [String: JSONValue] { content[Key.sections]?.object ?? [:] }
    /// Nil when the photos were left out.
    var photos: [UUID: Data]? {
        content[Key.photos]?.object.map { photos in
            photos.reduce(into: [:]) { out, photo in
                if let id = UUID(uuidString: photo.key), let data = photo.value.string.flatMap({ Data(base64Encoded: $0) }) { out[id] = data }
            }
        }
    }

    // MARK: Writing

    func file() throws -> Data {
        let body = try JSONValue.object(content).data()
        let header = JSONValue.object([
            "format": .string(Self.format), "version": .int(Int64(Self.version)), "app": .string(app),
            "created": .string(created.formatted(.iso8601)), "bytes": .int(Int64(body.count)), "sha256": .string(Self.hash(body))
        ])
        return try header.data() + Data([0x0A]) + body
    }

    static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    /// "ClearDrive backup 2026-11-30.cleardrive"
    static func fileName(_ date: Date, calendar: Calendar = .current) -> String {
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "ClearDrive backup %04d-%02d-%02d", day.year!, day.month!, day.day!) + "." + fileExtension
    }

    // MARK: Reading

    init(file: Data) throws {
        guard !file.isEmpty else { throw ArchiveProblem.empty }
        guard file.count <= Self.largest else { throw ArchiveProblem.notABackup }
        guard !file.starts(with: BackupSeal.magic) else { throw ArchiveProblem.sealed }
        guard !BackupLock.isLocked(file) else { throw ArchiveProblem.locked }

        let newline = file.prefix(Self.longestHeader).firstIndex(of: 0x0A)
        guard let header = try? JSONValue.parse(file[file.startIndex..<(newline ?? file.endIndex)]),
              header["format"]?.string == Self.format else {
            let whole = try? JSONValue.parse(file)
            throw whole?["format"]?.string == Self.exportFormat ? ArchiveProblem.export : ArchiveProblem.notABackup
        }
        guard case .int(let version)? = header["version"] else { throw ArchiveProblem.damaged }
        guard version <= Self.version else { throw ArchiveProblem.newer }
        guard version >= Self.oldest else { throw ArchiveProblem.older }

        guard let newline else { throw ArchiveProblem.damaged }
        let body = Data(file[file.index(after: newline)...])
        guard case .int(let bytes)? = header["bytes"], bytes == body.count, header["sha256"]?.string == Self.hash(body),
              let created = header["created"]?.string.flatMap({ try? Date($0, strategy: .iso8601) }),
              let content = try? JSONValue.parse(body).object else { throw ArchiveProblem.damaged }
        self.init(created: created, app: header["app"]?.string ?? "", content: content)
        try checkShape()
    }

    /// Everything where it should be: each record once, each photo a picture of a car's.
    private func checkShape() throws {
        guard content[Key.vehicles]?.array != nil, content[Key.scans]?.array != nil else { throw ArchiveProblem.damaged }
        for records in [vehicles, scans] {
            let ids = records.map(\.id)
            guard !ids.contains(nil), Set(ids).count == ids.count else { throw ArchiveProblem.damaged }
        }
        if let photos = content[Key.photos] {
            guard let named = photos.object, let pictures = self.photos, pictures.count == named.count,
                  pictures.values.allSatisfy({ CarPhotoFiles.cleaned($0) != nil }) else { throw ArchiveProblem.damaged }
        }
        if let sections = content[Key.sections], sections.object == nil { throw ArchiveProblem.damaged }
        if let notMine = content[Key.notMine], notMine.array == nil { throw ArchiveProblem.damaged }
    }

    /// Reads and checks a file away from the main thread.
    @concurrent
    static func read(_ url: URL) async throws -> BackupArchive { try BackupArchive(file: bytes(url)) }

    /// A locked file, opened. `BackupLock.Problem` when it does not open.
    @concurrent
    static func read(_ url: URL, passphrase: String) async throws -> BackupArchive {
        try BackupArchive(file: BackupLock.open(bytes(url), passphrase: passphrase))
    }

    private static func bytes(_ url: URL) throws -> Data {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= largest else { throw ArchiveProblem.notABackup }
        guard let data = try? Data(contentsOf: url) else { throw ArchiveProblem.unreadable }
        return data
    }

    @concurrent
    func writing() async throws -> Data { try file() }
}

/// Why a file was refused. Nothing on the phone has changed when one of these is shown.
nonisolated enum ArchiveProblem: Error, Equatable, CaseIterable {
    case empty, unreadable, notABackup, export, sealed, locked, newer, older, damaged, unknownRecords

    var title: String {
        switch self {
        case .empty: "This file is empty"
        case .unreadable: "This file could not be opened"
        case .notABackup: "This is not a ClearDrive backup"
        case .export: "This is an export, not a backup"
        case .sealed: "This is an account backup"
        case .locked: "This backup is locked"
        case .newer: "This backup is from a newer ClearDrive"
        case .older: "This backup is too old"
        case .damaged: "This backup is damaged"
        case .unknownRecords: "This backup has something new in it"
        }
    }

    var message: String {
        switch self {
        case .empty: "There is nothing in it to restore."
        case .unreadable: "If it is in iCloud Drive, open the Files app and let it finish downloading, then try again."
        case .notABackup: "Choose a file made with Save a backup file. Its name ends in .\(BackupArchive.fileExtension)."
        case .export: "An export is for reading. Choose a file made with Save a backup file instead."
        case .locked: "It opens with the passphrase it was saved with."
        case .sealed: "It is locked with your account's key. Sign in and restore it from your account."
        case .newer: "Update ClearDrive on this phone, then restore it."
        case .older: "It was made by an early version this app can no longer read."
        case .damaged: "Part of it is missing or changed, so none of it was used. Try another copy."
        case .unknownRecords: "This version of ClearDrive cannot read all of it. Update the app, then try again."
        }
    }
}
