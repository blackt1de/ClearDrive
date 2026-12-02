//
//  HistoryScreen.swift
//  ClearDrive
//
//  Every scan, by month. Each is its car standing in the room's light with its verdict beside it, and
//  opens with the car going to its place over the report.
//

import SwiftUI

/// The scans as the screen shows them, worked out when they or the filter change.
@Observable
private final class HistoryList {
    private(set) var months: [HistoryMonth] = []
    private(set) var subjects: [UUID: CarSubject] = [:]
    private(set) var cars: [HistoryCar] = []
    /// Each scan that can be compared with the one before it, with that one.
    private(set) var partners: [UUID: ScanResult] = [:]
    private(set) var total = 0

    nonisolated deinit {}

    func update(_ store: VehicleStore, _ photos: CarPhotoStore, query: HistoryQuery) {
        let all = store.scanHistory
        total = all.count
        cars = HistoryCars.all(in: all)
        let found = HistorySearch.find(query, in: all)
        months = HistorySearch.months(found)
        let shown = found.map(\.scan)
        partners = Dictionary(shown.compactMap { scan in ScanPair.partner(of: scan, in: all).map { (scan.id, $0) } }, uniquingKeysWith: { a, _ in a })
        let garage = store.garage
        subjects = Dictionary(shown.map { ($0.id, CarSubject($0, garage: garage, photos: photos)) }, uniquingKeysWith: { a, _ in a })
    }
}

struct HistoryScreen: View {
    let model: AppModel
    let deck: CarDeck

