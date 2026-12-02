//
//  ResultPages.swift
//  ClearDrive
//
//  The page behind each row. Everything the scan reported for that part, as sent.
//

import SwiftUI

struct ResultPageView: View {
    let page: ResultPage
    let result: ScanResult
    let previous: ScanResult?
    let photo: VehiclePhoto.Phase
    /// For the page of the rest: the parts on it, in reading order.
    var parts: [ResultPage] = []
    let addPhoto: (() -> Void)?
    let openSheet: (ResultPage) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.sideRoom) private var sideRoom

    var body: some View {
        PageFrame(title: page.title(result), figure: AnyView(ResultFigure(result: result, photo: photo))) {
            if page == .more {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(parts.enumerated()), id: \.element) { index, part in
                        if index > 0 { Hairline().padding(.vertical, Measure.section) }
                        VStack(alignment: .leading, spacing: 10) {
                            if part.opening != .sheet { SubHeading(part.title(result)) }
                            self.part(part)
                        }
                        .accessibilityIdentifier("results.part.\(part.rawValue)")
                    }
                }
                .padding(.top, 6)
            } else {
                part(page)
            }
        }
        .safeAreaPadding(.trailing, sideRoom)
        .modifier(PageBar(result: result, photo: photo) { dismiss() })
        .navigationTitle(page.title(result))
        // The bar is part of the page, so it grows out of the row with it.
        .toolbarVisibility(.hidden, for: .navigationBar)
        .accessibilityAction(.escape) { dismiss() }
    }

    private func part(_ page: ResultPage) -> some View {
        ResultPart(page: page, result: result, previous: previous, hasPhoto: !photo.isLettered && !photo.isLoading,
                   addPhoto: addPhoto, openSheet: openSheet)
    }
}

/// One part of the report: everything the scan sent for it, as sent.
struct ResultPart: View {
    let page: ResultPage
    let result: ScanResult
    let previous: ScanResult?
    let hasPhoto: Bool
    /// Under its row on the results screen, where the row already shows the answer.
    var isUnderRow = false
    let addPhoto: (() -> Void)?
    let openSheet: (ResultPage) -> Void

    var body: some View {
        switch page {
        case .cost: CostLines(blocks: ReportText.parse(result.repairCost, pairs: true), showsHeadline: !isUnderRow)
        case .ifIgnored: timeline(ReportText.parse(result.ifIgnored))
        case .symptoms: SymptomLines(blocks: ReportText.parse(result.symptoms))
        case .quickChecks: StepLines(blocks: result.distinctQuickChecks)
        case .diy: RuledLines(blocks: ReportText.parse(result.diyFix))
        case .codes: CodeList(result: result, showsSources: true)
        case .why: WhyPage(result: result)
        case .gaps: GapsPage(result: result)
        case .checked: CheckedPage(result: result)
        case .lastScan: if let previous { ComparisonPage(comparison: ScanComparison(then: previous, now: result)) }
        case .service: RuledLines(blocks: ReportText.parse(result.serviceRecommendations))
        case .car: CarPage(result: result, hasPhoto: hasPhoto, addPhoto: addPhoto)
        case .mechanic, .ask: LinkButton(page.title(result)) { openSheet(page) }
        case .more: EmptyView()
        }
    }

    @ViewBuilder
    private func timeline(_ blocks: [ReportText.Block]) -> some View {
        if blocks.count > 1 { TimelineLines(entries: blocks.map(\.text)) } else { RuledLines(blocks: blocks) }
    }
}

