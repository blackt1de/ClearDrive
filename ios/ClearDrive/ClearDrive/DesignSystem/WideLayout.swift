//
//  WideLayout.swift
//  ClearDrive
//
//  Where a screen's parts go, from the size of the container they are in and nothing else: one
//  column, two sides of an upright hinge, or two halves of a level one. A screen keeps one tree
//  of views whatever its size, so going from one to another only moves them: nothing is made
//  again, and nothing that was open, typed, scrolled or running is lost.
//
//  `foldGap` is the seam for a fold's own width. It is zero until a build that can ask for it.
//

import SwiftUI

// MARK: - The plan

nonisolated struct WidePlan: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// One column, as on a phone held upright.
        case narrow
        /// The car on one side, the words on the other.
        case beside
        /// The car above, the words under it.
        case stacked
    }

    let kind: Kind
    /// Low enough that bars belong at the side.
    let isShort: Bool
    /// The whole container, whatever bars or keyboards take of it.
    let full: CGSize
    /// The room inside the safe area, which everything here is measured in.
    let size: CGSize
    let primary: CGRect
    let secondary: CGRect
    /// Between the two. Nothing to read or tap is ever here.
    let gutter: CGRect

    /// The least a container has to have across, and the least there has to be up and down before
    /// the bars go to the side.
    static let wideAt: CGFloat = 640
    static let shortUnder: CGFloat = 540
    /// A hinge is kept this clear, besides the margin each side already has.
    static let clear: CGFloat = 36
    /// Where there is no hinge the two sides only need telling apart.
    static let clearShort: CGFloat = 12
    /// What the capsule takes at the side.
    static let sideBar: CGFloat = 78

    init(size: CGSize, insets: EdgeInsets = EdgeInsets(), isLargeText: Bool = false, foldGap: CGFloat = 0) {
        self.size = size
        let full = CGSize(width: size.width + insets.leading + insets.trailing, height: size.height + insets.top + insets.bottom)
        self.full = full
        isShort = full.height < Self.shortUnder
        let isBeside = full.width >= full.height
        let clear = max(isBeside && isShort ? Self.clearShort : Self.clear, foldGap > 0 ? foldGap + 24 : 0)

        // Upright: in the very middle of the container, where a fold is. A low container does not
        // fold across, so there the sides share what the bar leaves.
        let middleX = isShort && foldGap == 0 ? size.width * 0.47 : full.width / 2 - insets.leading
        let middleY = min(full.height / 2 - insets.top, size.height * 0.52)

        var kind = full.width < Self.wideAt ? Kind.narrow : isBeside ? .beside : .stacked
        if isLargeText {
            // The largest words need a whole column more than they need the car beside them.
            let side = min(middleX, size.width - middleX) - clear / 2 - Measure.margin * 2
            if kind == .stacked || isShort || side < 320 { kind = .narrow }
        }
        self.kind = kind
        switch kind {
        case .narrow:
            primary = CGRect(origin: .zero, size: size)
            secondary = primary
            gutter = .zero
        case .beside:
            primary = CGRect(x: 0, y: 0, width: max(0, middleX - clear / 2), height: size.height)
            secondary = CGRect(x: middleX + clear / 2, y: 0, width: max(0, size.width - middleX - clear / 2), height: size.height)
            gutter = CGRect(x: middleX - clear / 2, y: 0, width: clear, height: size.height)
        case .stacked:
            primary = CGRect(x: 0, y: 0, width: size.width, height: max(0, middleY - clear / 2))
            secondary = CGRect(x: 0, y: middleY + clear / 2, width: size.width, height: max(0, size.height - middleY - clear / 2))
            gutter = CGRect(x: 0, y: middleY - clear / 2, width: size.width, height: clear)
        }
    }

    init(_ proxy: GeometryProxy, isLargeText: Bool, foldGap: CGFloat = 0) {
        var insets = proxy.safeAreaInsets
        #if DEBUG
        // A test container keeps its size under a keyboard, which a window does not.
        if !ContainerSize.sizes.isEmpty, insets.bottom > 100 { insets.bottom = 0 }
        #endif
        self.init(size: proxy.size, insets: insets, isLargeText: isLargeText, foldGap: foldGap)
    }

    var isWide: Bool { kind != .narrow }

    /// The capsule goes to the trailing side rather than over a low screen's words or a hinge.
    var hasSideBar: Bool { kind == .beside || (isShort && full.width >= Self.wideAt) }

    /// The column words are in: never wider than is read easily.
    var column: CGFloat {
        switch kind {
        case .narrow, .stacked: min(size.width, Measure.column)
        case .beside: min(secondary.width, Measure.column)
        }
    }

    /// The car's side.
    var stage: CGFloat { kind == .narrow ? column : primary.width }

    /// One of the two columns under a level hinge.
    var half: CGFloat { kind == .stacked ? (min(size.width, 1_000) - Self.clear) / 2 : column }

    /// How far apart the middle of the car's side is from the middle of what the wall covers.
    func lean(_ insets: EdgeInsets) -> CGFloat {
        guard kind == .beside else { return (insets.leading - insets.trailing) / 2 }
        return primary.midX + insets.leading - (size.width + insets.leading + insets.trailing) / 2
    }
}

