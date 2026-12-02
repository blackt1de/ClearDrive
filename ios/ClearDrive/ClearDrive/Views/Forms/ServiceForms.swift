//
//  ServiceForms.swift
//  ClearDrive
//
//  The sheets of the service screen: log a service, set mileage, log an oil change. Each
//  hands what was typed back through `onSave`; the screen under it saves once the sheet is
//  gone, so the change is seen settling in.
//

import SwiftUI

// MARK: - Fields

/// What is wrong with a field, in words.
struct FieldMessage: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Prose(text, .label)
            .foregroundStyle(Palette.danger)
            .padding(.bottom, Measure.rowPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .transition(.opacity)
            .accessibilityLabel("Problem: \(text)")
    }
}

/// A date that opens a calendar under it. Never later than today.
struct DateRow: View {
    let title: String
    @Binding var date: Date
    @State private var isOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var text: String {
        Calendar.current.isDateInToday(date) ? "Today" : date.formatted(date: .abbreviated, time: .omitted)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? Motion.fade : Motion.unfold) { isOpen.toggle() }
            } label: {
                FormRow(title) { FormValue(text, color: isOpen ? Palette.link : Palette.ink) }
            }
            .buttonStyle(PressStyle())
            .accessibilityValue(text)
            .accessibilityHint(isOpen ? "Closes the calendar" : "Opens a calendar")

            if isOpen {
                DatePicker(title, selection: $date, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .tint(Palette.accent)
                    .padding(.bottom, 8)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -8)))
            }
        }
        .clipped()
    }
}

// MARK: - Log a service

struct LogServiceForm: View {
    let vehicleName: String
    let currentMiles: Double?
    var initial: ServiceEntry?
    var car: SavedVehicle?
    let onSave: (ServiceRecord) -> Void

    @AppStorage("useMetricUnits") private var useMetricUnits = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var entry = ServiceEntry()
    @State private var mileageTouched = false
    @State private var didStart = false

    private var units: UnitConverter { UnitConverter(useMetric: useMetricUnits) }

    private var mileageMessage: String? {
        entry.mileage.error ?? (mileageTouched && entry.mileage.isEmpty ? "Enter the mileage when the service was done." : nil)
    }

    /// What still has to be put right.
    private var missing: String {
        if entry.mileage.error != nil || entry.mileage.isEmpty { return "Enter the mileage" }
        if entry.costError != nil { return "Check the cost" }
        return entry.notesError != nil ? "Shorten the notes" : "Choose an earlier date"
    }

    private func save() {
        guard let record = entry.record() else { return }
        onSave(record)
        dismiss()
    }

