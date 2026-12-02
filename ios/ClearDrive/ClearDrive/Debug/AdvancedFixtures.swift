//
//  AdvancedFixtures.swift
//  ClearDrive
//
//  DEBUG only. Launch with `-advancedFixture live|codes|tests|freeze|raw|stored|empty|older|lost`
//  (also slow, unsupported and clear) to open the Advanced pages on a stand-in adapter that
//  answers from a list. Everything in it is synthetic and the pages say so.
//  `-advancedPins 06,0C,04` charts those; `-resultsHitches YES` adds the frame counter;
//  `-advancedInSheet YES` presents the pages as the app does.
//

#if DEBUG
import SwiftUI

/// Answers commands from a list, one at a time, as an adapter does. Nothing leaves the phone.
@MainActor
final class ReplayLink: SyntheticLink {
    var isReady = true
    var isScanning = false
    let traffic = TrafficLog()
    var isAdvancedReading = false
    var delay = 0.07
    var replies: [String: String]
    /// Values that move, by request.
    var moving: [String: (Double) -> [UInt8]] = [:]
    /// Everything that reached the wire.
    private(set) var sent: [String] = []
    /// Everything asked for, permitted or not.
    private(set) var asked: [String] = []
    private(set) var inFlight = 0
    private(set) var mostInFlight = 0
    var onSend: (String) -> Void = { _ in }
    private let began = Date()

    init(_ replies: [String: String] = [:]) { self.replies = replies }

    nonisolated deinit {}

    func advancedRequest(_ command: String, timeout: TimeInterval) async -> String? {
        asked.append(command)
        guard PermittedRequest.allows(command), isReady else { return nil }
        sent.append(command)
        onSend(command)
        inFlight += 1
        mostInFlight = max(mostInFlight, inFlight)
        defer { inFlight -= 1 }
        let start = Date()
        if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
        guard isReady else { traffic.record(command, reply: nil, seconds: Date().timeIntervalSince(start)); return nil }
        var reply = replies[command] ?? "NO DATA\r\r>"
        if let move = moving[command] {
            let bytes = move(Date().timeIntervalSince(began))
            reply = "41" + command.dropFirst(2) + bytes.map { String(format: "%02X", $0) }.joined() + "\r\r>"
        }
        traffic.record(command, reply: reply, seconds: Date().timeIntervalSince(start))
        return reply
    }
}

@MainActor
enum AdvancedFixture: String {
    case live, codes, tests, freeze, raw, stored, empty, older, lost, slow, unsupported, clear

    static var requested: AdvancedFixture? {
        UserDefaults.standard.string(forKey: "advancedFixture").flatMap(AdvancedFixture.init)
    }

    static let vin = "1FTFX1FIXTURE4821"

    private static func hex(_ text: String) -> String { text.utf8.map { String(format: "%02X", $0) }.joined() }

    private static var vinReply: String {
        let all = "490201" + hex(vin)
        let first = all.prefix(12), second = all.dropFirst(12).prefix(14), third = all.dropFirst(26)
        return "014\r0:\(first)\r1:\(second)\r2:\(third)\r\r>"
    }

    /// A supported-list reply for `ids`, with the bit that says another block follows.
    static func block(_ mode: UInt8, _ block: UInt8, _ ids: [UInt8], more: Bool) -> String {
        var bits: UInt32 = 0
        for id in ids where id > block && id <= block &+ 0x20 { bits |= 1 << (31 - UInt32(id - block - 1)) }
        if more { bits |= 1 }
        return String(format: "%02X%02X", mode + 0x40, block) + (mode == 2 ? "00" : "") + String(format: "%08X", bits) + "\r\r>"
    }

    static let supported: [UInt8] = [0x01, 0x03, 0x04, 0x05, 0x06, 0x07, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x11, 0x13, 0x15, 0x1C, 0x1F,
                                     0x21, 0x2E, 0x2F, 0x30, 0x31, 0x33, 0x34, 0x3C, 0x41, 0x42, 0x43, 0x44, 0x45, 0x46, 0x49, 0x4C, 0x5C]

