//
//  VINScanTests.swift
//  ClearDriveTests
//
//  Every VIN here is a public example from standards documentation or an obvious dummy. None is
//  any person's car.
//

import UIKit
import XCTest
@testable import ClearDrive

/// Public example VINs. EXAMPLES ONLY: not any owner's vehicle.
enum ExampleVIN {
    /// The check-digit worked example in public documentation (X check digit).
    static let northAmericaX = "1M8GDM9AXKP042788"
    /// A widely published Honda example, check digit X.
    static let northAmericaX2 = "1HGBH41JXMN109186"
    /// Eleven ones: a dummy whose check digit is 1.
    static let allOnes = "11111111111111111"
    /// A published Japanese example (first character J): outside North America.
    static let japan = "JH4KA7561PC008269"
}

final class VINRulesTests: XCTestCase {
    func testPublishedExamplesPassTheCheckDigit() {
        for vin in [ExampleVIN.northAmericaX, ExampleVIN.northAmericaX2, ExampleVIN.allOnes] {
            XCTAssertEqual(VINRules.judge(vin).status, .accepted(.verified), vin)
        }
    }

    func testCheckDigitValues() {
        XCTAssertEqual(VINRules.checkDigit(of: ExampleVIN.northAmericaX), "X")
        XCTAssertEqual(VINRules.checkDigit(of: ExampleVIN.allOnes), "1")
        XCTAssertNil(VINRules.checkDigit(of: "TOO SHORT"))
        XCTAssertNil(VINRules.checkDigit(of: "1M8GDM9AXKP04278O"), "O is not a VIN character")
    }

    func testOtherRegionsAreAcceptedWithANoteNotChecked() {
        XCTAssertFalse(VINRules.isNorthAmerican(ExampleVIN.japan))
        XCTAssertEqual(VINRules.judge(ExampleVIN.japan).status, .accepted(.notCheckedOutsideNorthAmerica))
        // Even a wrong ninth character is not judged outside North America.
        let altered = VINRules.replacing(ExampleVIN.japan, at: 8, with: "9")
        XCTAssertEqual(VINRules.judge(altered).status, .accepted(.notCheckedOutsideNorthAmerica))
    }

    func testWrongCheckDigitIsRefusedNotFixed() {
        let wrong = VINRules.replacing(ExampleVIN.northAmericaX, at: 8, with: "5")
        let judged = VINRules.judge(wrong)
        XCTAssertEqual(judged.text, wrong, "the text is never changed")
        guard case .checkDigitMismatch(let expected, let found, _) = judged.status else { return XCTFail("\(judged.status)") }
        XCTAssertEqual(expected, "X")
        XCTAssertEqual(found, "5")
    }

    func testLengthIsReportedNotGuessed() {
        XCTAssertEqual(VINRules.judge("").status, .empty)
        XCTAssertEqual(VINRules.judge("1M8GDM9AX").status, .tooShort(9))
        XCTAssertEqual(VINRules.judge(ExampleVIN.northAmericaX + "1").status, .tooLong(18))
    }

    func testSeparatorsAndCaseAreIgnoredButNothingElse() {
        XCTAssertEqual(VINRules.normalize(" 1m8g-dm9a xkp0\n42788 "), ExampleVIN.northAmericaX)
        // A stray symbol is kept so it can be pointed out, not dropped.
        XCTAssertEqual(VINRules.normalize("1M8#GDM9AXKP042788"), "1M8#GDM9AXKP042788")
        guard case .tooLong = VINRules.judge("1M8#GDM9AXKP042788").status else { return XCTFail() }
    }

    func testIOAndQAreAskedAboutAndNeverReplaced() {
        for (letter, digit) in [("O", "0"), ("I", "1"), ("Q", "0")] {
            let text = VINRules.replacing(ExampleVIN.allOnes, at: 4, with: Character(letter))
            let judged = VINRules.judge(text)
            XCTAssertEqual(judged.text, text, "\(letter) stays as read")
            guard case .badCharacters(let issues) = judged.status else { return XCTFail("\(letter): \(judged.status)") }
            XCTAssertEqual(issues, [VINRules.LetterIssue(index: 4, found: Character(letter), probably: Character(digit))])
            XCTAssertEqual(issues.first?.position, 5)
        }
    }

    func testSymbolsAreBadWithNoGuess() {
        let judged = VINRules.judge(VINRules.replacing(ExampleVIN.allOnes, at: 2, with: "#"))
        guard case .badCharacters(let issues) = judged.status else { return XCTFail() }
        XCTAssertNil(issues.first?.probably)
    }

