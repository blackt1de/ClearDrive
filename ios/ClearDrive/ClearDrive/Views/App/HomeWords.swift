//
//  HomeWords.swift
//  ClearDrive
//
//  Under the car at rest: what it is, what it says now, and what can be done. Every word here
//  is about the one car above it.
//

import SwiftUI

extension EnvironmentValues {
    /// Words under a car that stands in the middle of a wide stage are in the middle too.
    @Entry var isCentered = false
}

/// What the car says now, with it.
struct HomeVerdict: View {
    let model: AppModel
    let subject: CarSubject
    var prepare: (ScanResult) -> Void = { _ in }
    let open: (ScanResult) -> Void
    @Environment(\.isCentered) private var isCentered
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if let live = model.live { LiveWords(live: live) } else { verdict }
        }
        .clearOfClock()
        .multilineTextAlignment(isCentered ? .center : .leading)
        .frame(maxWidth: .infinity, alignment: isCentered ? .center : .leading)
        .transition(.opacity)
        .padding(.horizontal, Measure.margin)
        .padding(.top, HeroMetrics.wordsGap)
        .padding(.bottom, typeSize.isAccessibilitySize ? 10 : 18)
        .animation(Motion.fade, value: model.live != nil)
    }

    /// The last verdict. Tapping it opens its report; the car itself opens its scans over time.
    private var verdict: some View {
        Button { if let scan = subject.scan { open(scan) } } label: {
            VStack(alignment: isCentered ? .center : .leading, spacing: 4) {
                Prose(subject.scan?.safetyRating.title ?? "Not scanned yet", .verdict)
                    .foregroundStyle(Palette.ink)
                if let scan = subject.scan {
                    // The largest words need the line.
                    Prose(typeSize.isAccessibilitySize ? Ago.text(scan.timestamp).capitalizedFirst : "Checked \(Ago.text(scan.timestamp))")
                        .foregroundStyle(Palette.subtext)
                        .accessibilityLabel("Checked \(Ago.text(scan.timestamp))")
                    if scan.isTestData { Prose("Test data, not a real scan", .label).foregroundStyle(Palette.zoneCaution) }
                } else {
                    Prose("Scan it to see how it is.").foregroundStyle(Palette.subtext)
                }
            }
            .frame(maxWidth: isCentered ? nil : .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle(prepare: { if let scan = subject.scan { prepare(scan) } }))
        .disabled(subject.scan == nil)
        .accessibilityElement(children: .combine)
        .accessibilityHint(subject.scan == nil ? "" : "Opens the report")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("home.verdict")
    }
}

/// The main thing to do, the two ways into what the car says, what is different and what it needs.
struct HomeAnswer: View {
    let model: AppModel
    let subject: CarSubject
    let arrived: Bool
    let plan: WidePlan
    let scan: () -> Void
    let service: (ServiceForm) -> Void
    let add: (ScanResult) -> Void

    @EnvironmentObject private var obd: OBDManager
    @EnvironmentObject private var store: VehicleStore
    @AppStorage("useMetricUnits") private var useMetricUnits = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var page: HomePage?
    @State private var recalls: RecallsSnapshot?
    @Namespace private var zoom

