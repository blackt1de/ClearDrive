//
//  ClearCodesTests.swift
//  ClearDriveTests
//
//  Clearing codes is off and nothing can send it.
//

import XCTest
@testable import ClearDrive

@MainActor
private final class Spy: ClearCodesSender {
    var calls = 0
    nonisolated init() {}
    func send() async -> ClearCodes.Sent { calls += 1; return .sent }
}

@MainActor
final class ClearCodesTests: XCTestCase {
    private var allowed: ClearCodes.Facts {
        ClearCodes.Facts(hasScanThisSession: true, isConnected: true, speed: 0, rpm: 0, isEngineOffConfirmed: true, areStoredReadable: true,
                         arePendingReadable: true, arePermanentReadable: true, isReadinessReadable: true, isFreezeFrameReadable: true, verdict: .caution)
    }

    func testItIsOff() {
        XCTAssertFalse(ClearCodes.isEnabled)
    }

    /// Even with nothing in the way, the sender is never called while clearing is off.
    func testNothingIsSentWhileItIsOff() async {
        let spy = Spy()
        XCTAssertTrue(ClearCodes.blocks(allowed).isEmpty)
        let sent = await ClearCodes.run(allowed, sender: spy)
        XCTAssertEqual(sent, .refused)
        XCTAssertEqual(spy.calls, 0)
        let refused = await RefusingClearCodes().send()
        XCTAssertEqual(refused, .refused)
    }

    /// If it were on, each thing in the way would stop it on its own.
    func testEachThingInTheWayStopsIt() async {
        let changes: [(String, (inout ClearCodes.Facts) -> Void)] = [
            ("scan", { $0.hasScanThisSession = false }), ("connection", { $0.isConnected = false }),
            ("speed unknown", { $0.speed = nil }), ("moving", { $0.speed = 1 }),
            ("rpm unknown", { $0.rpm = nil }), ("running", { $0.rpm = 750 }),
            ("not confirmed", { $0.isEngineOffConfirmed = false }), ("stored", { $0.areStoredReadable = false }),
            ("pending", { $0.arePendingReadable = false }), ("permanent", { $0.arePermanentReadable = false }),
            ("readiness", { $0.isReadinessReadable = false }), ("freeze", { $0.isFreezeFrameReadable = false }),
            ("stop", { $0.verdict = .critical }), ("no data", { $0.verdict = .insufficientData }), ("no verdict", { $0.verdict = nil })
        ]
        for (name, change) in changes {
            var facts = allowed
            change(&facts)
            XCTAssertEqual(ClearCodes.blocks(facts).count, 1, name)
            let spy = Spy()
            let sent = await ClearCodes.run(facts, sender: spy, isEnabled: true)
            XCTAssertEqual(sent, .refused, name)
            XCTAssertEqual(spy.calls, 0, name)
        }
        XCTAssertFalse(ClearCodes.blocks(ClearCodes.Facts()).isEmpty)
        let spy = Spy()
        _ = await ClearCodes.run(allowed, sender: spy, isEnabled: true)
        XCTAssertEqual(spy.calls, 1, "the gate itself is what the other cases test")
    }

    /// No request the pages can make is one that clears, at any length or spelling.
    func testTheRequestCannotBeMade() async {
        let link = ReplayLink()
        link.delay = 0
        let clearing = "0" + "4"
        for command in [clearing, clearing + "00", clearing + " ", " " + clearing, clearing + "\r", "0x" + clearing] {
            XCTAssertFalse(PermittedRequest.allows(command), command)
            let reply = await link.advancedRequest(command, timeout: 1)
            XCTAssertNil(reply)
        }
        XCTAssertTrue(link.sent.isEmpty)
    }

    /// The old broadcast command is gone: nothing in the app's source declares, names or sends
    /// it, and only one sender, which refuses, is declared.
    func testTheSourceCallsNothingThatClears() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "ClearDrive")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        try XCTSkipIf(files.isEmpty, "The source is not on this machine.")
        var calls: [String] = [], senders: [String] = [], commands: [String] = []
        for file in files {
            for line in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n") {
                let code = line.components(separatedBy: "//")[0]
                if code.lowercased().contains("cleardtc") { calls.append("\(file.lastPathComponent): \(line)") }
                if code.contains(": ClearCodesSender") { senders.append(line.trimmingCharacters(in: .whitespaces)) }
                // A literal handed to anything that sends, whatever the spacing.
                let bare = code.replacingOccurrences(of: " ", with: "")
                if ["sendCommand(\"04", "advancedRequest(\"04", "send(\"04", "ask(\"04"].contains(where: bare.contains) { commands.append(line) }
            }
        }
        XCTAssertEqual(calls, [])
        XCTAssertEqual(commands, [])
        XCTAssertEqual(senders, ["struct RefusingClearCodes: ClearCodesSender {"])
    }

    func testWhatASecondReadSays() {
        let after = ClearCodes.after(["P0420", "P0300"], now: ["P0300"])
        XCTAssertEqual(after.map(\.after.rawValue), ["not found now", "still there"])
        XCTAssertEqual(ClearCodes.after(["P0420"], now: nil).map(\.after), [.unknown])
        XCTAssertEqual(ClearCodes.After.unknown.rawValue, "could not confirm")
        XCTAssertEqual(ClearCodes.event, "codes cleared by you")
        for word in ClearCodes.warnings + after.map(\.after.rawValue) { XCTAssertFalse(word.lowercased().contains("fixed")) }
    }

    func testTheWarnings() {
        let all = ClearCodes.warnings.joined(separator: " ").lowercased()
        for piece in ["freeze frame", "readiness", "emissions test", "repairs nothing", "may come back"] { XCTAssertTrue(all.contains(piece), piece) }
    }
}
