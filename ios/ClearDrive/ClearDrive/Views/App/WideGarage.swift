//
//  WideGarage.swift
//  ClearDrive
//
//  The garage with room: the same floor and light, the car in front on its own side of the hinge,
//  and every other car in sight, going back into the dark on both sides. Its words keep the other
//  side. Which car is in front, and how far it has been turned, stay with the garage screen, so a
//  container that changes size changes only where things stand.
//

import SwiftUI

/// Where a car stands in the deep room, by how many cars away from the front it is.
nonisolated struct DeepBay: Equatable, Sendable {
    let x: CGFloat
    let y: CGFloat
    let scale: CGFloat
    let light: Double
    let opacity: Double

    private static let xs: [CGFloat] = [0, 176, 284, 356, 404, 430]
    private static let ys: [CGFloat] = [0, -92, -126, -142, -150, -154]
    private static let scales: [CGFloat] = [1, 0.5, 0.35, 0.27, 0.21, 0.17]
    private static let lights: [CGFloat] = [1, 0.46, 0.34, 0.25, 0.18, 0.12]

    /// How many are in sight on each side.
    static let depth = 4

    /// `away` is negative on the left.
    init(away: Double) {
        let distance = min(abs(away), Double(Self.depth + 1)), side: CGFloat = away < 0 ? -1 : 1
        let from = min(Int(distance), Self.depth), t = CGFloat(distance - Double(from))
        func mix(_ values: [CGFloat]) -> CGFloat { values[from] + (values[from + 1] - values[from]) * t }
        // Two cars trading places go round each other, not through.
        x = side * (mix(Self.xs) + CGFloat(sin(.pi * min(distance, 1))) * 60)
        y = mix(Self.ys)
        scale = mix(Self.scales)
        light = Double(mix(Self.lights))
        opacity = min(1, Double(Self.depth) + 1 - distance)
    }
}

/// Where everything in the deep room is.
nonisolated struct WideGarageMeasure: Equatable {
    let plan: WidePlan
    let insets: EdgeInsets

    /// On the window, from its very top.
    var full: CGSize { CGSize(width: plan.size.width + insets.leading + insets.trailing, height: plan.size.height + insets.top + insets.bottom) }
    var ground: CGFloat { insets.top + (plan.kind == .stacked ? plan.primary.height - 22 : plan.size.height * (plan.isShort ? 0.76 : 0.7)) }
    /// The middle of the car in front.
    var middle: CGFloat { insets.leading + plan.primary.midX }
    var unit: CGFloat {
        let across = plan.kind == .stacked ? full.width / 560 : plan.primary.width / 396
        return max(0.5, min(across, (ground - insets.top - 92) / 250, 1.75))
    }
    /// Cars further back spread to fill the room there is.
    var spread: CGFloat { max(0.7, min(2, (full.width - middle - (plan.kind == .beside ? WidePlan.sideBar + 24 : 16)) / (444 * unit))) }
    /// The words start under the tires of the cars behind, and never in the gutter.
    var words: CGFloat { plan.kind == .stacked ? insets.top + plan.secondary.minY : min(ground - 58 * unit, insets.top + plan.size.height - 164) }
}

extension View {
    /// The garage screen's one line: in a wide container the deep room stands in for this one.
    func wideGarage(_ proxy: GeometryProxy, model: AppModel, cars: [CarSubject], pager: PagerPlace, page: Binding<String?>, light: Double,
                    rolling: (id: UUID, x: CGFloat)?, add: @escaping () -> Void, addPhoto: @escaping (SavedVehicle) -> Void,
                    open: @escaping (CarSubject) -> Void) -> some View {
        modifier(WideGarage(size: proxy.size, insets: proxy.safeAreaInsets, model: model, cars: cars, pager: pager, page: page, light: light,
                            rolling: rolling, add: add, addPhoto: addPhoto, open: open))
    }
}

private struct WideGarage: ViewModifier {
    let size: CGSize
    let insets: EdgeInsets
    let model: AppModel
    let cars: [CarSubject]
    let pager: PagerPlace
    @Binding var page: String?
    let light: Double
    let rolling: (id: UUID, x: CGFloat)?
    let add: () -> Void
    let addPhoto: (SavedVehicle) -> Void
    let open: (CarSubject) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.foldGap) private var fold

    func body(content: Content) -> some View {
        let plan = WidePlan(size: size, insets: insets, isLargeText: typeSize.isAccessibilitySize, foldGap: fold)
        if plan.isWide {
            WideGarageRoom(measure: WideGarageMeasure(plan: plan, insets: insets), model: model, cars: cars, pager: pager, page: $page, light: light,
                           rolling: rolling, add: add, addPhoto: addPhoto, open: open)
        } else {
            content
        }
    }
}

