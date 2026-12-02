//
//  HomeStory.swift
//  ClearDrive
//
//  What Home tells about one car under its verdict, in parts: what can be read from it, what is
//  different since the scan before, what it needs, what is under the hood and what is kept. Every
//  line is something recorded. What is not recorded says so, and nothing is looked up from here.
//

import SwiftUI

// MARK: - In words

/// Every sentence Home can say, from what is kept on the phone.
enum HomeWording {
    struct Line: Equatable {
        var title: String
        var detail: String
    }

    static func day(_ date: Date) -> String { CarHealth.day(date, style: .abbreviated) }

    // MARK: Advanced

    /// Under "Live data".
    static func live(isLive: Bool, scan: ScanResult?) -> String {
        if isLive { return "Reading now" }
        return scan.map { "From the scan, \(day($0.timestamp))" } ?? "Nothing read yet"
    }

    /// Under "Codes and tests".
    static func codes(_ scan: ScanResult?) -> String {
        scan.map(ScanTimeline.codeLine) ?? "Nothing read yet"
    }

    /// The adapter as a sentence of its own.
    static func adapter(_ state: OBDConnectionState, isLive: Bool) -> (line: String, action: String, isConnected: Bool) {
        let words = AdapterLine.of(state, isLive: isLive)
        let isReady = isLive || state == .ready
        return switch words.line {
        case "Looking nearby": ("Looking for an adapter", words.action, isReady)
        default: ("Adapter \(words.line.prefix(1).lowercased() + words.line.dropFirst())", words.action, isReady)
        }
    }

    // MARK: Since the scan before

    /// Nil without a scan. `pair` is nil when there is no earlier scan it can be set against.
    static func since(_ scan: ScanResult?, pair: ScanPair?, scanCount: Int) -> Line? {
        guard let scan else { return nil }
        guard let pair else {
            return scanCount > 1 ? Line(title: "Nothing to set it against", detail: "The scans before it were read in another way")
                : Line(title: "The first scan of this car", detail: day(scan.timestamp))
        }
        let then = day(pair.then.timestamp), now = day(pair.now.timestamp)
        var detail = then == now ? "Two scans on \(now)" : "\(then) to \(now)"
        if let cleared = pair.clearedOn { detail += ". Codes were cleared \(day(cleared))" }
        return Line(title: changes(pair), detail: detail)
    }

    /// What is different between two scans, as they found it. Never "fixed".
    static func changes(_ pair: ScanPair) -> String {
        if pair.codes.isEmpty {
            return ScanPair.couldLook(pair.then) && ScanPair.couldLook(pair.now) ? "No codes, same as before" : "No codes reported, and one scan could not tell"
        }
        if pair.codes.allSatisfy({ $0.state == .stillThere }) {
            return pair.codes.count == 1 ? "\(pair.codes[0].code) is still there" : "The same \(pair.codes.count) codes as before"
        }
        var order: [String] = [], groups: [String: [String]] = [:]
        for line in pair.codes {
            let words = switch line.state {
            case .firstFound, .couldNotTellThen: "found this time"
            case .foundAgain: "found again"
            case .stillThere: "still there"
            case .notFoundThisTime: "not found this time"
            case .couldNotTellNow: "could not be checked this time"
            }
            if groups[words] == nil { order.append(words) }
            groups[words, default: []].append(line.code)
        }
        return order.map { words in
            let codes = groups[words] ?? []
            return (codes.count > 2 ? "\(codes.count) codes" : codes.joined(separator: " and ")) + " " + words
        }.joined(separator: ", ")
    }

    // MARK: What it needs

    /// The oil figure, under a name that says what it counts. Due only by the owner's own interval.
    static func oil(_ saved: SavedVehicle, _ units: UnitConverter) -> (name: String, value: String, caption: String, isAsking: Bool) {
        let oil = saved.oilFigure(units), byOwner = "By your interval"
        let due = ServiceReminder.list(for: saved, currentMileage: saved.currentMileage).first { $0.type == .oilChange }?.due
        return switch due {
        case .ok(_?, _), .dueSoon(_?, _): ("Oil change due in", oil.value, byOwner, oil.isAsking)
        case .ok(nil, _), .dueSoon(nil, _): ("Oil change due", oil.value, byOwner, oil.isAsking)
        case .overdue(_?, _): ("Oil change overdue by", oil.value, byOwner, oil.isAsking)
        default: ("Oil change", oil.value, oil.caption, oil.isAsking)
        }
    }

