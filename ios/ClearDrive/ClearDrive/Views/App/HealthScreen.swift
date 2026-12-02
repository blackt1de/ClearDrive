//
//  HealthScreen.swift
//  ClearDrive
//
//  One car's scans over time: the same car under the same scale, and a ruler of days under it.
//  Moving the ruler moves the needle to that day's verdict. Everything shown is from that scan.
//

import SwiftUI

struct HealthScreen: View {
    let model: AppModel
    let subject: CarSubject
    let carID: UUID
    let close: () -> Void

    @EnvironmentObject private var store: VehicleStore
    @Environment(\.carPhotos) private var photos
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.foldGap) private var fold
    @State private var still = Opening(plays: false)
    @State private var level = TiltSource()
    @State private var headerHeight: CGFloat = 64
    @State private var showsTest = false
    @State private var selected: UUID?
    @State private var shown: ScanResult?
    /// How near the ruler is to a scan, 0 to 1. Words are faint between scans.
    @State private var near = 1.0
    @State private var goTo: RulerTarget?
    @State private var isScrolled = false

    private var saved: SavedVehicle? { store.garage.first { $0.id == carID } }
    private var scans: [ScanResult] { saved.map { store.scans(of: $0) } ?? [] }

    var body: some View {
        let parts = CarHealth.split(scans, clears: saved?.codeClears ?? [])
        let health = showsTest || parts.real == nil ? parts.test ?? parts.real : parts.real
        GeometryReader { proxy in
            let plan = WidePlan(proxy, isLargeText: typeSize.isAccessibilitySize, foldGap: fold)
            ZStack {
                page(health, hasBoth: parts.real != nil && parts.test != nil, proxy: proxy, plan: plan)
                    .opacity(shown == nil ? 1 : 0)
                    .animation(shown == nil ? Motion.takePlace : Motion.giveWay, value: shown == nil)
                    .outOfSight(shown != nil)
                if let shown {
                    ResultsView(result: shown, photos: photos, onDone: { withAnimation(Motion.shot) { self.shown = nil } })
                        .id(shown.id)
                        .transition(.givesWay)
                }
            }
        }
        .onChange(of: health?.points.map(\.id), initial: true) { _, ids in
            if selected.map({ ids?.contains($0) == true }) != true { selected = ids?.last }
        }
        .accessibilityAction(.escape) { if shown == nil { close() } }
        #if DEBUG
        .task { await AppFixtures.drive(self) }
        #endif
    }

    private func page(_ health: CarHealth?, hasBoth: Bool, proxy: GeometryProxy, plan: WidePlan) -> some View {
        let phase = model.pictures.phase(subject)
        let photo: VehiclePhoto? = if case .photo(let photo) = phase { photo } else { nil }
        // The days are under the car beside an upright hinge, where there is room for them.
        let isUnder = plan.kind == .beside && !plan.isShort
        let metrics = HeroMetrics(width: plan.stage, height: proxy.size.height, isLargeText: typeSize.isAccessibilitySize, reduceMotion: reduceMotion,
                                  isLettered: phase.isLettered, extra: HeroMetrics.extra(for: photo), rest: headerHeight,
                                  pane: plan.isWide ? plan.primary.height : nil, reserve: isUnder ? 104 + HealthRulerView.height : 96)
        let point = health?.points.first { $0.id == selected } ?? health?.points.last
        return ZStack(alignment: .topTrailing) {
            PanePage(plan: plan, insets: proxy.safeAreaInsets, top: metrics.paneTop, lightAt: metrics.paneTop + headerHeight + 125 * metrics.unit,
                     unit: metrics.unit, tire: phase.isLettered ? nil : metrics.paneTop + headerHeight + metrics.baseline) {
                VStack(spacing: 0) {
                    CarHeader(vehicle: subject.vehicle, showsMark: !phase.isLettered, isEmpty: phase.isLettered && !metrics.isLargeText, isPinned: metrics.isPinned)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                        .frame(width: plan.stage)
                        .zIndex(2)
                    hero(point, metrics, phase)
                    if let health, let point {
                        words(point, health)
                    } else {
                        Prose("No scans yet", .verdict).foregroundStyle(Palette.ink)
                    }
                }
                .frame(maxWidth: .infinity)
            } band: {
                if let health, let point {
                    ruler(health, point, width: plan.kind == .narrow ? proxy.size.width : plan.kind == .stacked ? plan.size.width : isUnder ? plan.primary.width : plan.secondary.width)
                }
            } answer: {
                if let health, let point {
                    facts(health, point)
                        .padding(.horizontal, Measure.margin)
                }
            } rows: {
                if let health {
                    everything(health, hasBoth: hasBoth)
                        .padding(.horizontal, Measure.margin)
                }
            }
            .formsBar($isScrolled)
            .background { Palette.page.ignoresSafeArea() }
            PinnedBar(title: subject.vehicle.modelAndTrim, isFormed: isScrolled && !plan.isWide, done: "health.done", close: close)
                .frame(width: plan.isWide ? nil : plan.column)
                .frame(maxWidth: .infinity)
        }
    }

    private func hero(_ point: CarHealth.Point?, _ metrics: HeroMetrics, _ phase: VehiclePhoto.Phase) -> some View {
        ZStack(alignment: .top) {
            HealthScale(rating: point?.rating, unit: metrics.unit)
            StandingCar(subject: subject, phase: phase, unit: metrics.unit, width: metrics.width, isLargeText: metrics.isLargeText,
                        stage: CarStage(opening: still, tilt: level, drawings: model.pictures.stage(subject)))
                .modifier(EmptyWhileCarried(model: model, subject: subject))
            Color.clear
                .frame(width: HeroMetrics.slotWidth * metrics.unit, height: 2)
                .carPlace(.health, model.places)
                .offset(y: metrics.baseline - 2)
        }
        .frame(width: metrics.width, height: metrics.height, alignment: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(subject.vehicle.displayName)
        .accessibilityAddTraits(.isHeader)
        .task(id: subject.pictureKey) { await model.pictures.load(subject) }
    }

    // MARK: Words

    private func words(_ point: CarHealth.Point, _ health: CarHealth) -> some View {
        VStack(spacing: 2) {
            Prose(point.date.formatted(.dateTime.month(.abbreviated).day().year().hour().minute()), .label).foregroundStyle(Palette.subtext)
            Prose(point.rating.title, .verdict).foregroundStyle(Palette.ink)
            if health.isTest { Prose("Test data, not real scans", .label).foregroundStyle(Palette.zoneCaution) }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Measure.margin)
        .padding(.top, HeroMetrics.wordsGap)
        .opacity(0.35 + 0.65 * near)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("health.verdict")
    }

    private func ruler(_ health: CarHealth, _ point: CarHealth.Point, width: CGFloat) -> some View {
        HealthRulerView(health: health, ruler: HealthRuler(dates: health.points.map(\.date), today: .now), width: width, selected: point.id,
                        target: goTo, near: $near) { id in
            guard selected != id else { return }
            selected = id
            Feedback.play(.detent)
        }
        .id(health.isTest)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scans over time")
        .accessibilityValue(spoken(point, health))
        .accessibilityIdentifier("health.ruler")
        .accessibilityAdjustableAction { step(health, $0 == .increment ? 1 : -1) }
    }

    private func spoken(_ point: CarHealth.Point, _ health: CarHealth) -> String {
        let index = (health.points.firstIndex { $0.id == point.id } ?? 0) + 1
        let day = point.date.formatted(date: .long, time: .shortened)
        return "\(day), \(point.rating.title), scan \(index) of \(health.points.count)"
    }

    func step(_ health: CarHealth, _ by: Int) {
        guard let index = health.points.firstIndex(where: { $0.id == selected }), health.points.indices.contains(index + by) else { return }
        goTo = RulerTarget(index: index + by)
    }

    /// For pictures and films: goes to a scan by its number, from the newest back.
    func goBack(_ count: Int) {
        let parts = CarHealth.split(scans, clears: saved?.codeClears ?? [])
        guard let health = parts.real ?? parts.test else { return }
        goTo = RulerTarget(index: max(0, health.points.count - 1 - count))
    }

    // MARK: Facts

    private func facts(_ health: CarHealth, _ point: CarHealth.Point) -> some View {
        let entries = health.entries(at: point.id)
        let scan = scans.first { $0.id == point.id }
        return VStack(alignment: .leading, spacing: 0) {
            Group {
                if entries.isEmpty {
                    Hairline()
                    Prose(noCodes(point)).foregroundStyle(Palette.ink).frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                }
                ForEach(entries) { entry in CodeEntry(entry: entry, meaning: meaning(entry.code)) }
                ForEach(health.clears(before: point.id)) { clear in
                    Hairline()
                    Prose("Codes were cleared \(CarHealth.day(clear.date))", .label).foregroundStyle(Palette.subtext).padding(.vertical, 12)
                }
                fact("Mileage", point.mileage.map { units.distance(Double($0)) })
                if let gap = gap(point, health) { fact("Since the scan before", gap) }
                if health.hasSeveralSources { fact("Read by", point.source ?? "Not recorded") }
            }
            .opacity(0.35 + 0.65 * near)
            if let scan {
                AppRow(title: "Open this scan", leads: true) { open(scan) }.accessibilityIdentifier("health.open")
            }
        }
        .padding(.top, 4)
    }

    private func everything(_ health: CarHealth, hasBoth: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            overall(health)
            if hasBoth {
                AppRow(title: showsTest ? "Show real scans" : "Show test data", detail: "Kept apart from real scans") {
                    withAnimation(Motion.fade) {
                        showsTest.toggle()
                        selected = nil
                    }
                }
            }
            Hairline()
        }
        .padding(.top, 4)
    }

    @AppStorage("useMetricUnits") private var useMetricUnits = false
    private var units: UnitConverter { UnitConverter(useMetric: useMetricUnits) }

    private func noCodes(_ point: CarHealth.Point) -> String {
        point.rating == .insufficientData ? "No codes reported. Not enough was measured to say more." : "No codes found"
    }

    private func fact(_ name: String, _ value: String?) -> some View {
        VStack(spacing: 0) {
            Hairline()
            LedgerRow(label: name, value: value ?? Reading.unavailable).foregroundStyle(Palette.ink).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        }
    }

    private func gap(_ point: CarHealth.Point, _ health: CarHealth) -> String? {
        guard let index = health.points.firstIndex(where: { $0.id == point.id }), index > 0 else { return nil }
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: health.points[index - 1].date), to: calendar.startOfDay(for: point.date)).day ?? 0
        return days == 0 ? "Same day" : days == 1 ? "1 day" : "\(days) days"
    }

    /// Every code this car has had, and readings taken more than once.
    @ViewBuilder
    private func overall(_ health: CarHealth) -> some View {
        SubHeading(health.countLine).padding(.top, 26).padding(.bottom, 8)
        ForEach(health.codes) { code in
            VStack(alignment: .leading, spacing: 2) {
                Hairline()
                Group {
                    Prose(code.code, .strong).foregroundStyle(Palette.ink).padding(.top, 11)
                    Prose(CarHealth.line(code), .label).foregroundStyle(Palette.subtext)
                    if health.hasSeveralSources, let source = code.source { Prose("Read by \(source)", .label).foregroundStyle(Palette.subtext) }
                }
            }
            .padding(.bottom, 11)
            .accessibilityElement(children: .combine)
        }
        ForEach(health.readings) { range in
            fact(name(range) + (health.hasSeveralSources ? range.source.map { ", \($0)" } ?? "" : ""), span(range))
        }
        if let low = health.mileages.min(), let high = health.mileages.max(), low < high {
            fact("Mileage recorded", "\(units.distance(Double(low), includeUnit: false)) to \(units.distance(Double(high)))")
        }
        Prose("Only what was recorded at each scan. A code not found at a later scan is not proof it was repaired.", .label)
            .foregroundStyle(Palette.subtext)
            .padding(.vertical, 14)
    }

    private func name(_ range: CarHealth.ReadingRange) -> String {
        switch range.reading {
        case .coolant: "Coolant"
        case .rpm: "Engine speed"
        case .speed: "Speed"
        }
    }

    private func span(_ range: CarHealth.ReadingRange) -> String {
        func text(_ value: Int) -> String {
            switch range.reading {
            case .coolant: units.temperature(value)
            case .rpm: "\(value) rpm"
            case .speed: units.speed(value)
            }
        }
        return (range.lowest == range.highest ? text(range.lowest) : "\(text(range.lowest)) to \(text(range.highest))") + " in \(range.count) scans"
    }

    /// What a code means, as this car's own scans were told.
    private func meaning(_ code: String) -> String? {
        for scan in scans {
            if let text = scan.codeDefinitions.first(where: { $0.code == code })?.description, !text.isEmpty { return text }
            if let text = scan.codes.first(where: { $0.code == code })?.description, !text.isEmpty { return text }
        }
        return nil
    }

    private func open(_ scan: ScanResult) {
        _ = ArrivalLog.isFirst(scan.id)
        withAnimation(Motion.shot) { shown = subject.illustrated(scan) }
    }
}

