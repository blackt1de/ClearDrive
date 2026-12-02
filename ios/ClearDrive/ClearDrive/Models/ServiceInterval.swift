//
//  ServiceInterval.swift
//  ClearDrive
//
//  How often one car's owner says a service is due. The app knows no car's own interval and
//  assumes none: without one set here, nothing is ever due.
//

import Foundation

nonisolated struct ServiceInterval: Codable, Equatable, Sendable {
    /// In miles, whatever unit it was typed in.
    var miles: Double?
    var months: Int?
    /// The owner took a common shop interval as it was offered.
    var isCommon = false

    init(miles: Double? = nil, months: Int? = nil, isCommon: Bool = false) {
        self.miles = miles
        self.months = months
        self.isCommon = isCommon
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        miles = try container.decodeIfPresent(Double.self, forKey: .miles)
        months = try container.decodeIfPresent(Int.self, forKey: .months)
        isCommon = try container.decodeIfPresent(Bool.self, forKey: .isCommon) ?? false
    }

    /// Says how often something is due. Nothing else counts as an interval.
    var isSet: Bool { (miles ?? 0) > 0 || (months ?? 0) > 0 }

    /// "5,000 miles or 6 months"
    @MainActor func text(_ units: UnitConverter) -> String {
        var parts: [String] = []
        if let miles, miles > 0 { parts.append("\(units.roundDistance(miles)) \(units.distanceUnit())") }
        if let months, months > 0 { parts.append(months == 1 ? "1 month" : "\(months) months") }
        return parts.joined(separator: " or ")
    }

    /// What many shops use. Not any car's own, and never used until the owner takes it.
    @MainActor static func common(for type: ServiceType) -> ServiceInterval? {
        switch type {
        case .oilChange: ServiceInterval(miles: 5000, months: 6, isCommon: true)
        case .tireRotation: ServiceInterval(miles: 7500, isCommon: true)
        case .brakeService: ServiceInterval(miles: 30_000, isCommon: true)
        case .airFilter: ServiceInterval(miles: 15_000, isCommon: true)
        case .transmission, .coolant, .sparkPlugs, .other: nil
        }
    }
}

extension UnitConverter {
    /// A distance as it was typed: rounded, so 8,000 km kept as miles reads 8,000 km again.
    func roundDistance(_ miles: Double) -> String {
        Int((useMetric ? miles * MileageField.kilometersPerMile : miles).rounded()).formatted(.number.grouping(.automatic))
    }
}

extension ServiceType {
    /// The services an interval can be set for.
    static var withIntervals: [ServiceType] { allCases.filter { $0 != .other } }
}

extension SavedVehicle {
    /// The owner's interval for a service. Nil when none is set.
    func interval(for type: ServiceType) -> ServiceInterval? {
        serviceIntervals[type.rawValue].flatMap { $0.isSet ? $0 : nil }
    }

    /// Changes whenever an interval does, for screens that redraw only when something changed.
    var intervalKey: String {
        serviceIntervals.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value.miles ?? -1):\($0.value.months ?? -1)" }.joined(separator: ",")
    }
}