    private var units: UnitConverter { UnitConverter(useMetric: useMetricUnits) }
    private var isLive: Bool { model.live != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button("Scan my car", action: scan)
                .buttonStyle(MainButtonStyle())
                .accessibilityIdentifier("home.scan")
                .clearOfClock()
                .padding(.bottom, 14)
                .cascade(0, arrived)
            if let live = model.live {
                LiveReadings(live: live, units: units)
                    .clearOfClock()
                    .padding(.bottom, 18)
                    .cascade(1, arrived)
            }
            doors.clearOfClock().cascade(1, arrived)
            adapter.clearOfClock().cascade(2, arrived)
            if !subject.isMine, let scan = subject.scan {
                OwnershipOffer(result: scan, closes: false)
                    .environment(\.addToGarage, add)
                    .padding(.top, 6)
                    .cascade(2, arrived)
            }
            since
            if let saved = subject.saved { needs(saved) }
        }
        .padding(.horizontal, Measure.margin)
        .padding(.top, plan.kind == .stacked ? 4 : 0)
        .animation(Motion.fade, value: isLive)
        .modifier(HomePages(open: $page, model: model, subject: subject, zoom: zoom))
        .task(id: page == nil) { readRecalls() }
    }

    // MARK: Advanced

    /// Always the second thing on the page: what the adapter reads now, or what the last scan kept.
    private var doors: some View {
        VStack(alignment: .leading, spacing: 4) {
            SubHeading("Advanced")
            ways
        }
    }

    @ViewBuilder private var ways: some View {
        let scan = subject.scan
        if isLive || scan != nil || obd.connectionState == .ready {
            // Half a page under a level hinge is narrow for two.
            HomePair(spacing: plan.kind == .stacked ? 14 : 26) {
                HomeDoor(title: "Live data", detail: HomeWording.live(isLive: isLive || obd.connectionState == .ready, scan: scan), spoken: "Advanced") { page = .live } mark: { _ in EmptyView() }
                .accessibilityIdentifier("row.advanced")
                .opensFrom(HomePage.live, zoom)
                HomeDoor(title: "Codes and tests", detail: HomeWording.codes(scan), spoken: "Advanced") { page = .codes } mark: { _ in EmptyView() }
                .accessibilityIdentifier("home.codes")
                .opensFrom(HomePage.codes, zoom)
            }
        } else {
            HomeDoor(title: "Live data, codes and tests", detail: "Connect an adapter to read them", spoken: "Advanced") { model.connects = true } mark: { _ in EmptyView() }
            .accessibilityIdentifier("row.advanced")
        }
    }

    private var adapter: some View {
        let words = HomeWording.adapter(obd.connectionState, isLive: isLive)
        return Button { model.connects = true } label: {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Circle()
                    .fill(words.isConnected ? Palette.zoneOK : Palette.tick)
                    .frame(width: 7, height: 7)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
                    .accessibilityHidden(true)
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                layout {
                    Prose(words.line, .label).foregroundStyle(Palette.subtext).frame(maxWidth: .infinity, alignment: .leading)
                    Prose(words.action, .label).foregroundStyle(Palette.link)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: Measure.target, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("home.adapter")
    }

    // MARK: Since the scan before

    @ViewBuilder private var since: some View {
        let scan = subject.scan
        let before = scan.flatMap { ScanPair.partner(of: $0, in: store.scanHistory) }
        let pair = scan.flatMap { scan in before.flatMap { try? ScanPair.make($0, scan, history: store.scanHistory, clears: subject.saved?.codeClears.map(\.date) ?? []).get() } }
        let count = scan.map { scan in store.scanHistory.filter { $0.vehicle.isSameVehicle(as: scan.vehicle) }.count } ?? 0
        if let line = HomeWording.since(scan, pair: pair, scanCount: count) {
            HomePart(title: "Since the scan before", index: 3, arrived: arrived) { isSeen in
                if let pair {
                    Button { page = .compare } label: { sinceLine(line, pair, isSeen) }
                        .buttonStyle(PressStyle(feedback: .row))
                        .accessibilityElement(children: .combine)
                        .accessibilityHint("Compares the two scans")
                        .accessibilityIdentifier("home.since")
                        .clearOfClock()
                        .opensFrom(HomePage.compare, zoom)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Prose(line.title, .strong).foregroundStyle(Palette.ink)
                        Prose(line.detail, .label).foregroundStyle(Palette.subtext)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("home.since")
                }
            }
        }
    }

    private func sinceLine(_ line: HomeWording.Line, _ pair: ScanPair, _ isSeen: Bool) -> some View {
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .center, spacing: 18))
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                Prose(line.title, .name).foregroundStyle(Palette.ink)
                Prose(line.detail, .label).foregroundStyle(Palette.subtext)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(Indented(by: isLarge ? 0 : 126))
            SinceDial(then: pair.then.safetyRating, now: pair.now.safetyRating, isOn: isSeen)
        }
        .contentShape(.rect)
    }

    // MARK: What it needs

    private func needs(_ saved: SavedVehicle) -> some View {
        HomePart(title: "What it needs", index: 4, arrived: arrived) { isSeen in
            let oil = HomeWording.oil(saved, units), mileage = saved.currentMileage ?? (isConnected ? model.live?.odometer : nil)
            VStack(alignment: .leading, spacing: 14) {
                HomePair(spacing: 16) {
                    HomeFigure(name: "Mileage", value: mileage.map { units.distance($0) } ?? "Add it", isLink: mileage == nil) { service(.mileage) }
                        .accessibilityIdentifier("home.mileage")
                    HomeFigure(name: oil.name, value: oil.value, caption: oil.caption, isLink: oil.isAsking) { service(saved.oilForm) }
                        .accessibilityIdentifier("home.oil")
                }
                .clearOfClock()
                if let share = saved.oilShare { IntervalBar(share: share, isOverdue: saved.isOilChangeOverdue, isOn: isSeen).clearOfClock() }
                let line = HomeWording.recalls(recalls, vehicle: saved.vehicle)
                HomeFact(title: line.title, detail: line.detail) { page = .recalls }
                    .accessibilityIdentifier("home.recalls")
                    .clearOfClock()
                    .opensFrom(HomePage.recalls, zoom)
            }
        }
    }

    /// Only when the scan found this car at the other end of the adapter.
    private var isConnected: Bool { model.connectedCar.map { subject.vehicle.isSameVehicle(as: $0) } ?? false }

    /// The last saved answer. Nothing is asked.
    private func readRecalls() {
        guard let saved = subject.saved else { return }
        let car = RecallsModel(carID: saved.id.uuidString, year: saved.vehicle.year, make: saved.vehicle.make, model: saved.vehicle.model)
        let kept = car.saved
        if kept != recalls { recalls = kept }
    }
}

