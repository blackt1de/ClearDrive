//
//  AppFixtures.swift
//  ClearDrive
//
//  DEBUG only. `-app <scene>` opens the app on fixed data with no server, adapter or saved data:
//    home, home3, connected, stale, idle, first, visitor, unscanned, unscanned-nophoto, not-set-up
//    scan, scan-verdict, scan-wait, choose, enter, add, fail-adapter, fail-setup, fail-vin, fail-codes, fail-decode, fail-trims,
//    fail-lost, fail-offline, fail-server
//    adapter-looking, -found, -none, -connecting, -connected, -setup, -ready, -problem
//    garage, garage1, garage2, garage8, garage-sign, garage-empty, vehicle, vehicle-sign, vehicle-health
//    health, health-cleared, health-one, history, history-empty, history-car, history-open, offer, result, settings
//  `-appOpening 1` opens it as the app itself does. `-appFilm tabs|scan|shear|swap|vehicle|health|history` plays a scene by itself, `-appHitchLog name` writes the frames it lost to Documents.
//  `-appPhotoA4 path` and `-appPhotoLC path` are the pictures of those two cars. Every scan here is
//  marked synthetic, and its words, engine and picture are of its own car.
//

#if DEBUG
import SwiftUI

enum AppFixtures {
    static var scene: String { UserDefaults.standard.string(forKey: "app") ?? "" }
    static var film: String { UserDefaults.standard.string(forKey: "appFilm") ?? "" }
    static var isOn: Bool { !scene.isEmpty }
    /// The stand-in adapter answers, so Scan goes ahead.
    static var canScan: Bool { isOn && scene != "first" && scene != "visitor" }

    /// `-appVerdict safe|caution|critical|none`: what the A4's last scan, and a scan made now, says.
    static var verdict: SafetyRating? {
        switch UserDefaults.standard.string(forKey: "appVerdict") {
        case "safe": .safe
        case "caution": .caution
        case "critical": .critical
        case "none": .insufficientData
        default: nil
        }
    }

    static var verdictCodes: [String] {
        switch verdict {
        case .caution: ["P0420"]
        case .critical: ["P0420", "P0300"]
        default: []
        }
    }

    // MARK: Cars

    static func photo(_ key: String) -> String? {
        UserDefaults.standard.string(forKey: key).map { URL(filePath: $0).absoluteString }
    }

    struct Car {
        let vehicle: VehicleInfo
        var photo: String?
        var mileage: Double
        var oilAt: Double?
    }

    static var a4: Car {
        var car = VehicleInfo(vin: "FIXTUREA4PRESTIGE", year: "2025", make: "Audi", model: "A4", trim: "Prestige", engine: "2.0L I4 Turbo", fuelType: "Premium",
                              driveType: "AWD", transmission: "7-Speed Automatic", bodyStyle: "Sedan")
        car.horsepower = "261"; car.mpgCity = "24"; car.mpgHighway = "31"; car.mpgCombined = "26"; car.tankCapacity = "15.3"
        return Car(vehicle: car, photo: photo("appPhotoA4"), mileage: 47_832, oilAt: 44_072)
    }

    static var landCruiser: Car {
        let car = VehicleInfo(vin: "FIXTURELANDCRUISE", year: "2014", make: "Toyota", model: "Land Cruiser", engine: "5.7L V8", fuelType: "Gasoline",
                              driveType: "4WD", transmission: "6-Speed Automatic", bodyStyle: "SUV")
        return Car(vehicle: car, photo: photo("appPhotoLC"), mileage: 118_400, oilAt: 112_900)
    }

    static var v70: Car {
        Car(vehicle: VehicleInfo(vin: "FIXTUREVOLVOV7000", year: "2004", make: "Volvo", model: "V70", engine: "2.4L I5"), mileage: 161_020)
    }

    static var enclave: Car {
        Car(vehicle: VehicleInfo(vin: "FIXTUREENCLAVE000", year: "2016", make: "Buick", model: "Enclave", engine: "3.6L V6"), mileage: 90_310)
    }

