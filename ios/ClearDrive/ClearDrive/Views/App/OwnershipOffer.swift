//
//  OwnershipOffer.swift
//  ClearDrive
//
//  "Is this your car?", once, under the answer of a scan of a car that is not in the garage.
//

import SwiftUI

extension EnvironmentValues {
    /// Puts a scanned car in the garage. Nil where the offer is not made.
    @Entry var addToGarage: ((ScanResult) -> Void)?
}

struct OwnershipOffer: View {
    let result: ScanResult
    /// Draws its own line under it. Not where rows with lines of their own follow.
    var closes = true
    @EnvironmentObject private var store: VehicleStore
    @Environment(\.addToGarage) private var add
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var wasAdded = false

    var body: some View {
        Group {
            if wasAdded {
                line { Prose("In your garage").foregroundStyle(Palette.link) }
            } else if let add, mayOffer, store.offersToAdd(result.vehicle) {
                line {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { question; Spacer(minLength: 8); answers(add) }
                        VStack(alignment: .leading, spacing: 0) { question.padding(.top, 10); answers(add) }
                    }
                }
            }
        }
        .transition(.opacity)
    }

    private var question: some View { Text("Is this your car?").font(.body).fixedSize().foregroundStyle(Palette.ink) }

    private func answers(_ add: @escaping (ScanResult) -> Void) -> some View {
        let layout = typeSize >= .accessibility2 ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 18))
        return layout {
            answer("Add to garage", Palette.link, "offer.add") {
                withAnimation(Motion.arrive) { wasAdded = true }
                add(result)
            }
            answer("Not mine", Palette.subtext, "offer.notMine") {
                withAnimation(Motion.arrive) { store.rememberNotMine(result.vehicle) }
            }
        }
    }

    private func answer(_ title: String, _ color: Color, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.body)
                .foregroundStyle(color)
                .fixedSize()
                .frame(minWidth: Measure.target, minHeight: Measure.target)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier(id)
    }

    /// Test data is not a car anyone has.
    private var mayOffer: Bool {
        #if DEBUG
        if AppFixtures.isOn { return true }
        #endif
        return !result.isTestData
    }

    private func line<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) {
            Hairline()
            content()
                .frame(maxWidth: .infinity, minHeight: Measure.target, alignment: .leading)
                .padding(.vertical, 2)
            if closes { Hairline() }
        }
        .padding(.bottom, closes ? 14 : 0)
    }
}

/// The row to the advanced screens, when there are any.
struct AdvancedRow: View {
    let vehicle: VehicleInfo?
    let scan: ScanResult?
    @Environment(\.openAdvanced) private var open

    var body: some View {
        if let open {
            AppRow(title: "Advanced", detail: "Live data, codes, tests and raw readings", leads: true) { open(AdvancedSubject(vehicle: vehicle, scan: scan)) }
                .accessibilityIdentifier("row.advanced")
        }
    }
}
