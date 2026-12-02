//
//  VehicleStore.swift
//  ClearDrive
//
//  Manages saved vehicles and scan history
//

import Foundation
import SwiftUI
import Combine

@MainActor
class VehicleStore: ObservableObject {
    @Published var savedVehicles: [SavedVehicle] = []
    @Published var scanHistory: [ScanResult] = []
    /// Saved data that could not be read, kept as it was. Newest first.
    @Published private(set) var setAside: [SetAsideCopy] = []
    /// Keys whose unreadable data could not be put anywhere else, so nothing is saved over it.
    private var frozen: Set<String> = []

    private let vehiclesKey = "savedVehicles"
    private let historyKey = "scanHistory"

    private let defaults: UserDefaults
    private let photos: CarPhotoStore

    init(defaults: UserDefaults = .standard, photos: CarPhotoStore = .shared) {
        self.defaults = defaults
        self.photos = photos
        loadVehicles()
        loadScanHistory()
        loadNotMine()
        listSetAside()
    }

    // MARK: - Vehicle Management

    func saveVehicle(_ vehicle: VehicleInfo, imageURL: String? = nil, trimId: String? = nil, scanResult: ScanResult? = nil) {
        guard !vehicle.isSampleCar else { return }
        // Determine the effective image URL - use provided one or fall back to scan result
        let effectiveImageURL = imageURL ?? scanResult?.vehicleImageURL

        print("[VehicleStore] Saving vehicle: \(vehicle.displayName)")
        print("  - imageURL param: \(imageURL ?? "nil")")
        print("  - effectiveImageURL: \(effectiveImageURL ?? "nil")")
        print("  - hasScanResult: \(scanResult != nil)")
        if let result = scanResult {
            print("  - scanResult.vehicleImageURL: \(result.vehicleImageURL ?? "nil")")
            print("  - scanResult.dontPanic: \(result.dontPanic?.prefix(50) ?? "nil")...")
        }

        // Check if already saved
        if let known = savedVehicles.owner(of: vehicle), let index = savedVehicles.firstIndex(where: { $0.id == known.id }) {
            // Update existing in place: its ID (which its photo is stored under), mileage
            // and service history stay with it.
            print("[VehicleStore] Updating existing vehicle at index \(index)")
            let existing = savedVehicles[index]
            var updated = existing
            updated.vehicle = vehicle
            // A scan that could not read the VIN does not take it away.
            updated.vehicle.vin = vehicle.vin ?? existing.vehicle.vin
            updated.imageURL = effectiveImageURL ?? existing.imageURL
            updated.lastScanned = Date()
            updated.lastScanResult = scanResult ?? existing.lastScanResult
            print("[VehicleStore] Updated vehicle lastScanResult.vehicleImageURL: \(updated.lastScanResult?.vehicleImageURL ?? "nil")")
            // Force SwiftUI to recognize change
            objectWillChange.send()
            savedVehicles.remove(at: index)
            savedVehicles.insert(updated, at: 0)  // Move to top of list
            print("[VehicleStore] Updated imageURL: \(updated.imageURL ?? "nil")")
        } else {
            // Add new
            print("[VehicleStore] Adding new vehicle")
            let saved = SavedVehicle(
                vehicle: vehicle,
                imageURL: effectiveImageURL,
                trimId: trimId,
                dateAdded: Date(),
                lastScanned: Date(),
                lastScanResult: scanResult
            )
            savedVehicles.insert(saved, at: 0)
            print("[VehicleStore] Saved new vehicle with imageURL: \(effectiveImageURL ?? "nil")")
        }
        persistVehicles()
    }

    func updateVehicleScanResult(_ vehicle: VehicleInfo, scanResult: ScanResult) {
        guard !scanResult.isSampleCar, !vehicle.isSampleCar else { return }
        if let known = savedVehicles.owner(of: vehicle), let index = savedVehicles.firstIndex(where: { $0.id == known.id }) {
            savedVehicles[index].lastScanned = Date()
            savedVehicles[index].lastScanResult = scanResult
            persistVehicles()
        }
    }

    func removeVehicle(_ saved: SavedVehicle) {
        savedVehicles.removeAll { $0.id == saved.id }
        persistVehicles()
        Task { [photos] in
            do { try await photos.delete(for: saved.id) }
            catch { print("[VehicleStore] Could not delete the car photo: \(error)") }
        }
    }