/// What is under the hood, as recorded, and everything that is kept about the car.
struct HomeRows: View {
    let model: AppModel
    let subject: CarSubject
    let arrived: Bool
    let plan: WidePlan
    var prepare: (ScanResult) -> Void = { _ in }
    let open: (ScanResult) -> Void
    let openHealth: () -> Void

    @EnvironmentObject private var store: VehicleStore
    @State private var page: HomePage?
    @State private var readiness: ReadinessChecklist?
    @Namespace private var zoom

    private var hasScans: Bool { subject.scan != nil && subject.isMine }

    var body: some View {
        let parts = subject.saved.map { CarHealth.split(store.scans(of: $0), clears: $0.codeClears) }
        let health = parts?.real ?? parts?.test
        VStack(alignment: .leading, spacing: 0) {
            if subject.isMine { hood(health) }
            if subject.isMine || subject.scan != nil { kept(health) }
        }
        .padding(.horizontal, Measure.margin)
        .padding(.top, plan.kind == .stacked ? -26 : 0)
        .padding(.bottom, 8)
        .modifier(HomePages(open: $page, model: model, subject: subject, zoom: zoom))
        .task(id: subject.scan?.id) {
            guard let saved = subject.saved else { return }
            readiness = ReadinessChecklist.newest(store.scans(of: saved), catalog: .shared, load: AdvancedStore.shared.load)
        }
    }

    // MARK: Under the hood

    private func hood(_ health: CarHealth?) -> some View {
        HomePart(title: "Under the hood", index: 5, arrived: arrived) { isSeen in
            HomePair(spacing: 26) {
                HomeDoor(title: "Readings", detail: HomeWording.readings(health), spoken: "over time") { page = .readings } mark: {
                    MonthMark(months: Self.months(health), isOn: isSeen, isPressed: $0)
                }
                .accessibilityIdentifier("home.readings")
                .opensFrom(HomePage.readings, zoom)
                HomeDoor(title: "Emissions", detail: HomeWording.readiness(readiness), spoken: "readiness") { page = .readiness } mark: {
                    ReadyMark(checks: checks, isOn: isSeen, isPressed: $0)
                }
                .accessibilityIdentifier("home.readiness")
                .opensFrom(HomePage.readiness, zoom)
            }
            .clearOfClock()
        }
    }

    private var checks: [Bool] {
        guard case .read(let now) = readiness?.answer else { return [] }
        return now.monitors.map(\.isReady)
    }

    /// The months of this year with a scan in them.
    private static func months(_ health: CarHealth?) -> Set<Int> {
        let calendar = Calendar.current
        return Set((health?.points ?? []).filter { calendar.isDate($0.date, equalTo: .now, toGranularity: .year) }.map { calendar.component(.month, from: $0.date) })
    }

    // MARK: What is kept

    private func kept(_ health: CarHealth?) -> some View {
        HomePart(title: "Records", index: 6, arrived: arrived) { isSeen in
            VStack(alignment: .leading, spacing: 10) {
                if hasScans {
                    HomeDoor(title: "Car health", detail: HomeWording.health(health), face: .name, action: openHealth) {
                        ScansMark(points: health?.points ?? [], isOn: isSeen, isPressed: $0)
                    }
                    .accessibilityIdentifier("home.health")
                    .clearOfClock()
                }
                if let scan = subject.scan {
                    HomeFact(title: "Last scan", detail: HomeWording.lastScan(scan), prepare: { prepare(scan) }) { open(scan) }
                        .accessibilityIdentifier("home.lastScan")
                        .clearOfClock()
                }
                if let saved = subject.saved {
                    Hairline()
                    HomePair {
                        HomeFact(title: "Logbook", detail: HomeWording.logbook(LogbookStore.shared.entries(for: saved.id))) { page = .logbook }
                            .accessibilityIdentifier("home.logbook")
                            .opensFrom(HomePage.logbook, zoom)
                        HomeFact(title: "Service", detail: HomeWording.service(saved)) { page = .service }
                            .accessibilityIdentifier("home.service")
                            .opensFrom(HomePage.service, zoom)
                    }
                    .clearOfClock()
                }
            }
        }
    }
}

