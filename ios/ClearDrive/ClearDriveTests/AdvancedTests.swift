//
//  AdvancedTests.swift
//  ClearDriveTests
//
//  The Advanced pages on a stand-in adapter. Its replies are written to the standard's layout;
//  they are not recordings of a car.
//

import SwiftUI
import XCTest
@testable import ClearDrive

@MainActor
private final class Hands {
    var time = 1000.0
}

@MainActor
final class AdvancedTests: XCTestCase {
    private func session(_ link: ReplayLink?, scan: ScanResult? = nil, kept: StoredTraffic? = nil) -> (AdvancedSession, Hands) {
        let hands = Hands()
        link?.delay = 0
        // Every command takes a tenth of a second on this clock.
        link?.onSend = { [weak hands] _ in hands?.time += 0.1 }
        return (AdvancedSession(link: link, scan: scan, kept: kept, catalog: .shared!, clock: { hands.time },
                                date: { Date(timeIntervalSince1970: hands.time) }), hands)
    }

    private func run(_ session: AdvancedSession, _ hands: Hands, steps: Int) async {
        for _ in 0..<steps {
            let wait = await session.step()
            hands.time += wait
        }
    }

    private func finishPage(_ session: AdvancedSession, _ hands: Hands, _ page: AdvancedSession.Page) async {
        session.page = page
        await run(session, hands, steps: 4)
    }

    // MARK: What is sent

    /// Every command of every page, on every kind of car, against the permitted list.
    func testEveryCommandSentIsPermitted() async {
        let cars: [ReplayLink] = [AdvancedFixture.modern(), AdvancedFixture.old(), ReplayLink(), ReplayLink(["ATDPN": "?\r\r>", "0100": "41\r\r>"])]
        for link in cars {
            let (session, hands) = session(link, scan: AdvancedFixture.scan)
            session.chosen = .live
            await run(session, hands, steps: 60)
            for page in AdvancedSession.Page.allCases { await finishPage(session, hands, page); session.refresh(page); await run(session, hands, steps: 4) }
            await finishPage(session, hands, .live)
            XCTAssertFalse(link.sent.isEmpty)
            XCTAssertEqual(link.asked, link.sent, "nothing was even asked that is not permitted")
            for command in link.sent {
                let isRead = ["01", "02", "03", "06", "07", "09", "0A"].contains(String(command.prefix(2))) && command.allSatisfy(\.isHexDigit)
                XCTAssertTrue(isRead || command == "ATDPN", command)
                XCTAssertTrue(PermittedRequest.allows(command), command)
            }
            XCTAssertEqual(link.mostInFlight, 1)
        }
    }

    func testPermittedListRefusesEverythingElse() {
        for mode in 0...255 {
            let hex = String(format: "%02X", mode)
            let isRead = ["01", "02", "03", "06", "07", "09", "0A"].contains(hex)
            for tail in ["", "0", "00", "0000", "000000", "FF00"] where !isRead {
                XCTAssertFalse(PermittedRequest.allows(hex + tail), hex + tail)
            }
        }
        for command in ["", "ATZ", "ATSH7E0", "atdpn", "03\r04", "0300", "01", "010", "01 0C", "0l0C", "020C", "07FF", "0902\r", "٠١٠٢"] {
            XCTAssertFalse(PermittedRequest.allows(command), command)
        }
        XCTAssertFalse(PermittedRequest.allowsWhilePolling("03"))
    }

    /// The adapter itself refuses too, without a connection and whatever is asked.
    func testTheManagerRefusesWhatIsNotARead() async {
        let manager = OBDManager()
        for command in ["04", "010C", "ATZ"] {
            let reply = await manager.advancedRequest(command, timeout: 0.1)
            XCTAssertNil(reply)
        }
        XCTAssertTrue(manager.traffic.entries.isEmpty)
    }

    // MARK: Polling

    func testOnlySupportedReadingsArePolled() async {
        let link = AdvancedFixture.modern()
        let (session, hands) = session(link)
        await run(session, hands, steps: 400)
        let polled = Set(link.sent.filter { $0.count == 4 && $0.hasPrefix("01") }.map { String($0.suffix(2)) }).subtracting(["00", "20", "40"])
        let listed = Set(AdvancedFixture.supported.map { String(format: "%02X", $0) })
        XCTAssertTrue(polled.isSubset(of: listed), "\(polled.subtracting(listed))")
        XCTAssertEqual(polled, listed.subtracting(LiveCatalog.elsewhere))
        XCTAssertEqual(session.readings.count, polled.count)
        XCTAssertFalse(link.sent.contains("0160"))
        XCTAssertTrue(session.readings.allSatisfy { $0.value != nil })
    }

