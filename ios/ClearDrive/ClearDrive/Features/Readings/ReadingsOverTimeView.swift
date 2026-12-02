//
//  ReadingsOverTimeView.swift
//  ClearDrive
//
//  What each scan of one car recorded, as a dated table, newest first. Only recorded values:
//  no average, no trend and nothing between two scans. A value a scan did not record is
//  unavailable, and the time between scans is said.
//

import SwiftUI

/// One scan's readings.
struct RecordedReadings: Identifiable, Equatable {
    let id: UUID
    let date: Date
    let coolant: Int?
    let rpm: Int?
    let speed: Int?
    let mileage: Int?
    let source: String?
    /// Whole days since the scan before it. Nil for the first.
    let daysSince: Int?

    var isEmpty: Bool { coolant == nil && rpm == nil && speed == nil && mileage == nil }

    /// Newest first.
    static func list(_ health: CarHealth, calendar: Calendar = .current) -> [RecordedReadings] {
        health.points.enumerated().map { index, point in
            let before = index > 0 ? health.points[index - 1].date : nil
            let days = before.flatMap { calendar.dateComponents([.day], from: calendar.startOfDay(for: $0), to: calendar.startOfDay(for: point.date)).day }
            return RecordedReadings(id: point.id, date: point.date, coolant: point.coolant, rpm: point.rpm, speed: point.speed,
                                    mileage: point.mileage, source: point.source, daysSince: days)
        }.reversed()
    }

    static func gap(_ days: Int) -> String {
        days == 0 ? "Same day as the scan before it" : days == 1 ? "1 day after the scan before it" : "\(days) days after the scan before it"
    }

    /// "In 3 of 9 scans", so an absence is seen before the table.
    static func counted(_ all: [RecordedReadings]) -> String {
        let have = all.filter { !$0.isEmpty }.count
        return have == all.count ? "Every scan recorded at least one reading." : "\(have) of \(all.count) scans recorded a reading."
    }
}

struct ReadingsOverTimeView: View {
    let carID: UUID
    @EnvironmentObject private var store: VehicleStore
    @AppStorage("useMetricUnits") private var useMetricUnits = false
    /// Scans opened where they stand. Nil until the person opens or closes one: the newest is open.
    @State private var open: Set<UUID>?
    private var units: UnitConverter { UnitConverter(useMetric: useMetricUnits) }

    var body: some View {
        let car = store.garage.first { $0.id == carID }
        let parts = CarHealth.split(car.map { store.scans(of: $0) } ?? [], clears: car?.codeClears ?? [])
        FormPage("Readings over time") {
            if let car {
                CarLine(car.vehicle.displayName)
                stage(car, parts.real ?? parts.test)
            }
            if let health = parts.real { table(health) }
            else if parts.test == nil {
                Prose("No scans yet", .verdict).accessibilityAddTraits(.isHeader).padding(.top, 8)
                Prose("Scan this car and what it reports is listed here.").foregroundStyle(Palette.subtext).padding(.top, 4)
            }
            // Never put together with real scans.
            if let test = parts.test {
                Prose("Test data, not real scans", .label)
                    .foregroundStyle(Palette.zoneCaution)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, parts.real == nil ? 8 : Measure.section + 18)
                table(test)
            }
        }
        .wideSheet()
        .graphite()
    }

    /// The car, and the months of this year it was scanned in.
    private func stage(_ car: SavedVehicle, _ health: CarHealth?) -> some View {
        let calendar = Calendar.current
        let months = Set((health?.points ?? []).filter { calendar.isDate($0.date, equalTo: .now, toGranularity: .year) }
            .map { calendar.component(.month, from: $0.date) })
        return VStack(spacing: 0) {
            FormCar(car: car)
                .accessibilityHint("Months of this year with a scan are lit")
                .padding(.horizontal, -Measure.margin)
                .padding(.top, 4)
            YearStrip(months: months).padding(.top, 10)
        }
    }

    @ViewBuilder private func table(_ health: CarHealth) -> some View {
        let all = RecordedReadings.list(health)
        VStack(alignment: .leading, spacing: 4) {
            SettlingFigure(health.countLine, .verdict).accessibilityAddTraits(.isHeader)
            Prose("\(RecordedReadings.counted(all)) Nothing is worked out between them.").foregroundStyle(Palette.subtext)
        }
        .padding(.top, 8)
        .padding(.bottom, Measure.section)
        Rules {
            ForEach(all) { scan in
                UnfoldRow(title: scan.date.formatted(date: .abbreviated, time: .shortened), detail: line(scan, health), isOpen: binding(scan, all)) {
                    VStack(alignment: .leading, spacing: 0) {
                        Ledger(rows: [("Coolant", Reading.text(scan.coolant) { units.temperature($0) }),
                                      ("Engine speed", Reading.text(scan.rpm) { "\($0.formatted()) rpm" }),
                                      ("Speed", Reading.text(scan.speed) { units.speed($0) }),
                                      ("Mileage", Reading.text(scan.mileage) { units.distance(Double($0)) })])
                        if health.hasSeveralSources {
                            Prose("Read by \(Reading.text(scan.source))", .label).foregroundStyle(Palette.subtext).padding(.top, 6)
                        }
                    }
                    .padding(.leading, 18)
                    .overlay(alignment: .leading) { Capsule().fill(Palette.zoneOK).frame(width: 2).padding(.vertical, 8).accessibilityHidden(true) }
                    .modifier(Indented(by: 18))
                }
            }
        }
    }

    /// When it was, and that it recorded nothing if it did.
    private func line(_ scan: RecordedReadings, _ health: CarHealth) -> String {
        [scan.isEmpty ? "No reading recorded" : nil, scan.daysSince.map(RecordedReadings.gap) ?? "The first scan"].compactMap { $0 }.joined(separator: ". ")
    }

    private func binding(_ scan: RecordedReadings, _ all: [RecordedReadings]) -> Binding<Bool> {
        let shown = open ?? Set(all.prefix(1).map(\.id))
        return Binding { shown.contains(scan.id) } set: { isOn in
            var new = shown
            if isOn { new.insert(scan.id) } else { new.remove(scan.id) }
            open = new
        }
    }
}
