//
//  CompareScansView.swift
//  ClearDrive
//
//  Two scans of one car on one scale: the earlier verdict a gray needle, the later one the
//  needle that swings from it. Then code by code, and the readings side by side.
//

import SwiftUI

struct CompareScansView: View {
    private let outcome: Result<ScanPair, ScanPair.Refusal>
    private let given: [ScanResult]
    @State private var look = ThreadLook.resting
    @State private var hasArrived = false
    @State private var isSavingPower = false
    @AppStorage("useMetricUnits") private var useMetricUnits = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// In either order.
    init(_ a: ScanResult, _ b: ScanResult, history: [ScanResult] = [], clears: [Date] = []) {
        given = [a, b]
        outcome = ScanPair.make(a, b, history: history, clears: clears)
    }

    private var isLarge: Bool { typeSize.isAccessibilitySize }

    @Environment(\.foldGap) private var fold

    var body: some View {
        GeometryReader { proxy in
            let plan = WidePlan(proxy, isLargeText: isLarge, foldGap: fold)
            let unit = plan.scaleUnit(keeping: 60, isLargeText: isLarge) * 0.94
            VStack(spacing: 0) {
                top(plan)
                ScrollView {
                    PaneLayout(plan: plan, lead: 4) {
                        ThreadScale(look: look, unit: unit)
                            .frame(maxWidth: .infinity)
                            .frame(height: 176 * unit, alignment: .top)
                            .padding(.top, isLarge ? 0 : plan.isWide ? 24 : -14 * unit)
                            .modifier(StaysPut(plan: plan))
                            .pane(.primary)
                        Group {
                            switch outcome {
                            case .success(let pair): page(pair)
                            case .failure(let refusal): refused(refusal)
                            }
                        }
                        .padding(.horizontal, Measure.margin)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .pane(.answer)
                    }
                    .coordinateSpace(.named(ResultSpace.content))
                    .padding(.bottom, 48)
                }
                .coordinateSpace(.named(ResultSpace.page))
                .scrollEdgeEffectHidden(true, for: .all)
                .scrollIndicators(.hidden)
            }
            .environment(\.readingWidth, plan.column - Measure.margin * 2)
        }
        .background { QuietRoom().ignoresSafeArea() }
        .featureDark()
        .modifier(LowPower(isOn: $isSavingPower))
        .accessibilityAction(.escape) { dismiss() }
        .task { await arrive() }
    }

    /// The same top as every page.
    private func top(_ plan: WidePlan) -> some View {
        HStack(alignment: .center) {
            Prose("Compare two scans", .verdict)
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            TextLink("Done", tone: Palette.ink) { dismiss() }
                .accessibilityIdentifier("compare.done")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.horizontal, Measure.margin)
        .frame(maxWidth: plan.isWide ? .infinity : Measure.column, minHeight: PageTopPlan.height)
    }

    // MARK: Compared

