//
//  ResultsTests.swift
//  ClearDriveTests
//

import SwiftUI
import XCTest
@testable import ClearDrive

final class SafetyVerdictTests: XCTestCase {
    func testUnassessedIsNeverSafe() {
        for value in ["UNKNOWN", "", "  ", "garbage", "INSUFFICIENT DATA", "unsafe"] {
            XCTAssertEqual(SafetyRating(from: value), .insufficientData, value)
        }
    }

    func testServerLabels() {
        XCTAssertEqual(SafetyRating(from: "SAFE"), .safe)
        XCTAssertEqual(SafetyRating(from: " caution "), .caution)
        XCTAssertEqual(SafetyRating(from: "STOP"), .critical)
        XCTAssertEqual(SafetyRating(from: "STOP DRIVING"), .critical)
    }

    func testSavedRawValuesStillDecode() throws {
        let data = Data(#"["safe","caution","critical","insufficient_data","from_the_future"]"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode([SafetyRating].self, from: data),
                       [.safe, .caution, .critical, .insufficientData, .insufficientData])
    }

    func testFollowUpValuesUnchanged() {
        XCTAssertEqual(SafetyRating.allCases.map(\.apiValue), ["safe", "caution", "critical", "UNKNOWN"])
    }

    func testCodeWithoutSeverityIsNotSafe() {
        XCTAssertEqual(DTCCode(code: "P0524", description: "", severity: nil).severityRating, .insufficientData)
    }
}

final class ReportTextTests: XCTestCase {
    func testNumbersAndDashesBecomeTheSameItems() {
        XCTAssertEqual(ReportText.parse("1. One\n2) Two\n- Three\n• Four"),
                       [.item("One"), .item("Two"), .item("Three"), .item("Four")])
    }

    func testTextThatLooksLikeAMarkerIsKept() {
        for text in ["1.5L engine", "2014 Chevrolet", "-5 degrees", "Go today - don't drive", "$800 - $2300", "0.75"] {
            XCTAssertEqual(ReportText.parse(text), [.paragraph(text)])
        }
    }

    func testContinuationLinesAndBlankLines() {
        XCTAssertEqual(ReportText.parse("- One\n  more\n\nAfter"), [.item("One more"), .paragraph("After")])
    }

    func testSeveralItemsOnOneLineAreNotSplit() {
        XCTAssertEqual(ReportText.parse("1. One 2. Two"), [.item("One 2. Two")])
    }

    func testPairsOnlyWhenAsked() {
        let cost = "- Parts: $500 - $1500\nTotal at dealer: $1000 - $3000 (dealers charge more)"
        XCTAssertEqual(ReportText.parse(cost, pairs: true),
                       [.pair(label: "Parts", value: "$500 - $1500"),
                        .pair(label: "Total at dealer", value: "$1000 - $3000 (dealers charge more)")])
        XCTAssertEqual(ReportText.parse("- Parts: $5"), [.item("Parts: $5")])
    }

    func testEmphasis() {
        XCTAssertEqual(ReportText.parse("**Parts** first"), [.paragraph("Parts first")])
        XCTAssertEqual(ReportText.parse("2 ** 3"), [.paragraph("2 ** 3")])
    }

    func testEmpty() {
        XCTAssertEqual(ReportText.parse(nil), [])
        XCTAssertEqual(ReportText.parse(" \n \n"), [])
    }

    /// Shown text plus removed markers is the input, ignoring whitespace.
    func testNothingIsDropped() {
        let marker = /(?m)^\s*(?:\d{1,2}[.)]|[-–—•*])\s+/
        func squash(_ text: String) -> String { text.filter { !$0.isWhitespace } }
        for name in ["stop", "caution", "ok", "insufficient", "old", "everything"] {
            let result = ResultFixtures.make(name)!
            for raw in [result.dontPanic, result.likelyCauses, result.symptoms, result.ifIgnored, result.quickChecks,
                        result.diyFix, result.urgency, result.repairCost, result.knownIssues, result.ownerReports] {
                guard let raw else { continue }
                let shown = ReportText.parse(raw, pairs: raw == result.repairCost).map(\.text).joined()
                XCTAssertEqual(squash(shown), squash(raw.replacing(marker, with: "")))
            }
        }
    }
}

final class ScanResultDisplayTests: XCTestCase {
    func testMissingReadingsAreUnavailableNotZero() {
        let none: Int? = nil
        XCTAssertEqual(Reading.text(none) { "\($0)" }, "Unavailable")
        XCTAssertEqual(Reading.text(0) { "\($0) mph" }, "0 mph")
        for value in [nil, "", "  ", "--"] as [String?] { XCTAssertEqual(Reading.text(value), "Unavailable") }
    }

    func testCodeDescriptions() {
        let result = ResultFixtures.make("stop")!
        XCTAssertEqual(result.codeDescription(result.codes[0]), "Catalyst System Efficiency Below Threshold (Bank 1)")
        XCTAssertEqual(result.codeDescription(DTCCode(code: "P9999", description: "", severity: nil)), "No definition available")
        let old = ResultFixtures.make("old")!
        XCTAssertEqual(old.codeDescription(old.codes[0]), "System Too Lean (Bank 1)")
    }

    func testPowertrainIsSeparateFromFuel() {
        var result = ResultFixtures.make("ok")!
        result.fuelType = "Hybrid"
        XCTAssertNil(result.powertrain)
        result.isHybrid = true
        XCTAssertEqual(result.powertrain, "Hybrid")
    }

    func testQuickChecksHiddenOnlyWhenTheyRepeat() {
        var result = ResultFixtures.make("stop")!
        XCTAssertTrue(result.distinctQuickChecks.isEmpty)
        result.quickChecks! += "\n- Look for a loose gas cap"
        XCTAssertEqual(result.distinctQuickChecks.count, 4)
    }

    func testPlainSummaryHasNoNumbersWhenTheRulesFoundACause() {
        let text = ResultFixtures.make("stop")!.plainSummary.map(\.text).joined()
        XCTAssertFalse(text.isEmpty)
        XCTAssertNil(text.rangeOfCharacter(from: .decimalDigits))
    }

    func testPlainSummaryFallsBackToTheServersWords() {
        let result = ResultFixtures.make("insufficient")!
        XCTAssertEqual(result.plainSummary, ReportText.parse(result.dontPanic))
        XCTAssertTrue(ResultFixtures.make("old")!.plainSummary.isEmpty)
    }

    func testLongExplanationOpensWithItsFirstSentencesAndLosesNothing() throws {
        let text = try XCTUnwrap(ResultFixtures.make("insufficient")!.dontPanic)
        let split = try XCTUnwrap(ReportText.lead(of: text))
        XCTAssertEqual(split.lead + " " + split.rest, text)
        XCTAssertTrue(split.lead.hasSuffix("if the engine is misfiring."))
        XCTAssertNil(split.lead.rangeOfCharacter(from: CharacterSet(charactersIn: "%°")))
    }

