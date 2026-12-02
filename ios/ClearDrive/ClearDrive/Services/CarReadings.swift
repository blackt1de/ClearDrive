//
//  CarReadings.swift
//  ClearDrive
//
//  Everything else the car will report: fuel trims, freeze frame, monitor results,
//  permanent codes, and what it does not support. Standard reads only (modes 01, 02,
//  06, 0A). A value that was not read stays nil.
//

import Foundation

struct CarReadings {
    struct FuelTrim: Encodable, Equatable {
        var condition = "unknown"
        var stft_bank1, ltft_bank1, stft_bank2, ltft_bank2: Double?
        var isEmpty: Bool { [stft_bank1, ltft_bank1, stft_bank2, ltft_bank2].allSatisfy { $0 == nil } }
    }

    struct FreezeFrame: Encodable, Equatable {
        var dtc: String
        var rpm, engine_load_pct, coolant_temp_f, speed_mph, intake_air_temp_f: Double?
        var maf_rate_gs, fuel_pressure_psi: Double?
        var stft_bank1, ltft_bank1, stft_bank2, ltft_bank2: Double?
    }

    struct Capability: Encodable, Equatable {
        var `protocol`: String?
        var supported_pids: [String] = []
        var unsupported_pids: [String] = []
        var freeze_frame_available, mode06_available: Bool?
        var pending_codes_available, permanent_codes_available, fuel_trim_available: Bool?
        var limitations: [String] = []
    }

    /// Any other standard reading. `raw` is the reply's bytes when there is no formula for it.
    struct Other: Encodable, Equatable {
        var pid: String
        var name, units, raw: String?
        var value: Double?
    }

    var engineLoad, intakeAirF, mafRate, fuelPressurePSI, voltage: Double?
    var mileage: Int?
    var fuelTrims: [FuelTrim] = []
    var freezeFrames: [FreezeFrame] = []
    var mode06: [Mode06Result] = []
    var others: [Other] = []
    var pendingCodes: [String]?
    var permanentCodes: [String]?
    var capability = Capability()

    /// Additional `/interpret` fields. Only what was actually read is sent.
    func requestFields() -> [String: Any] {
        func json<T: Encodable>(_ value: T) -> Any? {
            (try? JSONEncoder().encode(value)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
        }
        var fields: [String: Any] = [:]
        fields["client_engine_load_pct"] = engineLoad
        fields["client_intake_air_temp"] = intakeAirF
        fields["client_maf_rate_gs"] = mafRate
        fields["client_fuel_pressure_psi"] = fuelPressurePSI
        fields["client_control_module_voltage"] = voltage
        fields["client_mileage"] = mileage
        fields["client_pending_codes"] = pendingCodes
        fields["client_permanent_codes"] = permanentCodes
        if !fuelTrims.isEmpty { fields["client_fuel_trims"] = json(fuelTrims) }
        if !freezeFrames.isEmpty { fields["client_freeze_frames"] = json(freezeFrames) }
        if !mode06.isEmpty { fields["client_mode06"] = json(mode06) }
        if !others.isEmpty { fields["client_other_readings"] = json(others) }
        fields["client_capability"] = json(capability)
        return fields
    }
}

/// Runs the reads in order through `send`, so a recorded set of replies can stand in for a car.
struct CarReadingsCapture {
    typealias Send = (_ command: String) async -> String?

    let standard: OBDStandard
    let send: Send
    /// Monitor results are read last and stop here, so one slow car cannot stall a scan.
    var budget: Duration = .seconds(20)

    func run(hasCodes: Bool, pendingCodes: [String]?, rpm: Int?, speed: Int?) async -> CarReadings {
        let clock = ContinuousClock()
        let deadline = clock.now + budget
        var out = CarReadings()
        out.pendingCodes = pendingCodes
        out.capability.pending_codes_available = pendingCodes != nil

        // Adapter setting only: which protocol it found.
        out.capability.protocol = await protocolName()
        let supported = await readLive(into: &out, rpm: rpm, speed: speed)
        await readPermanent(into: &out)
        if hasCodes { await readFreezeFrame(into: &out) }
        await readMonitors(into: &out, deadline: deadline, clock: clock)
        await readOthers(supported, into: &out, deadline: deadline, clock: clock)
        return out
    }

    // MARK: Mode 01

    private let core = ["04", "06", "07", "08", "09", "0A", "0F", "10", "42", "A6"]

