//
//  GarageScreen.swift
//  ClearDrive
//
//  The garage: one room, its light on the car in front, the next ones dark behind it. Turning from
//  one to another trades their places in depth, under the finger. A car with no photo is its maker's
//  sign on the wall.
//

import SwiftUI

/// Where a car stands, by how many cars away from the front it is. For a floor 402 points wide.
nonisolated struct BayPlace: Equatable, Sendable {
    let x: CGFloat
    let y: CGFloat
    let scale: CGFloat
    /// 1 in front, under the light.
    let light: Double
    let opacity: Double

    /// `away` is negative on the left.
    init(away: Double) {
        let distance = abs(away), side: CGFloat = away < 0 ? -1 : 1
        let near = CGFloat(min(distance, 1)), far = CGFloat(min(max(distance - 1, 0), 1))
        x = side * (near * 102 + sin(.pi * near) * 82 + far * 66)
        y = -near * 92 - far * 20
        scale = 1 - 0.47 * near - 0.17 * far
        light = (1 - 0.68 * Double(near)) * (1 - 0.5 * Double(far))
        opacity = 1 - Double(far)
    }

    var isInFront: Bool { scale > 0.765 }

    /// How far the cars are in shade while two of them trade places.
    static func dip(_ fraction: Double) -> Double { 1 - 0.75 * sin(.pi * abs(fraction - fraction.rounded(.down))) }
    /// And how far the light draws in.
    static func draw(_ fraction: Double) -> Double { 0.6 + 0.4 * dip(fraction) }
}

/// Where everything in the room is for a screen this size.
nonisolated struct GarageMeasure: Equatable {
    let width: CGFloat
    let unit: CGFloat
    let vertical: CGFloat
    /// Large words need the room more than the floor does.
    let isLargeText: Bool
    /// With no car the floor is nearer the middle and its words come up.
    var isEmpty = false

    init(size: CGSize, isLargeText: Bool = false, isEmpty: Bool = false) {
        self.isLargeText = isLargeText
        self.isEmpty = isEmpty
        width = size.width
        vertical = max(0.66, size.height / 874)
        unit = min(size.width / 402, vertical * 1.05, 1.7) * (isLargeText ? 0.76 : 1)
    }

    var ground: CGFloat { (isLargeText ? 342 : isEmpty ? 366 : 418) * vertical }
    var words: CGFloat { ground + (isLargeText ? 26 : 56) * min(vertical, unit) }
    static let carWidth: CGFloat = 378
}

struct GarageScreen: View {
    let model: AppModel
    let deck: CarDeck

