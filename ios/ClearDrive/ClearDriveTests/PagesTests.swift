//
//  PagesTests.swift
//  ClearDriveTests
//
//  What the quieter pages work out apart from how they look: where the 17 characters stand, what
//  is asked about, the year on the scale, months, the mileage ruler.
//

import XCTest
@testable import ClearDrive

final class VINCellsTests: XCTestCase {
    func testSeventeenPlacesInOrderInsideTheLine() {
        for width in [320.0, 358, 402, 516] {
            let place = VINCellPlace(width: width, isSplit: false)
            let xs = (0..<17).map { place.center($0).x }
            XCTAssertEqual(xs, xs.sorted())
            XCTAssertGreaterThanOrEqual(xs[0] - place.cell / 2, -0.01)
            XCTAssertLessThanOrEqual(xs[16] + place.cell / 2, width + 0.01)
            for index in 1..<17 {
                let step = xs[index] - xs[index - 1]
                XCTAssertEqual(step, VINCellPlace.starts.contains(index) ? place.cell + place.gap : place.cell, accuracy: 0.01)
            }
        }
    }

    func testTheLargestTextTakesTwoLinesOfNineAndEight() {
        let place = VINCellPlace(width: 358, isSplit: true)
        XCTAssertEqual(Set((0..<9).map { place.center($0).y }).count, 1)
        XCTAssertEqual(Set((9..<17).map { place.center($0).y }).count, 1)
        XCTAssertLessThan(place.center(8).y, place.center(9).y)
        XCTAssertTrue((0..<17).allSatisfy { place.center($0).x > 0 && place.center($0).x < 358 })
        XCTAssertGreaterThan(place.font, VINCellPlace(width: 358, isSplit: false).font)
    }

    func testAFingerFindsItsCharacter() {
        for isSplit in [false, true] {
            let place = VINCellPlace(width: 358, isSplit: isSplit)
            for index in 0..<17 { XCTAssertEqual(place.index(at: place.center(index)), index) }
        }
    }

    func testOnlyWhatIsInDoubtIsAskedAbout() {
        let good = VINRules.judge(ExampleVIN.northAmericaX).status
        XCTAssertTrue(VINQuestion.all(good).isEmpty)
        XCTAssertTrue(VINCells.doubtful(good).isEmpty)

        let o = VINRules.judge(VINRules.replacing(ExampleVIN.northAmericaX, at: 5, with: "O")).status
        XCTAssertEqual(VINQuestion.all(o), [VINQuestion(index: 5, read: "O", maybe: "0")])
        XCTAssertEqual(VINQuestion.all(o)[0].position, 6)
        XCTAssertEqual(VINCells.doubtful(o), [5])

        let digit = VINRules.judge(VINRules.replacing(ExampleVIN.northAmericaX, at: 8, with: "5")).status
        let asked = VINQuestion.all(digit)
        XCTAssertLessThanOrEqual(asked.count, 3)
        guard case .checkDigitMismatch(_, _, let alternatives) = digit else { return XCTFail() }
        XCTAssertEqual(VINCells.doubtful(digit), alternatives.isEmpty ? [8] : Set(alternatives.map(\.index)))

        let odd = VINRules.judge(VINRules.replacing(ExampleVIN.northAmericaX, at: 5, with: "*")).status
        XCTAssertTrue(VINQuestion.all(odd).isEmpty, "nothing is guessed for a mark that is not a letter or a number")
        XCTAssertEqual(VINCells.doubtful(odd), [5])
    }

    func testALetterAndANumberAreToldApartAloud() {
        XCTAssertEqual(VINQuestion.name("O"), "the letter O")
        XCTAssertEqual(VINQuestion.name("0"), "the number 0")
    }

    func testTheOpeningIsInsideTheViewfinder() {
        for width in [320.0, 402, 744] {
            let size = CGSize(width: width, height: VINFinderMeasure.height)
            XCTAssertTrue(CGRect(origin: .zero, size: size).contains(VINFinderMeasure.opening(in: size)))
        }
    }
}

