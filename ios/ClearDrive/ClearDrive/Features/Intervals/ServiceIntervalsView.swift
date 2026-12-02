//
//  ServiceIntervalsView.swift
//  ClearDrive
//
//  How often each service is due for one car, as its owner sets it, and the rows that say where
//  each stands by that. The app knows no car's own interval and fills none in.
//

import SwiftUI

// MARK: - What is due

/// The Due rows of the service page. Each opens its interval.
struct ServiceDueList: View {
    let vehicleID: UUID
    let currentMiles: Double?

    @EnvironmentObject private var store: VehicleStore
    @AppStorage("useMetricUnits") private var useMetricUnits = false
    @State private var editing: ServiceType?

    private var car: SavedVehicle? { store.savedVehicles.first { $0.id == vehicleID } }
    private var units: UnitConverter { UnitConverter(useMetric: useMetricUnits) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rules {
                ForEach(ServiceReminder.list(for: car, currentMileage: currentMiles)) { reminder in
                    RowButton(reminder.type.title, detail: line(reminder), action: { editing = reminder.type }) {
                        switch reminder.zone(for: car) {
                        case .critical: FormValue("Overdue", color: Palette.danger)
                        case .caution: FormValue("Due soon", color: Palette.zoneCaution)
                        default: if reminder.interval == nil { FormValue("Set", color: Palette.link) }
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(reminder.type.title). \(reminder.due.isOverdue ? "Overdue. " : "")\(line(reminder))")
                    .accessibilityHint(reminder.interval == nil ? "Sets how often it is due" : "Changes how often it is due")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("service.due.\(reminder.type.rawValue)")
                }
                RowLink("Service intervals", detail: "How often each is due, from your manual") { ServiceIntervalsView(vehicleID: vehicleID) }
            }
            Prose(ServiceReminder.intervalNote, .label).foregroundStyle(Palette.subtext).padding(.top, 10)
        }
        .sheet(item: $editing) { type in IntervalForm(vehicleID: vehicleID, type: type) }
    }

    private func line(_ reminder: ServiceReminder) -> String {
        reminder.interval == nil ? "No interval set" : reminder.text(for: car, units: units)
    }
}

/// Every service an interval can be set for.
struct ServiceIntervalsView: View {
    let vehicleID: UUID

    @EnvironmentObject private var store: VehicleStore
    @AppStorage("useMetricUnits") private var useMetricUnits = false
    @State private var editing: ServiceType?

    private var car: SavedVehicle? { store.savedVehicles.first { $0.id == vehicleID } }

    var body: some View {
        FormPage("Service intervals") {
            if let car {
                CarLine(car.vehicle.displayName)
                FormCar(car: car, share: 0.74)
                    .padding(.horizontal, -Measure.margin)
                    .padding(.top, 10)
                    .padding(.bottom, 16)
                let count = ServiceType.withIntervals.filter { car.interval(for: $0) != nil }.count
                SettlingFigure(count == 0 ? "None set yet" : "\(count) of \(ServiceType.withIntervals.count) set", .name)
                Prose("Set how often each service is due from your owner's manual. Nothing is counted as due until you do.")
                    .foregroundStyle(Palette.subtext)
                    .padding(.top, 4)
                    .padding(.bottom, Measure.section)
                Rules {
                    ForEach(ServiceType.withIntervals) { type in
                        let interval = car.interval(for: type)
                        RowButton(type.title, detail: words(interval), action: { editing = type }) {
                            FormValue(interval == nil ? "Set" : "Change", color: Palette.link)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(type.title). \(words(interval))")
                        .accessibilityHint(interval == nil ? "Sets how often it is due" : "Changes how often it is due")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("interval.\(type.rawValue)")
                    }
                }
            } else {
                Prose("This car is no longer in the garage.").foregroundStyle(Palette.subtext)
            }
        }
        .sheet(item: $editing) { type in IntervalForm(vehicleID: vehicleID, type: type) }
    }

    private func words(_ interval: ServiceInterval?) -> String {
        guard let interval else { return "Not set" }
        return "Every \(interval.text(UnitConverter(useMetric: useMetricUnits)))" + (interval.isCommon ? ". Common shop interval, not your car's own" : "")
    }
}

// MARK: - Typed

/// What the interval form holds.
struct IntervalEntry: Equatable {
    var distance = ""
    var months = ""
    var useMetric = false
    /// Filled in by the common interval and not touched since.
    var isCommon = false

    static let mostMonths = 240
    static let mostMiles = 200_000.0

    init(_ interval: ServiceInterval? = nil, useMetric: Bool = false) {
        self.useMetric = useMetric
        fill(interval)
        isCommon = interval?.isCommon ?? false
    }

    mutating func fill(_ interval: ServiceInterval?) {
        distance = interval?.miles.map { MileageField.text(forMiles: $0, useMetric: useMetric) } ?? ""
        months = interval?.months.map(String.init) ?? ""
    }

    private var isDistanceEmpty: Bool { distance.trimmingCharacters(in: .whitespaces).isEmpty }
    private var isMonthsEmpty: Bool { months.trimmingCharacters(in: .whitespaces).isEmpty }
    var isEmpty: Bool { isDistanceEmpty && isMonthsEmpty }

    private var miles: Double? {
        guard let typed = FieldText.number(distance), typed == typed.rounded(), typed > 0 else { return nil }
        let miles = useMetric ? typed / MileageField.kilometersPerMile : typed
        return miles <= Self.mostMiles ? miles : nil
    }

