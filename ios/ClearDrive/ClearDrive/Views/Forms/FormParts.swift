//
//  FormParts.swift
//  ClearDrive
//
//  The parts the plain screens (Settings, About, Help, Service) are made of: a page, rows with
//  the value on the right, hairlines between them. Built from DesignSystem's Prose, Hairline,
//  PressStyle and Motion.
//

import SwiftUI

extension Palette {
    /// Destructive text: the stop-zone red, lifted to read at 4.5 to 1 on the page.
    static let danger = zoneStop.mix(with: .white, by: 0.15)
}

// MARK: - Page

/// A screen: a title, a column of rows, and the studio wall behind the top of them. A pushed
/// page's title is part of the page, so it wraps at the largest text and stands on the rows' own
/// margin; a sheet's is level with the word that closes it.
struct FormPage<Content: View>: View {
    let title: String
    var surface: Color = Palette.page
    /// How strongly the wall's light shines. Sheets of fields have none.
    var light: Double = 1
    /// What closes it. A page that is presented has Done without being told.
    var close: PageClose?
    /// Pinned under the page, over the keyboard.
    var foot: AnyView?
    /// When this changes the page goes back to its top: what it has to say now is there.
    var rewind: AnyHashable?
    let content: Content
    @State private var stand = RoomStand()
    @State private var position = ScrollPosition()
    @State private var width: CGFloat = 0
    @State private var isScrolled = false
    @State private var hasPassed = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isPushed) private var isPushed
    @Environment(\.isPresented) private var isPresented
    @Environment(\.dismiss) private var dismiss
    @Environment(\.foldGap) private var fold
    @Environment(\.sideRoom) private var sideRoom

    /// `isRaised` is not asked for any more: the page knows how it was opened. It stays for a fixture
    /// that says it.
    init(_ title: String, surface: Color = Palette.page, light: Double = 1, isRaised _: Bool = false,
         close: PageClose? = nil, foot: AnyView? = nil, rewind: AnyHashable? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.surface = surface
        self.light = light
        self.close = close
        self.foot = foot
        self.rewind = rewind
        self.content = content()
    }

    private var plan: PageTopPlan { PageTopPlan(isPushed: isPushed, isLargeText: typeSize.isAccessibilitySize) }

    /// The light is behind the first column, where the car is.
    private var drift: CGFloat {
        let plan = ColumnPlan(width: width, sideRoom: sideRoom, fold: fold, isLargeText: typeSize.isAccessibilitySize)
        guard let first = plan.first else { return 0 }
        return Measure.margin + first / 2 - plan.whole / 2
    }

    var body: some View {
        ScrollView {
            WideColumns {
                if !plan.titleIsInBar {
                    Prose(title, .verdict)
                        .foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                }
                content
            }
            .environment(\.roomStand, stand)
            .padding(.top, plan.titleIsInBar ? 2 : 0)
            .padding(.horizontal, Measure.margin)
            .padding(.bottom, 40)
            .wideColumns(width)
            .frame(maxWidth: .infinity)
            .coordinateSpace(.named(RoomStand.space))
            .background(alignment: .top) { if light > 0 { FormWall(strength: light, ground: surface, stand: stand, drift: drift) } }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 3 } action: { isScrolled = $1 }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 44 } action: { hasPassed = $1 }
        .scrollPosition($position)
        .onChange(of: rewind) { withAnimation(Motion.fade) { position.scrollTo(edge: .top) } }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) { if let foot { foot.modifier(FootPlace(width: width)) } }
        .background(surface.ignoresSafeArea())
        .pageTop(title, ground: surface, isRaised: plan.titleIsInBar, isScrolled: isScrolled, hasPassed: hasPassed,
                 close: PageClose.standing(close, isPushed: isPushed, isPresented: isPresented, dismiss: dismiss), width: width)
    }
}

/// A foot's place: under the one column, or under the second of two.
private struct FootPlace: ViewModifier {
    let width: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.foldGap) private var fold
    @Environment(\.sideRoom) private var sideRoom

    func body(content: Content) -> some View {
        let plan = ColumnPlan(width: width, sideRoom: sideRoom, fold: fold, isLargeText: typeSize.isAccessibilitySize)
        let second = plan.first.map { plan.whole - plan.trailing - $0 - plan.gap }
        content
            .frame(maxWidth: second ?? plan.whole)
            .frame(maxWidth: plan.whole - plan.trailing, alignment: second == nil ? .center : .trailing)
            .padding(.trailing, plan.trailing)
            .frame(maxWidth: .infinity)
    }
}

/// The room behind the top of a page: lit for the car that stands on it, and quiet where none does.
private struct FormWall: View {
    let strength: Double
    let ground: Color
    let stand: RoomStand
    var drift: CGFloat = 0

    /// How far above the page it goes on, behind the bar and for when it is pulled down.
    private static let above: CGFloat = 300