private struct WideGarageRoom: View {
    let measure: WideGarageMeasure
    let model: AppModel
    let cars: [CarSubject]
    let pager: PagerPlace
    @Binding var page: String?
    let light: Double
    let rolling: (id: UUID, x: CGFloat)?
    let add: () -> Void
    let addPhoto: (SavedVehicle) -> Void
    let open: (CarSubject) -> Void
    @EnvironmentObject private var store: VehicleStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private var plan: WidePlan { measure.plan }
    private var front: CarSubject? { cars.first { $0.id == page } ?? cars.first }

    var body: some View {
        ZStack(alignment: .topLeading) {
            WideRoom(measure: measure, cars: cars, pager: pager, pictures: model.pictures, light: light, rolling: rolling,
                     carried: model.isCarried(front) ? front?.id : nil, places: model.places)
                .offset(x: -measure.insets.leading, y: -measure.insets.top)
            turning
                .frame(width: plan.primary.width,
                       height: plan.kind == .stacked ? plan.primary.height - 60 : plan.size.height - 60)
                .offset(y: 60)
            photoControls
            words
            ScreenTitle(title: "Garage") { TextLink("Add", action: add).accessibilityIdentifier("garage.add") }
                .padding(.top, 6)
                .frame(width: plan.size.width)
        }
        .frame(width: plan.size.width, height: plan.size.height, alignment: .topLeading)
    }

    /// In the bay in front, when there is no photo of its car.
    private var photoControls: some View {
        let at = cars.firstIndex { $0.id == front?.id } ?? 0
        return ZStack {
            ForEach(Array(cars.enumerated()), id: \.element.id) { index, car in
                if abs(index - at) < 2, let saved = car.saved, !car.vehicle.isSampleCar, model.pictures.phase(car).isLettered {
                    AddPhotoHere(vehicle: car.vehicle) { addPhoto(saved) }
                        .modifier(InItsBay(pager: pager, index: index, width: plan.primary.width))
                }
            }
        }
        .position(x: measure.middle - measure.insets.leading, y: measure.ground - measure.insets.top - 14 * measure.unit)
        .frame(width: plan.size.width, height: plan.size.height)
    }

    // MARK: Turning