    func updateMileage(for vehicleId: UUID, mileage: Double) {
        if let index = savedVehicles.firstIndex(where: { $0.id == vehicleId }) {
            savedVehicles[index].currentMileage = mileage
            persistVehicles()
            print("[VehicleStore] Updated mileage for \(savedVehicles[index].vehicle.displayName): \(mileage)")
        }
    }

    func updateServiceInfo(for vehicleId: UUID, date: Date, mileage: Double) {
        if let index = savedVehicles.firstIndex(where: { $0.id == vehicleId }) {
            savedVehicles[index].lastOilChangeDate = date
            savedVehicles[index].lastOilChangeMileage = mileage
            persistVehicles()
            print("[VehicleStore] Updated service info for \(savedVehicles[index].vehicle.displayName): date=\(date), mileage=\(mileage)")
        }
    }

    func addServiceRecord(for vehicleId: UUID, record: ServiceRecord) {
        if let index = savedVehicles.firstIndex(where: { $0.id == vehicleId }) {
            savedVehicles[index].serviceHistory.insert(record, at: 0)
            // Keep last 100 service records
            if savedVehicles[index].serviceHistory.count > 100 {
                savedVehicles[index].serviceHistory = Array(savedVehicles[index].serviceHistory.prefix(100))
            }
            persistVehicles()
            print("[VehicleStore] Added service record for \(savedVehicles[index].vehicle.displayName): \(record.type.rawValue)")
        }
    }

    func deleteServiceRecord(_ recordID: UUID, for vehicleId: UUID) {
        guard let index = savedVehicles.firstIndex(where: { $0.id == vehicleId }) else { return }
        savedVehicles[index].serviceHistory.removeAll { $0.id == recordID }
        persistVehicles()
    }

    /// Sets how often the owner says a service is due, or with nil takes that away.
    func setInterval(_ interval: ServiceInterval?, for type: ServiceType, of vehicleId: UUID) {
        guard let index = savedVehicles.firstIndex(where: { $0.id == vehicleId }) else { return }
        savedVehicles[index].serviceIntervals[type.rawValue] = interval.flatMap { $0.isSet ? $0 : nil }
        persistVehicles()
    }

    // MARK: - Scan History

    func addScanResult(_ result: ScanResult) {
        guard !result.isSampleCar else { return }
        scanHistory.insert(result, at: 0)
        scanHistory = trimmed(scanHistory)
        persistScanHistory()
    }

    /// How many scans are kept: for each car in the garage, and for all other cars together.
    static let keptPerCar = 100, keptForOthers = 100

    /// The newest of each, so one car's scans never push out another's.
    private func trimmed(_ scans: [ScanResult]) -> [ScanResult] {
        var counts: [UUID: Int] = [:]
        var others = 0
        return scans.filter { scan in
            guard let id = garage.owner(of: scan.vehicle)?.id else {
                others += 1
                return others <= Self.keptForOthers
            }
            counts[id, default: 0] += 1
            return counts[id]! <= Self.keptPerCar
        }
    }

    private func loadScanHistory() {
        scanHistory = load(ScanResult.self, historyKey, .history)
    }

    private func persistScanHistory() {
        guard !frozen.contains(historyKey) else { return }
        do {
            let encoded = try JSONEncoder().encode(scanHistory)
            defaults.set(encoded, forKey: historyKey)
            print("[VehicleStore] Saved \(scanHistory.count) scan history items")
        } catch {
            print("[VehicleStore] Failed to encode scan history: \(error)")
        }
    }

    // MARK: - Persistence

    private func loadVehicles() {
        savedVehicles = load(SavedVehicle.self, vehiclesKey, .garage, repair: SavedVehicle.repaired)
    }

    /// What is saved under a key. Anything that cannot be read is set aside first, as it was, and
    /// then what can be read of it is used.
    private func load<Record: Codable>(_ type: Record.Type, _ key: String, _ kind: SetAsideCopy.Kind,
                                       repair: (Data) -> Record? = { _ in nil }) -> [Record] {
        guard let stored = defaults.object(forKey: key) else { return [] }
        let data = stored as? Data
        if let data, data.isEmpty { return [] }
        if let data, let all = try? JSONDecoder().decode([Record].self, from: data) {
            print("[VehicleStore] Loaded \(all.count) records of \(kind.rawValue)")
            return all
        }
        print("[VehicleStore] Could not read \(kind.rawValue); setting it aside")
        let found = data.map { Salvage.records(type, in: $0, repair: repair) } ?? Salvage.Found<Record>()
        guard SetAsideKeys.keep(stored, kind, in: defaults) != nil else {
            frozen.insert(key)
            return found.records
        }
        // Only now, with the copy in place, does the key hold what could be read.
        if found.records.isEmpty { defaults.removeObject(forKey: key) }
        else if let readable = try? JSONEncoder().encode(found.records) { defaults.set(readable, forKey: key) }
        return found.records
    }