    func testShortOrUnsplittableTextIsNotFolded() {
        XCTAssertNil(ReportText.lead(of: "No trouble codes are stored, and no reading crossed a limit."))
        XCTAssertNil(ReportText.lead(of: String(repeating: "the monitor measured 1.34 against 0.75 ", count: 8)))
        let tail = String(repeating: "a", count: 95) + ". Short end."
        XCTAssertNil(ReportText.lead(of: tail))
    }

    func testNeedlePointsIntoItsZoneAndThereIsNoneWithoutAVerdict() {
        for zone in VerdictScale.zones {
            let angle = VerdictScale.needleAngle(for: zone)!
            XCTAssertTrue(VerdictScale.range(zone)!.contains(angle))
            XCTAssertFalse(VerdictScale.zones.filter { $0 != zone }.contains { VerdictScale.range($0)!.contains(angle) })
        }
        XCTAssertNil(VerdictScale.needleAngle(for: .insufficientData))
        XCTAssertTrue(VerdictScale.ticks(.insufficientData).isEmpty)
        XCTAssertEqual(Set(VerdictScale.zones).count + 1, SafetyRating.allCases.count)
        XCTAssertEqual(VerdictScale.zones.map(VerdictScale.name), ["OK", "Caution", "Stop"])
    }

    /// Each of the 12 parsed sections (11 texts and the verdict) has exactly one place.
    func testEverySectionIsReachable() {
        var result = ResultFixtures.make("old")!
        result.dontPanic = "s1"; result.likelyCauses = "s2"; result.symptoms = "s3"; result.ifIgnored = "s4"
        result.quickChecks = "s5"; result.diyFix = "s6"; result.urgency = "s7"; result.repairCost = "s8"
        result.serviceRecommendations = "s9"; result.knownIssues = "s10"; result.ownerReports = "s11"
        for canScan in [true, false] {
            let pages = result.pages(previous: nil, canScanAgain: canScan)
            XCTAssertEqual(Set(pages).count, pages.count)
            for page in [ResultPage.cost, .ifIgnored, .symptoms, .quickChecks, .diy, .why, .codes, .checked, .car, .ask] {
                XCTAssertTrue(pages.contains(page), "\(page)")
            }
        }
        XCTAssertEqual(result.plainSummary.map(\.text), ["s1"])   // under the verdict, whole
        XCTAssertTrue(result.summaryIsWhole)
        XCTAssertNil(result.remainingExplanation)
        XCTAssertEqual(result.remainingCauses, "s2")              // why
    }

    /// The first screen: at most four rows, each with its answer, the last the way to ask.
    /// Every other part is on the page of the rest, so each part has exactly one place.
    func testAtMostFourRowsEachWithItsAnswer() {
        for name in ResultFixtures.names {
            let result = ResultFixtures.make(name)!
            for canScan in [true, false] {
                let rows = result.rows(previous: nil, canScanAgain: canScan)
                let rest = result.rest(previous: nil, canScanAgain: canScan)
                XCTAssertLessThanOrEqual(rows.count, ScanResult.mostRows, name)
                XCTAssertEqual(rows.last, .ask, name)
                XCTAssertEqual((rows + rest).sorted { $0.rawValue < $1.rawValue },
                               result.pages(previous: nil, canScanAgain: canScan).sorted { $0.rawValue < $1.rawValue }, name)
                // A row that opens a sheet is an action; every other row answers on its line.
                for row in rows.dropLast() where row.opening != .sheet {
                    XCTAssertFalse((row.preview(result, previous: nil) ?? "").isEmpty, "\(name) \(row)")
                }
                XCTAssertEqual(result.restLine(previous: nil, canScanAgain: canScan) == nil, rest.allSatisfy { $0.shortName.isEmpty }, name)
            }
        }
    }

    /// A count of nothing is not shown as a result: the row leaves, and the page says so in words.
    func testNoReadingsIsNotARowOrACount() {
        let none = ResultFixtures.make("old")!
        XCTAssertEqual(none.readingCount.have, 0)
        XCTAssertNil(ResultPage.checked.preview(none, previous: nil))
        XCTAssertFalse(none.rows(previous: nil, canScanAgain: true).contains(.checked))
        XCTAssertTrue(none.rest(previous: nil, canScanAgain: true).contains(.checked))
    }

    /// A long answer is cut off under the verdict, so all of it is on the evidence page.
    func testACutOffAnswerIsWholeOnTheEvidencePage() {
        let result = ResultFixtures.make("caution")!
        XCTAssertFalse(result.summaryIsWhole)
        XCTAssertEqual(result.remainingExplanation, result.dontPanic)
        // With no verdict the answer is not under the verdict at all.
        var short = ResultFixtures.make("insufficient")!
        short.dontPanic = "Short."
        XCTAssertEqual(short.remainingExplanation, "Short.")
    }

    /// Whatever the verdict, the mechanic's page has one way in.
    func testTheMechanicHasOneWayIn() {
        for name in ["stop", "caution", "ok", "insufficient", "old", "everything"] {
            let result = ResultFixtures.make(name)!
            for canScan in [true, false] {
                let isButton = result.mainAction(canScanAgain: canScan) == .mechanic
                XCTAssertNotEqual(isButton, result.pages(previous: nil, canScanAgain: canScan).contains(.mechanic), name)
            }
        }
        XCTAssertEqual(ResultFixtures.make("insufficient")!.mainAction(canScanAgain: true), .scanAgain)
        XCTAssertNil(ResultFixtures.make("ok")!.mainAction(canScanAgain: true))
    }

    func testExplanationMovesToTheEvidenceWhenTheRulesGiveTheAnswer() {
        let result = ResultFixtures.make("stop")!
        XCTAssertEqual(result.remainingExplanation, result.dontPanic)
        XCTAssertEqual(result.remainingCauses, result.likelyCauses)
        var causesOnly = ResultFixtures.make("old")!
        causesOnly.likelyCauses = "One cause"
        XCTAssertNil(causesOnly.remainingCauses)
    }

    /// The next step is under the verdict and on no page.
    func testLongNextStepOpensInPlace() {
        XCTAssertFalse(ResultFixtures.make("stop")!.nextStepIsLong)
        XCTAssertTrue(ResultFixtures.make("everything")!.nextStepIsLong)
        for name in ["stop", "caution", "everything"] {
            let result = ResultFixtures.make(name)!
            for page in result.pages(previous: nil, canScanAgain: false) {
                XCTAssertNotEqual(page.preview(result, previous: nil), result.urgency, "\(page)")
            }
        }
    }

