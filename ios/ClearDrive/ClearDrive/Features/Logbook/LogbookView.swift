//
//  LogbookView.swift
//  ClearDrive
//
//  One car's fuel fill-ups and expenses. Totals only: what was spent, how much fuel, how far, and
//  fuel economy between two full fill-ups when the numbers are there, otherwise Unavailable with
//  the reason. No predictions, no sample entries.
//

import SwiftUI

struct LogbookView: View {
    let carID: UUID
    let carName: String
    /// The garage car, to stand at the top. Nil where there is none to show.
    var car: SavedVehicle?
    var store: LogbookStore = .shared
    /// Set by tests and captures. Otherwise the app's units switch decides.
    var fixedUnits: LogbookUnits?
    @AppStorage("useMetricUnits") private var useMetricUnits = false
    private var units: LogbookUnits { fixedUnits ?? LogbookUnits(useMetric: useMetricUnits) }

    /// Set by tests. Otherwise the phone's own day.
    var today = Date()

    @State private var editing: Editing?
    @State private var exportURL: URL?
    @State private var exportFailed = false
    @State private var showsTotals = false
    @Namespace private var zoom
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What the form sheet is for.
    private struct Editing: Identifiable {
        let entry: LogEntry?
        /// The row it opened from.
        var id: UUID { entry?.id ?? Self.new }
        static let new = UUID()
    }

    var body: some View {
        let entries = store.entries(for: carID)
        FormPage("Logbook") {
            CarLine(carName)
            stage
            if entries.isEmpty { emptyWords } else { spent(entries) }
            YearStrip(months: LogbookMath.months(withEntriesInYearOf: today, entries), today: today)
                .padding(.top, 18)
            notices
            Button(entries.isEmpty ? "Add the first entry" : "Add a fill-up or expense") { editing = Editing(entry: nil) }
                .buttonStyle(MainButtonStyle())
                .disabled(store.isReadOnly)
                .matchedTransitionSource(id: Editing.new, in: zoom)
                .accessibilityIdentifier("logbook.add")
                .padding(.top, 18)
            if !entries.isEmpty {
                economyRow(entries).padding(.top, 18)
                months(entries)
                more(entries)
            }
        }
        .wideSheet()
        .graphite()
        .sheet(item: $editing) { item in
            LogEntryForm(carID: carID, existing: item.entry, store: store, units: units, car: car, carName: carName)
                .navigationTransition(.zoom(sourceID: item.id, in: zoom))
        }
    }

    // MARK: The car

    @ViewBuilder private var stage: some View {
        if let car {
            FormCar(car: car)
                .padding(.horizontal, -Measure.margin)
                .padding(.top, 4)
        } else {
            Color.clear.frame(height: 18)
        }
    }