    /// From the last saved answer only. Nothing is asked from Home.
    static func recalls(_ snapshot: RecallsSnapshot?, vehicle: VehicleInfo) -> Line {
        guard ![vehicle.year, vehicle.make, vehicle.model].contains(where: { $0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            return Line(title: "Recalls unavailable", detail: "The year, make or model is missing")
        }
        guard let snapshot else { return Line(title: "Recalls not checked yet", detail: "Check for this model and year") }
        let checked = "Checked \(day(snapshot.retrievedAt)). A VIN check says whether one is yours"
        switch snapshot.records.count {
        case 0: return Line(title: "No recalls listed for this model and year", detail: checked)
        case 1: return Line(title: "1 recall listed for this model and year", detail: checked)
        default: return Line(title: "\(snapshot.records.count) recalls listed for this model and year", detail: checked)
        }
    }

    // MARK: Under the hood

    static func readings(_ health: CarHealth?) -> String {
        guard let health else { return "No scans yet" }
        let have = RecordedReadings.list(health).filter { !$0.isEmpty }.count
        let words = have == 0 ? "No scan recorded one" : have == 1 ? "From 1 scan" : "From \(have) scans"
        return health.isTest ? "\(words), test data" : words
    }

    static func readiness(_ list: ReadinessChecklist?) -> String {
        guard let list else { return "Nothing recorded yet" }
        return list.isSynthetic ? "\(list.title), test data" : list.title
    }

    // MARK: What is kept

    static func health(_ health: CarHealth?) -> String {
        guard let health else { return "Not scanned yet" }
        return health.isTest ? "\(health.countLine), test data" : health.countLine
    }

    static func logbook(_ entries: [LogEntry]) -> String {
        guard let last = entries.first else { return "Nothing logged yet" }
        return "\(last.category.title), \(day(last.date))"
    }

    static func service(_ saved: SavedVehicle) -> String {
        guard let last = saved.serviceHistory.max(by: { $0.date < $1.date }) else { return "Nothing logged yet" }
        return "\(last.type.title), \(day(last.date))"
    }

    static func lastScan(_ scan: ScanResult) -> String { "\(ScanTimeline.codeLine(scan)). Report, PDF and questions" }
}

// MARK: - What Home opens

enum HomePage: String, Identifiable, Hashable {
    case live, codes, compare, recalls, readings, readiness, logbook, service
    var id: Self { self }

    /// These take the whole screen; the others are pages over it.
    var isFull: Bool { self == .live || self == .codes || self == .compare }
}

/// Opens Home's pages, each out of the part that was touched.
struct HomePages: ViewModifier {
    @Binding var open: HomePage?
    let model: AppModel
    let subject: CarSubject
    let zoom: Namespace.ID
    @EnvironmentObject private var store: VehicleStore
    @EnvironmentObject private var obd: OBDManager
    @EnvironmentObject private var api: APIClient
    @Environment(\.carPhotos) private var photos

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: part(full: true)) { page in
                full(page)
                    .environmentObject(store).environmentObject(obd).environmentObject(api)
                    .environment(\.carPhotos, photos)
                    .appDark()
                    .testContainer()
                    .navigationTransition(.zoom(sourceID: page, in: zoom))
            }
            .sheet(item: part(full: false)) { page in
                sheet(page)
                    .environmentObject(store).environmentObject(obd).environmentObject(api)
                    .environment(\.carPhotos, photos)
                    .appDark()
                    .presentationBackground(Palette.page)
                    .presentationCornerRadius(28)
                    .presentationDragIndicator(.visible)
                    .navigationTransition(.zoom(sourceID: page, in: zoom))
            }
    }

    private func part(full: Bool) -> Binding<HomePage?> {
        Binding { open?.isFull == full ? open : nil } set: { new in
            if new != nil || open?.isFull == full { open = new }
        }
    }

    @ViewBuilder private func full(_ page: HomePage) -> some View {
        switch page {
        case .compare:
            if let scan = subject.scan, let before = ScanPair.partner(of: scan, in: store.scanHistory) {
                CompareScansView(before, scan, history: store.scanHistory, clears: subject.saved?.codeClears.map(\.date) ?? [])
            }
        default:
            HomeAdvanced(page: page == .codes ? .codes : .live, model: model, vehicle: subject.vehicle, scan: subject.scan)
        }
    }

    @ViewBuilder private func sheet(_ page: HomePage) -> some View {
        if let car = subject.saved {
            switch page {
            case .service: ServiceFormSheet(form: .service, car: car, odometer: model.live?.odometer)
            default:
                NavigationStack {
                    switch page {
                    case .recalls: RecallsView(car: car)
                    case .logbook: LogbookView(car: car)
                    case .readings: ReadingsOverTimeView(carID: car.id)
                    default: ReadinessChecklistView(carID: car.id)
                    }
                }
                .sheetRoot()
            }
        }
    }
}

