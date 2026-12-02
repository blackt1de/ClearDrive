//
//  SampleCarTests.swift
//  ClearDriveTests
//

import SwiftUI
import UIKit
import XCTest
@testable import ClearDrive

/// Counts every request the app's shared session would make, and answers none.
private final class RequestCounter: URLProtocol {
    nonisolated(unsafe) static var requests: [URL] = []
    override class func canInit(with request: URLRequest) -> Bool {
        if let url = request.url, url.scheme != "file" { requests.append(url) }
        return request.url?.scheme != "file"
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}

@MainActor
final class SampleCarTests: XCTestCase {
    private func json() throws -> [String: Any] {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "sample_car", withExtension: "json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func edited(_ change: (inout [String: Any], inout [String: Any]) -> Void) throws -> Data {
        var all = try json()
        var result = try XCTUnwrap(all["result"] as? [String: Any])
        change(&all, &result)
        all["result"] = result
        return try JSONSerialization.data(withJSONObject: all)
    }

    func testTheFileSaysWhereItCameFrom() throws {
        let car = try SampleCar.load()
        XCTAssertFalse(car.source.isEmpty)
        XCTAssertFalse(car.verifiedBy.isEmpty)
        XCTAssertEqual(car.verifiedAt, "2026-11-30")
        XCTAssertTrue(car.synthetic)
        XCTAssertTrue(car.result.isSynthetic)
        XCTAssertTrue(car.result.isSampleCar)
    }

    func testTheCarIsOneNobodyMakes() throws {
        let vehicle = try SampleCar.load().result.vehicle
        XCTAssertEqual(vehicle.displayName, "Sample sedan")
        XCTAssertNil(vehicle.vin)
        XCTAssertNil(Brand.mark(for: vehicle.make))
        for make in Brand.tuning.keys { XCTAssertFalse(vehicle.displayName.lowercased().contains(make), make) }
        XCTAssertTrue(vehicle.isSampleCar)
    }

    func testNothingRealIsMadeUp() throws {
        let result = try SampleCar.load().result
        for text in [result.repairCost, result.knownIssues, result.ownerReports, result.serviceRecommendations] {
            XCTAssertEqual(text, SampleCar.unavailable)
        }
        for text in HistorySearch.texts(result) {
            XCTAssertFalse(text.contains("$"), text)
            let words = HistorySearch.words(text)
            for word in ["recall", "recalls", "tsb", "bulletin", "dealer"] { XCTAssertFalse(words.contains(word), text) }
        }
        XCTAssertNil(result.scanId, "no ratings can be sent for it")
        XCTAssertNil(result.vehicleImageURL)
    }

    /// What the sample leaves out stays out: a missing reading is nil, not zero.
    func testMissingIsMissing() throws {
        let car = try SampleCar.load()
        XCTAssertNil(car.result.mileage)
        XCTAssertNil(car.advanced.permanent)
        XCTAssertEqual(car.advanced.pending, [])
        XCTAssertNil(car.advanced.raw)
        XCTAssertNil(car.advanced.readings.first { $0.name.hasPrefix("Short-term") }?.value)
        XCTAssertNil(car.advanced.tests.first { $0.name.hasPrefix("Oxygen") }?.passed)
        // Both parts of the sample agree.
        XCTAssertEqual(car.advanced.stored, car.result.codes.map(\.code))
        for test in car.advanced.tests {
            guard let measured = test.measured, let limit = test.limit else { continue }
            XCTAssertEqual(test.passed, measured <= limit, test.name)
        }
    }

    func testAllTwelveSectionsAreThere() throws {
        let result = try SampleCar.load().result
        for text in [result.safetyMeaning, result.dontPanic, result.likelyCauses, result.symptoms, result.ifIgnored, result.quickChecks,
                     result.diyFix, result.urgency, result.repairCost, result.serviceRecommendations, result.knownIssues, result.ownerReports] {
            XCTAssertFalse(try XCTUnwrap(text).isEmpty)
        }
    }