    var body: some View {
        GeometryReader { proxy in
            let place = stand.place
            let tire = place?.tire ?? 330, unit = place?.unit ?? 1
            LuxRoom(plates: place == nil ? .empty : .room, light: place == nil ? .reading : .home, tire: Self.above + tire,
                    center: place.map { $0.x } ?? proxy.size.width / 2 + drift, unit: max(unit, 0.6), ground: ground, reach: 210)
                .frame(width: proxy.size.width, height: Self.above + tire + 216 * max(unit, 0.6))
                .offset(y: -Self.above)
        }
        .frame(height: 10, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A plain text button in a system bar. The pages here have their own bar, which does not show it;
/// it stays for callers that still hand one over.
struct BarButton: ToolbarContent {
    let title: String
    var isTrailing = true
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: isTrailing ? .topBarTrailing : .topBarLeading) {
            Button(title, action: action).font(.body).foregroundStyle(Palette.ink)
                // On the rows' own margin.
                .offset(x: isTrailing ? 13 : 0)
        }
        .sharedBackgroundVisibility(.hidden)
    }
}

// MARK: - Rows

/// Rows with a hairline above the first and between each.
struct Rules<Content: View>: View {
    let content: Content
    @Environment(\.capsuleZone) private var capsule
    @Environment(\.isPushed) private var isPushed
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        Group(subviews: content) { subviews in
            VStack(alignment: .leading, spacing: 0) {
                Hairline()
                ForEach(subviews) { subview in
                    VStack(alignment: .leading, spacing: 0) {
                        subview
                        Hairline()
                    }
                    .clearOfCapsule(isOn: capsule > 0 && !isPushed)
                }
            }
        }
    }
}

/// A small heading between groups of rows.
struct GroupLabel: View {
    let text: String
    @Environment(\.capsuleZone) private var capsule
    @Environment(\.isPushed) private var isPushed
    init(_ text: String) { self.text = text }

    var body: some View {
        SubHeading(text)
            .padding(.top, Measure.section + 6)
            .padding(.bottom, 8)
            .clearOfCapsule(lead: 44, isOn: capsule > 0 && !isPushed)
    }
}

/// A title, an optional line under it, and whatever sits on the right. Stacks at accessibility sizes.
struct FormRow<Trailing: View>: View {
    let title: String
    var detail: String?
    var titleColor: Color = Palette.ink
    let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ title: String, detail: String? = nil, titleColor: Color = Palette.ink, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.titleColor = titleColor
        self.trailing = trailing()
    }

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                             : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 16))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                Prose(title).foregroundStyle(titleColor)
                if let detail { Prose(detail, .label).foregroundStyle(Palette.subtext) }
            }
            if !isLarge { Spacer(minLength: 0) }
            trailing
        }
        .padding(.vertical, Measure.rowPadding)
        .frame(maxWidth: .infinity, minHeight: Measure.target, alignment: .leading)
        .contentShape(.rect)
    }
}

extension FormRow where Trailing == EmptyView {
    init(_ title: String, detail: String? = nil, titleColor: Color = Palette.ink) {
        self.init(title, detail: detail, titleColor: titleColor) { EmptyView() }
    }
}

/// A value on the right of a row.
struct FormValue: View {
    let text: String
    var color: Color = Palette.ink
    init(_ text: String, color: Color = Palette.ink) { self.text = text; self.color = color }

    var body: some View {
        Prose(text).foregroundStyle(color).monospacedDigit().multilineTextAlignment(.trailing)
    }
}

/// A row that does something.
struct RowButton<Trailing: View>: View {
    let row: FormRow<Trailing>
    let action: () -> Void

    init(_ title: String, detail: String? = nil, titleColor: Color = Palette.ink, action: @escaping () -> Void,
         @ViewBuilder trailing: () -> Trailing) {
        row = FormRow(title, detail: detail, titleColor: titleColor, trailing: trailing)
        self.action = action
    }

    var body: some View {
        Button(action: action) { row }.buttonStyle(RowPress())
    }
}

extension RowButton where Trailing == EmptyView {
    init(_ title: String, detail: String? = nil, titleColor: Color = Palette.ink, action: @escaping () -> Void) {
        self.init(title, detail: detail, titleColor: titleColor, action: action) { EmptyView() }
    }
}

/// After a row's value: it opens a page.
struct OpensMark<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            content
            if !typeSize.isAccessibilitySize { OpensChevron() }
        }
    }
}

struct OpensChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .foregroundStyle(Palette.subtext)
            .accessibilityHidden(true)
    }
}

/// A row that opens another screen, which grows out of it.
struct RowLink<Destination: View, Trailing: View>: View {
    let row: FormRow<OpensMark<Trailing>>
    let destination: Destination
    @Namespace private var zoom

    init(_ title: String, detail: String? = nil, @ViewBuilder destination: () -> Destination,
         @ViewBuilder trailing: () -> Trailing) {
        let trailing = trailing()
        row = FormRow(title, detail: detail) { OpensMark { trailing } }
        self.destination = destination()
    }