    @EnvironmentObject private var store: VehicleStore
    @Environment(\.carPhotos) private var photos
    @Environment(\.openAdvanced) private var openAdvanced
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.foldGap) private var fold
    @Environment(\.capsuleRoom) private var capsuleRoom
    @State private var list = HistoryList()
    @State private var query = HistoryQuery()
    /// The scans picked to compare. Nil when not comparing.
    @State private var picked: [ScanResult]?
    @State private var compared: Compared?
    @FocusState private var isSearching: Bool
    @State private var asksToClear = false
    @State private var shown: ScanResult?
    /// A report made ready behind the list, so that opening it builds nothing.
    @State private var prepared: ScanResult?
    /// The report comes in as the car lands.
    @State private var isOpen = false
    /// The list is beside the report, so the report was not asked for.
    @State private var isPaired = false
    @State private var wasPut = false
    @State private var headerHeight: CGFloat = 64
    @State private var scroll = ScrollPosition()

    var body: some View {
        GeometryReader { proxy in
            let plan = WidePlan(proxy, isLargeText: typeSize.isAccessibilitySize, foldGap: fold)
            // A low container has no room for two pages side by side.
            let isPair = plan.isWide && !plan.isShort && list.total > 0
            let sides = sides(plan, isPair)
            ZStack(alignment: .topLeading) {
                page(min(sides.list.width, Measure.column))
                    .frame(width: sides.list.width)
                    .opacity(isOpen && !isPair ? 0 : 1)
                    .animation(isOpen && !isPair ? Motion.giveWay : Motion.takePlace, value: isOpen)
                    .outOfSight(isOpen && shown != nil && !isPair)
                    .allowsHitTesting(shown == nil || isPair)
                if let report = shown ?? prepared {
                    landing(report, size: sides.report.size)
                        .frame(width: sides.report.width)
                        .offset(x: sides.report.minX)
                    ResultsView(result: report, photos: photos, garageOffer: AnyView(OwnershipOffer(result: report)),
                                onAdvanced: openAdvanced.map { open in { open(AdvancedSubject(vehicle: report.vehicle, scan: report)) } },
                                showsDone: !isPair, buildsInSteps: true, onDone: close)
                        .environment(\.addToGarage, add)
                        .modifier(CarIsElsewhere(model: model, subject: list.subjects[report.id]))
                        .id(report.id)
                        .frame(width: isPair ? sides.report.width : nil)
                        .offset(x: sides.report.minX)
                        .opacity(isOpen && shown != nil ? 1 : shown == nil ? 0.011 : 0)
                        .outOfSight(shown == nil)
                        .zIndex(2)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .onChange(of: isPair && (isPaired || model.sight(.history).isFront), initial: true) { _, pair in paired(pair) }
            .onChange(of: list.months.first?.matches.first?.scan.id) { if isPair, isPaired { paired(true) } }
            .background { QuietRoom().ignoresSafeArea() }
        }
        .onChange(of: CarDeck.Key(store), initial: true) { refresh() }
        .onChange(of: query) { withAnimation(Motion.calm(Motion.arrive, reduceMotion)) { refresh() } }
        .onChange(of: isSearching) { _, typing in withAnimation(Motion.capsule) { model.tabs.set(.keyboard, typing, for: .history) } }
        .fullScreenCover(item: $compared) { pair in
            CompareScansView(pair.a, pair.b, history: store.scanHistory, clears: clears(of: pair.a))
                .testContainer()
        }
        .onChange(of: shown != nil && !isPaired) { _, open in withAnimation(Motion.capsule) { model.tabs.set(.results, open, for: .history) } }
        .onChange(of: model.sight(.history).reselected) {
            if shown != nil, !isPaired { close() } else { withAnimation(Motion.shot) { scroll.scrollTo(edge: .top) } }
        }
        .confirmationDialog("Clear all scan history?", isPresented: $asksToClear, titleVisibility: .visible) {
            Button("Clear history", role: .destructive) {
                Feedback.play(.delete)
                withAnimation(Motion.shot) { store.clearAllHistory() }
                CarData.forgetTraffic()
                query = HistoryQuery()
                picked = nil
                isOpen = false
                shown = nil
                prepared = nil
            }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text("Every saved scan is deleted from this phone. Your cars stay in the garage.")
        }
        #if DEBUG
        .task { await AppFixtures.drive(self) }
        #endif
    }

    private func refresh() { list.update(store, photos, query: query) }

    private struct Compared: Identifiable {
        let a: ScanResult, b: ScanResult
        var id: String { a.id.uuidString + b.id.uuidString }
    }

    private func clears(of scan: ScanResult) -> [Date] {
        store.garage.owner(of: scan.vehicle)?.codeClears.map(\.date) ?? []
    }

    // MARK: Two pages

    private func sides(_ plan: WidePlan, _ isPair: Bool) -> (list: CGRect, report: CGRect) {
        let whole = CGRect(origin: .zero, size: plan.size)
        guard isPair else { return (whole, whole) }
        // Over a level hinge the list needs less than the report does.
        guard plan.kind == .stacked else { return (plan.primary, plan.secondary) }
        let split = plan.size.width * 0.48
        return (CGRect(x: 0, y: 0, width: split, height: plan.size.height), CGRect(x: split, y: 0, width: plan.size.width - split, height: plan.size.height))
    }

    /// With room beside the list, the newest scan is there until another is chosen. Without it, a
    /// report nobody asked for does not cover the list.
    private func paired(_ pair: Bool) {
        isPaired = pair
        if pair, shown == nil, let scan = list.months.first?.matches.first?.scan, let subject = list.subjects[scan.id] {
            _ = ArrivalLog.isFirst(scan.id)
            wasPut = true
            shown = subject.illustrated(scan)
            isOpen = true
        } else if !pair, wasPut {
            wasPut = false
            isOpen = false
            shown = nil
        }
    }

    // MARK: The list

    private func page(_ column: CGFloat) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ScreenTitle(title: picked == nil ? "History" : "Compare two scans") {
                    if picked != nil {
                        TextLink("Cancel", tone: Palette.ink) { withAnimation(Motion.arrive) { picked = nil } }
                            .accessibilityIdentifier("history.compare.cancel")
                    } else if list.total > 0 { filter }
                }
                .padding(.top, 6)
                if let picked {
                    Prose(picked.isEmpty ? "Choose two scans of one car." : "Now choose the other one.")
                        .foregroundStyle(Palette.subtext)
                        .padding(.horizontal, Measure.margin)
                        .padding(.bottom, 8)
                }
                if list.total > 0, picked == nil { search }
                if list.total > 0, query.car != nil || query.rating != nil { filtered }
                if list.months.isEmpty { nothing }
                ForEach(list.months) { month in
                    SubHeading(month.title())
                        .padding(.horizontal, Measure.margin)
                        .padding(.top, 24)
                        .padding(.bottom, 8)
                        .clearOfCapsule(lead: 40)
                    ForEach(month.matches) { match in
                        if let subject = list.subjects[match.scan.id] { row(match, subject).clearOfCapsule() }
                    }
                }
            }
            .environment(\.readingWidth, column - Measure.margin * 2)
            .frame(width: column)
            .frame(maxWidth: .infinity)
            .hearsOutOfSight()
        }
        .scrollPosition($scroll)
        .scrollIndicators(.hidden)
        .hidesCapsule(model, .history)
        .endsAboveCapsule(model.sight(.history).isClear, leaving: capsuleRoom)
        .goesOutBeforeClock()
    }

    private func row(_ match: HistoryMatch, _ subject: CarSubject) -> some View {
        let scan = match.scan
        let isPicked = picked?.contains { $0.id == scan.id } ?? false
        return Button {
            if picked == nil { open(scan, subject) } else { pick(scan) }
        } label: {
            HStack(spacing: 14) {
                if picked != nil {
                    Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isPicked ? Palette.link : Palette.subtext)
                        .contentTransition(.symbolEffect(.replace))
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
                HistoryRow(scan: scan, subject: subject, found: found(match), model: model, isOpened: shown?.id == scan.id, isRead: isPaired && shown?.id == scan.id)
            }
            .contentShape(.rect)
        }
        .buttonStyle(RowPress(feedback: nil, prepare: { prepare(scan, subject) }))
        .contextMenu {
            if let partner = list.partners[scan.id] {
                Button("Compare with the scan before", systemImage: "arrow.left.arrow.right") { compared = Compared(a: partner, b: scan) }
            }
        }
        .padding(.horizontal, Measure.margin)
        .accessibilityIdentifier("history.row")
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityActions {
            if let partner = list.partners[scan.id] {
                Button("Compare with the scan before") { compared = Compared(a: partner, b: scan) }
            }
        }
        .task(id: subject.pictureKey) { await model.pictures.load(subject) }
        .transition(.opacity)
    }

    /// The line a word was found in, when the row does not already show why it is here.
    private func found(_ match: HistoryMatch) -> String? {
        for case .text(let text) in match.reasons { return text.replacingOccurrences(of: "\n", with: " ") }
        return nil
    }

    private func pick(_ scan: ScanResult) {
        guard var now = picked else { return }
        Feedback.play(.row)
        if let at = now.firstIndex(where: { $0.id == scan.id }) { now.remove(at: at) } else { now.append(scan) }
        withAnimation(Motion.settle) { picked = now }
        guard now.count == 2 else { return }
        compared = Compared(a: now[0], b: now[1])
        Task {
            try? await Task.sleep(for: .seconds(0.5))
            picked = nil
        }
    }

    private var search: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.subtext).accessibilityHidden(true)
            TextField("", text: $query.text, prompt: Text("Car, code or word").foregroundStyle(Palette.subtext))
                .font(Face.body.font(size: Face.body.scaledSize(typeSize)))
                .foregroundStyle(Palette.ink)
                .tint(Palette.link)
                .focused($isSearching)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .spokenField("Search your scans", value: query.text, hint: "A car, a code or a word from a report")
                .accessibilityIdentifier("history.search")
            if !query.text.isEmpty {
                Button { query.text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.subtext)
                        .frame(width: Measure.target, height: Measure.target)
                        .contentShape(.rect)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Clear the search")
            }
        }
        .frame(minHeight: Measure.target)
        .overlay(alignment: .bottom) { Hairline() }
        .overlay(alignment: .bottom) { LitLine(isOn: isSearching) }
        .padding(.horizontal, Measure.margin)
    }

    private var filter: some View {
        Menu {
            Picker("Car", selection: $query.car) {
                Text("All cars").tag(String?.none)
                ForEach(list.cars) { Text($0.name).tag(Optional($0.id)) }
            }
            Picker("Verdict", selection: Binding { query.rating?.rawValue ?? "" } set: { query.rating = SafetyRating(rawValue: $0) }) {
                Text("Every verdict").tag("")
                ForEach([SafetyRating.safe, .caution, .critical, .insufficientData], id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            Divider()
            if list.total > 1 {
                Button("Compare two scans", systemImage: "arrow.left.arrow.right") { withAnimation(Motion.arrive) { picked = [] } }
            }
            Button("Clear history", systemImage: "trash", role: .destructive) { asksToClear = true }
        } label: {
            Prose("Filter")
                .foregroundStyle(Palette.link)
                .frame(minWidth: Measure.target, minHeight: Measure.target, alignment: .trailing)
                .contentShape(.rect)
        }
        .accessibilityIdentifier("history.filter")
    }

    private var filtered: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Prose([list.cars.first { $0.id == query.car }?.name, query.rating?.title].compactMap { $0 }.joined(separator: ", "), .label)
                .foregroundStyle(Palette.subtext)
                .frame(maxWidth: .infinity, alignment: .leading)
            TextLink("Show all") {
                query.car = nil
                query.rating = nil
            }
        }
        .padding(.horizontal, Measure.margin)
    }

    @ViewBuilder private var nothing: some View {
        if list.total == 0 {
            HistoryEmpty(scan: {
                withAnimation(Motion.marker) { _ = model.tabs.select(.car) }
                model.wantsScan = true
            })
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Prose("Nothing matches", .verdict).foregroundStyle(Palette.ink)
                Prose("No saved scan has that.").foregroundStyle(Palette.subtext)
            }
            .padding(.horizontal, Measure.margin)
            .padding(.top, 44)
        }
    }

    // MARK: Opening

    /// Where the car will stand over the report, measured as the report itself does.
    private func landing(_ scan: ScanResult, size: CGSize) -> some View {
        let plan = WidePlan(size: size, isLargeText: typeSize.isAccessibilitySize, foldGap: fold)
        let column = plan.stage
        let subject = list.subjects[scan.id]
        let phase = subject.map { model.pictures.phase($0) } ?? .lettered
        let photo: VehiclePhoto? = if case .photo(let photo) = phase { photo } else { nil }
        let metrics = HeroMetrics(width: column, height: size.height, isLargeText: typeSize.isAccessibilitySize, reduceMotion: reduceMotion,
                                  isLettered: phase.isLettered, extra: HeroMetrics.extra(for: photo), rest: headerHeight,
                                  pane: plan.isWide ? plan.primary.height : nil)
        return VStack(spacing: 0) {
            CarHeader(vehicle: scan.vehicle, showsMark: !phase.isLettered, isEmpty: phase.isLettered && !metrics.isLargeText, isPinned: metrics.isPinned)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                .opacity(0)
            Color.clear
                .frame(width: HeroMetrics.slotWidth * metrics.unit, height: 2)
                .carPlace(.result, model.places)
                .offset(y: metrics.baseline - 2)
        }
        .padding(.top, metrics.paneTop)
        .environment(\.readingWidth, column - Measure.margin * 2)
        .frame(width: column)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func open(_ scan: ScanResult, _ subject: CarSubject) {
        guard shown == nil || (isPaired && shown?.id != scan.id) else { return }
        wasPut = false
        _ = ArrivalLog.isFirst(scan.id)
        Feedback.play(.row)
        if isPaired {
            // Its neighbor gives way where it stands.
            withAnimation(Motion.calm(Motion.takePlace, reduceMotion)) { shown = subject.illustrated(scan) }
            isOpen = true
            return
        }
        shown = subject.illustrated(scan)
        prepared = nil
        model.fly(subject, from: .scan(scan.id), to: .result, reduceMotion: reduceMotion)
        // The report comes in under the car, as the list's words go, so there is always a page.
        withAnimation(Motion.fade.delay(0.06)) { isOpen = true }
    }

    /// As the finger goes down, so that the report is there when it comes up.
    private func prepare(_ scan: ScanResult, _ subject: CarSubject) {
        guard shown == nil, picked == nil, prepared?.id != scan.id else { return }
        _ = ArrivalLog.isFirst(scan.id)
        prepared = subject.illustrated(scan)
        Task {
            // A finger that went on to scroll opened nothing.
            try? await Task.sleep(for: .seconds(2))
            if prepared?.id == scan.id { prepared = nil }
        }
    }

    func openFirst() { if let scan = list.months.first?.matches.first?.scan, let subject = list.subjects[scan.id] { open(scan, subject) } }

    func prepareFirst() { if let scan = list.months.first?.matches.first?.scan, let subject = list.subjects[scan.id] { prepare(scan, subject) } }

    func close() {
        guard let scan = shown else { return }
        wasPut = false
        if let subject = list.subjects[scan.id] { model.fly(subject, from: .result, to: .scan(scan.id), reduceMotion: reduceMotion) }
        withAnimation(Motion.giveWay) { isOpen = false } completion: { if !isOpen { shown = nil } }
    }

    private func add(_ result: ScanResult) {
        let saved = store.addToGarage(result)
        deck.update(store, photos)
        model.choose(saved.id)
        model.rollsIn = saved.id
        Feedback.play(.addedToGarage)
    }

    func filter(to model: String) { query.car = list.cars.first { $0.name.contains(model) }?.id }
}