    func testLookAlikeSuggestionsAreOnlyOffered() {
        let base = "1G1YY22G965109669"
        let valid = VINRules.replacing(base, at: 8, with: VINRules.checkDigit(of: base)!)
        XCTAssertEqual(VINRules.judge(valid).status, .accepted(.verified))
        // Index 14 is a 6. Read as a G, the check digit fails, and the 6 is offered back.
        let swapped = VINRules.replacing(valid, at: 14, with: "G")
        let judged = VINRules.judge(swapped)
        guard case .checkDigitMismatch(_, _, let alternatives) = judged.status else { return XCTFail("\(judged.status)") }
        XCTAssertTrue(alternatives.contains(.init(index: 14, from: "G", to: "6")), "\(alternatives)")
        XCTAssertEqual(judged.text, swapped, "the text itself is not changed")
        XCTAssertEqual(alternatives.first { $0.index == 14 }?.position, 15)
    }

    func testGroupingIsThreeFiveOneEight() {
        XCTAssertEqual(VINRules.grouped(ExampleVIN.northAmericaX), ["1M8", "GDM9A", "X", "KP042788"])
        XCTAssertEqual(VINRules.grouped("ABC"), ["ABC"])
    }
}

final class VINFinderTests: XCTestCase {
    func testFindsAVINOnItsOwnLine() {
        let found = VINFinder.candidates(in: ["MADE IN USA", ExampleVIN.northAmericaX, "GVWR 4500"])
        XCTAssertEqual(found.first?.text, ExampleVIN.northAmericaX)
        XCTAssertEqual(found.first?.status, .accepted(.verified))
    }

    func testStripsALabelAndSpaces() {
        XCTAssertEqual(VINFinder.candidates(in: ["VIN: 1M8GD M9AX KP042788"]).first?.text, ExampleVIN.northAmericaX)
    }

    func testJoinsAVINBrokenOverTwoLines() {
        XCTAssertEqual(VINFinder.candidates(in: ["1M8GDM9AX", "KP042788"]).first?.text, ExampleVIN.northAmericaX)
    }

    func testPicksTheReadingWhoseCheckDigitWorks() {
        let wrongRead = VINRules.replacing(ExampleVIN.northAmericaX, at: 12, with: "8")
        let found = VINFinder.candidates(in: [wrongRead, ExampleVIN.northAmericaX])
        XCTAssertEqual(found.first?.text, ExampleVIN.northAmericaX, "the reading that checks out comes first")
        XCTAssertEqual(found.count, 2)
    }

    func testAWindowInsideLongTextNeedsAValidCheckDigit() {
        XCTAssertEqual(VINFinder.candidates(in: ["SERIAL NUMBER " + ExampleVIN.northAmericaX + " REV B"]).first?.text, ExampleVIN.northAmericaX)
        XCTAssertTrue(VINFinder.candidates(in: ["SOME LONG LABEL TEXT WITH NO VEHICLE NUMBER IN IT AT ALL"]).isEmpty)
    }

    func testAMisreadLetterIsKeptAsReadSoItCanBeAsked() {
        let misread = VINRules.replacing(ExampleVIN.northAmericaX, at: 5, with: "O")
        let candidate = VINFinder.candidates(in: [misread]).first
        XCTAssertEqual(candidate?.text, misread)
        guard case .badCharacters = candidate?.status else { return XCTFail() }
    }

    func testNothingFoundIsEmpty() {
        XCTAssertTrue(VINFinder.candidates(in: []).isEmpty)
        XCTAssertTrue(VINFinder.candidates(in: ["Hello", "12345"]).isEmpty)
    }
}

/// Real on-device text recognition on text drawn into pictures.
final class VINRecognitionTests: XCTestCase {
    static func picture(_ lines: [String], pointSize: CGFloat = 54, size: CGSize = CGSize(width: 1400, height: 520)) -> CGImage {
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let font = UIFont.monospacedSystemFont(ofSize: pointSize, weight: .bold)
            var y: CGFloat = 40
            for line in lines {
                (line as NSString).draw(at: CGPoint(x: 40, y: y), withAttributes: [.font: font, .foregroundColor: UIColor.black])
                y += pointSize * 1.8
            }
        }
        return image.cgImage!
    }

    func testReadsAVINFromARenderedPicture() throws {
        let image = Self.picture(["VIN: \(ExampleVIN.northAmericaX)", "GVWR 4500 LBS"])
        let lines = try VINTextRecognizer.lines(in: image)
        XCTAssertFalse(lines.isEmpty, "the reader saw no text")
        let found = VINFinder.candidates(in: lines)
        XCTAssertEqual(found.first?.text, ExampleVIN.northAmericaX, "lines: \(lines)")
        XCTAssertEqual(found.first?.status, .accepted(.verified))
    }

    func testReadsASecondExampleOnTwoLines() throws {
        let image = Self.picture([String(ExampleVIN.northAmericaX2.prefix(9)), String(ExampleVIN.northAmericaX2.dropFirst(9))])
        let found = VINFinder.candidates(in: try VINTextRecognizer.lines(in: image))
        XCTAssertEqual(found.first?.text, ExampleVIN.northAmericaX2)
    }

    func testAPictureWithoutAVINFindsNone() throws {
        let image = Self.picture(["TIRE PRESSURE", "FRONT 35 PSI"])
        XCTAssertTrue(VINFinder.candidates(in: try VINTextRecognizer.lines(in: image)).isEmpty)
    }

    func testPhotoDataIsDecodedUprightInMemory() throws {
        let image = Self.picture(["1"])
        let data = UIImage(cgImage: image).pngData()!
        let decoded = try XCTUnwrap(VINTextRecognizer.image(from: data, longestSide: 700))
        XCTAssertEqual(max(decoded.width, decoded.height), 700)
        XCTAssertNil(VINTextRecognizer.image(from: Data([1, 2, 3])))
    }
}