    static var others: [Car] {
        [("2019", "Ford", "F-150", "3.5L V6 Turbo"), ("2021", "Mazda", "CX-5", "2.5L I4"), ("2018", "Subaru", "Outback", "2.5L H4"), ("2015", "Volkswagen", "Golf", "1.8L I4 Turbo")]
            .map { Car(vehicle: VehicleInfo(vin: "FIXTURE\($0.2.uppercased())", year: $0.0, make: $0.1, model: $0.2, engine: $0.3), mileage: 60_000) }
    }

    // MARK: Scans

    private static let meanings = ["P0420": "Catalyst System Efficiency Below Threshold", "P0300": "Random Misfire Detected", "P0171": "System Too Lean"]

    static func scan(_ car: Car, _ rating: SafetyRating, _ codes: [String] = [], daysAgo: Double, mileage: Int? = nil, coolant: Int? = 191, rpm: Int? = 742) -> ScanResult {
        var result = ScanResult(vehicle: car.vehicle, codes: codes.map { DTCCode(code: $0, description: "", severity: nil) }, safetyRating: rating,
                                timestamp: Date.now.addingTimeInterval(-daysAgo * 86_400))
        let name = car.vehicle.displayName
        let found = codes.isEmpty ? "No trouble codes are stored on your \(name)." : "Your \(name) is showing \(codes.joined(separator: " and "))."
        switch rating {
        case .safe:
            result.safetyMeaning = "Low Urgency - Safe to Drive"
            result.dontPanic = "\(found) No reading crossed a limit."
        case .caution:
            result.safetyMeaning = "Medium Urgency - Schedule Service Soon"
            result.dontPanic = found
            result.urgency = "Schedule service within 1-2 weeks."
            result.repairCost = "- Parts: $200 - $450\n- Labor: $250 - $450\n- Total at independent shop: $450 - $900"
        case .critical:
            result.safetyMeaning = "High Urgency - Immediate Attention Required"
            result.dontPanic = found
            result.urgency = "Have it towed to a mechanic today."
            result.repairCost = "- Parts: $500 - $1500\n- Labor: $300 - $800\n- Total at independent shop: $800 - $2300"
            result.ifIgnored = "- In the next few days/weeks, the catalytic converter could fail completely."
        case .insufficientData:
            result.safetyMeaning = "Could Not Be Determined"
            result.dontPanic = "Your \(name) reported too little to judge."
        }
        if !codes.isEmpty {
            result.likelyCauses = "1. A sensor reading is out of range."
            result.symptoms = "1. The check engine light is on."
            result.quickChecks = "- Look for a loose connector"
            result.recommendedChecks = ["Look for a loose connector"]
        }
        result.codeDefinitions = codes.map { CodeDefinition(code: $0, description: meanings[$0] ?? "", tier: "standardized_unverified", source: "Fixture", caveat: nil) }
        result.engine = car.vehicle.engine; result.drive = car.vehicle.driveType; result.transmission = car.vehicle.transmission; result.fuelType = car.vehicle.fuelType
        result.mileage = mileage; result.coolantTemp = coolant; result.rpm = rpm; result.speed = 0
        result.obdSource = "Synthetic fixture"
        result.isSynthetic = true
        result.vehicleImageURL = car.photo
        return result
    }

    static var a4Scans: [ScanResult] {
        [scan(a4, .safe, daysAgo: 271, mileage: 41_200, coolant: 188), scan(a4, .safe, daysAgo: 237, mileage: 41_980, coolant: 190),
         scan(a4, .caution, ["P0171"], daysAgo: 224, mileage: 42_310, coolant: 192), scan(a4, .caution, ["P0171"], daysAgo: 172, mileage: 43_600, coolant: 194),
         scan(a4, .safe, daysAgo: 153, mileage: 44_050, coolant: 191), scan(a4, .insufficientData, daysAgo: 120, mileage: nil, coolant: nil, rpm: nil),
         scan(a4, .critical, ["P0420", "P0300"], daysAgo: 88, mileage: 45_900, coolant: 196),
         scan(a4, .caution, ["P0420"], daysAgo: 9.1, mileage: 47_610, coolant: 193), scan(a4, verdict ?? .safe, verdictCodes, daysAgo: 2, mileage: 47_832, coolant: 192)]
    }

