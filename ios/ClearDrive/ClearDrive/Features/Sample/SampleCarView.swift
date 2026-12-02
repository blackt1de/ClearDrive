//
//  SampleCarView.swift
//  ClearDrive
//
//  The sample car's report, on the results screen itself, under a line that says it is a sample.
//

import SwiftUI

extension EnvironmentValues {
    /// Inside the sample car. Sheets and pages inherit it.
    @Entry var isSampleCar = false
}

/// "Sample", for any screen that can be reached from the sample. Draws nothing anywhere else.
struct SampleTag: View {
    @Environment(\.isSampleCar) private var isSample

    var body: some View {
        if isSample {
            Text("Sample")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.zoneCaution)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .fixedSize()
                .accessibilityLabel("Sample, not a real car")
        }
    }
}

/// The line over the sample's screens.
struct SampleLine: View {
    var ground = Palette.page
    var fades = true
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                                                  : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout {
            Text("Sample").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.zoneCaution)
            Text("Made-up data, not a real car").font(.subheadline).foregroundStyle(Palette.ink)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, Measure.margin)
        .padding(.vertical, 7)
        .frame(maxWidth: Measure.column, alignment: .leading)
        .frame(maxWidth: .infinity)
        .background { ground.ignoresSafeArea(edges: .top) }
        // No edge under it: the dark over the room comes down into it.
        .overlay(alignment: .bottom) {
            if fades {
                LinearGradient(colors: [Palette.page, Palette.page.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 14).offset(y: 14).allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sample.line")
    }
}

struct SampleCarView: View {
    @State private var visit: SampleVisit?
    @State private var failed = false
    @State private var showsAdvanced = false
    @Environment(\.dismiss) private var dismiss

    private let bundle: Bundle

    init(bundle: Bundle = .main) {
        self.bundle = bundle
        _visit = State(initialValue: try? SampleVisit(bundle: bundle))
    }

    var body: some View {
        Group {
            if let visit {
                VStack(spacing: 0) {
                    SampleLine().zIndex(1)
                    ResultsView(result: visit.car.result, photos: visit.photos, onAdvanced: { showsAdvanced = true })
                        .environmentObject(visit.api as APIClient)
                        .environmentObject(visit.store)
                }
                .fullScreenCover(isPresented: $showsAdvanced) {
                    SampleAdvancedView(car: visit.car).environment(\.isSampleCar, true)
                }
                .onDisappear { visit.leave() }
            } else {
                broken
            }
        }
        .environment(\.isSampleCar, true)
        .background(Palette.page.ignoresSafeArea())
        .featureDark()
    }

    private var broken: some View {
        VStack(alignment: .leading, spacing: 10) {
            Prose("The sample couldn't be opened", .verdict).accessibilityAddTraits(.isHeader)
            Prose("Everything else in the app still works.").foregroundStyle(Palette.subtext)
            Button("Done") { dismiss() }
                .buttonStyle(MainButtonStyle())
                .padding(.top, 14)
        }
        .padding(.horizontal, Measure.margin)
        .frame(maxWidth: Measure.column, maxHeight: .infinity, alignment: .leading)
        .frame(maxWidth: .infinity)
    }
}