    private var wholeMonths: Int? {
        guard let typed = FieldText.number(months), typed == typed.rounded(), typed > 0, typed <= Double(Self.mostMonths) else { return nil }
        return Int(typed)
    }

    var distanceError: String? {
        isDistanceEmpty || miles != nil ? nil : "Enter a whole number of \(useMetric ? "kilometers" : "miles"), or leave it empty."
    }

    var monthsError: String? {
        isMonthsEmpty || wholeMonths != nil ? nil : "Enter a whole number of months up to \(Self.mostMonths), or leave it empty."
    }

    /// Nil until what is typed is an interval.
    var interval: ServiceInterval? {
        guard !isEmpty, distanceError == nil, monthsError == nil else { return nil }
        return ServiceInterval(miles: miles, months: wholeMonths, isCommon: isCommon)
    }
}

/// How often one service is due for one car.
struct IntervalForm: View {
    let vehicleID: UUID
    let type: ServiceType

    @EnvironmentObject private var store: VehicleStore
    @AppStorage("useMetricUnits") private var useMetricUnits = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var entry = IntervalEntry()
    @State private var didStart = false

    private var car: SavedVehicle? { store.savedVehicles.first { $0.id == vehicleID } }
    private var units: UnitConverter { UnitConverter(useMetric: useMetricUnits) }

    var body: some View {
        SheetPage("\(type.title) interval", vehicleName: car?.vehicle.displayName ?? "", car: car, share: 0.62,
                  foot: SheetFoot(title: "Save", isValid: entry.interval != nil, missing: missing, identifier: "interval.save") { save(entry.interval) }) {
            // At the largest text the fields come first, so they are there without scrolling.
            if !typeSize.isAccessibilitySize { advice }
            Rules {
                FieldRow(title: useMetricUnits ? "Kilometers" : "Miles", prompt: "Not set", text: typed(\.distance), message: entry.distanceError,
                         keyboard: .numberPad, spoken: useMetricUnits ? "Kilometers between services" : "Miles between services",
                         hint: "Optional if the months are set", identifier: "interval.distance")
                FieldRow(title: "Months", prompt: "Not set", text: typed(\.months), message: entry.monthsError,
                         keyboard: .numberPad, spoken: "Months between services", hint: "Optional if the distance is set", identifier: "interval.months")
            }
            Prose(entry.isCommon ? "A common shop interval, not your car's own. Check it against your manual."
                                 : "Fill in one or both. With both, whichever comes first.", .label)
                .foregroundStyle(entry.isCommon ? Palette.zoneCaution : Palette.subtext)
                .padding(.top, 10)
            if typeSize.isAccessibilitySize { advice }
            rows
        }
        .animation(reduceMotion ? Motion.fade : Motion.unfold, value: entry.isCommon)
        .animation(Motion.fade, value: entry.distanceError)
        .animation(Motion.fade, value: entry.monthsError)
        .onAppear {
            guard !didStart else { return }
            didStart = true
            entry = IntervalEntry(car?.interval(for: type), useMetric: useMetricUnits)
        }
    }

    private var missing: String {
        entry.isEmpty ? "Enter \(useMetricUnits ? "kilometers" : "miles") or months" : entry.distanceError != nil ? "Check the \(useMetricUnits ? "kilometers" : "miles")" : "Check the months"
    }

    private var advice: some View {
        Prose("Use the schedule in your owner's manual. ClearDrive does not know this car's own.")
            .padding(.top, 6)
            .padding(.bottom, 14)
    }

    @ViewBuilder private var rows: some View {
        let common = ServiceInterval.common(for: type), isSet = car?.interval(for: type) != nil
        if common != nil || isSet {
            Rules {
                if let common {
                    RowButton("Use a common shop interval", detail: "\(common.text(units)). Not your car's own: your manual may say something else.") {
                        entry.fill(common)
                        entry.isCommon = true
                        Feedback.play(.value)
                    }
                    .accessibilityIdentifier("interval.common")
                }
                if isSet {
                    RowButton("Remove this interval", detail: "Nothing is counted as due without one", titleColor: Palette.danger) {
                        Feedback.play(.delete)
                        commit(nil)
                    }
                    .accessibilityIdentifier("interval.remove")
                }
            }
            .padding(.top, Measure.section + 6)
        }
    }

    /// A value the person typed over is theirs.
    private func typed(_ field: WritableKeyPath<IntervalEntry, String>) -> Binding<String> {
        Binding { entry[keyPath: field] } set: { new in
            guard new != entry[keyPath: field] else { return }
            entry[keyPath: field] = new
            entry.isCommon = false
        }
    }

    private func save(_ interval: ServiceInterval?) {
        guard let interval else { return }
        Feedback.play(.value)
        commit(interval)
    }

    private func commit(_ interval: ServiceInterval?) {
        withAnimation(reduceMotion ? Motion.fade : Motion.settle) { store.setInterval(interval, for: type, of: vehicleID) }
        ServiceNotifications.refresh(store.garage)
        dismiss()
    }
}

extension SavedVehicle {
    /// What tapping the oil change opens: what is missing first.
    var oilForm: ServiceForm {
        guard last(.oilChange) != nil else { return .oil }
        guard interval(for: .oilChange) != nil else { return .service }
        return nextOilChangeDate == nil && currentMileage == nil ? .mileage : .oil
    }
}
