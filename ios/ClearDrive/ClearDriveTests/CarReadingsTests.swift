//
//  CarReadingsTests.swift
//  ClearDriveTests
//
//  Replays adapter replies through the same code a real scan uses. These replies are
//  written to the standard's layout; they are not recordings of a car.
//

import XCTest
@testable import ClearDrive

@MainActor
final class CarReadingsTests: XCTestCase {
    private func capture(_ replies: [String: String], hasCodes: Bool = true, rpm: Int? = 690, speed: Int? = 0,
                         budget: Duration = .seconds(20)) async -> (readings: CarReadings, sent: [String]) {
        var sent: [String] = []
        let capture = CarReadingsCapture(standard: OBDStandard.shared!, send: { command in
            sent.append(command)
            return replies[command] ?? "NO DATA\r\r>"
        }, budget: budget)
        let readings = await capture.run(hasCodes: hasCodes, pendingCodes: [], rpm: rpm, speed: speed)
        return (readings, sent)
    }

    /// A newer car: PIDs 04-11, 42, A6; freeze frame; catalyst and misfire monitors.
    private let modern: [String: String] = [
        "ATDPN": "A6\r\r>",
        "0100": "4100 9F DB 80 01\r\r>", "0120": "4120 00 02 00 01\r\r>", "0140": "4140 40 00 00 01\r\r>",
        "0160": "4160 00 00 00 01\r\r>", "0180": "4180 00 00 00 01\r\r>", "01A0": "41A0 04 00 00 00\r\r>",
        "0104": "410440\r\r>", "0106": "410690\r\r>", "0107": "410797\r\r>", "0108": "410880\r\r>",
        "0109": "410980\r\r>", "010A": "410A64\r\r>", "010F": "410F48\r\r>", "0110": "41100136\r\r>",
        "0142": "41423714\r\r>", "01A6": "41A60012D687\r\r>",
        "0A": "4A010420\r\r>", "0101": "410182076500\r\r>", "0111": "411133\r\r>", "012F": "412F80\r\r>",
        "020200": "4202000300\r\r>", "020000": "4200001E180000\r\r>",
        "020400": "420400B8\r\r>", "020500": "4205007F\r\r>", "020600": "42060080\r\r>", "020700": "42070080\r\r>",
        "020C00": "420C0019A0\r\r>", "020D00": "420D0040\r\r>",
        "0600": "460000000001\r\r>", "0620": "462080000001\r\r>", "0640": "464000000001\r\r>",
        "0660": "466000000001\r\r>", "0680": "468000000001\r\r>", "06A0": "46A040000000\r\r>",
        "0621": "013\r0:4621800300860000\r1:004B21810100000000FFFF\r\r>",
        "06A2": "00A\r0:46A20B0100BB\r1:00000064\r\r>"
    ]

    func testModernCar() async {
        let (r, _) = await capture(modern)
        XCTAssertEqual(r.engineLoad ?? .nan, 25.098, accuracy: 0.01)
        XCTAssertEqual(r.intakeAirF ?? .nan, 89.6, accuracy: 0.01)
        XCTAssertEqual(r.mafRate ?? .nan, 3.10, accuracy: 0.001)
        XCTAssertEqual(r.fuelPressurePSI ?? .nan, 43.51, accuracy: 0.01)
        XCTAssertEqual(r.voltage ?? .nan, 14.1, accuracy: 0.001)
        XCTAssertEqual(r.mileage, Int(123456.7 / 1.609344))
        XCTAssertEqual(r.fuelTrims.count, 1)
        XCTAssertEqual(r.fuelTrims.first?.condition, "idle")
        XCTAssertEqual(r.fuelTrims.first?.stft_bank1 ?? .nan, 12.5, accuracy: 0.01)
        XCTAssertEqual(r.fuelTrims.first?.ltft_bank1 ?? .nan, 17.97, accuracy: 0.01)
        XCTAssertEqual(r.permanentCodes, ["P0420"])
        XCTAssertEqual(r.capability.protocol, "ISO 15765-4 CAN")
        XCTAssertEqual(r.capability.fuel_trim_available, true)
    }

    func testEverythingElseTheCarSupportsIsRead() async {
        let (r, sent) = await capture(modern)
        let throttle = r.others.first { $0.pid == "0111" }
        XCTAssertEqual(throttle?.name, "Throttle position")
        XCTAssertEqual(throttle?.value ?? -1, 20, accuracy: 0.01)
        XCTAssertEqual(r.others.first { $0.pid == "012F" }?.value ?? -1, 50.196, accuracy: 0.01)
        // No formula: kept as sent, not interpreted.
        let status = r.others.first { $0.pid == "0101" }
        XCTAssertEqual(status?.raw, "82076500")
        XCTAssertNil(status?.value)
        XCTAssertFalse(sent.contains("010B"))   // not supported, so never asked
    }

    func testFreezeFrame() async {
        let frame = await capture(modern).readings.freezeFrames.first
        XCTAssertEqual(frame?.dtc, "P0300")
        XCTAssertEqual(frame?.rpm, 1640)
        XCTAssertEqual(frame?.engine_load_pct ?? .nan, 72.16, accuracy: 0.01)
        XCTAssertEqual(frame?.coolant_temp_f ?? .nan, 188.6, accuracy: 0.01)
        XCTAssertEqual(frame?.speed_mph ?? .nan, 39.77, accuracy: 0.01)
        XCTAssertNil(frame?.fuel_pressure_psi)
    }

