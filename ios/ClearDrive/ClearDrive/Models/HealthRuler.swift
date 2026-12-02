//
//  HealthRuler.swift
//  ClearDrive
//
//  Where dates are on the ruler. A day is always at least so wide, and scans are never closer
//  together than a finger can tell apart: where two are, the days between them are drawn wider
//  and the ticks with them, so every mark still stands at its own date.
//

import Foundation

nonisolated struct HealthRuler: Equatable {
    static let dayWidth = 3.1
    static let smallestGap = 30.0
    private static let day = 86_400.0

    /// Scan dates, oldest first, and where each is.
    let dates: [Date]
    let places: [Double]
    /// The ruler's ends: a little before the first scan, and today.
    let start: Date
    let end: Date
    let length: Double

    init(dates: [Date], today: Date) {
        let dates = dates.sorted()
        self.dates = dates
        let first = dates.first ?? today, last = dates.last ?? today
        start = first.addingTimeInterval(-28 * Self.day)
        // A scan stamped later than the clock now still has its place.
        end = max(today, last)
        var places: [Double] = []
        var x = first.timeIntervalSince(start) / Self.day * Self.dayWidth
        for (index, date) in dates.enumerated() {
            if index > 0 {
                let apart = date.timeIntervalSince(dates[index - 1]) / Self.day * Self.dayWidth
                x += max(apart, Self.smallestGap)
            }
            places.append(x)
        }
        self.places = places
        length = (places.last ?? x) + end.timeIntervalSince(last) / Self.day * Self.dayWidth
    }

    /// Where any date is, on the same stretched days as the scans.
    func place(of date: Date) -> Double {
        guard let first = dates.first, let last = dates.last else { return date.timeIntervalSince(start) / Self.day * Self.dayWidth }
        if date <= first { return places[0] - first.timeIntervalSince(date) / Self.day * Self.dayWidth }
        if date >= last { return places[places.count - 1] + date.timeIntervalSince(last) / Self.day * Self.dayWidth }
        let after = dates.firstIndex { $0 > date } ?? dates.count - 1
        let from = dates[after - 1], to = dates[after]
        let share = date.timeIntervalSince(from) / max(to.timeIntervalSince(from), 1)
        return places[after - 1] + (places[after] - places[after - 1]) * share
    }

    /// The scan nearest a place.
    func nearest(to place: Double) -> Int? {
        places.indices.min { abs(places[$0] - place) < abs(places[$1] - place) }
    }

    /// The scan a flick that would end at `place` settles on. It always moves on from a scan
    /// it was clearly thrown away from.
    func settled(_ place: Double, from current: Int, velocity: Double) -> Int? {
        guard let nearest = nearest(to: place) else { return nil }
        guard nearest == current, abs(velocity) > 0.25 else { return nearest }
        return min(max(current + (velocity > 0 ? 1 : -1), 0), places.count - 1)
    }

    struct Tick: Equatable { let place: Double; let isMonth: Bool }

    /// A tick a week, longer every fourth, none past today.
    var ticks: [Tick] {
        var ticks: [Tick] = []
        var date = start, index = 0
        while date <= end, index < 2_000 {
            ticks.append(Tick(place: place(of: date), isMonth: index % 4 == 0))
            date = date.addingTimeInterval(7 * Self.day)
            index += 1
        }
        return ticks
    }

    struct Month: Equatable { let place: Double; let date: Date }

    /// The first of each month on the ruler, leaving out any that would touch the one before it.
    func months(apart: Double, calendar: Calendar = .current) -> [Month] {
        var months: [Month] = []
        guard var date = calendar.dateInterval(of: .month, for: start)?.start else { return [] }
        while date <= end, months.count < 1_000 {
            if date >= start {
                let place = place(of: date)
                if months.last.map({ place - $0.place >= apart }) ?? true { months.append(Month(place: place, date: date)) }
            }
            guard let next = calendar.date(byAdding: .month, value: 1, to: date) else { break }
            date = next
        }
        return months
    }
}