extension EnvironmentValues {
    /// How wide a fold is in this container. Zero where there is none, or no way to ask.
    @Entry var foldGap: CGFloat = 0
    /// What a screen leaves free at its bottom for the capsule.
    @Entry var capsuleRoom: CGFloat = 96
    /// What the capsule at the bottom stands on. Nothing that scrolls rests there. Zero beside it.
    @Entry var capsuleZone: CGFloat = 0
    /// What a page that ends above the capsule still leaves free there. Nil while the capsule is over nothing.
    @Entry var capsuleMargin: CGFloat?
    /// What the capsule takes at the trailing side, for pages in a navigation stack: a stack's own
    /// pages do not hear of the safe area it was given.
    @Entry var sideRoom: CGFloat = 0
}

// MARK: - The arrangement

/// Which part of a screen a view is.
enum Pane: Sendable {
    /// The car and what it says now.
    case primary
    /// Drawn over the words and under the car: what keeps the words from running into it.
    case cover
    /// Something as wide as the screen under a level hinge, and under the car beside an upright one.
    case band
    /// The answer and the main thing to do.
    case answer
    /// The rest.
    case rows
    /// What comes after the rows: under the answer where that has a column to itself, so that neither
    /// column stands empty.
    case after
}

private nonisolated struct PaneKey: LayoutValueKey {
    static let defaultValue = Pane.rows
}

extension View {
    func pane(_ pane: Pane) -> some View {
        layoutValue(key: PaneKey.self, value: pane).zIndex(pane == .primary ? 1 : pane == .cover ? 0.5 : 0)
    }
}