    private func loadNotMine() {
        guard let stored = defaults.object(forKey: notMineKey), !(stored is [String]) else { return }
        guard SetAsideKeys.keep(stored, .notMine, in: defaults) != nil else {
            frozen.insert(notMineKey)
            return
        }
        defaults.removeObject(forKey: notMineKey)
    }

    // MARK: - Data that could not be read

    /// Unreadable data is still where it was, so nothing may be saved there.
    var mustNotSave: Bool { !frozen.isEmpty }

    private func listSetAside() {
        setAside = SetAsideKeys.keys(in: defaults).reversed().compactMap { key in
            guard let (kind, date) = SetAsideKeys.parse(key) else { return nil }
            var copy = SetAsideCopy(id: key, kind: kind, date: date)
            guard let data = defaults.data(forKey: key) else { return copy }
            switch kind {
            case .garage:
                let found = Salvage.records(SavedVehicle.self, in: data, repair: SavedVehicle.repaired)
                (copy.found, copy.lost) = found.counts
            case .history:
                let found = Salvage.records(ScanResult.self, in: data)
                (copy.found, copy.lost) = found.counts
            default: break
            }
            return copy
        }
    }

    /// The person has not been told about these yet.
    var unseenSetAside: [SetAsideCopy] {
        let seen = Set(defaults.stringArray(forKey: SetAsideKeys.seenKey) ?? [])
        return setAside.filter { !seen.contains($0.id) }
    }

    func rememberSetAsideSeen() {
        guard !unseenSetAside.isEmpty else { return }
        objectWillChange.send()
        defaults.set(setAside.map(\.id), forKey: SetAsideKeys.seenKey)
    }

    /// Reads what was set aside again, which an update of the app may have made possible, and
    /// adds what is missing. What is here wins. A copy goes only when every part of it was read
    /// and is saved. Returns how many cars and scans came back.
    @discardableResult
    func readSetAsideAgain() -> Int {
        var back = 0
        for copy in setAside {
            guard let data = defaults.data(forKey: copy.id) else { continue }
            switch copy.kind {
            case .garage:
                let found = Salvage.records(SavedVehicle.self, in: data, repair: SavedVehicle.repaired)
                for car in found.records {
                    if let index = savedVehicles.firstIndex(where: { $0.id == car.id }) {
                        savedVehicles[index] = savedVehicles[index].filled(from: car)
                    } else {
                        savedVehicles.append(car)
                        back += 1
                    }
                }
                guard !found.records.isEmpty else { continue }
                persistVehicles()
                if found.isWhole, holds(found.records.map(\.id), [SavedVehicle].self, vehiclesKey) { defaults.removeObject(forKey: copy.id) }
            case .history:
                let found = Salvage.records(ScanResult.self, in: data)
                let known = Set(scanHistory.map(\.id)), missing = found.records.filter { !known.contains($0.id) }
                guard !found.records.isEmpty else { continue }
                // All of them, whatever the usual number kept.
                scanHistory = (scanHistory + missing).sorted { $0.timestamp > $1.timestamp }
                back += missing.count
                persistScanHistory()
                if found.isWhole, holds(found.records.map(\.id), [ScanResult].self, historyKey) { defaults.removeObject(forKey: copy.id) }
            default: continue
            }
        }
        listSetAside()
        return back
    }

    /// Every one of these is saved and reads.
    private func holds<Record: Codable & Identifiable>(_ ids: [Record.ID], _ type: [Record].Type, _ key: String) -> Bool {
        guard let data = defaults.data(forKey: key), let saved = try? JSONDecoder().decode(type, from: data) else { return false }
        return Set(ids).isSubset(of: saved.map(\.id))
    }