    func testPinnedReadingsComeMoreOften() async {
        let link = AdvancedFixture.modern()
        let (session, hands) = session(link)
        await run(session, hands, steps: 300)
        XCTAssertEqual(session.pins, ["06"])
        let pinned = link.sent.filter { $0 == "0106" }.count, slow = link.sent.filter { $0 == "012F" }.count
        XCTAssertGreaterThan(pinned, slow * 8)
        XCTAssertGreaterThan(slow, 0)
    }

    /// While the rest are read for the first time, the chart keeps moving.
    func testChartedReadingsAreNotLeftStandingAtTheStart() async {
        let link = AdvancedFixture.modern()
        let (session, hands) = session(link)
        await run(session, hands, steps: 40)
        let polls = link.sent.filter { $0.hasPrefix("01") && !["0100", "0120", "0140"].contains($0) }
        let gaps = zip(polls.indices.filter { polls[$0] == "0106" }, polls.indices.filter { polls[$0] == "0106" }.dropFirst()).map { $1 - $0 }
        XCTAssertFalse(gaps.isEmpty)
        XCTAssertLessThanOrEqual(gaps.max() ?? 0, 4)
    }

    func testPollingStops() async {
        let link = AdvancedFixture.modern()
        let (session, hands) = session(link)
        await run(session, hands, steps: 40)
        XCTAssertTrue(link.isAdvancedReading)
        func sentWhile(_ change: () -> Void, undo: () -> Void) async -> Int {
            change()
            let before = link.sent.count
            await run(session, hands, steps: 10)
            let sent = link.sent.count - before
            undo()
            return sent
        }
        let background = await sentWhile({ session.isInFront = false }, undo: { session.isInFront = true })
        let scan = await sentWhile({ link.isScanning = true }, undo: { link.isScanning = false })
        let host = await sentWhile({ session.isHostScanning = true }, undo: { session.isHostScanning = false })
        XCTAssertEqual([background, scan, host], [0, 0, 0])
        XCTAssertFalse(link.isAdvancedReading)
        // Away from the live page nothing is polled once that page has been read.
        await finishPage(session, hands, .codes)
        let before = link.sent.count
        await run(session, hands, steps: 10)
        XCTAssertEqual(link.sent.count, before)
    }

    func testLeavingEndsTheRun() async {
        let link = AdvancedFixture.modern()
        let (session, _) = session(link)
        link.delay = 0.005
        let task = Task { await session.run() }
        try? await Task.sleep(for: .milliseconds(300))
        task.cancel()
        await task.value
        let count = link.sent.count
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertGreaterThan(count, 3)
        XCTAssertEqual(link.sent.count, count)
        XCTAssertFalse(link.isAdvancedReading)
    }

    /// A page opened partway through is stopped partway and finished later.
    func testAScanStartingMidReadStopsIt() async {
        let link = AdvancedFixture.modern()
        let (session, hands) = session(link)
        await run(session, hands, steps: 2)
        link.onSend = { command in hands.time += 0.1; if command == "0621" { link.isScanning = true } }
        session.page = .tests
        await run(session, hands, steps: 4)
        XCTAssertEqual(link.sent.last, "0621")
        link.isScanning = false
        link.onSend = { _ in hands.time += 0.1 }
        await run(session, hands, steps: 3)
        XCTAssertNotNil(session.report.tests.value)
        XCTAssertTrue(link.sent.contains("06A4"))
    }

    func testOldReadingsAreMarked() async {
        let link = AdvancedFixture.modern()
        let (session, hands) = session(link)
        await run(session, hands, steps: 200)
        XCTAssertEqual(session.reading("0C")?.freshness, .fresh)
        link.isReady = false
        hands.time += 20
        await run(session, hands, steps: 2)
        guard case .lost = session.status else { return XCTFail("\(session.status)") }
        guard case .stale(let age)? = session.reading("0C")?.freshness else { return XCTFail() }
        XCTAssertGreaterThanOrEqual(age, 19)
        XCTAssertNotNil(session.reading("0C")?.value, "the last value stays, marked old")
        XCTAssertFalse(session.isStreaming)
        // It comes back by itself.
        link.isReady = true
        await run(session, hands, steps: 120)
        XCTAssertEqual(session.status, .ready)
        XCTAssertEqual(session.reading("0C")?.freshness, .fresh)
    }

