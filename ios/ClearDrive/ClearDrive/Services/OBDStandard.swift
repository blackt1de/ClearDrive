//
//  OBDStandard.swift
//  ClearDrive
//
//  Formulas and names come from Resources/obd_j1979.json, never from code.
//

import Foundation

struct OBDStandard: Decodable {
    struct PID: Decodable { let name: String; let units: String?; let bytes: Int; let scale: Double; let offset: Double }
    struct Scaling: Decodable { let scale: Double; let units: String }

    let source: String
    let pids: [String: PID]
    let scaling: [String: Scaling]
    let monitors: [String: String]

    static let shared: OBDStandard? = {
        guard let url = Bundle.main.url(forResource: "obd_j1979", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(OBDStandard.self, from: data)
    }()

    func value(pid: String, data: ArraySlice<UInt8>) -> Double? {
        guard let pid = pids[pid], data.count >= pid.bytes else { return nil }
        let raw = data.prefix(pid.bytes).reduce(0.0) { $0 * 256 + Double($1) }
        return raw * pid.scale + pid.offset
    }
}

struct Mode06Result: Encodable, Equatable {
    let mid: String
    let tid: String
    let name: String?
    let value: Double?
    let min_limit: Double?
    let max_limit: Double?
    let units: String
    let passed: Bool?

    /// One nine-byte record: monitor, test, scaling, then value, minimum and maximum.
    init?(_ record: ArraySlice<UInt8>, standard: OBDStandard) {
        let b = Array(record)
        guard b.count == 9 else { return nil }
        func hex(_ byte: UInt8) -> String { String(format: "%02X", byte) }
        let signed = b[2] >= 0x80
        func raw(_ high: Int) -> Double {
            let word = UInt16(b[high]) << 8 | UInt16(b[high + 1])
            return signed ? Double(Int16(bitPattern: word)) : Double(word)
        }
        // Unknown scaling keeps raw numbers: comparing value with limit stays valid.
        let scaling = signed ? nil : standard.scaling[hex(b[2])]
        func scaled(_ value: Double) -> Double { scaling.map { value * $0.scale } ?? value }

        mid = "0x" + hex(b[0])
        tid = "0x" + hex(b[1])
        name = standard.monitors[hex(b[0])]
        units = scaling?.units ?? "raw"

        let value = raw(3), low = raw(5), high = raw(7)
        if value == 0 && low == 0 && high == 0 {
            // All zero means the test has not run since codes were cleared.
            (self.value, min_limit, max_limit, passed) = (nil, nil, nil, nil)
            return
        }
        // Limits at the end of the range mean "no limit on this side".
        let hasLow = low != (signed ? -32768 : 0)
        let hasHigh = high != (signed ? 32767 : 65535)
        self.value = scaled(value)
        min_limit = hasLow ? scaled(low) : nil
        max_limit = hasHigh ? scaled(high) : nil
        passed = hasLow || hasHigh ? value >= low && value <= high : nil
    }
}