/// The adapter in a few words, and what tapping it does.
enum AdapterLine {
    static func of(_ state: OBDConnectionState, isLive: Bool) -> (line: String, action: String) {
        if isLive { return ("Connected", "Manage") }
        return switch state {
        case .ready: ("Connected", "Manage")
        case .connected: ("Connected, not set up", "Set up")
        case .connecting: ("Connecting", "Show")
        case .scanning: ("Looking nearby", "Show")
        case .error, .disconnected: ("Not connected", "Connect")
        }
    }
}

// MARK: - Connected

/// Engine speed in words. A reading too old is unavailable.
private struct LiveWords: View {
    let live: LiveCar
    @State private var now = Date.now
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isCentered) private var isCentered

    var body: some View {
        let rpm = live.engine.reading(at: max(now, .now))
        VStack(alignment: isCentered ? .center : .leading, spacing: 4) {
            if let rpm {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(Int(rpm))")
                        .font(Face.verdict.font(size: Face.verdict.scaledSize(typeSize)))
                        .tracking(-0.6)
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink)
                    Prose("rpm").foregroundStyle(Palette.subtext)
                }
            } else {
                Prose("Engine speed unavailable", .verdict).foregroundStyle(Palette.ink)
            }
            Prose(line(rpm)).foregroundStyle(Palette.subtext)
            if live.isDemo { Prose("Demo readings, not from a car", .label).foregroundStyle(Palette.zoneCaution) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.engine")
        .task(id: live.engine.at) {
            guard live.engine.at != nil else { return }
            try? await Task.sleep(for: .seconds(EngineGauge.lifetime + 0.05))
            if !Task.isCancelled { now = .now }
        }
    }

    private func line(_ rpm: Double?) -> String {
        guard let rpm else { return "The adapter is connected. The car isn't saying." }
        return rpm > 0 ? "Connected, engine running" : "Connected, engine off"
    }
}

/// Speed, coolant and fuel. Quiet, and each unavailable when the car does not say.
private struct LiveReadings: View {
    let live: LiveCar
    let units: UnitConverter
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var now = Date.now
    private var isStale: Bool { live.engine.at != nil && live.engine.reading(at: max(now, .now)) == nil }

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            one("Speed", live.speed.map { units.speed($0) })
            one("Coolant", live.coolant.map { units.temperature($0) })
            one("Fuel", live.fuel.map { "\($0)%" })
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: live.engine.at) {
            guard live.engine.at != nil else { return }
            try? await Task.sleep(for: .seconds(EngineGauge.lifetime + 0.05))
            if !Task.isCancelled { now = .now }
        }
    }

    private func one(_ name: String, _ value: String?) -> some View {
        let shown = isStale ? nil : value
        return VStack(alignment: .leading, spacing: 2) {
            Text(shown ?? Reading.unavailable)
                .font(shown == nil ? Face.label.font(size: Face.label.scaledSize(typeSize)) : Face.name.font(size: Face.name.scaledSize(typeSize)))
                .monospacedDigit()
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(shown == nil ? Palette.subtext : Palette.ink)
                .frame(minHeight: typeSize.isAccessibilitySize ? nil : 30, alignment: .bottomLeading)
            Prose(name, .label).foregroundStyle(Palette.subtext)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(shown ?? Reading.unavailable)
    }
}

// MARK: - No car yet