    func testAReadingTheCarDoesNotAnswerIsSaid() async {
        let link = AdvancedFixture.modern()
        link.replies["012F"] = "NO DATA\r\r>"
        link.replies["0105"] = "41057\r\r>"
        let (session, hands) = session(link)
        await run(session, hands, steps: 600)
        for pid in ["2F", "05"] {
            XCTAssertNil(session.reading(pid)?.value)
            XCTAssertEqual(session.reading(pid)?.freshness, .noAnswer)
            XCTAssertTrue(session.reading(pid)!.trace.isEmpty)
        }
    }

    func testNoSupportedListMeansNothingIsPolled() async {
        let link = ReplayLink(["ATDPN": "A6\r\r>"])
        let (session, hands) = session(link)
        await run(session, hands, steps: 30)
        XCTAssertEqual(session.status, .unsupported)
        XCTAssertEqual(link.sent, ["ATDPN", "0100"])
    }

    func testSlowCarIsSaid() async {
        let link = AdvancedFixture.modern()
        let (session, hands) = session(link)
        link.onSend = { _ in hands.time += 0.7 }
        await run(session, hands, steps: 60)
        XCTAssertTrue(session.isSlow)
        XCTAssertEqual(session.rate ?? 0, 1.43, accuracy: 0.3)
    }

    func testPinsAreThreeAtMostAndNeverNone() async {
        let (session, hands) = session(AdvancedFixture.modern())
        await run(session, hands, steps: 5)
        XCTAssertEqual(session.togglePin("06"), .kept)
        XCTAssertEqual(session.togglePin("0C"), .added)
        XCTAssertEqual(session.togglePin("04"), .added)
        XCTAssertEqual(session.togglePin("10"), .replaced)
        XCTAssertEqual(session.pins, ["0C", "04", "10"])
        XCTAssertEqual(session.schedule.pins, session.pins)
        XCTAssertEqual(session.togglePin("04"), .removed)
    }

    // MARK: Pages

    func testCodesAndReadiness() async {
        let (session, hands) = session(AdvancedFixture.modern())
        await run(session, hands, steps: 2)
        await finishPage(session, hands, .codes)
        XCTAssertEqual(session.report.stored.value, ["P0420", "P0300"])
        XCTAssertEqual(session.report.pending.value, ["P0171"])
        XCTAssertEqual(session.report.permanent.value, [])
        let readiness = session.report.readiness.value!
        XCTAssertEqual(readiness.lamp, true)
        XCTAssertEqual(readiness.codeCount, 2)
        XCTAssertFalse(readiness.isCompression)
        XCTAssertEqual(readiness.monitors.map(\.key), ["misfire", "fuel", "components", "catalyst", "evap", "oxygen_sensor", "oxygen_sensor_heater"])
        XCTAssertEqual(readiness.monitors.filter { !$0.isReady }.map(\.key), ["catalyst", "oxygen_sensor"])
        XCTAssertNotNil(session.report.thisDrive.value)
    }

    /// No reply, a garbled one or a refusal is never shown as no codes.
    func testUnreadableCodesAreNotNoCodes() async {
        for reply in [nil, "NO DATA\r\r>", "7F0311\r\r>", "4302\r\r>", "CAN ERROR\r\r>"] as [String?] {
            let link = AdvancedFixture.modern()
            link.replies["03"] = reply ?? "\r\r>"
            let (session, hands) = session(link)
            await run(session, hands, steps: 2)
            await finishPage(session, hands, .codes)
            XCTAssertNil(session.report.stored.value, reply ?? "nil")
            XCTAssertTrue(session.report.stored.isUnreadable)
            XCTAssertFalse(AdvancedExport(session: session, units: LiveUnits(metric: true)).report().contains("Stored codes\nNone"))
        }
    }

    func testReadinessLayoutIsTheFilesAndCompressionDiffers() {
        let layout = LiveCatalog.shared!.readiness
        XCTAssertFalse(layout.source.isEmpty)
        let spark = Readiness([0x82, 0x07, 0x65, 0x21], layout: layout)!
        let diesel = Readiness([0x00, 0x0F, 0xEB, 0x02], layout: layout)!
        XCTAssertEqual(spark.ready, 5)
        XCTAssertTrue(diesel.isCompression)
        XCTAssertEqual(diesel.monitors.map(\.key), ["misfire", "fuel", "components", "nmhc_catalyst", "nox_scr", "boost", "exhaust_gas_sensor", "pm_filter", "egr_vvt"])
        XCTAssertEqual(diesel.monitors.first { !$0.isReady }?.key, "nox_scr")
        XCTAssertNil(Readiness([0x82, 0x07], layout: layout))
    }

