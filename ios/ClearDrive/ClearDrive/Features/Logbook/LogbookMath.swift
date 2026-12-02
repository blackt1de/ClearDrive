//
//  LogbookMath.swift
//  ClearDrive
//
//  Totals and fuel economy. Totals add what was written. Economy is worked out only between two
//  full fill-ups with the mileage written down on both and every litre in between recorded;
//  otherwise it is Unavailable, with the reason. Nothing is estimated, averaged across gaps or
//  predicted.
//

import Foundation

nonisolated enum LogbookMath {
    struct Totals: Equatable, Sendable {
        /// Money by currency. Different currencies are never added together.
        var spent: [String: Decimal] = [:]
        var spentByCategory: [LogCategory: [String: Decimal]] = [:]
        var fillUps = 0
        var expenses = 0
        /// Liters of fuel written down on fill-ups.
        var fuelLiters = 0.0
        /// Fill-ups with no fuel amount, so the fuel total leaves them out.
        var fillUpsWithoutFuel = 0
        /// First to last mileage written down. Nil with fewer than two readings.
        var distanceKm: Double?
        var entriesWithoutCost = 0
    }

    static func totals(_ entries: [LogEntry]) -> Totals {
        var totals = Totals()
        for entry in entries {
            switch entry.kind {
            case .fillUp:
                totals.fillUps += 1
                if let liters = entry.fuelLiters { totals.fuelLiters += liters } else { totals.fillUpsWithoutFuel += 1 }
            case .expense:
                totals.expenses += 1
            }
            if let cost = entry.cost {
                totals.spent[cost.currencyCode, default: 0] += cost.amount
                totals.spentByCategory[entry.category, default: [:]][cost.currencyCode, default: 0] += cost.amount
            } else {
                totals.entriesWithoutCost += 1
            }
        }
        let readings = entries.compactMap(\.odometerKm)
        if readings.count >= 2, let low = readings.min(), let high = readings.max(), high > low {
            totals.distanceKm = high - low
        }
        return totals
    }

    // MARK: This year, and by month

    /// What was written down as spent in a year, by currency. Empty when nothing has an amount.
    static func spent(inYearOf date: Date, _ entries: [LogEntry], calendar: Calendar = .current) -> [String: Decimal] {
        entries.reduce(into: [:]) { sums, entry in
            guard let cost = entry.cost, calendar.isDate(entry.date, equalTo: date, toGranularity: .year) else { return }
            sums[cost.currencyCode, default: 0] += cost.amount
        }
    }

    /// The months of a year, from 1, that have an entry.
    static func months(withEntriesInYearOf date: Date, _ entries: [LogEntry], calendar: Calendar = .current) -> Set<Int> {
        Set(entries.filter { calendar.isDate($0.date, equalTo: date, toGranularity: .year) }.map { calendar.component(.month, from: $0.date) })
    }

    struct Month: Identifiable, Equatable, Sendable {
        let start: Date
        /// Newest first.
        let entries: [LogEntry]
        let spent: [String: Decimal]
        var id: Date { start }
    }

    /// The entries by month, newest first, in the order given inside each.
    static func byMonth(_ entries: [LogEntry], calendar: Calendar = .current) -> [Month] {
        Dictionary(grouping: entries) { calendar.dateInterval(of: .month, for: $0.date)?.start ?? $0.date }
            .map { start, list in
                Month(start: start, entries: list, spent: list.reduce(into: [:]) { sums, entry in
                    if let cost = entry.cost { sums[cost.currencyCode, default: 0] += cost.amount }
                })
            }
            .sorted { $0.start > $1.start }
    }

    // MARK: Economy

    enum Reason: String, Equatable, Sendable {
        case needsTwoFullFillUps
        case missingMileage
        case missingFuel
        case mileageNotIncreasing

        /// Plain words for why there is no number.
        var words: String {
            switch self {
            case .needsTwoFullFillUps: "Fuel economy needs two fill-ups where the tank was filled to the top."
            case .missingMileage: "The mileage is missing on one of the two full fill-ups."
            case .missingFuel: "A fill-up between the two full ones has no fuel amount."
            case .mileageNotIncreasing: "The mileage does not go up between the two full fill-ups."
            }
        }
    }

    enum Economy: Equatable, Sendable {
        case value(litersPer100Km: Double, distanceKm: Double, liters: Double)
        case unavailable(Reason)
    }

    /// Fill-ups in the order they happened: by date, then by mileage.
    static func ordered(_ entries: [LogEntry]) -> [LogEntry] {
        entries.filter { $0.kind == .fillUp }.sorted {
            if $0.date != $1.date { return $0.date < $1.date }
            return ($0.odometerKm ?? -1) < ($1.odometerKm ?? -1)
        }
    }

    /// For each full fill-up that has a full fill-up before it: the fuel used since that one.
    /// A fill-up not in the result is the first full one, or not full.
    static func economyBetweenFullFillUps(_ entries: [LogEntry]) -> [UUID: Economy] {
        let fills = ordered(entries)
        let fullIndexes = fills.indices.filter { fills[$0].isFullTank }
        var result: [UUID: Economy] = [:]
        for (earlier, later) in zip(fullIndexes, fullIndexes.dropFirst()) {
            result[fills[later].id] = economy(from: fills[earlier], through: fills[(earlier + 1)...later])
        }
        return result
    }

    /// Between the last two full fill-ups, or why there is nothing to show.
    static func latestEconomy(_ entries: [LogEntry]) -> Economy {
        let fills = ordered(entries)
        let full = fills.filter(\.isFullTank)
        guard full.count >= 2, let last = full.last, let results = economyBetweenFullFillUps(entries)[last.id] else {
            return .unavailable(.needsTwoFullFillUps)
        }
        return results
    }

    private static func economy(from start: LogEntry, through span: ArraySlice<LogEntry>) -> Economy {
        guard let end = span.last, let startKm = start.odometerKm, let endKm = end.odometerKm else {
            return .unavailable(.missingMileage)
        }
        guard endKm > startKm else { return .unavailable(.mileageNotIncreasing) }
        var liters = 0.0
        for fill in span {
            guard let amount = fill.fuelLiters, amount > 0 else { return .unavailable(.missingFuel) }
            liters += amount
        }
        let distance = endKm - startKm
        return .value(litersPer100Km: liters / distance * 100, distanceKm: distance, liters: liters)
    }
}