    /// A CAN car with two stored codes, one pending, and nine tests.
    static func modern() -> ReplayLink {
        let link = ReplayLink([
            "ATZ": "ELM327 v1.5\r\r>", "ATDPN": "A6\r\r>", "0902": vinReply,
            "0100": block(1, 0x00, supported, more: true), "0120": block(1, 0x20, supported, more: true),
            "0140": block(1, 0x40, supported, more: false),
            "03": "430204200300\r\r>", "07": "47010171\r\r>", "0A": "4A00\r\r>",
            "0101": "410182076521\r\r>", "0141": "414100076525\r\r>",
            "0103": "41030200\r\r>", "0105": "410581\r\r>", "010F": "410F49\r\r>", "0113": "411303\r\r>", "011C": "411C01\r\r>",
            "0121": "41210042\r\r>", "012E": "412E2A\r\r>", "012F": "412F86\r\r>", "0130": "413012\r\r>", "0131": "413101C2\r\r>",
            "0133": "413365\r\r>", "013C": "413C1564\r\r>", "0143": "41430030\r\r>", "0144": "41448000\r\r>",
            "0145": "414511\r\r>", "0146": "41463F\r\r>", "0149": "414926\r\r>", "014C": "414C21\r\r>", "015C": "415C86\r\r>",
            "0600": "460040000001\r\r>", "0620": "462080000021\r\r>", "0640": "464000000001\r\r>", "0660": "466000000001\r\r>",
            "0680": "468080000001\r\r>", "06A0": "46A070000000\r\r>",
            "0602": "00A\r0:46020B0B01A4\r1:000002EE\r\r>",
            "0621": "00A\r0:462180030086\r1:0000004B\r\r>",
            "063B": "00A\r0:463B8C01\r1:000000000000\r\r>",
            "0681": "00A\r0:468181030005\r1:00000078\r\r>",
            "06A2": "00A\r0:46A20B01000C\r1:00000064\r\r>",
            "06A3": "00A\r0:46A30B0100BB\r1:00000064\r\r>",
            "06A4": "013\r0:46A40B010003\r1:00000064A40C01\r2:00010000006400\r\r>",
            "020200": "4202000420\r\r>",
            "020000": block(2, 0x00, [0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x0C, 0x0D, 0x0F, 0x10, 0x11], more: false),
            "020300": "42030002\r\r>", "020400": "420400B8\r\r>", "020500": "4205007F\r\r>", "020600": "42060083\r\r>",
            "020700": "42070086\r\r>", "020C00": "420C0019A0\r\r>", "020D00": "420D0040\r\r>", "020F00": "420F0048\r\r>",
            "021000": "4210000522\r\r>"
        ])
        // Monitor 0x3C is listed and does not answer usefully.
        link.replies["0620"] = "462080000031\r\r>"
        link.replies["063C"] = "00A\r0:463C8C010000\r\r>"
        func wave(_ base: Double, _ swing: Double, _ speed: Double, _ noise: Double) -> (Double) -> Double {
            { t in base + swing * sin(t * speed) + noise * sin(t * 7.3 + base) * cos(t * 3.1) }
        }
        func one(_ value: @escaping (Double) -> Double) -> (Double) -> [UInt8] { { [UInt8(min(max(value($0), 0), 255).rounded())] } }
        func two(_ value: @escaping (Double) -> Double) -> (Double) -> [UInt8] {
            { let v = UInt16(min(max(value($0), 0), 65535).rounded()); return [UInt8(v >> 8), UInt8(v & 255)] }
        }
        link.moving = [
            "010C": two(wave(3010, 120, 0.7, 60)), "0104": one(wave(47, 5, 0.6, 3)), "010D": one { _ in 0 },
            "0106": one(wave(133, 4, 0.9, 3.5)), "0107": one(wave(131, 0.6, 0.07, 0.4)), "010E": one(wave(153, 5, 0.8, 3)),
            "0110": two(wave(310, 26, 0.7, 18)), "010B": one(wave(34, 3, 0.6, 1)), "0111": one(wave(38, 2, 0.5, 1)),
            "0115": { t in [UInt8(min(max(90 + 70 * sin(t * 2.2), 0), 255)), 0xFF] },
            "0134": { t in let v = UInt16(32768 + 900 * sin(t * 1.4)); return [UInt8(v >> 8), UInt8(v & 255), 0x80, 0x00] },
            "0142": two(wave(14120, 40, 0.3, 25)), "011F": two { t in 412 + t }
        ]
        return link
    }