    private func persistVehicles() {
        guard !frozen.contains(vehiclesKey) else { return }
        do {
            let encoded = try JSONEncoder().encode(savedVehicles)
            defaults.set(encoded, forKey: vehiclesKey)
            print("[VehicleStore] Saved \(savedVehicles.count) vehicles")
        } catch {
            print("[VehicleStore] Failed to encode vehicles: \(error)")
        }
    }

    /// Clear all saved vehicles
    func clearAllVehicles() {
        savedVehicles = []
        defaults.removeObject(forKey: vehiclesKey)
        Task { [photos] in
            do { try await photos.removeAll() }
            catch { print("[VehicleStore] Could not delete the car photos: \(error)") }
        }
        print("[VehicleStore] Cleared all vehicles")
    }

    // MARK: - Garage

    /// The cars marked as the person's own.
    var garage: [SavedVehicle] { savedVehicles.filter(\.isMine) }

    /// Records a scan. One of a car in the garage also updates that car in place; one of any
    /// other car goes to the history only.
    func recordScan(_ result: ScanResult, trimId: String? = nil) {
        guard !result.isSampleCar else { return }
        if garage.owner(of: result.vehicle) != nil {
            saveVehicle(result.vehicle, imageURL: result.vehicleImageURL, trimId: trimId, scanResult: result)
        }
        addScanResult(result)
    }

    /// Every recorded scan of a car in the garage, newest first.
    func scans(of car: SavedVehicle) -> [ScanResult] {
        let known = scanHistory.filter { garage.owner(of: $0.vehicle)?.id == car.id }
        guard let last = car.lastScanResult, !known.contains(where: { $0.id == last.id }) else { return known }
        return (known + [last]).sorted { $0.timestamp > $1.timestamp }
    }

    /// Puts a scanned car in the garage, with its newest scan and the last mileage it reported.
    @discardableResult
    func addToGarage(_ result: ScanResult) -> SavedVehicle {
        // Nothing offers the sample car; if something did, it would still not be kept.
        guard !result.isSampleCar else { return SavedVehicle(vehicle: result.vehicle) }
        if let owned = garage.owner(of: result.vehicle) { return owned }
        let known = ([result] + scanHistory.filter { $0.vehicle.isSameVehicle(as: result.vehicle) })
            .sorted { $0.timestamp > $1.timestamp }
        let newest = known[0]
        let saved = SavedVehicle(vehicle: newest.vehicle, imageURL: newest.vehicleImageURL ?? result.vehicleImageURL,
                                 lastScanned: newest.timestamp, lastScanResult: newest,
                                 currentMileage: known.lazy.compactMap(\.mileage).first.map(Double.init))
        savedVehicles.insert(saved, at: 0)
        persistVehicles()
        return saved
    }

    /// The person cleared this garage car's codes. Nothing in the app can yet.
    func recordCodesCleared(_ vehicle: VehicleInfo, at date: Date) {
        guard let id = garage.owner(of: vehicle)?.id, let index = savedVehicles.firstIndex(where: { $0.id == id }) else { return }
        savedVehicles[index].codeClears.append(CodeClear(date: date))
        persistVehicles()
    }

    private let notMineKey = "carsNotMine"

    /// The offer to add this car was turned down.
    func isNotMine(_ vehicle: VehicleInfo) -> Bool {
        (defaults.stringArray(forKey: notMineKey) ?? []).contains(vehicle.rememberedKey)
    }

    func rememberNotMine(_ vehicle: VehicleInfo) {
        guard !isNotMine(vehicle), !frozen.contains(notMineKey) else { return }
        objectWillChange.send()
        defaults.set((defaults.stringArray(forKey: notMineKey) ?? []) + [vehicle.rememberedKey], forKey: notMineKey)
    }

    /// A scanned car that is not in the garage and has not been turned down.
    func offersToAdd(_ vehicle: VehicleInfo) -> Bool {
        garage.owner(of: vehicle) == nil && !isNotMine(vehicle)
    }

    /// Clear all scan history
    func clearAllHistory() {
        scanHistory = []
        defaults.removeObject(forKey: historyKey)
        print("[VehicleStore] Cleared all scan history")
    }

    /// Clear everything (vehicles and history)
    func clearAllData() {
        clearAllVehicles()
        clearAllHistory()
        defaults.removeObject(forKey: notMineKey)
        // Asked for by the person: what was set aside goes too.
        SetAsideKeys.removeAll(in: defaults)
        frozen = []
        listSetAside()
        print("[VehicleStore] Cleared all data")
    }
}