/// Back, and the small car, at the top of a page.
private struct PageBar: ViewModifier {
    let result: ScanResult
    let photo: VehiclePhoto.Phase
    let back: () -> Void
    @State private var isScrolled = false
    /// The car is large beside the page, so it is not in the bar, and no bar crosses the hinge.
    @State private var isBeside = false
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 4 } action: { isScrolled = $1 }
            .scrollEdgeEffectHidden(true, for: .top)
            .onGeometryChange(for: Bool.self) { [isLarge = typeSize.isAccessibilitySize] in WidePlan($0, isLargeText: isLarge).kind == .beside } action: { isBeside = $0 }
            .safeAreaInset(edge: .top, spacing: 0) {
                ZStack {
                    SmallHero(rating: result.safetyRating, photo: photo, make: result.vehicle.make, width: 54)
                        .opacity(isBeside ? 0 : 1)
                    Button(action: back) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(Palette.ink)
                            .frame(width: Measure.target, height: Measure.target, alignment: .leading)
                            .contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Back")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Measure.margin)
                    .frame(maxWidth: isBeside ? nil : Measure.column)
                }
                .frame(maxWidth: .infinity)
                .frame(height: HeroMetrics.bar)
                .background {
                    Palette.surface.opacity(isScrolled ? 1 : 0)
                    .ignoresSafeArea(edges: .top)
                    .overlay(alignment: .bottom) { Hairline().opacity(isScrolled ? 1 : 0) }
                    .animation(Motion.fade, value: isScrolled)
                }
            }
    }
}

/// A page's heading and its column.
struct PageFrame<Content: View>: View {
    let title: String
    /// A sheet stands on the deeper surface.
    var ground = Palette.page
    /// What stands under the heading where it has a side to itself.
    var figure: AnyView?
    @ViewBuilder var content: Content

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.foldGap) private var fold

    var body: some View {
        GeometryReader { proxy in
            let plan = WidePlan(proxy, isLargeText: typeSize.isAccessibilitySize, foldGap: fold)
            // On two sides the heading stays where it is while its page scrolls beside it. Over a
            // level hinge a page is one column, like any other that only scrolls.
            let isBeside = plan.kind == .beside
            let layout = isBeside ? AnyLayout(BesideHeading(plan: plan)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            ScrollView {
                layout {
                    VStack(alignment: .leading, spacing: 18) {
                        Prose(title, .name).accessibilityAddTraits(.isHeader)
                        if isBeside, let figure { figure }
                    }
                    .modifier(HoldsStill(isOn: isBeside))
                    VStack(alignment: .leading, spacing: 14) { content }
                }
                .padding(.horizontal, isBeside ? 0 : Measure.margin)
                .padding(.top, 12)
                .padding(.bottom, 40)
                .frame(width: isBeside ? plan.size.width : plan.column, alignment: .leading)
                .coordinateSpace(.named(ResultSpace.content))
                .frame(maxWidth: .infinity)
            }
            .coordinateSpace(.named(ResultSpace.page))
            .environment(\.readingWidth, plan.column - Measure.margin * 2)
        }
        .foregroundStyle(Palette.ink)
        .background {
            // A page is in the same room, with its light low. A sheet has its own surface.
            if ground == Palette.page { StudioWall(lightAt: 60, strength: 0.2).ignoresSafeArea() } else { ground.ignoresSafeArea() }
        }
    }
}

/// The report's car under its scale, beside one of its pages.
struct ResultFigure: View {
    let result: ScanResult
    let photo: VehiclePhoto.Phase

    private var extra: CGFloat { if case .photo(let photo) = photo { HeroMetrics.extra(for: photo) } else { 0 } }

