//
//  ResultsView.swift
//  ClearDrive
//
//  One scan: the car under its scale, the verdict and the next step, then at most four rows
//  that carry their answers. Short parts open where they stand, the evidence opens its page,
//  and everything else in the report is together on one page.
//

import SwiftUI

struct ResultsView: View {
    let result: ScanResult
    /// Starts another scan. Nil where the screen behind cannot.
    let onScanAgain: (() -> Void)?
    let photos: CarPhotoStore
    /// A one-line offer under the plain answer, such as adding the car to the garage.
    let garageOffer: AnyView?
    /// Shows a plain "Advanced" row among the rows.
    let onAdvanced: (() -> Void)?
    /// Closes a report that is not presented. Nil dismisses.
    let onDone: (() -> Void)?
    /// Not beside the list it was opened from.
    var showsDone = true

    @EnvironmentObject private var vehicleStore: VehicleStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.foldGap) private var fold
    @Environment(\.sideRoom) private var sideRoom
    @Environment(\.isPresented) private var isPresented
    @Environment(\.sight) private var sight

    @Namespace private var zoom
    @State private var path: [ResultPage] = []
    /// Rows opened where they stand.
    @State private var opened: Set<ResultPage> = []
    @State private var sheet: ResultPage?
    @State private var messages: [ChatMessage] = []

    @State private var photo: VehiclePhoto.Phase = .loading
    /// The scan the photo was looked up for.
    @State private var looked: UUID?
    @State private var turn = PhotoTurn()
    @State private var clock: ArrivalClock
    @State private var carClock = 0.0
    /// The price rolls in once, with the first arrival.
    @State private var rollsPrice: Bool
    @State private var headerHeight: CGFloat = 64
    @State private var isAtTop = true
    @State private var isSavingPower = false
    @State private var tilt = TiltSource()

    @State private var addsPhoto = false
    @State private var carried: Carried?
    @State private var reviewFrame = FrameBox()
    @State private var heroFrame = FrameBox()

    #if DEBUG
    @State private var position = ScrollPosition()
    #endif

    /// How much of it has been made. Made ready unseen, it is made a frame at a time, so nothing that
    /// is moving waits for it.
    @State private var steps: Int

    /// What is made in which step. What is folded away comes last, a row of it at a time.
    private enum Step { static let wall = 1, hero = 2, words = 3, rows = 4, allRows = 5, folded = 6, all = 11 }

    init(result: ScanResult, onScanAgain: (() -> Void)? = nil, photos: CarPhotoStore = .shared,
         garageOffer: AnyView? = nil, onAdvanced: (() -> Void)? = nil, showsDone: Bool = true, buildsInSteps: Bool = false, onDone: (() -> Void)? = nil) {
        self.showsDone = showsDone
        _steps = State(initialValue: buildsInSteps ? 0 : Step.all)
        self.result = result
        self.onScanAgain = onScanAgain
        self.photos = photos
        self.garageOffer = garageOffer
        self.onAdvanced = onAdvanced
        self.onDone = onDone
        // The very first frame is already the arrival's, so nothing flashes.
        let arrives = !ArrivalLog.hasSeen(result.id) && !UIAccessibility.isReduceMotionEnabled
        _clock = State(initialValue: arrives ? ArrivalClock(seconds: 0) : .finished)
        _rollsPrice = State(initialValue: arrives)
    }

    private var vehicle: SavedVehicle? { vehicleStore.savedVehicles.vehicle(of: result) }
    private var previous: ScanResult? { ScanComparison.previous(to: result, in: vehicleStore.scanHistory) }
    private var ownerPhoto: URL? { VehiclePhoto.ownerPhoto(of: vehicle?.id, in: photos) }
    private var rest: [ResultPage] { result.rest(previous: previous, canScanAgain: onScanAgain != nil) }

    var body: some View {
        NavigationStack(path: $path) {
            Group { if steps >= Step.wall { home } else { Palette.page.ignoresSafeArea() } }
                .safeAreaPadding(.trailing, isPresented ? 0 : sideRoom)
                .toolbarVisibility(.hidden, for: .navigationBar)
                .navigationTitle("Scan results")
                .navigationDestination(for: ResultPage.self) { page in
                    ResultPageView(page: page, result: result, previous: previous, photo: photo,
                                   parts: page == .more ? rest : [], addPhoto: addPhoto) { sheet = $0 }
                        .navigationTransition(.zoom(sourceID: page, in: zoom))
                }
        }
        .environment(\.sideRoom, isPresented ? 0 : sideRoom)
        .tint(Palette.ink)
        .graphite()
        .presentationSizing(.page)
        .sheet(item: $sheet) { page in
            Group {
                switch page {
                case .ask: FollowUpView(result: result, photo: photo, messages: $messages)
                default: MechanicSheet(result: result, photo: photo)
                }
            }
            .navigationTransition(.zoom(sourceID: page, in: zoom))
            .graphite()
        }
        .fullScreenCover(isPresented: $addsPhoto) {
            if let vehicle {
                flow(for: vehicle).environment(\.carPhotoReviewFrame) { [reviewFrame] in reviewFrame.frame = $0 }
                    .graphite()
                    .testContainer()
            }
        }
        .modifier(LowPower(isOn: $isSavingPower))
        .onChange(of: tiltRuns, initial: true) { _, runs in tilt.run(runs) }
        .onDisappear { tilt.run(false) }
        .onChange(of: result.id) {
            // Another scan in the same place: nothing of the last one stays, its car first.
            photo = .loading
            path = []; opened = []; sheet = nil; messages = []; carried = nil
            carClock = 0
            clock = ArrivalLog.hasSeen(result.id) || reduceMotion ? .finished : ArrivalClock(seconds: 0)
        }
        .task(id: result.id) { await start() }
        .task {
            while steps < Step.all, !Task.isCancelled {
                // A frame each.
                try? await Task.sleep(for: .milliseconds(18))
                steps += 1
            }
        }
    }

    // MARK: The screen

    private var home: some View {
        GeometryReader { proxy in
            let plan = WidePlan(proxy, isLargeText: typeSize.isAccessibilitySize, foldGap: fold)
            let isLettered = if case .lettered = photo { true } else { false }
            let metrics = HeroMetrics(width: plan.stage, height: proxy.size.height, isLargeText: typeSize.isAccessibilitySize,
                                      reduceMotion: reduceMotion, isLettered: isLettered,
                                      isBare: Brand.mark(for: result.vehicle.make) == nil,
                                      extra: HeroMetrics.extra(for: shownPhoto), rest: headerHeight,
                                      pane: plan.isWide ? plan.primary.height : nil)
            report(metrics, plan, proxy.safeAreaInsets)
                .coordinateSpace(.named(ResultSpace.page))
                .overlay(alignment: .top) { if showsDone { done.frame(width: plan.isWide ? plan.size.width : plan.column, alignment: .trailing) } }
        }
        .background(Palette.page.ignoresSafeArea())
    }

    private var done: some View {
        Button("Done") { if let onDone { onDone() } else { dismiss() } }
            .font(.body)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .foregroundStyle(Palette.ink)
            .buttonStyle(PressStyle())
            .padding(.horizontal, Measure.margin)
            .frame(minWidth: Measure.target, minHeight: HeroMetrics.bar)
            .contentShape(.rect)
            .opacity(isCarrying ? 0 : 1)
    }

    /// Everything but the car waits while a new photo flies in.
    private var isCarrying: Bool { carried?.hidesRest == true }

    private func report(_ metrics: HeroMetrics, _ plan: WidePlan, _ insets: EdgeInsets) -> some View {
        ScrollViewReader { scroller in
            ScrollView {
                EndsClear(screen: plan.size.height, turning: metrics.turning) {
                    PaneLayout(plan: plan, top: metrics.paneTop, lead: HeroMetrics.bar) {
                        VStack(spacing: 0) {
                            if steps >= Step.hero {
                                HeroBar(result: result, metrics: metrics, photo: photo)
                                    .zIndex(1)
                                CarHeader(vehicle: result.vehicle, showsMark: !metrics.isLettered, isEmpty: metrics.isLettered && !metrics.isLargeText, isPinned: metrics.isPinned)
                                    .opacity(isCarrying ? 0 : 1)
                                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                                    .zIndex(2)
                                Hero(result: result, metrics: metrics, photo: photo, clock: clock, carClock: carClock, tilt: tilt,
                                     carried: carried, isAtTop: isAtTop || plan.isWide, addPhoto: addPhoto)
                                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [heroFrame] in heroFrame.frame = $0 }
                                    .modifier(LeavesForBar(metrics: metrics))
                                    .zIndex(reduceMotion ? 0 : 3)
                                VerdictTitle(result: result, metrics: metrics)
                                    .arrives(clock, Motion.words, rise: 10, floor: 1)
                                    .opacity(isCarrying ? 0 : 1)
                                    .zIndex(metrics.titleTravels || metrics.isPinned ? 4 : 0)
                            }
                        }
                        .frame(width: plan.stage)
                        .environment(\.readingWidth, plan.stage - Measure.margin * 2)
                        .environment(\.isCentered, plan.kind == .stacked)
                        .modifier(StaysPut(plan: plan, rest: metrics.paneTop))
                        .pane(.primary)
                        PaneCover(plan: plan, insets: insets, lead: HeroMetrics.bar) { wall(metrics, plan, insets) }
                            .pane(.cover)
                        VStack(alignment: .leading, spacing: 0) {
                            if steps >= Step.words {
                                VerdictWords(result: result)
                                    .arrives(clock, Motion.words, rise: 10, floor: 0.85)
                                if metrics.isLargeText, metrics.isLettered, let addPhoto {
                                    AddPhotoLink(action: addPhoto)
                                }
                                if let garageOffer {
                                    garageOffer
                                        .arrives(clock, Motion.words, rise: 10, floor: 0.85)
                                }
                                mainButton
                                    .arrives(clock, Motion.row(0), rise: 12, floor: 1)
                            }
                        }
                        .padding(.horizontal, Measure.margin)
                        .environment(\.readingWidth, line(plan))
                        .opacity(isCarrying ? 0 : 1)
                        .modifier(GivesWayToSize(kind: plan.kind))
                        .pane(.answer)
                        Group { if steps >= Step.rows { rows(scroller) } else { Color.clear.frame(height: 1) } }
                            .padding(.horizontal, Measure.margin)
                            .environment(\.readingWidth, line(plan))
                            .opacity(isCarrying ? 0 : 1)
                            .modifier(GivesWayToSize(kind: plan.kind))
                            .pane(.rows)
                        Group { if steps >= Step.allRows { after(scroller) } else { Color.clear.frame(height: 1) } }
                            .padding(.horizontal, Measure.margin)
                            .environment(\.readingWidth, line(plan))
                            .opacity(isCarrying ? 0 : 1)
                            .modifier(GivesWayToSize(kind: plan.kind))
                            .pane(.after)
                    }
                    .background(alignment: .top) {
                        ReportWall(metrics: metrics, size: CGSize(width: plan.size.width + insets.leading + insets.trailing, height: max(plan.size.height + insets.bottom, 760)),
                                   lift: insets.top + 90, lean: plan.lean(insets), tilt: tilt)
                            .offset(x: (insets.trailing - insets.leading) / 2)
                    }
                }
                .coordinateSpace(.named(ResultSpace.content))
                .frame(maxWidth: .infinity)
                .hearsOutOfSight()
            }
            .scrollClipDisabled()
            .scrollEdgeEffectHidden(true, for: .all)
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(HeroRest(metrics: metrics))
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 180 } action: { isAtTop = $1 }
            .gesture(TouchDown { skipArrival() })
            #if DEBUG
            .scrollPosition($position)
            .modifier(DebugScroll(position: $position))
            #endif
        }
    }

    private func line(_ plan: WidePlan) -> CGFloat { (plan.kind == .stacked ? plan.half : plan.column) - Measure.margin * 2 }

    private func wall(_ metrics: HeroMetrics, _ plan: WidePlan, _ insets: EdgeInsets) -> some View {
        ZStack(alignment: .top) {
            Palette.page
            ReportWall(metrics: metrics, size: CGSize(width: plan.size.width + insets.leading + insets.trailing, height: max(plan.size.height, 900)),
                       lift: insets.top, lean: plan.lean(insets), isHeld: false)
                .offset(y: insets.top)
        }
        .clipped()
    }

    private var shownPhoto: VehiclePhoto? { if case .photo(let photo) = photo { photo } else { nil } }

    private var addPhoto: (() -> Void)? { vehicle == nil ? nil : { addsPhoto = true } }

    @ViewBuilder
    private var mainButton: some View {
        if let action = result.mainAction(canScanAgain: onScanAgain != nil) {
            if action == .mechanic {
                Button("Show my mechanic") { sheet = .mechanic }
                    .buttonStyle(MainButtonStyle())
                    .accessibilityIdentifier("results.main")
                    .matchedTransitionSource(id: ResultPage.mechanic, in: zoom)
                    .padding(.bottom, 14)
            } else {
                Button("Scan again") { onScanAgain?() }
                    .buttonStyle(MainButtonStyle())
                    .accessibilityIdentifier("results.main")
                    .padding(.bottom, 14)
            }
        }
    }

    private func rows(_ scroller: ScrollViewProxy) -> some View {
        let canScanAgain = onScanAgain != nil
        let shown = result.rows(previous: previous, canScanAgain: canScanAgain)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(shown.prefix(steps < Step.allRows ? 3 : shown.count).enumerated()), id: \.element) { index, page in
                row(page, scroller, index)
                    .id(page)
                    .arrives(clock, Motion.row(index + 1), rise: 14, floor: 0.6)
            }
        }
    }

    /// What every report ends with.
    private func after(_ scroller: ScrollViewProxy) -> some View {
        let canScanAgain = onScanAgain != nil
        let shown = result.rows(previous: previous, canScanAgain: canScanAgain)
        return VStack(alignment: .leading, spacing: 0) {
            Group {
                if let onAdvanced {
                    Hairline()
                    Button(action: onAdvanced) { ResultRow(title: "Advanced", leads: true) }
                        .buttonStyle(PressStyle())
                        .accessibilityIdentifier("results.row.advanced")
                }
                if let line = result.restLine(previous: previous, canScanAgain: canScanAgain) {
                    Hairline()
                    Button { open(.more, scroller) } label: { ResultRow(title: ResultPage.more.title(result), preview: line, leads: true) }
                        .buttonStyle(PressStyle(feedback: nil))
                        .accessibilityIdentifier("results.row.more")
                        .matchedTransitionSource(id: ResultPage.more, in: zoom) {
                            $0.clipShape(.rect(cornerRadius: 10, style: .continuous))
                        }
                }
            }
            .arrives(clock, Motion.row(shown.count + 1), rise: 14, floor: 0.6)
            if let scanId = result.scanId { FeedbackSection(scanId: scanId) }
            ReportFooter(result: result)
        }
    }

    /// One row. A short part opens under it; the evidence and the sheets grow out of it.
    @ViewBuilder
    private func row(_ page: ResultPage, _ scroller: ScrollViewProxy, _ index: Int) -> some View {
        let opensHere = page.opening == .inPlace
        let isOpen = opened.contains(page)
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            if opensHere {
                Button { open(page, scroller) } label: {
                    ResultRow(title: rowTitle(page),
                              preview: isOpen && page.previewIsExcerpt(result) ? nil : page.preview(result, previous: previous),
                              value: page.value(result), rollsAfter: rollsPrice ? Motion.row(1).start + 0.15 : nil, isOpen: isOpen)
                }
                .buttonStyle(PressStyle(feedback: nil))
                .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("results.row.\(page.rawValue)")
                if steps >= min(Step.folded + index, Step.all) || isOpen {
                    Unfolds(isOpen: isOpen) {
                        ResultPart(page: page, result: result, previous: previous, hasPhoto: shownPhoto != nil, isUnderRow: true,
                                   addPhoto: addPhoto) { sheet = $0 }
                            .padding(.top, 2)
                            .padding(.bottom, 18)
                    }
                }
            } else {
                Button { open(page, scroller) } label: {
                    ResultRow(title: rowTitle(page), preview: page.preview(result, previous: previous), leads: page.opening == .page)
                }
                .buttonStyle(PressStyle(feedback: nil))
                .accessibilityIdentifier("results.row.\(page.rawValue)")
                .matchedTransitionSource(id: page, in: zoom) {
                    $0.clipShape(.rect(cornerRadius: 10, style: .continuous))
                }
            }
        }
    }

    private func open(_ page: ResultPage, _ scroller: ScrollViewProxy) {
        Feedback.play(.row)
        switch page.opening {
        case .sheet: sheet = page
        case .page: if path.isEmpty { path = [page] }
        case .inPlace:
            let opens = !opened.contains(page)
            withAnimation(reduceMotion ? Motion.fade : Motion.unfold) {
                opened.formSymmetricDifference([page])
                // No further than it takes to see what opened.
                if opens { scroller.scrollTo(page) }
            }
        }
    }

    private func rowTitle(_ page: ResultPage) -> String {
        page == .ask && !messages.isEmpty ? "Ask again, or read the answers" : page.title(result)
    }

    // MARK: Arrival

    private func start() async {
        guard looked != result.id else { return }
        looked = result.id
        Feedback.prepare()
        let owner = ownerPhoto
        let sources = VehiclePhoto.sources(for: result, owner: owner)
        photo = VehiclePhoto.initialPhase(sources)
        arrive()
        if case .loading = photo {
            guard let phase = await turn.load(for: result.id, { await VehiclePhoto.load(sources, owner: owner) }) else {
                if looked == result.id { looked = nil }
                return
            }
            show(phase)
        }
        #if DEBUG
        // `-resultsOpen why` opens that page, `addPhoto` the photo flow.
        let name = UserDefaults.standard.string(forKey: "resultsOpen") ?? ""
        if name == "addPhoto" { addsPhoto = true }
        // `-resultsDrive why` (or `checked`, in place) opens and closes that part three times with nothing touching the
        // screen, so the hitch meter counts the app's own frames and not the test's.
        if let drive = UserDefaults.standard.string(forKey: "resultsDrive").flatMap(ResultPage.init) {
            try? await Task.sleep(for: .seconds(6))
            for _ in 0..<3 {
                if drive.opening == .inPlace { withAnimation(Motion.unfold) { opened = [drive] } } else { path = [drive] }
                try? await Task.sleep(for: .seconds(1.2))
                if drive.opening == .inPlace { withAnimation(Motion.unfold) { opened = [] } } else { path = [] }
                try? await Task.sleep(for: .seconds(1.2))
            }
        }
        if let page = ResultPage(rawValue: name) {
            let isRow = result.rows(previous: previous, canScanAgain: onScanAgain != nil).contains(page)
            switch page.opening {
            case .sheet: sheet = page
            case .inPlace where isRow: opened = [page]
            default: path = [isRow ? page : .more]
            }
        }
        #endif
    }

    private func arrive() {
        let hasPhoto = if case .photo = photo { true } else { false }
        guard ArrivalLog.isFirst(result.id), !reduceMotion else {
            clock = .finished
            if hasPhoto { carClock = Motion.car.length }
            return
        }
        Task {
            // The first frame is drawn before anything moves.
            try? await Task.sleep(for: .milliseconds(40))
            withAnimation(.linear(duration: Motion.arrivalLength)) { clock.seconds = Motion.arrivalLength }
            if hasPhoto { withAnimation(.linear(duration: Motion.car.length)) { carClock = Motion.car.length } }
            guard result.safetyRating != .insufficientData else { return }
            try? await Task.sleep(for: .seconds(Motion.sweep.start + Motion.sweep.length * 0.72))
            if clock.skip == 0 { Feedback.play(.needle(result.safetyRating)) }
        }
    }

    private func show(_ phase: VehiclePhoto.Phase) {
        if case .photo = phase {
            // A tall car takes a little more room.
            withAnimation(reduceMotion ? nil : Motion.settle) { photo = phase }
            withAnimation(reduceMotion ? Motion.fade : .linear(duration: Motion.car.length)) { carClock = Motion.car.length }
        } else {
            withAnimation(Motion.fade) { photo = phase }
        }
    }

    /// A touch ends the arrival where it is headed.
    private func skipArrival() {
        guard clock.skip == 0 else { return }
        withAnimation(Motion.skip) { clock.skip = 1 }
    }

    private var tiltRuns: Bool {
        sight?.isGone != true && isAtTop && path.isEmpty && sheet == nil && !addsPhoto && !reduceMotion && !isSavingPower && scenePhase == .active
    }

    // MARK: A new photo

    private func finishedPhoto(_ outcome: CarPhotoFlow.Outcome) {
        guard outcome == .saved, let file = ownerPhoto else {
            addsPhoto = false
            return
        }
        Task {
            guard let phase = await turn.load(for: result.id, { await VehiclePhoto.load([file], owner: file) }),
                  case .photo(let new) = phase else {
                addsPhoto = false
                return
            }
            let flies = !reduceMotion && path.isEmpty && isAtTop && reviewFrame.frame.width > 0
            if flies { carried = Carried(from: reviewFrame.frame, to: .zero) }
            photo = phase
            clock = .finished
            carClock = Motion.car.length
            // One pass so the new photo has its place under the review screen.
            try? await Task.sleep(for: .milliseconds(60))
            carried?.to = place(of: new)
            var still = Transaction()
            still.disablesAnimations = flies
            withTransaction(still) { addsPhoto = false }
            guard flies else { return Feedback.play(.photoSaved) }
            try? await Task.sleep(for: .milliseconds(60))
            withAnimation(Motion.carry) { carried?.isHere = true }
            withAnimation(Motion.fade.delay(0.3)) { carried?.hidesRest = false }
            try? await Task.sleep(for: .seconds(0.5))
            Feedback.play(.photoSaved)
        }
    }

    /// The picture's frame in the hero, on this screen.
    private func place(of photo: VehiclePhoto) -> CGRect {
        let hero = heroFrame.frame
        let extra = HeroMetrics.extra(for: photo)
        let unit = hero.height / (ScaleMeasure.height + extra)
        let slot = CGSize(width: HeroMetrics.slotWidth * unit, height: HeroMetrics.slotHeight * unit)
        return VehiclePhoto.frame(imageSize: photo.image.size, car: photo.car, slot: slot)
            .offsetBy(dx: hero.midX - slot.width / 2, dy: hero.minY + (HeroMetrics.baseline + extra) * unit - slot.height)
    }

    private func flow(for vehicle: SavedVehicle) -> CarPhotoFlow {
        var model = CarPhotoModel(vehicleID: vehicle.id, store: photos)
        #if DEBUG
        // `-resultsReviewPhoto path` opens the review step on a picture already cut out.
        if let path = UserDefaults.standard.string(forKey: "resultsReviewPhoto"),
           let cut = UIImage(contentsOfFile: path)?.cgImage, let ready = try? CarPhotoNormalizer.normalize(cut) {
            model = CarPhotoModel(vehicleID: vehicle.id, store: photos, startingAt: .review(ready))
        }
        #endif
        return CarPhotoFlow(model: model, carName: result.vehicle.displayName, onFinish: finishedPhoto)
    }
}

