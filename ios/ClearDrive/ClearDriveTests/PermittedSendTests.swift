//
//  PermittedSendTests.swift
//  ClearDriveTests
//
//  Every byte string the app can send, as it was before everything passed one gate and as it is
//  now, and that nothing else passes.
//

import XCTest
@testable import ClearDrive

@MainActor
final class PermittedSendTests: XCTestCase {
    /// What `OBDManager` sent before: the command and a carriage return.
    private func before(_ command: String) -> Data { "\(command)\r".data(using: .utf8)! }

    private func source(_ name: String) throws -> String {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "ClearDrive")
        let file = root.appending(path: name)
        try XCTSkipIf(!FileManager.default.fileExists(atPath: file.path), "The source is not on this machine.")
        return try String(contentsOf: file, encoding: .utf8)
    }

    /// The literals `OBDManager` itself sends, read out of its source, in the order they are written.
    private func literals() throws -> [String] {
        try source("Services/OBDManager.swift").matches(of: /(?:sendCommand|readPIDFast)\("([^"]*)"/).map { String($0.output.1) }
    }

    /// A car that answers every "what do you have" with everything, and every read with a value.
    private func everything(_ command: String) -> String {
        if command == "ATDPN" { return "A6\r\r>" }
        let mode = UInt8(command.prefix(2), radix: 16)!, rest = String(command.dropFirst(2))
        let reply = String(format: "%02X", mode + 0x40)
        if mode == 2, rest == "0200" { return "\(reply)02000300\r\r>" }
        guard let id = UInt8(rest.prefix(2), radix: 16) else { return "\(reply)00\r\r>" }
        if id % 0x20 == 0 { return reply + rest + "FFFFFFFF\r\r>" }
        return reply + rest + "01020304\r\r>"
    }

    /// Everything a scan and the Advanced pages can ask, from cars that have every reading.
    private func all() async throws -> Set<String> {
        var sent = Set(try literals())
        for answers in [everything, { _ in "NO DATA\r\r>" }] as [(String) -> String] {
            let capture = CarReadingsCapture(standard: OBDStandard.shared!, send: { sent.insert($0); return answers($0) }, budget: .seconds(120))
            _ = await capture.run(hasCodes: true, pendingCodes: [], rpm: 700, speed: 0)
        }
        // The Advanced pages ask these, and the IDs a car says it has.
        sent.formUnion(["03", "07", "0A", "0101", "0141", "0902", "020200", "ATDPN"])
        for block in CarReport.blocks {
            for mode: UInt8 in [1, 2, 6] { sent.insert(CarReport.blockRequest(mode: mode, block: block)) }
        }
        for id in 0...255 {
            let hex = String(format: "%02X", id)
            sent.formUnion(["01" + hex, "06" + hex, "02" + hex + "00"])
        }
        return sent
    }

    func testEveryByteStringIsTheSameAsBefore() async throws {
        let literals = try literals()
        XCTAssertEqual(literals, ["ATZ", "ATE0", "ATL0", "ATS0", "ATSP0", "ATH0", "0902", "03", "07", "010C", "010D", "0105", "01A6", "012F",
                                  "010C", "010D", "0105"], "what the manager itself sends, and nothing new")
        let commands = try await all().sorted()
        var lines = ["command  before                   now"]
        for command in commands {
            let now = try XCTUnwrap(PermittedRequest.bytes(for: command), "\(command) was sent before and is refused now")
            XCTAssertEqual(now, before(command), command)
            let hex = { (data: Data) in data.map { String(format: "%02X", $0) }.joined(separator: " ") }
            lines.append("\(command.padding(toLength: 8, withPad: " ", startingAt: 0)) \(hex(before(command)).padding(toLength: 24, withPad: " ", startingAt: 0)) \(hex(now))")
        }
        // Reads of the seven standard modes, and seven adapter words.
        for command in commands where !command.hasPrefix("AT") {
            XCTAssertTrue(["01", "02", "03", "06", "07", "09", "0A"].contains(String(command.prefix(2))), command)
        }
        XCTAssertEqual(commands.filter { $0.hasPrefix("AT") || $0.hasPrefix("ST") }, ["ATDPN", "ATE0", "ATH0", "ATL0", "ATS0", "ATSP0", "ATZ"])
        XCTAssertGreaterThan(commands.count, 700)
        let list = XCTAttachment(string: lines.joined(separator: "\n"))
        list.name = "every byte string"
        list.lifetime = .keepAlways
        add(list)
    }

    func testNothingElsePasses() {
        let reads: Set = ["01", "02", "03", "06", "07", "09", "0A"]
        for mode in 0...255 {
            let hex = String(format: "%02X", mode)
            for tail in ["", "0", "00", "0000", "000000", "02FF", "FF", " 02 FF", "\r"] where !reads.contains(hex) {
                XCTAssertNil(PermittedRequest.bytes(for: hex + tail), hex + tail)
            }
        }
        for command in ["", "\r", "ATZ\r", "ATZ\r0" + "4", "atz", "AT Z", "ATSH7E0", "ATSP6", "ATCRA7E8", "STP33", "ATE1", "ATH1", "0902\r", "03 ", "010C1", "0100FF00"] {
            XCTAssertNil(PermittedRequest.bytes(for: command), command)
        }
        // The Advanced pages may still not set the adapter up.
        for command in PermittedRequest.adapterSetup { XCTAssertFalse(PermittedRequest.allows(command), command) }
    }

    /// Refused before the adapter is looked for; what is permitted gets as far as finding none.
    func testTheManagerRefusesFirst() async {
        let manager = OBDManager()
        for command in ["0" + "4", "1" + "4FF00", "2" + "E0000", "ATSH7E0", "010", "ATZ\r0" + "4"] {
            do {
                _ = try await manager.sendCommand(command)
                XCTFail(command)
            } catch { XCTAssertEqual(error as? OBDError, .notPermitted, command) }
        }
        for command in ["ATZ", "ATDPN", "03", "010C", "0902", "020200"] {
            do {
                _ = try await manager.sendCommand(command)
                XCTFail(command)
            } catch { XCTAssertEqual(error as? OBDError, .notConnected, command) }
        }
        XCTAssertTrue(manager.traffic.entries.isEmpty, "nothing was sent, so nothing is logged as sent")
    }

    /// One write in the whole app, and what it writes comes from the gate.
    func testThereIsOneWriteAndItIsGated() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "ClearDrive")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        try XCTSkipIf(files.isEmpty, "The source is not on this machine.")
        var writes: [String] = []
        for file in files {
            for line in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n") where line.contains(".writeValue(") {
                writes.append(file.lastPathComponent + line.trimmingCharacters(in: .whitespaces))
            }
        }
        XCTAssertEqual(writes, ["OBDManager.swiftperipheral.writeValue(data, for: characteristic, type: writeType)"])
        let manager = try source("Services/OBDManager.swift")
        let start = try XCTUnwrap(manager.range(of: "func sendCommand("))
        let body = manager[start.lowerBound...].prefix(2600)
        XCTAssertTrue(body.contains("guard let data = PermittedRequest.bytes(for: command) else { throw OBDError.notPermitted }"))
        XCTAssertEqual(body.components(separatedBy: "let data =").count, 2, "the bytes are made once, by the gate")
    }
}