/// Places a screen's parts in the container's plan. Made to be the content of one scroll view:
/// what stays still while the words scroll is moved back by `staysPut`, in the same pass.
nonisolated struct PaneLayout: Layout {
    let plan: WidePlan
    /// How far down its side the car starts.
    var top: CGFloat = 0
    /// Where the words start beside the car: clear of a button in the corner.
    var lead: CGFloat = 0
    /// Words that all fit stand level with the car instead of at the top.
    var centers = false
    /// A low screen's ruler stands over the words, where there is room for it.
    private var bandIsPrimary: Bool { plan.kind == .beside && !plan.isShort }

    private struct Sizes {
        var primary = CGSize.zero, band = CGSize.zero, answer = CGSize.zero, rows = CGSize.zero, after = CGSize.zero
        /// Under a level hinge an answer with no rows beside it has the middle to itself.
        var isAlone = false
    }

    private func width(_ pane: Pane, _ proposed: CGFloat) -> CGFloat {
        switch (plan.kind, pane) {
        case (.narrow, .band), (.narrow, .primary): proposed
        case (.narrow, _): min(proposed, plan.column)
        case (.beside, .primary): plan.primary.width
        case (.beside, .band): bandIsPrimary ? plan.primary.width : plan.secondary.width
        case (.beside, _): plan.column
        case (.stacked, .primary), (.stacked, .band): plan.size.width
        case (.stacked, _): plan.half
        }
    }

    private func sizes(_ subviews: Subviews, _ proposed: CGFloat) -> Sizes {
        var sizes = Sizes()
        if plan.kind == .stacked {
            let rows = subviews.first { $0[PaneKey.self] == .rows }
            sizes.isAlone = (rows?.sizeThatFits(ProposedViewSize(width: plan.half, height: nil)).height ?? 0) < 1
        }
        for subview in subviews {
            let pane = subview[PaneKey.self]
            guard pane != .cover else { continue }
            let wide = pane == .answer && sizes.isAlone ? plan.column : width(pane, proposed)
            let size = subview.sizeThatFits(ProposedViewSize(width: wide, height: nil))
            switch pane {
            case .primary: sizes.primary = size
            case .band: sizes.band = size
            case .answer: sizes.answer = size
            case .rows: sizes.rows = size
            case .after: sizes.after = size
            case .cover: break
            }
        }
        return sizes
    }

    /// Where each part's top is, and how tall it all is.
    private func tops(_ sizes: Sizes) -> (primary: CGFloat, band: CGFloat, answer: CGFloat, rows: CGFloat, after: CGFloat, height: CGFloat) {
        switch plan.kind {
        case .narrow:
            let band = sizes.primary.height, answer = band + sizes.band.height, rows = answer + sizes.answer.height
            return (0, band, answer, rows, rows + sizes.rows.height, rows + sizes.rows.height + sizes.after.height)
        case .beside:
            let words = (bandIsPrimary ? 0 : sizes.band.height) + sizes.answer.height + sizes.rows.height + sizes.after.height
            let start = centers ? max(lead, min((plan.size.height - words) / 2, plan.size.height * 0.3)) : lead
            let band = bandIsPrimary ? top + sizes.primary.height : start
            let answer = start + (bandIsPrimary ? 0 : sizes.band.height)
            let left = top + sizes.primary.height + (bandIsPrimary ? sizes.band.height : 0)
            let rows = answer + sizes.answer.height
            return (top, band, answer, rows, rows + sizes.rows.height, max(left, start + words))
        case .stacked:
            let under = max(sizes.answer.height + sizes.after.height, sizes.rows.height) + sizes.band.height
            let spare = centers ? max(0, (plan.secondary.height - 110 - under) * 0.3) : 0
            let start = max(plan.secondary.minY + spare, top + sizes.primary.height)
            let answer = start + sizes.band.height
            let after = answer + sizes.answer.height
            return (top, start, answer, answer, after, max(after + sizes.after.height, answer + sizes.rows.height))
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? plan.size.width
        return CGSize(width: width, height: tops(sizes(subviews, width)).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = sizes(subviews, bounds.width), tops = tops(sizes)
        for subview in subviews {
            let pane = subview[PaneKey.self]
            let isAlone = pane == .answer && sizes.isAlone
            let proposed = ProposedViewSize(width: isAlone ? plan.column : width(pane, bounds.width), height: nil)
            let x: CGFloat, y: CGFloat
            switch (plan.kind, pane) {
            case (_, .cover):
                subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: plan.size.height))
                continue
            case (.narrow, .primary): (x, y) = (bounds.width / 2, tops.primary)
            case (.narrow, .band): (x, y) = (bounds.width / 2, tops.band)
            case (.narrow, .answer): (x, y) = (bounds.width / 2, tops.answer)
            case (.narrow, .rows): (x, y) = (bounds.width / 2, tops.rows)
            case (.narrow, .after): (x, y) = (bounds.width / 2, tops.after)
            case (.beside, .primary): (x, y) = (plan.primary.midX, tops.primary)
            case (.beside, .band): (x, y) = (bandIsPrimary ? plan.primary.midX : plan.secondary.midX, tops.band)
            case (.beside, .answer): (x, y) = (plan.secondary.midX, tops.answer)
            case (.beside, .rows): (x, y) = (plan.secondary.midX, tops.rows)
            case (.beside, .after): (x, y) = (plan.secondary.midX, tops.after)
            case (.stacked, .primary): (x, y) = (bounds.width / 2, tops.primary)
            case (.stacked, .band): (x, y) = (bounds.width / 2, tops.band)
            case (.stacked, .answer) where isAlone: (x, y) = (bounds.width / 2, tops.answer)
            case (.stacked, .answer): (x, y) = (bounds.width / 2 - WidePlan.clear / 2 - plan.half / 2, tops.answer)
            case (.stacked, .after): (x, y) = (bounds.width / 2 - WidePlan.clear / 2 - plan.half / 2, tops.after)
            case (.stacked, .rows): (x, y) = (bounds.width / 2 + WidePlan.clear / 2 + plan.half / 2, tops.rows)
            }
            subview.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .top, proposal: proposed)
        }
    }
}