    func testServiceHasOnePlace() {
        let service = ResultFixtures.make("ok-service")!
        XCTAssertTrue(service.serviceLeads)                                 // so "About this car" leaves it out
        XCTAssertTrue(service.pages(previous: nil, canScanAgain: false).contains(.service))
        let fault = ResultFixtures.make("everything")!
        XCTAssertFalse(fault.serviceLeads)
        XCTAssertFalse(fault.pages(previous: nil, canScanAgain: false).contains(.service))
    }

    /// Rows answer in the report's own words, or with a count of what is stored.
    func testRowsCarryTheAnswer() {
        let stop = ResultFixtures.make("stop")!
        XCTAssertEqual(ResultPage.cost.value(stop), "$800 - $2300")
        XCTAssertEqual(ResultPage.cost.preview(stop, previous: nil), "Total at independent shop")
        XCTAssertEqual(ResultPage.ifIgnored.preview(stop, previous: nil), "In the next few days/weeks, the catalytic converter could fail completely.")
        XCTAssertEqual(ResultPage.why.preview(stop, previous: nil), "The converter is well past its limit, not borderline.")
        XCTAssertEqual(ResultPage.codes.preview(stop, previous: nil), "P0420, P0300")
        XCTAssertEqual(ResultPage.checked.preview(stop, previous: nil), "3 of 4 readings reported")
        XCTAssertEqual(ResultPage.gaps.preview(stop, previous: nil), stop.notAssessed[0].reason)
        XCTAssertNil(ResultPage.cost.value(ResultFixtures.make("ok")!))
        var bare = stop
        bare.repairCost = "Ask a shop for a quote."
        XCTAssertNil(ResultPage.cost.value(bare))
        XCTAssertEqual(ResultPage.cost.preview(bare, previous: nil), "Ask a shop for a quote.")
    }

    func testTheCostThatLeads() {
        func headline(_ text: String) -> String? { Estimate.headline(ReportText.parse(text, pairs: true))?.value }
        XCTAssertEqual(headline("- Total at dealer: $9\n- Total at independent shop: $8\n- Parts: $7"), "$8")
        XCTAssertEqual(headline("- Parts: $7\n- Total: $9"), "$9")
        XCTAssertEqual(headline("- Parts: $7\n- Labor: $2"), "$7")
        XCTAssertNil(headline("It depends."))
    }

    /// The forms only change how text is set. Joined up it is the text as sent.
    func testSplitTextJoinsBackUnaltered() {
        for entry in ["The check engine light is on - This is a warning - really", "No dash here", " - leading", "Go-between"] {
            let parts = LeadIn.split(entry)
            XCTAssertEqual(parts.lead + parts.rest, entry)
        }
        XCTAssertEqual(LeadIn.split("Rough idle - when cold").lead, "Rough idle")
        XCTAssertEqual(LeadIn.split("No dash here").lead, "")
        for value in ["$1000 - $3000 (dealers charge more)", "$800 - $2300", "(unknown)", "$5 (a) or $6", "Free (a) (b)"] {
            let parts = Estimate.split(value)
            XCTAssertEqual(parts.price + parts.remark, value)
            XCTAssertFalse(parts.price.isEmpty)
        }
        XCTAssertEqual(Estimate.split("$1000 - $3000 (dealers charge more)").remark, "(dealers charge more)")
        XCTAssertTrue(Estimate.isTotal("Total at dealer"))
        XCTAssertFalse(Estimate.isTotal("Parts"))
    }

    func testWhatIsMissingComesFirstWithoutAVerdict() {
        XCTAssertEqual(ResultFixtures.make("insufficient")!.pages(previous: nil, canScanAgain: true).prefix(2), [.gaps, .codes])
        for name in ["stop", "caution", "insufficient", "everything"] {
            XCTAssertEqual(ResultFixtures.make(name)!.pages(previous: nil, canScanAgain: true).filter { $0 == .gaps }.count, 1, name)
        }
    }

    func testChecksAlreadyOnTheSlipAreNotRepeated() {
        let result = ResultFixtures.make("stop")!
        XCTAssertEqual(result.differential.map { result.ownChecks(of: $0).count }, [0, 1])
    }

    func testSpokenVerdictSaysEverythingOnce() {
        let stop = ResultFixtures.make("stop")!.spokenVerdict
        XCTAssertEqual(stop, "Verdict: Stop driving. High Urgency - Immediate Attention Required. 2014 Chevrolet Silverado 1500 LT")
        let insufficient = ResultFixtures.make("insufficient")!.spokenVerdict
        XCTAssertTrue(insufficient.contains("Could Not Be Determined"))
        XCTAssertTrue(insufficient.contains("could not measure enough"))
        XCTAssertFalse(ResultFixtures.make("old")!.spokenVerdict.contains(".."))
    }

    func testMechanicNote() {
        let note = ResultFixtures.make("stop")!.mechanicNote
        for part in ["Silverado", "P0300", "1.34 against a manufacturer limit of 0.75", "Please check before", "synthetic", "Fuel trims were not reported"] {
            XCTAssertTrue(note.localizedCaseInsensitiveContains(part), part)
        }
        XCTAssertTrue(ResultFixtures.make("ok")!.mechanicNote.contains("No codes stored"))
    }

    func testOldSavedScanDecodes() throws {
        let json = #"{"vehicle":{"id":"8C5B6C0E-58E2-4F31-9F0B-0B7C7E1D2A11","year":"2012","make":"Honda","model":"Accord"},"codes":[],"safetyRating":"safe","timestamp":0}"#
        let scan = try JSONDecoder().decode(ScanResult.self, from: Data(json.utf8))
        XCTAssertNil(scan.safetyMeaning)
        XCTAssertTrue(scan.differential.isEmpty)
    }

    func testRoundTripKeepsVerdictAndMeaning() throws {
        let scan = ResultFixtures.make("insufficient")!
        let copy = try JSONDecoder().decode(ScanResult.self, from: JSONEncoder().encode(scan))
        XCTAssertEqual(copy.safetyRating, .insufficientData)
        XCTAssertEqual(copy.safetyMeaning, scan.safetyMeaning)
    }
}

final class AssetTests: XCTestCase {
    func testSymbolsExist() {
        let names = SafetyRating.allCases.map(\.icon) + ServiceType.allCases.map(\.icon)
            + ["testtube.2", "arrow.up", "checkmark"]
        for name in names { XCTAssertNotNil(UIImage(systemName: name), name) }
    }

    func testColoursExist() {
        for name in ["AccentColor", "Page", "Ink", "Subtext", "Rule", "Tick", "Fill", "ZoneOK", "ZoneCaution", "ZoneStop"] {
            XCTAssertNotNil(UIColor(named: name), name)
        }
    }

