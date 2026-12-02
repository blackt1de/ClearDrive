//
//  Hero.swift
//  ClearDrive
//
//  The car under its scale, in front of a studio wall. Scrolling keeps the car as large as the
//  room above the verdict allows, down to the bar at the top, where it stays with the verdict.
//  Every moving layer lives in the scrolling content and works out its place from its own
//  frame, in the same pass that scrolls the page, so nothing lags behind it. The moves are
//  continuous functions of the scroll, so a finger can stop or turn them anywhere, and they
//  end below the status bar.
//

import SwiftUI

nonisolated enum ResultSpace {
    /// The screen, from the bottom of the status bar.
    static let page = "results.page"
    /// The scrolling content.
    static let content = "results.content"
}

/// Where everything in the hero sits for a given screen.
nonisolated struct HeroMetrics: Equatable, Sendable {
    /// Width of the column.
    let width: CGFloat
    let unit: CGFloat
    let reduceMotion: Bool
    let isLargeText: Bool
    let isLettered: Bool
    /// Room added under the scale for a tall car, so it does not cover it. In hero units.
    let extra: CGFloat
    /// The hero's top on the page at rest: the height of the car's name above it.
    let rest: CGFloat
    /// Lettered, and the make has no mark: only the scale goes to the bar.
    let isBare: Bool
    /// Beside its words or above them, where it stays: the height of its side, and how much of
    /// that the words under it need. The hero then travels nowhere.
    let pane: CGFloat?
    let reserve: CGFloat

    static let bar: CGFloat = 54
    static let miniCar: CGFloat = 62
    static let miniGap: CGFloat = 12
    static let slotWidth: CGFloat = 380
    /// A car this tall or lower stands under the scale as it is.
    static let lowSlot: CGFloat = 182
    static let mostExtra: CGFloat = 44
    static let slotHeight: CGFloat = lowSlot + mostExtra
    static let baseline: CGFloat = 279
    /// Where the bottom of the car stands in the bar.
    static let barBaseline: CGFloat = 45
    /// The top of the scale's labels in the hero, and the room kept over them at the top of
    /// the page. The hero is whole until its labels reach that line.
    static let crown: CGFloat = 30
    static let headroom: CGFloat = 14
    static let wordsGap: CGFloat = 4

    /// `height` is the screen's, below the status bar.
    init(width: CGFloat, height: CGFloat, isLargeText: Bool, reduceMotion: Bool, isLettered: Bool, isBare: Bool = false,
         extra: CGFloat = 0, rest: CGFloat, pane: CGFloat? = nil, reserve: CGFloat = 112) {
        self.width = width
        self.pane = pane
        self.reserve = reserve
        self.isLargeText = isLargeText
        self.reduceMotion = reduceMotion
        self.isLettered = isLettered
        self.rest = rest
        self.isBare = isLettered && isBare
        // Lettering is lower than a car, and with large text the room is needed more.
        let more = isLettered ? (isLargeText ? -70 : -40) : extra
        self.extra = more
        let share: CGFloat = isLargeText ? 0.74 : 1
        if let pane {
            unit = max(0.42, min(width / ScaleMeasure.width, (pane - rest - reserve) / (ScaleMeasure.height + more), 1.8)) * share
        } else {
            unit = max(0.42, min(width / ScaleMeasure.width, height * 0.5 / ScaleMeasure.height, 1.35)) * share
        }
    }

    /// It stands still while the words scroll beside it or under it.
    var isPinned: Bool { pane != nil }

    /// How far down its side the car's name is, so the car stands in the middle of it.
    var paneTop: CGFloat { pane.map { max(0, ($0 - rest - height - reserve) * 0.45) } ?? 0 }

    var height: CGFloat { (ScaleMeasure.height + extra) * unit }
    var baseline: CGFloat { (Self.baseline + extra) * unit }
    var slot: CGSize { CGSize(width: Self.slotWidth * unit, height: Self.slotHeight * unit) }
    var smallest: CGFloat { Self.miniCar / slot.width }
    var anchor: UnitPoint { UnitPoint(x: 0.5, y: baseline / height) }

    /// What a car of this shape needs at full width.
    static func extra(for photo: VehiclePhoto?) -> CGFloat {
        guard let photo else { return 0 }
        let tall = photo.image.size.height * photo.car.height, wide = photo.image.size.width * photo.car.width
        guard wide > 0 else { return 0 }
        return min(mostExtra, max(0, slotWidth * tall / wide - lowSlot))
    }

    /// The verdict travels into the bar itself unless it is too large to, or moving is off.
    var titleTravels: Bool { !reduceMotion && !isLargeText && !isPinned }

    /// Where the verdict's top is when it starts for the bar. The car is small by then.
    static let titleLeaves: CGFloat = 106
    /// Where it has gone beside the small car, and where it has shrunk.
    static let titleBeside: CGFloat = 66
    static let titleSmall: CGFloat = 20
    static let bareTitleTop: CGFloat = 8

    /// How far the page scrolls before the verdict starts for the bar.
    var distance: CGFloat { max(60, rest + height + Self.wordsGap - Self.titleLeaves) }

    /// Where the bottom of the car stands in the bar. With nothing under it, the scale sits
    /// in the middle of the bar instead of at its top.
    var barLine: CGFloat { Self.barBaseline + (isBare ? 11 : 0) }

    /// The ground line's place on the page: it goes up with the page and stops in the bar.
    func ground(_ scrolled: CGFloat) -> CGFloat { max(rest + baseline - scrolled, barLine) }

    /// The lowest the ground line can be with the whole hero still under the top of the page.
    var wholeLine: CGFloat { max(barLine + 1, baseline - Self.crown * unit + Self.headroom) }

    /// 0 while the hero is whole, 1 in the bar. In between the hero is as large as the room
    /// between the top of the page and the verdict, so the car is there for the whole scroll.
    func progress(_ scrolled: CGFloat) -> CGFloat {
        1 - Motion.clamp((ground(scrolled) - barLine) / (wholeLine - barLine))
    }

    struct Place: Equatable, Sendable {
        var scale: CGFloat
        var offset: CGSize
    }

    /// Where the car is drawn. `lag` holds a far layer back a little on the way.
    func place(_ scrolled: CGFloat, lag: CGFloat = 0) -> Place {
        guard !reduceMotion, !isPinned || scrolled < 0 else { return Place(scale: 1, offset: .zero) }
        if scrolled < 0 {
            // Pulled down: the car comes a little closer, and what is behind it less so.
            return Place(scale: 1 + min(-scrolled, 200) / (lag > 0 ? 2800 : 1400), offset: .zero)
        }
        let p = progress(scrolled)
        let scale = Motion.mix(1, smallest, p)
        // It stays in the middle while it is large and goes to the margin as it becomes the bar's.
        let aside = Measure.margin + slot.width * scale / 2
        // Over the second half of the way, so no edge of it moves much faster than the page.
        let center = Motion.mix(width / 2, aside, Motion.smooth(Motion.ramp(p, 0.5, 1)))
        // It stands above the verdict all the way and stops in the bar.
        return Place(scale: scale,
                     offset: CGSize(width: center - width / 2,
                                    height: ground(scrolled) - (rest + baseline - scrolled)
                                        + lag * unit * CGFloat(sin(Double(p) * .pi))))
    }

    /// The verdict's title, `size` points high as set, with its top at `top` on the page. It
    /// moves with the page until it is in the bar, stepping aside for the car on the way.
    func title(top: CGFloat, size: CGFloat) -> Place {
        guard titleTravels else { return Place(scale: 1, offset: .zero) }
        let scale = Motion.mix(1, 17 / size, Motion.smooth(Motion.ramp(top, Self.titleLeaves + 14, Self.titleSmall)))
        let aside = Motion.smooth(Motion.ramp(top, Self.titleLeaves, Self.titleBeside))
        // With no car and no mark the car's name is set under the verdict, so it sits higher.
        let barTop = isBare ? Self.bareTitleTop : Self.bar / 2 - 17 * 1.2 / 2
        return Place(scale: scale, offset: CGSize(width: (Self.miniCar + Self.miniGap) * aside, height: max(0, barTop - top)))
    }

    /// How far the bar has formed.
    func barFormed(_ scrolled: CGFloat) -> CGFloat { isPinned ? 0 : Motion.ramp(scrolled, distance + 74, distance + 100) }

    /// The bar's hairline. Where the hero does not travel it scrolls under the top of the
    /// page, so the line is there as soon as anything does.
    func barRuled(_ scrolled: CGFloat) -> CGFloat {
        titleTravels || isPinned ? barFormed(scrolled) : max(barFormed(scrolled), Motion.ramp(scrolled, 0, 24))
    }

    func shown(_ scrolled: CGFloat, _ fade: ClosedRange<CGFloat>?, _ appear: ClosedRange<CGFloat>?) -> CGFloat {
        let p = reduceMotion || isPinned ? 0 : progress(scrolled)
        return (fade.map { 1 - Motion.ramp(p, $0.lowerBound, $0.upperBound) } ?? 1)
            * (appear.map { Motion.ramp(p, $0.lowerBound, $0.upperBound) } ?? 1)
    }

    /// How much of the studio wall is left: it goes as the hero becomes the bar.
    func wallShown(_ scrolled: CGFloat) -> CGFloat {
        guard !isPinned else { return 1 }
        let travel = rest + baseline - barLine
        return 1 - Motion.ramp(scrolled, travel * 0.5, travel)
    }

    /// Where the wall starts to fade into the page, and where it is gone: from behind the
    /// car's roof to just under its tires. On the page, at rest.
    var wallFade: ClosedRange<CGFloat> { (paneTop + rest + baseline - 147 * unit)...(paneTop + rest + baseline + 33 * unit) }
}

