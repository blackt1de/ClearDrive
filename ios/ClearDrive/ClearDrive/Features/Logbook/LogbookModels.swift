//
//  LogbookModels.swift
//  ClearDrive
//
//  A car's fuel fill-ups and expenses, as the owner wrote them. Distances are kept in kilometers
//  and fuel in liters whatever units the phone shows, so nothing is converted twice. Money is
//  kept as exact decimal text with its own currency; amounts in different currencies are never
//  added together.
//

import Foundation

nonisolated enum LogKind: String, Codable, Sendable { case fillUp, expense }

nonisolated enum LogCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case fuel, maintenance, repairs, tires, insurance, registration, parking, cleaning, accessories, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fuel: "Fuel"
        case .maintenance: "Maintenance"
        case .repairs: "Repairs"
        case .tires: "Tires"
        case .insurance: "Insurance"
        case .registration: "Registration and fees"
        case .parking: "Parking and tolls"
        case .cleaning: "Cleaning"
        case .accessories: "Accessories"
        case .other: "Other"
        }
    }

    /// The categories an expense can have: fuel belongs to fill-ups.
    static var forExpenses: [LogCategory] { allCases.filter { $0 != .fuel } }
}

/// An amount of money and the currency it was in. The amount is stored as text so it comes back
/// exactly as written.
nonisolated struct Money: Codable, Equatable, Hashable, Sendable {
    var amount: Decimal
    /// ISO 4217, such as "USD".
    var currencyCode: String

    init(amount: Decimal, currencyCode: String) {
        self.amount = amount
        self.currencyCode = currencyCode
    }

    private enum CodingKeys: String, CodingKey { case amount, currencyCode }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let text = try container.decode(String.self, forKey: .amount)
        guard let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else {
            throw DecodingError.dataCorruptedError(forKey: .amount, in: container, debugDescription: "Not a number: \(text)")
        }
        amount = value
        currencyCode = try container.decode(String.self, forKey: .currencyCode)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.plain(amount), forKey: .amount)
        try container.encode(currencyCode, forKey: .currencyCode)
    }

    /// The amount with a point and no grouping, for files.
    static func plain(_ amount: Decimal) -> String {
        NSDecimalNumber(decimal: amount).description(withLocale: Locale(identifier: "en_US_POSIX"))
    }
}

nonisolated struct LogEntry: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var kind: LogKind
    /// Fuel for a fill-up.
    var category: LogCategory
    var date: Date
    /// Missing is nil and shown as Unavailable.
    var odometerKm: Double?
    var cost: Money?
    /// Fill-ups only.
    var fuelLiters: Double?
    /// Fill-ups only: the tank was filled to the top. Economy needs this.
    var isFullTank: Bool
    var note: String

    init(id: UUID = UUID(), kind: LogKind, category: LogCategory? = nil, date: Date, odometerKm: Double? = nil,
         cost: Money? = nil, fuelLiters: Double? = nil, isFullTank: Bool = false, note: String = "") {
        self.id = id
        self.kind = kind
        self.category = kind == .fillUp ? .fuel : (category ?? .other)
        self.date = date
        self.odometerKm = odometerKm
        self.cost = cost
        self.fuelLiters = fuelLiters
        self.isFullTank = kind == .fillUp ? isFullTank : false
        self.note = note
    }
}

/// Everything in the logbook, in the one Codable type the backup includes.
///
/// For the backup: store this value as it is (for example under the key `logbook`) and give it
/// back to `LogbookStore.restore(_:)`. `cars` is keyed by the car's id (`SavedVehicle.id`
/// `.uuidString`). Unknown newer versions are refused, never guessed at.
nonisolated struct LogbookBackup: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version: Int
    var cars: [String: [LogEntry]]

    init(version: Int = LogbookBackup.currentVersion, cars: [String: [LogEntry]] = [:]) {
        self.version = version
        self.cars = cars
    }

    var isEmpty: Bool { cars.values.allSatisfy(\.isEmpty) }
}