/// Two parts of a screen that each have a place of their own and do not scroll together. The seam
/// for a fold: give it a `foldGap`, or set it in the environment for everything inside.
struct WideLayout<Primary: View, Secondary: View>: View {
    var foldGap: CGFloat?
    /// How much of a wide container the first part is. Nil parts it at the hinge.
    var share: CGFloat?
    /// Two sides even where the container is taller than it is wide.
    var alwaysBeside = false
    @ViewBuilder var primary: (WidePlan) -> Primary
    @ViewBuilder var secondary: (WidePlan) -> Secondary
    @Environment(\.foldGap) private var fold
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { proxy in
            let plan = WidePlan(proxy, isLargeText: typeSize.isAccessibilitySize, foldGap: foldGap ?? fold)
            HalvesLayout(plan: plan, share: share, alwaysBeside: alwaysBeside) {
                primary(plan)
                secondary(plan)
            }
        }
    }
}

/// The first part as tall as it needs to be and the second in what is left, or each in its half.
nonisolated struct HalvesLayout: Layout {
    let plan: WidePlan
    var share: CGFloat?
    var alwaysBeside = false

    private func rects(_ bounds: CGRect, _ subviews: Subviews) -> (CGRect, CGRect) {
        guard subviews.count == 2 else { return (bounds, bounds) }
        switch plan.kind {
        case .narrow:
            let tall = min(bounds.height, subviews[0].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height)
            return (CGRect(x: 0, y: 0, width: bounds.width, height: tall), CGRect(x: 0, y: tall, width: bounds.width, height: bounds.height - tall))
        case .stacked where !alwaysBeside:
            return (plan.primary, plan.secondary)
        case .beside, .stacked:
            guard let share, plan.kind == .stacked || plan.isShort else { return (plan.primary, plan.secondary) }
            let split = bounds.width * share, clear = plan.kind == .stacked ? WidePlan.clear : WidePlan.clearShort
            return (CGRect(x: 0, y: 0, width: split - clear / 2, height: bounds.height),
                    CGRect(x: split + clear / 2, y: 0, width: bounds.width - split - clear / 2, height: bounds.height))
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: plan.size)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (first, second) = rects(bounds, subviews)
        for (subview, rect) in zip(subviews, [first, second]) {
            subview.place(at: CGPoint(x: bounds.minX + rect.minX, y: bounds.minY + rect.minY), anchor: .topLeading, proposal: ProposedViewSize(rect.size))
        }
    }
}

/// Rows and headings in one column, or in two with the hinge between them. They break where the
/// two come out most alike, and never right after a heading.
struct WideColumns<Content: View>: View {
    var spacing: CGFloat = 0
    @ViewBuilder var content: Content
    @Environment(\.columnPlan) private var plan

    var body: some View {
        ColumnsLayout(first: plan?.first, gap: plan?.gap ?? 0, spacing: spacing) { content }
    }
}

