//
//  CarReport.swift
//  ClearDrive
//
//  Everything the Advanced pages show, decoded from what the car replied. The same code reads
//  a car that is connected and the traffic kept with an earlier scan.
//

import Foundation

struct CarReport {
    enum Part<Value> {
        case notAsked
        /// The car says it has none of this.
        case notSupported
        /// Asked, and nothing usable came back. Never the same as none.
        case unreadable
        case read(Value)

        var value: Value? { if case .read(let value) = self { value } else { nil } }
        var isUnreadable: Bool { if case .unreadable = self { true } else { false } }
        var isAsked: Bool { if case .notAsked = self { false } else { true } }
    }

    struct Reply: Equatable {
        /// Nil when nothing came back.
        let text: String?
        let time: Date
    }

    struct Test: Identifiable {
        let id: Int
        let result: Mode06Result
        /// The nine bytes as sent.
        let raw: String
        let title: String
        enum Outcome { case passed, failed, notRun, noLimit }
        var outcome: Outcome {
            if result.value == nil { return .notRun }
            return result.passed.map { $0 ? .passed : .failed } ?? .noLimit
        }
    }

    struct Frame {
        struct Item: Identifiable {
            var id: String { definition.pid }
            let definition: LiveCatalog.Definition
            let value: LiveCatalog.Value?
        }
        let code: String
        let items: [Item]
    }

    private(set) var replies: [String: Reply] = [:]
    var adapter: String?
    /// The code list kept with a scan that has no traffic. Stored and pending were not kept apart.
    var scanCodes: [String]?

    private(set) var protocolName: String?
    private(set) var isCAN: Bool?
    private(set) var supported: Part<Set<String>> = .notAsked
    private(set) var stored: Part<[String]> = .notAsked
    private(set) var pending: Part<[String]> = .notAsked
    private(set) var permanent: Part<[String]> = .notAsked
    private(set) var readiness: Part<Readiness> = .notAsked
    private(set) var thisDrive: Part<Readiness> = .notAsked
    private(set) var tests: Part<[Test]> = .notAsked
    /// Monitors the car lists whose results did not come back.
    private(set) var missingTests: [String] = []
    private(set) var testsUseOlderFormat = false
    /// Nil inside means the car answered and has no freeze frame stored.
    private(set) var freeze: Part<Frame?> = .notAsked
    private(set) var vin: String?

    init() {}

    init(entries: [TrafficEntry], catalog: LiveCatalog) {
        var replies: [String: Reply] = [:]
        for entry in entries { replies[entry.command] = Reply(text: entry.reply, time: entry.time) }
        update(replies, catalog: catalog)
    }

    mutating func update(_ new: [String: Reply], catalog: LiveCatalog) {
        replies = new
        (protocolName, isCAN) = Self.protocolName(replies["ATDPN"]?.text)
        supported = supportedIDs(mode: 1)
        stored = codes("03", .stored)
        pending = codes("07", .pending)
        permanent = codes("0A", .permanent)
        readiness = readiness("0101", prefix: 0x01, catalog: catalog, compression: nil)
        thisDrive = readiness("0141", prefix: 0x41, catalog: catalog, compression: readiness.value?.isCompression ?? false)
        readTests(catalog)
        readFreeze(catalog)
        vin = Self.vin(replies["0902"]?.text)
    }

    func time(_ command: String) -> Date? { replies[command]?.time }

    // MARK: Identity

    static func protocolName(_ reply: String?) -> (String?, Bool?) {
        guard let reply else { return (nil, nil) }
        switch reply.uppercased().filter(\.isHexDigit).last {
        case "6": return ("ISO 15765-4 CAN, 11 bit, 500 kbit/s", true)
        case "7": return ("ISO 15765-4 CAN, 29 bit, 500 kbit/s", true)
        case "8": return ("ISO 15765-4 CAN, 11 bit, 250 kbit/s", true)
        case "9": return ("ISO 15765-4 CAN, 29 bit, 250 kbit/s", true)
        case "1": return ("SAE J1850 PWM", false)
        case "2": return ("SAE J1850 VPW", false)
        case "3": return ("ISO 9141-2", false)
        case "4", "5": return ("ISO 14230-4 KWP", false)
        default: return (nil, nil)
        }
    }