    static var landCruiserScans: [ScanResult] {
        [scan(landCruiser, .safe, daysAgo: 140, mileage: 112_300), scan(landCruiser, .caution, ["P0171"], daysAgo: 21, mileage: 118_400)]
    }

    /// Every scan a fixture can show, for checking that each is about its own car.
    static var all: [ScanResult] {
        a4Scans + landCruiserScans + [v70, enclave].map { scan($0, .caution, ["P0300"], daysAgo: 4) } + others.map { scan($0, .safe, daysAgo: 6) }
            + [scan(v70, .critical, ["P0420"], daysAgo: 1), scan(enclave, .insufficientData, daysAgo: 1), scan(a4, .critical, ["P0420", "P0300"], daysAgo: 0)]
    }

    // MARK: The world

    static func fill(_ store: VehicleStore, _ scene: String) {
        func garage(_ cars: [Car], scans: [ScanResult]) {
            for (index, car) in cars.enumerated() {
                let own = scans.filter { $0.vehicle.isSameVehicle(as: car.vehicle) }.max { $0.timestamp < $1.timestamp }
                store.saveVehicle(car.vehicle, imageURL: car.photo, scanResult: own)
                guard let at = store.savedVehicles.firstIndex(where: { $0.vehicle.isSameVehicle(as: car.vehicle) }) else { continue }
                store.savedVehicles[at].dateAdded = Date(timeIntervalSince1970: 1_750_000_000 + Double(index) * 86_400)
                let id = store.savedVehicles[at].id
                store.updateMileage(for: id, mileage: car.mileage)
                if let oil = car.oilAt {
                    let date = Date.now.addingTimeInterval(-70 * 86_400)
                    store.updateServiceInfo(for: id, date: date, mileage: oil)
                    store.addServiceRecord(for: id, record: ServiceRecord(type: .oilChange, date: date, mileage: oil))
                    // As if its owner had set it: a fixture's due figure comes from an interval too.
                    store.setInterval(ServiceInterval(miles: 5000, months: 6), for: .oilChange, of: id)
                }
            }
            scans.sorted { $0.timestamp < $1.timestamp }.forEach { store.addScanResult($0) }
        }
        let guest = scan(enclave, .caution, ["P0300"], daysAgo: 5)
        switch scene {
        case "first", "garage-empty", "history-empty", "adapter-looking", "adapter-found", "adapter-none", "adapter-connecting", "adapter-connected", "adapter-setup", "adapter-ready", "adapter-problem":
            break
        case "visitor": store.addScanResult(scan(landCruiser, .caution, ["P0171"], daysAgo: 1))
        case "unscanned": garage([a4], scans: [])
        case "unscanned-nophoto", "garage-sign", "vehicle-sign": garage([v70, enclave], scans: scene == "unscanned-nophoto" ? [] : [scan(v70, .caution, ["P0300"], daysAgo: 4)])
        case "home", "connected", "stale", "idle", "garage1", "not-set-up", "health", "offer": garage([a4], scans: a4Scans)
        case "health-one": garage([a4], scans: [a4Scans[8]])
        case "health-cleared":
            garage([a4], scans: a4Scans)
            store.savedVehicles[0].codeClears = [CodeClear(date: Date.now.addingTimeInterval(-5 * 86_400))]
        case "garage2": garage([a4, landCruiser], scans: a4Scans + landCruiserScans)
        case "garage8": garage([a4, landCruiser, v70, enclave] + others, scans: a4Scans + landCruiserScans)
        case "vehicle-nophoto": garage([v70], scans: [])
        default: garage([a4, landCruiser, v70], scans: a4Scans + landCruiserScans + [guest])
        }
    }