    @EnvironmentObject private var store: VehicleStore
    @Environment(\.carPhotos) private var photos
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.savesPower) private var savesPower
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.capsuleRoom) private var capsuleRoom
    @State private var pager = PagerPlace()
    @State private var page: String?
    @State private var light = 0.0
    @State private var hasLit = false
    @State private var photoFor: SavedVehicle?
    @State private var measureWidth: CGFloat = 390
    @State private var seeing: Task<Void, Never>?
    @State private var detail: UUID?
    @State private var rolling: (id: UUID, x: CGFloat)?
    /// When a finger last went sideways over the words, which turns the cars and opens none.
    @State private var sideways = Date.distantPast
    @State private var across: CGFloat = 0
    @AppStorage("useMetricUnits") private var useMetricUnits = false

    private var cars: [CarSubject] { deck.garage }
    private var front: CarSubject? { cars.first { $0.id == page } ?? cars.first }
    private var isHere: Bool { model.sight(.garage).isFront }

    var body: some View {
        GeometryReader { proxy in
            let top = proxy.safeAreaInsets.top
            let full = CGSize(width: proxy.size.width, height: proxy.size.height + top + proxy.safeAreaInsets.bottom)
            let measure = GarageMeasure(size: full, isLargeText: typeSize.isAccessibilitySize, isEmpty: cars.isEmpty)
            let column = min(proxy.size.width, Measure.column)
            ZStack(alignment: .top) {
                ScrollView {
                    VStack(spacing: 0) {
                        ScreenTitle(title: "Garage") {
                            TextLink("Add", action: add).accessibilityIdentifier("garage.add")
                        }
                        .padding(.top, 6)
                        .frame(width: column)
                        turning(measure)
                            .frame(height: max(120, measure.words - top - (typeSize.isAccessibilitySize ? 122 : 64)))
                        Group {
                            if cars.isEmpty { empty } else { GarageWords(cars: cars, pager: pager, front: front?.id, width: column) { words($0) } }
                        }
                        .environment(\.readingWidth, column - Measure.margin * 2)
                        .frame(width: column)
                    }
                    .frame(maxWidth: .infinity)
                    .background(alignment: .top) {
                        GarageRoom(cars: cars, pager: pager, pictures: model.pictures, measure: measure, light: light,
                                   rolling: rolling, model: model)
                            .frame(width: full.width, height: max(full.height, 900) + 400, alignment: .top)
                            .offset(y: -top)
                    }
                    .hearsOutOfSight()
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .scrollClipDisabled()
                .endsAboveCapsule(model.sight(.garage).isClear, leaving: capsuleRoom)
                .hidesCapsule(model, .garage)
                .wideGarage(proxy, model: model, cars: cars, pager: pager, page: $page, light: light, rolling: rolling, add: add, addPhoto: { photoFor = $0 }, open: open)
                .background { Palette.garageDeep.ignoresSafeArea() }
                .opacity(detail == nil ? 1 : 0)
                .animation(detail == nil ? Motion.takePlace : Motion.giveWay, value: detail == nil)
                .outOfSight(detail != nil)
                if let car = deck.subject(detail), let saved = car.saved {
                    VehicleScreen(model: model, deck: deck, subject: car, saved: saved, close: closeDetail)
                        .transition(.givesWay)
                        .zIndex(2)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measureWidth = $0 }
        .modifier(WhileInFront(sight: model.sight(.garage)) { here in
            seeing?.cancel()
            guard here else { return }
            // The bay in front is the car Home shows, unless another was left open.
            if detail == nil, let id = model.currentCar?.uuidString, cars.contains(where: { $0.id == id }) { place(at: id) }
            seeing = Task { await seen() }
        })
        .onChange(of: deck.garage.map(\.id), initial: true) { _, ids in
            if let detail, !ids.contains(detail.uuidString) { closeDetail() }
            if page.map({ !ids.contains($0) }) ?? true { page = model.current(in: store.garage)?.id.uuidString ?? ids.first }
        }
        .onChange(of: page) { old, new in if old != nil, new != nil, old != new, isHere { Feedback.play(.park) } }
        .fullScreenCover(item: $photoFor) { saved in
            CarPhotoFlow(model: CarPhotoModel(vehicleID: saved.id, store: photos), carName: saved.vehicle.displayName) { outcome in
                photoFor = nil
                guard outcome == .saved else { return }
                deck.update(store, photos)
                Feedback.play(.photoSaved)
            }
            .appDark()
            .testContainer()
        }
        .onChange(of: model.sight(.garage).reselected) { if detail != nil { closeDetail() } }
        .onChange(of: detail != nil) { _, shown in withAnimation(Motion.capsule) { model.tabs.set(.page, shown, for: .garage) } }
        #if DEBUG
        .task { await AppFixtures.drive(self) }
        #endif
    }

    // MARK: Turning

    private func turning(_ measure: GarageMeasure) -> some View {
        GeometryReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(cars) { car in
                        Color.clear
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .contentShape(.rect)
                            .onTapGesture { place in tapped(car, at: place, in: proxy.size) }
                            .task(id: car.pictureKey) { await model.pictures.load(car) }
                            .modifier(LoadsStage(pictures: model.pictures, car: car))
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $page)
            .scrollDisabled(cars.count < 2)
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: Double.self) { ($0.contentOffset.x + $0.contentInsets.leading) / max($0.containerSize.width - $0.contentInsets.leading - $0.contentInsets.trailing, 1) } action: { pager.fraction = $1 }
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
        .overlay(alignment: .bottom) { photoControls.padding(.bottom, measure.words - measure.ground + 2 * measure.unit) }
    }

    /// In the bay in front, when there is no photo of its car.
    private var photoControls: some View {
        let at = cars.firstIndex { $0.id == front?.id } ?? 0
        return ZStack {
            ForEach(Array(cars.enumerated()), id: \.element.id) { index, car in
                if abs(index - at) < 2, let saved = car.saved, !car.vehicle.isSampleCar, model.pictures.phase(car).isLettered {
                    AddPhotoHere(vehicle: car.vehicle) { photoFor = saved }
                        .modifier(InItsBay(pager: pager, index: index, width: measureWidth))
                }
            }
        }
    }

    private func spoken(_ car: CarSubject) -> String {
        let index = (cars.firstIndex { $0.id == car.id } ?? 0) + 1
        // What the words under the car say, in the order they are drawn.
        var parts: [String] = []
        if car.scan?.isTestData == true { parts.append("Test data, not a real scan") }
        parts.append(car.scan?.safetyRating.title ?? "Not scanned yet")
        if let scan = car.scan { parts.append(Ago.text(scan.timestamp)) }
        if let mileage = car.saved?.currentMileage { parts.append("Mileage \(UnitConverter(useMetric: useMetricUnits).distance(mileage))") }
        if cars.count > 1 { parts.append("car \(index) of \(cars.count)") }
        return parts.joined(separator: ", ")
    }

    /// The car in front opens. One behind comes forward.
    private func tapped(_ car: CarSubject, at place: CGPoint, in size: CGSize) {
        guard let index = cars.firstIndex(where: { $0.id == car.id }) else { return }
        let side = place.x / max(size.width, 1)
        if side > 0.74, place.y < size.height * 0.62, cars.indices.contains(index + 1) { return turn(1) }
        if side < 0.26, place.y < size.height * 0.62, cars.indices.contains(index - 1) { return turn(-1) }
        open(car)
    }

    /// Across the words, as across the cars.
    private func swiped(_ by: CGFloat?) {
        sideways = .now
        guard let by else {
            if abs(across) > 44 { turn(across < 0 ? 1 : -1) }
            return across = 0
        }
        across = by
    }

    func turn(_ step: Int) {
        guard let index = cars.firstIndex(where: { $0.id == front?.id }), cars.indices.contains(index + step) else { return }
        withAnimation(Motion.calm(Motion.park, reduceMotion)) { page = cars[index + step].id }
    }

    private func place(at id: String) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { page = id }
    }

    // MARK: Words

    private func words(_ car: CarSubject) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { if Date.now.timeIntervalSince(sideways) > 0.4 { open(car) } } label: {
                VStack(alignment: .leading, spacing: 0) {
                    GarageName(car.vehicle.modelAndTrim)
                    Prose(car.vehicle.yearAndMake).foregroundStyle(Palette.subtext).padding(.top, 1)
                    if car.scan?.isTestData == true { Prose("Test data, not a real scan", .label).foregroundStyle(Palette.zoneCaution).padding(.top, 2) }
                    Color.clear.frame(height: typeSize.isAccessibilitySize ? 12 : 18)
                    line {
                        HStack(alignment: .firstTextBaseline, spacing: 11) {
                            ZoneTick(rating: car.scan?.safetyRating)
                            Prose(car.scan?.safetyRating.title ?? "Not scanned yet", .strong).foregroundStyle(Palette.ink)
                        }
                    } value: {
                        if let scan = car.scan { Prose(Ago.text(scan.timestamp)).foregroundStyle(Palette.subtext) }
                    }
                    if let mileage = car.saved?.currentMileage {
                        Hairline()
                        line { Prose("Mileage").foregroundStyle(Palette.ink) } value: {
                            Prose(UnitConverter(useMetric: useMetricUnits).distance(mileage)).foregroundStyle(Palette.ink).monospacedDigit()
                        }
                    }
                }
                .multilineTextAlignment(.leading)
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle(feedback: nil))
            .gesture(SidePan(isOn: true) { swiped($0) })
            .accessibilityHidden(true)
            Hairline()
            // In a place of its own: alone among what is read here, it would be as large as all of it.
            if cars.count > 1 { VStack(spacing: 0) { home(car) }.accessibilityElement(children: .contain) }
        }
        .padding(.horizontal, Measure.margin)
    }

    /// A row under the car: what it is on the left, what it says on the right.
    private func line(@ViewBuilder _ title: () -> some View, @ViewBuilder value: () -> some View) -> some View {
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                             : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        return layout {
            title().frame(maxWidth: .infinity, alignment: .leading)
            value()
        }
        .padding(.vertical, Measure.rowPadding - 1)
        .frame(minHeight: Measure.target, alignment: .leading)
        .clearOfCapsule()
    }

    /// Which car Home shows.
    @ViewBuilder
    private func home(_ car: CarSubject) -> some View {
        let isHome = car.id == model.current(in: store.garage).map { $0.id.uuidString }
        if isHome {
            line {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "house.fill").font(.footnote).foregroundStyle(Palette.link).accessibilityHidden(true)
                    Prose("Shown on Home").foregroundStyle(Palette.ink)
                }
            } value: { EmptyView() }
                .accessibilityElement(children: .combine)
        } else {
            Button { withAnimation(Motion.fade) { model.choose(car.saved?.id) } } label: {
                line {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "house").font(.footnote).foregroundStyle(Palette.subtext).accessibilityHidden(true)
                        Prose("Home").foregroundStyle(Palette.ink)
                    }
                } value: { Prose("Show this car").foregroundStyle(Palette.link) }
                    .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("garage.home")
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            Prose("Your garage is empty", .verdict).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            Prose("Add a car, or scan one and add it from its results.").foregroundStyle(Palette.subtext).clearOfCapsule()
            Button("Add a car", action: add)
                .buttonStyle(MainButtonStyle())
                .accessibilityIdentifier("garage.addFirst")
                .padding(.top, 18)
                .clearOfCapsule(whole: true)
        }
        .padding(.top, 40)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Measure.margin)
    }

    // MARK: Doing

    func add() {
        model.addsFromGarage = true
        withAnimation(Motion.marker) { _ = model.tabs.select(.car) }
        model.session.enterByHand(CarEntry(), adding: true)
    }

    func openFront() { if let front { open(front) } }

    private func open(_ car: CarSubject) {
        guard let saved = car.saved else { return }
        Feedback.play(.row)
        model.fly(car, from: .garage, to: .detail, reduceMotion: reduceMotion)
        withAnimation(Motion.calm(Motion.shot, reduceMotion)) { detail = saved.id }
    }

    func closeDetail() {
        if let car = deck.subject(detail) { model.fly(car, from: .detail, to: .garage, reduceMotion: reduceMotion) }
        withAnimation(Motion.calm(Motion.shot, reduceMotion)) { detail = nil }
    }

    /// The light comes on the first time, and a car just added rolls into its bay.
    private func seen() async {
        if let id = model.rollsIn, cars.contains(where: { $0.saved?.id == id }) {
            model.rollsIn = nil
            place(at: id.uuidString)
            if !reduceMotion { rolling = (id, 330) }
        }
        if !hasLit {
            hasLit = true
            await lightsOn()
        }
        guard let id = rolling?.id else { return }
        try? await Task.sleep(for: .milliseconds(60))
        withAnimation(Motion.park) { rolling = (id, 0) } completion: { rolling = nil }
        Feedback.play(.park)
    }

    private func lightsOn() async {
        guard !reduceMotion, !savesPower else {
            withAnimation(Motion.fade) { light = 1 }
            Feedback.play(.lightsOn)
            return
        }
        try? await Task.sleep(for: .milliseconds(90))
        Feedback.play(.lightsOn)
        withAnimation(Motion.garageLight) { light = 1 }
    }
}

