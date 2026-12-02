//
//  PageTop.swift
//  ClearDrive
//
//  The top of every quieter page and sheet: Back on the left of a pushed page, one word on the
//  right of a sheet, the page's title on the rows' own margin, and the title again, small, once
//  the page has scrolled. It is pinned on the page's own ground, so nothing is ever read through
//  it or under the clock.
//

import SwiftUI

/// The word that closes a page.
struct PageClose {
    var title = "Done"
    let action: () -> Void

    static func cancel(_ action: @escaping () -> Void) -> PageClose { PageClose(title: "Cancel", action: action) }
}

extension EnvironmentValues {
    /// This page was pushed, so Back is on the left of its bar.
    @Entry var isPushed = false
    /// Something is being written: there is nothing to leave by until it is done.
    @Entry var pageIsHeld = false
}

extension View {
    /// A page a stack has pushed: it has Back.
    func pushed() -> some View { environment(\.isPushed, true) }

    /// The first page of a sheet. What opened it may itself have been pushed.
    func sheetRoot() -> some View { environment(\.isPushed, false).environment(\.capsuleZone, 0).presentationSizing(.page) }

    /// A page that is usually a sheet's first: where there is room, it takes a page's width.
    func wideSheet() -> some View { presentationSizing(.page) }

    /// The pinned top of a page. `isScrolled` is whether the page has left its top, `hasPassed`
    /// whether its large title has.
    func pageTop(_ title: String, ground: Color = Palette.page, isRaised: Bool, isScrolled: Bool, hasPassed: Bool,
                 close: PageClose?, width: CGFloat = 0) -> some View {
        modifier(PageTop(title: title, ground: ground, isRaised: isRaised, isScrolled: isScrolled, hasPassed: hasPassed,
                         close: close, width: width))
    }
}

/// Where a page's top stands, and what is on it.
nonisolated struct PageTopPlan: Equatable, Sendable {
    /// The least a bar with something on it is high.
    static let height: CGFloat = 52
    /// Under a sheet's own top edge there is no safe area.
    static let sheetLead: CGFloat = 12

    let hasBack: Bool
    /// The large title stands in the bar, level with the word that closes the page.
    let titleIsInBar: Bool

    init(isPushed: Bool, isLargeText: Bool) {
        hasBack = isPushed
        titleIsInBar = !isPushed && !isLargeText
    }
}

private struct PageTop: ViewModifier {
    let title: String
    let ground: Color
    let isRaised: Bool
    let isScrolled: Bool
    let hasPassed: Bool
    let close: PageClose?
    let width: CGFloat
    @State private var isUnderEdge = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPushed) private var isPushed
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.foldGap) private var fold
    @Environment(\.sideRoom) private var sideRoom

    @Environment(\.pageIsHeld) private var isHeld

    private var hasBack: Bool { isPushed && !isHeld }
    private var isWideWord: Bool { typeSize.isAccessibilitySize && close != nil }
    private var isBare: Bool { !isRaised && !isPushed && close == nil }

    func body(content: Content) -> some View {
        content
            .scrollEdgeEffectHidden(true, for: .top)
            .safeAreaInset(edge: .top, spacing: 0) { bar }
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationTitle(title)
            .accessibilityAction(.escape) { if let close { close.action() } else if hasBack { dismiss() } }
            // A sheet has no safe area at its top, so the bar stands a little clear of its edge.
            .onGeometryChange(for: Bool.self) { $0.safeAreaInsets.top < 20 } action: { isUnderEdge = $0 }
    }

    private var bar: some View {
        let plan = ColumnPlan(width: width, sideRoom: sideRoom, fold: fold, isLargeText: typeSize.isAccessibilitySize)
        return ZStack {
            // The large one, until the page scrolls; then the small one.
            if isRaised {
                Prose(title, .verdict)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, close == nil ? 0 : 84)
                    .opacity(isScrolled ? 0 : 1)
            }
            // Only made while it is drawn, so nothing that reads the screen finds the title twice.
            if isRaised ? isScrolled : hasPassed {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    // At the largest text the word that closes it is wide, so the name stands at the left.
                    .frame(maxWidth: .infinity, alignment: isWideWord ? .leading : .center)
                    .padding(.leading, isWideWord ? (hasBack ? 44 : 0) : 64)
                    .padding(.trailing, isWideWord ? 120 : 64)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 0) {
                if hasBack { back }
                Spacer(minLength: 0)
                if let close, !isHeld {
                    TextLink(close.title, tone: Palette.ink, action: close.action)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                        .accessibilityIdentifier("page.close")
                }
            }
        }
        .environment(\.readingWidth, max(0, min(width, plan.whole) - Measure.margin * 2 - 84))
        .padding(.horizontal, Measure.margin)
        .frame(maxWidth: width > 0 ? max(0, plan.whole - plan.trailing) : .infinity)
        .padding(.trailing, width > 0 ? plan.trailing : 0)
        .frame(maxWidth: .infinity)
        .frame(minHeight: isBare ? 4 : PageTopPlan.height)
        .padding(.top, isUnderEdge && !isBare ? PageTopPlan.sheetLead : 0)
        .background {
            ground
                .overlay(alignment: .bottom) { Hairline() }
                .opacity(isScrolled ? 1 : 0)
                .ignoresSafeArea(edges: [.top, .horizontal])
        }
        .animation(Motion.fade, value: isScrolled)
        .animation(Motion.fade, value: hasPassed)
    }

    private var back: some View {
        Button { dismiss() } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Palette.ink)
                .frame(width: Measure.target, height: Measure.target, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Back")
        .accessibilityIdentifier("page.back")
    }
}

extension PageClose {
    /// A pushed page has Back. A sheet's own page has Done unless it says otherwise.
    static func standing(_ given: PageClose?, isPushed: Bool, isPresented: Bool, dismiss: DismissAction) -> PageClose? {
        if let given { return given }
        return isPresented && !isPushed ? PageClose { dismiss() } : nil
    }
}