    static func world() -> AppWorld {
        let suite = "AppFixtures", folder = URL.temporaryDirectory.appending(path: "AppFixturePhotos", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: folder)
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let photos = CarPhotoStore(directory: folder)
        let store = VehicleStore(defaults: defaults, photos: photos)
        fill(store, scene)
        let api = APIClient(), obd = OBDManager()
        let car = FixtureCar()
        let world = AppWorld(api: api, store: store, obd: obd, photos: photos, session: ScanSession(adapter: car, server: car), polls: false)
        keep = car
        if let first = world.deck.garage.first?.saved { world.model.choose(first.id) }
        switch scene {
        case "connected", "stale", "idle":
            var live = LiveCar()
            live.receive(LiveOBDData(connected: true, rpm: scene == "idle" ? 0 : 750, speed: 0, coolantTemp: 192, odometer: 47_840, fuelLevel: scene == "idle" ? nil : 64),
                         at: scene == "stale" ? .now : Date.now.addingTimeInterval(36_000))
            world.model.live = live
        case "not-set-up": obd.connectionState = .connected
        default: break
        }
        if scene.hasPrefix("garage") || scene.hasPrefix("vehicle") { world.model.tabs = TabState(.garage) }
        if scene.hasPrefix("history") { world.model.tabs = TabState(.history) }
        if scene == "settings" { world.model.tabs = TabState(.settings) }
        if scene.hasPrefix("adapter") { world.model.connects = true }
        return world
    }

    private static var keep: FixtureCar?

    /// What the adapter screen shows.
    static var adapter: AdapterState? {
        guard scene.hasPrefix("adapter") else { return nil }
        let found = [AdapterState.Device(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "Vgate iCar Pro", rssi: -52, isLikely: true),
                     AdapterState.Device(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "OBDII", rssi: -86, isLikely: true),
                     AdapterState.Device(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, name: "Living room speaker", rssi: -70, isLikely: false)]
        switch scene {
        case "adapter-looking": return AdapterState(step: .looking, devices: [])
        case "adapter-found": return AdapterState(step: .looking, devices: found)
        case "adapter-none": return AdapterState(step: .idle, devices: [])
        case "adapter-connecting": return AdapterState(step: .connecting, devices: found, name: "Vgate iCar Pro")
        case "adapter-connected": return AdapterState(step: .connected, devices: found, name: "Vgate iCar Pro")
        case "adapter-setup": return AdapterState(step: .settingUp, devices: found, name: "Vgate iCar Pro")
        case "adapter-ready": return AdapterState(step: .ready, devices: found, name: "Vgate iCar Pro")
        default: return AdapterState(step: .problem(AdapterState.words(for: "Bluetooth is turned off")), devices: [])
        }
    }

    // MARK: Playing scenes

