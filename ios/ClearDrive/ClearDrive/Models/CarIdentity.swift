//
//  CarIdentity.swift
//  ClearDrive
//
//  Which scans and which saved car are the same car. By VIN when both have one, otherwise by
//  year, make, model and trim. Two different VINs are never the same car.
//

import Foundation

extension VehicleInfo {
    /// The VIN as compared: nil when there is none.
    var vinKey: String? {
        guard let vin = vin?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(), !vin.isEmpty else { return nil }
        return vin
    }

    /// Year, make, model and trim as compared.
    var nameKey: String {
        [year, make, model, trim ?? ""]
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .joined(separator: "|")
    }

    func isSameVehicle(as other: VehicleInfo) -> Bool {
        if let mine = vinKey, let theirs = other.vinKey { return mine == theirs }
        return nameKey == other.nameKey
    }

    /// What an answer about this car is remembered under.
    var rememberedKey: String { vinKey.map { "vin:\($0)" } ?? "car:\(nameKey)" }
}

extension Array where Element == SavedVehicle {
    /// The car this is. Nil when it is none of them, and when it could be more than one and no
    /// VIN says which.
    func owner(of vehicle: VehicleInfo) -> SavedVehicle? {
        if let vin = vehicle.vinKey, let exact = first(where: { $0.vehicle.vinKey == vin }) { return exact }
        let alike = filter { $0.vehicle.isSameVehicle(as: vehicle) }
        return alike.count == 1 ? alike[0] : nil
    }
}

extension ScanResult {
    /// Not measured on a car: a test scenario, or the server's demo data.
    var isTestData: Bool { isSynthetic || (obdSource?.hasPrefix("Demo Mode") ?? false) }
}