final class LogbookPageTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))! }

    private func entry(_ date: Date, _ amount: Decimal?, _ code: String = "USD") -> LogEntry {
        LogEntry(kind: .expense, category: .other, date: date, cost: amount.map { Money(amount: $0, currencyCode: code) })
    }

    func testThisYearAddsOnlyThisYearAndNeverTwoCurrencies() {
        let entries = [entry(day(2026, 1, 1), 10.5), entry(day(2026, 11, 30), 20), entry(day(2025, 12, 31), 400), entry(day(2026, 5, 2), 7, "EUR"), entry(day(2026, 6, 1), nil)]
        XCTAssertEqual(LogbookMath.spent(inYearOf: day(2026, 12, 1), entries, calendar: calendar), ["USD": 30.5, "EUR": 7])
        XCTAssertEqual(LogbookMath.spent(inYearOf: day(2024, 1, 1), entries, calendar: calendar), [:])
    }

    func testNoAmountIsNoSumNotZero() {
        XCTAssertEqual(LogbookMath.spent(inYearOf: day(2026, 6, 1), [entry(day(2026, 6, 1), nil)], calendar: calendar), [:])
    }

    func testMonthsAreNewestFirstAndKeepEveryEntry() {
        let entries = [entry(day(2026, 11, 20), 5), entry(day(2026, 11, 2), 6), entry(day(2026, 3, 9), nil), entry(day(2025, 11, 9), 1)]
        let months = LogbookMath.byMonth(entries, calendar: calendar)
        XCTAssertEqual(months.map { calendar.dateComponents([.year, .month], from: $0.start) },
                       [DateComponents(year: 2026, month: 11), DateComponents(year: 2026, month: 3), DateComponents(year: 2025, month: 11)])
        XCTAssertEqual(months.flatMap(\.entries).map(\.id), entries.map(\.id))
        XCTAssertEqual(months.map(\.spent), [["USD": 11], [:], ["USD": 1]])
        XCTAssertEqual(LogbookMath.months(withEntriesInYearOf: day(2026, 12, 1), entries, calendar: calendar), [3, 11])
    }

    func testTheNeedleStandsAtToday() {
        XCTAssertEqual(YearPlace.share(of: day(2026, 1, 1), calendar: calendar), 0, accuracy: 0.002)
        XCTAssertEqual(YearPlace.share(of: day(2026, 7, 2), calendar: calendar), 0.5, accuracy: 0.002)
        XCTAssertEqual(YearPlace.share(of: day(2026, 12, 31), calendar: calendar), 1, accuracy: 0.003)
        XCTAssertEqual(YearPlace.angle(0), 212)
        XCTAssertEqual(YearPlace.angle(2), 328)
        XCTAssertEqual(YearPlace.ticks.map(\.angle), YearPlace.ticks.map(\.angle).sorted())
        XCTAssertEqual(Set(YearPlace.ticks.map(\.month)), Set(1...12))
        XCTAssertEqual(YearPlace.ticks.filter(\.isFirst).map(\.month), Array(1...12))
    }

    func testAnAmountIsShownAsMoneyWhenItIsChanged() {
        let us = LogbookUnits(locale: Locale(identifier: "en_US"))
        XCTAssertEqual(LogEntryDraft(editing: entry(day(2026, 1, 1), 47.9), units: us).amountText, "47.90")
        XCTAssertEqual(LogEntryDraft(editing: entry(day(2026, 1, 1), 40), units: us).amountText, "40")
    }
}

@MainActor
final class FormPagesTests: XCTestCase {
    func testTheRulerGoesWithTheFingerAndStopsAtItsEnds() async {
        XCTAssertEqual(OdometerTravel.value(from: 47_832, dragged: -8), 47_842)
        XCTAssertEqual(OdometerTravel.value(from: 47_832, dragged: 8), 47_822)
        XCTAssertEqual(OdometerTravel.value(from: 5, dragged: 4_000), 0)
        XCTAssertEqual(OdometerTravel.value(from: 999_990, dragged: -4_000), OdometerTravel.most)
        XCTAssertEqual(OdometerTravel.most, MileageField.mostMiles)
        XCTAssertEqual(OdometerTravel.marks(around: 47_832, width: 320), [47_600, 47_700, 47_800, 47_900, 48_000, 48_100])
        XCTAssertEqual(OdometerTravel.marks(around: 0, width: 160).first, 0)
    }

    func testServicesByYearAddOnlyWrittenCosts() async {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        func record(_ year: Int, _ month: Int, _ cost: Double?) -> ServiceRecord {
            ServiceRecord(type: .oilChange, date: calendar.date(from: DateComponents(year: year, month: month, day: 4))!, mileage: 1, notes: nil, cost: cost)
        }
        let records = [record(2025, 3, 10), record(2026, 2, nil), record(2026, 8, 84.5), record(2024, 1, nil)]
        let years = ServiceYear.all(records, calendar: calendar)
        XCTAssertEqual(years.map(\.year), [2026, 2025, 2024])
        XCTAssertEqual(years.map(\.spent), [84.5, 10, nil])
        XCTAssertEqual(years[0].records.map(\.id), [records[2].id, records[1].id])
    }

    func testEveryPrivacyLineIsSaidAndOpensToItsWords() async {
        let items = [SupportContent.staysOnPhone, SupportContent.serverKeeps, SupportContent.notCollected] + SupportContent.sentToServer + SupportContent.permissions
        for item in items {
            XCTAssertFalse(SupportContent.line(item).isEmpty, item.title)
            XCTAssertLessThan(SupportContent.line(item).count, 52, item.title)
            XCTAssertFalse(item.body.isEmpty)
        }
        XCTAssertTrue(SupportContent.line(SupportContent.serverKeeps).contains("keep"), "that the server may keep a scan is said before anything is opened")
    }

    func testRecallWordsAreAboutTheModelYear() async {
        let note = RecallsWording.listNote(car: "1999 Synthmake Samplemodel")
        XCTAssertTrue(note.contains("model year"))
        XCTAssertTrue(note.contains("depends on its VIN"))
        XCTAssertFalse(note.lowercased().contains("your car has"))
    }

    func testFixturesSayTheyAre() async {
        XCTAssertTrue(PageFixtures.note.contains("not a real car"))
        XCTAssertTrue(PageFixtures.recalls(3).records.allSatisfy { ($0.component ?? "").contains("SYNTHETIC") && ($0.summary ?? "").contains("Not a real recall") })
        XCTAssertTrue(PageFixtures.recalls(3).source.contains("not NHTSA"))
        XCTAssertEqual(VINRules.judge(PageFixtures.vin).status, .accepted(.verified))
    }
}