nonisolated extension HeroMetrics {
    /// Scrolled as far as the verdict is on its way into the bar. Where it does not travel,
    /// only as far as the bar's own words are fading in over it.
    var turning: ClosedRange<CGFloat> { isPinned ? -2...(-1) : (distance + (titleTravels ? -6 : 60))...(distance + 100) }

    /// Where a scroll that would end at `target` ends: never with the verdict half way.
    func resting(_ target: CGFloat, longest: CGFloat) -> CGFloat {
        guard longest >= turning.upperBound, turning.contains(target) else { return target }
        return target < (turning.lowerBound + turning.upperBound) / 2 ? turning.lowerBound : turning.upperBound
    }
}

/// Keeps a report from ending where the verdict is half way into the bar: one that would is
/// given the room to finish the move.
nonisolated struct EndsClear: Layout {
    /// Height of the screen the report scrolls in.
    let screen: CGFloat
    let turning: ClosedRange<CGFloat>

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let report = subviews.first?.sizeThatFits(proposal) else { return .zero }
        let longest = report.height - screen
        guard longest > turning.lowerBound - 24, longest < turning.upperBound else { return report }
        return CGSize(width: report.width, height: screen + turning.upperBound + 4)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// Lets a scroll settle clear of the moment the verdict changes places.
nonisolated struct HeroRest: ScrollTargetBehavior {
    let metrics: HeroMetrics

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let longest = context.contentSize.height - context.containerSize.height
        target.rect.origin.y = metrics.resting(target.rect.minY, longest: longest)
    }
}