    private var turning: some View {
        GeometryReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(cars) { car in
                        Color.clear
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .contentShape(.rect)
                            .onTapGesture { place in tapped(car, at: place, in: proxy.size) }
                            .task(id: car.pictureKey) { await model.pictures.load(car) }
                    }
                }
                .scrollTargetLayout()
            }
            // A page is this wide whatever safe area the scroll view takes in beside it.
            .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
            .scrollPosition(id: $page)
            .scrollDisabled(cars.count < 2)
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: Double.self) { [wide = proxy.size.width] in ($0.contentOffset.x + $0.contentInsets.leading) / max(wide, 1) } action: { pager.fraction = $1 }
        }
        .task {
            // Nearly all of them are in sight.
            for car in cars { await model.pictures.load(car) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(front?.vehicle.displayName ?? "")
        .accessibilityValue(front.map { spoken($0) } ?? "")
        .accessibilityHint(cars.isEmpty ? "" : "Opens this car")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("garage.bay")
        .accessibilityHidden(true, isEnabled: cars.isEmpty)
        .accessibilityAction { if let front { open(front) } }
        .accessibilityAdjustableAction { turn($0 == .increment ? 1 : -1) }
    }

    private func spoken(_ car: CarSubject) -> String {
        let index = (cars.firstIndex { $0.id == car.id } ?? 0) + 1
        // What the words beside the car say.
        var parts = [car.scan?.safetyRating.title ?? "Not scanned yet"]
        if let scan = car.scan { parts.append(Ago.text(scan.timestamp)) }
        if car.scan?.isTestData == true { parts.append("Test data, not a real scan") }
        if cars.count > 1 { parts.append("car \(index) of \(cars.count)") }
        return parts.joined(separator: ", ")
    }

    private func turn(_ step: Int) {
        guard let index = cars.firstIndex(where: { $0.id == front?.id }), cars.indices.contains(index + step) else { return }
        withAnimation(Motion.calm(Motion.park, reduceMotion)) { page = cars[index + step].id }
    }

    /// The car in front opens. One behind comes forward.
    private func tapped(_ car: CarSubject, at place: CGPoint, in size: CGSize) {
        guard let index = cars.firstIndex(where: { $0.id == car.id }) else { return }
        // The turning area is where the car in front stands, so its middle is the car's.
        let middle = plan.kind == .stacked ? size.width / 2 : plan.primary.midX
        let aside = (place.x - middle) / measure.unit
        let behind = place.y + 60 + measure.insets.top < measure.ground - 100 * measure.unit
        if behind, aside > 118, cars.indices.contains(index + 1) { return turn(1) }
        if behind, aside < -118, cars.indices.contains(index - 1) { return turn(-1) }
        open(car)
    }

    // MARK: Words

    private var words: some View {
        // The largest words need more of their side, and none of the cars behind are under them.
        let top = typeSize.isAccessibilitySize ? HeroMetrics.bar + 20 : measure.words - measure.insets.top
        let isSplit = plan.kind == .stacked && cars.count > 1
        return HStack(alignment: .top, spacing: WidePlan.clear) {
            ScrollView {
                WideGarageWords(cars: cars, pager: pager) { car in
                    if let car { about(car) } else { empty }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .environment(\.readingWidth, (isSplit ? plan.half : plan.column) - Measure.margin * 2)
            .frame(width: isSplit ? plan.half : plan.column)
            // Under a level hinge there is room for every car's name too.
            if isSplit { list.frame(width: plan.half) }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .frame(width: plan.secondary.width, height: max(0, plan.size.height - top))
        .offset(x: plan.secondary.minX, y: top)
        .accessibilityElement(children: .contain)
    }

    /// Every car, by name. One pressed comes forward.
    private var list: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(cars) { car in
                    let isFront = car.id == front?.id
                    Hairline()
                    Button {
                        guard !isFront else { return open(car) }
                        withAnimation(Motion.calm(Motion.park, reduceMotion)) { page = car.id }
                    } label: {
                        HStack(spacing: 12) {
                            ZoneTick(rating: car.scan?.safetyRating)
                            Prose(car.vehicle.modelAndTrim, isFront ? .strong : .body).foregroundStyle(isFront ? Palette.ink : Palette.subtext)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .multilineTextAlignment(.leading)
                        .frame(minHeight: Measure.target + 4)
                        .contentShape(.rect)
                    }
                    .buttonStyle(PressStyle(feedback: nil))
                    .accessibilityLabel("\(car.vehicle.displayName), \(spoken(car))")
                    .accessibilityAddTraits(isFront ? .isSelected : [])
                    .accessibilityIdentifier("garage.list")
                }
            }
            .padding(.horizontal, Measure.margin)
        }
        .scrollBounceBehavior(.basedOnSize)
        .contentMargins(.bottom, TabCapsule.room, for: .scrollContent)
        .scrollIndicators(.hidden)
        .environment(\.readingWidth, plan.half - Measure.margin * 2)
    }

    private func about(_ car: CarSubject) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { open(car) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    GarageName(car.vehicle.modelAndTrim)
                    Prose(car.vehicle.yearAndMake, .label).foregroundStyle(Palette.subtext)
                    let line = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                                                            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 9))
                    line {
                        HStack(alignment: .firstTextBaseline, spacing: 9) {
                            ZoneTick(rating: car.scan?.safetyRating)
                            Prose(car.scan?.safetyRating.title ?? "Not scanned yet").foregroundStyle(Palette.ink)
                        }
                        if let scan = car.scan { Prose(Ago.text(scan.timestamp), .label).foregroundStyle(Palette.subtext) }
                    }
                    .padding(.top, 8)
                    if car.scan?.isTestData == true { Prose("Test data, not a real scan", .label).foregroundStyle(Palette.zoneCaution) }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle(feedback: nil))
            .accessibilityHidden(true)
            if cars.count > 1 { home(car) }
        }
        .padding(.horizontal, Measure.margin)
    }

    @ViewBuilder
    private func home(_ car: CarSubject) -> some View {
        if car.id == model.current(in: store.garage).map({ $0.id.uuidString }) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "house.fill").font(.footnote).foregroundStyle(Palette.link).accessibilityHidden(true)
                Prose("On Home", .labelStrong).foregroundStyle(Palette.ink)
            }
            .frame(minHeight: Measure.target, alignment: .leading)
        } else {
            Button { withAnimation(Motion.fade) { model.choose(car.saved?.id) } } label: {
                Prose("Show on Home", .label)
                    .foregroundStyle(Palette.link)
                    .frame(minHeight: Measure.target, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityIdentifier("garage.home")
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            Prose("Your garage is empty", .verdict).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            Prose("Add a car, or scan one and add it from its results.").foregroundStyle(Palette.subtext)
            Button("Add a car", action: add)
                .buttonStyle(MainButtonStyle())
                .accessibilityIdentifier("garage.addFirst")
                .padding(.top, 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Measure.margin)
    }
}

/// The words of the car nearest the front. They leave and come with the finger.
private struct WideGarageWords<Words: View>: View {
    let cars: [CarSubject]
    let pager: PagerPlace
    @ViewBuilder let words: (CarSubject?) -> Words
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if cars.isEmpty {
            words(nil)
        } else {
            let fraction = min(max(pager.fraction, 0), Double(cars.count - 1))
            let index = Int(fraction.rounded()), away = Double(index) - fraction
            words(cars[min(index, cars.count - 1)])
                // Half way a name is still there, and it is the next one's after that.
                .opacity(max(0, 1 - abs(away) * 1.2))
                .offset(x: reduceMotion ? 0 : away * 40)
        }
    }
}

