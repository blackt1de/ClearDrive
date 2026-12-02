//
//  ScanTimeline.swift
//  ClearDrive
//
//  History, by month, for one car or all of them.
//

import Foundation

struct ScanMonth: Identifiable {
    /// The first moment of the month.
    let start: Date
    /// Newest first.
    let scans: [ScanResult]
    var id: Date { start }

    func title(now: Date = .now, calendar: Calendar = .current) -> String {
        let sameYear = calendar.isDate(start, equalTo: now, toGranularity: .year)
        return start.formatted(sameYear ? Date.FormatStyle().month(.wide) : Date.FormatStyle().month(.wide).year())
    }
}

enum ScanTimeline {
    /// Newest month first, newest scan first in each.
    static func months(_ scans: [ScanResult], calendar: Calendar = .current) -> [ScanMonth] {
        Dictionary(grouping: scans) { calendar.dateInterval(of: .month, for: $0.timestamp)?.start ?? $0.timestamp }
            .map { ScanMonth(start: $0.key, scans: $0.value.sorted { $0.timestamp > $1.timestamp }) }
            .sorted { $0.start > $1.start }
    }

    /// The cars in these scans, most recently scanned first, each once.
    static func cars(in scans: [ScanResult]) -> [VehicleInfo] {
        scans.sorted { $0.timestamp > $1.timestamp }.reduce(into: []) { found, scan in
            if !found.contains(where: { $0.isSameVehicle(as: scan.vehicle) }) { found.append(scan.vehicle) }
        }
    }

    static func filter(_ scans: [ScanResult], car: VehicleInfo?, rating: SafetyRating?) -> [ScanResult] {
        scans.filter { scan in
            (car.map { $0.isSameVehicle(as: scan.vehicle) } ?? true) && (rating.map { $0 == scan.safetyRating } ?? true)
        }
    }

    /// "2 codes: P0420, P0300"
    static func codeLine(_ scan: ScanResult) -> String {
        switch scan.codes.count {
        case 0: ScanPair.couldLook(scan) ? "No codes" : "No codes reported"
        case 1: scan.codes[0].code
        case 2: scan.codes.map(\.code).joined(separator: " and ")
        default: "\(scan.codes[0].code) and \(scan.codes.count - 1) more"
        }
    }
}