    /// Text is at least 4.5 to 1 and marks that carry meaning 3 to 1, light and dark.
    func testContrast() {
        func channel(_ value: CGFloat) -> CGFloat { value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        func luminance(_ name: String, _ style: UIUserInterfaceStyle) -> CGFloat {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            let color = name == "white" ? UIColor.white : UIColor(named: name)!
            color.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&r, green: &g, blue: &b, alpha: &a)
            return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
        }
        func ratio(_ a: String, _ b: String, _ style: UIUserInterfaceStyle) -> CGFloat {
            let x = luminance(a, style), y = luminance(b, style)
            return (max(x, y) + 0.05) / (min(x, y) + 0.05)
        }
        for style in [UIUserInterfaceStyle.light, .dark] {
            for (text, ground) in [("Ink", "Page"), ("Subtext", "Page"), ("AccentColor", "Page"), ("white", "Fill")] {
                let value = ratio(text, ground, style)
                print("CONTRAST \(style == .dark ? "dark" : "light") \(text) on \(ground) \(String(format: "%.2f", value))")
                XCTAssertGreaterThanOrEqual(value, 4.5, "\(text) on \(ground)")
            }
            for zone in ["ZoneOK", "ZoneCaution", "ZoneStop"] {
                let value = ratio(zone, "Page", style)
                print("CONTRAST \(style == .dark ? "dark" : "light") \(zone) on Page \(String(format: "%.2f", value))")
                XCTAssertGreaterThanOrEqual(value, 3, zone)
            }
        }
    }
}

final class BrandTests: XCTestCase {
    func testMakesFindTheirMark() {
        for (make, mark) in [("Chevrolet", "chevrolet"), ("Chevy", "chevrolet"), ("CHEVROLET ", "chevrolet"), ("VW", "volkswagen"),
                             ("Volkswagen", "volkswagen"), ("Rolls-Royce", "rollsroyce"), ("Aston Martin", "astonmartin"),
                             ("MINI", "mini"), ("Ram", "ram"), ("audi", "audi"), ("Citro\u{EB}n", nil), ("Mercedes-Benz", nil),
                             ("Mercedes", nil), ("Buick", nil), ("", nil), ("Fordson", nil), ("Ram Air", nil)] as [(String, String?)] {
            XCTAssertEqual(Brand.mark(for: make), mark, make)
        }
    }

    func testEveryMarkInTheTableIsInTheApp() {
        XCTAssertEqual(Brand.tuning.count, 36)
        for name in Brand.tuning.keys {
            let image = UIImage(named: "Brands/\(name)")
            XCTAssertNotNil(image, name)
            XCTAssertEqual(image?.renderingMode, .alwaysTemplate, name)
        }
    }

    /// Every mark is close to the same size, and none is larger than its place.
    func testMarksLookTheSameSize() {
        for (name, tuning) in Brand.tuning {
            let width = 40 * tuning.scale * tuning.width, height = 40 * tuning.scale * tuning.height
            XCTAssertLessThanOrEqual(width, 47, name)
            XCTAssertLessThanOrEqual(height, 38, name)
            XCTAssertGreaterThanOrEqual((width * height).squareRoot(), 18, name)
        }
    }

    func testMarksAreNotInTheSharedNote() {
        XCTAssertFalse(ResultFixtures.make("stop")!.mechanicNote.contains("Brands"))
    }
}

final class ScanComparisonTests: XCTestCase {
    private func scan(_ codes: [String], daysAgo: Double, vehicle: VehicleInfo? = nil) -> ScanResult {
        ScanResult(vehicle: vehicle ?? VehicleInfo(year: "2025", make: "Audi", model: "A4"),
                   codes: codes.map { DTCCode(code: $0, description: "", severity: nil) }, safetyRating: .safe,
                   timestamp: Date(timeIntervalSince1970: 1_796_000_000 - daysAgo * 86_400))
    }

    func testPreviousIsTheNewestEarlierScanOfTheSameCar() {
        let now = scan([], daysAgo: 0)
        let other = scan(["P0300"], daysAgo: 1, vehicle: VehicleInfo(year: "2024", make: "Audi", model: "A4"))
        let older = scan(["P0171"], daysAgo: 9), newer = scan(["P0420"], daysAgo: 3), later = scan(["P0455"], daysAgo: -2)
        XCTAssertEqual(ScanComparison.previous(to: now, in: [later, other, older, newer, now])?.id, newer.id)
        XCTAssertNil(ScanComparison.previous(to: now, in: [now, later, other]))
    }

    func testATestScenarioIsNeverSetAgainstARealScan() {
        let now = scan([], daysAgo: 0)
        var synthetic = scan(["P0420"], daysAgo: 1)
        synthetic.isSynthetic = true
        XCTAssertNil(ScanComparison.previous(to: now, in: [synthetic]))
        var demo = scan(["P0420"], daysAgo: 1)
        demo.obdSource = "demo"
        XCTAssertNil(ScanComparison.previous(to: now, in: [demo]))
    }

    func testTheLineIsCountsOnly() {
        func line(_ then: [String], _ now: [String]) -> String {
            ScanComparison(then: scan(then, daysAgo: 1), now: scan(now, daysAgo: 0)).line
        }
        XCTAssertEqual(line(["P0420"], []), "1 code then, none now")
        XCTAssertEqual(line(["P0420", "P0300"], ["P0420"]), "2 codes then, 1 now")
        XCTAssertEqual(line([], ["P0420"]), "No codes then, 1 now")
        XCTAssertEqual(line([], []), "No codes then or now")
    }

    func testCodesAreSortedIntoBothThenAndNow() {
        let both = ScanComparison(then: scan(["P0420", "P0300"], daysAgo: 1), now: scan(["P0300", "P0171"], daysAgo: 0))
        XCTAssertEqual(both.stillStored, ["P0300"])
        XCTAssertEqual(both.noLongerStored, ["P0420"])
        XCTAssertEqual(both.newlyStored, ["P0171"])
    }
}

final class MotionTests: XCTestCase {
    func testTheWholeArrivalIsUnderItsLimit() {
        XCTAssertLessThan(Motion.arrivalLength, 1.6)
        for beat in [Motion.car, Motion.draw, Motion.sweep, Motion.light, Motion.words] + (0..<20).map(Motion.row) {
            XCTAssertLessThanOrEqual(beat.start + beat.length, Motion.arrivalLength + 0.001)
        }
    }

    func testTheNeedlePassesItsMarkALittleAndEndsOnIt() {
        let path = stride(from: 0.0, through: 1, by: 0.01).map(Motion.swing)
        XCTAssertEqual(path.first!, 0, accuracy: 0.001)
        XCTAssertEqual(path.last!, 1, accuracy: 0.001)
        XCTAssertGreaterThan(path.max()!, 1.02)
        XCTAssertLessThan(path.max()!, 1.08)
    }

