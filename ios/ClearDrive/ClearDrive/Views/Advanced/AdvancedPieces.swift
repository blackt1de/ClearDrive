//
//  AdvancedPieces.swift
//  ClearDrive
//
//  The parts the Advanced pages share.
//

import SwiftUI

enum AdvancedLook {
    static let wall = Palette.wall
    static let sheet = Palette.surface

    static var background: some View {
        // Over the page, not beside it: it is taller than a low screen.
        StudioWall(lightAt: 150, strength: 0.2)
            .clipped()
            .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// A number set large, with its unit.
struct Figure: View {
    let value: String
    let unit: String
    var base: CGFloat = 40
    var isQuiet = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.readingWidth) private var width

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(value)
                .font(.system(size: size, weight: .semibold))
                .tracking(-0.022 * size)
                .monospacedDigit()
                .foregroundStyle(isQuiet ? Palette.subtext : Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.4)
            if !unit.isEmpty { Prose(unit, .label).foregroundStyle(Palette.subtext).fixedSize() }
        }
    }

    private var size: CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        return min(UIFontMetrics(forTextStyle: .largeTitle).scaledValue(for: base, compatibleWith: traits), base * 1.7)
    }
}

/// "Stored          2", the start of a group.
struct GroupLine: View {
    let title: String
    var detail = ""
    var isFirst = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 16))
        VStack(alignment: .leading, spacing: 0) {
            layout {
                Prose(title, .label)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Prose(detail, .label).monospacedDigit()
            }
            .foregroundStyle(Palette.subtext)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, isFirst ? 14 : 30)
            .padding(.bottom, 8)
            Hairline()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A sentence where there is nothing to list.
struct Remark: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Prose(text, .label).foregroundStyle(Palette.subtext)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12)
    }
}

/// The scale with nothing on it.
struct Ruler: View {
    var body: some View { StraightTrack() }
}

/// Bytes as a reader shows them.
struct Bytes: View {
    let text: String
    var color = Palette.ink
    @ScaledMetric(relativeTo: .subheadline) private var size = 14.0
    init(_ text: String, color: Color = Palette.ink) { self.text = text; self.color = color }
    var body: some View {
        Text(text).font(.system(size: min(size, 30), design: .monospaced)).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A page's scrolling column.
struct PageColumn<Content: View>: View {
    let session: AdvancedSession
    let page: AdvancedSession.Page
    var showsRefresh = true
    @ViewBuilder let content: Content
    @Environment(\.readingWidth) private var width

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                content
                if showsRefresh, session.source == .live, session.status == .ready || session.status == .unsupported, session.busy == nil {
                    LinkButton("Read again") { Feedback.play(.press); session.refresh(page) }
                        .padding(.top, 18)
                        .accessibilityIdentifier("advanced.refresh")
                }
            }
            .frame(maxWidth: Measure.column)
            .padding(.horizontal, Measure.margin)
            .padding(.bottom, 48)
            .frame(maxWidth: .infinity)
        }
        .scrollEdgeEffectHidden()
        .accessibilityIdentifier("advanced.page.\(page.rawValue)")
    }
}

/// What a page says about where its contents come from.
struct StatusLine: View {
    let session: AdvancedSession
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if state != nil || session.isSynthetic || choice != nil {
            let layout = typeSize.isAccessibilitySize || (state?.count ?? 0) > 44 ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    if session.isSynthetic { Prose("Synthetic data, not from a car.", .label).foregroundStyle(Palette.subtext) }
                    if let state { Prose(state, .label).foregroundStyle(isWarning ? Palette.zoneCaution : Palette.subtext) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("advanced.status")
                if let choice {
                    Button {
                        Feedback.play(.press)
                        session.chosen = choice.source
                    } label: {
                        Prose(choice.title, .label).foregroundStyle(Palette.link)
                            .frame(minHeight: Measure.target).contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                    .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
                    .accessibilityIdentifier("advanced.choose")
                }
            }
        }
    }

    private var isWarning: Bool { if case .lost = session.status, session.source == .live { true } else { false } }

    private var choice: (title: String, source: AdvancedSession.Source)? {
        guard session.canChoose, !session.isOtherCar || session.source == .live else {
            return session.isOtherCar ? ("Show the connected car", .live) : nil
        }
        return session.source == .stored ? ("Show the car now", .live) : ("Show the scan", .stored)
    }

    private var state: String? {
        var parts: [String] = []
        switch session.source {
        case .none: break
        case .stored:
            if let scan = session.scan {
                parts.append("From the scan on \(scan.timestamp.formatted(date: .abbreviated, time: .shortened)).")
            }
            if session.isOtherCar { parts.append("The connected car is a different one.") }
        case .live:
            switch session.status {
            case .preparing: parts.append("Asking the car what it can report.")
            case .lost(let date): parts.append("Connection lost at \(date.formatted(date: .omitted, time: .standard)). These are the last readings.")
            case .scanning: parts.append("A scan is running. Reading continues when it is done.")
            case .offline, .ready, .unsupported: break
            }
            if session.isSlow, let rate = session.rate {
                parts.append("This car answers slowly, about \(rate.formatted(.number.precision(.fractionLength(1)))) readings a second.")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

extension View {
    /// Nothing glassy at the page's edges.
    @ViewBuilder func scrollEdgeEffectHidden() -> some View { scrollEdgeEffectHidden(true, for: .all) }
}

/// A row that opens to show more.
struct Unfolding<Head: View, More: View>: View {
    let isOpen: Bool
    let label: String
    let toggle: () -> Void
    @ViewBuilder let head: Head
    @ViewBuilder let more: More
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                Feedback.play(.row)
                withAnimation(reduceMotion ? Motion.fade : Motion.unfold, toggle)
            } label: {
                head.frame(maxWidth: .infinity, minHeight: Measure.target, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(label)
            .accessibilityHint(isOpen ? "Hides the details" : "Shows the details")
            if isOpen { more.padding(.bottom, 12).transition(.opacity) }
        }
        .clipped()
    }
}