    static func vin(_ reply: String?) -> String? {
        guard let reply, case .messages(let messages) = OBDReply.parse(reply, expecting: [0x49, 0x02], request: "0902") else { return nil }
        // One message with a count byte, or five numbered ones of four bytes.
        let bytes = messages.flatMap { $0.dropFirst(3) }.filter { $0 >= 0x30 }
        let text = String(decoding: bytes, as: UTF8.self)
        return text.count == 17 && text.allSatisfy { $0.isASCII && ($0.isNumber || $0.isLetter) } ? text : nil
    }

    // MARK: Supported lists

    static let blocks: [UInt8] = [0x00, 0x20, 0x40, 0x60, 0x80, 0xA0, 0xC0]
    static let markers: Set<String> = ["20", "40", "60", "80", "A0", "C0", "E0"]

    static func blockRequest(mode: UInt8, block: UInt8) -> String {
        String(format: "%02X%02X", mode, block) + (mode == 2 ? "00" : "")
    }

    /// IDs in one block's reply, or nil when it could not be read.
    static func ids(_ reply: String?, mode: UInt8, block: UInt8) -> OBDReply {
        guard let reply else { return .unreadable }
        return OBDReply.parse(reply, expecting: [mode + 0x40, block], request: blockRequest(mode: mode, block: block))
    }

    static func list(_ messages: [[UInt8]], mode: UInt8, block: UInt8) -> Set<String> {
        var ids = Set<String>()
        for message in messages {
            for (offset, byte) in message.dropFirst(mode == 2 ? 3 : 2).prefix(4).enumerated() {
                for bit in 0..<8 where byte & (0x80 >> bit) != 0 {
                    ids.insert(String(format: "%02X", Int(block) + offset * 8 + bit + 1))
                }
            }
        }
        return ids
    }

    func supportedIDs(mode: UInt8) -> Part<Set<String>> {
        guard let first = replies[Self.blockRequest(mode: mode, block: 0)] else { return .notAsked }
        var all = Set<String>()
        switch Self.ids(first.text, mode: mode, block: 0) {
        case .notSupported: return .notSupported
        case .unreadable: return .unreadable
        case .messages(let messages): all = Self.list(messages, mode: mode, block: 0)
        }
        for block in Self.blocks.dropFirst() {
            guard all.contains(String(format: "%02X", block)),
                  let reply = replies[Self.blockRequest(mode: mode, block: block)],
                  case .messages(let messages) = Self.ids(reply.text, mode: mode, block: block) else { break }
            all.formUnion(Self.list(messages, mode: mode, block: block))
        }
        return .read(all.subtracting(Self.markers))
    }

    // MARK: Codes

    private func codes(_ command: String, _ mode: DTCResponse.Mode) -> Part<[String]> {
        guard let reply = replies[command] else { return .notAsked }
        guard let text = reply.text else { return .unreadable }
        if let codes = DTCResponse.parse(text, mode: mode) { return .read(codes) }
        // No answer to the stored-code request says nothing about whether there are any.
        if mode != .stored, let byte = UInt8(mode.rawValue, radix: 16),
           OBDReply.parse(text, expecting: [byte], request: command) == .notSupported { return .notSupported }
        return .unreadable
    }

    /// A code's two bytes, as the car sends them.
    static func bytes(of code: String) -> String? {
        guard code.count == 5, let system = ["P", "C", "B", "U"].firstIndex(of: String(code.prefix(1))),
              let digit = Int(code.dropFirst().prefix(1), radix: 16), digit < 4 else { return nil }
        let first = String(format: "%X", system << 2 | digit)
        let pair = first + code.suffix(3)
        return "\(pair.prefix(2)) \(pair.suffix(2))"
    }

    private func readiness(_ command: String, prefix: UInt8, catalog: LiveCatalog, compression: Bool?) -> Part<Readiness> {
        guard let reply = replies[command] else { return .notAsked }
        guard let text = reply.text else { return .unreadable }
        switch OBDReply.parse(text, expecting: [0x41, prefix], request: command) {
        case .notSupported: return .notSupported
        case .unreadable: return .unreadable
        case .messages(let messages):
            // Several modules may answer; the engine's is the one with checks to report.
            let all = messages.compactMap { Readiness(Array($0.dropFirst(2)), layout: catalog.readiness, compression: compression) }
            return all.max { $0.monitors.count < $1.monitors.count }.map { .read($0) } ?? .unreadable
        }
    }

    // MARK: Tests