    func testCuttingItShortLandsWhereItWasHeaded() {
        XCTAssertEqual(ArrivalClock(seconds: 0.2, skip: 1).value(0.1), 1)
        XCTAssertEqual(ArrivalClock(seconds: 0.2, skip: 0).value(0.1), 0.1)
    }

    func testAnArrivalPlaysOnceForEachResult() {
        let defaults = UserDefaults(suiteName: "MotionTests")!
        defaults.removePersistentDomain(forName: "MotionTests")
        let id = UUID()
        XCTAssertTrue(ArrivalLog.isFirst(id, defaults: defaults))
        XCTAssertFalse(ArrivalLog.isFirst(id, defaults: defaults))
        XCTAssertTrue(ArrivalLog.isFirst(UUID(), defaults: defaults))
        for _ in 0..<150 { _ = ArrivalLog.isFirst(UUID(), defaults: defaults) }
        XCTAssertLessThanOrEqual(defaults.stringArray(forKey: "resultsArrived")!.count, 100)
    }

    /// Any way the phone is held is level, and lying still draws nothing.
    func testTiltMeasuresFromHowThePhoneIsHeld() {
        let tilt = TiltSource()
        for _ in 0..<200 { tilt.move(0.3, -0.8) }
        XCTAssertEqual(tilt.x, 0, accuracy: 0.01)
        for _ in 0..<20 { tilt.move(0.5, -0.8) }
        XCTAssertGreaterThan(tilt.x, 0.2)
        XCTAssertLessThanOrEqual(tilt.x, 1)
        for _ in 0..<2000 { tilt.move(0.5, -0.8) }
        XCTAssertEqual(tilt.x, 0, accuracy: 0.1)
    }
}