    private func spent(_ entries: [LogEntry]) -> some View {
        let sums = LogbookMath.spent(inYearOf: today, entries)
        let year = today.formatted(.dateTime.year().locale(units.locale))
        return VStack(alignment: .leading, spacing: 2) {
            if sums.isEmpty {
                Prose(Reading.unavailable, .verdict).foregroundStyle(Palette.subtext)
                Prose("No amount written down in \(year)", .label).foregroundStyle(Palette.subtext)
            } else {
                ForEach(sums.keys.sorted(), id: \.self) { SettlingFigure(units.moneyText(sums[$0] ?? 0, code: $0), .verdict) }
                Prose("Spent in \(year)", .label).foregroundStyle(Palette.subtext)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("logbook.spent")
        .padding(.top, 8)
    }

    private var emptyWords: some View {
        VStack(alignment: .leading, spacing: 4) {
            Prose("Nothing logged yet", .verdict).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            Prose("Write down a fill-up or an expense and what this car costs stands here, month by month.").foregroundStyle(Palette.subtext)
            Prose("Fuel economy needs two fill-ups to the top of the tank, with the mileage on both.", .label)
                .foregroundStyle(Palette.subtext)
                .padding(.top, 4)
        }
        .padding(.top, 8)
    }

    @ViewBuilder private var notices: some View {
        if let notice = store.notice { Prose(notice).padding(.top, 14) }
        if store.saveFailed { Prose("The last change could not be saved. Free some space on the phone and try again.").padding(.top, 14) }
    }

    private func economyRow(_ entries: [LogEntry]) -> some View {
        let economy = LogbookMath.latestEconomy(entries)
        let detail = if case .unavailable(let reason) = economy { reason.words } else { "Between your last two full fill-ups" }
        return Rules {
            FormRow("Fuel economy", detail: detail) {
                SettlingFigure(economyText(economy), .body)
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Months

    private func months(_ entries: [LogEntry]) -> some View {
        let economies = LogbookMath.economyBetweenFullFillUps(entries)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(LogbookMath.byMonth(entries)) { month in
                HStack(alignment: .firstTextBaseline) {
                    SubHeading(title(of: month))
                    Spacer(minLength: 8)
                    Prose(month.spent.keys.sorted().map { units.moneyText(month.spent[$0] ?? 0, code: $0) }.joined(separator: " + "), .label)
                        .foregroundStyle(Palette.subtext)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                .padding(.top, Measure.section + 6)
                .padding(.bottom, 8)
                Rules {
                    ForEach(month.entries) { entry in
                        Button { editing = Editing(entry: entry) } label: {
                            LogEntryRow(entry: entry, economy: economies[entry.id], units: units)
                        }
                        .buttonStyle(RowPress(feedback: .row))
                        .disabled(store.isReadOnly)
                        .opensFrom(entry.id, zoom)
                        .accessibilityIdentifier("logbook.entry")
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -14)))
                    }
                }
            }
        }
        .animation(reduceMotion ? Motion.fade : Motion.settle, value: entries)
    }

    /// The month, with its year when it is not this one.
    private func title(of month: LogbookMath.Month) -> String {
        let isThisYear = Calendar.current.isDate(month.start, equalTo: today, toGranularity: .year)
        return month.start.formatted((isThisYear ? Date.FormatStyle().month(.wide) : .dateTime.month(.wide).year()).locale(units.locale))
    }

    // MARK: Totals and the spreadsheet

    private func more(_ entries: [LogEntry]) -> some View {
        let totals = LogbookMath.totals(entries)
        return VStack(alignment: .leading, spacing: 0) {
            GroupLabel("Everything")
            Rules {
                UnfoldRow(title: "All time", detail: "\(entries.count) \(entries.count == 1 ? "entry" : "entries")", isOpen: $showsTotals) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(spendRows(totals).enumerated()), id: \.offset) { _, row in
                            LedgerRow(label: row.label, value: row.value)
                        }
                        LedgerRow(label: "Fill-ups", value: totals.fillUps.formatted(.number.locale(units.locale)))
                        LedgerRow(label: "Fuel added", value: fuelText(totals),
                                  remark: totals.fillUpsWithoutFuel > 0 && totals.fuelLiters > 0 ? "  \(totals.fillUpsWithoutFuel) with no fuel amount" : "")
                        LedgerRow(label: "Distance logged", value: totals.distanceKm.map { units.distanceText(km: $0) } ?? Reading.unavailable)
                    }
                }
                if let exportURL {
                    ShareLink(item: exportURL) {
                        FormRow("Share the spreadsheet", detail: "Kilometers and liters, one row for each entry") { FormValue("CSV", color: Palette.link) }
                    }
                    .buttonStyle(RowPress())
                } else {
                    RowButton("Make a spreadsheet", detail: exportFailed ? "The file could not be made. Try again." : "Kilometers and liters, one row for each entry") {
                        do { exportURL = try LogbookCSV.write(entries, carName: carName) } catch { exportFailed = true }
                    } trailing: { FormValue("CSV", color: Palette.subtext) }
                }
            }
        }
        .onChange(of: entries) { exportURL = nil }
    }

    private func spendRows(_ totals: LogbookMath.Totals) -> [(label: String, value: String)] {
        guard !totals.spent.isEmpty else { return [("Total spent", Reading.unavailable)] }
        let codes = totals.spent.keys.sorted()
        var rows: [(String, String)] = codes.map { code in
            (codes.count > 1 ? "Total spent (\(code))" : "Total spent", units.moneyText(totals.spent[code] ?? 0, code: code))
        }
        for category in LogCategory.allCases {
            guard let byCode = totals.spentByCategory[category] else { continue }
            for code in byCode.keys.sorted() {
                rows.append((codes.count > 1 ? "\(category.title) (\(code))" : category.title,
                             units.moneyText(byCode[code] ?? 0, code: code)))
            }
        }
        return rows
    }

    private func fuelText(_ totals: LogbookMath.Totals) -> String {
        totals.fillUps > 0 && totals.fuelLiters > 0 ? units.volumeText(liters: totals.fuelLiters) : Reading.unavailable
    }

    private func economyText(_ economy: LogbookMath.Economy) -> String {
        switch economy {
        case .value(let per100, _, _): units.economyText(litersPer100Km: per100)
        case .unavailable: Reading.unavailable
        }
    }
}

private struct LogEntryRow: View {
    let entry: LogEntry
    let economy: LogbookMath.Economy?
    let units: LogbookUnits
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        VStack(alignment: .leading, spacing: 3) {
            layout {
                Prose(entry.kind == .fillUp ? "Fill-up" : entry.category.title).foregroundStyle(Palette.ink)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Text(entry.cost.map { units.moneyText($0.amount, code: $0.currencyCode) } ?? Reading.unavailable)
                    .font(Face.body.font(size: Face.body.scaledSize(typeSize)))
                    .foregroundStyle(entry.cost == nil ? Palette.subtext : Palette.ink)
                    .monospacedDigit()
            }
            Prose(details, .label).foregroundStyle(Palette.subtext)
            if let economy {
                Prose(economyLine(economy), .label).foregroundStyle(Palette.subtext)
            }
            if !entry.note.isEmpty { Prose(entry.note, .label).foregroundStyle(Palette.subtext) }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, Measure.rowPadding)
        .frame(maxWidth: .infinity, minHeight: Measure.target, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens this entry")
    }

    private var details: String {
        var parts = [units.dateText(entry.date)]
        parts.append(entry.odometerKm.map { units.distanceText(km: $0) } ?? "Mileage unavailable")
        if entry.kind == .fillUp {
            parts.append(entry.fuelLiters.map { units.volumeText(liters: $0) } ?? "Fuel unavailable")
            parts.append(entry.isFullTank ? "Tank full" : "Tank not full")
        }
        return parts.joined(separator: ", ")
    }

    private func economyLine(_ economy: LogbookMath.Economy) -> String {
        switch economy {
        case .value(let per100, _, _): "\(units.economyText(litersPer100Km: per100)) since the last full fill-up"
        case .unavailable(let reason): "Economy unavailable. \(reason.words)"
        }
    }
}

extension LogbookView {
    init(car: SavedVehicle) { self.init(carID: car.id, carName: car.vehicle.displayName, car: car) }
}
