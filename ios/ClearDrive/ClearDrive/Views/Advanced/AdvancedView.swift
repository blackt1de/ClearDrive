//
//  AdvancedView.swift
//  ClearDrive
//
//  Everything a plain OBD-II reader shows, in five pages side by side: live readings, codes,
//  the car's own tests, the freeze frame and the raw traffic. Reads only; sends nothing that
//  changes the car.
//

import Combine
import SwiftUI

struct AdvancedView: View {
    /// The adapter, or nil when there is none.
    let link: (any AdvancedLink)?
    /// The scan these pages were opened from.
    var scan: ScanResult?
    var store: AdvancedStore = .shared
    /// The app has a scan under way.
    var isScanning = false
    /// `scan` was saved since the app opened.
    var isScanFromThisSession = false
    /// Told when the person clears codes. Nothing can, while `ClearCodes.isEnabled` is false.
    var onCodesCleared: (Date) -> Void = { _ in }

    @State private var session: AdvancedSession?

    var body: some View {
        if let session {
            AdvancedPages(session: session, isScanning: isScanning, isScanFromThisSession: isScanFromThisSession, onCodesCleared: onCodesCleared)
        } else {
            AdvancedLook.background.graphite().onAppear {
                session = AdvancedSession(link: link, scan: scan, kept: scan.flatMap { store.load($0.id) }, catalog: .shared ?? .empty)
            }
        }
    }
}

struct AdvancedPages: View {
    let session: AdvancedSession
    var isScanning = false
    var isScanFromThisSession = false
    var onCodesCleared: (Date) -> Void = { _ in }

