//
//  AdvancedLink.swift
//  ClearDrive
//
//  What the Advanced pages need from an adapter: whether it is ready, one permitted read at a
//  time, and the record of what was sent.
//

import Foundation

protocol AdvancedLink: AnyObject {
    var isReady: Bool { get }
    /// A scan has the adapter. Nothing else is asked until it is done.
    var isScanning: Bool { get }
    var traffic: TrafficLog { get }
    /// The other polling stands aside while this is set.
    var isAdvancedReading: Bool { get set }
    /// Nil when nothing came back, or when the request is not a permitted read.
    func advancedRequest(_ command: String, timeout: TimeInterval) async -> String?
}

extension OBDManager: AdvancedLink {
    var isReady: Bool { connectionState == .ready }
    var isScanning: Bool { isCapturing }
}

extension TrafficLog {
    /// The last reply to each command since `date`, for a scan to keep. The VIN is not in it.
    func latest(since date: Date, shield: VINShield = VINShield(vin: nil)) -> [TrafficEntry] {
        var seen = Set<String>(), out: [TrafficEntry] = []
        for entry in entries.reversed() where entry.time >= date && PermittedRequest.allows(entry.command) {
            guard seen.insert(entry.command).inserted else { continue }
            if let reply = entry.reply, shield.hides(command: entry.command, reply: reply) { continue }
            out.append(entry)
        }
        return out.reversed()
    }
}

/// What a scan sent and heard, kept beside the scan so its Advanced pages can be opened later.
nonisolated struct StoredTraffic: Codable, Equatable, Sendable {
    var date: Date
    var adapter: String?
    var entries: [TrafficEntry]
}

nonisolated struct AdvancedStore: Sendable {
    static let shared = AdvancedStore(folder: URL.applicationSupportDirectory.appending(path: "Advanced", directoryHint: .isDirectory))
    static let limit = 100

    let folder: URL

    private func file(_ scan: UUID) -> URL { folder.appending(path: "\(scan.uuidString).json") }

    func save(_ traffic: StoredTraffic, for scan: UUID) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(traffic).write(to: file(scan), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        trim()
    }

    func load(_ scan: UUID) -> StoredTraffic? {
        (try? Data(contentsOf: file(scan))).flatMap { try? JSONDecoder().decode(StoredTraffic.self, from: $0) }
    }

    private func trim() {
        let key = URLResourceKey.contentModificationDateKey
        guard let all = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [key]),
              all.count > Self.limit else { return }
        func date(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [key]).contentModificationDate) ?? .distantPast }
        for old in all.filter({ $0.pathExtension == "json" }).sorted(by: { date($0) < date($1) }).dropLast(Self.limit) {
            try? FileManager.default.removeItem(at: old)
        }
    }
}

extension OBDManager {
    /// Keeps what the scan just read with its result. Call once the result is in.
    func keepTraffic(for scan: ScanResult, store: AdvancedStore = .shared) {
        guard var kept = takeScanTraffic(before: scan.timestamp) else { return }
        // Known now, so a reply carrying any part of it goes too.
        let shield = VINShield(vin: scan.vehicle.vin)
        kept.entries.removeAll { entry in entry.reply.map { shield.hides(command: entry.command, reply: $0) } ?? false }
        try? store.save(kept, for: scan.id)
    }
}
