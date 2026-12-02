//
//  LivePage.swift
//  ClearDrive
//
//  Every reading the car says it supports, each with its last half minute, and up to three of
//  them charted large.
//

import SwiftUI

struct LivePage: View {
    let session: AdvancedSession
    let units: LiveUnits
    let isSavingPower: Bool
    let chart: ChartState
    let clock: TraceClock
    /// False where the chart stands beside the pages.
    var holdsChart = true

    @State private var slots = TraceSlots()
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isCalm: Bool { isSavingPower || reduceMotion }
    private var hasChart: Bool { holdsChart && session.source == .live && !session.pinned.isEmpty }
    /// At the largest sizes the chart scrolls away with the rest.
    private var isChartFixed: Bool { !typeSize.isAccessibilitySize }

    var body: some View {
        VStack(spacing: 0) {
            if hasChart, isChartFixed { chartView.padding(.horizontal, Measure.margin).transition(.givesWay) }
            list
        }
        .onChange(of: session.isStreaming, initial: true) { clock.isRunning = session.isStreaming; clock.draw() }
        .onChange(of: isCalm, initial: true) { clock.isCalm = isCalm }
        #if DEBUG
        .onAppear { TraceMeasure.clock = clock }
        #endif
    }

    private var chartView: some View {
        LiveChart(session: session, chart: chart, clock: clock, units: units, isCalm: isCalm)
            .frame(maxWidth: Measure.column)
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StatusLine(session: session)
                if hasChart, !isChartFixed { chartView }
                if session.readings.isEmpty { empty } else { rows }
            }
            .frame(maxWidth: Measure.column)
            .padding(.horizontal, Measure.margin)
            .padding(.bottom, 48)
            .frame(maxWidth: .infinity)
        }
        .scrollEdgeEffectHidden()
        .accessibilityIdentifier("advanced.page.0")
    }

    private var rows: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(groups, id: \.name) { group in
                GroupLine(title: group.name, isFirst: group.name == groups.first?.name)
                ForEach(group.readings) { reading in
                    LiveRow(reading: reading, units: units, slots: slots, clock: clock, isPinned: session.pins.contains(reading.id),
                            isCharted: session.source == .live) { pin(reading) }
                        .onAppear { session.setVisible(reading.id, true) }
                        .onDisappear { session.setVisible(reading.id, false); slots.frames[reading.id] = nil }
                    Hairline()
                }
            }
        }
        .coordinateSpace(.named("live"))
        .overlay {
            if session.source == .live {
                SparkBoardView(session: session, slots: slots, clock: clock, isCalm: isCalm)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    private var groups: [(name: String, readings: [LiveReading])] {
        var out: [(name: String, readings: [LiveReading])] = []
        for reading in session.readings {
            if out.last?.name == reading.definition.group { out[out.count - 1].readings.append(reading) }
            else { out.append((reading.definition.group, [reading])) }
        }
        return out
    }

    private func pin(_ reading: LiveReading) {
        guard session.source == .live else { return }
        Feedback.play(.row)
        chart.cursor = nil
        withAnimation(reduceMotion ? Motion.fade : Motion.settle) { _ = session.togglePin(reading.id) }
        clock.draw()
    }

    @ViewBuilder private var empty: some View {
        switch session.source {
        case .none:
            NotConnected()
        case .stored:
            Remark("This scan kept no readings.")
        case .live:
            switch session.status {
            case .unsupported:
                VStack(alignment: .leading, spacing: 0) {
                    Ruler().padding(.top, 34).padding(.bottom, 24)
                    Prose("The car did not say what it supports", .name).padding(.bottom, 10)
                    Prose("Without that list nothing is asked for here, because asking blindly can return numbers that mean nothing. Check that the ignition is on.")
                        .foregroundStyle(Palette.subtext)
                    LinkButton("Ask again") { Feedback.play(.press); session.refresh(.live) }.padding(.top, 12)
                }
                .accessibilityIdentifier("advanced.unsupported")
            default:
                EmptyView()
            }
        }
    }
}

struct NotConnected: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Ruler().padding(.top, 34).padding(.bottom, 14)
            Prose("Not connected", .name).accessibilityAddTraits(.isHeader)
            Prose("Plug the adapter in, turn the ignition on and connect it from the scan screen. Live readings, codes and tests show here.")
                .foregroundStyle(Palette.subtext)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("advanced.offline")
    }
}

#if DEBUG
/// For measuring drawing time in fixtures.
@MainActor enum TraceMeasure { static weak var clock: TraceClock? }
#endif

// MARK: - A row