    @State private var place = PagePlace()
    @State private var position: AdvancedSession.Page?
    /// The chart's own state, so it is the same wherever the chart is.
    @State private var chart = ChartState()
    @State private var clock = TraceClock()
    @State private var isSharing = false
    @State private var isClearing = false
    @State private var isSavingPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @AppStorage("useMetricUnits") private var isMetric = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPresented) private var isPresented
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.foldGap) private var fold

    private var units: LiveUnits { LiveUnits(metric: isMetric) }

    var body: some View {
        GeometryReader { proxy in
            let plan = WidePlan(proxy, isLargeText: typeSize.isAccessibilitySize, foldGap: fold)
            let side = plan.kind == .beside ? plan.secondary.width : plan.size.width
            let width = min(side, Measure.column + 2 * Measure.margin) - 2 * Measure.margin
            HalvesLayout(plan: plan) {
                VStack(spacing: 0) {
                    header
                    PageTabs(place: place, selected: session.page) { go(to: $0) }
                        .frame(maxWidth: plan.kind == .stacked ? Measure.column + 2 * Measure.margin : nil)
                    if plan.isWide { standing(plan) }
                }
                .frame(maxWidth: .infinity, maxHeight: plan.isWide ? .infinity : nil, alignment: .top)
                .environment(\.readingWidth, min(plan.stage, Measure.column) - 2 * Measure.margin)
                pages(side, isWide: plan.isWide)
                    .padding(.top, plan.kind == .beside ? 8 : 0)
            }
            .environment(\.readingWidth, width)
            .onChange(of: side) {
                // The same page, at its new width.
                let page = session.page
                guard page != .live else { return }
                position = nil
                Task { position = page }
            }
        }
        .background { AdvancedLook.background }
        .graphite()
        .onChange(of: scenePhase) { _, phase in session.isInFront = phase == .active }
        .onChange(of: isScanning, initial: true) { session.isHostScanning = isScanning }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
            isSavingPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onChange(of: isSavingPower, initial: true) { session.isLowPower = isSavingPower }
        // Cancelled when the pages close, which stops everything.
        .task { await session.run() }
        .onDisappear { clock.isRunning = false }
        .sheet(isPresented: $isSharing) {
            AdvancedShare(session: session, units: units).appSheet()
        }
        .sheet(isPresented: $isClearing) {
            ClearCodesFlow(session: session, isScanFromThisSession: isScanFromThisSession, onCleared: onCodesCleared).appSheet()
        }
    }

    // MARK: Header

    private var header: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 22))
        return layout {
            Prose("Advanced", .verdict).accessibilityAddTraits(.isHeader)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            HStack(alignment: .firstTextBaseline, spacing: 22) {
                HeaderButton("Share") { isSharing = true }
                    .disabled(session.source == .none)
                    .opacity(session.source == .none ? 0 : 1)
                    .accessibilityIdentifier("advanced.share")
                if isPresented { HeaderButton("Done") { dismiss() } }
            }
        }
        .padding(.horizontal, Measure.margin)
        .padding(.top, 8)
        .frame(maxWidth: Measure.column + 2 * Measure.margin, alignment: .leading)
    }

    /// Beside the list or above it: the chart of the live page, or what the open page is.
    @ViewBuilder
    private func standing(_ plan: WidePlan) -> some View {
        if session.page == .live, session.source == .live, !session.pinned.isEmpty {
            LiveChart(session: session, chart: chart, clock: clock, units: units, isCalm: isSavingPower || reduceMotion,
                      room: max(90, plan.primary.height - (plan.isShort ? 190 : 210)))
                .padding(.horizontal, Measure.margin)
                .frame(maxWidth: Measure.column + 2 * Measure.margin)
                .frame(maxWidth: .infinity, alignment: plan.kind == .beside ? .leading : .center)
                .transition(.givesWay)
        } else {
            VStack(alignment: .leading, spacing: 18) {
                Ruler()
                Prose(session.page.about).foregroundStyle(Palette.subtext)
            }
            .padding(.horizontal, Measure.margin)
            .padding(.top, plan.isShort ? 18 : 34)
            .frame(maxWidth: Measure.column + 2 * Measure.margin)
            .frame(maxWidth: .infinity, alignment: plan.kind == .beside ? .leading : .center)
            .transition(.givesWay)
        }
    }

    // MARK: Pages

    private func go(to page: AdvancedSession.Page) {
        guard page != session.page else { return }
        withAnimation(reduceMotion ? nil : Motion.settle) { position = page }
    }

    private func pages(_ width: CGFloat, isWide: Bool) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(AdvancedSession.Page.allCases) { page in
                    content(page, isWide)
                        .frame(width: width)
                        .scrollTransition(.interactive, axis: .horizontal) { [reduceMotion] view, phase in
                            // In two parts the next page stays out of the safe area beside this one.
                            view.opacity(isWide ? 1 - abs(phase.value) : reduceMotion ? 1 : 1 - 0.55 * abs(phase.value))
                                .scaleEffect(reduceMotion ? 1 : 1 - 0.035 * abs(phase.value))
                                .rotation3DEffect(.degrees(reduceMotion ? 0 : phase.value * -9), axis: (0, 1, 0),
                                                  anchor: phase.value < 0 ? .trailing : .leading, perspective: 0.35)
                        }
                        .accessibilityHidden(true, isEnabled: page != session.page)
                        .id(page)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
        .scrollIndicators(.hidden)
        .scrollPosition(id: $position)
        .scrollEdgeEffectHidden()
        .onScrollGeometryChange(for: CGFloat.self) { ($0.contentOffset.x + $0.contentInsets.leading) / max(width, 1) } action: { _, new in place.progress = new }
        // Opened on another page: there is nothing to scroll to until it has been laid out.
        .onAppear {
            guard session.page != .live, position != session.page else { return }
            let page = session.page
            Task { position = page }
        }
        .onChange(of: position) { _, new in
            guard let new, new != session.page else { return }
            session.page = new
            Feedback.play(.tab)
        }
        .ignoresSafeArea(edges: .bottom)
    }

    @ViewBuilder private func content(_ page: AdvancedSession.Page, _ isWide: Bool) -> some View {
        switch page {
        case .live: LivePage(session: session, units: units, isSavingPower: isSavingPower, chart: chart, clock: clock, holdsChart: !isWide)
        case .codes: CodesPage(session: session) { isClearing = true }
        case .tests: TestsPage(session: session, units: units)
        case .freeze: FreezePage(session: session, units: units)
        case .raw: RawPage(session: session)
        }
    }
}