/// No scans yet: the light the first one's car will stand in, and what to do.
private struct HistoryEmpty: View {
    let scan: () -> Void
    @State private var arrived = false
    @State private var showsSample = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.sight) private var sight
    @Environment(\.readingWidth) private var readingWidth
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        // What to do about it is seen without scrolling, on a phone on its side too.
        let unit: CGFloat = height == .compact ? 0.46 : typeSize.isAccessibilitySize ? 0.7 : min(max(0.8, (readingWidth + Measure.margin * 2) / ScaleMeasure.width), 1.2)
        VStack(alignment: .leading, spacing: 6) {
            // The light where the first one's car will stand.
            BayLight(unit: unit)
                .overlay {
                    Text(SampleBay.words)
                        .font(.system(size: 15 * unit))
                        .foregroundStyle(Palette.onWall)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 330 * unit, alignment: .bottom)
                .opacity(arrived || reduceMotion ? 1 : 0)
                .animation(Motion.fade, value: arrived)
                .accessibilityHidden(true)
                .padding(.horizontal, -Measure.margin)
            Prose("No scans yet", .verdict).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            Prose("Every scan you run is kept here, whichever car it is.").foregroundStyle(Palette.subtext)
            Button("Scan my car", action: scan)
                .buttonStyle(MainButtonStyle())
                .accessibilityIdentifier("history.scan")
                .padding(.top, 14)
                .cascade(0, arrived)
            AppRow(title: "See a sample car", detail: "A made-up scan, to see what is kept", leads: true) { showsSample = true }
                .accessibilityIdentifier("history.sample")
                .padding(.top, 14)
                .cascade(1, arrived)
            Hairline().cascade(1, arrived)
        }
        .padding(.horizontal, Measure.margin)
        .fullScreenCover(isPresented: $showsSample) { SampleCarView() }
        .onChange(of: sight?.isGone != true, initial: true) { _, isHere in if isHere { arrive() } }
    }

    private func arrive() {
        guard !arrived else { return }
        guard !reduceMotion else {
            arrived = true
            return
        }
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            arrived = true
        }
    }
}

