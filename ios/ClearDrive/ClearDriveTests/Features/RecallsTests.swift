//
//  RecallsTests.swift
//  ClearDriveTests
//

import XCTest
@testable import ClearDrive

private struct FakeFetcher: RecallsFetching {
    var handler: @Sendable (URLRequest) throws -> (Data, Int)
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let (data, status) = try handler(request)
        return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

private func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }

private func okBody(_ count: Int) -> Data {
    let results = (0..<count).map { ["NHTSACampaignNumber": "SYNTH-\($0)", "Component": "SYNTHETIC \($0)", "Summary": "SYNTHETIC summary"] }
    return json(["status": "ok", "source": "NHTSA test source", "retrieved_at": "2027-01-02T03:04:05+00:00",
                 "count": count, "results": results])
}

@MainActor
final class RecallsTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "RecallsTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func client(_ handler: @escaping @Sendable (URLRequest) throws -> (Data, Int)) -> RecallsClient {
        RecallsClient(baseURL: { "https://server.test" }, fetcher: FakeFetcher(handler: handler))
    }

    private func model(_ client: RecallsClient, carID: String = "car-1") -> RecallsModel {
        RecallsModel(carID: carID, year: "1999", make: "Synthmake", model: "Samplemodel",
                     client: client, cache: RecallsCache(directory: directory))
    }

    // MARK: client

    func testRequestCarriesOnlyMakeModelYear() throws {
        let request = try XCTUnwrap(client { _ in (Data(), 200) }.request(make: "Synth make", model: "Sample/model", year: "1999"))
        let parts = try XCTUnwrap(URLComponents(url: request.url!, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.path, "/recalls")
        XCTAssertEqual(Set((parts.queryItems ?? []).map(\.name)), ["make", "model", "year"])
        XCTAssertEqual(parts.queryItems?.first { $0.name == "model" }?.value, "Sample/model")
        XCTAssertFalse(request.url!.absoluteString.lowercased().contains("vin"))
    }

    func testOkWithRecords() async {
        let outcome = await client { _ in (okBody(3), 200) }.fetch(make: "Synthmake", model: "Samplemodel", year: "1999")
        guard case .answered(let snapshot) = outcome else { return XCTFail("expected an answer") }
        XCTAssertEqual(snapshot.records.count, 3)
        XCTAssertEqual(snapshot.records[0].campaign, "SYNTH-0")
        XCTAssertEqual(snapshot.source, "NHTSA test source")
        XCTAssertEqual(snapshot.retrievedAt, RecallsClient.parseDate("2027-01-02T03:04:05+00:00"))
    }

    func testOkWithNoneIsAnAnswer() async {
        let outcome = await client { _ in (okBody(0), 200) }.fetch(make: "a", model: "b", year: "1999")
        guard case .answered(let snapshot) = outcome else { return XCTFail("expected an answer") }
        XCTAssertTrue(snapshot.records.isEmpty)
    }

    func testEveryFailureIsUnavailableNeverNone() async {
        let bodies: [(String, @Sendable (URLRequest) throws -> (Data, Int))] = [
            ("404 server without the endpoint", { _ in (Data("{\"detail\":\"Not Found\"}".utf8), 404) }),
            ("500", { _ in (okBody(2), 500) }),
            ("transport error", { _ in throw URLError(.notConnectedToInternet) }),
            ("not json", { _ in (Data("<html>".utf8), 200) }),
            ("empty body", { _ in (Data(), 200) }),
            ("status unavailable", { _ in (json(["status": "unavailable", "source": "x", "retrieved_at": "x", "count": NSNull(), "results": NSNull()]), 200) }),
            ("ok but results null", { _ in (json(["status": "ok", "count": 0, "results": NSNull()]), 200) }),
            ("ok but results missing", { _ in (json(["status": "ok", "count": 0]), 200) }),
            ("count disagrees", { _ in (json(["status": "ok", "count": 5, "results": []]), 200) }),
            ("count missing", { _ in (json(["status": "ok", "results": []]), 200) }),
            ("unknown status", { _ in (json(["status": "maybe", "count": 0, "results": []]), 200) }),
            ("array at top", { _ in (json([1, 2]), 200) }),
        ]
        for (name, handler) in bodies {
            let outcome = await client(handler).fetch(make: "a", model: "b", year: "1999")
            XCTAssertEqual(outcome, .unavailable, name)
        }
    }

    // MARK: cache

    func testCacheKeepsAnswerPerCarAndRejectsOtherDetails() {
        let cache = RecallsCache(directory: directory)
        cache.save(FeatureFixtures.snapshot(2), carID: "car-1")
        cache.save(FeatureFixtures.snapshot(0), carID: "car-2")
        XCTAssertEqual(cache.snapshot(carID: "car-1", make: "synthmake", model: "Samplemodel", year: "1999")?.records.count, 2)
        XCTAssertEqual(cache.snapshot(carID: "car-2", make: "Synthmake", model: "Samplemodel", year: "1999")?.records.count, 0)
        XCTAssertNil(cache.snapshot(carID: "car-1", make: "Synthmake", model: "Samplemodel", year: "2000"), "another model year")
        XCTAssertNil(cache.snapshot(carID: "car-3", make: "Synthmake", model: "Samplemodel", year: "1999"))
        cache.remove(carID: "car-1")
        XCTAssertNil(cache.snapshot(carID: "car-1", make: "Synthmake", model: "Samplemodel", year: "1999"))
        XCTAssertNotNil(cache.snapshot(carID: "car-2", make: "Synthmake", model: "Samplemodel", year: "1999"))
    }

    func testCacheSurvivesANewInstanceAndRoundTripsDates() {
        let one = FeatureFixtures.snapshot(1)
        RecallsCache(directory: directory).save(one, carID: "c")
        XCTAssertEqual(RecallsCache(directory: directory).snapshot(carID: "c", make: "Synthmake", model: "Samplemodel", year: "1999"), one)
    }

    func testCorruptCacheFileIsIgnored() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: RecallsCache(directory: directory).url)
        XCTAssertNil(RecallsCache(directory: directory).snapshot(carID: "c", make: "a", model: "b", year: "1"))
    }

    // MARK: states

    func testListThenNone() async {
        let m = model(client { _ in (okBody(2), 200) })
        XCTAssertEqual(m.state, .loading)
        await m.load()
        guard case .list(let snapshot) = m.state else { return XCTFail("\(m.state)") }
        XCTAssertEqual(snapshot.records.count, 2)

        let none = model(client { _ in (okBody(0), 200) }, carID: "car-2")
        await none.load()
        guard case .none = none.state else { return XCTFail("\(none.state)") }
    }

    func testBaselineBeforeServerIsDeployedIsCouldNotCheck() async {
        let m = model(client { _ in (Data("{\"detail\":\"Not Found\"}".utf8), 404) })
        await m.load()
        XCTAssertEqual(m.state, .couldNotCheck(.unreachable))
    }

    func testFailureAfterAnAnswerShowsTheSavedCopyWithItsDate() async {
        let good = model(client { _ in (okBody(2), 200) })
        await good.load()
        guard case .list(let first) = good.state else { return XCTFail() }

        let offline = model(client { _ in throw URLError(.notConnectedToInternet) })
        await offline.load()
        guard case .offline(let saved) = offline.state else { return XCTFail("\(offline.state)") }
        XCTAssertEqual(saved.retrievedAt, first.retrievedAt)
        XCTAssertEqual(saved.records.count, 2)
    }

    func testSavedNoneStaysNoneWhenOffline() async {
        await model(client { _ in (okBody(0), 200) }).load()
        let offline = model(client { _ in throw URLError(.timedOut) })
        await offline.load()
        guard case .offline(let saved) = offline.state else { return XCTFail() }
        XCTAssertTrue(saved.records.isEmpty)
    }

    func testMissingDetailsIsCouldNotCheckWithoutAsking() async {
        let m = RecallsModel(carID: "x", year: "", make: "Synthmake", model: "Samplemodel",
                             client: client { _ in XCTFail("asked the server"); return (Data(), 200) },
                             cache: RecallsCache(directory: directory))
        await m.load()
        XCTAssertEqual(m.state, .couldNotCheck(.missingDetails))
    }

    func testFixedModelNeverLoads() async {
        let m = RecallsModel(fixed: .loading, year: "1999", make: "a", model: "b")
        await m.load()
        XCTAssertEqual(m.state, .loading)
    }

    // MARK: wording

    func testWordingNeverSaysYourCarHasOrHasNoRecall() {
        var all = [RecallsWording.heading, RecallsWording.none, RecallsWording.couldNot, RecallsWording.vinNote,
                   RecallsWording.none(for: "1999 Synthmake Samplemodel"),
                   RecallsWording.listLead(count: 1, car: "x"), RecallsWording.listLead(count: 4, car: "x"),
                   RecallsWording.couldNot(for: .unreachable), RecallsWording.couldNot(for: .missingDetails),
                   RecallsWording.offline(date: "d"), RecallsWording.source("s", date: "d")]
        all.append(RecallsWording.vinLink)
        let banned = ["your car has", "no open recall", "has no recall", "no recalls on your", "is safe", "recall free", "recall-free", "fixed"]
        for text in all {
            for phrase in banned { XCTAssertFalse(text.lowercased().contains(phrase), "\(text) contains \(phrase)") }
        }
        XCTAssertEqual(RecallsWording.heading, "Recalls issued for this model and year")
        XCTAssertTrue(RecallsWording.couldNot(for: .unreachable).contains("does not mean none were issued"))
    }

    func testVINLinkIsPlainNHTSAAddressWithoutAnyVIN() {
        let url = RecallsWording.vinURL
        XCTAssertEqual(url.host, "www.nhtsa.gov")
        XCTAssertEqual(url.path, "/recalls")
        XCTAssertNil(url.query)
        XCTAssertFalse(url.absoluteString.contains(FeatureFixtures.vehicle.vin!))
    }

    func testNoneWordingIsAboutTheModelYear() {
        let text = RecallsWording.none(for: "1999 Synthmake Samplemodel")
        XCTAssertTrue(text.contains("model year, not about one car"))
    }

    func testNoneUnderThisNameIsItsOwnAnswer() {
        let body = Data(#"{"status":"unavailable","source":"NHTSA","retrieved_at":"2026-12-01T00:00:00+00:00","count":null,"results":null,"reason":"none_under_this_name"}"#.utf8)
        XCTAssertEqual(RecallsClient.interpret(body, make: "Audi", model: "A4", year: "2025", fallbackDate: .now), .noneUnderThisName)
        let other = Data(#"{"status":"unavailable","count":null,"results":null,"reason":"timeout"}"#.utf8)
        XCTAssertEqual(RecallsClient.interpret(other, make: "Audi", model: "A4", year: "2025", fallbackDate: .now), .unavailable)
        XCTAssertTrue(RecallsWording.couldNot(for: .noneUnderThisName).hasPrefix("NHTSA lists none under this name. Check your VIN."))
        XCTAssertNotEqual(RecallsWording.heading(for: .noneUnderThisName), RecallsWording.none)
    }

    func testTheReportDateIsARealDate() throws {
        func record(_ date: String?) throws -> RecallRecord {
            try JSONDecoder().decode(RecallRecord.self, from: JSONSerialization.data(withJSONObject: date.map { ["ReportReceivedDate": $0] } ?? [:]))
        }
        XCTAssertEqual(try record("25/09/2024").reportDateText, "Sep 25, 2024")
        XCTAssertEqual(try record("31/02/2024").reportDateText, "31/02/2024", "Not a date: as it was sent")
        XCTAssertEqual(try record("soon").reportDateText, "soon")
        XCTAssertNil(try record(nil).reportDateText)
    }
}
