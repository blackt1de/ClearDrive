//
//  TestsPage.swift
//  ClearDrive
//
//  The car's own tests, each measured against the limit the car itself gives.
//

import SwiftUI

struct TestsPage: View {
    let session: AdvancedSession
    let units: LiveUnits
    @State private var opened: Int?

    private var report: CarReport { session.report }

    var body: some View {
        PageColumn(session: session, page: .tests) {
            StatusLine(session: session)
            switch report.tests {
            case _ where session.source == .none:
                NotConnected()
            case .notAsked:
                Remark(session.source == .stored ? "The car's own tests were not recorded with this scan."
                       : session.busy == .tests ? "Reading the car's own tests." : "Not read.")
            case .notSupported:
                title(report.testsUseOlderFormat ? "An older format" : "Not reported")
                Remark(report.testsUseOlderFormat ? "This car sends its test results in an older format that is not decoded here, so none are shown."
                       : "This car does not report its own tests.")
            case .unreadable:
                title("Unavailable")
                Remark("The test results could not be read.")
            case .read(let tests):
                list(tests)
            }
            if !report.missingTests.isEmpty {
                Remark("Could not be read: \(report.missingTests.map { "monitor 0x\($0)" }.formatted()).")
            }
        }
    }

    private func title(_ text: String) -> some View { Prose(text, .name).padding(.top, 30) }

    @ViewBuilder private func list(_ tests: [CarReport.Test]) -> some View {
        if tests.isEmpty {
            Remark("The car lists no tests.")
        } else {
            GroupLine(title: summary(tests), isFirst: true)
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(sorted(tests).enumerated()), id: \.element.id) { index, test in
                    if index > 0 { Hairline() }
                    TestRow(test: test, name: name(test, tests), units: units, isOpen: opened == test.id) {
                        opened = opened == test.id ? nil : test.id
                    }
                }
            }
        }
    }

    /// Failed first, then the car's own order.
    private func sorted(_ tests: [CarReport.Test]) -> [CarReport.Test] {
        tests.filter { $0.outcome == .failed } + tests.filter { $0.outcome != .failed }
    }

    /// A monitor with several tests says which one this is.
    private func name(_ test: CarReport.Test, _ all: [CarReport.Test]) -> String {
        all.filter { $0.result.mid == test.result.mid }.count > 1 ? "\(test.title), test \(test.result.tid.dropFirst(2))" : test.title
    }

    private func summary(_ tests: [CarReport.Test]) -> String {
        func count(_ outcome: CarReport.Test.Outcome) -> Int { tests.filter { $0.outcome == outcome }.count }
        return [(count(.failed), "failed"), (count(.passed), "passed"), (count(.notRun), "not run"), (count(.noLimit), "without a limit")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
    }
}

private struct TestRow: View {
    let test: CarReport.Test
    let name: String
    let units: LiveUnits
    let isOpen: Bool
    let toggle: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private var color: Color {
        switch test.outcome {
        case .failed: Palette.zoneStop
        case .passed: Palette.zoneOK
        case .notRun, .noLimit: Palette.subtext
        }
    }

    var body: some View {
        let detail = AdvancedExport.detail(test, units: units)
        Unfolding(isOpen: isOpen, label: "\(name), \(AdvancedExport.word(test.outcome)). \(detail)", toggle: toggle) {
            VStack(alignment: .leading, spacing: 6) {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 16))
                layout {
                    Prose(name).multilineTextAlignment(.leading)
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    Prose(AdvancedExport.word(test.outcome)).foregroundStyle(color)
                }
                LimitScale(layout: LimitLayout(test.result), color: color)
                Prose(detail, .label).foregroundStyle(Palette.subtext).multilineTextAlignment(.leading)
            }
            .padding(.vertical, 12)
        } more: {
            VStack(alignment: .leading, spacing: 6) {
                Prose("Monitor \(test.result.mid), test \(test.result.tid)", .label).foregroundStyle(Palette.subtext)
                if test.result.units == "raw", test.result.value != nil {
                    Prose("The unit is the manufacturer's own. The numbers are as the car sent them; the comparison still holds.", .label)
                        .foregroundStyle(Palette.subtext)
                }
                Bytes(test.raw)
            }
        }
        .accessibilityIdentifier("advanced.test.\(test.result.mid).\(test.result.tid)")
    }
}

/// Where a value and its limits sit along the scale, from 0 to 1.
struct LimitLayout: Equatable {
    var value: Double?
    var low: Double?
    var high: Double?

    init(_ result: Mode06Result) {
        guard let value = result.value else { return }
        let limits = [result.min_limit, result.max_limit].compactMap { $0 }
        let points = limits + [value]
        var start = min(points.min()!, 0)
        var end = max(points.max()!, 0)
        // A limit is never at the very end, so there is always room past it.
        if let high = result.max_limit { end = max(end, start + (high - start) / 0.8, value + (value - start) * 0.07) }
        if let low = result.min_limit, result.max_limit == nil { end = max(end, start + (low - start) / 0.55) }
        if start < 0 { start -= (end - start) * 0.07 }
        guard end > start else { self.value = 0; return }
        func place(_ x: Double) -> Double { min(max((x - start) / (end - start), 0), 1) }
        self.value = place(value)
        low = result.min_limit.map(place)
        high = result.max_limit.map(place)
    }
}

private struct LimitScale: View {
    let layout: LimitLayout
    let color: Color

    var body: some View {
        StraightTrack(value: layout.value, color: color, limits: [layout.low, layout.high].compactMap { $0 })
    }
}