    func testTestsAgainstTheCarsOwnLimits() async {
        let (session, hands) = session(AdvancedFixture.modern())
        await run(session, hands, steps: 2)
        await finishPage(session, hands, .tests)
        let tests = session.report.tests.value!
        func outcome(_ mid: String, _ tid: String) -> CarReport.Test.Outcome? { tests.first { $0.result.mid == mid && $0.result.tid == tid }?.outcome }
        XCTAssertEqual(outcome("0x21", "0x80"), .failed)
        XCTAssertEqual(outcome("0x02", "0x0B"), .passed)
        XCTAssertEqual(outcome("0x3B", "0x8C"), .notRun)
        XCTAssertEqual(outcome("0xA3", "0x0B"), .failed)
        XCTAssertEqual(outcome("0xA2", "0x0B"), .passed)
        XCTAssertEqual(tests.filter { $0.result.mid == "0xA4" }.count, 2)
        XCTAssertEqual(session.report.missingTests, ["3C"])
        XCTAssertEqual(tests.first { $0.result.mid == "0x21" }?.title, "Catalyst, bank 1")
        let units = LiveUnits(metric: true)
        XCTAssertEqual(AdvancedExport.detail(tests.first { $0.result.mid == "0x21" }!, units: units), "Measured 1.34 counts, limit 0.75 counts")
        XCTAssertEqual(AdvancedExport.detail(tests.first { $0.result.mid == "0x3B" }!, units: units), "Not run since codes were cleared")
    }

    func testLimitScaleKeepsTheOrderOfValueAndLimits() {
        func layout(_ bytes: [UInt8]) -> LimitLayout { LimitLayout(Mode06Result(bytes[...], standard: .shared!)!) }
        let over = layout([0x21, 0x80, 0x03, 0x00, 0x86, 0x00, 0x00, 0x00, 0x4B])
        XCTAssertGreaterThan(over.value!, over.high!)
        XCTAssertLessThan(over.value!, 1)
        let under = layout([0xA2, 0x0B, 0x01, 0x00, 0x0C, 0x00, 0x00, 0x00, 0x64])
        XCTAssertEqual(under.high!, 0.8, accuracy: 0.001)
        XCTAssertLessThan(under.value!, under.high!)
        let floor = layout([0x21, 0x80, 0x03, 0x00, 0x32, 0x00, 0x4B, 0xFF, 0xFF])
        XCTAssertLessThan(floor.value!, floor.low!)
        XCTAssertNil(floor.high)
        let negative = layout([0x07, 0x01, 0x84, 0xFF, 0x00, 0xFE, 0x00, 0x02, 0x00])
        XCTAssertTrue(negative.low! < negative.value! && negative.value! < negative.high!)
        XCTAssertNil(layout([0x3B, 0x8C, 0x01, 0, 0, 0, 0, 0, 0]).value)
    }

    func testFreezeFrame() async {
        let (session, hands) = session(AdvancedFixture.modern())
        await run(session, hands, steps: 2)
        await finishPage(session, hands, .freeze)
        let frame = session.report.freeze.value!!
        XCTAssertEqual(frame.code, "P0420")
        XCTAssertEqual(frame.items.first { $0.definition.pid == "0C" }?.value, .number(1640))
        XCTAssertEqual(frame.items.first { $0.definition.pid == "03" }?.value, .text("Closed loop"))
        // Listed and not answered.
        XCTAssertNil(frame.items.first { $0.definition.pid == "11" }?.value)
        let link = AdvancedFixture.modern()
        link.replies["020200"] = "4202000000\r\r>"
        let (other, otherHands) = self.session(link)
        await run(other, otherHands, steps: 2)
        await finishPage(other, otherHands, .freeze)
        guard case .read(nil) = other.report.freeze else { return XCTFail() }
        XCTAssertFalse(link.sent.contains("020000"), "nothing more is asked when there is no frame")
    }