    func testMonitorResults() async {
        let tests = await capture(modern).readings.mode06
        let catalyst = tests.first { $0.mid == "0x21" && $0.tid == "0x80" }
        XCTAssertEqual(catalyst?.name, "Catalyst Monitor Bank 1")
        XCTAssertEqual(catalyst?.value ?? .nan, 1.34, accuracy: 0.0001)
        XCTAssertEqual(catalyst?.max_limit ?? .nan, 0.75, accuracy: 0.0001)
        XCTAssertNil(catalyst?.min_limit)
        XCTAssertEqual(catalyst?.passed, false)

        let unfinished = tests.first { $0.mid == "0x21" && $0.tid == "0x81" }
        XCTAssertNotNil(unfinished)
        XCTAssertNil(unfinished?.max_limit)

        let misfire = tests.first { $0.mid == "0xA2" }
        XCTAssertEqual(misfire?.value, 187)
        XCTAssertEqual(misfire?.passed, false)
        XCTAssertEqual(tests.first?.mid, "0x21")   // catalyst is read first
    }

    func testOlderCar() async {
        let (r, sent) = await capture([
            "ATDPN": "A3\r\r>", "0100": "BUS INIT: ...OK\r41001E180000\r\r>",
            "0104": "410440\r\r>", "0106": "410680\r\r>", "0107": "410780\r\r>",
            "020200": "4202000171\r\r>", "020000": "420000180000" + "00\r\r>", "020400": "42040050\r\r>", "020500": "4205007B\r\r>"
        ])
        XCTAssertEqual(r.capability.protocol, "ISO 9141-2")
        XCTAssertEqual(r.fuelTrims.first?.stft_bank1, 0)
        XCTAssertNil(r.fuelTrims.first?.stft_bank2)
        XCTAssertEqual(r.freezeFrames.first?.dtc, "P0171")
        XCTAssertEqual(r.capability.mode06_available, false)
        XCTAssertEqual(r.capability.permanent_codes_available, false)
        XCTAssertNil(r.permanentCodes)
        XCTAssertNil(r.mileage)
        XCTAssertTrue(r.capability.unsupported_pids.contains("0142"))
        XCTAssertFalse(sent.contains { $0.hasPrefix("06") })
    }

    func testSilentCarInventsNothing() async {
        let (r, _) = await capture([:])
        XCTAssertTrue(r.fuelTrims.isEmpty && r.freezeFrames.isEmpty && r.mode06.isEmpty)
        XCTAssertNil(r.engineLoad); XCTAssertNil(r.voltage); XCTAssertNil(r.mileage); XCTAssertNil(r.permanentCodes)
        let fields = r.requestFields()
        XCTAssertNil(fields["client_engine_load_pct"]); XCTAssertNil(fields["client_fuel_trims"])
        XCTAssertNil(fields["client_permanent_codes"])
    }

    func testGarbledRepliesAreReportedNotUsed() async {
        var replies = modern
        replies["0104"] = "41044\r\r>"; replies["0621"] = "013\r0:462180030086\r\r>"
        let (r, _) = await capture(replies)
        XCTAssertNil(r.engineLoad)
        XCTAssertFalse(r.mode06.contains { $0.mid == "0x21" })
        XCTAssertTrue(r.capability.limitations.contains { $0.contains("0104") })
        XCTAssertTrue(r.capability.limitations.contains { $0.contains("0621") })
    }

    func testEngineOffHasNoTrims() async {
        let (r, _) = await capture(modern, rpm: 0)
        XCTAssertTrue(r.fuelTrims.isEmpty)
        XCTAssertEqual(r.capability.fuel_trim_available, true)
    }

    func testNoCodesSkipsFreezeFrame() async {
        let (r, sent) = await capture(modern, hasCodes: false)
        XCTAssertTrue(r.freezeFrames.isEmpty)
        XCTAssertFalse(sent.contains { $0.hasPrefix("02") })
    }

    func testOutOfTimeIsSaid() async {
        let (r, _) = await capture(modern, budget: .zero)
        XCTAssertTrue(r.mode06.isEmpty)
        XCTAssertTrue(r.capability.limitations.contains { $0.contains("not read in time") })
    }

    /// Only the modes the safety rules allow, plus one adapter query.
    func testOnlyPermittedRequestsAreSent() async {
        for replies in [modern, [:]] {
            for command in await capture(replies).sent {
                XCTAssertTrue(command == "ATDPN" || ["01", "02", "06", "0A"].contains(String(command.prefix(2))), command)
            }
        }
    }

    func testRequestFieldsAreValidJSON() async {
        let fields = await capture(modern).readings.requestFields()
        XCTAssertTrue(JSONSerialization.isValidJSONObject(fields))
        let mode06 = fields["client_mode06"] as! [[String: Any]]
        XCTAssertEqual(mode06.first?["mid"] as? String, "0x21")
        XCTAssertNotNil(fields["client_freeze_frames"]); XCTAssertNotNil(fields["client_capability"])
    }

    func testStandardFileNamesItsSource() {
        XCTAssertFalse(OBDStandard.shared!.source.isEmpty)
    }
}