/// How wide the first of two columns is, so the space after it is where the hinge is.
nonisolated struct ColumnPlan: Equatable, Sendable {
    /// Nil for one column.
    let first: CGFloat?
    let gap: CGFloat
    /// The most the page takes, and what the capsule takes of that.
    let whole: CGFloat
    let trailing: CGFloat
    /// The narrower column's line.
    let line: CGFloat

    init(width: CGFloat, sideRoom: CGFloat = 0, fold: CGFloat = 0, isLargeText: Bool = false) {
        let isWide = width >= WidePlan.wideAt && !isLargeText
        gap = max(WidePlan.clear + Measure.margin, fold + 24)
        whole = min(width, isWide ? Measure.column * 2 : Measure.column)
        trailing = isWide ? max(0, sideRoom - (width - whole) / 2) : sideRoom
        guard isWide else {
            first = nil
            line = min(whole, width - sideRoom) - Measure.margin * 2
            return
        }
        let both = whole - trailing - Measure.margin * 2 - gap
        let upTo = whole / 2 - gap / 2 - Measure.margin
        // A low container does not fold there, so its columns are alike.
        let left = both - upTo < 250 ? both / 2 : upTo
        first = left
        line = min(left, both - left)
    }
}

extension EnvironmentValues {
    @Entry var columnPlan: ColumnPlan?
}

extension View {
    /// For a page of rows: two columns where the container is wide, clear of its hinge, one
    /// otherwise, and a line no longer than is read easily. Goes where a column's
    /// `.frame(maxWidth:)` would. `width` is the container's.
    func wideColumns(_ width: CGFloat) -> some View { modifier(WideColumnsFrame(width: width)) }
}

private struct WideColumnsFrame: ViewModifier {
    let width: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.foldGap) private var fold
    @Environment(\.sideRoom) private var sideRoom

    func body(content: Content) -> some View {
        let plan = ColumnPlan(width: width, sideRoom: sideRoom, fold: fold, isLargeText: typeSize.isAccessibilitySize)
        content
            .frame(maxWidth: max(0, plan.whole - plan.trailing), alignment: .leading)
            .padding(.trailing, plan.trailing)
            .environment(\.columnPlan, plan)
            .environment(\.readingWidth, max(0, plan.line))
    }
}

nonisolated struct ColumnsLayout: Layout {
    /// How wide the first of two is. Nil is one column.
    var first: CGFloat?
    var gap: CGFloat = 0
    /// Between one part and the next.
    var spacing: CGFloat = 0

    private func width(_ proposal: ProposedViewSize) -> CGFloat { proposal.width ?? 320 }

    private func lines(_ width: CGFloat) -> (CGFloat, CGFloat) {
        guard let first else { return (width, width) }
        return (first, max(0, width - first - gap))
    }

    /// How many go in the first column.
    static func split(_ heights: [CGFloat]) -> Int {
        guard heights.count > 2 else { return heights.count }
        let total = heights.reduce(0, +)
        var first: CGFloat = 0, best = heights.count, least = total
        for index in heights.indices.dropLast() {
            first += heights[index]
            // A heading stays with what it is over.
            guard heights[index] > 70 else { continue }
            let taller = max(first, total - first)
            if taller < least { (best, least) = (index + 1, taller) }
        }
        return best
    }

    private func arranged(_ width: CGFloat, _ subviews: Subviews) -> (split: Int, heights: [CGFloat]) {
        let lines = lines(width)
        func heights(_ line: CGFloat) -> [CGFloat] { subviews.map { $0.sizeThatFits(ProposedViewSize(width: line, height: nil)).height } }
        let left = heights(lines.0)
        guard first != nil else { return (left.count, left) }
        let split = Self.split(left)
        return (split, Array(left.prefix(split)) + heights(lines.1).dropFirst(split))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = width(proposal), (split, heights) = arranged(width, subviews)
        func tall(_ part: some Collection<CGFloat>) -> CGFloat { part.reduce(0, +) + spacing * CGFloat(max(0, part.count - 1)) }
        return CGSize(width: width, height: max(tall(heights.prefix(split)), tall(heights.dropFirst(split))))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (split, heights) = arranged(bounds.width, subviews), lines = lines(bounds.width)
        var y = bounds.minY
        for (index, subview) in subviews.enumerated() {
            if index == split { y = bounds.minY }
            let isFirst = index < split
            subview.place(at: CGPoint(x: isFirst ? bounds.minX : bounds.minX + lines.0 + gap, y: y), anchor: .topLeading,
                          proposal: ProposedViewSize(width: isFirst ? lines.0 : lines.1, height: heights[index]))
            y += heights[index] + spacing
        }
    }
}