extension GeometryProxy {
    /// How far the page has scrolled. The same from any view in it, however that view is drawn.
    nonisolated var scrolled: CGFloat {
        frame(in: .named(ResultSpace.content)).minY - frame(in: .named(ResultSpace.page)).minY
    }
}

extension View {
    /// Moves a hero layer with the page. `fade` is the stretch of the way over which it leaves,
    /// `appear` over which it arrives.
    func travels(_ metrics: HeroMetrics, lag: CGFloat = 0, fade: ClosedRange<CGFloat>? = nil, appear: ClosedRange<CGFloat>? = nil) -> some View {
        visualEffect { content, proxy in
            let place = metrics.place(proxy.scrolled, lag: lag)
            return content
                .scaleEffect(place.scale, anchor: metrics.anchor)
                .offset(place.offset)
                .opacity(metrics.shown(proxy.scrolled, fade, appear))
        }
    }

    /// Opacity along the way, for a layer inside one that already moves.
    func travelFade(_ metrics: HeroMetrics, fade: ClosedRange<CGFloat>? = nil, appear: ClosedRange<CGFloat>? = nil) -> some View {
        visualEffect { content, proxy in content.opacity(metrics.shown(proxy.scrolled, fade, appear)) }
    }
}

// MARK: - The hero

extension EnvironmentValues {
    /// This car is being carried to its place here, so it is not yet drawn in it.
    @Entry var carIsElsewhere = false
}

