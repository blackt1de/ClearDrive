//
//  CarPhotoStore.swift
//  ClearDrive
//
//  One finished picture per saved vehicle, kept on this phone: a PNG in Application Support,
//  encrypted while the phone is locked and left out of backups, because a backup would copy it
//  off the phone. The picture is drawn again from its pixels and the file holds nothing else.
//

import CoreGraphics
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

actor CarPhotoStore {
    enum Failure: Error { case cannotEncode }

    static let shared = CarPhotoStore()

    private let directory: URL

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "CarPhotos", directoryHint: .isDirectory)) {
        self.directory = directory
    }

    /// Saves the picture for a vehicle, replacing any it already has.
    func save(_ photo: FinishedCarPhoto, for id: UUID) throws {
        let data = try Self.png(from: photo.image)
        try prepareDirectory()
        try data.write(to: file(for: id), options: [.atomic, .completeFileProtection])
    }

    /// The vehicle's picture, or nil when it has none or it cannot be read now.
    func image(for id: UUID) -> UIImage? {
        // Read in full, so a later replace or delete cannot change an image already handed out.
        guard let data = try? Data(contentsOf: file(for: id)),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image)
    }

    func hasImage(for id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: file(for: id).path)
    }

    /// Deletes the vehicle's picture. Does nothing when it has none.
    func delete(for id: UUID) throws {
        try remove(file(for: id))
    }

    /// Deletes every picture. For 'Clear All Data'.
    func removeAll() throws {
        try remove(directory)
    }

    /// Keeps a vehicle's picture when its id changes. Does nothing when the old id has none.
    func move(from old: UUID, to new: UUID) throws {
        guard old != new, hasImage(for: old) else { return }
        if hasImage(for: new) {
            _ = try FileManager.default.replaceItemAt(file(for: new), withItemAt: file(for: old))
        } else {
            try FileManager.default.moveItem(at: file(for: old), to: file(for: new))
        }
    }

    // MARK: - Files

    nonisolated func file(for id: UUID) -> URL {
        directory.appending(path: "\(id.uuidString).png", directoryHint: .notDirectory)
    }

    private func prepareDirectory() throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var directory = directory
        try directory.setResourceValues(values)
    }

    private func remove(_ url: URL) throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {
            // Already gone.
        }
    }

    // MARK: - PNG

    /// Draws the picture again and encodes only its pixels.
    nonisolated static func png(from image: CGImage) throws -> Data {
        let redrawn = try CarPhotoBitmap.render(width: image.width, height: image.height) { context in
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw Failure.cannotEncode }
        CGImageDestinationAddImage(destination, redrawn, nil)
        guard CGImageDestinationFinalize(destination), let clean = keepingPixelChunks(of: data as Data)
        else { throw Failure.cannotEncode }
        return clean
    }

    /// The parts of a PNG that decide how pixels look. Text, dates, camera data and the rest go.
    nonisolated static let pixelChunks: Set<String> = ["IHDR", "PLTE", "tRNS", "IDAT", "IEND", "sRGB", "gAMA", "cHRM"]

    /// Nil when the data is not a whole PNG.
    nonisolated static func keepingPixelChunks(of data: Data) -> Data? {
        let bytes = [UInt8](data)
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard bytes.starts(with: signature) else { return nil }
        var out = Data(signature)
        var offset = signature.count
        // Each chunk is a length, a four-letter name, the content and a checksum.
        while offset + 12 <= bytes.count {
            let length = bytes[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) }
            let end = offset + 12 + length
            guard end <= bytes.count else { return nil }
            let name = String(decoding: bytes[offset + 4..<offset + 8], as: UTF8.self)
            if pixelChunks.contains(name) { out.append(contentsOf: bytes[offset..<end]) }
            if name == "IEND" { return out }
            offset = end
        }
        return nil
    }
}
