//
//  Parts.swift
//  ClearDrive
//
//  The few parts the app's screens share.
//

import SwiftUI

/// A line of a screen: a title, what it says now, and what it does.
struct AppRow: View {
    let title: String
    var detail: String?
    var value: String?
    /// The value is what tapping does.
    var isLink = false
    var tone: Color = Palette.ink
    /// It opens something, and says so.
    var leads = false
    /// Nothing to do here: it only says how things are.
    var isStatic = false
    var prepare: (() -> Void)?
    var action: () -> Void = {}
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            Hairline()
            if isStatic {
                line.accessibilityElement(children: .combine)
            } else {
                Button(action: action) { line }
                    .buttonStyle(PressStyle(prepare: prepare))
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
            }
        }
    }

    private var line: some View {
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                             : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
        return HStack(spacing: 12) {
            layout {
                VStack(alignment: .leading, spacing: 1) {
                    Prose(title).foregroundStyle(isStatic ? Palette.subtext : tone)
                    if let detail, !detail.isEmpty {
                        Prose(detail, .label).foregroundStyle(Palette.subtext)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let value {
                    Text(value)
                        .font(Face.body.font(size: Face.body.scaledSize(typeSize)))
                        .monospacedDigit()
                        .foregroundStyle(isLink ? Palette.link : isStatic ? Palette.subtext : Palette.ink)
                        .fixedSize(horizontal: !isLarge, vertical: true)
                }
            }
            if leads, !isStatic {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .foregroundStyle(Palette.tick)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, Measure.rowPadding)
        .frame(minHeight: Measure.target + 4)
        .contentShape(.rect)
    }
}

/// A link of its own width.
struct TextLink: View {
    let title: String
    var tone: Color = Palette.link
    let action: () -> Void

    init(_ title: String, tone: Color = Palette.link, action: @escaping () -> Void) {
        self.title = title
        self.tone = tone
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Prose(title)
                .foregroundStyle(tone)
                .multilineTextAlignment(.center)
                .frame(minWidth: Measure.target, minHeight: Measure.target, alignment: .trailing)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
    }
}

/// The large title of a screen, with one thing to do beside it.
struct ScreenTitle<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                                                  : AnyLayout(HStackLayout(alignment: .center))
        layout {
            Prose(title, .verdict)
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .frame(minHeight: 52)
        .padding(.horizontal, Measure.margin)
    }
}

/// The top of a page that is over another: Done stays in it, and what scrolls goes under it and
/// never under the clock. At rest it is not there to be seen; the page's own name is.
struct PinnedBar: View {
    let title: String
    /// The page's own name has gone under it.
    let isFormed: Bool
    let done: String
    let close: () -> Void
    @Environment(\.sight) private var sight

    var body: some View {
        HStack(spacing: 16) {
            Text(title)
                .font(.body.weight(.semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .opacity(isFormed ? 1 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            if sight?.isGone != true {
                TextLink("Done", tone: Palette.ink, action: close)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .accessibilityIdentifier(done)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, Measure.margin)
        .frame(height: HeroMetrics.bar)
        .frame(maxWidth: .infinity)
        .background {
            ZStack(alignment: .bottom) {
                Palette.surface
                Hairline()
            }
            .padding(.horizontal, -600)
            .ignoresSafeArea(edges: .top)
            .opacity(isFormed ? 1 : 0)
            .allowsHitTesting(false)
        }
        .animation(Motion.fade, value: isFormed)
    }
}

extension View {
    /// Tells when a page has scrolled far enough for its bar to form.
    func formsBar(_ isFormed: Binding<Bool>) -> some View {
        onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 18 } action: { isFormed.wrappedValue = $1 }
    }
}

/// Text that leaves at once and arrives rising a little.
struct WordsTransition: Transition {
    var rise: CGFloat = 18
    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .offset(y: phase == .willAppear ? rise : phase == .didDisappear ? rise * 0.6 : 0)
    }
}

extension AnyTransition {
    /// Words that leave before the next ones come in.
    static var words: AnyTransition {
        .asymmetric(insertion: AnyTransition(WordsTransition()).animation(Motion.arrive.delay(0.08)), removal: .opacity.animation(Motion.giveWay))
    }

    /// The verdict comes in as what was being done goes out, so that the middle of the screen always
    /// says one or the other.
    static var verdict: AnyTransition {
        .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.03)), removal: .opacity.animation(Motion.giveWay))
    }

    /// The stages stay until the verdict is there to be read, and its own words come in after them.
    static var stages: AnyTransition {
        .asymmetric(insertion: AnyTransition(WordsTransition()).animation(Motion.arrive.delay(0.08)), removal: .opacity.animation(.easeOut(duration: 0.12).delay(0.14)))
    }

    static var afterStages: AnyTransition {
        .asymmetric(insertion: AnyTransition(WordsTransition(rise: 12)).animation(.easeOut(duration: 0.3).delay(0.22)), removal: .opacity.animation(Motion.giveWay))
    }

    /// A screen over another, whose own words have just gone.
    static var givesWay: AnyTransition {
        .asymmetric(insertion: .opacity.animation(Motion.takePlace), removal: .opacity.animation(Motion.giveWay))
    }
}

/// Dates the way people say them.
enum Ago {
    static func text(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ..<1: return "today"
        case 1: return "yesterday"
        default:
            let formatter = RelativeDateTimeFormatter()
            formatter.dateTimeStyle = .numeric
            formatter.unitsStyle = .full
            return formatter.localizedString(for: date, relativeTo: now)
        }
    }
}

extension SavedVehicle {
    /// What the next oil change is, only from what was logged.
    func oilLine(_ units: UnitConverter) -> String {
        oilSentence(units)
    }

    /// How far into the interval the car is, when that is known.
    var oilShare: Double? {
        guard let last = lastOilChangeMileage, let next = nextOilChangeMileage, let now = currentMileage, next > last else { return nil }
        return min(max((now - last) / (next - last), 0), 1)
    }
}

extension View {
    /// The one look, whatever the phone's appearance: nothing inside can come out black.
    func appDark() -> some View {
        graphite().tint(Palette.link)
    }

    /// Corners of the app's sheets and their color.
    func appSheet() -> some View {
        appDark()
            .presentationBackground(Palette.surface)
            .presentationCornerRadius(28)
            .presentationDragIndicator(.visible)
    }
}

extension String {
    /// The first letter large, for the start of a line.
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