    func testAnUnmarkedSampleIsRefused() throws {
        XCTAssertThrowsError(try SampleCar.decode(edited { all, _ in all["synthetic"] = false }))
        XCTAssertThrowsError(try SampleCar.decode(edited { _, result in result["isSynthetic"] = false }))
        XCTAssertThrowsError(try SampleCar.decode(edited { _, result in result["obdSource"] = "ELM327" }))
        XCTAssertThrowsError(try SampleCar.decode(edited { _, result in result["scanId"] = 4 }))
        XCTAssertThrowsError(try SampleCar.decode(edited { _, result in result["vehicle"] = ["year": "2014", "make": "Toyota", "model": "Land Cruiser"] }))
        XCTAssertThrowsError(try SampleCar.decode(Data("{}".utf8))) { XCTAssertEqual($0 as? SampleCar.Failure, .unreadable) }
        // Called a sample, and not marked as one.
        for mark in [["model": "Sample sedan"], ["model": "Sample sedan", "isSample": false], ["model": "Sample sedan", "isSample": true]] as [[String: Any]] {
            XCTAssertThrowsError(try SampleCar.decode(edited { _, result in
                result["vehicle"] = ["id": UUID().uuidString, "year": "", "make": ""].merging(mark) { $1 }
            }))
        }
        XCTAssertNoThrow(try SampleCar.decode(edited { _, _ in }))
    }

    /// What a car is called does not make it the sample, and a name does not hide the sample either.
    func testTheSampleIsKnownByItsMarkNotItsName() async throws {
        var named = VehicleInfo(year: "", make: "", model: "Sample sedan")
        XCTAssertEqual(named.displayName, "Sample sedan")
        XCTAssertFalse(named.isSampleCar)
        named.isSample = true
        XCTAssertTrue(named.isSampleCar)
        var sample = try SampleCar.load().result.vehicle
        sample.model = "Something else"
        XCTAssertTrue(sample.isSampleCar)
        sample.isSample = nil
        XCTAssertTrue(sample.isSampleCar, "by its own id")
        XCTAssertTrue(try JSONDecoder().decode(VehicleInfo.self, from: JSONEncoder().encode(try SampleCar.load().result.vehicle)).isSampleCar)
        // A car saved before the mark was made reads as it did, and nothing new is written into it.
        let old = try JSONDecoder().decode(VehicleInfo.self, from: Data(#"{"id":"5A3B1E00-0000-4000-8000-000000000009","year":"2014","make":"Toyota","model":"Land Cruiser"}"#.utf8))
        XCTAssertFalse(old.isSampleCar)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(old), as: UTF8.self).contains("isSample"))
        // An owner's car of that name is kept.
        let defaults = UserDefaults(suiteName: "SampleNameTests")!
        defaults.removePersistentDomain(forName: "SampleNameTests")
        defer { defaults.removePersistentDomain(forName: "SampleNameTests") }
        let store = VehicleStore(defaults: defaults, photos: CarPhotoStore(directory: .temporaryDirectory.appending(path: "SampleNameTests")))
        store.saveVehicle(VehicleInfo(year: "", make: "", model: "Sample sedan"))
        XCTAssertEqual(store.savedVehicles.count, 1)
        store.saveVehicle(try SampleCar.load().result.vehicle)
        XCTAssertEqual(store.savedVehicles.count, 1)
    }

    func testAMissingFileFailsInWords() {
        XCTAssertThrowsError(try SampleCar.load(from: Bundle(for: SampleCarTests.self))) { XCTAssertEqual($0 as? SampleCar.Failure, .missing) }
    }

    // MARK: Kept nowhere, sent nowhere

    func testTheMarkSurvivesBeingStored() throws {
        let result = try SampleCar.load().result
        let copy = try JSONDecoder().decode(ScanResult.self, from: JSONEncoder().encode(result))
        XCTAssertTrue(copy.isSampleCar)
        let real = ScanResult.preview
        XCTAssertEqual([copy, real].withoutSample.map(\.id), [real.id])
        XCTAssertEqual([copy].withoutSample.count, 0)
    }

