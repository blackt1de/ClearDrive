//
//  CarDeck.swift
//  ClearDrive
//
//  The cars the screens show, worked out once when the store changes.
//

import SwiftUI

@Observable
final class CarDeck {
    /// The garage, in the order the cars were added.
    private(set) var garage: [CarSubject] = []
    /// With an empty garage, the last car scanned. It is not the person's.
    private(set) var visitor: CarSubject?

    nonisolated deinit {}

    func update(_ store: VehicleStore, _ photos: CarPhotoStore) {
        let cars = store.garage
            .sorted { $0.dateAdded == $1.dateAdded ? $0.id.uuidString < $1.id.uuidString : $0.dateAdded < $1.dateAdded }
            .map { CarSubject($0, photos: photos) }
        if cars != garage { garage = cars }
        let last = cars.isEmpty ? store.scanHistory.max { $0.timestamp < $1.timestamp } : nil
        visitor = last.map { CarSubject($0, garage: [], photos: photos) }
    }

    /// The cars Home turns through.
    var home: [CarSubject] { garage.isEmpty ? visitor.map { [$0] } ?? [] : garage }

    func subject(_ id: UUID?) -> CarSubject? { garage.first { $0.saved?.id == id } }

    /// What of the store the deck depends on.
    struct Key: Equatable {
        let cars: [String]
        let scans: [UUID]

        init(_ store: VehicleStore) {
            cars = store.savedVehicles.map {
                "\($0.id)|\($0.lastScanResult?.id.uuidString ?? "")|\($0.currentMileage ?? -1)|\($0.lastOilChangeDate?.timeIntervalSince1970 ?? 0)|\($0.lastOilChangeMileage ?? -1)|\($0.serviceHistory.count)|\($0.intervalKey)|\($0.isMine)|\($0.imageURL ?? "")"
            }
            scans = store.scanHistory.map(\.id)
        }
    }
}