    var body: some View {
        GeometryReader { proxy in
            let unit = min(proxy.size.width / ScaleMeasure.width, 1.1)
            ZStack(alignment: .top) {
                StageScale(look: .verdict(result.safetyRating), unit: unit)
                switch photo {
                case .photo(let photo):
                    let slot = CGSize(width: HeroMetrics.slotWidth * unit, height: HeroMetrics.slotHeight * unit)
                    VehiclePhotoView(photo: photo, slot: slot)
                        .offset(y: (HeroMetrics.baseline + extra) * unit - slot.height)
                case .lettered: LetteredCar(vehicle: result.vehicle, unit: unit, isLargeText: false)
                case .loading: EmptyView()
                }
            }
            .frame(width: proxy.size.width, alignment: .center)
        }
        .aspectRatio(ScaleMeasure.width / ScaleMeasure.height, contentMode: .fit)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A heading on one side of the hinge and its page on the other, each with the column's margin.
private nonisolated struct BesideHeading: Layout {
    let plan: WidePlan

    private func line(_ width: CGFloat) -> CGFloat { max(0, min(width, Measure.column) - Measure.margin * 2) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let heights = zip(subviews, [plan.primary.width, plan.secondary.width]).map { $0.sizeThatFits(ProposedViewSize(width: line($1), height: nil)).height }
        return CGSize(width: plan.size.width, height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, side) in zip(subviews, [plan.primary, plan.secondary]) {
            let x = side == plan.primary ? side.minX + Measure.margin : side.midX - line(side.width) / 2
            subview.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY), anchor: .topLeading, proposal: ProposedViewSize(width: line(side.width), height: nil))
        }
    }
}

// MARK: - Cost

/// The answer large, then every other line as sent. Under the cost row the answer is the
/// row's own, so only the other lines are here.
private struct CostLines: View {
    let blocks: [ReportText.Block]
    var showsHeadline = true

    var body: some View {
        let headline = Estimate.headline(blocks)
        VStack(alignment: .leading, spacing: 0) {
            if let headline, showsHeadline {
                let parts = Estimate.split(headline.value)
                VStack(alignment: .leading, spacing: 2) {
                    RollingValue(text: parts.price.trimmingCharacters(in: .whitespaces), face: .verdict)
                    Prose([headline.label, parts.remark].filter { !$0.isEmpty }.joined(separator: " "), .label)
                        .foregroundStyle(Palette.subtext)
                }
                .accessibilityElement(children: .combine)
                .padding(.bottom, 14)
            }
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                if index != headline?.index {
                    switch block {
                    case .pair(let label, let value):
                        let parts = Estimate.split(value)
                        LedgerRow(label: label, value: parts.price, remark: parts.remark)
                    default:
                        Prose(block.text).padding(.vertical, 10)
                    }
                }
            }
        }
    }
}

// MARK: - Symptoms and checks

private struct SymptomLines: View {
    let blocks: [ReportText.Block]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                if index > 0 { Hairline() }
                LeadIn(text: block.text)
                    .padding(.top, index > 0 ? Measure.rowPadding : 0)
                    .padding(.bottom, Measure.rowPadding)
            }
        }
    }
}

private struct StepLines: View {
    let blocks: [ReportText.Block]
    @ScaledMetric(relativeTo: .body) private var column: CGFloat = 22

    var body: some View {
        if blocks.count > 1 {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Prose(String(index + 1)).monospacedDigit().foregroundStyle(Palette.subtext)
                            .frame(minWidth: column, alignment: .leading)
                        Prose(block.text)
                    }
                    .modifier(Indented(by: column + 8))
                    .accessibilityElement(children: .combine)
                }
            }
        } else {
            RuledLines(blocks: blocks)
        }
    }
}

// MARK: - Evidence

/// Parts of a page between hairlines.
private struct PagePart<Content: View>: View {
    var title: String?
    var isFirst = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !isFirst { Hairline().padding(.bottom, 12) }
            if let title { SubHeading(title) }
            content
        }
        .padding(.bottom, 8)
    }
}