// MARK: - Saved Vehicle Model

struct SavedVehicle: Identifiable, Codable {
    let id: UUID
    var vehicle: VehicleInfo
    var imageURL: String?
    var trimId: String?
    var dateAdded: Date
    var lastScanned: Date
    var lastScanResult: ScanResult?

    // Service tracking
    var currentMileage: Double?
    var lastOilChangeDate: Date?
    var lastOilChangeMileage: Double?
    var serviceHistory: [ServiceRecord] = []

    /// In the garage. Cars saved before this existed are.
    var isMine = true

    /// Times the person cleared this car's codes. Nothing records one yet.
    var codeClears: [CodeClear] = []

    /// How often the owner says each service is due, by the service's stored name. Empty until
    /// they set one, and then nothing is due. Names this version does not know are kept.
    var serviceIntervals: [String: ServiceInterval] = [:]

    init(id: UUID = UUID(), vehicle: VehicleInfo, imageURL: String? = nil, trimId: String? = nil, dateAdded: Date = Date(), lastScanned: Date = Date(), lastScanResult: ScanResult? = nil, currentMileage: Double? = nil, lastOilChangeDate: Date? = nil, lastOilChangeMileage: Double? = nil, serviceHistory: [ServiceRecord] = []) {
        self.id = id
        self.vehicle = vehicle
        self.imageURL = imageURL
        self.trimId = trimId
        self.dateAdded = dateAdded
        self.lastScanned = lastScanned
        self.lastScanResult = lastScanResult
        self.currentMileage = currentMileage
        self.lastOilChangeDate = lastOilChangeDate
        self.lastOilChangeMileage = lastOilChangeMileage
        self.serviceHistory = serviceHistory
    }

    // Custom decoder to handle missing fields in old data
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        vehicle = try container.decode(VehicleInfo.self, forKey: .vehicle)
        imageURL = try container.decodeIfPresent(String.self, forKey: .imageURL)
        trimId = try container.decodeIfPresent(String.self, forKey: .trimId)
        dateAdded = try container.decodeIfPresent(Date.self, forKey: .dateAdded) ?? Date()
        lastScanned = try container.decodeIfPresent(Date.self, forKey: .lastScanned) ?? Date()
        lastScanResult = try container.decodeIfPresent(ScanResult.self, forKey: .lastScanResult)
        currentMileage = try container.decodeIfPresent(Double.self, forKey: .currentMileage)
        lastOilChangeDate = try container.decodeIfPresent(Date.self, forKey: .lastOilChangeDate)
        lastOilChangeMileage = try container.decodeIfPresent(Double.self, forKey: .lastOilChangeMileage)
        serviceHistory = try container.decodeIfPresent([ServiceRecord].self, forKey: .serviceHistory) ?? []
        isMine = try container.decodeIfPresent(Bool.self, forKey: .isMine) ?? true
        codeClears = try container.decodeIfPresent([CodeClear].self, forKey: .codeClears) ?? []
        serviceIntervals = try container.decodeIfPresent([String: ServiceInterval].self, forKey: .serviceIntervals) ?? [:]
    }

    enum CodingKeys: String, CodingKey {
        case id, vehicle, imageURL, trimId, dateAdded, lastScanned, lastScanResult, isMine, codeClears
        case currentMileage, lastOilChangeDate, lastOilChangeMileage, serviceHistory, serviceIntervals
    }

    // The next oil change, by the owner's own interval. Nil until they set one.
    var nextOilChangeMileage: Double? {
        guard let lastMileage = lastOilChangeMileage, let miles = interval(for: .oilChange)?.miles, miles > 0 else { return nil }
        return lastMileage + miles
    }

    var nextOilChangeDate: Date? {
        guard let lastDate = lastOilChangeDate, let months = interval(for: .oilChange)?.months, months > 0 else { return nil }
        return Calendar.current.date(byAdding: .month, value: months, to: lastDate)
    }

    var milesUntilOilChange: Int? {
        guard let nextMileage = nextOilChangeMileage, let current = currentMileage else { return nil }
        return max(0, Int(nextMileage - current))
    }

    var isOilChangeOverdue: Bool {
        if let milesLeft = milesUntilOilChange, milesLeft <= 0 { return true }
        if let nextDate = nextOilChangeDate, nextDate < Date() { return true }
        return false
    }
}