    /// A 1999 car: no CAN, no permanent codes, few readings.
    static func old() -> ReplayLink {
        let link = ReplayLink([
            "ATDPN": "A3\r\r>", "0100": "BUS INIT: ...OK\r41001E3F8010\r\r>",
            "03": "43017100000000\r\r>", "07": "47000000000000\r\r>", "0101": "410181076500\r\r>",
            "0104": "410440\r\r>", "0105": "41057B\r\r>", "0106": "410683\r\r>", "0107": "410786\r\r>", "010C": "410C0B40\r\r>",
            "010D": "410D00\r\r>", "010E": "410E90\r\r>", "010F": "410F48\r\r>", "0110": "41100118\r\r>", "0111": "411126\r\r>",
            "020200": "4202000171\r\r>", "020000": block(2, 0, [0x02, 0x04, 0x05, 0x0C], more: false),
            "020400": "42040050\r\r>", "020500": "4205007B\r\r>", "020C00": "420C001900\r\r>"
        ])
        link.delay = 0.32
        return link
    }

    static var scan: ScanResult { scan(vin: vin) }

    static func scan(vin: String?) -> ScanResult {
        var result = ScanResult(vehicle: VehicleInfo(vin: vin, year: "2014", make: "Chevrolet", model: "Silverado 1500 LT"),
                                codes: ["P0420", "P0300", "P0171"].map { DTCCode(code: $0, description: "", severity: nil) },
                                safetyRating: .caution, timestamp: Date().addingTimeInterval(-600))
        result.codeDefinitions = [
            CodeDefinition(code: "P0420", description: "Catalyst System Efficiency Below Threshold (Bank 1)", tier: "standardized_unverified", source: "SAE J2012", caveat: nil),
            CodeDefinition(code: "P0300", description: "Random/Multiple Cylinder Misfire Detected", tier: "standardized_unverified", source: "SAE J2012", caveat: nil),
            CodeDefinition(code: "P0171", description: "System Too Lean (Bank 1)", tier: "standardized_unverified", source: "SAE J2012", caveat: nil)
        ]
        result.rpm = 752; result.speed = 0; result.coolantTemp = 192
        result.isSynthetic = true
        return result
    }

    /// The modern car's traffic as a scan would have kept it.
    static var keptTraffic: StoredTraffic {
        let link = modern()
        let order = ["03", "07", "ATDPN", "0100", "0120", "0140", "010C", "010D", "0105", "0104", "0106", "0107", "010F", "0110", "0142", "0A",
                     "0101", "0141", "0111", "012F", "0103", "020200", "020000", "020300", "020400", "020500", "020600", "020700", "020C00",
                     "020D00", "0600", "0620", "0640", "0660", "0680", "06A0", "0602", "0621", "063B", "063C", "0681", "06A2", "06A3", "06A4"]
        let start = Date().addingTimeInterval(-640)
        let entries = order.enumerated().map { index, command -> TrafficEntry in
            var reply = link.replies[command] ?? "NO DATA\r\r>"
            if let move = link.moving[command] { reply = "41" + command.dropFirst(2) + move(3).map { String(format: "%02X", $0) }.joined() + "\r\r>" }
            return TrafficEntry(id: index, time: start.addingTimeInterval(Double(index) * 0.09), command: command, reply: reply, milliseconds: 84)
        }
        return StoredTraffic(date: start, adapter: "ELM327 v1.5", entries: entries)
    }