private struct WhyPage: View {
    let result: ScanResult
    @State private var showsWorkings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let meaning = result.safetyMeaning, !meaning.isEmpty {
                PagePart(title: "Verdict: \(result.safetyRating.title)", isFirst: true) { Prose(meaning) }
            }
            ForEach(Array(result.differential.enumerated()), id: \.offset) { index, cause in
                PagePart(isFirst: index == 0 && !hasMeaning) {
                    CauseView(cause: cause, ownChecks: result.ownChecks(of: cause))
                }
            }
            if let causes = result.remainingCauses {
                PagePart(title: result.differential.isEmpty ? "Possible causes" : "Causes in plain words") {
                    RuledLines(blocks: ReportText.parse(causes))
                }
            }
            if let explanation = result.remainingExplanation {
                PagePart(title: "The full explanation") { ReportLines(blocks: ReportText.parse(explanation)) }
            }
            if !result.codeStatus.isEmpty {
                PagePart(title: "Code status") { ForEach(result.codeStatus) { Prose($0.conclusion) } }
            }
            if hasWorkings {
                PagePart {
                    DisclosureGroup(isExpanded: $showsWorkings.animation(Motion.unfold)) {
                        workings
                    } label: {
                        Prose("How this was worked out").foregroundStyle(Palette.ink).frame(minHeight: Measure.target)
                    }
                    .tint(Palette.ink)
                }
            }
        }
    }

    private var hasMeaning: Bool { !(result.safetyMeaning ?? "").isEmpty }

    private var hasWorkings: Bool {
        !result.differential.isEmpty || !result.codeStatus.isEmpty || !result.notAssessed.isEmpty
    }

    /// Rule names and where in the scan each reading was found.
    private var workings: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(result.differential) { cause in
                working(cause.conclusion, ["Rule: \(cause.rule)"] + cause.evidence.map { "Reading: \($0.pointer)" })
            }
            ForEach(result.codeStatus) { working($0.conclusion, ["Rule: \($0.rule)"]) }
            ForEach(result.notAssessed) { item in
                working(item.reason, ["Rule: \(item.rule)"] + item.missing.map { "Missing: \($0)" })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 6)
    }

    private func working(_ text: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Prose(text, .label)
            ForEach(Array(lines.enumerated()), id: \.offset) { Prose($0.element, .label).foregroundStyle(Palette.subtext) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A cause from the server's rule engine, with the readings that support it.
private struct CauseView: View {
    let cause: DiagnosticCause
    let ownChecks: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Prose(cause.conclusion)
            ForEach(cause.evidence) { Prose($0.restatement, .label).foregroundStyle(Palette.subtext) }
            Prose("\(cause.confidence.capitalized) confidence · \(cause.basisLabel)", .label)
                .foregroundStyle(Palette.subtext)
            ForEach(ownChecks, id: \.self) { Prose("Next check: \($0)", .label) }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - What was and was not checked

private struct CheckedPage: View {
    let result: ScanResult
    @AppStorage("useMetricUnits") private var useMetricUnits = false
    private var units: UnitConverter { UnitConverter(useMetric: useMetricUnits) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SubHeading("Readings at scan")
            Ledger(rows: [("Engine speed", Reading.text(result.rpm) { "\($0.formatted()) rpm" }),
                          ("Vehicle speed", Reading.text(result.speed) { units.speed($0) }),
                          ("Coolant", Reading.text(result.coolantTemp) { units.temperature($0) }),
                          ("Mileage", Reading.text(result.mileage) { units.distance(Double($0)) })])
            if result.readingCount.have == 0 {
                Prose("This scan did not report any of these readings.", .label).foregroundStyle(Palette.subtext)
            }
            if let source = result.obdSource, !source.isEmpty {
                Prose("Read from: \(source)", .label).foregroundStyle(Palette.subtext)
            }
        }
    }
}

private struct GapsPage: View {
    let result: ScanResult

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(result.notAssessed) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Prose(item.reason)
                    if !item.missing.isEmpty {
                        Prose("Missing: \(item.missing.joined(separator: ", "))", .label).foregroundStyle(Palette.subtext)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            ForEach(result.capabilityLimitations, id: \.self) { Prose($0) }
            Prose("Gaps are listed, not guessed.", .label).foregroundStyle(Palette.subtext)
        }
    }
}

/// Two stored scans, side by side. Nothing is concluded from the difference.
private struct ComparisonPage: View {
    let comparison: ScanComparison

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            scan("Then", comparison.then)
            scan("Now", comparison.now)
            VStack(alignment: .leading, spacing: 4) {
                SubHeading("Codes")
                Ledger(rows: [("In both scans", list(comparison.stillStored)),
                              ("Only then", list(comparison.noLongerStored)),
                              ("Only now", list(comparison.newlyStored))])
            }
        }
    }

    private func scan(_ name: String, _ scan: ScanResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SubHeading("\(name), \(scan.timestamp.formatted(date: .abbreviated, time: .shortened))")
            Ledger(rows: [("Verdict", scan.safetyRating.title), ("Codes", list(scan.codes.map(\.code)))])
        }
    }

    private func list(_ codes: [String]) -> String { codes.isEmpty ? "None" : codes.joined(separator: ", ") }
}

