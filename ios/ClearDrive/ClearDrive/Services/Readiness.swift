//
//  Readiness.swift
//  ClearDrive
//
//  The car's own checks and whether each has finished, from Mode 01 PID 01 or 41. The bit
//  layout comes from Resources/obd_j1979.json, never from code.
//

import Foundation

nonisolated struct ReadinessLayout: Decodable {
    struct Place: Decodable {
        let byte, bit: Int
        init(from decoder: Decoder) throws {
            var list = try decoder.unkeyedContainer()
            byte = try list.decode(Int.self)
            bit = try list.decode(Int.self)
        }
        func isSet(_ data: [UInt8]) -> Bool { byte < data.count && data[byte] >> bit & 1 == 1 }
    }

    struct Monitor: Decodable { let key, name: String; let reported, incomplete: Place }

    let source: String
    let lamp, compression: Place
    let count_mask: UInt8
    let common, spark, compression_ignition: [Monitor]
}

nonisolated struct Readiness: Equatable {
    struct Monitor: Equatable, Identifiable {
        var id: String { key }
        let key, name: String
        let isReady: Bool
    }

    /// The warning light is commanded on. Nil for "this drive", which does not report it.
    let lamp: Bool?
    let codeCount: Int?
    let isCompression: Bool
    /// Only the checks this car says it has.
    let monitors: [Monitor]

    var ready: Int { monitors.filter(\.isReady).count }

    /// `compression` overrides the reply's own bit, for PID 41.
    init?(_ data: [UInt8], layout: ReadinessLayout, compression: Bool? = nil) {
        guard data.count >= 4 else { return nil }
        isCompression = compression ?? layout.compression.isSet(data)
        lamp = compression == nil ? layout.lamp.isSet(data) : nil
        codeCount = compression == nil ? Int(data[0] & layout.count_mask) : nil
        monitors = (layout.common + (isCompression ? layout.compression_ignition : layout.spark))
            .filter { $0.reported.isSet(data) }
            .map { Monitor(key: $0.key, name: $0.name, isReady: !$0.incomplete.isSet(data)) }
    }
}