    func testWhatIsSharedSaysSample() throws {
        let note = try SampleCar.load().result.mechanicNote
        XCTAssertTrue(note.hasPrefix("Sample sedan"))
        XCTAssertTrue(note.contains("synthetic data, not a real vehicle"))
    }

    func testASampleIsNeverSetAgainstAnything() throws {
        let sample = try SampleCar.load().result
        var other = ScanResult(vehicle: sample.vehicle, codes: [], safetyRating: .safe, timestamp: sample.timestamp.addingTimeInterval(-500))
        other.isSynthetic = true
        other.obdSource = "Synthetic fixture"
        XCTAssertEqual(ScanPair.refusal(sample, other), .sample)
        XCTAssertNil(ScanComparison.previous(to: sample, in: [other]))
        XCTAssertNil(ScanPair.partner(of: other, in: [sample]))
    }

    func testVisitingChangesNothingAndLeavesNothing() async throws {
        let app = UserDefaults(suiteName: "SampleCarTests")!
        app.removePersistentDomain(forName: "SampleCarTests")
        defer { app.removePersistentDomain(forName: "SampleCarTests") }
        let real = VehicleStore(defaults: app, photos: CarPhotoStore(directory: .temporaryDirectory.appending(path: "SampleCarTests")))
        real.addScanResult(.preview)
        let keep = UUID()
        _ = ArrivalLog.isFirst(keep, defaults: app)
        let before = NSDictionary(dictionary: app.persistentDomain(forName: "SampleCarTests") ?? [:])

        let visit = try SampleVisit()
        XCTAssertTrue(visit.store.savedVehicles.isEmpty)
        XCTAssertTrue(visit.store.scanHistory.isEmpty)
        _ = ArrivalLog.isFirst(visit.car.result.id, defaults: app)
        visit.store.addScanResult(visit.car.result)
        visit.leave(app: app)

        XCTAssertEqual(NSDictionary(dictionary: app.persistentDomain(forName: "SampleCarTests") ?? [:]), before)
        XCTAssertTrue(try SampleVisit().store.scanHistory.isEmpty, "the next visit starts empty")
        visit.leave(app: app)
    }

    func testEveryAnswerComesFromThePhone() async throws {
        URLProtocol.registerClass(RequestCounter.self)
        defer { URLProtocol.unregisterClass(RequestCounter.self) }
        RequestCounter.requests = []
        // The counter works.
        _ = try? await URLSession.shared.data(from: URL(string: "https://counter.invalid/")!)
        XCTAssertFalse(RequestCounter.requests.isEmpty)
        RequestCounter.requests = []

        let api = SampleAPIClient()
        let answer = try await api.askFollowUp(question: "Can I drive?", context: [:], history: [])
        XCTAssertEqual(answer, SampleAPIClient.answer)
        _ = try? await api.submitFeedback(scanId: 1, rating: "good")
        _ = try? await api.checkHealth()
        _ = try? await api.connectOBD()
        try? await api.disconnectOBD()
        _ = try? await api.getLiveData()
        _ = try? await api.checkOBDStatus()
        _ = try? await api.readVIN()
        _ = try? await api.decodeVIN("x")
        _ = try? await api.getTrims(year: "", make: "", model: "")
        _ = try? await api.getVehicleImage(year: "", make: "", model: "", trim: "")
        _ = try? await api.listScenarios()
        _ = try? await api.interpretScenario("x")
        _ = try? await api.performFullScan(vehicle: .empty)
        XCTAssertEqual(RequestCounter.requests, [])
    }

    /// The real screen, on a window, for long enough to load what it loads.
    func testShowingTheSampleMakesNoRequest() async throws {
        URLProtocol.registerClass(RequestCounter.self)
        defer { URLProtocol.unregisterClass(RequestCounter.self) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        RequestCounter.requests = []
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: SampleCarView())
        window.isHidden = false
        window.layoutIfNeeded()
        try await Task.sleep(for: .seconds(3))
        XCTAssertEqual(RequestCounter.requests, [])
        window.isHidden = true
        window.rootViewController = nil
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(ArrivalLog.hasSeen(SampleCar.id), "leaving it removes it")
    }
}
