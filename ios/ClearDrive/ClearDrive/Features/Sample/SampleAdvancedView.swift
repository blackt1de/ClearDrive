//
//  SampleAdvancedView.swift
//  ClearDrive
//
//  What Advanced shows, for the sample car: readings, codes and readiness, the car's own tests,
//  the freeze frame and the raw traffic. Nothing is asked of any car.
//

import SwiftUI

struct SampleAdvancedView: View {
    enum Page: String, CaseIterable, Identifiable {
        case readings = "Readings", codes = "Codes", tests = "Tests", freeze = "Freeze frame", raw = "Raw"
        var id: Self { self }
    }

    let car: SampleCar
    @State private var page: Page
    @Namespace private var marker
    @AppStorage("useMetricUnits") private var useMetricUnits = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(car: SampleCar, page: Page = .readings) {
        self.car = car
        _page = State(initialValue: page)
    }

    var body: some View {
        GeometryReader { proxy in
            let column = min(proxy.size.width, Measure.column)
            VStack(spacing: 0) {
                SampleLine(ground: .clear, fades: false)
                header
                tabs
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) { content }
                        .padding(.horizontal, Measure.margin)
                        .padding(.bottom, 48)
                        .frame(maxWidth: Measure.column, alignment: .leading)
                        .frame(maxWidth: .infinity)
                        .id(page)
                        .transition(.opacity)
                }
                .scrollEdgeEffectHidden(true, for: .all)
            }
            .environment(\.readingWidth, column - Measure.margin * 2)
        }
        .background { QuietRoom().ignoresSafeArea() }
        .featureDark()
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Prose("Advanced", .verdict).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button("Done") { dismiss() }
                .font(.body)
                .foregroundStyle(Palette.ink)
                .frame(minWidth: Measure.target, minHeight: Measure.target, alignment: .trailing)
                .contentShape(.rect)
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("sample.advanced.done")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.horizontal, Measure.margin)
        .frame(maxWidth: Measure.column)
    }

    private var tabs: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal) {
                HStack(spacing: 15) {
                    ForEach(Page.allCases) { item in
                        Button {
                            guard item != page else { return }
                            Feedback.play(.tab)
                            withAnimation(reduceMotion ? Motion.fade : Motion.settle) { page = item }
                            withAnimation(reduceMotion ? nil : Motion.settle) { scroller.scrollTo(item, anchor: .center) }
                        } label: {
                            Text(item.rawValue)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(item == page ? Palette.ink : Palette.subtext)
                                .frame(minHeight: Measure.target)
                                .overlay(alignment: .bottom) {
                                    if item == page {
                                        Palette.accent.frame(height: 2)
                                            .padding(.bottom, 3)
                                            .matchedGeometryEffect(id: "marker", in: marker)
                                    }
                                }
                                .contentShape(.rect)
                        }
                        .buttonStyle(PressStyle(feedback: nil))
                        .accessibilityAddTraits(item == page ? .isSelected : [])
                        .id(item)
                    }
                }
                .padding(.horizontal, Measure.margin)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
        .frame(maxWidth: Measure.column, alignment: .leading)
    }

    // MARK: Pages

    @ViewBuilder
    private var content: some View {
        switch page {
        case .readings:
            group("At the scan")
            rows(car.advanced.readings.map { ($0.name, value($0)) })
        case .codes:
            codes("Stored", car.advanced.stored)
            codes("Pending", car.advanced.pending)
            codes("Permanent", car.advanced.permanent)
            group("Readiness")
            rows(car.advanced.readiness.map { ($0.name, Reading.text($0.state)) })
        case .tests:
            ForEach(car.advanced.tests) { SampleTestRow(test: $0) }
        case .freeze:
            group("When the code was stored")
            rows(car.advanced.freeze.map { ($0.name, value($0)) })
        case .raw:
            group("Raw traffic")
            Prose(SampleCar.unavailable)
                .foregroundStyle(Palette.subtext)
                .padding(.vertical, 12)
        }
    }

    private func group(_ title: String, _ detail: String = "") -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Prose(title, .label)
                Spacer(minLength: 12)
                Prose(detail, .label).monospacedDigit()
            }
            .foregroundStyle(Palette.subtext)
            .padding(.top, 22)
            .padding(.bottom, 8)
            Hairline()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func rows(_ rows: [(String, String)]) -> some View { Ledger(rows: rows.map { (label: $0.0, value: $0.1) }) }

    @ViewBuilder
    private func codes(_ title: String, _ codes: [String]?) -> some View {
        group(title, codes.map { $0.isEmpty ? "None" : "\($0.count)" } ?? Reading.unavailable)
        if let codes {
            ForEach(codes, id: \.self) { code in
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                                                          : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 14))
                layout {
                    Prose(code, .strong).monospacedDigit().speechSpellsOutCharacters()
                    if let definition = car.result.codeDefinitions.first(where: { $0.code == code }) {
                        VStack(alignment: .leading, spacing: 2) {
                            Prose(definition.description)
                            Prose(definition.tierLabel, .label).foregroundStyle(Palette.subtext)
                        }
                    }
                }
                .padding(.vertical, 10)
                .accessibilityElement(children: .combine)
            }
        } else {
            Prose("The sample car did not report these. That does not mean there are none.", .label)
                .foregroundStyle(Palette.subtext)
                .padding(.vertical, 10)
        }
    }

    private func value(_ reading: SampleCar.Advanced.Reading) -> String {
        if let text = reading.text { return text }
        guard let value = reading.value else { return Reading.unavailable }
        let units = UnitConverter(useMetric: useMetricUnits)
        switch reading.unit {
        case "F": return units.temperature(value)
        case "mph": return units.speed(value)
        case let unit?: return "\(value.formatted()) \(unit)"
        case nil: return value.formatted()
        }
    }
}

/// One of the car's own tests against its limit, on the scale's track laid straight.
private struct SampleTestRow: View {
    let test: SampleCar.Advanced.Test
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let tone: Color = test.passed.map { $0 ? Palette.zoneOK : Palette.zoneStop } ?? Palette.subtext
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                                                  : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        VStack(alignment: .leading, spacing: 9) {
            layout {
                Prose(test.name).frame(maxWidth: .infinity, alignment: .leading)
                Prose(test.passed.map { $0 ? "Passed" : "Failed" } ?? Reading.unavailable).foregroundStyle(tone)
            }
            // The limit stands two thirds along it.
            StraightTrack(value: share.map { min($0 * 0.66, 1) }, color: tone, limits: share == nil ? [] : [0.66], divisions: 48, longEvery: 6)
            Prose(line, .label).foregroundStyle(Palette.subtext)
        }
        .padding(.vertical, 13)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .combine)
    }

    private var share: Double? {
        guard let measured = test.measured, let limit = test.limit, limit > 0 else { return nil }
        return measured / limit
    }

    private var line: String {
        guard let measured = test.measured, let limit = test.limit else { return "Not run on the sample car" }
        let unit = test.unit.isEmpty ? "" : " \(test.unit)"
        return "Measured \(measured.formatted())\(unit), limit \(limit.formatted())\(unit)"
    }
}