struct Hero: View {
    let result: ScanResult
    let metrics: HeroMetrics
    let photo: VehiclePhoto.Phase
    let clock: ArrivalClock
    /// The car's own clock: a photo that loads late settles in when it comes.
    let carClock: Double
    let tilt: TiltSource
    /// A new photo on its way from the review screen.
    let carried: Carried?
    let isAtTop: Bool
    let addPhoto: (() -> Void)?
    @State private var drawings: StageDrawings?
    @Environment(\.carIsElsewhere) private var carIsElsewhere

    var body: some View {
        ZStack {
            Group {
                far(ScaleLabels(rating: result.safetyRating, unit: metrics.unit, clock: clock))
                    .travels(metrics, lag: 16, fade: 0.04...0.3)
                far(ScaleView(rating: result.safetyRating, unit: metrics.unit, clock: clock))
                    .travels(metrics, lag: 16, fade: 0.82...0.98)
                far(MiniScale(rating: result.safetyRating, unit: metrics.unit))
                    .travels(metrics, lag: 16, appear: 0.74...0.96)
            }
            .opacity(carried?.hidesRest == true ? 0 : 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            switch photo {
            case .loading:
                EmptyView()
            case .photo(let photo):
                CarLayers(photo: photo, metrics: metrics, clock: carClock, skip: clock.skip, tilt: tilt, carried: carried,
                          drawings: drawings ?? StageDrawings.known(photo))
                    .opacity(carIsElsewhere ? 0 : 1)
                    .animation(nil, value: carIsElsewhere)
                    .task(id: ObjectIdentifier(photo.image)) {
                        // As the Car screen already has it, or made here.
                        guard StageDrawings.known(photo) == nil else { return }
                        let made = await StageDrawings.made(of: photo)
                        withAnimation(Motion.fade) { drawings = made }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            case .lettered:
                Lettering(vehicle: result.vehicle, metrics: metrics, clock: clock, isAtTop: isAtTop, addPhoto: addPhoto)
            }
        }
        .frame(width: metrics.width, height: metrics.height)
    }

    /// Behind the car, in the hero's own frame, sliding against the turn.
    private func far(_ scale: some View) -> some View {
        scale
            .frame(width: metrics.width, height: metrics.height, alignment: .top)
            .modifier(Slid(source: tilt))
    }
}

struct AddPhotoLink: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Prose("Add a photo of your car", .label)
                .foregroundStyle(Palette.link)
                .frame(minHeight: Measure.target)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
    }
}

/// A new photo being carried from the review screen to its place.
struct Carried: Equatable {
    /// Where the picture was on the review screen, on this screen.
    var from: CGRect
    /// The picture's own place in the hero, on this screen.
    var to: CGRect
    var isHere = false
    /// Everything else waits until the car is nearly there.
    var hidesRest = true

    var scale: CGFloat { isHere ? 1 : from.width / max(to.width, 1) }
    var offset: CGSize { isHere ? .zero : CGSize(width: from.midX - to.midX, height: from.midY - to.midY) }
}