    func testOlderCar() async {
        let link = AdvancedFixture.old()
        let (session, hands) = session(link)
        await run(session, hands, steps: 60)
        for page in AdvancedSession.Page.allCases { await finishPage(session, hands, page) }
        XCTAssertEqual(session.report.protocolName, "ISO 9141-2")
        XCTAssertEqual(session.report.stored.value, ["P0171"])
        XCTAssertEqual(session.report.pending.value, [])
        guard case .notSupported = session.report.permanent else { return XCTFail() }
        guard case .notSupported = session.report.tests else { return XCTFail() }
        XCTAssertTrue(session.report.testsUseOlderFormat)
        XCTAssertFalse(link.sent.contains { $0.hasPrefix("06") })
        XCTAssertNil(session.vin)
    }

    func testCodeBytes() {
        for (code, bytes) in [("P0420", "04 20"), ("C1234", "52 34"), ("B2AAA", "AA AA"), ("U0100", "C1 00")] {
            XCTAssertEqual(CarReport.bytes(of: code), bytes)
            XCTAssertEqual(DTCResponse.decode(bytes.filter { $0 != " " }), code)
        }
        XCTAssertNil(CarReport.bytes(of: "X0420"))
    }

    // MARK: A stored scan

    func testStoredScan() async {
        let (session, hands) = session(nil, scan: AdvancedFixture.scan, kept: AdvancedFixture.keptTraffic)
        await run(session, hands, steps: 3)
        XCTAssertEqual(session.source, .stored)
        XCTAssertEqual(session.report.stored.value, ["P0420", "P0300"])
        XCTAssertNotNil(session.report.tests.value)
        XCTAssertNotNil(session.report.freeze.value ?? nil)
        XCTAssertEqual(session.report.readiness.value?.monitors.count, 7)
        XCTAssertTrue(session.readings.allSatisfy { $0.freshness == .recorded })
        XCTAssertFalse(session.isStreaming)
    }

    /// A scan from before traffic was kept: what its result says and nothing more.
    func testStoredScanWithoutTraffic() {
        let (session, _) = session(nil, scan: AdvancedFixture.scan)
        XCTAssertEqual(session.report.scanCodes, ["P0420", "P0300", "P0171"])
        guard case .notAsked = session.report.tests, case .notAsked = session.report.freeze, case .notAsked = session.report.readiness else { return XCTFail() }
        XCTAssertEqual(session.readings.map(\.id), ["0C", "0D", "05"])
        guard case .number(let c)? = session.reading("05")?.value else { return XCTFail() }
        XCTAssertEqual(LiveUnits(metric: false).text(c, session.reading("05")!.definition), "192°F")
    }

    /// Another car's readings never appear under this scan.
    func testAnotherCarIsNotMixedIn() async {
        let scan = AdvancedFixture.scan(vin: "WAUFIXTURE0000001")
        let link = AdvancedFixture.modern()
        let (session, hands) = session(link, scan: scan)
        await run(session, hands, steps: 60)
        XCTAssertTrue(session.isOtherCar)
        XCTAssertEqual(session.source, .stored)
        XCTAssertEqual(session.report.scanCodes?.count, 3)
        XCTAssertEqual(link.sent, ["ATDPN", "0100", "0120", "0140", "0902"])
        session.chosen = .live
        await run(session, hands, steps: 20)
        XCTAssertEqual(session.source, .live)
        XCTAssertFalse(AdvancedExport(session: session, units: LiveUnits(metric: true)).report().contains("Silverado"))
    }

    func testStoreKeepsAScansTrafficWithoutTheVIN() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let store = AdvancedStore(folder: folder)
        let log = TrafficLog()
        let link = AdvancedFixture.modern()
        for command in ["0902", "03", "010C", "03", "04", "ATZ"] { log.record(command, reply: link.replies[command] ?? "410C0BC0\r\r>", seconds: 0.1) }
        let entries = log.latest(since: .distantPast, shield: VINShield(vin: AdvancedFixture.vin))
        XCTAssertEqual(entries.map(\.command), ["010C", "03"])
        let id = UUID()
        try store.save(StoredTraffic(date: Date(), adapter: "ELM327 v1.5", entries: entries), for: id)
        XCTAssertEqual(store.load(id)?.entries.map(\.command), ["010C", "03"])
        XCTAssertNil(store.load(UUID()))
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: Sharing