/// Advanced, opened on the page that was asked for, on the adapter's readings or the saved scan's.
private struct HomeAdvanced: View {
    let page: AdvancedSession.Page
    let model: AppModel
    let vehicle: VehicleInfo
    let scan: ScanResult?
    @EnvironmentObject private var obd: OBDManager
    @EnvironmentObject private var store: VehicleStore
    @State private var session: AdvancedSession?

    var body: some View {
        if let session {
            AdvancedPages(session: session, isScanning: model.session.isBusy,
                          isScanFromThisSession: scan.map { model.savedThisSession.contains($0.id) } ?? false,
                          onCodesCleared: { store.recordCodesCleared(vehicle, at: $0) })
        } else {
            AdvancedLook.background.graphite().onAppear {
                let new = AdvancedSession(link: obd, scan: scan, kept: scan.flatMap { AdvancedStore.shared.load($0.id) }, catalog: .shared ?? .empty)
                new.page = page
                session = new
            }
        }
    }
}

// MARK: - Parts

nonisolated enum CapsuleLine {
    /// A thing too tall to wait for is there with this much of it.
    static let most: CGFloat = 132
    /// What scrolls goes out over this much, down to the capsule's own ground.
    static let fade: CGFloat = 24
    /// As far down a row as its first words go.
    static let words: CGFloat = 36

    /// 1 once its first words are whole above where the page goes out, 0 before: a row fades out under
    /// its words and never through them, and a heading is there with the first words of what it names.
    static func begun(end: CGFloat, page: CGFloat) -> Double { end <= page - fade + 1 ? 1 : 0 }

    /// 1 once it ends above the end of what scrolls, 0 while it would be cut there. One or the other:
    /// a page that comes to rest with a thing a point or two short of clear must not leave it half
    /// there, where a button reads as one that cannot be pressed. The last 3 points are under the shade.
    static func shown(end: CGFloat, height: CGFloat) -> Double { height - end >= -3 ? 1 : 0 }

    static func shown(_ proxy: GeometryProxy, lead: CGFloat, zone: CGFloat) -> Double {
        // Nothing is over what scrolls.
        guard zone > 0 else { return 1 }
        guard let page = proxy.bounds(of: .scrollView) else { return 1 }
        let frame = proxy.frame(in: .scrollView)
        return shown(end: frame.minY + min(frame.height, most) + lead, height: page.height)
    }
}

extension View {
    /// Goes out as it comes to the top of the page, so nothing is read through the clock, and is there
    /// only once it is whole above the capsule, with room for `lead` more under it.
    func clearOfClock(lead: CGFloat = 0) -> some View { modifier(ClearOfClock(lead: lead)) }

    /// There once its first words are, with room for `lead` more under them, and going out into the
    /// capsule's ground. `whole` is for what would read as something else if it were cut: a button.
    func clearOfCapsule(lead: CGFloat = 0, whole: Bool = false, isOn: Bool = true) -> some View {
        modifier(ClearOfCapsule(lead: lead, whole: whole, isOn: isOn))
    }
}

private struct ClearOfClock: ViewModifier {
    let lead: CGFloat
    @Environment(\.capsuleZone) private var zone

    func body(content: Content) -> some View {
        content.visualEffect { [lead, zone] content, proxy in
            content.opacity(Double(Motion.ramp(proxy.frame(in: .scrollView).minY, -24, 2)) * CapsuleLine.shown(proxy, lead: lead, zone: zone))
        }
    }
}

private struct ClearOfCapsule: ViewModifier {
    let lead: CGFloat
    let whole: Bool
    let isOn: Bool
    @Environment(\.capsuleMargin) private var margin
    @ScaledMetric(relativeTo: .body) private var words = CapsuleLine.words

