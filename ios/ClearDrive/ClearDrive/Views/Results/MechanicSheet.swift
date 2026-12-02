//
//  MechanicSheet.swift
//  ClearDrive
//
//  To hand over. Only what the scan reported: no added advice. Ticks are for whoever is
//  holding the phone; they are not saved or sent.
//

import SwiftUI

struct MechanicSheet: View {
    let result: ScanResult
    let photo: VehiclePhoto.Phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isBeside = false
    @State private var ticked: Set<String> = []
    @State private var makesReport = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PageFrame(title: "For your mechanic", ground: Palette.surface, figure: AnyView(ResultFigure(result: result, photo: photo))) {
                VStack(alignment: .leading, spacing: 14) {
                    Prose(heading, .label).foregroundStyle(Palette.subtext)
                    if result.isSynthetic {
                        Prose("Test scenario. Synthetic data, not a real vehicle scan.", .label).foregroundStyle(Palette.subtext)
                    }
                    Hairline()
                    if result.codes.isEmpty {
                        // Codes that could not be read are never "no codes".
                        Prose(ScanPair.couldLook(result) ? "No codes stored" : "No codes were reported. This scan could not confirm there are none.")
                    } else {
                        CodeList(result: result)
                    }
                    if !result.recommendedChecks.isEmpty {
                        Hairline()
                        SubHeading("Please check before replacing parts")
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(result.recommendedChecks, id: \.self) { check in
                                Toggle(isOn: ticking(check)) { Prose(check) }
                                    .toggleStyle(TickBoxStyle())
                                    .modifier(Indented(by: 46))
                            }
                        }
                    }
                    if result.hasGaps {
                        Hairline()
                        SubHeading("Not checked")
                        ForEach(result.notAssessed) { Prose($0.reason) }
                        ForEach(result.capabilityLimitations, id: \.self) { Prose($0) }
                    }
                    ShareLink(item: result.mechanicNote) { Text("Share this note") }
                        .buttonStyle(MainButtonStyle())
                        .padding(.top, 10)
                    LinkButton("Make a PDF to hand over") { makesReport = true }
                        .accessibilityIdentifier("mechanic.pdf")
                }
            }
            .sheet(isPresented: $makesReport) { MechanicReportView(result: result, isSample: result.isSampleCar).appSheet() }
            .navigationTitle("For your mechanic")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { SampleTag() }.sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .principal) {
                    SmallHero(rating: result.safetyRating, photo: photo, make: result.vehicle.make, width: 54)
                        .opacity(isBeside ? 0 : 1)
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.foregroundStyle(Palette.ink) }
                    .sharedBackgroundVisibility(.hidden)
            }
        }
        .onGeometryChange(for: Bool.self) { [isLarge = typeSize.isAccessibilitySize] in WidePlan($0, isLargeText: isLarge).kind == .beside } action: { isBeside = $0 }
        .tint(Palette.ink)
        .presentationSizing(.page)
    }

    private var heading: String {
        var parts = [result.vehicle.displayName]
        if let mileage = result.mileage { parts.append("\(mileage.formatted()) mi") }
        parts.append("Scanned \(result.timestamp.formatted(.dateTime.month(.abbreviated).day().year()))")
        return parts.joined(separator: " · ")
    }

    private func ticking(_ check: String) -> Binding<Bool> {
        Binding { ticked.contains(check) } set: { isOn in
            if isOn { ticked.insert(check) } else { ticked.remove(check) }
        }
    }
}

/// A square to tick.
struct TickBoxStyle: ToggleStyle {
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 20

    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(Motion.press) { configuration.isOn.toggle() }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(configuration.isOn ? Palette.ink : Palette.subtext, lineWidth: 1)
                    .background(configuration.isOn ? Palette.ink : .clear, in: .rect(cornerRadius: 5, style: .continuous))
                    .frame(width: min(side, 34), height: min(side, 34))
                    .overlay {
                        Image(systemName: "checkmark")
                            .resizable()
                            .scaledToFit()
                            .fontWeight(.semibold)
                            .padding(5)
                            .foregroundStyle(Palette.page)
                            .scaleEffect(configuration.isOn ? 1 : 0.4)
                            .opacity(configuration.isOn ? 1 : 0)
                    }
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                configuration.label
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 8)
            .frame(minHeight: Measure.target)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}