private struct CodeEntry: View {
    let entry: CarHealth.Entry
    let meaning: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 14))
        VStack(spacing: 0) {
            Hairline()
            layout {
                Prose(entry.code, .strong)
                    .foregroundStyle(Palette.ink)
                    .frame(minWidth: large ? nil : 66, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    if let meaning { Prose(meaning).foregroundStyle(Palette.ink) }
                    Prose(CarHealth.line(entry.change), .label).foregroundStyle(Palette.subtext)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 11)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The scale at the chosen scan. The needle swings from where it is, so it can be sent on again.
private struct HealthScale: View {
    let rating: SafetyRating?
    let unit: CGFloat
    @State private var look: ScaleLook
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(rating: SafetyRating?, unit: CGFloat) {
        self.rating = rating
        self.unit = unit
        _look = State(initialValue: .verdict(rating))
    }

    var body: some View {
        StageScale(look: look, unit: unit)
            .onChange(of: rating) { _, rating in
                let next = ScaleLook.verdict(rating)
                guard !reduceMotion else {
                    withAnimation(Motion.fade) { look = next }
                    return
                }
                withAnimation(Motion.leave) { look.ok = 0; look.caution = 0; look.stop = 0 }
                withAnimation(Motion.needle) {
                    if next.needleShown > 0 { look.needle = next.needle }
                    look.needleShown = next.needleShown
                }
                withAnimation(Motion.fade.delay(0.24)) { look.ok = next.ok; look.caution = next.caution; look.stop = next.stop }
            }
    }
}

// MARK: - The ruler

struct RulerTarget: Equatable {
    let index: Int
    private let id = UUID()
    init(index: Int) { self.index = index }
}

/// Days, with a mark at every scan. It settles on scans and tells which one is under the needle.
private struct HealthRulerView: View {
    let health: CarHealth
    let ruler: HealthRuler
    let width: CGFloat
    let selected: UUID
    let target: RulerTarget?
    @Binding var near: Double
    let choose: (UUID) -> Void

    @State private var position: ScrollPosition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    init(health: CarHealth, ruler: HealthRuler, width: CGFloat, selected: UUID, target: RulerTarget?, near: Binding<Double>, choose: @escaping (UUID) -> Void) {
        self.health = health
        self.ruler = ruler
        self.width = width
        self.selected = selected
        self.target = target
        _near = near
        self.choose = choose
        let index = health.points.firstIndex { $0.id == selected } ?? health.points.count - 1
        _position = State(initialValue: ScrollPosition(x: ruler.places.indices.contains(index) ? ruler.places[index] : 0))
    }

    private var index: Int { health.points.firstIndex { $0.id == selected } ?? 0 }
    static let height: CGFloat = 104

    var body: some View {
        ScrollView(.horizontal) {
            RulerDrawing(health: health, ruler: ruler, selected: index, isLarge: typeSize.isAccessibilitySize)
                .frame(width: ruler.length, height: Self.height)
                .padding(.horizontal, width / 2)
                .contentShape(.rect)
                .onTapGesture { place in
                    if let tapped = ruler.nearest(to: Double(place.x - width / 2)), abs(ruler.places[tapped] - Double(place.x - width / 2)) < 30 { go(tapped) }
                }
        }
        .scrollPosition($position)
        .scrollTargetBehavior(RulerRest(ruler: ruler, current: index))
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: Double.self) { $0.contentOffset.x } action: { _, x in moved(to: x) }
        .mask { LinearGradient(stops: [.init(color: .clear, location: 0.02), .init(color: .white, location: 0.2), .init(color: .white, location: 0.8), .init(color: .clear, location: 0.98)], startPoint: .leading, endPoint: .trailing) }
        .overlay(alignment: .top) { needle }
        .frame(height: Self.height)
        .padding(.top, 10)
        .onChange(of: target) { _, target in if let target { go(target.index) } }
    }

    private var needle: some View {
        VStack(spacing: 1) {
            Triangle().fill(Palette.ink).frame(width: 12, height: 7)
            Capsule().fill(Palette.ink).frame(width: 1.5, height: 58)
        }
        .padding(.top, 6)
        .allowsHitTesting(false)
    }

    private func go(_ index: Int) {
        guard ruler.places.indices.contains(index) else { return }
        if reduceMotion {
            position.scrollTo(x: ruler.places[index])
        } else {
            withAnimation(Motion.travel) { position.scrollTo(x: ruler.places[index]) }
        }
    }

    private func moved(to x: Double) {
        guard let nearest = ruler.nearest(to: x) else { return }
        let away = abs(ruler.places[nearest] - x)
        let now = 1 - min(1, max(0, away - 2) / 22)
        if abs(now - near) > 0.04 || (now == 1) != (near == 1) { near = now }
        choose(health.points[nearest].id)
    }

    private struct Triangle: Shape {
        nonisolated func path(in rect: CGRect) -> Path {
            Path {
                $0.move(to: CGPoint(x: rect.minX, y: rect.minY))
                $0.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                $0.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
                $0.closeSubpath()
            }
        }
    }
}

/// Lets the ruler come to rest on a scan.
private struct RulerRest: ScrollTargetBehavior {
    let ruler: HealthRuler
    let current: Int

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        guard let index = ruler.settled(Double(target.rect.minX), from: current, velocity: Double(context.velocity.dx)) else { return }
        target.rect.origin.x = ruler.places[index]
    }
}

