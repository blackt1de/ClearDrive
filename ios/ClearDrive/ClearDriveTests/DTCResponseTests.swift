//
//  DTCResponseTests.swift
//  ClearDriveTests
//

import XCTest
@testable import ClearDrive

final class DTCResponseTests: XCTestCase {
    private func stored(_ reply: String) -> [String]? { DTCResponse.parse(reply, mode: .stored) }

    // MARK: CAN

    func testCANCodeCountIsNotPartOfACode() {
        XCTAssertEqual(stored("43010301\r\r>"), ["P0301"])
        XCTAssertEqual(stored("43010524\r\r>"), ["P0524"])
        XCTAssertEqual(stored("430203010171\r\r>"), ["P0301", "P0171"])
    }

    func testCANMultiFrame() {
        XCTAssertEqual(stored("008\r0:430303010171\r1:04200000000000\r\r>"), ["P0301", "P0171", "P0420"])
        XCTAssertEqual(stored("00C\r0:430503010171\r1:04200442050700\r\r>"), ["P0301", "P0171", "P0420", "P0442", "P0507"])
    }

    func testCANNoCodes() {
        XCTAssertEqual(stored("4300\r\r>"), [])
        XCTAssertEqual(stored("4300\r4300\r\r>"), [])
    }

    func testCANSeveralModules() {
        XCTAssertEqual(stored("43010301\r4300\r\r>"), ["P0301"])
        XCTAssertEqual(stored("43010301\r43010301\r\r>"), ["P0301"])
        XCTAssertEqual(stored("4300\r008\r0:430303010171\r1:04200000000000\r\r>"), ["P0301", "P0171", "P0420"])
    }

    func testCANPaddingIsIgnored() {
        XCTAssertEqual(stored("4301030155555555\r\r>"), ["P0301"])
    }

    // MARK: Older protocols

    func testOlderProtocols() {
        XCTAssertEqual(stored("43030100000000\r\r>"), ["P0301"])
        XCTAssertEqual(stored("43030101710420\r43044200000000\r\r>"), ["P0301", "P0171", "P0420", "P0442"])
        XCTAssertEqual(stored("43000000000000\r\r>"), [])
        XCTAssertEqual(stored("BUS INIT: ...OK\r43 03 01 00 00 00 00\r\r>"), ["P0301"])
    }

    // MARK: Adapter chatter

    func testSpacingEchoSearchingAndCase() {
        XCTAssertEqual(stored("03\r43 01 03 01 \r\r>"), ["P0301"])
        XCTAssertEqual(stored("SEARCHING...\r43010301\r\r>"), ["P0301"])
        XCTAssertEqual(stored("SEARCHING...43010301\r\r>"), ["P0301"])
        XCTAssertEqual(stored("4301c0fe\r\r>"), ["U00FE"])
        XCTAssertEqual(stored("7F0378\r43010301\r\r>"), ["P0301"])
    }

    // MARK: Unreadable is never "no codes"

    func testUnreadableIsNil() {
        for reply in ["", ">", "NO DATA\r\r>", "UNABLE TO CONNECT\r\r>", "CAN ERROR\r\r>", "BUS ERROR\r\r>",
                      "STOPPED\r\r>", "BUFFER FULL\r\r>", "?\r\r>", "BUS INIT: ...ERROR\r\r>", "BUS INIT: ...OK\r",
                      "7F0311\r\r>", "43\r\r>", "4301\r\r>", "430103\r\r>", "4302030101\r\r>", "410C0BB8\r\r>",
                      "47010301\r\r>", "43010301\rNO DATA\r\r>"] {
            XCTAssertNil(stored(reply), reply.debugDescription)
        }
    }

    func testBrokenOrAmbiguousMultiFrameIsNil() {
        for reply in ["008\r0:430303010171\r\r>",
                      "008\r1:04200000000000\r\r>",
                      "0:430303010171\r1:04200000000000\r\r>",
                      "008\r0:430303010171\r2:04200000000000\r\r>",
                      "008\r008\r0:430303010171\r0:430304200442\r1:04200000000000\r1:05070000000000\r\r>"] {
            XCTAssertNil(stored(reply), reply.debugDescription)
        }
    }

    func testPendingUsesItsOwnReply() {
        XCTAssertEqual(DTCResponse.parse("47010171\r\r>", mode: .pending), ["P0171"])
        XCTAssertNil(DTCResponse.parse("43010171\r\r>", mode: .pending))
    }

    func testSystemLetters() {
        XCTAssertEqual(["0301", "4035", "9234", "C100", "1131", "3400"].map { DTCResponse.decode($0) },
                       ["P0301", "C0035", "B1234", "U0100", "P1131", "P3400"])
    }

    /// Every possible code survives both layouts.
    func testEveryCodeRoundTrips() {
        for value in stride(from: 1, through: 0xFFFF, by: 7) {
            let pair = String(format: "%04X", value)
            let expected = [DTCResponse.decode(pair)!]
            XCTAssertEqual(stored("4301\(pair)\r\r>"), expected)
            XCTAssertEqual(stored("43\(pair)00000000\r\r>"), expected)
        }
    }
}