private extension AdvancedSession.Page {
    /// What the page holds, in a few words, where there is a side to say it in.
    var about: String {
        switch self {
        case .live: "What the car says about itself now, as often as it can."
        case .codes: "Codes the car has stored, codes it is still watching, and the checks it runs on itself."
        case .tests: "The car's own test results, next to the limits it set for them."
        case .freeze: "What the car wrote down at the moment it set a code."
        case .raw: "Every request sent to the car and every reply, as they were."
        }
    }
}

extension LiveCatalog {
    /// The data file is missing: nothing can be named or decoded.
    static let empty = LiveCatalog(data: Data("""
        {"live":{"groups":[]},"extra_pids":{"pids":{}},"states":{"bits":{},"numbers":{}},
        "readiness":{"source":"","lamp":[0,7],"count_mask":0,"compression":[1,3],"common":[],"spark":[],"compression_ignition":[]}}
        """.utf8), standard: OBDStandard(source: "", pids: [:], scaling: [:], monitors: [:]))!
}

struct HeaderButton: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button {
            Feedback.play(.press)
            action()
        } label: {
            Prose(title).frame(minWidth: Measure.target, minHeight: Measure.target, alignment: .trailing).contentShape(.rect)
        }
        .buttonStyle(PressStyle(scale: 0.95))
    }
}

// MARK: - Page names

@Observable
final class PagePlace {
    var progress: CGFloat = 0
    nonisolated deinit {}
}

private struct PageTabs: View {
    let place: PagePlace
    let selected: AdvancedSession.Page
    let choose: (AdvancedSession.Page) -> Void

    @State private var frames: [Int: CGRect] = [:]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(spacing: typeSize.isAccessibilitySize ? 28 : 19) {
                    ForEach(AdvancedSession.Page.allCases) { page in
                        Button { choose(page) } label: { name(page) }
                            .buttonStyle(PressStyle(scale: 0.96))
                            .padding(.horizontal, -Self.reach)
                            .accessibilityAddTraits(page == selected ? [.isSelected] : [])
                            .accessibilityIdentifier("advanced.tab.\(page.rawValue)")
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("tabs")) } action: { frames[page.rawValue] = $0 }
                            .id(page)
                    }
                }
                .coordinateSpace(.named("tabs"))
                .overlay(alignment: .bottomLeading) { Marker(place: place, frames: frames) }
                .padding(.horizontal, Measure.margin)
                // At the largest sizes the names are wider than the column and scroll.
                .fixedSize()
                .frame(maxWidth: typeSize.isAccessibilitySize ? nil : Measure.column + 2 * Measure.margin, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollEdgeEffectHidden()
            .fixedSize(horizontal: false, vertical: true)
            .onAppear {
                let page = selected
                Task { scroll.scrollTo(page, anchor: .center) }
            }
            .onChange(of: selected) { withAnimation(Motion.settle) { scroll.scrollTo(selected, anchor: .center) } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sections")
    }

    private static let reach: CGFloat = 9

    private func name(_ page: AdvancedSession.Page) -> some View {
        let isOn = page == selected
        // As wide as it is when chosen, so nothing shifts.
        return text(page, .semibold).hidden()
            .overlay { text(page, isOn ? .semibold : .regular).foregroundStyle(isOn ? Palette.ink : Palette.subtext) }
            .frame(minHeight: Measure.target)
            // Half of the room on both sides is its own.
            .padding(.horizontal, Self.reach)
            .contentShape(.rect)
    }

    private func text(_ page: AdvancedSession.Page, _ weight: Font.Weight) -> some View {
        Text(page.title).font(.callout.weight(weight)).lineLimit(1).fixedSize()
    }

    /// The line under the name, going with the finger.
    private struct Marker: View {
        let place: PagePlace
        let frames: [Int: CGRect]

        var body: some View {
            let last = AdvancedSession.Page.allCases.count - 1
            let at = min(max(place.progress, 0), CGFloat(last))
            let left = Int(at), right = min(left + 1, last)
            if let a = frames[left], let b = frames[right] {
                let t = at - CGFloat(left)
                Capsule().fill(Palette.accent)
                    .frame(width: Motion.mix(a.width, b.width, t), height: 2)
                    .offset(x: Motion.mix(a.minX, b.minX, t), y: -5)
                    .accessibilityHidden(true)
            }
        }
    }
}