    func body(content: Content) -> some View {
        content.visualEffect { [lead, whole, isOn, margin, words] content, proxy in
            guard isOn, let margin, let page = proxy.bounds(of: .scrollView) else { return content.opacity(1) }
            // In this thing's own place. What the page leaves free at its end is not counted in it.
            let line = page.maxY + margin
            if whole { return content.opacity(CapsuleLine.shown(end: min(proxy.size.height, CapsuleLine.most) + lead, height: line)) }
            // A heading's own height, and the first words under it.
            let height = lead > 0 ? proxy.size.height + lead * words / CapsuleLine.words : min(proxy.size.height, words)
            return content.opacity(CapsuleLine.begun(end: height, page: line))
        }
    }
}

/// A part of Home, under its name. The name comes in from the side as the part is first seen.
struct HomePart<Content: View>: View {
    let title: String
    let index: Int
    let arrived: Bool
    @ViewBuilder var content: (_ isSeen: Bool) -> Content
    @State private var isSeen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SubHeading(title)
                // With something of what it names.
                .clearOfClock(lead: 58)
                .offset(x: isSeen || reduceMotion ? 0 : -6)
                .animation(Motion.calm(Motion.arrive, reduceMotion), value: isSeen)
            content(isSeen || reduceMotion)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 30)
        .cascade(index, arrived)
        .onScrollVisibilityChange(threshold: 0.2) { if $0 { isSeen = true } }
    }
}

/// Two things side by side, one above the other where the words need the line.
struct HomePair<Content: View>: View {
    var spacing: CGFloat = 20
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 18)) : AnyLayout(HStackLayout(alignment: .top, spacing: spacing))
        layout { content }.fixedSize(horizontal: false, vertical: true)
    }
}

/// A door: its name, and what is behind it now. What it has to show, if anything, is over them.
struct HomeDoor<Mark: View>: View {
    let title: String
    let detail: String
    /// Said by VoiceOver after the name.
    var spoken: String?
    var face: Face = .strong
    let action: () -> Void
    @ViewBuilder var mark: (_ isPressed: Bool) -> Mark

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Prose(title, face).foregroundStyle(Palette.ink)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .foregroundStyle(Palette.link)
                        .accessibilityHidden(true)
                }
                Prose(detail, .label).foregroundStyle(Palette.subtext)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(Style(mark: mark))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, spoken].compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(detail)
        .accessibilityAddTraits(.isButton)
    }

    private struct Style: ButtonStyle {
        @ViewBuilder var mark: (Bool) -> Mark

        func makeBody(configuration: Configuration) -> some View {
            VStack(alignment: .leading, spacing: 9) {
                mark(configuration.isPressed).accessibilityHidden(true)
                configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
            }
            .padding(.vertical, 8)
            .frame(minHeight: Measure.target, alignment: .top)
            .contentShape(.rect)
            .scaleEffect(configuration.isPressed ? 0.975 : 1, anchor: .leading)
            .animation(Motion.press, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in if pressed { Feedback.play(.press) } }
        }
    }
}

/// A figure under its name, as the car's own page shows it.
struct HomeFigure: View {
    let name: String
    let value: String
    var caption = ""
    /// The figure is something to do.
    let isLink: Bool
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Prose(name, .label).foregroundStyle(Palette.subtext)
                Text(value)
                    .font(Face.name.font(size: Face.name.scaledSize(typeSize)))
                    .tracking(-0.3)
                    .monospacedDigit()
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(isLink ? Palette.link : Palette.ink)
                if !caption.isEmpty { Prose(caption, .label).foregroundStyle(Palette.subtext) }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: Measure.target, alignment: .topLeading)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .combine)
    }
}

/// A fact that opens what it came from: a sentence, then where it is from.
struct HomeFact: View {
    let title: String
    let detail: String
    var face: Face = .strong
    var prepare: (() -> Void)?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Prose(title, face).foregroundStyle(Palette.ink)
                    Prose(detail, .label).foregroundStyle(Palette.subtext)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .foregroundStyle(Palette.tick)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 6)
            .frame(minHeight: Measure.target)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle(feedback: .row, prepare: prepare))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// A line with what it has to show at the left, if anything, and what kind of thing it is at the right.