// MARK: - Staying put

/// The car's side while the words beside it scroll. A side taller than the screen scrolls to its
/// end first.
struct StaysPut: ViewModifier {
    let plan: WidePlan
    /// How tall the rest of its side is.
    var rest: CGFloat = 0
    var isOn = true

    func body(content: Content) -> some View {
        content.visualEffect { [plan, rest, isOn] content, proxy in
            let over = max(0, rest + proxy.size.height - plan.primary.height)
            return content.offset(y: plan.isWide && isOn ? max(0, proxy.scrolled - over) : 0)
        }
    }
}

/// Words going from one arrangement to another are out of the way while the car and they trade
/// places, so nothing is ever read through anything.
struct GivesWayToSize: ViewModifier {
    let kind: WidePlan.Kind
    @State private var moves = 0
    @State private var isHere = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(isHere ? 1 : 0)
            .onChange(of: kind) {
                guard !reduceMotion else { return }
                moves += 1
                withAnimation(Motion.giveWay) { isHere = false }
            }
            .task(id: moves) {
                guard moves > 0 else { return }
                try? await Task.sleep(for: .milliseconds(240))
                if !Task.isCancelled { withAnimation(Motion.takePlace) { isHere = true } }
            }
    }
}

/// A wall that stays where it is while the page scrolls.
struct HoldsStill: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        content.visualEffect { [isOn] content, proxy in content.offset(y: isOn ? proxy.scrolled : 0) }
    }
}

/// Over the words, under the car: the same wall again, only where words must not show. Above a
/// level hinge that is the whole of the car's half; beside an upright one, the top of the words'
/// side, under the status bar and any button there.
struct PaneCover<Wall: View>: View {
    let plan: WidePlan
    let insets: EdgeInsets
    /// How far down the words' side is kept clear.
    var lead: CGFloat = 0
    @ViewBuilder var wall: Wall

    var body: some View {
        ZStack(alignment: .topLeading) {
            if plan.isWide {
                wall
                    .frame(width: plan.size.width + insets.leading + insets.trailing, height: max(plan.size.height, 900))
                    .offset(x: -insets.leading, y: -insets.top)
                    .mask(alignment: .topLeading) { shape.offset(x: 0, y: -insets.top) }
                    .allowsHitTesting(false)
                // What has gone under here cannot be tapped.
                if plan.kind == .stacked {
                    Color.clear.frame(width: plan.size.width, height: plan.primary.height).contentShape(.rect).onTapGesture {}
                }
            }
        }
        .frame(width: plan.size.width, height: plan.size.height, alignment: .topLeading)
        .modifier(HoldsStill(isOn: plan.isWide))
        .accessibilityHidden(true)
    }

    private var shape: some View {
        // It is soft by where the words start.
        let solid = insets.top + (plan.kind == .stacked ? plan.primary.height : max(0, lead - 18))
        let soft: CGFloat = plan.kind == .stacked ? plan.gutter.height : 22
        return VStack(spacing: 0) {
            Color.black.frame(height: solid)
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: soft)
        }
        .frame(width: plan.kind == .stacked ? plan.size.width + insets.leading + insets.trailing : plan.secondary.width + insets.trailing)
        .offset(x: plan.kind == .stacked ? -insets.leading : plan.secondary.minX)
    }
}

/// A page whose car stays while its words scroll: scroll view, wall, cover and parts together.
struct PanePage<Primary: View, Band: View, Answer: View, Rows: View>: View {
    let plan: WidePlan
    let insets: EdgeInsets
    /// How far down its side the car starts, where the wall's light is, and how large it is.
    var top: CGFloat = 0
    let lightAt: CGFloat
    let unit: CGFloat
    var lead: CGFloat = HeroMetrics.bar
    var centers = false
    var strength: Double = 1
    var foot: CGFloat = 40
    /// Where a car's tires stand on the page, where one does.
    var tire: CGFloat?
    @ViewBuilder var primary: Primary
    @ViewBuilder var band: Band
    @ViewBuilder var answer: Answer
    @ViewBuilder var rows: Rows
    @State private var primaryHeight: CGFloat = 0
    @State private var bandHeight: CGFloat = 0