    private func readLive(into out: inout CarReadings, rpm: Int?, speed: Int?) async -> Set<String>? {
        let supported = await supportedIDs(mode: 0x01, blocks: [0x00, 0x20, 0x40, 0x60, 0x80, 0xA0])
        var values: [String: Double] = [:]

        for pid in core {
            if let supported, !supported.contains(pid) {
                out.capability.unsupported_pids.append("01" + pid)
                continue
            }
            switch await value(request: "01" + pid, prefix: [0x41, UInt8(pid, radix: 16)!], skip: 2, pid: pid) {
            case .value(let number):
                values[pid] = number
                out.capability.supported_pids.append("01" + pid)
            case .notSupported:
                out.capability.unsupported_pids.append("01" + pid)
            case .unreadable:
                out.capability.limitations.append("Reading 01\(pid) was not received.")
            }
        }

        out.engineLoad = values["04"]
        out.intakeAirF = values["0F"].map(fahrenheit)
        out.mafRate = values["10"]
        out.fuelPressurePSI = values["0A"].map(psi)
        out.voltage = values["42"]
        out.mileage = values["A6"].flatMap { $0 > 0 ? Int($0 / 1.609344) : nil }

        // With the engine off the trims describe nothing.
        var trim = CarReadings.FuelTrim(condition: condition(rpm: rpm, speed: speed, load: values["04"]))
        if let rpm, rpm > 0 {
            trim.stft_bank1 = values["06"]; trim.ltft_bank1 = values["07"]
            trim.stft_bank2 = values["08"]; trim.ltft_bank2 = values["09"]
        }
        if !trim.isEmpty { out.fuelTrims = [trim] }
        let trimIDs: Set = ["0106", "0107"]
        out.capability.fuel_trim_available = !trimIDs.isDisjoint(with: out.capability.supported_pids) ? true
            : (trimIDs.isSubset(of: out.capability.unsupported_pids) ? false : nil)
        if out.fuelTrims.isEmpty, out.capability.fuel_trim_available == true {
            out.capability.limitations.append("The engine was not running, so fuel trims were not recorded.")
        }
        return supported
    }

    /// Every remaining reading the car says it supports.
    private func readOthers(_ supported: Set<String>?, into out: inout CarReadings,
                            deadline: ContinuousClock.Instant, clock: ContinuousClock) async {
        let done = Set(core + ["05", "0C", "0D"])   // the last three are read with the live data
        let rest = (supported ?? []).subtracting(done).sorted()
        for (position, pid) in rest.enumerated() {
            if clock.now >= deadline {
                out.capability.limitations.append("\(rest.count - position) further readings were not read in time.")
                return
            }
            if let other = await other(request: "01" + pid, prefix: [0x41, UInt8(pid, radix: 16)!], skip: 2, pid: pid) {
                out.others.append(other)
                out.capability.supported_pids.append("01" + pid)
            }
        }
    }

    private func other(request: String, prefix: [UInt8], skip: Int, pid: String) async -> CarReadings.Other? {
        guard let reply = await send(request),
              case .messages(let messages) = OBDReply.parse(reply, expecting: prefix, request: request),
              let data = messages.map({ $0.dropFirst(skip) }).first(where: { !$0.isEmpty }) else { return nil }
        let raw = data.map { String(format: "%02X", $0) }.joined()
        let known = standard.pids[pid]
        return CarReadings.Other(pid: String(request.prefix(4)), name: known?.name, units: known?.units, raw: raw,
                                 value: standard.value(pid: pid, data: data))
    }

    private func condition(rpm: Int?, speed: Int?, load: Double?) -> String {
        guard let rpm, rpm > 0 else { return "unknown" }
        if let load, load >= 60 { return "loaded" }   // same threshold as the server's misfire rule
        return speed == 0 && rpm < 1100 ? "idle" : "unknown"
    }

    // MARK: Mode 0A

    private func readPermanent(into out: inout CarReadings) async {
        guard let reply = await send("0A") else { return }
        if OBDReply.parse(reply, expecting: [0x4A], request: "0A") == .notSupported {
            out.capability.permanent_codes_available = false
            return
        }
        out.permanentCodes = DTCResponse.parse(reply, mode: .permanent)
        if out.permanentCodes != nil { out.capability.permanent_codes_available = true }
    }

    // MARK: Mode 02

    private func readFreezeFrame(into out: inout CarReadings) async {
        guard let reply = await send("020200") else { return }
        switch OBDReply.parse(reply, expecting: [0x42, 0x02], request: "020200") {
        case .notSupported:
            out.capability.freeze_frame_available = false
            return
        case .unreadable:
            return
        case .messages(let messages):
            out.capability.freeze_frame_available = true
            // Reply is 42 02 frame, then the code that stored it. 0000 means none stored.
            guard let message = messages.first(where: { $0.count >= 5 && ($0[3], $0[4]) != (0, 0) }),
                  let dtc = DTCResponse.decode(String(format: "%02X%02X", message[3], message[4])) else { return }

            var values: [String: Double] = [:]
            let supported = await supportedIDs(mode: 0x02, blocks: [0x00, 0x20, 0x40], frame: true)
            let mapped = ["04", "05", "06", "07", "08", "09", "0A", "0C", "0D", "0F", "10"]
            for pid in (supported ?? []).subtracting(mapped + ["02"]).sorted() {
                if let other = await other(request: "02\(pid)00", prefix: [0x42, UInt8(pid, radix: 16)!], skip: 3, pid: pid) {
                    out.others.append(other)
                }
            }
            for pid in mapped {
                if let supported, !supported.contains(pid) { continue }
                if case .value(let number) = await value(request: "02\(pid)00",
                                                         prefix: [0x42, UInt8(pid, radix: 16)!], skip: 3, pid: pid) {
                    values[pid] = number
                }
            }
            var frame = CarReadings.FreezeFrame(dtc: dtc)
            frame.rpm = values["0C"]
            frame.engine_load_pct = values["04"]
            frame.coolant_temp_f = values["05"].map(fahrenheit)
            frame.speed_mph = values["0D"].map { $0 / 1.609344 }
            frame.intake_air_temp_f = values["0F"].map(fahrenheit)
            frame.maf_rate_gs = values["10"]
            frame.fuel_pressure_psi = values["0A"].map(psi)
            frame.stft_bank1 = values["06"]; frame.ltft_bank1 = values["07"]
            frame.stft_bank2 = values["08"]; frame.ltft_bank2 = values["09"]
            out.freezeFrames = [frame]
        }
    }

