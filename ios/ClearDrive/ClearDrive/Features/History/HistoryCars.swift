//
//  HistoryCars.swift
//  ClearDrive
//
//  Which stored scans are one car's. By VIN when both scans have one, otherwise by year, make,
//  model and trim. Two different VINs are never one car, and a scan that could belong to more
//  than one car is not guessed into either.
//

import Foundation

/// A car as History knows it.
struct HistoryCar: Identifiable, Equatable {
    /// The VIN, or the four names when no scan of it had a VIN.
    let id: String
    let name: String
    let scans: [UUID]

    static func == (a: HistoryCar, b: HistoryCar) -> Bool { a.id == b.id && a.name == b.name && a.scans == b.scans }
}

enum HistoryCars {
    static func vin(_ vehicle: VehicleInfo) -> String? {
        guard let vin = vehicle.vin?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(), !vin.isEmpty else { return nil }
        return vin
    }

    static func names(_ vehicle: VehicleInfo) -> String {
        [vehicle.year, vehicle.make, vehicle.model, vehicle.trim ?? ""]
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .joined(separator: "|")
    }

    static func isSame(_ a: VehicleInfo, _ b: VehicleInfo) -> Bool {
        if let mine = vin(a), let theirs = vin(b) { return mine == theirs }
        return names(a) == names(b)
    }

    /// The cars in these scans, most recently scanned first. A scan with no VIN joins the one
    /// car of its name; with two or more VINs under that name it stands as a car of its own.
    static func all(in scans: [ScanResult]) -> [HistoryCar] {
        var vinsByName: [String: Set<String>] = [:]
        for scan in scans { if let vin = vin(scan.vehicle) { vinsByName[names(scan.vehicle), default: []].insert(vin) } }
        func key(_ scan: ScanResult) -> String {
            if let vin = vin(scan.vehicle) { return "vin:\(vin)" }
            let name = names(scan.vehicle)
            if let vins = vinsByName[name], vins.count == 1, let only = vins.first { return "vin:\(only)" }
            return "car:\(name)"
        }
        var order: [String] = []
        var byKey: [String: [ScanResult]] = [:]
        for scan in newestFirst(scans) {
            let key = key(scan)
            if byKey[key] == nil { order.append(key) }
            byKey[key, default: []].append(scan)
        }
        return order.compactMap { key in
            guard let scans = byKey[key], let newest = scans.first else { return nil }
            return HistoryCar(id: key, name: newest.vehicle.displayName, scans: scans.map(\.id))
        }
    }

    /// Newest first. Scans of one moment keep one order.
    static func newestFirst(_ scans: [ScanResult]) -> [ScanResult] {
        scans.sorted { $0.timestamp == $1.timestamp ? $0.id.uuidString < $1.id.uuidString : $0.timestamp > $1.timestamp }
    }
}
