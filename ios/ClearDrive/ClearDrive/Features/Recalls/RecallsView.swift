//
//  RecallsView.swift
//  ClearDrive
//
//  Recalls issued for a car's model and year, from NHTSA through the ClearDrive server.
//  Entry view: RecallsView(carID:vehicle:). Push it or present it in a sheet.
//

import SwiftUI

/// Every sentence the screen can say about the car. Never "your car has" or "has no open".
enum RecallsWording {
    static let title = "Recalls"
    static let heading = "Recalls issued for this model and year"
    static let none = "None issued for this model and year"
    static let couldNot = "Could not check"
    static let loading = "Checking NHTSA"
    static let vinLink = "Check your VIN at NHTSA"
    static let vinNote = "Opens nhtsa.gov in your browser. ClearDrive does not send your VIN."
    static let vinURL = URL(string: "https://www.nhtsa.gov/recalls")!

    static func none(for car: String) -> String {
        "NHTSA lists no recalls for a \(car). This is about the model year, not about one car. A recall can still apply to your car through its VIN, so check it at NHTSA."
    }

    static func listLead(count: Int, car: String) -> String {
        "\(count) \(count == 1 ? "recall" : "recalls") issued for a \(car). These are per model year. Whether one applies to your car depends on its VIN."
    }

    /// Under the count, which says how many.
    static func listNote(car: String) -> String {
        "For a \(car). These are per model year. Whether one applies to your car depends on its VIN."
    }

    static func couldNot(for reason: RecallsState.Reason) -> String {
        switch reason {
        case .unreachable:
            return "ClearDrive could not get the recall list just now. That does not mean none were issued."
        case .missingDetails:
            return "Recalls are looked up by year, make and model, and this car is missing one of them."
        case .noneUnderThisName:
            return "NHTSA lists none under this name. Check your VIN. The name NHTSA uses for a car can differ from the one here, so this does not mean none were issued."
        }
    }

    /// The large words over a list that is not there.
    static func heading(for reason: RecallsState.Reason) -> String {
        reason == .noneUnderThisName ? "None under this name" : couldNot
    }

    static func offline(date: String) -> String {
        "Could not reach NHTSA just now. This is the last list ClearDrive saved, from \(date)."
    }

    static func source(_ source: String, date: String) -> String {
        "Source: \(source). Retrieved \(date)."
    }

    static func date(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}

struct RecallsView: View {
    @State private var model: RecallsModel
    /// The garage car, to stand at the top. Nil where there is none to show.
    private var car: SavedVehicle?
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(carID: String, vehicle: VehicleInfo) {
        _model = State(initialValue: RecallsModel(carID: carID, year: vehicle.year, make: vehicle.make, model: vehicle.model))
    }

    init(car: SavedVehicle) {
        self.init(carID: car.id.uuidString, vehicle: car.vehicle)
        self.car = car
    }

    init(model: RecallsModel, car: SavedVehicle? = nil) {
        _model = State(initialValue: model)
        self.car = car
    }

    var body: some View {
        FormPage(RecallsWording.title) {
            CarLine(model.carName)
            stage
                .padding(.horizontal, -Measure.margin)
                .padding(.top, 4)
            RecallsBody(state: model.state, car: model.carName, retry: retry)
                .padding(.top, 8)
                .transition(reduceMotion ? .opacity : .words)
                .id(model.state.kind)
            Rules {
                Button { openURL(RecallsWording.vinURL) } label: {
                    FormRow(RecallsWording.vinLink, detail: RecallsWording.vinNote) {
                        Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(Palette.link).accessibilityHidden(true)
                    }
                }
                .buttonStyle(RowPress())
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("recalls.vin")
            }
            .padding(.top, Measure.section + 4)
        }
        .animation(reduceMotion ? Motion.fade : Motion.arrive, value: model.state.kind)
        .wideSheet()
        .graphite()
        .tint(Palette.link)
        .task { await model.load() }
    }

    private func retry() { Task { await model.load() } }

    @ViewBuilder private var stage: some View {
        if let car {
            FormCar(car: car)
        } else {
            FormCar(vehicle: VehicleInfo(year: model.year, make: model.make, model: model.model))
        }
    }
}

extension RecallsState {
    /// Which of the five screens this is, for transitions.
    var kind: String {
        switch self {
        case .loading: "loading"
        case .none: "none"
        case .list: "list"
        case .couldNotCheck(let reason): reason == .noneUnderThisName ? "nameless" : "could"
        case .offline: "offline"
        }
    }
}

struct RecallsBody: View {
    let state: RecallsState
    let car: String
    let retry: () -> Void

