//
//  LogEntryForm.swift
//  ClearDrive
//
//  Writing down or changing one entry: the car still at the top, the amount as the one large
//  figure, the rest in plain rows. Blank fields stay blank; nothing is filled in for the person.
//  Deleting asks first.
//

import SwiftUI

struct LogEntryForm: View {
    let carID: UUID
    let existing: LogEntry?
    let store: LogbookStore
    let units: LogbookUnits
    var car: SavedVehicle?
    var carName = ""
    /// What a new entry is at first.
    var startsAs: LogKind = .fillUp

    @State private var draft = LogEntryDraft()
    @State private var problems: [String] = []
    @State private var confirmsDelete = false
    @State private var didStart = false
    @FocusState private var isAmountFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.readingWidth) private var readingWidth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SheetPage(existing == nil ? "New entry" : "Change entry", vehicleName: carName, car: car, share: 0.66,
                  foot: SheetFoot(title: "Save", identifier: "logbook.save", action: save)) {
            if existing == nil {
                KindDial(kind: $draft.kind)
                    .padding(.bottom, 16)
            }
            amount
            Rules {
                if draft.kind == .expense { category }
                DateRow(title: "Date", date: $draft.date)
                FieldRow(title: "Mileage", prompt: "Optional", text: $draft.mileageText, suffix: units.distance.symbol, keyboard: .decimalPad,
                         spoken: "Mileage in \(units.distance.symbol == "km" ? "kilometers" : "miles")", hint: "Optional. Needed on two full fill-ups for fuel economy")
                if draft.kind == .fillUp {
                    FieldRow(title: "Fuel added", prompt: "Optional", text: $draft.fuelText, suffix: units.volume.symbol, keyboard: .decimalPad,
                             spoken: "Fuel added, in \(units.volume.symbol)", hint: "Optional. Needed for fuel economy")
                    ToggleRow(title: "Filled to the top", detail: "Needed on two for fuel economy", isOn: $draft.isFullTank)
                }
                NotesRow(title: "Note", text: $draft.note)
                if existing != nil {
                    RowButton("Delete this entry", titleColor: Palette.danger) { confirmsDelete = true }
                        .accessibilityIdentifier("logbook.delete")
                }
            }
            .animation(reduceMotion ? Motion.fade : Motion.unfold, value: draft.kind)
            if !problems.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(problems, id: \.self) { FieldMessage($0) }
                }
                .padding(.top, 14)
            }
        }
        .animation(Motion.fade, value: problems)
        .onAppear {
            guard !didStart else { return }
            didStart = true
            if let existing { draft = LogEntryDraft(editing: existing, units: units) }
            else {
                draft.kind = startsAs
                draft.currencyCode = units.currencyCode
            }
        }
        .onChange(of: draft) { problems = [] }
        .confirmationDialog("Delete this entry?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let existing { store.delete(existing.id, from: carID) }
                Feedback.play(.delete)
                dismiss()
            }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text("It will be removed from this car's totals. This cannot be undone.")
        }
    }

    // MARK: The amount

    private var amount: some View {
        let isLarge = typeSize.isAccessibilitySize
        let size: CGFloat = isLarge ? 56 : 48
        return VStack(alignment: .leading, spacing: 0) {
            Prose(draft.kind == .fillUp ? "Cost, if you know it" : "Amount", .label).foregroundStyle(Palette.subtext)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                TextField("", text: $draft.amountText, prompt: Text("0.00").foregroundStyle(Palette.tick))
                    .focused($isAmountFocused)
                    .keyboardType(.decimalPad)
                    .font(.system(size: size, weight: .semibold))
                    .tracking(-1)
                    .monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(Palette.ink)
                    .tint(Palette.accent)
                    .spokenField(draft.kind == .fillUp ? "Cost" : "Amount", value: draft.amountText,
                                 hint: draft.kind == .fillUp ? "Optional. What the fuel cost" : "What was spent")
                    .accessibilityIdentifier("logbook.amount")
                currency
            }
            .contentShape(.rect)
            .onTapGesture { isAmountFocused = true }
        }
        .padding(.bottom, 14)
    }

    private var currency: some View {
        Menu {
            Picker("Currency", selection: Binding(get: { draft.currencyCode ?? "" }, set: { draft.currencyCode = $0.isEmpty ? nil : $0 })) {
                ForEach(Locale.commonISOCurrencyCodes, id: \.self) { Text($0).tag($0) }
            }
        } label: {
            Prose(draft.currencyCode ?? "Currency")
                .foregroundStyle(Palette.link)
                .frame(minWidth: Measure.target, minHeight: Measure.target, alignment: .trailing)
                .contentShape(.rect)
        }
        .accessibilityLabel("Currency")
        .accessibilityValue(draft.currencyCode ?? "Not chosen")
    }

    private var category: some View {
        Menu {
            Picker("Category", selection: $draft.category) {
                ForEach(LogCategory.forExpenses) { Text($0.title).tag($0) }
            }
        } label: {
            FormRow("Category") { FormValue(draft.category.title) }
        }
        .buttonStyle(PressStyle())
        .accessibilityHint("Chooses what it was for")
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -8)))
    }

    private func save() {
        switch draft.build(id: existing?.id ?? UUID(), units: units) {
        case .problems(let list):
            problems = list
        case .entry(let entry):
            if existing == nil { store.add(entry, to: carID) } else { store.update(entry, for: carID) }
            Feedback.play(.value)
            dismiss()
        }
    }
}

/// Two kinds of entry, and a bar under the one being written.
struct KindDial: View {
    @Binding var kind: LogKind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 0))
        VStack(spacing: 2) {
            layout {
                choice(.fillUp, "Fill-up")
                choice(.expense, "Expense")
            }
            if !typeSize.isAccessibilitySize { PlaceBar(place: kind == .fillUp ? 0.25 : 0.75).animation(Motion.calm(Motion.needle, reduceMotion), value: kind) }
        }
        .accessibilityElement(children: .contain)
    }

    private func choice(_ value: LogKind, _ title: String) -> some View {
        let isOn = kind == value
        return Button {
            guard kind != value else { return }
            Feedback.play(.detent)
            withAnimation(Motion.calm(Motion.needle, reduceMotion)) { kind = value }
        } label: {
            HStack(spacing: 9) {
                if typeSize.isAccessibilitySize { ZoneTick(rating: isOn ? .safe : nil) }
                Prose(title, isOn ? .strong : .body).foregroundStyle(isOn ? Palette.ink : Palette.subtext)
            }
            .frame(maxWidth: .infinity, minHeight: Measure.target, alignment: typeSize.isAccessibilitySize ? .leading : .center)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle(feedback: nil))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A short bar in a track as wide as it is given, at a share of its length.
struct PlaceBar: View, Animatable {
    /// 0 at the left end, 1 at the right.
    var place: Double
    /// How much of the track the bar is.
    var share = 0.3
    var color = Palette.zoneOK

    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { .init(place, share) }
        set { place = newValue.first; share = newValue.second }
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width, bar = width * share
            Capsule().fill(Palette.trackLine)
            Capsule().fill(color)
                .frame(width: bar)
                .offset(x: min(max(place * width - bar / 2, 0), width - bar))
        }
        .frame(height: 3)
        .padding(.vertical, 8)
        .accessibilityHidden(true)
    }
}