    func testReportAndCSVLeaveTheVINOut() async {
        let link = AdvancedFixture.modern()
        link.traffic.record("ATZ", reply: "ELM327 v1.5\r\r>", seconds: 1)
        let (session, hands) = session(link, scan: AdvancedFixture.scan)
        await run(session, hands, steps: 80)
        for page in AdvancedSession.Page.allCases { await finishPage(session, hands, page) }
        // A late VIN reply taken for another command's.
        link.traffic.record("010C", reply: link.replies["0902"], seconds: 0.2)
        XCTAssertEqual(session.vin, AdvancedFixture.vin)
        var export = AdvancedExport(session: session, units: LiveUnits(metric: false))
        let bytes = AdvancedFixture.vin.utf8.map { String(format: "%02X", $0) }
        for text in [export.report(), export.csv()] {
            XCTAssertFalse(text.contains(AdvancedFixture.vin))
            let hex = text.filter(\.isHexDigit)
            for start in 0...(bytes.count - 4) { XCTAssertFalse(hex.contains(bytes[start..<start + 4].joined()), "VIN bytes at \(start)") }
            for start in 0...13 { XCTAssertFalse(text.contains(String(Array(AdvancedFixture.vin)[start..<start + 4])) && start < 3) }
            XCTAssertTrue(text.contains("SYNTHETIC"))
        }
        let report = export.report()
        for piece in ["P0420", "Industry standard code", "Catalyst, bank 1", "ISO 15765-4 CAN", "ELM327 v1.5", "5 of 7 ready", "VIN hidden", "Recorded with P0420", "Engine speed"] {
            XCTAssertTrue(report.contains(piece), piece)
        }
        export.includesVIN = true
        XCTAssertTrue(export.report().contains("VIN: \(AdvancedFixture.vin)"))
    }

    func testCSVRowsAreSamples() async {
        let (session, hands) = session(AdvancedFixture.modern())
        await run(session, hands, steps: 200)
        let lines = AdvancedExport(session: session, units: LiveUnits(metric: true)).csv().split(separator: "\n").map(String.init)
        XCTAssertTrue(lines[0].hasPrefix("#"))
        XCTAssertEqual(lines[1], "time,request,reading,value,unit")
        let trims = lines.filter { $0.contains(",0106,") }
        XCTAssertEqual(trims.count, session.reading("06")?.trace.samples.count)
        XCTAssertTrue(trims[0].contains("\"Short-term fuel trim, bank 1\""))
        XCTAssertTrue(lines.contains { $0.contains(",0105,") && $0.hasSuffix("89.0,°C") })
        XCTAssertTrue(lines.contains { $0.contains("Closed loop") })
    }

    func testMetricAndImperial() {
        let catalog = LiveCatalog.shared!
        let metric = LiveUnits(metric: true), imperial = LiveUnits(metric: false)
        XCTAssertEqual(metric.text(89, catalog.definition("05")!), "89°C")
        XCTAssertEqual(imperial.text(89, catalog.definition("05")!), "192°F")
        XCTAssertEqual(imperial.text(100, catalog.definition("0D")!), "62 mph")
        XCTAssertEqual(imperial.text(101, catalog.definition("33")!), "14.6 psi")
        XCTAssertEqual(metric.text(4.6875, catalog.definition("06")!), "+4.7 %")
        XCTAssertEqual(metric.text(-0.01, catalog.definition("06")!), "0.0 %")
    }

    // MARK: Traces

    func testTraceBufferIsBoundedAndOrdered() {
        let buffer = TraceBuffer(capacity: 100, span: 1000)
        for i in 0..<250 { buffer.append(Double(i), at: Double(i)) }
        XCTAssertEqual(buffer.samples.count, 100)
        XCTAssertEqual(buffer.samples.first?.value, 150)
        XCTAssertEqual(buffer.last?.value, 249)
        buffer.append(1, at: 10)
        buffer.append(.nan, at: 400)
        XCTAssertEqual(buffer.last?.time, 249)
        XCTAssertEqual(buffer.index(from: 200), 50)
    }

    func testTraceBufferDropsWhatIsOlderThanItsSpan() {
        let buffer = TraceBuffer(capacity: 50, span: 10)
        for i in 0..<200 { buffer.append(1, at: Double(i)) }
        XCTAssertEqual(buffer.samples.first?.time, 189)
    }