    private static func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    static func drive(_ screen: CarScreen) async {
        let model = screen.model
        switch film {
        case "tabs":
            await wait(4)
            for tab in [AppTab.garage, .history, .settings, .car, .garage, .car] {
                withAnimation(Motion.marker) { model.go(tab, carrying: screen.deck.garage.first, reduceMotion: UIAccessibility.isReduceMotionEnabled) }
                await wait(1.3)
            }
            return
        case "scan":
            await wait(4)
            screen.startScan()
            return
        case "shear":
            // As a finger does: across, back past the middle, and let go.
            await wait(4)
            for step in 0..<150 {
                let t = Double(step) / 150
                screen.push(CGFloat(sin(t * .pi * 2)) * 170, across: 402)
                try? await Task.sleep(for: .milliseconds(16))
            }
            for step in 0..<30 {
                screen.push(CGFloat(step) * 5, across: 402)
                try? await Task.sleep(for: .milliseconds(16))
            }
            screen.push(nil, across: 402)
            return
        default: break
        }
        await wait(0.4)
        switch scene {
        case "scan", "scan-wait", "scan-verdict", "choose", "fail-vin", "fail-codes", "fail-decode", "fail-lost", "fail-offline", "fail-server", "offer": screen.startScan()
        case "fail-adapter": model.session.start(isConnected: false)
        case "fail-setup": model.session.start(isConnected: true)
        case "fail-trims":
            model.session.enterByHand(CarEntry(year: "2025", make: "Audi", model: "A44"))
            model.session.lookUp()
        case "enter": model.session.enterByHand()
        case "add": model.session.enterByHand(CarEntry(year: "2014", make: "Toyota", model: "Land Cruiser"), adding: true)
        case "result": if let scan = screen.deck.home.first?.scan { screen.open(scan) }
        case "health", "health-cleared", "health-one": if let car = screen.deck.garage.first { screen.openHealth(car) }
        default: break
        }
    }

    static func drive(_ screen: GarageScreen) async {
        await wait(film.isEmpty ? 0.5 : 5)
        // `-appTurn 1` turns to the next car.
        if let step = UserDefaults.standard.string(forKey: "appTurn").flatMap({ Int($0) }) {
            screen.turn(step)
            return
        }
        switch film {
        case "swap":
            for step in [1, 1, -1, -1] {
                screen.turn(step)
                await wait(1.4)
            }
        case "vehicle":
            screen.openFront()
            await wait(2)
            screen.closeDetail()
        default:
            if scene.hasPrefix("vehicle") { screen.openFront() }
        }
    }

    static func drive(_ screen: HistoryScreen) async {
        await wait(film.isEmpty ? 0.5 : 4.4)
        if film == "history" {
            // As a finger does: down, and up a moment later.
            screen.prepareFirst()
            await wait(0.1)
            screen.openFirst()
            await wait(2.4)
            screen.close()
        } else if scene == "history-open" {
            screen.openFirst()
        } else if scene == "history-car" {
            screen.filter(to: "Land Cruiser")
        }
    }

    static func drive(_ screen: HealthScreen) async {
        if film == "health" {
            await wait(4)
            for back in [1, 2, 4, 6, 0] {
                screen.goBack(back)
                await wait(1.6)
            }
        } else if let back = UserDefaults.standard.object(forKey: "appBack") as? String, let count = Int(back) {
            await wait(0.6)
            screen.goBack(count)
        }
    }
}

/// Stands in for the adapter and the server. Nothing is sent anywhere.
final class FixtureCar: ScanAdapter, ScanServer {
    nonisolated deinit {}

    private var scene: String { AppFixtures.scene }
    private var isLost = false
    var isReady: Bool { !scene.hasPrefix("fail-adapter") && scene != "fail-setup" && scene != "fail-trims" && !isLost }
    private var car: AppFixtures.Car { scene == "offer" ? AppFixtures.landCruiser : AppFixtures.a4 }

    private func take(_ seconds: Double) async { try? await Task.sleep(for: .seconds(AppFixtures.film == "scan" ? seconds : min(seconds, 0.2))) }

    func readVIN() async -> String? {
        await take(1.2)
        return scene == "fail-vin" ? nil : car.vehicle.vin
    }

    func readDTCs() async -> [String]? {
        await take(1.1)
        if scene == "fail-lost" { isLost = true }
        if scene == "fail-codes" { return nil }
        if scene == "scan" { try? await Task.sleep(for: .seconds(3_600)) }
        if AppFixtures.verdict != nil { return Array(AppFixtures.verdictCodes.prefix(1)) }
        return scene == "scan-verdict" || AppFixtures.film == "scan" ? ["P0420"] : scene == "offer" ? ["P0171"] : []
    }