    var body: some View {
        NavigationLink { destination.pushed().navigationTransition(.zoom(sourceID: "row", in: zoom)) } label: { row }
            .buttonStyle(RowPress(feedback: .row))
            .matchedTransitionSource(id: "row", in: zoom) {
                $0.clipShape(.rect(cornerRadius: 10, style: .continuous))
            }
    }
}

extension RowLink where Trailing == EmptyView {
    init(_ title: String, detail: String? = nil, @ViewBuilder destination: () -> Destination) {
        self.init(title, detail: detail, destination: destination) { EmptyView() }
    }
}

/// A row with a switch.
struct ToggleRow: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // The words get the whole line, and the switch stands under them.
                VStack(alignment: .leading, spacing: 8) {
                    words
                    Toggle(title, isOn: $isOn).labelsHidden()
                }
                .accessibilityElement(children: .combine)
            } else {
                // A switch is as tall to touch and to VoiceOver as its row, not as its words.
                Toggle(isOn: $isOn) { words.padding(.vertical, 3).frame(minHeight: Measure.target, alignment: .leading) }
                    .contentShape(.accessibility, .rect)
            }
        }
        .tint(Palette.fill.mix(with: Palette.accent, by: 0.55))
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: Measure.target, alignment: .leading)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Prose(title).foregroundStyle(Palette.ink)
            if let detail { Prose(detail, .label).foregroundStyle(Palette.subtext) }
        }
    }
}

/// A row that opens what is under it, where it stands.
struct UnfoldRow<Content: View>: View {
    let title: String
    var detail: String?
    var value: String?
    @Binding var isOpen: Bool
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                Feedback.play(.row)
                withAnimation(reduceMotion ? Motion.fade : Motion.unfold) { isOpen.toggle() }
            } label: {
                // The mark stays beside the first line at every text size.
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                              : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 16))
                    layout {
                        VStack(alignment: .leading, spacing: 2) {
                            Prose(title).foregroundStyle(Palette.ink)
                            if let detail { Prose(detail, .label).foregroundStyle(Palette.subtext) }
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if let value { FormValue(value) }
                    }
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .foregroundStyle(Palette.subtext)
                        .rotationEffect(.degrees(isOpen ? -180 : 0))
                        .accessibilityHidden(true)
                }
                .modifier(Indented(by: 28))
                .padding(.vertical, Measure.rowPadding)
                .frame(maxWidth: .infinity, minHeight: Measure.target, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(RowPress(feedback: nil))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(isOpen ? "Expanded" : "Collapsed")

            Unfolds(isOpen: isOpen) {
                content
                    .padding(.bottom, Measure.rowPadding + 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: - Nothing yet

/// A page with nothing on it yet: the car, or its place, and what will stand here.
struct EmptyStage: View {
    var car: SavedVehicle?
    let title: String
    let text: String
    /// What is in its place, where there is no car.
    var place = ""
    @Environment(\.readingWidth) private var readingWidth
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if let car {
                    FormCar(car: car)
                } else {
                    let unit = FormCar.unit(width: readingWidth + Measure.margin * 2, share: 1, isLarge: typeSize.isAccessibilitySize)
                    Text(place)
                        .font(.system(size: 40 * unit, weight: .semibold))
                        .tracking(-1 * unit)
                        .foregroundStyle(Palette.subtext)
                        .accessibilityHidden(true)
                        .frame(maxWidth: .infinity)
                        .frame(height: 170 * unit)
                }
            }
            .padding(.horizontal, -Measure.margin)
            .padding(.bottom, 8)
            Prose(title, .verdict).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            Prose(text).foregroundStyle(Palette.subtext)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// What opens from this row grows out of it.
    func opensFrom(_ id: some Hashable, _ namespace: Namespace.ID) -> some View {
        matchedTransitionSource(id: id, in: namespace) {
            $0.clipShape(.rect(cornerRadius: 10, style: .continuous))
        }
    }

    /// A row of a list with nothing of the system's own around it.
    func plainRow(top: CGFloat, bottom: CGFloat) -> some View {
        listRowInsets(EdgeInsets(top: top, leading: Measure.margin, bottom: bottom, trailing: Measure.margin))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

// MARK: - Text

/// Paragraphs of plain text, one after another.
struct Paragraphs: View {
    let texts: [String]
    var face: Face = .body
    var color: Color = Palette.ink

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(texts, id: \.self) { Prose($0, face).foregroundStyle(color) }
        }
    }
}

// MARK: - Numbers

enum Figures {
    /// 47832 -> "47,832", 0 decimals.
    static func whole(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)).grouping(.automatic))
    }

    static func dollars(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(value.rounded() == value ? 0 : 2)))
    }
}

extension String {
    /// The first letter small, for the middle of a line.
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