struct MarkRow<Mark: View>: View {
    let title: String
    let detail: String
    var tag: String?
    let action: () -> Void
    @ViewBuilder var mark: Mark
    @Environment(\.dynamicTypeSize) private var typeSize

    static var markWidth: CGFloat { 64 }

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        VStack(spacing: 0) {
            Hairline()
            Button(action: action) {
                Group(subviews: mark) { marks in
                    let shows = !isLarge && !marks.isEmpty
                    HStack(spacing: 16) {
                        if shows { marks.frame(width: Self.markWidth).accessibilityHidden(true) }
                        VStack(alignment: .leading, spacing: 1) {
                            let line = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                            line {
                                Prose(title, .strong).foregroundStyle(Palette.ink).frame(maxWidth: .infinity, alignment: .leading)
                                if let tag { Prose(tag, .labelStrong).foregroundStyle(Palette.zoneCaution) }
                            }
                            Prose(detail, .label).foregroundStyle(Palette.subtext)
                        }
                        .multilineTextAlignment(.leading)
                        .modifier(Indented(by: shows ? Self.markWidth + 16 : 0))
                    }
                }
                .padding(.vertical, 11)
                .frame(minHeight: Measure.target)
                .contentShape(.rect)
            }
            .buttonStyle(RowPress(feedback: .row))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
        }
    }
}

// MARK: - Marks

// Home's doors were once each under a strip of ticks. Their words say all of it, so these show
// nothing; they stay for the rows that still name them.

struct VINMark: View { var body: some View { EmptyView() } }

struct PortMark: View { var body: some View { EmptyView() } }

struct RulerMark: View {
    let isOn: Bool
    let isPressed: Bool
    var isLive = false
    var lit: (count: Int, color: Color)?
    var delay = 0.0
    var body: some View { EmptyView() }
}

struct MonthMark: View {
    let months: Set<Int>
    let isOn: Bool
    var isPressed = false
    var body: some View { EmptyView() }
}

struct ReadyMark: View {
    let checks: [Bool]
    let isOn: Bool
    var isPressed = false
    var body: some View { EmptyView() }
}

/// Ticks in a row, as on the scale: every fifth is long. Each grows as the front passes it.
nonisolated struct RulerTicks: Shape {
    var drawn: Double = 1
    /// Lit only up to here, 0 to 1, and from there back by `tail`.
    var upTo: Double = 1
    var tail: Double = 1
    /// Only the first so many.
    var count: Int?

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(drawn, upTo) }
        set { drawn = newValue.first; upTo = newValue.second }
    }

    static let step: CGFloat = 6
    static func number(in width: CGFloat) -> Int { max(2, Int(width / step) + 1) }

    func path(in rect: CGRect) -> Path {
        Path { path in
            let number = Self.number(in: rect.width), gap = rect.width / CGFloat(number - 1)
            for index in 0..<min(number, count ?? number) {
                let place = Double(index) / Double(number - 1)
                guard place <= upTo, place >= upTo - tail else { continue }
                let grown = min(max((drawn * 1.3 - place) / 0.3, 0), 1)
                guard grown > 0 else { continue }
                let height = (index % 5 == 0 ? rect.height : rect.height * 0.5) * CGFloat(grown), x = rect.minX + gap * CGFloat(index)
                path.move(to: CGPoint(x: x, y: rect.maxY))
                path.addLine(to: CGPoint(x: x, y: rect.maxY - height))
            }
        }
    }
}

/// Two verdicts on one small scale: the earlier a gray needle, the later one swings from it.
struct SinceDial: View {
    let then: SafetyRating
    let now: SafetyRating
    let isOn: Bool
    var width: CGFloat = 108
    @State private var hasSwung = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var unit: CGFloat { width / ScaleMeasure.width }
    private static let line = StrokeStyle(lineWidth: 5, lineCap: .round)