    func readPendingDTCs() async -> [String]? {
        await take(0.6)
        if AppFixtures.verdict != nil { return Array(AppFixtures.verdictCodes.dropFirst()) }
        return scene == "scan-verdict" || AppFixtures.film == "scan" ? ["P0300"] : []
    }

    func readLiveData() async -> (rpm: Int?, speed: Int?, coolant: Int?, odometer: Double?, fuelLevel: Int?) {
        await take(1.2)
        return (742, 0, 192, nil, 64)
    }

    func captureReadings(hasCodes: Bool, pendingCodes: [String]?, rpm: Int?, speed: Int?) async -> CarReadings? {
        await take(0.6)
        return nil
    }

    func decodeVIN(_ vin: String) async throws -> VehicleInfo {
        await take(0.7)
        if scene == "fail-decode" { throw APIError.vinDecodeFailed }
        var found = car.vehicle
        if scene == "choose" { found.engine = nil; found.trim = nil }
        return found
    }

    func getTrims(year: String, make: String, model: String) async throws -> [TrimOption] {
        await take(0.6)
        guard scene == "choose" || scene == "add" else { return [] }
        let colors = scene == "add" ? #"[{"name":"Blizzard Pearl","rgb":"240,240,236"}]"# :
            #"[{"name":"Ibis White","rgb":"231,233,236"},{"name":"Florett Silver Metallic","rgb":"180,180,181"},{"name":"Glacier White Metallic","rgb":"232,231,226"},{"name":"Brilliant Black","rgb":"10,10,11"},{"name":"Navarra Blue Metallic","rgb":"38,50,127"},{"name":"District Green Metallic","rgb":"104,124,104"},{"name":"Manhattan Gray Metallic","rgb":"70,72,74"}]"#
        let names = scene == "add" ? ["Base"] : ["Prestige", "Premium Plus", "Premium Plus S line"]
        let engine = scene == "add" ? "5.7L V8" : "2.0L I4 Turbo (261 hp)"
        let json = names.map { #"{"id":"\#($0)","name":"\#($0)","engine":"\#(engine)","drive_type":"AWD","colors_exterior":\#(colors),"colors_interior":[]}"# }.joined(separator: ",")
        return try JSONDecoder().decode([TrimOption].self, from: Data("[\(json)]".utf8))
    }

    func interpretOBDData(vehicle: VehicleInfo, trimId: String?, codes: [String], rpm: Int?, speed: Int?, coolantTemp: Int?,
                          readings: CarReadings?, color: String?, transmission: String?) async throws -> ScanResult {
        if scene == "scan-wait" { try await Task.sleep(for: .seconds(3_600)) }
        if scene == "fail-offline" { throw URLError(.notConnectedToInternet) }
        if scene == "fail-server" { throw URLError(.timedOut) }
        await take(3.2)
        let rating: SafetyRating = AppFixtures.verdict ?? (codes.count > 1 ? .critical : codes.isEmpty ? .safe : .caution)
        return AppFixtures.scan(car, rating, codes.sorted().reversed(), daysAgo: 0, mileage: nil, coolant: coolantTemp, rpm: rpm)
    }

    func performFullScan(vehicle: VehicleInfo, trimId: String?, color: String?, transmission: String?) async throws -> ScanResult {
        throw APIError.noAdapter
    }
}

struct AppFixtureRoot: View {
    @StateObject private var world = AppFixtures.world()
    @State private var meter = HitchMeter()

    var body: some View {
        AppRoot(world: world)
            .task {
                guard let name = UserDefaults.standard.string(forKey: "appHitchLog") else { return }
                try? await Task.sleep(for: .seconds(3.4))
                meter.start()
                let length = UserDefaults.standard.double(forKey: "appHitchSeconds")
                try? await Task.sleep(for: .seconds(length > 0 ? length : 8))
                meter.mark()
                try? "\(AppFixtures.film): \(meter.report)\n".write(to: URL.documentsDirectory.appending(path: name), atomically: true, encoding: .utf8)
            }
    }
}
#endif
