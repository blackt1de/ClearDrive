//
//  LiveCatalog.swift
//  ClearDrive
//
//  Every Mode 01 reading the app can name: its name, unit, group and formula, all from
//  Resources/obd_j1979.json. A reading with no formula is shown as the car sent it.
//

import Foundation

struct LiveCatalog {
    private struct File: Decodable {
        struct Live: Decodable {
            struct Group: Decodable { let name: String; let readings: [Entry] }
            let groups: [Group]
        }
        struct Entry: Decodable {
            let pid, name, units: String
            let places: Int
            let pace: PollSchedule.Pace
            let short: String?
            let signed: Bool?
        }
        struct Extra: Decodable {
            struct Formula: Decodable { let bytes: Int; let scale, offset: Double }
            let pids: [String: Formula]
        }
        struct States: Decodable { let bits, numbers: [String: [String: String]] }
        let live: Live
        let extra_pids: Extra
        let states: States
        let readiness: ReadinessLayout
    }

    struct Definition: Equatable, Identifiable {
        var id: String { pid }
        let pid, name, short, units, group: String
        let places: Int
        let pace: PollSchedule.Pace
        let isSigned: Bool
    }

    enum Value: Equatable {
        case number(Double), text(String), raw(String)
    }

    static let otherGroup = "Other, as sent by the car"
    /// Answered on the Codes page, or not a reading at all.
    static let elsewhere: Set<String> = ["00", "01", "02", "20", "40", "41", "60", "80", "A0", "C0", "E0"]

    let standard: OBDStandard
    let readiness: ReadinessLayout
    private let known: [Definition]
    private let extra: [String: File.Extra.Formula]
    private let states: File.States

    static let shared: LiveCatalog? = {
        guard let standard = OBDStandard.shared,
              let url = Bundle.main.url(forResource: "obd_j1979", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return LiveCatalog(data: data, standard: standard)
    }()

    init?(data: Data, standard: OBDStandard) {
        guard let file = try? JSONDecoder().decode(File.self, from: data) else { return nil }
        self.standard = standard
        readiness = file.readiness
        extra = file.extra_pids.pids
        states = file.states
        known = file.live.groups.flatMap { group in
            group.readings.map {
                Definition(pid: $0.pid, name: $0.name, short: $0.short ?? $0.name, units: $0.units, group: group.name,
                           places: $0.places, pace: $0.pace, isSigned: $0.signed ?? false)
            }
        }
    }

    /// What the car supports, in the order shown. Anything without a name goes last.
    func definitions(for supported: Set<String>) -> [Definition] {
        let readable = supported.subtracting(Self.elsewhere)
        let named = known.filter { readable.contains($0.pid) }
        let rest = readable.subtracting(named.map(\.pid)).sorted().map {
            Definition(pid: $0, name: "Reading 01 \($0)", short: "Reading 01 \($0)", units: "", group: Self.otherGroup,
                       places: 0, pace: .slow, isSigned: false)
        }
        return named + rest
    }

    func definition(_ pid: String) -> Definition? { known.first { $0.pid == pid } }

    func decode(_ pid: String, _ data: [UInt8]) -> Value? {
        guard !data.isEmpty else { return nil }
        let raw = data.map { String(format: "%02X", $0) }.joined(separator: " ")
        if let table = states.bits[pid] {
            // Exactly one bit says which state; anything else is shown as sent.
            guard data[0].nonzeroBitCount == 1, let text = table[String(data[0].trailingZeroBitCount)] else { return .raw(raw) }
            return .text(text)
        }
        if let table = states.numbers[pid] { return table[String(data[0])].map { .text($0) } ?? .raw(raw) }
        if let formula = extra[pid] {
            guard data.count >= formula.bytes else { return nil }
            return .number(data.prefix(formula.bytes).reduce(0) { $0 * 256 + Double($1) } * formula.scale + formula.offset)
        }
        if standard.pids[pid] != nil { return standard.value(pid: pid, data: data[...]).map { .number($0) } }
        return .raw(raw)
    }
}

/// Turns a stored unit into the one shown.
struct LiveUnits: Equatable {
    var metric: Bool

    struct Shown: Equatable { let value: Double; let unit: String; let places: Int }

    func shown(_ value: Double, _ definition: LiveCatalog.Definition) -> Shown {
        // A distance this long is read in whole miles or kilometers, as a dash shows it.
        shown(value, units: definition.units, places: definition.units == "km" && abs(value) >= 1_000 ? 0 : definition.places)
    }

    func shown(_ value: Double, units: String, places: Int) -> Shown {
        switch units {
        case "C": metric ? Shown(value: value, unit: "°C", places: places) : Shown(value: value * 9 / 5 + 32, unit: "°F", places: places)
        case "kPa": metric ? Shown(value: value, unit: "kPa", places: places) : Shown(value: value * 0.1450377, unit: "psi", places: 1)
        case "km": metric ? Shown(value: value, unit: "km", places: places) : Shown(value: value / 1.609344, unit: "mi", places: places)
        case "km/h": metric ? Shown(value: value, unit: "km/h", places: places) : Shown(value: value / 1.609344, unit: "mph", places: places)
        case "L/h": metric ? Shown(value: value, unit: "L/h", places: places) : Shown(value: value * 0.264172, unit: "gal/h", places: places)
        case "degrees": Shown(value: value, unit: "°", places: places)
        case "count", "ratio", "raw": Shown(value: value, unit: "", places: places)
        default: Shown(value: value, unit: units, places: places)
        }
    }

    func number(_ value: Double, _ definition: LiveCatalog.Definition) -> String {
        let shown = shown(value, definition)
        return Self.format(shown.value, places: shown.places, signed: definition.isSigned)
    }

    func text(_ value: Double, _ definition: LiveCatalog.Definition) -> String {
        let shown = shown(value, definition)
        let number = Self.format(shown.value, places: shown.places, signed: definition.isSigned)
        return shown.unit.isEmpty ? number : number + (shown.unit.hasPrefix("°") ? "" : " ") + shown.unit
    }

    static func format(_ value: Double, places: Int, signed: Bool = false) -> String {
        // Never "-0.0".
        let clean = abs(value) < 0.5 * pow(10, -Double(places)) ? 0 : value
        return clean.formatted(.number.precision(.fractionLength(places)).sign(strategy: signed ? .always(includingZero: false) : .automatic))
    }

    /// A few significant digits for a value whose scale is not known ahead.
    static func short(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e9 ? value.formatted(.number.precision(.fractionLength(0)))
            : value.formatted(.number.precision(.significantDigits(1...4)))
    }
}