    var body: some View {
        SheetPage("Log a service", vehicleName: vehicleName, car: car,
                  foot: SheetFoot(title: "Save", isValid: entry.isValid(), missing: missing, action: save)) {
            Rules {
                Menu {
                    Picker("Type", selection: $entry.type) {
                        ForEach(ServiceType.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    FormRow("Type") { FormValue(entry.type.title) }
                }
                .buttonStyle(PressStyle())
                .accessibilityHint("Chooses the kind of service")

                DateRow(title: "Date", date: $entry.date)

                FieldRow(title: "Mileage", prompt: "Required", text: $entry.mileage.text, suffix: units.shortDistanceUnit(),
                         message: mileageMessage, keyboard: .numberPad, spoken: "Mileage in \(useMetricUnits ? "kilometers" : "miles")",
                         hint: "What it was when the service was done", identifier: "log.mileage", onEnd: { mileageTouched = true })

                FieldRow(title: "Cost", prompt: "Optional", text: $entry.cost, message: entry.costError, keyboard: .decimalPad,
                         spoken: "Cost in dollars", hint: "Optional", identifier: "log.cost")

                NotesRow(title: "Notes", text: $entry.notes, message: entry.notesError)
            }
        }
        .animation(Motion.fade, value: mileageMessage)
        .animation(Motion.fade, value: entry.costError)
        .onAppear {
            guard !didStart else { return }
            didStart = true
            if let initial {
                entry = initial
            } else {
                entry.mileage.useMetric = useMetricUnits
                if let currentMiles { entry.mileage.text = MileageField.text(forMiles: currentMiles, useMetric: useMetricUnits) }
            }
        }
        .onChange(of: useMetricUnits) { _, new in entry.mileage.useMetric = new }
    }
}

// MARK: - Set mileage

struct SetMileageForm: View {
    let vehicleName: String
    /// What the adapter read, when it did.
    let detectedMiles: Double?
    let initialMiles: Double?
    var initialText: String?
    var car: SavedVehicle?
    let onSave: (Double) -> Void

    @AppStorage("useMetricUnits") private var useMetricUnits = false
    @Environment(\.dismiss) private var dismiss
    @State private var field = MileageField()
    @State private var didStart = false

    private var units: UnitConverter { UnitConverter(useMetric: useMetricUnits) }

    var body: some View {
        SheetPage("Set mileage", vehicleName: vehicleName, car: car, share: 1,
                  foot: SheetFoot(title: "Save mileage", isValid: field.miles != nil, missing: field.isEmpty ? "Enter the mileage" : "Check the mileage") {
                      guard let miles = field.miles else { return }
                      onSave(miles)
                      dismiss()
                  }) {
            OdometerField(title: "Current mileage", field: $field, units: units, message: field.error)
                .padding(.top, 10)
            if let detectedMiles {
                Rules {
                    FormRow("Read from the car") { FormValue(units.distance(detectedMiles)) }
                }
                .padding(.top, Measure.section)
            }
        }
        .animation(Motion.fade, value: field.error)
        .onAppear {
            guard !didStart else { return }
            didStart = true
            field.useMetric = useMetricUnits
            if let initialText { field.text = initialText }
            else if let initialMiles { field.text = MileageField.text(forMiles: initialMiles, useMetric: useMetricUnits) }
        }
        .onChange(of: useMetricUnits) { _, new in field.useMetric = new }
    }
}

// MARK: - Log an oil change

struct LogOilChangeForm: View {
    let vehicleName: String
    let currentMiles: Double?
    var initialText: String?
    var car: SavedVehicle?
    let onSave: (Date, Double) -> Void

    @AppStorage("useMetricUnits") private var useMetricUnits = false
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    @State private var field = MileageField()
    @State private var touched = false
    @State private var didStart = false

    private var units: UnitConverter { UnitConverter(useMetric: useMetricUnits) }
    private var message: String? {
        field.error ?? (touched && field.isEmpty ? "Enter the mileage when the oil was changed." : nil)
    }

    var body: some View {
        SheetPage("Log oil change", vehicleName: vehicleName, car: car,
                  foot: SheetFoot(title: "Log oil change", isValid: field.miles != nil && date <= Date().addingTimeInterval(60),
                                  missing: field.isEmpty ? "Enter the mileage" : field.miles == nil ? "Check the mileage" : "Choose an earlier date") {
                      guard let miles = field.miles else { return }
                      onSave(date, miles)
                      dismiss()
                  }) {
            OdometerField(title: "Mileage when it was changed", field: $field, units: units, message: message, onEnd: { touched = true })
                .padding(.bottom, 12)
            Rules {
                DateRow(title: "Date", date: $date)
                if let currentMiles {
                    FormRow("Mileage now") { FormValue(units.distance(currentMiles), color: Palette.subtext) }
                }
            }
            Prose(ServiceReminder.loggingNote, .label)
                .foregroundStyle(Palette.subtext)
                .padding(.top, 10)
        }
        .animation(Motion.fade, value: message)
        .onAppear {
            guard !didStart else { return }
            didStart = true
            field.useMetric = useMetricUnits
            if let initialText { field.text = initialText }
            else if let currentMiles { field.text = MileageField.text(forMiles: currentMiles, useMetric: useMetricUnits) }
        }
        .onChange(of: useMetricUnits) { _, new in field.useMetric = new }
    }
}