@MainActor
final class VehiclePhotoTests: XCTestCase {
    private func image(_ width: Int, _ height: Int, car: CGRect?, shadow: CGRect? = nil, speck: CGRect? = nil) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            if let shadow { UIColor(white: 0, alpha: 0.25).setFill(); context.fill(shadow) }
            UIColor.blue.setFill()
            if let car { context.fill(car) }
            if let speck { context.fill(speck) }
        }
    }

    private let slot = CGSize(width: HeroMetrics.slotWidth, height: HeroMetrics.slotHeight)

    private func sources(_ url: String?) -> [URL] {
        var result = ResultFixtures.make("ok")!
        result.vehicleImageURL = url
        return VehiclePhoto.sources(for: result)
    }

    /// A photo that does not meet the standard is passed over for the next place to look.
    func testLoadUsesTheFirstPhotoThatMeetsTheStandard() async throws {
        let bad = sources(ResultFixtures.make("photo-bad")?.vehicleImageURL)
        let good = sources(ResultFixtures.make("photo")?.vehicleImageURL)
        guard case .photo = await VehiclePhoto.load(bad + good) else { return XCTFail("expected the second photo") }
        guard case .lettered = await VehiclePhoto.load(bad) else { return XCTFail("expected lettering") }
    }

    /// A tall car keeps its width and stands lower instead of covering the scale.
    func testATallCarIsGivenRoom() throws {
        let low = try XCTUnwrap(VehiclePhoto(image(1000, 500, car: CGRect(x: 50, y: 50, width: 900, height: 400))))
        XCTAssertEqual(HeroMetrics.extra(for: low), 0)
        let tall = try XCTUnwrap(VehiclePhoto(image(1000, 620, car: CGRect(x: 50, y: 50, width: 900, height: 500))))
        XCTAssertEqual(HeroMetrics.extra(for: tall), 380 * 500 / 900 - 182, accuracy: 1)
        let van = try XCTUnwrap(VehiclePhoto(image(1000, 800, car: CGRect(x: 100, y: 50, width: 800, height: 700))))
        XCTAssertEqual(HeroMetrics.extra(for: van), HeroMetrics.mostExtra)
        XCTAssertEqual(HeroMetrics.extra(for: nil), 0)
    }

    /// The car stays under the middle of the scale.
    func testSlotFitsUnderTheScale() {
        XCTAssertLessThan(HeroMetrics.slotWidth, ScaleMeasure.width)
        let roof = HeroMetrics.baseline + HeroMetrics.mostExtra - HeroMetrics.slotHeight
        XCTAssertGreaterThan(roof, ScaleMeasure.center.y - ScaleMeasure.radius + ScaleMeasure.needle.inner)
        XCTAssertLessThan(HeroMetrics.baseline, ScaleMeasure.height)
    }

    /// A cut-out is given a shadow; a photo that has one is not given another.
    func testOnlyPhotosWithoutAShadowAreGivenOne() throws {
        let car = CGRect(x: 100, y: 100, width: 800, height: 350)
        let cut = try XCTUnwrap(VehiclePhoto(image(1000, 600, car: car)))
        XCTAssertFalse(cut.hasOwnShadow)
        XCTAssertNotNil(cut.shadow)
        let shaded = image(1000, 600, car: car, shadow: CGRect(x: 60, y: 420, width: 880, height: 90))
        XCTAssertTrue(try XCTUnwrap(VehiclePhoto(shaded)).hasOwnShadow)
        XCTAssertNil(try XCTUnwrap(VehiclePhoto(shaded)).shadow)
        XCTAssertNotNil(try XCTUnwrap(VehiclePhoto(shaded, isOwners: true)).shadow)
    }

    /// The shadow follows the line from the lowest point of one side to the other.
    func testGroundLineRunsAlongTheBottomOfTheCar() {
        let car = CGRect(x: 200, y: 100, width: 600, height: 300)
        let picture = image(1000, 600, car: car)
        let line = VehiclePhoto.groundLine(picture, car: VehiclePhoto.carBounds(picture)!)
        XCTAssertGreaterThanOrEqual(line.count, 2)
        for point in line { XCTAssertEqual(point.y, 400 / 600, accuracy: 0.01) }
        XCTAssertEqual(line.first!.x, 0.2, accuracy: 0.01)
        XCTAssertEqual(line.last!.x, 0.8, accuracy: 0.01)
    }

    func testTheOwnersPhotoComesFirst() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CarPhotoStore(directory: folder), id = UUID()
        XCTAssertNil(VehiclePhoto.ownerPhoto(of: id, in: store))
        XCTAssertNil(VehiclePhoto.ownerPhoto(of: nil, in: store))
        try image(1200, 760, car: CGRect(x: 120, y: 300, width: 960, height: 448)).pngData()!.write(to: store.file(for: id))
        let file = try XCTUnwrap(VehiclePhoto.ownerPhoto(of: id, in: store))
        let result = ResultFixtures.make("photo")!
        let sources = VehiclePhoto.sources(for: result, owner: file)
        XCTAssertEqual(sources.first, file)
        XCTAssertEqual(sources.count, 2)
        guard case .photo(let first) = await VehiclePhoto.load(sources, owner: file) else { return XCTFail("expected the owner's photo") }
        XCTAssertEqual(first.image.size.width, 1200)
        // A newer picture at the same place is seen.
        try await Task.sleep(for: .seconds(1.1))
        try image(1200, 700, car: CGRect(x: 120, y: 200, width: 960, height: 448)).pngData()!.write(to: file)
        guard case .photo(let second) = await VehiclePhoto.load(sources, owner: file) else { return XCTFail("expected the new photo") }
        XCTAssertEqual(second.image.size.height, 700)
    }

    /// Every fixture is about one car only, and says it is synthetic.
    @MainActor
    func testEveryFixtureIsAboutItsOwnCarAndSynthetic() throws {
        func strings(_ value: Any) -> [String] {
            switch value {
            case let text as String: [text]
            case let list as [Any]: list.flatMap(strings)
            case let fields as [String: Any]: fields.values.flatMap(strings)
            default: []
            }
        }
        let results = try ResultFixtures.names.map { try XCTUnwrap(ResultFixtures.make($0), $0) }
        func words(_ vehicle: VehicleInfo) -> [String] {
            // The make, the model's own name and the engine: words no other car's report would use.
            var words: [String] = [vehicle.make, vehicle.engine ?? ""]
            words += vehicle.make.split(separator: "-").map(String.init)
            words += vehicle.model.split(separator: " ").prefix(1).map(String.init)
            return words.filter { $0.count > 1 }
        }
        let every = Set(results.flatMap { words($0.vehicle) })
        XCTAssertTrue(every.isSuperset(of: ["Chevrolet", "Silverado", "Audi", "A4", "Buick", "Enclave", "Mercedes", "Sprinter", "Honda", "Accord", "5.3L V8"]))
        for (name, result) in zip(ResultFixtures.names, results) {
            XCTAssertTrue(result.isSynthetic, name)
            XCTAssertEqual(result.obdSource, ResultFixtures.source, name)
            XCTAssertEqual(result.engine, result.vehicle.engine, name)
            let own = Set(words(result.vehicle))
            let text = strings(try JSONSerialization.jsonObject(with: JSONEncoder().encode(result)))
            for word in every.subtracting(own) {
                let whole = try NSRegularExpression(pattern: "\\b\(NSRegularExpression.escapedPattern(for: word))\\b", options: .caseInsensitive)
                for line in text where UUID(uuidString: line) == nil && !line.hasPrefix("file:")
                    && whole.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                    XCTFail("\(name) names \(word): \(line)")
                }
            }
        }
    }

    func testCarsMatchByVINWhenBothHaveOne() {
        var a = VehicleInfo(year: "2025", make: "Audi", model: "A4"), b = a
        XCTAssertTrue(a.isSameCar(as: b))
        a.vin = "WAUFIXTURE0000001"
        XCTAssertTrue(a.isSameCar(as: b))
        b.vin = "WAUFIXTURE0000002"
        XCTAssertFalse(a.isSameCar(as: b))
        b = VehicleInfo(year: "2024", make: "Audi", model: "A4 Prestige"); b.vin = "waufixture0000001"
        XCTAssertTrue(a.isSameCar(as: b))
    }

    /// A photo that comes back after the screen has moved on to another scan is dropped.
    @MainActor
    func testALatePhotoForAnotherScanDoesNotLand() async {
        let turn = PhotoTurn(), first = UUID(), second = UUID()
        async let late = turn.load(for: first) {
            try? await Task.sleep(for: .milliseconds(150))
            return .lettered
        }
        try? await Task.sleep(for: .milliseconds(30))
        let now = await turn.load(for: second) { .lettered }
        XCTAssertNotNil(now)
        let dropped = await late
        XCTAssertNil(dropped)
        let cancelled = Task { await turn.load(for: second) { try? await Task.sleep(for: .seconds(5)); return .lettered } }
        cancelled.cancel()
        let none = await cancelled.value
        XCTAssertNil(none)
    }

    @MainActor
    func testTheSavedVehicleOfAScan() {
        let result = ResultFixtures.make("ok")!
        let other = SavedVehicle(vehicle: VehicleInfo(year: "2025", make: "Audi", model: "Q5"), dateAdded: .now, lastScanned: .now)
        let same = SavedVehicle(vehicle: result.vehicle, dateAdded: .now, lastScanned: .now)
        XCTAssertNil([other].vehicle(of: result))
        XCTAssertEqual([other, same].vehicle(of: result)?.id, same.id)
        let scanned = SavedVehicle(vehicle: VehicleInfo(year: "2025", make: "Audi", model: "A4"), dateAdded: .now, lastScanned: .now, lastScanResult: result)
        XCTAssertEqual([other, same, scanned].vehicle(of: result)?.id, scanned.id)
    }

    /// The car itself, in slot coordinates.
    private func placedCar(_ image: UIImage) throws -> CGRect {
        let photo = try XCTUnwrap(VehiclePhoto(image))
        let frame = VehiclePhoto.frame(imageSize: image.size, car: photo.car, slot: slot)
        return CGRect(x: frame.minX + photo.car.minX * frame.width, y: frame.minY + photo.car.minY * frame.height,
                      width: photo.car.width * frame.width, height: photo.car.height * frame.height)
    }

    func testEveryCarHasTheSameWidthAndGroundLineWhateverItsMargins() throws {
        let sources = [image(1000, 500, car: CGRect(x: 50, y: 50, width: 900, height: 400)),
                       image(2000, 1500, car: CGRect(x: 900, y: 200, width: 900, height: 400)),
                       image(1200, 900, car: CGRect(x: 100, y: 450, width: 600, height: 340)),
                       image(1791, 727, car: CGRect(x: 30, y: 20, width: 1700, height: 680))]
        for source in sources {
            let car = try placedCar(source)
            XCTAssertEqual(car.width, slot.width, accuracy: 1)
            XCTAssertEqual(car.midX, slot.width / 2, accuracy: 1)
            XCTAssertEqual(car.maxY, slot.height, accuracy: 1)
            XCTAssertGreaterThanOrEqual(car.minY, -1)
        }
    }

    func testFaintShadowAndSpecksDoNotMoveTheGroundLine() throws {
        let car = CGRect(x: 100, y: 100, width: 800, height: 350)
        let clean = try placedCar(image(1000, 600, car: car))
        let messy = try placedCar(image(1000, 600, car: car, shadow: CGRect(x: 60, y: 440, width: 880, height: 100),
                                        speck: CGRect(x: 500, y: 570, width: 3, height: 3)))
        XCTAssertEqual(messy.maxY, clean.maxY, accuracy: 1)
        XCTAssertEqual(messy.width, clean.width, accuracy: 1)
    }

    /// A shadow that runs off the picture is faded there, and the car stays where it was.
    func testAShadowCutOffByThePictureDoesNotMoveTheCar() throws {
        let car = CGRect(x: 100, y: 100, width: 800, height: 350)
        let clean = try placedCar(image(1000, 500, car: car))
        let cut = image(1000, 500, car: car, shadow: CGRect(x: 60, y: 420, width: 880, height: 80))
        let placed = try placedCar(cut)
        XCTAssertEqual(placed.maxY, clean.maxY, accuracy: 1)
        XCTAssertEqual(placed.midX, clean.midX, accuracy: 1)
        XCTAssertEqual(placed.width, clean.width, accuracy: 1)
        let photo = try XCTUnwrap(VehiclePhoto(cut))
        XCTAssertTrue(photo.hasOwnShadow)
        // Nothing of the shadow is left on the picture's last row or column.
        let faded = try XCTUnwrap(photo.image.cgImage)
        let context = try XCTUnwrap(CGContext(data: nil, width: faded.width, height: faded.height, bitsPerComponent: 8, bytesPerRow: faded.width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(faded, in: CGRect(x: 0, y: 0, width: faded.width, height: faded.height))
        let pixels = try XCTUnwrap(context.data).bindMemory(to: UInt8.self, capacity: faded.width * faded.height * 4)
        func alpha(_ x: Int, _ y: Int) -> UInt8 { pixels[(y * faded.width + x) * 4 + 3] }
        XCTAssertLessThan(alpha(500, faded.height - 1), 8)
        XCTAssertGreaterThan(alpha(500, 440), 40)
    }

    /// A car too tall for the slot stays on the ground line and inside it.
    func testTallCarKeepsTheGroundLine() throws {
        let car = try placedCar(image(1000, 800, car: CGRect(x: 100, y: 50, width: 800, height: 700)))
        XCTAssertEqual(car.maxY, slot.height, accuracy: 1)
        XCTAssertEqual(car.height, slot.height, accuracy: 1)
        XCTAssertLessThan(car.width, slot.width)
    }

    func testBoundsFollowTheCar() throws {
        let bounds = try XCTUnwrap(VehiclePhoto.carBounds(image(800, 400, car: CGRect(x: 200, y: 100, width: 400, height: 200))))
        XCTAssertEqual(bounds.minX, 0.25, accuracy: 0.01)
        XCTAssertEqual(bounds.minY, 0.25, accuracy: 0.01)
        XCTAssertEqual(bounds.maxX, 0.75, accuracy: 0.01)
        XCTAssertEqual(bounds.maxY, 0.75, accuracy: 0.01)
        XCTAssertNil(VehiclePhoto.carBounds(image(800, 400, car: nil)))
    }

    func testAcceptanceRule() {
        func centred(_ width: Int, _ height: Int) -> UIImage {
            image(width, height, car: CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        }
        XCTAssertTrue(VehiclePhoto.isAcceptable(centred(1791, 727)))  // the A4 photo's shape
        XCTAssertFalse(VehiclePhoto.isAcceptable(image(1791, 727, car: CGRect(x: 0, y: 0, width: 1791, height: 727))))
        XCTAssertFalse(VehiclePhoto.isAcceptable(centred(300, 200)))
        XCTAssertFalse(VehiclePhoto.isAcceptable(centred(600, 900)))
        XCTAssertNil(VehiclePhoto(image(1791, 727, car: nil)))        // transparent, but there is no car
    }

    func testLoadingHoldsTheSlotAndNoPhotoGoesStraightToLettering() {
        for url in [nil, ""] as [String?] {
            guard case .lettered = VehiclePhoto.initialPhase(sources(url)) else { return XCTFail("expected lettering") }
        }
        guard case .loading = VehiclePhoto.initialPhase(sources("https://example.invalid/never-loaded.png")) else {
            return XCTFail("expected an empty slot")
        }
    }

    func testStandInPhotosLoadOnlyWhenTheyMeetTheStandard() async throws {
        for (name, accepted) in [("photo", true), ("photo-margins", true), ("photo-bad", false)] {
            let url = try XCTUnwrap(ResultFixtures.make(name)?.vehicleImageURL)
            XCTAssertTrue(url.hasPrefix("file:"))
            let phase = await VehiclePhoto.load(sources(url))
            switch phase {
            case .photo: XCTAssertTrue(accepted, name)
            case .lettered: XCTAssertFalse(accepted, name)
            case .loading: XCTFail(name)
            }
        }
        // Once seen, a photo appears at once.
        let url = ResultFixtures.make("photo")?.vehicleImageURL
        _ = await VehiclePhoto.load(sources(url))
        guard case .photo = VehiclePhoto.initialPhase(sources(url)) else {
            return XCTFail("expected the cached photo")
        }
    }

    func testNameParts() {
        var vehicle = VehicleInfo(year: "2025", make: "Audi", model: "A4")
        XCTAssertEqual(vehicle.yearAndMake, "2025 Audi")
        XCTAssertEqual(vehicle.modelAndTrim, "A4")
        vehicle.trim = "Prestige"
        XCTAssertEqual(vehicle.modelAndTrim, "A4 Prestige")
        XCTAssertEqual(VehicleInfo(year: "", make: "Audi", model: "").yearAndMake, "Audi")
    }
}

final class HeroTests: XCTestCase {
    private func metrics(_ width: CGFloat = 402, _ height: CGFloat = 778, large: Bool = false, still: Bool = false, extra: CGFloat = 0, rest: CGFloat = 64) -> HeroMetrics {
        HeroMetrics(width: width, height: height, isLargeText: large, reduceMotion: still, isLettered: false, extra: extra, rest: rest)
    }

    /// Drawn bottom of the car and top of the scale, on the page.
    private func drawn(_ m: HeroMetrics, _ scrolled: CGFloat) -> (top: CGFloat, baseline: CGFloat, left: CGFloat, right: CGFloat) {
        let place = m.place(scrolled)
        let baseline = m.rest - scrolled + m.baseline + place.offset.height
        let radius = (HeroMetrics.baseline + m.extra - ScaleMeasure.center.y + ScaleMeasure.radius) * m.unit * place.scale
        let center = m.width / 2 + place.offset.width
        return (baseline - radius, baseline, center - m.slot.width * place.scale / 2, center + m.slot.width * place.scale / 2)
    }

    private func title(_ m: HeroMetrics, _ scrolled: CGFloat) -> (top: CGFloat, left: CGFloat, bottom: CGFloat) {
        let natural = m.rest + m.height + HeroMetrics.wordsGap - scrolled
        let place = m.title(top: natural, size: 32)
        let top = natural + place.offset.height
        return (top, Measure.margin + place.offset.width, top + 32 * 1.2 * place.scale)
    }

    func testAtRestNothingIsMoved() {
        XCTAssertEqual(metrics().place(0), .init(scale: 1, offset: .zero))
        XCTAssertEqual(metrics().title(top: 400, size: 32), .init(scale: 1, offset: .zero))
        XCTAssertEqual(metrics().barFormed(0), 0)
    }

    func testItEndsInTheBarAndStaysThere() {
        for m in [metrics(), metrics(390, 700), metrics(560, 1000), metrics(700, 340), metrics(extra: 44), metrics(large: true, rest: 160)] {
            for scrolled in [m.rest + m.height, 900, 5000] as [CGFloat] {
                let car = drawn(m, scrolled)
                XCTAssertEqual(car.right - car.left, HeroMetrics.miniCar, accuracy: 0.01)
                XCTAssertEqual(car.left, Measure.margin, accuracy: 0.01)
                XCTAssertEqual(car.baseline, HeroMetrics.barBaseline, accuracy: 0.01)
                XCTAssertGreaterThanOrEqual(car.top, 0)
            }
        }
    }

    /// Never above the screen's own top, so never under the status bar, and never past an edge.
    func testItNeverReachesTheStatusBarOrAnEdge() {
        for m in [metrics(), metrics(390, 700), metrics(560, 1000), metrics(extra: 44), metrics(large: true, rest: 160)] {
            for scrolled in stride(from: CGFloat(0), through: 900, by: 2) {
                let car = drawn(m, scrolled)
                XCTAssertGreaterThanOrEqual(car.top, 0, "\(scrolled)", file: #filePath)
                XCTAssertGreaterThanOrEqual(car.left, -0.5, "\(scrolled)")
                XCTAssertLessThanOrEqual(car.right, m.width + 0.5, "\(scrolled)")
            }
        }
    }

    /// The car stays above the verdict until the verdict has stepped aside.
    func testTheCarAndTheVerdictNeverOverlap() {
        for m in [metrics(), metrics(390, 700), metrics(extra: 44), metrics(rest: 92)] {
            for scrolled in stride(from: CGFloat(0), through: 900, by: 2) {
                let car = drawn(m, scrolled), words = title(m, scrolled)
                XCTAssertTrue(words.top >= car.baseline || words.left >= car.right + 4, "\(scrolled)")
            }
        }
    }

    /// No jump: a point of scrolling never moves anything far.
    func testEveryMoveIsContinuous() {
        let m = metrics()
        for scrolled in stride(from: CGFloat(-120), through: 900, by: 1) {
            let a = drawn(m, scrolled), b = drawn(m, scrolled + 1)
            XCTAssertLessThan(abs(a.baseline - b.baseline), 2.5, "\(scrolled)")
            XCTAssertLessThan(abs(a.left - b.left), 2.5, "\(scrolled)")
            XCTAssertLessThan(abs(a.right - b.right), 3, "\(scrolled)")
            let c = title(m, scrolled), d = title(m, scrolled + 1)
            XCTAssertLessThan(abs(c.top - d.top), 2.5, "\(scrolled)")
            XCTAssertLessThan(abs(c.left - d.left), 4, "\(scrolled)")
        }
    }

    func testTheVerdictEndsInTheBarAndStaysThere() {
        for scrolled in [420, 900, 5000] as [CGFloat] {
            let words = title(metrics(), scrolled)
            XCTAssertEqual(words.left, Measure.margin + HeroMetrics.miniCar + HeroMetrics.miniGap, accuracy: 0.01)
            XCTAssertEqual((words.top + words.bottom) / 2, HeroMetrics.bar / 2, accuracy: 0.5)
        }
    }

    /// A scroll never stops with the verdict half way to the bar, unless the report is too short.
    func testScrollsRestClearOfTheTurn() {
        let m = metrics()
        for target in stride(from: CGFloat(0), through: 900, by: 10) {
            let end = m.resting(target, longest: 1000)
            XCTAssertTrue(end <= m.turning.lowerBound || end >= m.turning.upperBound, "\(target)")
            XCTAssertLessThanOrEqual(abs(end - target), 54, "\(target)")
            XCTAssertEqual(m.resting(target, longest: 200), target)
        }
        XCTAssertEqual(m.barFormed(m.turning.upperBound), 1, accuracy: 0.01)
        XCTAssertEqual(m.barFormed(m.turning.lowerBound), 0)
        // The same where the verdict does not travel: a scroll never ends with the bar half faded in.
        for still in [metrics(still: true), metrics(large: true, rest: 160)] {
            for target in stride(from: CGFloat(0), through: 900, by: 10) {
                let end = still.resting(target, longest: 1000)
                XCTAssertTrue(still.barFormed(end) == 0 || still.barFormed(end) == 1, "\(target)")
            }
            XCTAssertEqual(still.barRuled(30), 1)
            XCTAssertEqual(still.barRuled(0), 0)
        }
        XCTAssertEqual(m.barRuled(30), 0)
    }

    func testReduceMotionMovesNothing() {
        let m = metrics(still: true)
        for scrolled in [-50, 0, 200, 900] as [CGFloat] {
            XCTAssertEqual(m.place(scrolled), .init(scale: 1, offset: .zero))
            XCTAssertEqual(m.title(top: 60 - scrolled, size: 32), .init(scale: 1, offset: .zero))
        }
        XCTAssertEqual(m.barFormed(900), 1)
    }

    func testLargeTextShrinksTheHero() {
        XCTAssertLessThan(metrics(large: true).unit, metrics().unit)
        XCTAssertFalse(metrics(large: true).titleTravels)
    }

    /// At the largest text sizes no word is wider than its line.
    func testNoWordIsBroken() {
        let text = "Random/Multiple Cylinder Misfire manufacturer's recommendations"
        for face in Face.allCases where face != .verdict {
            for line in [CGFloat(346), 300] {
                let size = face.size(for: text, lineWidth: line, typeSize: .accessibility5)
                for word in text.split(separator: " ") {
                    let width = (String(word) as NSString).size(withAttributes: [.font: face.uiFont(size: size)]).width
                    XCTAssertLessThanOrEqual(width, line, "\(face) \(word)")
                }
            }
        }
        for rating in SafetyRating.allCases {
            let size = Face.verdict.size(for: rating.title, lineWidth: 346, typeSize: .accessibility5)
            for word in rating.title.split(separator: " ") {
                XCTAssertLessThanOrEqual((String(word) as NSString).size(withAttributes: [.font: Face.verdict.uiFont(size: size)]).width, 346)
            }
        }
    }

    func testTextGrowsWithDynamicType() {
        for face in Face.allCases {
            XCTAssertGreaterThan(face.scaledSize(.accessibility3), face.scaledSize(.large), "\(face)")
            XCTAssertEqual(face.size(for: "x", lineWidth: 10, typeSize: .large), face.scaledSize(.large))
        }
    }
}