/// The car's drawings, one behind another: shadow, out of focus, sharp, and small for the bar.
private struct CarLayers: View, Animatable {
    let photo: VehiclePhoto
    let metrics: HeroMetrics
    var clock: Double
    var skip: Double
    let tilt: TiltSource
    let carried: Carried?
    var drawings: StageDrawings?

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(clock, skip) }
        set { clock = newValue.first; skip = newValue.second }
    }

    var body: some View {
        let raw = Motion.car.at(clock)
        let t = Motion.easeOut(raw) + (1 - Motion.easeOut(raw)) * skip
        let sharp = min(1, t * 1.25)
        let frame = VehiclePhoto.frame(imageSize: photo.image.size, car: photo.car, slot: metrics.slot)
        ZStack {
            // The largest words stand where it would be.
            if let drawings, !metrics.isLargeText {
                stood(PhotoLayer(image: drawings.reflection, frame: drawings.frame(in: frame), slot: metrics.slot))
                    .modifier(Shear(tilt: tilt, points: 3))
                    .opacity(t * LuxStrength.reflection * (photo.hasOwnShadow ? 0.55 : 1))
                    .opacity(carried?.hidesRest == true ? 0 : 1)
                    // It stays on the floor, which goes up with the page.
                    .travelFade(metrics, fade: 0.02...0.22)
                    .transition(.opacity)
            }
            if let shadow = photo.shadow {
                stood(PhotoLayer(image: shadow, frame: VehiclePhoto.padded(frame), slot: metrics.slot))
                    // Wide and faint from afar, tight under the tires at rest.
                    .scaleEffect(x: 1 + 0.12 * (1 - t), y: 1 + 0.6 * (1 - t), anchor: metrics.anchor)
                    .opacity(t * t)
                    .opacity(carried?.hidesRest == true ? 0 : 1)
                    .travels(metrics, fade: 0.55...1)
            }
            ZStack {
                if let soft = photo.soft, t < 1 {
                    stood(PhotoLayer(image: soft, frame: VehiclePhoto.padded(frame), slot: metrics.slot))
                        .opacity(min(1, raw * 5) * (1 - sharp * sharp))
                }
                stood(PhotoLayer(image: photo.image, frame: frame, slot: metrics.slot))
                    .opacity(sharp)
                    .travelFade(metrics, fade: 0.88...0.96)
                stood(PhotoLayer(image: photo.small, frame: frame, slot: metrics.slot))
                    .travelFade(metrics, appear: 0.74...0.88)
            }
            .scaleEffect(0.90 + 0.10 * t, anchor: metrics.anchor)
            .offset(y: -9 * (1 - t))
            .modifier(Tilted(source: tilt, anchor: metrics.anchor))
            .scaleEffect(carried?.scale ?? 1)
            .offset(carried?.offset ?? .zero)
            .travels(metrics)
        }
    }

    private func stood(_ layer: PhotoLayer) -> some View {
        layer
            .offset(y: metrics.baseline - metrics.slot.height / 2 - metrics.height / 2)
            .frame(width: metrics.width, height: metrics.height)
    }
}

/// With no photo: the mark, the model and the year where the car would stand.
private struct Lettering: View {
    let vehicle: VehicleInfo
    let metrics: HeroMetrics
    let clock: ArrivalClock
    let isAtTop: Bool
    let addPhoto: (() -> Void)?

    private let markTop: CGFloat = 88
    private let markHeight: CGFloat = 64

    var body: some View {
        let unit = metrics.unit
        let hasMark = Brand.mark(for: vehicle.make) != nil
        ZStack(alignment: .top) {
            Color.clear.allowsHitTesting(false)
            if !metrics.isLargeText {
                VStack(spacing: 0) {
                    Text(vehicle.modelAndTrim)
                        .font(.system(size: (hasMark ? 30 : 38) * unit, weight: .semibold))
                        .tracking((hasMark ? -0.6 : -0.9) * unit)
                        .lineLimit(2)
                        .minimumScaleFactor(0.45)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Palette.ink)
                        .frame(maxWidth: 280 * unit)
                        .accessibilityHidden(true)
                    Text(vehicle.yearAndMake)
                        .font(.system(size: 15 * unit))
                        .foregroundStyle(Palette.onWall)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: 300 * unit)
                        .padding(.top, 5 * unit)
                        .accessibilityHidden(true)
                    if vehicle.isSampleCar { SampleBay(unit: unit).padding(.top, 2 * unit) }
                    if let addPhoto {
                        AddPhotoLink(action: addPhoto).allowsHitTesting(isAtTop).accessibilityHidden(true, isEnabled: !isAtTop)
                    }
                }
                .padding(.top, (hasMark ? markTop + markHeight + 4 : 118) * unit)
                .frame(height: metrics.height, alignment: .top)
                .travels(metrics, fade: 0.04...0.26)
            }
            BrandMark(make: vehicle.make, size: HeroMetrics.markSize * unit)
                .scaleEffect(metrics.isLargeText ? 1.1 : 1)
                .frame(height: markHeight * unit)
                .padding(.top, (metrics.isLargeText ? 108 : markTop) * unit)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
                .visualEffect { [metrics] content, proxy in
                    let place = metrics.markPlace(proxy.scrolled)
                    return content
                        .scaleEffect(place.scale, anchor: UnitPoint(x: 0.5, y: metrics.markCenter / metrics.height))
                        .offset(place.offset)
                }
        }
        .frame(width: metrics.width, height: metrics.height)
        .arrives(clock, Motion.car, rise: 8)
    }
}