    // MARK: Mode 06

    private func readMonitors(into out: inout CarReadings, deadline: ContinuousClock.Instant, clock: ContinuousClock) async {
        // The record layout decoded here is the CAN one; older cars use another.
        guard let name = out.capability.protocol, name.contains("CAN") else {
            if out.capability.protocol != nil {
                out.capability.mode06_available = false
                out.capability.limitations.append("This vehicle's monitor results use an older format that is not decoded.")
            }
            return
        }
        guard let ids = await supportedIDs(mode: 0x06, blocks: [0x00, 0x20, 0x40, 0x60, 0x80, 0xA0]) else { return }
        out.capability.mode06_available = !ids.isEmpty

        // Catalyst and misfire first: they are what the rules use.
        let order = ids.sorted { (priority($0), $0) < (priority($1), $1) }
        for (position, id) in order.enumerated() {
            if clock.now >= deadline {
                out.capability.limitations.append("\(order.count - position) monitor results were not read in time.")
                return
            }
            guard let byte = UInt8(id, radix: 16), let reply = await send("06" + id),
                  case .messages(let messages) = OBDReply.parse(reply, expecting: [0x46, byte], request: "06" + id) else {
                out.capability.limitations.append("Monitor 06\(id) was not received.")
                continue
            }
            for message in messages {
                let body = message.dropFirst()
                guard body.count % 9 == 0 else { continue }
                for start in stride(from: body.startIndex, to: body.endIndex, by: 9) {
                    if let result = Mode06Result(body[start..<start + 9], standard: standard) { out.mode06.append(result) }
                }
            }
        }
    }

    private func priority(_ id: String) -> Int {
        switch id.first {
        case "2": return 0
        case "A": return 1
        default: return 2
        }
    }

    // MARK: Helpers

    private enum Outcome { case value(Double), notSupported, unreadable }

    private func value(request: String, prefix: [UInt8], skip: Int, pid: String) async -> Outcome {
        guard let reply = await send(request) else { return .unreadable }
        switch OBDReply.parse(reply, expecting: prefix, request: request) {
        case .notSupported: return .notSupported
        case .unreadable: return .unreadable
        case .messages(let messages):
            for message in messages {
                if let number = standard.value(pid: pid, data: message.dropFirst(skip)) { return .value(number) }
            }
            return .unreadable
        }
    }

    /// IDs the car says it supports, or nil when it did not say.
    private func supportedIDs(mode: UInt8, blocks: [UInt8], frame: Bool = false) async -> Set<String>? {
        var ids = Set<String>()
        for block in blocks {
            if block != blocks.first, !ids.contains(String(format: "%02X", block)) { break }
            let request = String(format: "%02X%02X", mode, block) + (frame ? "00" : "")
            guard let reply = await send(request),
                  case .messages(let messages) = OBDReply.parse(reply, expecting: [mode + 0x40, block], request: request)
            else { return block == blocks.first ? nil : ids.subtracting(markers) }
            for message in messages {
                for (offset, byte) in message.dropFirst(frame ? 3 : 2).prefix(4).enumerated() {
                    for bit in 0..<8 where byte & (0x80 >> bit) != 0 {
                        ids.insert(String(format: "%02X", Int(block) + offset * 8 + bit + 1))
                    }
                }
            }
        }
        return ids.subtracting(markers)
    }

    /// These IDs say "another block follows"; they are not readings.
    private let markers: Set<String> = ["20", "40", "60", "80", "A0", "C0", "E0"]

    private func protocolName() async -> String? {
        guard let reply = await send("ATDPN") else { return nil }
        let code = reply.uppercased().filter { $0.isHexDigit }
        switch code.last {
        case "6", "7", "8", "9": return "ISO 15765-4 CAN"
        case "1", "2": return "SAE J1850"
        case "3": return "ISO 9141-2"
        case "4", "5": return "ISO 14230-4 KWP"
        default: return nil
        }
    }

    private func fahrenheit(_ celsius: Double) -> Double { celsius * 9 / 5 + 32 }
    private func psi(_ kPa: Double) -> Double { kPa * 0.1450377 }
}
