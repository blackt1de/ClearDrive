//
//  FormsFixtures.swift
//  ClearDrive
//
//  DEBUG only. `-formsFixture <settings|about|help|service|log|history|mileage|oil>` opens one of
//  the plain screens on in-memory data: a car, its mileage and a few services. Add
//  `-formsInvalid YES` to open the log form with mistakes typed in. Also `due`, `due-none`, `service-none`,
//  `intervals`, `interval`, `interval-common`, `setaside`, `readings`, `readiness`,
//  `legal-loading`, `legal-offline`, `legal-failed`, `legal-dead` and `mileage-none`.
//

#if DEBUG
import SwiftUI

enum FormsFixture {
    static var requested: String? { UserDefaults.standard.string(forKey: "formsFixture") }
}

struct FormsFixtureRoot: View {
    let name: String
    @StateObject private var api = APIClient()
    @StateObject private var vehicles: VehicleStore
    @StateObject private var obd = OBDManager()
    @State private var isSheetShown = true
    private let carID: UUID
    private let carName: String

    init(name: String) {
        self.name = name
        let folder = URL.temporaryDirectory.appending(path: "FormsFixturePhotos", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: folder)
        let defaults = UserDefaults(suiteName: "FormsFixtures")!
        defaults.removePersistentDomain(forName: "FormsFixtures")
        if name == "setaside" {
            // One readable car and one cut short, and a history that is not one.
            let whole = try! JSONEncoder().encode([SavedVehicle(vehicle: VehicleInfo(year: "2014", make: "Toyota", model: "Land Cruiser"))])
            defaults.set(whole.dropLast() + Data(#",{"id":"#.utf8), forKey: "savedVehicles")
            defaults.set(Data("not a list".utf8), forKey: "scanHistory")
        }
        let store = VehicleStore(defaults: defaults, photos: CarPhotoStore(directory: folder))
        let car = VehicleInfo(year: "2025", make: "Audi", model: "A4", trim: "Prestige", engine: "2.0L I4 Turbo")
        store.saveVehicle(car, imageURL: AppFixtures.photo("appPhotoA4"))
        let id = store.savedVehicles[0].id
        store.updateMileage(for: id, mileage: 47_832)
        let day: TimeInterval = 86_400
        store.updateServiceInfo(for: id, date: Date().addingTimeInterval(-70 * day), mileage: 43_800)
        let history = [
            ServiceRecord(type: .airFilter, date: Date().addingTimeInterval(-400 * day), mileage: 36_100, notes: nil, cost: 42),
            ServiceRecord(type: .brakeService, date: Date().addingTimeInterval(-240 * day), mileage: 40_900, notes: "Front pads and rotors", cost: 612.50),
            ServiceRecord(type: .tireRotation, date: Date().addingTimeInterval(-120 * day), mileage: 42_200, notes: nil, cost: nil),
            ServiceRecord(type: .oilChange, date: Date().addingTimeInterval(-70 * day), mileage: 43_800, notes: "Full synthetic, new filter", cost: 84.5)
        ]
        for record in history where name != "history-none" { store.addServiceRecord(for: id, record: record) }
        if !name.hasSuffix("-none") {
            store.setInterval(name == "interval-common" ? .common(for: .oilChange) : ServiceInterval(miles: 10_000, months: 12), for: .oilChange, of: id)
            store.setInterval(ServiceInterval(miles: 5000), for: .tireRotation, of: id)
            store.setInterval(ServiceInterval(months: 24), for: .coolant, of: id)
        }
        if name.hasPrefix("read") {
            // Fixture scans are synthetic; shown as they are, apart from real ones.
            for scan in AppFixtures.a4Scans {
                store.addScanResult(scan)
                if name == "readiness" { try? Self.traffic.save(AdvancedFixture.keptTraffic, for: scan.id) }
            }
        }
        _vehicles = StateObject(wrappedValue: store)
        carID = id
        carName = car.displayName
    }

    private static let traffic = AdvancedStore(folder: URL.temporaryDirectory.appending(path: "FormsFixtureTraffic", directoryHint: .isDirectory))

    /// Never the real address: `legal-dead` is one on this machine that nothing answers.
    private func legal(_ opening: LegalOpening) -> some View {
        Palette.page.ignoresSafeArea().sheet(isPresented: $isSheetShown) {
            LegalSheet(title: "Privacy Policy", url: URL(string: "http://127.0.0.1:47999/")!, opening: opening)
        }
    }

    private var mistakes: ServiceEntry? {
        guard UserDefaults.standard.bool(forKey: "formsInvalid") else { return nil }
        var entry = ServiceEntry()
        entry.type = .brakeService
        entry.mileage.text = "47k"
        entry.cost = "eighty"
        return entry
    }

    var body: some View {
        Group {
            switch name {
            case _ where PageFixtures.names.contains(name): PageFixtureRoot(name: name, car: vehicles.savedVehicles[0], store: vehicles)
            case "settings": NavigationStack { SettingsView(car: vehicles.savedVehicles.first) { FeedbackSettings() } }
            case "about": NavigationStack { AboutView() }
            case "help": NavigationStack { HelpView(open: ["No data received"]) }
            case "service", "service-none": NavigationStack { ServiceView(vehicleID: carID) }
            case "history": NavigationStack { ServiceHistoryView(vehicleID: carID) }
            case "due", "due-none":
                NavigationStack { FormPage("Service") { GroupLabel("Due"); ServiceDueList(vehicleID: carID, currentMiles: 47_832) } }
            case "intervals": NavigationStack { ServiceIntervalsView(vehicleID: carID) }
            case "setaside": SetAsideSheet()
            case "readings": NavigationStack { ReadingsOverTimeView(carID: carID) }
            case "readiness": NavigationStack { ReadinessChecklistView(carID: carID, traffic: Self.traffic) }
            case "legal-loading": legal(LegalOpening(showing: .checking))
            case "legal-offline": legal(LegalOpening(showing: .failed(.offline)) { false })
            case "legal-failed": legal(LegalOpening(showing: .failed(.failed)) { false })
            case "legal-dead": legal(LegalOpening { true })
            default: Palette.page.ignoresSafeArea().sheet(isPresented: $isSheetShown) { sheet }
            }
        }
        .environmentObject(api)
        .environmentObject(vehicles)
        .environmentObject(obd)
        .environment(\.fixtureNote, PageFixtures.note)
        .modifier(HitchLog(from: 3, length: UserDefaults.standard.double(forKey: "hitchSeconds")))
        .appDark()
    }

    @ViewBuilder
    private var sheet: some View {
        switch name {
        case "mileage": SetMileageForm(vehicleName: carName, detectedMiles: nil, initialMiles: 47_832, car: vehicles.savedVehicles.first) { _ in }
        case "mileage-none": SetMileageForm(vehicleName: carName, detectedMiles: nil, initialMiles: nil, car: vehicles.savedVehicles.first) { _ in }
        case "interval", "interval-common": IntervalForm(vehicleID: carID, type: .oilChange)
        case "oil": LogOilChangeForm(vehicleName: carName, currentMiles: 47_832, car: vehicles.savedVehicles.first) { _, _ in }
        default: LogServiceForm(vehicleName: carName, currentMiles: 47_832, initial: mistakes, car: vehicles.savedVehicles.first) { _ in }
        }
    }
}
#endif