    private mutating func readTests(_ catalog: LiveCatalog) {
        missingTests = []
        testsUseOlderFormat = isCAN == false
        if testsUseOlderFormat { tests = .notSupported; return }
        switch supportedIDs(mode: 6) {
        case .notAsked: tests = .notAsked
        case .notSupported: tests = .notSupported
        case .unreadable: tests = .unreadable
        case .read(let ids):
            var out: [Test] = []
            for id in ids.sorted() {
                guard let byte = UInt8(id, radix: 16) else { continue }
                guard let reply = replies["06" + id]?.text,
                      case .messages(let messages) = OBDReply.parse(reply, expecting: [0x46, byte], request: "06" + id) else {
                    if replies["06" + id] != nil { missingTests.append(id) }
                    continue
                }
                for message in messages {
                    let body = Array(message.dropFirst())
                    guard body.count % 9 == 0 else { missingTests.append(id); continue }
                    for start in stride(from: 0, to: body.count, by: 9) {
                        let record = body[start..<start + 9]
                        guard let result = Mode06Result(record, standard: catalog.standard) else { continue }
                        out.append(Test(id: out.count, result: result,
                                        raw: record.map { String(format: "%02X", $0) }.joined(separator: " "),
                                        title: Self.title(result)))
                    }
                }
            }
            tests = out.isEmpty && !ids.isEmpty ? (missingTests.isEmpty ? .notAsked : .unreadable) : .read(out)
        }
    }

    /// "Misfire Cylinder 2 Data" as a reader says it: "Misfire, cylinder 2".
    static func title(_ result: Mode06Result) -> String {
        guard let name = result.name else { return "Monitor \(result.mid)" }
        var text = name.replacingOccurrences(of: " Monitor", with: "").replacingOccurrences(of: " Data", with: "")
        if text.hasSuffix(")"), let open = text.range(of: " (") {
            text = text[..<open.lowerBound] + ", " + text[open.upperBound...].dropLast()
        }
        for word in ["Bank", "Cylinder", "General"] {
            text = text.replacingOccurrences(of: " \(word)", with: ", \(word.lowercased())")
        }
        for word in ["Sensor", "Flow", "System"] { text = text.replacingOccurrences(of: " \(word)", with: " \(word.lowercased())") }
        return text
    }

    // MARK: Freeze frame

    private mutating func readFreeze(_ catalog: LiveCatalog) {
        guard let reply = replies["020200"] else { freeze = .notAsked; return }
        guard let text = reply.text else { freeze = .unreadable; return }
        switch OBDReply.parse(text, expecting: [0x42, 0x02], request: "020200") {
        case .notSupported: freeze = .notSupported
        case .unreadable: freeze = .unreadable
        case .messages(let messages):
            let usable = messages.filter { $0.count >= 5 }
            guard !usable.isEmpty else { freeze = .unreadable; return }
            guard let message = usable.first(where: { ($0[3], $0[4]) != (0, 0) }),
                  let code = DTCResponse.decode(String(format: "%02X%02X", message[3], message[4])) else {
                freeze = .read(nil)
                return
            }
            let ids = supportedIDs(mode: 2).value ?? Set(replies.keys.filter { $0.hasPrefix("02") && $0.count == 6 }
                .map { String($0.dropFirst(2).prefix(2)) }).subtracting(Self.markers).subtracting(["00"])
            let items = catalog.definitions(for: ids).map { definition in
                Frame.Item(definition: definition, value: value(of: definition.pid, catalog))
            }
            freeze = .read(Frame(code: code, items: items))
        }
    }

    private func value(of pid: String, _ catalog: LiveCatalog) -> LiveCatalog.Value? {
        guard let byte = UInt8(pid, radix: 16), let text = replies["02\(pid)00"]?.text,
              case .messages(let messages) = OBDReply.parse(text, expecting: [0x42, byte], request: "02\(pid)00"),
              let data = messages.map({ Array($0.dropFirst(3)) }).first(where: { !$0.isEmpty }) else { return nil }
        return catalog.decode(pid, data)
    }

    // MARK: A live reading

    static func liveData(_ reply: String?, pid: String) -> OBDReply {
        guard let reply, let byte = UInt8(pid, radix: 16) else { return .unreadable }
        guard case .messages(let messages) = OBDReply.parse(reply, expecting: [0x41, byte], request: "01" + pid) else {
            return OBDReply.parse(reply, expecting: [0x41, byte], request: "01" + pid)
        }
        let data = messages.map { Array($0.dropFirst(2)) }.filter { !$0.isEmpty }
        return data.isEmpty ? .unreadable : .messages(data)
    }
}
