//
//  ReportTests.swift
//  ClearDriveTests
//
//  The PDF's extracted text is compared with the strings the scan stored.
//

import PDFKit
import XCTest
@testable import ClearDrive

@MainActor
final class ReportTests: XCTestCase {
    private let utc = ReportOptions(locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!)

    private func norm(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Extracted text with the page footers taken out, so a section that runs across a page
    /// break reads as it was stored.
    private func withoutFooters(_ text: String) -> String {
        norm(text.replacingOccurrences(of: "Page [0-9]+ of [0-9]+", with: " ", options: .regularExpression))
    }

    private func extracted(_ data: Data) throws -> String {
        norm(try XCTUnwrap(PDFDocument(data: data)?.string))
    }

    private func pdf(_ result: ScanResult, _ options: ReportOptions? = nil) -> (data: Data, text: String) {
        let blocks = MechanicReport.blocks(for: result, options: options ?? utc)
        let data = ReportPDF.render(blocks: blocks, title: "test")
        return (data, norm(PDFDocument(data: data)?.string ?? ""))
    }

    private func stored(_ r: ScanResult) -> [String] {
        [r.dontPanic, r.likelyCauses, r.symptoms, r.ifIgnored, r.quickChecks, r.diyFix, r.urgency,
         r.repairCost, r.serviceRecommendations, r.knownIssues, r.ownerReports, r.safetyMeaning]
            .compactMap { $0 }.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    // MARK: the words

    func testServerTextAppearsUnalteredInTheBlocks() {
        let r = FeatureFixtures.scan()
        let paragraphs = MechanicReport.blocks(for: r, options: utc).compactMap { block -> String? in
            if case .paragraph(let t) = block { return t } else { return nil }
        }
        for text in stored(r) { XCTAssertTrue(paragraphs.contains(text), "dropped or changed: \(text)") }
    }

    func testPDFTextContainsEveryStoredStringAndEveryBlock() throws {
        let r = FeatureFixtures.scan()
        let (_, text) = pdf(r)
        for s in stored(r) { XCTAssertTrue(text.contains(norm(s)), "missing from PDF: \(s)") }
        for block in MechanicReport.blocks(for: r, options: utc) {
            XCTAssertTrue(text.contains(norm(block.text)), "missing from PDF: \(block.text)")
        }
        for code in r.codes { XCTAssertTrue(text.contains(code.code)); XCTAssertTrue(text.contains(code.description)) }
        XCTAssertTrue(text.contains(norm(r.vehicle.displayName)))
        XCTAssertTrue(text.contains(r.safetyRating.title))
    }

    func testMissingSectionsAndReadingsSayUnavailable() {
        let r = FeatureFixtures.scan(vin: false)
        let blocks = MechanicReport.blocks(for: r, options: ReportOptions(includeVIN: true, locale: utc.locale, timeZone: utc.timeZone))
        let texts = blocks.map(\.text)
        // known issues and (blank) owner reports were not stored
        let gap = texts.first { $0.hasPrefix("Unavailable in this scan: ") } ?? ""
        XCTAssertTrue(gap.contains("Known issues"))
        XCTAssertTrue(gap.contains("What other owners report"), "blank text counts as missing")
        XCTAssertFalse(gap.contains("Likely causes"), "a section that was sent is not missing")
        XCTAssertTrue(texts.contains("Vehicle speed: Unavailable"))
        XCTAssertTrue(texts.contains("Coolant temperature: Unavailable"))
        XCTAssertTrue(texts.contains("VIN: Unavailable"), "VIN on but none saved")
        XCTAssertTrue(texts.contains("Read through: Unavailable"))
        XCTAssertTrue(texts.contains("Engine speed (rpm): 800"))
        XCTAssertFalse(texts.contains { $0.contains("0 rpm") && $0.contains("Engine") && $0 != "Engine speed (rpm): 800" })
    }

    func testNoValueIsInventedForMissingMileage() {
        var r = FeatureFixtures.scan(); r.mileage = nil
        XCTAssertTrue(MechanicReport.blocks(for: r, options: utc).map(\.text).contains("Mileage reported: Unavailable"))
    }

    // MARK: VIN

    func testVINIsLeftOutByDefaultAndPrintedOnlyWithTheSwitch() throws {
        let r = FeatureFixtures.scan()
        let vin = r.vehicle.vin!
        let off = pdf(r)
        XCTAssertFalse(off.text.contains(vin))
        XCTAssertFalse(String(decoding: off.data, as: UTF8.self).contains(vin))
        XCTAssertTrue(off.text.contains("VIN: not included in this report"))
        let on = pdf(r, ReportOptions(includeVIN: true, locale: utc.locale, timeZone: utc.timeZone))
        XCTAssertTrue(on.text.contains("VIN: " + vin))
        XCTAssertFalse(MechanicReport.fileName(for: r, options: ReportOptions(includeVIN: true)).contains(vin))
    }

    // MARK: honesty

    func testSampleAndSyntheticAreLabeled() {
        var r = FeatureFixtures.scan(); r.isSynthetic = false
        XCTAssertFalse(pdf(r).text.contains("SAMPLE."))
        XCTAssertTrue(pdf(r, ReportOptions(isSample: true, locale: utc.locale, timeZone: utc.timeZone)).text.contains(MechanicReport.sampleLabel))
        r.isSynthetic = true
        XCTAssertTrue(pdf(r).text.contains(MechanicReport.sampleLabel))
        XCTAssertTrue(MechanicReport.fileName(for: r).hasPrefix("Sample-"))
    }

    func testUnreadableCodesAreNeverPrintedAsNoCodes() {
        let none = FeatureFixtures.scan(rating: .insufficientData, withCodes: false)
        let text = pdf(none).text
        XCTAssertFalse(text.contains("No codes were reported"))
        XCTAssertTrue(text.contains("could not confirm whether the car has stored codes"))
        XCTAssertTrue(text.contains("Not enough data"))
        let clear = FeatureFixtures.scan(rating: .safe, withCodes: false)
        XCTAssertTrue(pdf(clear).text.contains("No codes were reported in this scan."))
    }

    func testNoFixedClaims() {
        let all = MechanicReport.blocks(for: FeatureFixtures.scan(), options: utc).map(\.text).joined(separator: " ").lowercased()
        // Only the report's own words; the fixture's server text is fake and clean.
        for phrase in ["fixed", "repaired", "cleared", "resolved", "all clear", "guarantee", "certif"] {
            XCTAssertFalse(all.replacingOccurrences(of: "this is not an all-clear", with: "").contains(phrase), phrase)
        }
        XCTAssertTrue(all.contains("not a diagnosis or a repair order"))
    }

    func testWhatWasAndWasNotCheckedAreThere() {
        let text = pdf(FeatureFixtures.scan()).text
        for h in ["What was checked", "What was not checked", "Codes as reported", "Verdict"] { XCTAssertTrue(text.contains(h), h) }
        XCTAssertTrue(text.contains("SYNTHETIC reason a reading was not taken."))
        XCTAssertTrue(text.contains("SYNTHETIC limit: this fake car cannot report something."))
    }

    // MARK: the file

    func testShortReportIsOnePageWithANumber() throws {
        var r = FeatureFixtures.scan(withCodes: false)
        r.dontPanic = "SYNTHETIC short."
        r.likelyCauses = nil; r.symptoms = nil; r.ifIgnored = nil; r.quickChecks = nil; r.diyFix = nil; r.urgency = nil
        r.repairCost = nil; r.serviceRecommendations = nil; r.safetyMeaning = nil
        r.recommendedChecks = []; r.notAssessed = []; r.capabilityLimitations = []
        let (data, text) = pdf(r)
        XCTAssertEqual(ReportPDF.pageCount(of: data), 1)
        XCTAssertTrue(text.contains("Page 1 of 1"))
    }

    func testLongReportRunsOnToMorePagesAndKeepsEveryLine() throws {
        let r = FeatureFixtures.scan(long: 120)
        let (data, text) = pdf(r)
        let pages = ReportPDF.pageCount(of: data)
        XCTAssertGreaterThan(pages, 2)
        for page in 1...pages { XCTAssertTrue(text.contains("Page \(page) of \(pages)"), "page \(page)") }
        let body = withoutFooters(text)
        for s in stored(r) { XCTAssertTrue(body.contains(norm(s)), "lost text on page break") }
        // the last long line made it
        XCTAssertTrue(text.contains("Line 120: SYNTHETIC TEST TEXT filler sentence"))
    }

    func testTextIsSelectableAndTheFileIsTagged() throws {
        let (data, _) = pdf(FeatureFixtures.scan())
        let doc = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(doc.page(at: 0))
        let box = page.bounds(for: .mediaBox)
        let selection = try XCTUnwrap(page.selection(for: box))
        XCTAssertGreaterThan((selection.string ?? "").count, 100, "text must be real text, not an image")
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("/StructTreeRoot"), "no structure tree: not tagged")
        XCTAssertEqual(doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String, "test")
    }

    func testShareFileIsWrittenAndNamedWithoutVIN() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ReportTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let made = try XCTUnwrap(ReportFile.make(for: FeatureFixtures.scan(), options: utc, directory: dir))
        XCTAssertTrue(FileManager.default.fileExists(atPath: made.url.path))
        XCTAssertEqual(made.url.pathExtension, "pdf")
        XCTAssertFalse(made.url.lastPathComponent.contains("SYNTHVIN"))
        XCTAssertEqual(made.pageCount, ReportPDF.pageCount(of: try Data(contentsOf: made.url)))
        XCTAssertNotNil(made.preview)
    }
}