/// The words of the cars, each with its own car. One car's go as the next one's come, side by side
/// and never through each other, so there is always a name.
private struct GarageWords<Words: View>: View {
    let cars: [CarSubject]
    let pager: PagerPlace
    let front: String?
    let width: CGFloat
    @ViewBuilder let words: (CarSubject) -> Words
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let at = cars.firstIndex { $0.id == front } ?? 0
        VStack(spacing: 0) {
            // Between the car and its name.
            if cars.count > 1 { GaragePlaceMark(count: cars.count, pager: pager).padding(.horizontal, Measure.margin).padding(.bottom, typeSize.isAccessibilitySize ? 8 : 16) }
            ZStack(alignment: .top) {
                ForEach(Array(cars.enumerated()), id: \.element.id) { index, car in
                    if abs(index - at) < 2 {
                        words(car)
                            // As tall as it is, whatever the one beside it needs.
                            .fixedSize(horizontal: false, vertical: true)
                            .modifier(WithItsCar(pager: pager, index: index, last: cars.count - 1, width: width))
                    }
                }
            }
        }
        .padding(.top, cars.count > 1 ? 0 : 22)
    }
}

/// Words that keep their car's place as the cars are turned.
struct WithItsCar: ViewModifier {
    let pager: PagerPlace
    let index: Int
    let last: Int
    let width: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let away = Double(index) - min(max(pager.fraction, 0), Double(last))
        // A car that is not being turned to has no words to find.
        if abs(away) < 0.99 {
            content
                .opacity(Self.shown(abs(away), reduceMotion: reduceMotion))
                .offset(x: reduceMotion ? 0 : away * width)
                .outOfSight(abs(away) > 0.5)
        }
    }

    /// Without the movement one gives way to the other in the middle, and one of them is always there.
    nonisolated static func shown(_ away: Double, reduceMotion: Bool) -> Double {
        reduceMotion ? (away > 0.5 ? 0 : 1 - 0.8 * away) : max(0, 1 - away)
    }
}

