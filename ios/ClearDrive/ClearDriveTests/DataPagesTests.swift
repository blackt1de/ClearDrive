//
//  DataPagesTests.swift
//  ClearDriveTests
//
//  The legal pages, the logs, the readings table, the readiness checklist and the sample's words.
//

import XCTest
@testable import ClearDrive

@MainActor
final class DataPagesTests: XCTestCase {
    private func source() throws -> [URL] {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "ClearDrive")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        try XCTSkipIf(files.isEmpty, "The source is not on this machine.")
        return files
    }

    // MARK: Legal pages

    func testWhyAPageIsNotThere() {
        XCTAssertEqual(LegalPageProblem.offline.title, "You are offline")
        XCTAssertNotEqual(LegalPageProblem.failed.message, LegalPageProblem.offline.message)
        for document in LegalDocument.allCases { XCTAssertEqual(document.url.scheme, "https", document.title) }
        XCTAssertNotEqual(LegalDocument.privacy.url, LegalDocument.terms.url)
    }

    func testTheBrowserIsThereOnlyWithAConnection() async {
        var online = false
        let opening = LegalOpening { online }
        XCTAssertEqual(opening.phase, .checking)
        await opening.start()
        XCTAssertEqual(opening.phase, .failed(.offline))
        await opening.start()
        XCTAssertEqual(opening.tries, 1, "drawn again is not asked again")
        online = true
        await opening.tryAgain()
        XCTAssertEqual(opening.phase, .open)
        XCTAssertEqual(opening.tries, 2)
        await opening.tryAgain()
        XCTAssertEqual(opening.tries, 2, "not while it is open")
    }

    func testAPageThatDoesNotLoadSaysSo() async {
        let opening = LegalOpening { true }
        opening.loaded(false)
        XCTAssertEqual(opening.phase, .checking, "nothing is loading yet")
        await opening.start()
        opening.loaded(true)
        XCTAssertEqual(opening.phase, .open)
        opening.loaded(false)
        XCTAssertEqual(opening.phase, .failed(.failed))
        await opening.tryAgain()
        XCTAssertEqual(opening.phase, .open)
    }

    /// No page of the app browses the web itself, and no policy is written into the app.
    func testTheAppHasNoWebViewOfItsOwn() throws {
        var views: [String] = []
        for file in try source() {
            let text = try String(contentsOf: file, encoding: .utf8)
            if text.contains("WKWebView(") || text.contains("UIWebView") { views.append(file.lastPathComponent) }
        }
        XCTAssertEqual(views, [])
    }

    // MARK: Logs

    /// Release prints nothing: the app's own `print` is empty there, and nothing goes round it.
    func testNothingGoesRoundTheAppsOwnPrint() throws {
        var round: [String] = []
        for file in try source() where file.lastPathComponent != "Print.swift" && file.deletingLastPathComponent().lastPathComponent != "Debug" {
            for line in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n") {
                let code = line.components(separatedBy: "//")[0]
                if ["Swift.print(", "NSLog(", "os_log(", "Logger(", "debugPrint(", " dump(", "fputs(", "FileHandle.standard"].contains(where: code.contains) {
                    round.append("\(file.lastPathComponent): \(line)")
                }
            }
        }
        XCTAssertEqual(round, [])
    }

    /// In a release the words of a printed line are not put together: the argument is a closure
    /// that is never called.
    func testPrintTakesItsWordsUnmade() throws {
        let file = try XCTUnwrap(try source().first { $0.lastPathComponent == "Print.swift" })
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "func print(_ item: @autoclosure () -> Any)").count, 3)
        XCTAssertFalse(text.contains("Any..."))
    }

    /// Not even development builds print a VIN or a whole reply from the server.
    func testNoVINAndNoReplyIsPrinted() throws {
        var lines: [String] = []
        for file in try source() {
            for line in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n") where line.contains("print(") {
                if ["\\(vin", "vinHex", "Parsing VIN", "Raw response", "Raw JSON", "VIN decode response", "\\(jsonString"].contains(where: line.contains) { lines.append(line) }
            }
        }
        XCTAssertEqual(lines, [])
    }

    // MARK: Readings over time

    private func scan(_ day: Double, coolant: Int? = nil, source: String = "ELM327", synthetic: Bool = false) -> ScanResult {
        var result = ScanResult(vehicle: VehicleInfo(year: "2025", make: "Audi", model: "A4"), codes: [], safetyRating: .safe,
                                timestamp: Date(timeIntervalSince1970: 1_780_000_000 + day * 86_400))
        result.coolantTemp = coolant
        result.obdSource = source
        result.isSynthetic = synthetic
        return result
    }

    func testReadingsAreDatedNewestFirstWithTheirGaps() throws {
        let health = try XCTUnwrap(CarHealth.split([scan(0, coolant: 190), scan(43), scan(43.01, coolant: 195)]).real)
        let all = RecordedReadings.list(health)
        XCTAssertEqual(all.map(\.coolant), [195, nil, 190])
        XCTAssertEqual(all.map(\.daysSince), [0, 43, nil])
        XCTAssertEqual(RecordedReadings.counted(all), "2 of 3 scans recorded a reading.")
        XCTAssertEqual(RecordedReadings.gap(1), "1 day after the scan before it")
        XCTAssertTrue(all[1].isEmpty)
    }

    func testTestDataIsNeverInTheSameTable() {
        let parts = CarHealth.split([scan(0), scan(1, synthetic: true)])
        XCTAssertEqual(parts.real.map { RecordedReadings.list($0).count }, 1)
        XCTAssertEqual(parts.test.map { RecordedReadings.list($0).count }, 1)
    }

    // MARK: Readiness

    private func kept(_ reply: String?, command: String = "0101") -> StoredTraffic {
        StoredTraffic(date: .now, adapter: nil, entries: [TrafficEntry(id: 1, time: .now, command: command, reply: reply, milliseconds: 5)])
    }

    private func checklist(_ traffic: StoredTraffic?) throws -> ReadinessChecklist {
        ReadinessChecklist.newest([scan(0)], catalog: try XCTUnwrap(LiveCatalog.shared)) { _ in traffic }
    }

    func testTheFourKindsOfNotKnowingAreDifferent() throws {
        let none = try checklist(nil), unasked = try checklist(kept("410C0BC0\r\r>", command: "010C"))
        let unreadable = try checklist(kept(nil)), unsupported = try checklist(kept("NO DATA\r\r>"))
        XCTAssertEqual(none.answer, .noScan)
        XCTAssertEqual(unasked.answer, .notAsked)
        XCTAssertEqual(unreadable.answer, .notReadable)
        XCTAssertEqual(unsupported.answer, .notReported)
        XCTAssertEqual(Set([none, unasked, unreadable, unsupported].map(\.title)).count, 4)
        XCTAssertFalse([none, unasked, unreadable, unsupported].contains { $0.title.contains("ready") })
        XCTAssertTrue(unreadable.detail.contains("not the same as not ready"))
    }

    func testWhatTheCarSaidIsListed() throws {
        // Byte B 07: three continuous checks reported and complete. C and D: none.
        let list = try checklist(kept("410100070000\r\r>"))
        guard case .read(let now) = list.answer else { return XCTFail("\(list.answer)") }
        XCTAssertEqual(list.title, "\(now.ready) of \(now.monitors.count) ready")
        XCTAssertTrue(list.detail.contains("does not mean it passed"))
    }

    func testARealScanComesBeforeAnyTestScan() throws {
        let real = scan(0), test = scan(9, synthetic: true)
        let list = ReadinessChecklist.newest([test, real], catalog: try XCTUnwrap(LiveCatalog.shared)) { _ in self.kept(nil) }
        XCTAssertEqual(list.date, real.timestamp)
        XCTAssertFalse(list.isSynthetic)
    }

    // MARK: The sample

    func testNoFileNameIsInTheSampleShown() throws {
        let car = try SampleCar.load()
        for definition in car.result.codeDefinitions {
            XCTAssertFalse(definition.source.contains(".py") || definition.source.contains(".json"), definition.source)
            XCTAssertTrue(definition.source.contains("SAE J2012"))
        }
    }
}