nonisolated extension HeroMetrics {
    /// The mark is the thing lit under the scale when there is no photo.
    static let markSize: CGFloat = 76

    var markCenter: CGFloat { (isLargeText ? 140 : 120) * unit }

    /// The mark goes to the bar too, but stays large enough to read under the small scale.
    func markPlace(_ scrolled: CGFloat) -> Place {
        let hero = place(scrolled)
        guard !reduceMotion, scrolled > 0, !isPinned else { return hero }
        let under = Motion.smooth(Motion.ramp(progress(scrolled), 0.2, 0.85))
        let natural = rest - scrolled + markCenter
        // Where the car would stand, and the mark's place above it: with the scale at first,
        // then close under it.
        let ground = ground(scrolled)
        let above = Motion.mix((baseline - markCenter) * hero.scale, 12, under)
        let small = min(1, 24 / (Self.markSize * 0.92 * unit * (isLargeText ? 1.1 : 1)))
        return Place(scale: max(hero.scale, small),
                     offset: CGSize(width: hero.offset.width, height: ground - above - natural))
    }
}

/// Under Reduce Motion the hero scrolls away instead of becoming the bar's. It is gone before
/// the bar would cut across the car.
struct LeavesForBar: ViewModifier {
    let metrics: HeroMetrics

    func body(content: Content) -> some View {
        content.visualEffect { [metrics] content, proxy in
            let travel = metrics.rest + metrics.baseline - metrics.barLine
            return content.opacity(metrics.reduceMotion && !metrics.isPinned ? 1 - Motion.ramp(proxy.scrolled, travel * 0.2, travel * 0.55) : 1)
        }
    }
}

// MARK: - The car's name

/// Mark, model and year at the top. Leaves as the page scrolls, without reaching the status bar.
struct CarHeader: View {
    let vehicle: VehicleInfo
    let showsMark: Bool
    /// The name is lettered where the car would stand, so only Done is up here.
    let isEmpty: Bool
    /// It stays with its car, and no button is up here with it.
    var isPinned = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.readingWidth) private var readingWidth

    /// Room for Done.
    private var trailing: CGFloat { isPinned ? Measure.margin : typeSize.isAccessibilitySize ? 118 : 76 }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if showsMark, !typeSize.isAccessibilitySize {
                BrandMark(make: vehicle.make).frame(minWidth: 30)
            }
            VStack(alignment: .leading, spacing: 1) {
                Prose(vehicle.modelAndTrim, .name).foregroundStyle(Palette.ink)
                Prose(vehicle.yearAndMake, .label).foregroundStyle(Palette.subtext)
            }
        }
        .opacity(isEmpty ? 0 : 1)
        .frame(height: isEmpty ? 32 : nil, alignment: .top)
        .environment(\.readingWidth, max(0, readingWidth - trailing))
        .padding(.leading, Measure.margin)
        .padding(.trailing, trailing)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, minHeight: isEmpty ? 40 : 56, alignment: .topLeading)
        .accessibilityHidden(true)   // the verdict element says which car this is
        .visualEffect { [isPinned] content, proxy in
            let scrolled = isPinned ? 0 : max(0, proxy.scrolled)
            return content
                .offset(y: scrolled * 0.88)
                .opacity(1 - Motion.ramp(scrolled, 4, 56))
        }
    }
}

// MARK: - The wall and the bar

/// The room behind the hero, its floor going on into the page. It is held to the page, not the
/// scroll, and goes as the hero becomes the bar. It is the same room the Car screen has.
struct ReportWall: View {
    let metrics: HeroMetrics
    let size: CGSize
    /// How far above the page it starts.
    let lift: CGFloat
    /// The middle of the car's side, aside of the middle of this.
    var lean: CGFloat = 0
    /// It holds itself still as the page scrolls.
    var isHeld = true
    var tilt: TiltSource?