    private func page(_ pair: ScanPair) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Prose(pair.now.vehicle.displayName, .label)
                .foregroundStyle(Palette.subtext)
                .frame(maxWidth: .infinity, alignment: isLarge ? .leading : .center)
            if pair.isTest {
                Prose("Test data, not from a car", .label)
                    .foregroundStyle(Palette.zoneCaution)
                    .frame(maxWidth: .infinity, alignment: isLarge ? .leading : .center)
                    .padding(.top, 2)
            }
            verdicts(pair).padding(.top, 14)
            heading("Codes")
            if pair.codes.isEmpty {
                Prose(pair.noCodesLine).padding(.vertical, 12)
            }
            ForEach(Array(pair.codes.enumerated()), id: \.element.id) { index, line in
                if index > 0 { Hairline() }
                CompareCodeRow(line: line)
            }
            if let cleared = pair.clearedOn {
                Prose("You cleared this car's codes on \(cleared.formatted(date: .abbreviated, time: .omitted)), between these scans.", .label)
                    .foregroundStyle(Palette.subtext)
                    .padding(.top, 8)
            }
            heading("Readings")
            readings(pair)
            VStack(alignment: .leading, spacing: 4) {
                Prose(pair.sourceLine, .label)
                Prose("What each scan recorded. Nothing is concluded from the difference.", .label)
            }
            .foregroundStyle(Palette.subtext)
            .padding(.top, 14)
        }
    }

    private func verdicts(_ pair: ScanPair) -> some View {
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
        return layout {
            verdict("Earlier", pair.then, tone: Palette.subtext)
            if !isLarge { Palette.rule.frame(width: 1).padding(.vertical, 4).accessibilityHidden(true) }
            verdict("Later", pair.now, tone: Palette.ink)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func verdict(_ label: String, _ scan: ScanResult, tone: Color) -> some View {
        VStack(alignment: isLarge ? .leading : .center, spacing: 2) {
            Prose(label, .label).foregroundStyle(Palette.subtext)
            Prose(scan.safetyRating.title, .name).foregroundStyle(tone)
            Prose(when(scan), .label).foregroundStyle(Palette.subtext)
        }
        .multilineTextAlignment(isLarge ? .leading : .center)
        .frame(maxWidth: .infinity, alignment: isLarge ? .leading : .center)
        .accessibilityElement(children: .combine)
    }

    /// The day, and the time when both scans are of one day.
    private func when(_ scan: ScanResult) -> String {
        let isOneDay = Set(given.map { Calendar.current.startOfDay(for: $0.timestamp) }).count == 1
        return scan.timestamp.formatted(date: .abbreviated, time: isOneDay ? .shortened : .omitted)
    }

    private func heading(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SubHeading(title)
            Hairline()
        }
        .padding(.top, 28)
    }

    @ViewBuilder
    private func readings(_ pair: ScanPair) -> some View {
        let lines = pair.readings(UnitConverter(useMetric: useMetricUnits))
        if isLarge {
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                if index > 0 { Hairline() }
                VStack(alignment: .leading, spacing: 3) {
                    Prose(line.name)
                    value("Earlier", line.then)
                    value("Later", line.now)
                }
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        } else {
            VStack(spacing: 0) {
                columns("", "Earlier", "Later", isHead: true).accessibilityHidden(true)
                ForEach(lines) { line in
                    Hairline()
                    columns(line.name, line.then, line.now)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(line.name). Earlier, \(line.then). Later, \(line.now)")
                }
            }
        }
    }

    private func value(_ label: String, _ value: String) -> some View {
        Prose("\(label): \(value)", .label)
            .monospacedDigit()
            .foregroundStyle(value == Reading.unavailable ? Palette.subtext : Palette.ink)
    }

    private func columns(_ name: String, _ then: String, _ now: String, isHead: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Prose(name).frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Array([then, now].enumerated()), id: \.offset) { _, text in
                Prose(text, .label)
                    .monospacedDigit()
                    .foregroundStyle(isHead || text == Reading.unavailable ? Palette.subtext : Palette.ink)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 96, alignment: .trailing)
            }
        }
        .padding(.vertical, isHead ? 6 : 11)
    }

    // MARK: Refused

    private func refused(_ refusal: ScanPair.Refusal) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Prose(refusal.title, .verdict).accessibilityAddTraits(.isHeader)
            Prose(refusal.reason).foregroundStyle(Palette.subtext)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(given.enumerated()), id: \.offset) { _, scan in
                    Hairline()
                    VStack(alignment: .leading, spacing: 2) {
                        Prose(scan.vehicle.displayName)
                        Prose("\(scan.safetyRating.title), \(scan.timestamp.formatted(date: .abbreviated, time: .shortened))", .label)
                            .foregroundStyle(Palette.subtext)
                        Prose("Read from: \(Reading.text(scan.obdSource))", .label).foregroundStyle(Palette.subtext)
                    }
                    .padding(.vertical, Measure.rowPadding)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 14)
        }
        .padding(.top, 8)
        .accessibilityIdentifier("compare.refused")
    }

    // MARK: Arriving

    /// The needle starts where the earlier verdict was and swings to the later one, once.
    private func arrive() async {
        guard !hasArrived else { return }
        hasArrived = true
        guard case .success(let pair) = outcome else {
            look = .blank
            return
        }
        let end = Self.look(pair)
        guard !reduceMotion, !isSavingPower else {
            look = end
            return
        }
        Feedback.prepare()
        var start = end
        start.needle = end.ghostShown > 0 ? end.ghost : ScaleMeasure.rest
        start.ok = 0
        start.caution = 0
        start.stop = 0
        look = start
        try? await Task.sleep(for: .milliseconds(450))
        withAnimation(Motion.threadNeedle) { look.needle = end.needle }
        withAnimation(Motion.fade.delay(0.35)) {
            look.ok = end.ok
            look.caution = end.caution
            look.stop = end.stop
        }
        try? await Task.sleep(for: .milliseconds(380))
        if !Task.isCancelled, end.needleShown > 0 { Feedback.play(.needle(pair.now.safetyRating)) }
    }

    static func look(_ pair: ScanPair) -> ThreadLook {
        var look = ThreadLook.verdict(pair.now.safetyRating)
        if let angle = VerdictScale.needleAngle(for: pair.then.safetyRating) {
            look.ghost = angle
            look.ghostShown = 1
        }
        return look
    }
}

private struct CompareCodeRow: View {
    let line: ScanPair.CodeLine
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.readingWidth) private var readingWidth
    @ScaledMetric(relativeTo: .body) private var codeWidth: CGFloat = 66

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                             : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        layout {
            Prose(line.code, .strong)
                .monospacedDigit()
                .speechSpellsOutCharacters()
                .frame(minWidth: isLarge ? nil : codeWidth, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Prose(line.meaning)
                Prose(words, .label).foregroundStyle(Palette.subtext)
            }
            .environment(\.readingWidth, isLarge ? readingWidth : max(0, readingWidth - codeWidth - 10))
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var words: String {
        if case .foundAgain(let date) = line.state {
            return "\(line.state.words), last on \(date.formatted(date: .abbreviated, time: .omitted))"
        }
        return line.state.words
    }
}