    var body: some View {
        let before = VerdictScale.needleAngle(for: then), after = VerdictScale.needleAngle(for: now)
        ZStack {
            ForEach(VerdictScale.zones, id: \.self) { zone in
                Arc(range: VerdictScale.range(zone) ?? 0...0, unit: unit)
                    .stroke(Palette.trackLine.mix(with: .white, by: 0.06), style: Self.line)
                if zone == now {
                    Arc(range: VerdictScale.range(zone) ?? 0...0, unit: unit)
                        .stroke(Palette.zone(zone), style: Self.line)
                        .opacity(hasSwung ? 1 : 0)
                }
            }
            if let before { needle(before, Palette.tick) }
            if let after { needle(hasSwung ? after : before ?? ScaleMeasure.rest, Palette.ink) }
        }
        .frame(width: width, height: ScaleMeasure.height * unit)
        // Only as tall as the arc and its needles.
        .padding(.top, -42 * unit)
        .padding(.bottom, -126 * unit)
        .accessibilityHidden(true)
        .onChange(of: isOn, initial: true) { _, on in
            guard on, !hasSwung else { return }
            guard !reduceMotion else {
                hasSwung = true
                return
            }
            withAnimation(Motion.needle.delay(0.2)) { hasSwung = true }
        }
    }

    private func needle(_ angle: Double, _ color: Color) -> some View {
        Capsule().fill(color)
            .frame(width: 3, height: 74 * unit)
            .offset(y: -(ScaleMeasure.radius - 33) * unit)
            .rotationEffect(.degrees(angle - 270))
            .position(x: ScaleMeasure.center.x * unit, y: ScaleMeasure.center.y * unit)
    }

    /// One zone, clear of the next by what its round ends need.
    private nonisolated struct Arc: Shape {
        let range: ClosedRange<Double>
        let unit: CGFloat

        func path(in rect: CGRect) -> Path {
            Path {
                $0.addArc(center: CGPoint(x: ScaleMeasure.center.x * unit, y: ScaleMeasure.center.y * unit), radius: ScaleMeasure.radius * unit,
                          startAngle: .degrees(range.lowerBound + 2.2), endAngle: .degrees(range.upperBound - 2.2), clockwise: false)
            }
        }
    }
}

/// How far into the owner's interval the car is. The bar runs out to where it is.
struct IntervalBar: View {
    let share: Double
    let isOverdue: Bool
    let isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        LitBar(share: share, color: isOverdue ? Palette.zoneStop : Palette.zoneOK)
            .mask(alignment: .leading) {
                Rectangle().scaleEffect(x: isOn || reduceMotion ? 1 : 0.02, anchor: .leading)
                    .animation(reduceMotion ? nil : Motion.roll.delay(0.1), value: isOn)
            }
    }
}

/// Every scan of the car where it stands between the first one and today, one mark each: how tall
/// and what color is its verdict. A scan that could not judge is a short gray one. Nothing is drawn
/// past today.
struct ScansMark: View {
    let points: [CarHealth.Point]
    let isOn: Bool
    var isPressed = false
    var today = Date.now
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    static let most = 40

    static func height(_ rating: SafetyRating) -> CGFloat {
        switch rating {
        case .safe: 14
        case .caution: 24
        case .critical: 34
        case .insufficientData: 7
        }
    }

    /// Where a scan is between the first and today, 0 to 1. One scan of today is at today.
    static func place(_ date: Date, from first: Date, to today: Date) -> Double {
        let span = today.timeIntervalSince(first)
        return span > 0 ? min(max(date.timeIntervalSince(first) / span, 0), 1) : 1
    }

    var body: some View {
        let shown = Array(points.suffix(Self.most)), first = shown.first?.date ?? today
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { proxy in
                // From the first scan to today.
                Capsule().fill(Palette.trackLine).frame(height: 3).offset(y: proxy.size.height - 3)
                ForEach(Array(shown.enumerated()), id: \.offset) { index, point in
                    let place = Self.place(point.date, from: first, to: today), height = Self.height(point.rating)
                    Capsule()
                        .fill(Palette.zone(point.rating))
                        .frame(width: 5, height: height)
                        .scaleEffect(y: isOn ? (isPressed ? 1.1 : 1) : 0.03, anchor: .bottom)
                        .animation(reduceMotion ? nil : Motion.settle.delay(isPressed ? 0 : 0.5 * place + 0.08), value: isOn)
                        .animation(Motion.press, value: isPressed)
                        .position(x: 2.5 + (proxy.size.width - 5) * place, y: proxy.size.height - 8 - height / 2)
                }
            }
            .frame(height: 44)
            HStack {
                if shown.count > 1 { Text(HomeWording.day(first)) }
                Spacer(minLength: 8)
                Text("Today")
            }
            .font(.caption)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(Palette.subtext)
        }
        .padding(.bottom, 4)
    }
}