    var body: some View {
        RoomPictures(plates: metrics.isLettered ? .empty : .room, light: metrics.isLettered ? .sign : .home,
                     tire: lift + metrics.paneTop + metrics.rest + metrics.baseline, width: size.width, middle: lean, unit: metrics.unit, tilt: tilt)
            .frame(height: size.height + lift, alignment: .top)
            .background(Palette.page)
            .clipped()
            .frame(width: size.width, height: size.height + lift)
            .offset(y: -lift)
            .frame(height: 0, alignment: .top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .visualEffect { [metrics, isHeld] content, proxy in
                content
                    .offset(y: isHeld ? -proxy.frame(in: .named(ResultSpace.page)).minY : 0)
                    .opacity(metrics.wallShown(proxy.scrolled))
            }
    }
}

/// The top of the page. What scrolls goes under it; the hero and the verdict travel over it.
/// It is the wall's color while the wall is there, so no edge shows, and a deeper surface
/// with a hairline once the bar has formed. Under Reduce Motion, and at accessibility sizes,
/// the bar's words fade in here instead of traveling.
struct HeroBar: View {
    let result: ScanResult
    let metrics: HeroMetrics
    let photo: VehiclePhoto.Phase

    /// Over the status bar.
    private static let above: CGFloat = 130

    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .top) {
                Palette.page
                    .frame(height: HeroMetrics.bar + 400)
                    .padding(.horizontal, -600)
                    .offset(y: -400)
                // The same piece of the same room.
                GeometryReader { proxy in
                    RoomPictures(plates: metrics.isLettered ? .empty : .room, light: metrics.isLettered ? .sign : .home,
                                 tire: Self.above + metrics.paneTop + metrics.rest + metrics.baseline, width: proxy.size.width, unit: metrics.unit)
                }
                    .frame(height: HeroMetrics.bar + Self.above, alignment: .top)
                    .clipped()
                    .padding(.horizontal, metrics.isPinned ? -600 : metrics.width < 500 ? 0 : -300)
                    .offset(y: -Self.above)
                    .visualEffect { [metrics] content, proxy in content.opacity(metrics.wallShown(proxy.scrolled)) }
                Palette.surface
                    .frame(height: HeroMetrics.bar + 400)
                    .padding(.horizontal, -600)
                    .offset(y: -400)
                    .modifier(Forms(metrics: metrics))
            }
            .frame(height: HeroMetrics.bar, alignment: .top)
            Hairline()
                .padding(.horizontal, -600)
                .offset(y: HeroMetrics.bar)
                .visualEffect { [metrics] content, proxy in content.opacity(metrics.barRuled(proxy.scrolled)) }
            if metrics.isBare, metrics.titleTravels {
                carName
                    .padding(.leading, Measure.margin + HeroMetrics.miniCar + HeroMetrics.miniGap)
                    .padding(.trailing, 76)
                    .padding(.top, HeroMetrics.bareTitleTop + 21)
                    .modifier(Forms(metrics: metrics))
            }
            if !metrics.titleTravels {
                HStack(spacing: HeroMetrics.miniGap) {
                    if metrics.reduceMotion {
                        SmallHero(rating: result.safetyRating, photo: photo, make: result.vehicle.make, width: HeroMetrics.miniCar)
                            .frame(width: HeroMetrics.miniCar, height: HeroMetrics.barBaseline, alignment: .bottom)
                    } else {
                        Color.clear.frame(width: HeroMetrics.miniCar, height: 1)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(result.safetyRating.title)
                            .font(.body.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                            .foregroundStyle(Palette.ink)
                        if metrics.isBare { carName }
                    }
                }
                .padding(.leading, Measure.margin)
                .padding(.trailing, 118)
                .frame(height: HeroMetrics.bar)
                .modifier(Forms(metrics: metrics))
            }
        }
        .frame(height: 0, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .visualEffect { content, proxy in
            content.offset(y: -proxy.frame(in: .named(ResultSpace.page)).minY)
        }
    }

    /// Which car this is, for a bar that has neither its picture nor its maker's mark.
    private var carName: some View {
        Text(result.vehicle.displayName)
            .font(.caption)
            .lineLimit(1)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .foregroundStyle(Palette.subtext)
    }

    private struct Forms: ViewModifier {
        let metrics: HeroMetrics

        func body(content: Content) -> some View {
            content.visualEffect { [metrics] content, proxy in content.opacity(metrics.barFormed(proxy.scrolled)) }
        }
    }
}