    func testNothingIsDrawnAcrossAGap() {
        let buffer = TraceBuffer()
        for i in 0..<20 { buffer.append(Double(i), at: Double(i) * 0.5) }
        for i in 0..<20 { buffer.append(Double(i), at: 60 + Double(i) * 0.5) }
        XCTAssertEqual(buffer.runs(from: 0, to: 70, columns: 200).count, 2)
        XCTAssertNil(buffer.value(at: 30))
        XCTAssertEqual(buffer.value(at: 0.25) ?? -1, 0.5, accuracy: 0.001)
    }

    func testThinningKeepsSpikesAndIsBounded() {
        let buffer = TraceBuffer()
        for i in 0..<3000 { buffer.append(i == 1500 ? 99 : sin(Double(i)), at: Double(i) * 0.2) }
        let runs = buffer.runs(from: 0, to: 600, columns: 300)
        XCTAssertEqual(runs.count, 1)
        XCTAssertLessThanOrEqual(runs[0].count, 602)
        XCTAssertEqual(runs[0].map(\.value).max(), 99)
        XCTAssertEqual(buffer.lowHigh(from: 299, to: 301)?.upperBound, 99)
        XCTAssertNil(buffer.lowHigh(from: 700, to: 800))
        measure { for _ in 0..<100 { _ = buffer.runs(from: 0, to: 600, columns: 358) } }
    }

    func testTrafficLogIsBounded() {
        let log = TrafficLog(capacity: 20)
        for i in 0..<55 { log.record("010C", reply: "\(i)", seconds: 0.1) }
        XCTAssertEqual(log.entries.count, 20)
        XCTAssertEqual(log.entries.first?.reply, "35")
        XCTAssertEqual(log.entries.last?.reply, "54")
        XCTAssertEqual(log.total, 55)
    }

    // MARK: How it looks

    private func luminance(_ color: UIColor) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        func linear(_ v: CGFloat) -> Double { v <= 0.03928 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    private func contrast(_ a: UIColor, _ b: UIColor) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    func testTextContrastOnEveryGround() {
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        func named(_ name: String) -> UIColor { UIColor(named: name)!.resolvedColor(with: dark) }
        let grounds = ["page": named("Page"), "wall": UIColor(AdvancedLook.wall), "sheet": UIColor(AdvancedLook.sheet)]
        for (ground, back) in grounds {
            for text in ["Ink", "Subtext", "AccentColor", "ZoneOK", "ZoneStop", "ZoneCaution"] {
                XCTAssertGreaterThanOrEqual(contrast(named(text), back), 4.5, "\(text) on \(ground)")
            }
        }
        XCTAssertGreaterThanOrEqual(contrast(.white, named("Fill")), 4.5)
        // The traces draw their own colors.
        XCTAssertGreaterThanOrEqual(contrast(TraceInk.line, named("Page")), 3)
    }

    /// In a light window no page draws anything darker than the graphite: no black text.
    func testNoBlackTextInALightWindow() async throws {
        for fixture in [AdvancedFixture.live, .codes, .tests, .freeze, .raw, .stored, .empty, .older] {
            let made = fixture.makeSession()
            made.link?.delay = 0
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.overrideUserInterfaceStyle = .light
            let host = UIHostingController(rootView: AdvancedPages(session: made.session))
            host.overrideUserInterfaceStyle = .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            try await Task.sleep(for: .milliseconds(900))
            let format = UIGraphicsImageRendererFormat()
            // The screen's own pixels: shrinking the picture puts dark fringes beside bright letters.
            format.scale = scene.screen.scale
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }.cgImage!
            var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            var black = 0, white = 0, bright = 0
            var box = CGRect.null
            for i in stride(from: 0, to: pixels.count, by: 4) {
                let top = max(pixels[i], pixels[i + 1], pixels[i + 2])
                if top < 0x0A { // the page itself is 0E1010
                    black += 1
                    box = box.union(CGRect(x: i / 4 % image.width, y: i / 4 / image.width, width: 1, height: 1))
                }
                if top > 0xC0 { bright += 1 }
                if min(pixels[i], pixels[i + 1], pixels[i + 2]) > 0xFA { white += 1 }
            }
            XCTAssertEqual(black, 0, "\(fixture) in \(box)")
            XCTAssertGreaterThan(bright, 200, "\(fixture) has ink on it")
            XCTAssertLessThan(white, 4000, "\(fixture) is not a white page")
            let picture = XCTAttachment(image: UIImage(cgImage: image))
            picture.name = "light window, \(fixture)"
            add(picture)
            window.isHidden = true
            window.rootViewController = nil
        }
    }
}