// MARK: - The room

/// Wall, floor, light and cars. Only what depends on the finger is worked out as it moves.
private struct GarageRoom: View {
    let cars: [CarSubject]
    let pager: PagerPlace
    let pictures: CarPictures
    let measure: GarageMeasure
    let light: Double
    let rolling: (id: UUID, x: CGFloat)?
    let model: AppModel

    private var signs: [Bool] { cars.map { pictures.phase($0).isLettered } }

    var body: some View {
        ZStack(alignment: .top) {
            Palette.garageDeep
            GarageRoomBack(pager: pager, signs: signs, tire: measure.ground, unit: measure.unit, light: light)
            ZStack(alignment: .bottom) {
                if cars.isEmpty {
                    // The bay is lit and says whose it is, as the first screen's does.
                    BayLight(unit: measure.unit)
                        .overlay {
                            Text(SampleBay.words)
                                .font(.system(size: 15 * measure.unit))
                                .foregroundStyle(Palette.onWall)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .accessibilityHidden(true)
                        }
                        .offset(y: 20 * measure.unit)
                        .opacity(light)
                }
                ForEach(Array(cars.enumerated()), id: \.element.id) { index, car in
                    Bay(index: index, car: car, phase: pictures.phase(car), signs: signs, pager: pager, unit: measure.unit, light: light,
                        drawings: pictures.stage(car), isHere: !model.isCarried(car),
                        roll: rolling?.id.uuidString == car.id ? rolling!.x * measure.unit : 0)
                        .modifier(EmptyWhileCarried(model: model, subject: car))
                }
                Color.clear
                    .frame(width: GarageMeasure.carWidth * measure.unit, height: 2)
                    .carPlace(.garage, model.places)
            }
            .frame(width: measure.width, height: measure.ground, alignment: .bottom)
        }
        .frame(width: measure.width)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct Bay: View {
    let index: Int
    let car: CarSubject
    let phase: VehiclePhoto.Phase
    /// Which cars are signs.
    let signs: [Bool]
    let pager: PagerPlace
    let unit: CGFloat
    let light: Double
    let drawings: StageDrawings?
    let isHere: Bool
    let roll: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Reduce Motion: the cars fade from one to the next where they stand.
        let away = Double(index) - (reduceMotion ? pager.fraction.rounded() : pager.fraction)
        if abs(away) < 2 {
            let place = BayPlace(away: away)
            let dip = reduceMotion ? 1 : 0.35 + 0.65 * BayPlace.dip(max(0, pager.fraction))
            let near = min(abs(away), 1), side: CGFloat = away < 0 ? -1 : 1
            RoomCar(subject: car, phase: phase, width: GarageMeasure.carWidth * unit, drawings: drawings, near: near, isHere: isHere, lift: 0.17)
                // One behind hangs smaller and further aside, clear of the sign in front.
                .scaleEffect(phase.isLettered ? 1 - 0.36 * near : 1)
                .offset(x: side * near * (phase.isLettered ? 78 : EmptyBay.aside * EmptyBay.share(signs, at: pager.fraction)) * unit)
                .colorMultiply(Color(white: place.light * (0.04 + 0.96 * light) * dip))
                .scaleEffect(place.scale, anchor: .bottom)
                .offset(x: place.x * unit + roll, y: place.y * unit)
                .opacity(phase.isLettered ? max(0, 1 - near * 1.5) : place.opacity)
                .animation(reduceMotion ? Motion.fade : nil, value: away)
                .zIndex(place.isInFront ? 3 : 2 - abs(away))
        }
    }
}

/// Which car is in front: a part for each, and a light that goes along them with the finger.
private struct GaragePlaceMark: View {
    let count: Int
    let pager: PagerPlace