struct FirstLaunch: View {
    let model: AppModel
    let plan: WidePlan
    let insets: EdgeInsets
    let enter: () -> Void
    let sample: () -> Void
    @State private var look = ScaleLook.start
    @State private var arrived = false
    @State private var car = try? SampleCar.load()
    @State private var showsReadings = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.capsuleRoom) private var capsuleRoom

    var body: some View {
        let height = plan.isWide ? plan.primary.height : plan.size.height
        let unit = HeroMetrics(width: plan.stage, height: plan.size.height, isLargeText: typeSize.isAccessibilitySize, reduceMotion: reduceMotion,
                               isLettered: false, rest: 0, pane: plan.isWide ? height : nil, reserve: 150).unit
        let stage = 288 * unit
        let top = plan.isWide ? max(0, (height - stage - 130) / 2) : 0
        PanePage(plan: plan, insets: insets, top: top, lightAt: top + 170 * unit, unit: unit,
                 lead: 12, centers: true, foot: plan.isWide ? capsuleRoom : 0) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .top) {
                    StageScale(look: look, unit: unit)
                    SampleBay(unit: unit)
                        .mask { Rectangle().scaleEffect(x: arrived || reduceMotion ? 1 : 0).animation(Motion.calm(Motion.trace, reduceMotion), value: arrived) }
                        .offset(y: 208 * unit)
                }
                .frame(maxWidth: .infinity)
                .frame(height: stage, alignment: .top)
                VStack(alignment: plan.isWide ? .center : .leading, spacing: 6) {
                    Prose("Know what your car is telling you", .verdict)
                        .foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Prose("Plug in an adapter, scan, and get a straight answer.")
                        .foregroundStyle(Palette.subtext)
                }
                .multilineTextAlignment(plan.isWide ? .center : .leading)
                .frame(maxWidth: .infinity, alignment: plan.isWide ? .center : .leading)
                .padding(.horizontal, Measure.margin)
                .padding(.bottom, 20)
            }
            .frame(maxWidth: plan.isWide ? nil : plan.column)
        } band: {
            EmptyView()
        } answer: {
            VStack(spacing: 4) {
                Button("Connect an adapter") { model.connects = true }
                    .buttonStyle(MainButtonStyle())
                    .accessibilityIdentifier("first.connect")
                    .cascade(0, arrived)
                    .clearOfCapsule(whole: true)
                ways.cascade(1, arrived).clearOfCapsule()
            }
            .padding(.horizontal, Measure.margin)
        } rows: {
            shows
                .padding(.horizontal, Measure.margin)
                .padding(.top, plan.kind == .stacked ? -26 : 0)
                .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .endsAboveCapsule(true, leaving: plan.isWide ? 0 : TabCapsule.room)
        .fullScreenCover(isPresented: $showsReadings) {
            if let car { SampleAdvancedView(car: car).environment(\.isSampleCar, true).testContainer() }
        }
        .task {
            guard !reduceMotion else {
                look = .resting
                arrived = true
                return
            }
            try? await Task.sleep(for: .milliseconds(30))
            withAnimation(.easeOut(duration: 0.6)) { look.drawn = 1 }
            arrived = true
        }
    }

    /// Two ways in without an adapter, on one line.
    private var ways: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            way("Enter my car", "first.enter", enter)
            if !typeSize.isAccessibilitySize { Palette.rule.frame(width: 1, height: 22).accessibilityHidden(true) }
            way("Read a VIN", "first.vin") {
                EnterCar.readsVINNext = true
                enter()
            }
        }
    }

    private func way(_ title: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Prose(title).foregroundStyle(Palette.link)
                .frame(maxWidth: .infinity, minHeight: Measure.target)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier(id)
    }

    /// What a scan gives, from the sample the app ships, each line saying it is one.
    @ViewBuilder private var shows: some View {
        if let car {
            HomePart(title: "What you get", index: 2, arrived: arrived) { isSeen in
                VStack(spacing: 0) {
                    MarkRow(title: car.result.safetyRating.title, detail: car.result.safetyMeaning ?? "A verdict in plain words", tag: "Sample", action: sample) {
                        SinceDial(then: .insufficientData, now: car.result.safetyRating, isOn: isSeen, width: 64)
                    }
                    .accessibilityIdentifier("first.sample")
                    .clearOfCapsule()
                    if let code = car.result.codes.first {
                        MarkRow(title: code.code, detail: car.result.codeDescription(code), tag: "Sample", action: sample) {
                            RulerMark(isOn: isSeen, isPressed: false, lit: (car.result.codes.count, Palette.zone(car.result.safetyRating))).frame(width: 64)
                        }
                        .accessibilityIdentifier("first.code")
                        .clearOfCapsule()
                    }
                    if let reading = car.advanced.readings.first(where: { $0.value != nil }), let value = reading.value {
                        MarkRow(title: reading.name, detail: "\(value.formatted()) \(reading.unit ?? ""), and the rest it reports", tag: "Sample", action: { showsReadings = true }) {
                            RulerMark(isOn: isSeen, isPressed: false, isLive: isSeen).frame(width: 64)
                        }
                        .accessibilityIdentifier("first.reading")
                        .clearOfCapsule()
                    }
                }
            }
        } else {
            TextLink("No adapter yet? See a sample car", action: sample).accessibilityIdentifier("first.sample")
        }
    }
}

private extension ScaleLook {
    /// An idle scale. It shows no car and no reading, and names its three answers, as it does for
    /// a car that has not been scanned.
    static let resting = ScaleLook.verdict(nil)

    static let start: ScaleLook = {
        var look = resting
        look.drawn = 0
        return look
    }()
}