// MARK: - The car

private struct CarPage: View {
    let result: ScanResult
    let hasPhoto: Bool
    let addPhoto: (() -> Void)?
    @AppStorage("useMetricUnits") private var useMetricUnits = false

    private var units: UnitConverter { UnitConverter(useMetric: useMetricUnits) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            topic("Known issues", result.knownIssues, source: result.isSampleCar ? nil : SectionSource.none)
            topic("Owner reports", result.ownerReports, source: result.isSampleCar ? nil : SectionSource.none)
            if !result.serviceLeads { topic("Service", result.serviceRecommendations) }
            VStack(alignment: .leading, spacing: 4) {
                SubHeading("Vehicle details")
                Ledger(rows: details)
            }
            if let addPhoto {
                LinkButton(hasPhoto ? "Use a new photo of your car" : "Add a photo of your car", action: addPhoto)
            }
        }
    }

    @ViewBuilder
    private func topic(_ title: String, _ text: String?, source: String? = nil) -> some View {
        let blocks = ReportText.parse(text)
        if !blocks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SubHeading(title)
                RuledLines(blocks: blocks)
                if let source { Prose(source, .label).foregroundStyle(Palette.subtext) }
                Hairline().padding(.vertical, 12)
            }
        }
    }

    private var details: [(label: String, value: String)] {
        var rows = [("Vehicle", result.vehicle.displayName),
                    ("Engine", Reading.text(result.engine ?? result.vehicle.engine))]
        if let induction = result.induction { rows.append(("Induction", induction)) }
        if let powertrain = result.powertrain { rows.append(("Powertrain", powertrain)) }
        rows += [("Fuel", Reading.text(result.fuelType ?? result.vehicle.fuelType)),
                 ("Transmission", Reading.text(result.transmission ?? result.vehicle.transmission)),
                 ("Drive", Reading.text(result.drive ?? result.vehicle.driveType)),
                 ("Horsepower", Reading.text(result.horsepower ?? result.vehicle.horsepower)),
                 ("Fuel economy, city and highway", economy),
                 ("Fuel economy, combined", combined),
                 ("Tank", tank),
                 ("Body", Reading.text(result.vehicle.bodyStyle)),
                 ("VIN", Reading.text(result.vehicle.vin))]
        return rows.map { (label: $0.0, value: $0.1) }
    }

    private var economy: String {
        let value = units.fuelEconomy(cityMpg: result.mpgCity ?? result.vehicle.mpgCity,
                                      highwayMpg: result.mpgHighway ?? result.vehicle.mpgHighway)
        return value == "--" ? Reading.unavailable : "\(value) \(units.fuelEconomyUnit())"
    }

    private var combined: String {
        Reading.text((result.mpgCombined ?? result.vehicle.mpgCombined).flatMap(Double.init)) { mpg in
            guard mpg > 0 else { return Reading.unavailable }
            return useMetricUnits
                ? String(format: "%.1f L/100km", 235.215 / mpg)
                : "\(mpg.formatted()) MPG"
        }
    }

    private var tank: String {
        Reading.text((result.tankCapacity ?? result.vehicle.tankCapacity).flatMap(Double.init)) {
            String(format: "%.1f %@", units.volume($0), units.volumeUnit())
        }
    }
}