    var body: some View {
        let gap: CGFloat = 5, part = min(26, 220 / CGFloat(max(count, 1)) - gap)
        let place = CGFloat(min(max(pager.fraction, -0.2), Double(count) - 0.8))
        HStack(spacing: gap) {
            ForEach(0..<count, id: \.self) { _ in Capsule().fill(Palette.trackLine.mix(with: .white, by: 0.1)).frame(width: part, height: 3) }
        }
        .overlay(alignment: .leading) {
            Capsule().fill(Palette.ink).frame(width: part, height: 3).offset(x: place * (part + gap))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHidden(true)
    }
}

/// The name of the car in front, as large as the room allows.
struct GarageName: View {
    let name: String
    init(_ name: String) { self.name = name }
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let size = typeSize.isAccessibilitySize ? Face.verdict.scaledSize(typeSize) : Face.verdict.scaledSize(typeSize) * 1.22
        Text(name)
            .font(.system(size: size, weight: .semibold))
            .tracking(-size * 0.02)
            .foregroundStyle(Palette.ink)
            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            .minimumScaleFactor(0.6)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A verdict's mark beside its name, in its zone's color.
struct ZoneTick: View {
    let rating: SafetyRating?

    var body: some View {
        VerdictMark(rating: rating)
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
    }
}