/// The report's own car is not drawn while that same car is on its way to it.
private struct CarIsElsewhere: ViewModifier {
    let model: AppModel
    let subject: CarSubject?

    func body(content: Content) -> some View {
        content.environment(\.carIsElsewhere, subject != nil && model.isCarried(subject))
    }
}

private struct HistoryRow: View {
    let scan: ScanResult
    let subject: CarSubject
    /// The line a searched word was found in.
    var found: String?
    let model: AppModel
    /// Its report is being opened, so its car is the one carried.
    let isOpened: Bool
    /// Its report is beside the list.
    var isRead = false
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Where the words go under it there is room for more of it.
    private var carWidth: CGFloat { typeSize.isAccessibilitySize ? 196 : 116 }

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .center, spacing: 18))
        layout {
            picture
            VStack(alignment: .leading, spacing: 1) {
                let line = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                line {
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        ZoneTick(rating: scan.safetyRating)
                        Prose(scan.safetyRating.title, .strong).foregroundStyle(Palette.ink)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Prose(scan.timestamp.formatted(.dateTime.month(.abbreviated).day()), .label).foregroundStyle(Palette.subtext)
                }
                Prose(scan.vehicle.modelAndTrim, .label).foregroundStyle(Palette.ink)
                Prose(ScanTimeline.codeLine(scan), .label).foregroundStyle(Palette.subtext)
                if let found {
                    Text("Found in: \(found)")
                        .font(Face.label.font(size: Face.label.scaledSize(typeSize)))
                        .foregroundStyle(Palette.subtext)
                        .lineLimit(2)
                }
                if scan.isTestData { Prose("Test data", .label).foregroundStyle(Palette.zoneCaution) }
            }
            .multilineTextAlignment(.leading)
            .modifier(Indented(by: large ? 0 : carWidth + 18))
        }
        .padding(.vertical, 13)
        .background {
            if isRead {
                Palette.pressed
                    .padding(.horizontal, -Measure.margin)
                    .overlay(alignment: .leading) { Capsule().fill(Palette.zoneOK).frame(width: 3).padding(.vertical, 18).offset(x: -Measure.margin + 8) }
                    .transition(.opacity)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(scan.safetyRating.title), \(scan.vehicle.displayName), \(scan.timestamp.formatted(date: .long, time: .shortened)), \(ScanTimeline.codeLine(scan))\(scan.isTestData ? ", test data" : "")")
        .accessibilityAddTraits(isRead ? .isSelected : [])
    }

    private var picture: some View {
        RowCar(subject: subject, phase: model.pictures.phase(subject), width: carWidth)
            .overlay(alignment: .bottom) {
                Color.clear.frame(width: carWidth, height: 2).carPlace(.scan(scan.id), model.places)
            }
            .modifier(EmptyWhileCarried(model: model, subject: subject, isOn: isOpened))
    }
}