/// A frame kept without redrawing anything when it changes.
final class FrameBox {
    var frame: CGRect = .zero
    nonisolated deinit {}
}

// MARK: - Rows

struct ResultRow: View {
    let title: String
    var preview: String?
    var value: String?
    /// The value's digits roll in after this many seconds. Nil shows it at once.
    var rollsAfter: Double?
    /// Nil for a row that does not open where it stands.
    var isOpen: Bool?
    /// The row leads to a page.
    var leads = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        HStack(alignment: .center, spacing: 12) {
            let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                 : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
            layout {
                VStack(alignment: .leading, spacing: 1) {
                    Prose(title).foregroundStyle(Palette.ink)
                    if let preview, !preview.isEmpty {
                        Text(preview)
                            .font(Face.label.font(size: Face.label.scaledSize(typeSize)))
                            .foregroundStyle(Palette.subtext)
                            .lineLimit(isLarge ? 2 : 1)
                            .multilineTextAlignment(.leading)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let value {
                    RollingValue(text: value, face: .body, delay: rollsAfter)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(isLarge ? nil : 1)
                        .layoutPriority(isLarge ? 0 : 1)
                }
            }
            if let isOpen {
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.subtext)
                    .rotationEffect(.degrees(isOpen ? -180 : 0))
                    .animation(reduceMotion ? nil : Motion.unfold, value: isOpen)
                    .accessibilityHidden(true)
            } else if leads {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.tick)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, Measure.rowPadding)
        .frame(minHeight: Measure.target + 4)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// What a row opens where it stands. It is uncovered from the top as the rows under it move
/// down, in one movement, and covered again the same way. It is made once the screen has come to
/// rest and kept at no height, so opening it only moves things: nothing is built while it moves.
struct Unfolds<Content: View>: View {
    let isOpen: Bool
    @ViewBuilder var content: Content
    @State private var isMade = false

    var body: some View {
        Group {
            if isMade || isOpen { content } else { Color.clear.frame(height: 0) }
        }
        .environment(\.isUnfolded, isOpen)
        .opacity(isOpen ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: isOpen ? nil : 0, alignment: .topLeading)
        .clipped()
        .allowsHitTesting(isOpen)
        .accessibilityHidden(true, isEnabled: !isOpen)
        .task {
            guard !isMade else { return }
            try? await Task.sleep(for: .seconds(Motion.arrivalLength + 0.25))
            isMade = true
        }
    }
}

extension EnvironmentValues {
    /// False inside a part that is folded away under its row.
    @Entry var isUnfolded = true
}

#if DEBUG
/// `-resultsScroll 0.5` opens the report scrolled that far (1 is the end; above 1, points).
private struct DebugScroll: ViewModifier {
    @Binding var position: ScrollPosition
    @State private var range: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) {
                max(0, $0.contentSize.height - $0.containerSize.height + $0.contentInsets.top + $0.contentInsets.bottom)
            } action: { range = $1 }
            .task {
                let amount = UserDefaults.standard.double(forKey: "resultsScroll")
                guard amount > 0 else { return }
                try? await Task.sleep(for: .seconds(1.2))
                position.scrollTo(y: amount > 1 ? amount : range * amount)
            }
    }
}
#endif

#if DEBUG
#Preview {
    ResultsView(result: .preview)
        .environmentObject(APIClient())
        .environmentObject(VehicleStore())
}
#endif
