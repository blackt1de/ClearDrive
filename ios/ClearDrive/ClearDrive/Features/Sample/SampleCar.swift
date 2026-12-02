//
//  SampleCar.swift
//  ClearDrive
//
//  A made-up car with a made-up scan, so the app can be seen without an adapter. It comes from
//  one file in the app, calls nothing, and is kept nowhere. Its vehicle is one nobody makes,
//  and it states no recall, bulletin, price or known issue.
//

import Foundation

struct SampleCar: Decodable {
    /// What the sample's scans say their readings came from. No real reader uses it.
    static let marker = "Sample car"
    static let id = UUID(uuidString: "5A3B1E00-0000-4000-8000-5A3B1ECA0001")!
    static let vehicleID = UUID(uuidString: "5A3B1E00-0000-4000-8000-5A3B1ECA0002")!
    /// Stands where a real report has something the sample must not make up.
    static let unavailable = "Unavailable in the sample"

    let source: String
    let verifiedBy: String
    let verifiedAt: String
    let synthetic: Bool
    let result: ScanResult
    let advanced: Advanced

    enum CodingKeys: String, CodingKey {
        case source, synthetic, result, advanced
        case verifiedBy = "verified_by", verifiedAt = "verified_at"
    }

    /// What Advanced would show. A missing part is nil, never empty.
    struct Advanced: Decodable {
        struct Reading: Decodable, Identifiable {
            let name: String
            var value: Double?
            var unit: String?
            var text: String?
            var id: String { name }
        }

        struct Monitor: Decodable, Identifiable {
            let name: String
            let state: String?
            var id: String { name }
        }

        struct Test: Decodable, Identifiable {
            let name: String
            let measured: Double?
            let limit: Double?
            let unit: String
            let passed: Bool?
            var id: String { name }
        }

        let readings: [Reading]
        let stored: [String]?
        let pending: [String]?
        let permanent: [String]?
        let readiness: [Monitor]
        let tests: [Test]
        let freeze: [Reading]
        let raw: [String]?
    }

    enum Failure: Error, Equatable { case missing, unreadable, notMarked }

    /// Opens the sample. Anything not plainly marked as the sample is refused.
    static func load(from bundle: Bundle = .main) throws -> SampleCar {
        guard let url = bundle.url(forResource: "sample_car", withExtension: "json") else { throw Failure.missing }
        return try decode(Data(contentsOf: url))
    }

    static func decode(_ data: Data) throws -> SampleCar {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let car = try? decoder.decode(SampleCar.self, from: data) else { throw Failure.unreadable }
        guard car.synthetic, car.result.isSynthetic, car.result.id == id, car.result.obdSource == marker,
              car.result.scanId == nil, car.result.vehicle.vin == nil, car.result.vehicleImageURL == nil,
              car.result.vehicle.isSample == true, car.result.vehicle.id == vehicleID,
              car.result.vehicle.displayName.contains("Sample") else { throw Failure.notMarked }
        return car
    }
}

extension ScanResult {
    /// The sample car's scan, or anything made from it. Nothing that keeps, compares, backs up,
    /// prints or notifies may take one without saying so.
    var isSampleCar: Bool { id == SampleCar.id || obdSource == SampleCar.marker }
}

extension VehicleInfo {
    /// Said by the sample's own file, never by what a car is called.
    var isSampleCar: Bool { isSample == true || id == SampleCar.vehicleID }
}

extension Array where Element == ScanResult {
    /// Without the sample, for anything that keeps or compares scans.
    var withoutSample: [ScanResult] { filter { !$0.isSampleCar } }
}

/// Follow-up questions and ratings need the server; the sample never calls it.
final class SampleAPIClient: APIClient {
    static let answer = "This is the sample car, so nothing was sent and there is no answer. Questions about a scan of your own car are answered by ClearDrive."

    struct NoServer: LocalizedError { var errorDescription: String? { "The sample car has no server." } }

    override func askFollowUp(question: String, context: [String: Any], history: [[String: String]], scanId: Int? = nil,
                              isHumanGenerated: Bool = true) async throws -> String { Self.answer }
    override func submitFeedback(scanId: Int, rating: String) async throws -> Bool { throw NoServer() }
    override func checkHealth() async throws -> Bool { throw NoServer() }
    override func connectOBD(port: String? = nil) async throws -> Bool { throw NoServer() }
    override func disconnectOBD() async throws { throw NoServer() }
    override func getLiveData() async throws -> LiveOBDData { throw NoServer() }
    override func checkOBDStatus() async throws -> OBDStatusResponse { throw NoServer() }
    override func readVIN() async throws -> VehicleInfo { throw NoServer() }
    override func decodeVIN(_ vin: String) async throws -> VehicleInfo { throw NoServer() }
    override func getTrims(year: String, make: String, model: String) async throws -> [TrimOption] { throw NoServer() }
    override func getVehicleImage(year: String, make: String, model: String, trim: String, color: String? = nil) async throws -> String? { nil }
    #if DEBUG
    override func listScenarios() async throws -> [ScenarioSummary] { throw NoServer() }
    override func interpretScenario(_ name: String) async throws -> ScanResult { throw NoServer() }
    #endif
    override func performFullScan(vehicle: VehicleInfo, trimId: String? = nil, color: String? = nil,
                                  transmission: String? = nil) async throws -> ScanResult { throw NoServer() }
}

/// One look at the sample: an empty store and no photos, emptied again when it is left.
final class SampleVisit {
    /// What the results screen reads from. Made once and kept: freeing a main-actor object aborts
    /// in the iOS 26.2 runtime, and neither `VehicleStore` nor `APIClient` avoids that.
    private struct Kit {
        let api = SampleAPIClient()
        let defaults: UserDefaults
        let folder: URL
        let photos: CarPhotoStore
        let store: VehicleStore

        init() {
            defaults = UserDefaults(suiteName: SampleVisit.suite)!
            defaults.removePersistentDomain(forName: SampleVisit.suite)
            folder = URL.temporaryDirectory.appending(path: "SampleCarVisit", directoryHint: .isDirectory)
            photos = CarPhotoStore(directory: folder)
            store = VehicleStore(defaults: defaults, photos: photos)
        }
    }

    private static let suite = "SampleCarVisit"
    private static let kit = Kit()

    let car: SampleCar
    var api: SampleAPIClient { Self.kit.api }
    var store: VehicleStore { Self.kit.store }
    var photos: CarPhotoStore { Self.kit.photos }

    init(bundle: Bundle = .main) throws { car = try SampleCar.load(from: bundle) }

    nonisolated deinit {}

    /// Whatever a visit left, without being in one.
    static func forget() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: URL.temporaryDirectory.appending(path: "SampleCarVisit", directoryHint: .isDirectory))
    }

    /// Removes every trace: what its store holds, its photos folder and the note that its report arrived.
    func leave(app: UserDefaults = .standard) {
        store.savedVehicles = []
        store.scanHistory = []
        Self.kit.defaults.removePersistentDomain(forName: Self.suite)
        try? FileManager.default.removeItem(at: Self.kit.folder)
        let key = "resultsArrived"
        if var seen = app.stringArray(forKey: key), seen.contains(SampleCar.id.uuidString) {
            seen.removeAll { $0 == SampleCar.id.uuidString }
            if seen.isEmpty { app.removeObject(forKey: key) } else { app.set(seen, forKey: key) }
        }
    }
}