    private var bandIsUnder: Bool { plan.kind == .beside && !plan.isShort }

    var body: some View {
        ScrollView {
            PaneLayout(plan: plan, top: top, lead: lead, centers: centers) {
                primary
                    .environment(\.readingWidth, plan.stage - Measure.margin * 2)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { primaryHeight = $0 }
                    .modifier(StaysPut(plan: plan, rest: top + (bandIsUnder ? bandHeight : 0)))
                    .pane(.primary)
                PaneCover(plan: plan, insets: insets, lead: lead) { wall }.pane(.cover)
                band
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bandHeight = $0 }
                    .modifier(StaysPut(plan: plan, rest: top + primaryHeight, isOn: bandIsUnder))
                    .pane(.band)
                answer
                    .environment(\.readingWidth, (plan.kind == .stacked ? plan.half : plan.column) - Measure.margin * 2)
                    .modifier(GivesWayToSize(kind: plan.kind))
                    .pane(.answer)
                rows
                    .environment(\.readingWidth, (plan.kind == .stacked ? plan.half : plan.column) - Measure.margin * 2)
                    .modifier(GivesWayToSize(kind: plan.kind))
                    .pane(.rows)
            }
            .background(alignment: .top) {
                wall
                    .frame(width: plan.size.width + insets.leading + insets.trailing, height: max(plan.size.height + insets.top + insets.bottom, 900))
                    .offset(x: (insets.trailing - insets.leading) / 2, y: -insets.top)
                    .modifier(HoldsStill(isOn: plan.isWide))
            }
            .coordinateSpace(.named(ResultSpace.content))
            .frame(maxWidth: .infinity)
            .padding(.bottom, foot)
            .hearsOutOfSight()
        }
        .coordinateSpace(.named(ResultSpace.page))
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .scrollEdgeEffectHidden(true, for: .all)
    }

    private var wall: some View {
        StudioWall(lightAt: insets.top + lightAt, unit: unit, strength: strength, tire: tire.map { insets.top + $0 }, middle: plan.lean(insets))
    }
}

/// Keeps a column on the words' side of an upright hinge, and in the middle anywhere else.
struct WordsSide: ViewModifier {
    let plan: WidePlan

    func body(content: Content) -> some View {
        content
            .frame(width: plan.kind == .beside ? plan.secondary.width : nil)
            .frame(maxWidth: .infinity, alignment: plan.kind == .beside ? .trailing : .center)
    }
}

/// Keeps a picture on the car's side of an upright hinge, in the middle of it, and in the middle of
/// the screen anywhere else.
struct StageSide: ViewModifier {
    let plan: WidePlan

    func body(content: Content) -> some View {
        content
            .frame(width: plan.kind == .beside ? plan.primary.width : nil)
            .frame(maxWidth: .infinity, maxHeight: plan.kind == .beside ? .infinity : nil, alignment: plan.kind == .beside ? .leading : .center)
    }
}

extension View {
    /// The words of a page that has its picture on the other side.
    func wordsSide(_ plan: WidePlan) -> some View { modifier(WordsSide(plan: plan)) }
    func stageSide(_ plan: WidePlan) -> some View { modifier(StageSide(plan: plan)) }
}

nonisolated extension WidePlan {
    /// How large a scale can be on the car's side, with this much kept for what is with it.
    func scaleUnit(keeping: CGFloat, isLargeText: Bool = false) -> CGFloat {
        let wide = kind == .narrow ? min(size.width, Measure.column) : primary.width
        let tall = kind == .narrow ? size.height * 0.46 : primary.height - keeping
        return max(0.4, min(wide / ScaleMeasure.width, tall / ScaleMeasure.height, 1.35)) * (isLargeText ? 0.56 : 1)
    }
}