// MARK: - The room

private struct WideRoom: View {
    let measure: WideGarageMeasure
    let cars: [CarSubject]
    let pager: PagerPlace
    let pictures: CarPictures
    let light: Double
    let rolling: (id: UUID, x: CGFloat)?
    let carried: String?
    let places: CarPlaces

    var body: some View {
        let unit = measure.unit
        ZStack(alignment: .top) {
            Palette.garageDeep
            GarageRoomBack(pager: pager, signs: cars.map { pictures.phase($0).isLettered }, tire: measure.ground, center: measure.middle, unit: measure.unit, light: light)
            ZStack(alignment: .bottom) {
                ForEach(Array(cars.enumerated()), id: \.element.id) { index, car in
                    DeepCar(index: index, car: car, phase: pictures.phase(car), pager: pager, unit: unit, spread: measure.spread, light: light,
                            drawings: pictures.stage(car), isHere: carried != car.id,
                            roll: rolling?.id.uuidString == car.id ? rolling!.x * unit : 0)
                        .opacity(carried == car.id ? 0 : 1)
                        .animation(nil, value: carried)
                }
                Color.clear
                    .frame(width: GarageMeasure.carWidth * unit, height: 2)
                    .carPlace(.garage, places)
            }
            .frame(width: 0, height: max(0, measure.ground), alignment: .bottom)
            .offset(x: measure.middle - measure.full.width / 2)
        }
        .frame(width: measure.full.width, height: measure.full.height)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct DeepCar: View {
    let index: Int
    let car: CarSubject
    let phase: VehiclePhoto.Phase
    let pager: PagerPlace
    let unit: CGFloat
    let spread: CGFloat
    let light: Double
    let drawings: StageDrawings?
    let isHere: Bool
    let roll: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Reduce Motion: the cars fade from one to the next where they stand.
        let away = Double(index) - (reduceMotion ? pager.fraction.rounded() : pager.fraction)
        if abs(away) < Double(DeepBay.depth) + 1 {
            let place = DeepBay(away: away)
            let dip = reduceMotion ? 1 : 0.35 + 0.65 * BayPlace.dip(max(0, pager.fraction))
            RoomCar(subject: car, phase: phase, width: GarageMeasure.carWidth * unit, drawings: drawings, near: min(abs(away), 1), isHere: isHere)
                .colorMultiply(Color(white: place.light * (0.04 + 0.96 * light) * dip))
                .scaleEffect(place.scale, anchor: .bottom)
                .offset(x: place.x * unit * (1 + (spread - 1) * min(1, abs(away))) + roll, y: place.y * unit)
                // The largest words take the room the cars behind would be seen in, and a sign is only seen in front.
                .opacity(typeSize.isAccessibilitySize ? max(0, 1 - 2 * abs(away)) : phase.isLettered ? max(0, 1 - 1.5 * abs(away)) : place.opacity)
                .animation(reduceMotion ? Motion.fade : nil, value: away)
                .zIndex(place.scale > 0.75 ? 10 : 9 - abs(away))
        }
    }
}