private struct LiveRow: View {
    let reading: LiveReading
    let units: LiveUnits
    let slots: TraceSlots
    let clock: TraceClock
    let isPinned: Bool
    let isCharted: Bool
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.readingWidth) private var width

    private var definition: LiveCatalog.Definition { reading.definition }
    private var isLarge: Bool { typeSize.isAccessibilitySize }
    private var isNumber: Bool { if case .number = reading.value { true } else { reading.value == nil } }

    var body: some View {
        Button(action: action) {
            Group {
                if isLarge { stacked } else if isNumber { line } else { words }
            }
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .onChange(of: reading.freshness == .fresh) { clock.draw() }
        .disabled(!isCharted || !isNumber)
        .accessibilityLabel(definition.name)
        .accessibilityValue(spoken)
        .accessibilityAddTraits(isPinned ? [.isSelected] : [])
        .accessibilityHint(isCharted && isNumber ? (isPinned ? "Takes it off the chart" : "Charts it") : "")
        .accessibilityIdentifier("advanced.reading.\(reading.id)")
    }

    private var line: some View {
        HStack(spacing: 12) {
            name.frame(maxWidth: .infinity, alignment: .leading)
            slot.frame(width: 84, height: 24)
            value.frame(width: max(width * 0.29, 96), alignment: .trailing)
        }
    }

    private var words: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            name
            Spacer(minLength: 0)
            value.multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 10)
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 4) {
            name
            value
            if isCharted, isNumber { slot.frame(maxWidth: .infinity).frame(height: 40) }
        }
        .padding(.vertical, 12)
    }

    private var name: some View {
        Prose(isLarge ? definition.name : definition.short)
            .foregroundStyle(isPinned ? Palette.accent : Palette.ink)
            .multilineTextAlignment(.leading)
    }

    /// Only says where its line goes. The lines are drawn together, over the rows.
    private var slot: some View {
        Color.clear
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("live")) } action: { frame in
                if isCharted { slots.frames[reading.id] = frame }
            }
    }

    private var value: some View {
        VStack(alignment: isLarge ? .leading : .trailing, spacing: 0) {
            switch reading.value {
            case .number(let number):
                let shown = units.shown(number, definition)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Prose(units.number(number, definition), .strong)
                        .monospacedDigit()
                        .foregroundStyle(isOld ? Palette.subtext : Palette.ink)
                    if !shown.unit.isEmpty { Prose(shown.unit, .label).foregroundStyle(Palette.subtext) }
                }
                .lineLimit(1)
            case .text(let text): Prose(text).foregroundStyle(isOld ? Palette.subtext : Palette.ink)
            case .raw(let raw): Bytes(raw, color: isOld ? Palette.subtext : Palette.ink)
            case nil:
                Prose(reading.freshness == .noAnswer ? "No answer" : "Waiting", .label).foregroundStyle(Palette.subtext)
            }
            if case .stale(let age) = reading.freshness {
                Text(AdvancedExport.age(age)).font(.caption).monospacedDigit().foregroundStyle(Palette.subtext)
            }
        }
    }

    private var isOld: Bool { if case .stale = reading.freshness { true } else { false } }

    private var spoken: String {
        let text = reading.value == nil ? (reading.freshness == .noAnswer ? "No answer" : "Waiting")
            : AdvancedExport.text(reading.value, definition, units: units)
        if case .stale(let age) = reading.freshness { return "\(text), \(AdvancedExport.age(age))" }
        return text
    }
}

// MARK: - The chart

struct LiveChart: View {
    let session: AdvancedSession
    @Bindable var chart: ChartState
    let clock: TraceClock
    let units: LiveUnits
    let isCalm: Bool
    /// How tall it may be where it has a side of its own.
    var room: CGFloat?

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var laneHead = 30.0

    private var pinned: [LiveReading] { session.pinned }
    private var isSingle: Bool { pinned.count == 1 }
    private var lane: CGFloat { typeSize.isAccessibilitySize ? 150 : pinned.count == 2 ? 92 : 78 }
    private var height: CGFloat {
        if let room {
            return isSingle ? min(260, max(60, room - 76)) : min(CGFloat(pinned.count) * 150, room) + ChartBoard.rulerHeight
        }
        return isSingle ? 104 : CGFloat(pinned.count) * max(lane, laneHead + 44) + ChartBoard.rulerHeight
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isSingle, let reading = pinned.first { headline(reading).transition(.identity) }
            ZStack(alignment: .topLeading) {
                ChartBoardView(session: session, state: chart, clock: clock, laneHead: isSingle ? 0 : laneHead, isCalm: isCalm, onScrub: scrub)
                // The lines change at once, so their words do too: nothing is ever drawn over text.
                if !isSingle { lanes.transition(.identity) }
            }
            .frame(height: height)
            .padding(.top, isSingle ? 0 : 6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(pinned.map(\.definition.name).formatted())
            .accessibilityValue(spoken)
            .accessibilityHint("Swipe up or down to move through the chart")
            .accessibilityAdjustableAction { direction in step(direction == .increment ? 0.05 : -0.05) }
            .accessibilityIdentifier("advanced.chart")
            controls
        }
        .onChange(of: session.pins) { clock.draw() }
    }