@MainActor
final class VINScanModelTests: XCTestCase {
    func testTypedVINIsJudgedAsTyped() async {
        let model = VINScanModel()
        model.choose(.typed)
        model.typed = "1m8g dm9a xkp 042788"
        XCTAssertTrue(model.canUse)
        XCTAssertEqual(model.result, ScannedVIN(vin: ExampleVIN.northAmericaX, checkDigit: .verified))
        model.typed = "1M8GDM9AXKP04278"
        XCTAssertFalse(model.canUse)
        XCTAssertNil(model.result)
    }

    func testOtherRegionReturnsWithItsNote() async {
        let model = VINScanModel()
        model.choose(.typed)
        model.typed = ExampleVIN.japan
        XCTAssertEqual(model.result?.checkDigit, .notCheckedOutsideNorthAmerica)
    }

    func testMisreadLetterBlocksUntilThePersonChooses() async {
        let model = VINScanModel()
        model.ingestPhoto([VINRules.replacing(ExampleVIN.allOnes, at: 3, with: "I")])
        XCTAssertEqual(model.found?.text, "111I1111111111111")
        XCTAssertFalse(model.canUse, "an I cannot be used as read")
        XCTAssertEqual(model.found?.text, "111I1111111111111", "still not replaced")
        model.apply(index: 3, to: "1")
        XCTAssertEqual(model.found?.text, ExampleVIN.allOnes)
        XCTAssertTrue(model.canUse)
        XCTAssertEqual(model.result?.checkDigit, .verified)
    }

    func testMismatchNeedsAnExplicitYes() async {
        let model = VINScanModel()
        let wrong = VINRules.replacing(ExampleVIN.northAmericaX, at: 8, with: "5")
        model.ingestPhoto([wrong])
        XCTAssertFalse(model.canUse)
        model.useAnywayAfterMismatch()
        XCTAssertTrue(model.canUse)
        XCTAssertEqual(model.result, ScannedVIN(vin: wrong, checkDigit: .mismatchAcceptedByPerson))
        // Changing a character takes the yes back.
        model.apply(index: 8, to: "X")
        XCTAssertEqual(model.result?.checkDigit, .verified)
    }

    func testCameraNeedsTwoFramesThatAgree() async {
        let model = VINScanModel()
        model.ingestFrame([ExampleVIN.northAmericaX])
        XCTAssertNil(model.found, "one frame is not enough")
        model.ingestFrame([VINRules.replacing(ExampleVIN.northAmericaX, at: 12, with: "8")])
        XCTAssertNil(model.found, "a different reading restarts the count")
        model.ingestFrame([ExampleVIN.northAmericaX])
        XCTAssertNil(model.found)
        model.ingestFrame([ExampleVIN.northAmericaX])
        XCTAssertEqual(model.found?.text, ExampleVIN.northAmericaX)
    }

    func testPhotoWithNoVINSaysSoInPlainWords() async {
        let model = VINScanModel()
        model.ingestPhoto(["FRONT 35 PSI"])
        XCTAssertNil(model.found)
        XCTAssertNotNil(model.notice)
        XCTAssertTrue(model.notice!.contains("No VIN found"))
        model.couldNotReadPhoto()
        XCTAssertTrue(model.notice!.contains("could not be opened"))
    }

    func testSwitchingWayKeepsTheTextToFixByHand() async {
        let model = VINScanModel()
        model.ingestPhoto([VINRules.replacing(ExampleVIN.allOnes, at: 3, with: "O")])
        model.typed = model.found!.text
        model.choose(.typed)
        XCTAssertEqual(model.current?.text, "111O1111111111111")
    }
}