    var body: some View {
        switch state {
        case .loading:
            VStack(alignment: .leading, spacing: 14) {
                words(RecallsWording.loading, RecallsWording.heading)
                LookingBar()
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("recalls.loading")
        case .none(let snapshot):
            VStack(alignment: .leading, spacing: 10) {
                words(RecallsWording.none, RecallsWording.none(for: car))
                RecallsSource(snapshot: snapshot)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("recalls.none")
        case .list(let snapshot):
            RecallsList(snapshot: snapshot, car: car)
                .accessibilityElement(children: .contain)
            .accessibilityIdentifier("recalls.list")
        case .couldNotCheck(let reason):
            VStack(alignment: .leading, spacing: 18) {
                words(RecallsWording.heading(for: reason), RecallsWording.couldNot(for: reason))
                if reason == .unreachable {
                    Button("Try again", action: retry)
                        .buttonStyle(MainButtonStyle())
                        .accessibilityIdentifier("recalls.retry")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("recalls.could")
        case .offline(let snapshot):
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        ZoneTick(rating: .caution)
                        Prose(RecallsWording.offline(date: RecallsWording.date(snapshot.retrievedAt)), .label).foregroundStyle(Palette.ink)
                    }
                    .accessibilityElement(children: .combine)
                    Button("Try again", action: retry).buttonStyle(MainButtonStyle())
                }
                if snapshot.records.isEmpty {
                    words(RecallsWording.none, RecallsWording.none(for: car))
                    RecallsSource(snapshot: snapshot)
                } else {
                    RecallsList(snapshot: snapshot, car: car)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("recalls.offline")
        }
    }

    private func words(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Prose(title, .verdict).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            Prose(text).foregroundStyle(Palette.subtext)
        }
    }
}

private struct RecallsList: View {
    let snapshot: RecallsSnapshot
    let car: String
    /// Recalls opened where they stand.
    @State private var open: Set<Int> = {
        #if DEBUG
        // `-formsOpen YES` opens the first, for a picture.
        if UserDefaults.standard.bool(forKey: "formsOpen") { return [0] }
        #endif
        return []
    }()

    var body: some View {
        let count = snapshot.records.count
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                SettlingFigure(count == 1 ? "1 recall issued" : "\(count) recalls issued", .verdict).accessibilityAddTraits(.isHeader)
                Prose(RecallsWording.listNote(car: car)).foregroundStyle(Palette.subtext)
            }
            .padding(.bottom, Measure.section)
            Rules {
                ForEach(Array(snapshot.records.enumerated()), id: \.offset) { index, record in
                    RecallRow(record: record, isOpen: Binding { open.contains(index) } set: { if $0 { open.insert(index) } else { open.remove(index) } })
                }
            }
            RecallsSource(snapshot: snapshot).padding(.top, 12)
        }
    }
}

/// One recall: what it is, as NHTSA wrote it. What it can cause and the fix open under it.
private struct RecallRow: View {
    let record: RecallRecord
    @Binding var isOpen: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasMore: Bool { !(record.consequence ?? "").isEmpty || !(record.remedy ?? "").isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                Feedback.play(.row)
                withAnimation(reduceMotion ? Motion.fade : Motion.unfold) { isOpen.toggle() }
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Prose(record.component.flatMap { $0.isEmpty ? nil : $0 } ?? "Recall", .strong)
                            .foregroundStyle(Palette.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if hasMore {
                            Image(systemName: "chevron.down")
                                .font(.footnote.weight(.semibold))
                                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                                .foregroundStyle(Palette.subtext)
                                .rotationEffect(.degrees(isOpen ? -180 : 0))
                                .accessibilityHidden(true)
                        }
                    }
                    if let summary = record.summary, !summary.isEmpty { Prose(summary).foregroundStyle(Palette.ink) }
                    if !quiet.isEmpty { Prose(quiet, .label).foregroundStyle(Palette.subtext) }
                }
                .multilineTextAlignment(.leading)
                .padding(.vertical, Measure.rowPadding + 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle(feedback: nil))
            .disabled(!hasMore)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(hasMore ? .isButton : [])
            .accessibilityValue(hasMore ? (isOpen ? "Expanded" : "Collapsed") : "")
            .accessibilityHint(hasMore ? "Shows what it can cause and the fix" : "")
            .accessibilityIdentifier("recalls.row")

            Unfolds(isOpen: isOpen) {
                HStack(alignment: .top, spacing: 16) {
                    Capsule().fill(Palette.zoneOK).frame(width: 2).padding(.vertical, 3).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 14) {
                        part("What it can cause", record.consequence)
                        part("The fix", record.remedy)
                    }
                }
                .modifier(Indented(by: 18))
                .padding(.bottom, Measure.rowPadding + 6)
            }
        }
    }

    private var quiet: String {
        [record.campaign.flatMap { $0.isEmpty ? nil : "NHTSA \($0)" }, record.reportDateText.map { "reported \($0)" }]
            .compactMap { $0 }.joined(separator: ", ")
    }

    @ViewBuilder private func part(_ label: String, _ text: String?) -> some View {
        if let text, !text.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Prose(label, .label).foregroundStyle(Palette.subtext)
                Prose(text).foregroundStyle(Palette.ink)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

private struct RecallsSource: View {
    let snapshot: RecallsSnapshot
    var body: some View {
        Prose(RecallsWording.source(snapshot.source, date: RecallsWording.date(snapshot.retrievedAt)), .label)
            .foregroundStyle(Palette.subtext)
    }
}
