//
//  Pieces.swift
//  ClearDrive
//
//  The few parts the results screen is made of: hairlines, rows, ledgers, buttons and links.
//

import SwiftUI

nonisolated enum Measure {
    static let margin: CGFloat = 22
    static let column: CGFloat = 560
    static let hairline: CGFloat = 0.5
    static let rowPadding: CGFloat = 13
    static let target: CGFloat = 44
    static let button: CGFloat = 50
    static let buttonRadius: CGFloat = 12
    static let section: CGFloat = 22
}

struct Hairline: View {
    @Environment(\.displayScale) private var displayScale
    var body: some View {
        Palette.rule.frame(height: max(Measure.hairline, 1 / displayScale)).accessibilityHidden(true)
    }
}

// MARK: - Pressing

/// A row or link under a finger: it gives a little and ticks. A row that plays its own
/// feedback when it opens passes none.
struct PressStyle: ButtonStyle {
    var scale: CGFloat = 0.985
    var feedback: Feedback.Moment? = .press
    /// Makes ready what a tap would open, as the finger goes down.
    var prepare: (() -> Void)?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.55 : 1)
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(Motion.press, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                guard pressed else { return }
                if let feedback { Feedback.play(feedback) }
                prepare?()
            }
    }
}

/// The one filled button on a page.
struct MainButtonStyle: ButtonStyle {
    @ScaledMetric(relativeTo: .body) private var height = Measure.button
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .multilineTextAlignment(.center)
            .foregroundStyle(Palette.onFill)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: min(height, 76))
            .background { MainBar(isPressed: configuration.isPressed) }
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .animation(Motion.press, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { Feedback.play(.press) }
            }
    }
}

/// The bar itself: one solid racing green surface. Under a finger it darkens.
struct MainBar: View {
    var isPressed = false
    var radius = Measure.buttonRadius

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(Palette.fill)
            // Only as much as a flat surface under the room's light has.
            .overlay { shape.fill(LinearGradient(colors: [.white.opacity(0.03), .white.opacity(0)], startPoint: .top, endPoint: .bottom)) }
            .overlay { shape.fill(.black.opacity(isPressed ? 0.28 : 0)) }
    }
}

/// Text that is a link, with a full-height target.
struct LinkButton: View {
    let title: String
    let face: Face
    let action: () -> Void

    init(_ title: String, _ face: Face = .body, action: @escaping () -> Void) {
        self.title = title
        self.face = face
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Prose(title, face)
                .foregroundStyle(Palette.link)
                .multilineTextAlignment(.leading)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: Measure.target, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
    }
}

// MARK: - Text

/// A small heading inside a page.
struct SubHeading: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Prose(text, .label)
            .foregroundStyle(Palette.subtext)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Report text as sent, one block after another.
struct ReportLines: View {
    let blocks: [ReportText.Block]
    var face: Face = .body

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in Prose(block.text, face) }
        }
    }
}

/// Entries with a hairline between them. A single paragraph is just a paragraph.
struct RuledLines: View {
    let blocks: [ReportText.Block]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                if index > 0 { Hairline() }
                Prose(block.text)
                    .padding(.top, index > 0 ? Measure.rowPadding : 0)
                    .padding(.bottom, index < blocks.count - 1 ? Measure.rowPadding : 0)
            }
        }
    }
}

/// An entry whose opening words, up to " - ", lead. The two joined are the entry as sent.
struct LeadIn: View {
    let text: String
    @Environment(\.readingWidth) private var readingWidth
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let parts = Self.split(text)
        let size = Face.body.size(for: text, lineWidth: readingWidth, typeSize: typeSize)
        let lead = Text(parts.lead).foregroundStyle(Palette.ink)
        let rest = Text(parts.rest).foregroundStyle(parts.lead.isEmpty ? Palette.ink : Palette.subtext)
        Text("\(lead)\(rest)")
            .font(Face.body.font(size: size))
            .lineSpacing(Face.body.lineSpacing)
            .fixedSize(horizontal: false, vertical: true)
    }

    static func split(_ text: String) -> (lead: String, rest: String) {
        guard let dash = text.range(of: " - "), dash.lowerBound > text.startIndex else { return ("", text) }
        return (String(text[..<dash.lowerBound]), String(text[dash.lowerBound...]))
    }
}

/// Tells the text inside that its line is shorter.
struct Indented: ViewModifier {
    let by: CGFloat
    @Environment(\.readingWidth) private var readingWidth

    init(by: CGFloat) { self.by = by }

    func body(content: Content) -> some View {
        content.environment(\.readingWidth, max(0, readingWidth - by))
    }
}

// MARK: - Ledger

/// Labels and values between hairlines. Stacks at accessibility sizes.
struct Ledger: View {
    let rows: [(label: String, value: String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                LedgerRow(label: row.label, value: row.value)
                if index < rows.count - 1 { Hairline() }
            }
        }
    }
}