    func makeSession() -> (session: AdvancedSession, link: ReplayLink?) {
        let catalog = LiveCatalog.shared!
        var link: ReplayLink?
        var scan: ScanResult? = Self.scan
        var kept: StoredTraffic?
        switch self {
        case .live, .codes, .tests, .freeze, .raw, .lost, .clear: link = Self.modern()
        case .slow: link = Self.modern(); link?.delay = 0.62
        case .older: link = Self.old(); scan = nil
        case .unsupported: link = ReplayLink(["ATDPN": "A6\r\r>"]); scan = nil
        case .empty: scan = nil
        case .stored: kept = Self.keptTraffic
        }
        link?.traffic.record("ATZ", reply: "ELM327 v1.5\r\r>", seconds: 0.8)
        let session = AdvancedSession(link: link, scan: scan, kept: kept, catalog: catalog)
        switch self {
        case .codes: session.page = .codes
        case .tests: session.page = .tests
        case .freeze: session.page = .freeze
        case .raw: session.page = .raw
        default: break
        }
        if self == .live || self == .lost {
            session.onReadings = { [weak session, weak link] in
                guard let session, let link else { return }
                // Each trace has a past, so a picture is not of an empty chart.
                let now = session.now
                for reading in session.readings {
                    guard let move = link.moving["01" + reading.id] else { continue }
                    let step = ["06", "0C", "04"].contains(reading.id) ? 0.25 : 1.1
                    session.prefill(reading.id, stride(from: -640.0, to: -0.3, by: step).compactMap { offset in
                        guard case .number(let value) = session.catalog.decode(reading.id, move(offset)) else { return nil }
                        return (now + offset, value)
                    })
                }
            }
        }
        return (session, link)
    }
}

struct AdvancedFixtureRoot: View {
    let fixture: AdvancedFixture
    @State private var session: AdvancedSession
    @State private var link: ReplayLink?
    @State private var isShown = true
    @State private var measure = ""

    init(fixture: AdvancedFixture) {
        self.fixture = fixture
        let made = fixture.makeSession()
        _session = State(initialValue: made.session)
        _link = State(initialValue: made.link)
    }

    var body: some View {
        Group {
            if fixture == .clear {
                ClearCodesFlow(session: session, isScanFromThisSession: true).graphite().task { await session.run() }
            } else if UserDefaults.standard.bool(forKey: "advancedInSheet") {
                Palette.page.fullScreenCover(isPresented: $isShown) { AdvancedPages(session: session) }
            } else {
                AdvancedPages(session: session)
            }
        }
        .task { await prepare() }
        .overlay(alignment: .bottomLeading) {
            if UserDefaults.standard.bool(forKey: "resultsHitches") {
                HStack(spacing: 0) {
                    HitchMark()
                    Button { measure = TraceMeasure.clock?.measured ?? "none"; TraceMeasure.clock?.resetMeasure() } label: {
                        Color.black.opacity(0.01).frame(width: 44, height: 44)
                    }
                    .accessibilityIdentifier("trace.mark")
                    .accessibilityLabel(measure.isEmpty ? "none" : measure)
                }
            }
        }
    }

    private func prepare() async {
        if fixture == .live || fixture == .lost {
            for _ in 0..<200 where session.readings.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
            if let pins = UserDefaults.standard.string(forKey: "advancedPins")?.components(separatedBy: ",") {
                session.pinOnly(pins[0])
                for pid in pins.dropFirst() { session.togglePin(pid) }
            }
        }
        if fixture == .lost {
            try? await Task.sleep(for: .seconds(4))
            link?.isReady = false
        }
    }
}
#endif