    private func headline(_ reading: LiveReading) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .lastTextBaseline, spacing: 12))
        return VStack(alignment: .leading, spacing: 0) {
            Prose(reading.definition.name, .label).foregroundStyle(Palette.subtext)
                .padding(.top, 12)
            layout {
                number(reading, base: 40)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
                    Prose(when(reading), .label).foregroundStyle(Palette.subtext).monospacedDigit()
                    Prose(limits(reading), .label).foregroundStyle(Palette.subtext).monospacedDigit()
                }
            }
        }
        .accessibilityHidden(true)
    }

    private var lanes: some View {
        VStack(spacing: 0) {
            ForEach(pinned) { reading in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Prose(reading.definition.short, .label).foregroundStyle(Palette.subtext).lineLimit(1)
                        Spacer(minLength: 0)
                        Prose(limits(reading), .label).foregroundStyle(Palette.subtext).monospacedDigit().lineLimit(1)
                            .layoutPriority(-1)
                        number(reading, base: 20)
                    }
                    .frame(height: laneHead)
                    Spacer(minLength: 0)
                }
                .frame(height: (height - ChartBoard.rulerHeight) / CGFloat(pinned.count))
            }
        }
        .allowsHitTesting(false)
    }

    private func number(_ reading: LiveReading, base: CGFloat) -> some View {
        let value = shownValue(reading)
        return Figure(value: value.map { units.number($0, reading.definition) } ?? "\u{2013}",
                      unit: value.map { units.shown($0, reading.definition).unit } ?? "", base: base,
                      isQuiet: chart.cursor == nil && reading.freshness != .fresh)
    }

    /// Under the finger when there is one, otherwise the newest.
    private func shownValue(_ reading: LiveReading) -> Double? {
        if let cursor = chart.cursor {
            return reading.trace.value(at: ChartBoard.time(session, chart, at: cursor))
        }
        if case .number(let number) = reading.value { return number }
        return nil
    }

    private func when(_ reading: LiveReading) -> String {
        if let cursor = chart.cursor {
            return session.wall(ChartBoard.time(session, chart, at: cursor)).formatted(date: .omitted, time: .standard)
        }
        if let held = chart.held { return "Paused \(session.wall(held).formatted(date: .omitted, time: .standard))" }
        if case .stale(let age) = reading.freshness { return AdvancedExport.age(age) }
        return reading.freshness == .noAnswer ? "No answer" : "Last \(chart.window.title)"
    }

    private func limits(_ reading: LiveReading) -> String {
        guard let range = chart.limits[reading.id] else { return " " }
        return "\(units.number(range.lowerBound, reading.definition)) to \(units.number(range.upperBound, reading.definition))"
    }

    private var spoken: String {
        pinned.map { reading in
            let value = shownValue(reading).map { units.text($0, reading.definition) } ?? Reading.unavailable
            let range = chart.limits[reading.id].map {
                ", lowest \(units.text($0.lowerBound, reading.definition)), highest \(units.text($0.upperBound, reading.definition)) in \(chart.window.spoken)"
            } ?? ""
            return "\(value), \(when(reading))\(range)"
        }.joined(separator: ". ")
    }

    private var controls: some View {
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 18))
        return layout {
            ForEach(ChartState.Window.allCases) { window in
                control(window.title, chart.window == window ? Palette.accent : Palette.subtext) {
                    guard chart.window != window else { return }
                    Feedback.play(.detent)
                    chart.window = window
                    clock.draw()
                }
                .accessibilityLabel("Last \(window.spoken)")
                .accessibilityAddTraits(chart.window == window ? [.isSelected] : [])
                .accessibilityIdentifier("advanced.window.\(Int(window.rawValue))")
            }
            if !isLarge { Spacer(minLength: 0) }
            control(chart.held == nil ? "Pause" : "Resume", chart.held == nil ? Palette.ink : Palette.accent) {
                Feedback.play(.press)
                chart.held = chart.held == nil ? ChartBoard.end(session, chart) : nil
                chart.cursor = nil
                clock.draw()
            }
            .accessibilityIdentifier("advanced.pause")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func control(_ title: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Prose(title, .label).foregroundStyle(color)
                .frame(minWidth: Measure.target, minHeight: Measure.target, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle(scale: 0.95))
    }

    private func scrub(_ place: Double?) {
        if let place {
            if chart.cursor == nil { Feedback.play(.detent) }
            // Ticks as the finger passes each long mark on the ruler.
            else if let old = chart.cursor, Int(old * 8) != Int(place * 8) { Feedback.play(.detent) }
            chart.cursor = place
        } else if chart.held == nil {
            chart.cursor = nil
        }
        clock.draw()
    }

    private func step(_ by: Double) {
        if chart.held == nil { chart.held = ChartBoard.end(session, chart) }
        chart.cursor = min(max((chart.cursor ?? 1) + by, 0), 1)
        clock.draw()
    }
}