struct LedgerRow: View {
    let label: String
    let value: String
    /// Set smaller, after the value.
    var remark = ""
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.readingWidth) private var readingWidth

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                             : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 16))
        layout {
            Prose(label)
            if !isLarge { Spacer(minLength: 0) }
            let main = Text(value).font(Face.body.font(size: Face.body.size(for: value, lineWidth: readingWidth, typeSize: typeSize)))
                .foregroundStyle(value == Reading.unavailable ? Palette.subtext : Palette.ink)
            let aside = Text(remark).font(Face.label.font(size: Face.label.size(for: remark, lineWidth: readingWidth, typeSize: typeSize)))
                .foregroundStyle(Palette.subtext)
            Text("\(main)\(aside)")
                .monospacedDigit()
                .multilineTextAlignment(isLarge ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

enum Estimate {
    static func isTotal(_ label: String) -> Bool { label.lowercased().hasPrefix("total") }

    /// A price and the remark in brackets after it. The two joined are the value as sent.
    static func split(_ value: String) -> (price: String, remark: String) {
        guard value.hasSuffix(")"), let open = value.firstIndex(of: "("), open > value.startIndex else { return (value, "") }
        return (String(value[..<open]), String(value[open...]))
    }

    /// The line that answers "what will it cost": a total at an independent shop, then any
    /// total, then the first price. Nil when there is no label and price at all.
    static func headline(_ blocks: [ReportText.Block]) -> (index: Int, label: String, value: String)? {
        let pairs: [(index: Int, label: String, value: String)] = blocks.enumerated().compactMap { index, block in
            if case .pair(let label, let value) = block { (index, label, value) } else { nil }
        }
        return pairs.first { isTotal($0.label) && $0.label.lowercased().contains("independent") }
            ?? pairs.first { isTotal($0.label) } ?? pairs.first
    }
}

// MARK: - Motion with a purpose

/// A price whose digits roll in once, from dashes, so no other price is ever shown. VoiceOver
/// reads the price only.
struct RollingValue: View {
    let text: String
    let face: Face
    /// Seconds before the digits roll. Nil shows the value at once.
    var delay: Double? = 0.12
    @State private var hasRolled = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.readingWidth) private var readingWidth

    var body: some View {
        let size = face.size(for: text, lineWidth: readingWidth, typeSize: typeSize)
        Text(hasRolled || reduceMotion || delay == nil ? text : String(text.map { $0.isNumber ? "\u{2012}" : $0 }))
            .font(face.font(size: size))
            .tracking(face.tracking(size: size))
            .monospacedDigit()
            .contentTransition(.numericText())
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(text)
            .task {
                guard !hasRolled, let delay, !reduceMotion else { return }
                withAnimation(Motion.roll.delay(delay)) { hasRolled = true }
                try? await Task.sleep(for: .seconds(delay + 0.45))
                if !Task.isCancelled { Feedback.play(.value) }
            }
    }
}

/// Entries down a line that draws itself from each dot to the next.
struct TimelineLines: View {
    let entries: [String]
    @State private var isDrawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isUnfolded) private var isUnfolded

    private let dot: CGFloat = 7
    private let gutter: CGFloat = 22
    private let gap: CGFloat = 18

    var body: some View {
        let first = Face.body.uiFont(size: Face.body.scaledSize(typeSize)).lineHeight
        VStack(alignment: .leading, spacing: gap) {
            ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                HStack(alignment: .top, spacing: 0) {
                    Circle()
                        .fill(Palette.ink)
                        .frame(width: dot, height: dot)
                        .scaleEffect(isDrawn ? 1 : 0)
                        .animation(reduceMotion ? nil : Motion.settle.delay(delay(index)), value: isDrawn)
                        .frame(width: gutter, height: first, alignment: .leading)
                    Prose(entry)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(alignment: .topLeading) {
                    if index < entries.count - 1 {
                        Line()
                            .trim(from: 0, to: isDrawn ? 1 : 0)
                            .stroke(Palette.tick, lineWidth: 1)
                            .animation(reduceMotion ? nil : Motion.trace.delay(delay(index) + 0.1), value: isDrawn)
                            .frame(width: dot)
                            .padding(.top, first / 2 + dot / 2 + 5)
                            .padding(.bottom, -(gap + first / 2 - dot / 2 - 5))
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .modifier(Indented(by: gutter))
        // It draws when it is shown, each time it is shown.
        .onChange(of: isUnfolded, initial: true) { _, shown in isDrawn = shown }
    }

    private func delay(_ index: Int) -> Double { 0.15 + 0.35 * Double(index) }

    private struct Line: Shape {
        nonisolated func path(in rect: CGRect) -> Path {
            Path { $0.move(to: CGPoint(x: rect.midX, y: rect.minY)); $0.addLine(to: CGPoint(x: rect.midX, y: rect.maxY)) }
        }
    }
}