private struct RulerDrawing: View {
    let health: CarHealth
    let ruler: HealthRuler
    let selected: Int
    let isLarge: Bool

    private static let base: CGFloat = 60

    var body: some View {
        ZStack(alignment: .topLeading) {
            // The scale's own track, laid straight, with its days.
            Capsule().fill(Palette.track)
                .frame(width: ruler.length + 28, height: 15)
                .offset(x: -14, y: Self.base - 2)
            Ticks(ruler: ruler, long: false).stroke(Palette.ink.opacity(0.28), lineWidth: 1)
            Ticks(ruler: ruler, long: true).stroke(Palette.ink.opacity(0.6), lineWidth: 1)
            ForEach(Array(ruler.months(apart: isLarge ? 96 : 48).enumerated()), id: \.offset) { _, month in
                Text(month.date.formatted(.dateTime.month(.abbreviated)))
                    .font(.caption)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .foregroundStyle(Palette.subtext)
                    .fixedSize()
                    .position(x: month.place, y: Self.base + 33)
            }
            ForEach(health.clears) { clear in
                if clear.date >= ruler.start, clear.date <= ruler.end {
                    Rectangle()
                        .stroke(Palette.subtext, lineWidth: 1)
                        .frame(width: 5, height: 5)
                        .rotationEffect(.degrees(45))
                        .position(x: ruler.place(of: clear.date), y: Self.base - 4)
                }
            }
            ForEach(Array(health.points.enumerated()), id: \.element.id) { index, point in
                mark(point.rating, isSelected: index == selected)
                    .position(x: ruler.places[index], y: Self.base - 15)
            }
        }
        .accessibilityHidden(true)
    }

    /// A scan with no verdict is an outline.
    private func mark(_ rating: SafetyRating, isSelected: Bool) -> some View {
        Group {
            if rating == .insufficientData {
                Capsule().strokeBorder(Palette.subtext, lineWidth: 1)
            } else {
                Capsule().fill(Palette.zone(rating))
            }
        }
        .frame(width: rating == .insufficientData ? 4 : 2.6, height: 28)
        .scaleEffect(x: isSelected ? 1.3 : 1)
        .opacity(isSelected ? 1 : 0.78)
    }

    private struct Ticks: Shape {
        let ruler: HealthRuler
        let long: Bool

        nonisolated func path(in rect: CGRect) -> Path {
            Path { path in
                for tick in ruler.ticks where tick.isMonth == long {
                    path.move(to: CGPoint(x: tick.place, y: 60))
                    path.addLine(to: CGPoint(x: tick.place, y: long ? 71 : 66))
                }
            }
        }
    }
}
