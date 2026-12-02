//
//  CarScreen.swift
//  ClearDrive
//
//  The car. One hero that is never replaced: at rest its scale shows the last verdict, with an
//  adapter it reads engine speed, in a scan it fills as stages are done, and the needle then
//  swings to the new verdict and the report's words come in under it.
//

import SwiftUI

/// How far the cars have been turned, in cars. Read only by what moves with them.
@Observable
final class PagerPlace {
    var fraction = 0.0
    nonisolated deinit {}
}

struct CarScreen: View {
    let model: AppModel
    let deck: CarDeck

    /// How much slower than the page the car and the floor under it go.
    static let carShare: CGFloat = 0.07

    @EnvironmentObject private var store: VehicleStore
    @EnvironmentObject private var api: APIClient
    @EnvironmentObject private var obd: OBDManager
    @Environment(\.carPhotos) private var photos
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openAdvanced) private var openAdvanced
    @Environment(\.foldGap) private var fold
    @Environment(\.capsuleRoom) private var capsuleRoom
    @Environment(\.opening) private var entrance

    @State private var pager = PagerPlace()
    @State private var page: String?
    @State private var headerHeight: CGFloat = 64
    @State private var scroll = ScrollPosition()
    @State private var isAtTop = true
    @State private var isSavingPower = false
    @State private var tilt = TiltSource()
    @State private var arrived = false
    /// The first frame of the opening is the dark room and the car's name, so that there is something to
    /// read at once; the rest, none of which is seen yet, is made in the next.
    @State private var isMade = false
    /// Stands in where no opening is handed down.
    @State private var still = Opening(plays: false)
    @State private var showsHealth = false
    @State private var sheet: ServiceForm?
    @State private var photoFor: SavedVehicle?
    @State private var finishing: UUID?
    @State private var showsSample = false
    /// A report made ready behind this screen, so that showing it builds nothing.
    @State private var prepared: ScanResult?
    /// A finished scan is played once its report is ready.
    @State private var playsFinish = false
    @State private var hasWarmed = false

    private var session: ScanSession { model.session }
    private var opening: Opening { entrance ?? still }
    private var isHeld: Bool { opening.isPlaying && !isMade }

    // MARK: Which car

    /// A scan's own car, once it is known and is not the one already here.
    private var override: CarSubject? {
        guard session.isActive else { return nil }
        // The car being typed is not the one that was here, so nothing of that one stays.
        if session.phase == .entering { return CarSubject(session.entry.vehicle, isBeingTyped: true) }
        if case .failed(let failure) = session.phase, session.vehicle == nil {
            if session.isTyped { return CarSubject(session.entry.vehicle, isBeingTyped: true) }
            // Some car answered, and which one is not known.
            if failure == .notDecoded { return CarSubject(.empty, isBeingTyped: true) }
        }
        if let result = session.result {
            let subject = CarSubject(result, garage: store.garage, photos: photos)
            return subject.isMine ? deck.subject(subject.saved?.id) ?? subject : subject
        }
        var known = session.vehicle
        if known == nil, case .choosing(let choice) = session.phase { known = choice.car }
        guard let known else { return nil }
        if let owned = store.garage.owner(of: known) { return deck.subject(owned.id) }
        return CarSubject(known)
    }

    private var cars: [CarSubject] {
        if let override, !deck.home.contains(where: { $0.id == override.id }) { return [override] }
        return deck.home
    }

    private var current: CarSubject? {
        if let override { return cars.first { $0.id == override.id } ?? override }
        return cars.first { $0.id == page } ?? cars.first
    }

    var body: some View {
        GeometryReader { proxy in
            let plan = WidePlan(proxy, isLargeText: typeSize.isAccessibilitySize, foldGap: fold)
            ZStack(alignment: .top) {
                Palette.page.ignoresSafeArea()
                if let current {
                    stage(current, proxy: proxy, plan: plan)
                        .outOfSight(isCovered)
                        .transition(.opacity)
                } else {
                    FirstLaunch(model: model, plan: plan, insets: proxy.safeAreaInsets, enter: { session.enterByHand() }, sample: { showsSample = true })
                        .transition(.opacity)
                }
                topBar.frame(width: plan.isWide ? plan.size.width : plan.column, alignment: .trailing)
                if let report = model.shown ?? prepared {
                    let isShown = model.shown != nil
                    ResultsView(result: report, onScanAgain: { closeResult(); startScan() }, photos: photos,
                                garageOffer: AnyView(OwnershipOffer(result: report)),
                                onAdvanced: openAdvanced.map { open in { open(AdvancedSubject(vehicle: report.vehicle, scan: report)) } },
                                buildsInSteps: !isShown, onDone: closeResult)
                        .environment(\.addToGarage, add)
                        .id(report.id)
                        // Drawn, though not to be seen: at none at all nothing of it would be drawn until it showed.
                        .opacity(isShown ? 1 : 0.011)
                        // After a scan it stands exactly on what is already there, so it takes its place at once:
                        // fading it in would darken what is the same in both.
                        .animation(session.phase == .finished ? nil : Motion.takePlace, value: isShown)
                        .outOfSight(!isShown)
                        .transition(.givesWay)
                        // Until it is shown it is under the page, which is solid: built and drawn, and no
                        // trace of its words over a dark screen.
                        .zIndex(isShown ? 2 : -1)
                }
                if showsHealth, let current, let saved = current.saved {
                    HealthScreen(model: model, subject: current, carID: saved.id) {
                        withAnimation(Motion.shot) { showsHealth = false }
                    }
                    .transition(.givesWay)
                    .zIndex(3)
                }
            }
        }
        .modifier(LowPower(isOn: $isSavingPower))
        .task { await warmAtRest() }
        .modifier(WhileInFront(sight: model.sight(.car), isOn: mayTilt) { tilt.run($0) })
        .modifier(WhileInFront(sight: model.sight(.car), isOn: session.phase == .idle && !isCovered) { if $0 { catchLight(after: 0.42) } })
        .onDisappear { tilt.run(false) }
        .onChange(of: page) { _, page in model.choose(page.flatMap { UUID(uuidString: $0) }) }
        .onChange(of: model.currentCar) { _, id in
            guard let id, page != id.uuidString else { return }
            withAnimation(Motion.calm(Motion.travel, reduceMotion)) { page = id.uuidString }
        }
        .onChange(of: deck.home.map(\.id), initial: true) { _, ids in
            if let page, ids.contains(page) { return }
            page = model.current(in: store.garage)?.id.uuidString ?? ids.first
        }
        .onChange(of: session.phase) { _, phase in phaseChanged(phase) }
        .onChange(of: model.wantsScan, initial: true) { _, wants in
            guard wants else { return }
            model.wantsScan = false
            if !session.isActive { closeResult(); startScan() }
        }
        .onChange(of: model.wantsLastResult, initial: true) { _, wants in
            guard wants else { return }
            model.wantsLastResult = false
            if !session.isActive, let last = store.scanHistory.first { open(last) }
        }
        .onChange(of: session.isActive || model.shown != nil || showsHealth) { _, away in
            withAnimation(Motion.capsule) { model.tabs.set(.scan, away, for: .car) }
        }
        .onChange(of: model.sight(.car).reselected) {
            // With the capsule at the side, its own tab is the way back from what is over it.
            if model.shown != nil { return closeResult() }
            withAnimation(Motion.shot) {
                if showsHealth { showsHealth = false } else { scroll.scrollTo(edge: .top) }
            }
        }
        .task {
            // The first frame is drawn, then the lines come in.
            try? await Task.sleep(for: .milliseconds(20))
            if isHeld {
                isMade = true
                // Made and drawn before anything moves.
                try? await Task.sleep(for: .milliseconds(34))
            }
            if opening.isPlaying {
                if session.isActive || model.wantsScan { opening.cut() }
                await opening.play { current.map { !model.pictures.phase($0).isLoading } ?? true }
            }
            arrived = true
        }
        .onChange(of: opening.hasWords) { _, has in if has { arrived = true } }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: opening.wentAway()
            case .active where model.sight(.car).isFront && !session.isActive && !isCovered: opening.cameBack(reduceMotion: reduceMotion)
            case .active: opening.cameBack(at: .distantPast, reduceMotion: reduceMotion)
            default: break
            }
        }
        .modifier(Lit(opening: opening))
        .sheet(item: $sheet) { kind in
            if let saved = current?.saved { ServiceFormSheet(form: kind, car: saved, odometer: model.live?.odometer) }
        }
        .fullScreenCover(isPresented: $showsSample) { SampleCarView() }
        .fullScreenCover(item: $photoFor) { saved in
            CarPhotoFlow(vehicleID: saved.id, carName: saved.vehicle.displayName) { outcome in
                photoFor = nil
                if outcome == .saved { photoSaved() }
            }
            .appDark()
            .testContainer()
        }
        #if DEBUG
        .task { await AppFixtures.drive(self) }
        #endif
    }

    /// A report or the car's health is over this screen.
    private var isCovered: Bool { model.shown != nil || showsHealth }

    /// After a scan the report's own words are already here, in their places: they stay until it
    /// is over them, so the verdict never leaves.
    private var wordsGiveWay: Bool { showsHealth || (model.shown != nil && session.phase != .finished) }

    /// The phase as it is played: a finished scan stays as it was until its report is ready.
    private var played: ScanSession.Phase {
        session.phase == .finished && !playsFinish ? .running : session.phase
    }

    private var mayTilt: Bool {
        isAtTop && model.shown == nil && !showsHealth && sheet == nil && !model.connects && !reduceMotion && !isSavingPower && scenePhase == .active
    }

    // MARK: The shot

    private func stage(_ current: CarSubject, proxy: GeometryProxy, plan: WidePlan) -> some View {
        let phase = model.pictures.phase(current)
        let photo: VehiclePhoto? = if case .photo(let photo) = phase { photo } else { nil }
        // Room for the form, above the keyboard.
        let share: CGFloat = session.phase == .entering ? 0.66 : 1
        let metrics = HeroMetrics(width: plan.stage, height: proxy.size.height * share, isLargeText: typeSize.isAccessibilitySize,
                                  reduceMotion: reduceMotion, isLettered: phase.isLettered, extra: HeroMetrics.extra(for: photo), rest: headerHeight,
                                  pane: plan.isWide ? plan.primary.height : nil, reserve: hasMuchToSay ? 168 : 112)
        let line = (plan.kind == .stacked ? plan.half : plan.column) - Measure.margin * 2
        return ScrollViewReader { reader in
            ScrollView {
                PaneLayout(plan: plan, top: metrics.paneTop, lead: session.isActive ? HeroMetrics.bar + 4 : 20, centers: true) {
                    VStack(spacing: 0) {
                        header(current, metrics)
                            .zIndex(2)
                        hero(current, metrics, plan)
                            .zIndex(1)
                        above(current)
                            // Over the floor the car is reflected in.
                            .modifier(Covered(isOn: wordsGiveWay))
                            .modifier(ComesWithWords(opening: opening))
                            .frame(width: plan.kind == .narrow ? plan.column : nil)
                            .environment(\.isCentered, plan.kind == .stacked)
                            .zIndex(1.5)
                    }
                    .environment(\.readingWidth, plan.stage - Measure.margin * 2)
                    .modifier(StaysPut(plan: plan, rest: metrics.paneTop))
                    .pane(.primary)
                    PaneCover(plan: plan, insets: proxy.safeAreaInsets, lead: session.isActive ? HeroMetrics.bar : 0) { wall(metrics, plan, proxy) }
                        .pane(.cover)
                    lower(current, in: plan)
                        .modifier(Covered(isOn: wordsGiveWay))
                        .environment(\.readingWidth, line)
                        .modifier(GivesWayToSize(kind: plan.kind))
                        .id("lower")
                        .pane(.answer)
                    rest(current, in: plan)
                        .modifier(Covered(isOn: wordsGiveWay))
                        .environment(\.readingWidth, line)
                        .modifier(GivesWayToSize(kind: plan.kind))
                        .pane(.rows)
                }
                .hearsOutOfSight()
                .background(alignment: .top) {
                    wall(metrics, plan, proxy)
                        .frame(width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
                               height: max(proxy.size.height + (plan.isWide ? proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom : 0), 900))
                        .offset(x: (proxy.safeAreaInsets.trailing - proxy.safeAreaInsets.leading) / 2, y: -proxy.safeAreaInsets.top)
                        .modifier(HoldsStill(isOn: plan.isWide))
                }
                .coordinateSpace(.named(ResultSpace.content))
                .frame(maxWidth: .infinity)
            }
            .scrollPosition($scroll)
            .scrollClipDisabled()
            .scrollEdgeEffectHidden(true, for: .all)
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.always)
            .endsAboveCapsule(model.sight(.car).isClear, leaving: session.isActive ? 24 : capsuleRoom)
            .goesOutBeforeClock()
            .coordinateSpace(.named(ResultSpace.page))
            .scrollDismissesKeyboard(.interactively)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 160 } action: { isAtTop = $1 }
            .hidesCapsule(model, .car)
            .gesture(TouchDown { skip() })
            .onChange(of: session.phase) { _, phase in
                switch phase {
                case .running, .finished: withAnimation(Motion.shot) { scroll.scrollTo(edge: .top) }
                default: break
                }
            }
        }
    }

    /// What went wrong takes more words than a verdict.
    private var hasMuchToSay: Bool { if case .failed = session.phase { true } else { false } }

    private func wall(_ metrics: HeroMetrics, _ plan: WidePlan, _ proxy: GeometryProxy) -> some View {
        Studio(tilt: tilt, pager: pager, count: cars.count, lean: plan.lean(proxy.safeAreaInsets),
               top: proxy.safeAreaInsets.top + metrics.paneTop + headerHeight, metrics: metrics,
               light: light)
    }

    /// A scan is being made of it, up to its verdict.
    private var isShooting: Bool { session.isBusy || played == .finished }

    /// The form stands on the floor.
    private var hasFloor: Bool { session.phase != .entering }

    /// How the room is lit now.
    private var light: RoomLight {
        switch played {
        case .running: .scanning(session.progress.fraction)
        case .choosing, .entering, .named: .quiet
        case .failed: .waiting
        case .idle, .finished: .home
        }
    }

    private func header(_ current: CarSubject, _ metrics: HeroMetrics) -> some View {
        let lettered = metrics.isLettered && !metrics.isLargeText
        return CarHeader(vehicle: current.vehicle, showsMark: !metrics.isLettered, isEmpty: lettered, isPinned: metrics.isPinned)
            .opacity(0)
            .frame(width: metrics.width)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            .overlay(alignment: .topLeading) {
                ForEach(Array(cars.enumerated()), id: \.element.id) { index, car in
                    let phase = model.pictures.phase(car)
                    if !phase.isLettered || metrics.isLargeText, abs(Double(index) - Double(cars.firstIndex { $0.id == current.id } ?? 0)) < 2 {
                        CarHeader(vehicle: car.vehicle, showsMark: !phase.isLettered, isEmpty: false, isPinned: metrics.isPinned)
                            .frame(width: metrics.width)
                            .modifier(TurnsAway(pager: pager, index: index))
                    }
                }
            }
            .accessibilityHidden(true)
    }

    private func hero(_ current: CarSubject, _ metrics: HeroMetrics, _ plan: WidePlan) -> some View {
        let full = plan.isWide ? plan.primary.width : plan.size.width
        // The next car is gone before it would stand over the words.
        let fades: CGFloat = plan.kind == .beside ? 1.7 : 0.5
        let isShooting = isShooting
        return ZStack(alignment: .top) {
            if !isHeld {
                StageScaleHost(model: model, pager: pager, cars: cars, unit: metrics.unit, phase: played, showsLive: model.live != nil && !session.isActive,
                               opening: opening)
                    .frame(maxWidth: .infinity)
                    .modifier(Slid(source: tilt))
                    .modifier(Recedes(share: 0.18, isOn: !plan.isWide))
            }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(cars.enumerated()), id: \.element.id) { _, car in
                        StandingCar(subject: car, phase: model.pictures.phase(car), unit: metrics.unit, width: full, isLargeText: metrics.isLargeText,
                                    addPhoto: car.saved == nil || session.isActive ? nil : { photoFor = car.saved },
                                    stage: CarStage(opening: opening, tilt: tilt, drawings: model.pictures.stage(car),
                                                    isFront: car.id == current.id, hasFloor: hasFloor && !model.isCarried(car), light: light))
                            .frame(height: metrics.height, alignment: .top)
                            .visualEffect { [reduceMotion] content, proxy in
                                let away: CGFloat = min(max(proxy.frame(in: .scrollView).minX / max(full, 1), -1), 1)
                                // A car that is a whole page away is not there at all, so none of it
                                // shows at the edge of the one in front.
                                let near: CGFloat = min(1, max(0, (1 - abs(away)) / 0.15))
                                let shown: CGFloat = max(0, 1 - fades * abs(away)) * near
                                return content
                                    .scaleEffect(reduceMotion ? 1 : 1 - 0.1 * abs(away), anchor: UnitPoint(x: 0.5, y: 0.93))
                                    .offset(x: reduceMotion ? 0 : -away * 34)
                                    .opacity(shown)
                            }
                            .task(id: car.pictureKey) { await model.pictures.load(car) }
                            .modifier(LoadsStage(pictures: model.pictures, car: car))
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $page)
            .scrollDisabled(cars.count < 2 || session.isActive)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .onScrollGeometryChange(for: Double.self) { [full] in ($0.contentOffset.x + $0.contentInsets.leading) / max(full, 1) } action: { pager.fraction = $1 }
            .scaleEffect(isShooting && !reduceMotion && played != .finished ? 1.02 : 1, anchor: UnitPoint(x: 0.5, y: 0.93))
            .offset(y: isShooting && played != .finished && !reduceMotion ? -3 : 0)
            .animation(Motion.shot, value: isShooting)
            .animation(Motion.shot, value: played == .finished)
            .modifier(Tilted(source: tilt, anchor: UnitPoint(x: 0.5, y: 0.93)))
            .modifier(Recedes(share: Self.carShare, isOn: !plan.isWide))
            .background(alignment: .top) {
                Color.clear
                    .frame(width: HeroMetrics.slotWidth * metrics.unit, height: 2)
                    .carPlace(.home, model.places)
                    .offset(y: metrics.baseline - 2)
            }
        }
        .frame(width: full, height: metrics.height, alignment: .top)
        .contentShape(.rect)
        .onTapGesture { if session.phase == .idle { openHealth(current) } }
        .gesture(SidePan(isOn: cars.count < 2 && mayTilt) { push($0, across: full) })
        .modifier(EmptyWhileCarried(model: model, subject: current))
        .animation(Motion.calm(Motion.settle, reduceMotion), value: metrics.height)
        .onChange(of: page) { old, new in
            if old != nil, new != nil, old != new, cars.count > 1 {
                Feedback.play(.detent)
                catchLight(after: 0.2)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(current))
        .accessibilityValue(cars.count > 1 ? "Car \((cars.firstIndex { $0.id == current.id } ?? 0) + 1) of \(cars.count)" : "")
        .accessibilityIdentifier("car.hero")
        .accessibilityHidden(true, isEnabled: isCovered)
        .accessibilityAdjustableAction { direction in turn(direction == .increment ? 1 : -1) }
        .accessibilityAction { openHealth(current) }
        .accessibilityActions {
            if current.saved != nil, !session.isActive { Button("Add a photo") { photoFor = current.saved } }
        }
    }

    /// The light goes over the car that has just come to stand here. Not over one that was here all along.
    private func catchLight(after seconds: Double) {
        guard arrived, !reduceMotion, !isSavingPower else { return }
        let passes = opening.passes
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            if opening.passes == passes, session.phase == .idle, model.shown == nil, !showsHealth, model.sight(.car).isFront { opening.pass() }
        }
    }

    /// A finger across the one car turns it in the light.
    func push(_ across: CGFloat?, across width: CGFloat) {
        guard let across else { return withAnimation(Motion.shear) { tilt.pushed = 0 } }
        // Firmer the further it goes.
        tilt.pushed = tanh(Double(across / max(width, 1)) * 2.2) * 1.8
    }

    private func spoken(_ car: CarSubject) -> String {
        let name = car.vehicle.displayName
        if session.isActive { return name.isEmpty ? "Your car" : name }
        if let live = model.live { return "\(name). " + (live.engine.rpm.map { "Engine speed \(Int($0)) rpm" } ?? "Connected") }
        return "\(name). \(car.scan?.safetyRating.title ?? "Not scanned yet")"
    }

    private func turn(_ step: Int) {
        guard !session.isActive, let index = cars.firstIndex(where: { $0.id == page }), cars.indices.contains(index + step) else { return }
        withAnimation(Motion.calm(Motion.travel, reduceMotion)) { page = cars[index + step].id }
    }

    // MARK: Under the car

    /// What stays with the car: the verdict, or what is happening.
    private func above(_ current: CarSubject) -> some View {
        ZStack(alignment: .top) {
            switch played {
            case .idle:
                // Held in a stack of its own, so that it goes as it is told to here and not by what its
                // own parts do when they change: the two titles are never read through each other.
                VStack(spacing: 0) {
                    HomeVerdict(model: model, subject: current, prepare: prepare, open: { open($0) })
                        // Clear of the link under a car with no photo.
                        .padding(.top, model.pictures.phase(current).isLettered && current.saved != nil && !typeSize.isAccessibilitySize ? 12 : 0)
                }
                    .id(current.id)
                    .transition(.words)
            case .running: ScanStage(progress: session.progress).transition(.words)
            case .failed(let failure): FailedTitle(failure: failure).transition(.words)
            case .finished: if let result = session.result { FinishedTitle(result: result).transition(.verdict) }
            case .choosing, .entering, .named: Color.clear.frame(height: 1)
            }
        }
        .animation(Motion.calm(Motion.arrive, reduceMotion), value: played)
        .animation(Motion.calm(Motion.arrive, reduceMotion), value: current.id)
    }

    private func lower(_ current: CarSubject, in plan: WidePlan) -> some View {
        ZStack(alignment: .top) {
            switch played {
            case .idle where isHeld: Color.clear.frame(height: 1)
            case .idle:
                HomeAnswer(model: model, subject: current, arrived: arrived, plan: plan, scan: startScan, service: { sheet = $0 }, add: add)
                    .id(current.id)
                    .transition(.words)
            case .running:
                // They go to the bottom of the screen.
                ScanStages(progress: session.progress, room: plan.kind == .narrow ? max(0, plan.size.height - 478) : 0)
                    // They wait for a verdict, and for nothing else.
                    .transition(session.phase == .finished ? .stages : .words)
            case .choosing(let choice):
                ChooseCar(choice: choice, isAdding: session.isAdding) { session.chose($0) }.transition(.words)
            case .entering:
                EnterCar(session: session).transition(.words)
            case .failed(let failure):
                FailedWords(failure: failure, again: retry, adapter: { model.connects = true },
                            enter: { session.enterByHand(session.entry, adding: session.isAdding) })
                    .transition(.words)
            case .finished:
                if let result = session.result { FinishedWords(result: result).environment(\.addToGarage, add).transition(.afterStages) }
            case .named:
                Color.clear.frame(height: 1)
            }
        }
        .animation(Motion.calm(Motion.arrive, reduceMotion), value: played)
        .animation(Motion.calm(Motion.arrive, reduceMotion), value: current.id)
    }

    private func rest(_ current: CarSubject, in plan: WidePlan) -> some View {
        ZStack(alignment: .top) {
            if played == .finished, let result = session.result {
                FinishedRows(result: result, previous: ScanComparison.previous(to: result, in: store.scanHistory), hasAdvanced: openAdvanced != nil)
                    .transition(.afterStages)
            }
            if played == .idle, !isHeld {
                HomeRows(model: model, subject: current, arrived: arrived, plan: plan, prepare: prepare, open: { open($0) }, openHealth: { openHealth(current) })
                    .id(current.id)
                    .transition(.words)
            }
        }
        .animation(Motion.calm(Motion.arrive, reduceMotion), value: played)
        .animation(Motion.calm(Motion.arrive, reduceMotion), value: current.id)
    }

    private var topBar: some View {
        Group {
            if session.isActive, session.phase != .finished {
                Button(isDone ? "Done" : "Cancel") { cancel() }
                    .font(.body)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .foregroundStyle(Palette.ink)
                    .buttonStyle(PressStyle())
                    .padding(.horizontal, Measure.margin)
                    .frame(minWidth: Measure.target, minHeight: HeroMetrics.bar)
                    .contentShape(.rect)
                    .keyboardShortcut(.cancelAction)
                    .transition(.opacity)
                    .accessibilityIdentifier("scan.cancel")
            }
        }
        .animation(Motion.fade, value: session.isActive)
        .animation(Motion.fade, value: session.phase == .finished)
    }

    private var isDone: Bool { if case .failed = session.phase { true } else { false } }

    // MARK: Doing

    func startScan() {
        #if DEBUG
        if api.isDemoMode, !canScan {
            session.enterByHand(CarEntry(year: "2025", make: "Audi", model: "A4"))
            return
        }
        #endif
        guard canScan || obd.connectionState == .ready else {
            model.connects = true
            return
        }
        Feedback.play(.scanStart)
        opening.cut()
        opening.pass()
        session.start(isConnected: obd.connectionState.isConnected)
    }

    private var canScan: Bool {
        #if DEBUG
        AppFixtures.canScan
        #else
        false
        #endif
    }

    private func retry() {
        if case .failed(.noTrims) = session.phase { return session.enterByHand(session.entry, adding: session.isAdding) }
        startScan()
    }

    private func cancel() {
        session.cancel()
        guard model.addsFromGarage else { return }
        model.addsFromGarage = false
        withAnimation(Motion.marker) { _ = model.tabs.select(.garage) }
    }

    private func phaseChanged(_ phase: ScanSession.Phase) {
        switch phase {
        case .finished: finish()
        case .failed: Feedback.play(.scanFailed)
        case .named(let vehicle): addNamed(vehicle)
        case .running:
            prepared = nil
            warmReport()
            if let vehicle = session.vehicle { model.connectedCar = vehicle }
        default: break
        }
    }

    /// The needle goes to the verdict, then the report's words come in. A touch goes straight there.
    private func finish() {
        guard let result = session.result else { return }
        model.connectedCar = result.vehicle
        // The arrival is this one, so the report does not play its own.
        _ = ArrivalLog.isFirst(result.id)
        finishing = result.id
        playsFinish = false
        prepared = nil
        let trim = session.trimId
        Task {
            if let subject = override { await model.pictures.load(subject) }
        }
        Task {
            // Everything that has to be done is done a frame at a time, before anything is said. What the
            // scan found is kept whether or not anyone is still looking.
            func frame() async { try? await Task.sleep(for: .milliseconds(24)) }
            await frame()
            store.recordScan(result, trimId: trim)
            model.saved(result)
            obd.keepTraffic(for: result)
            await frame()
            deck.update(store, photos)
            if let owned = store.garage.owner(of: result.vehicle) { model.choose(owned.id) }
            await frame()
            guard finishing == result.id else { return }
            prepared = illustrated(result)
            try? await Task.sleep(for: .milliseconds(180))
            guard finishing == result.id else { return }
            playsFinish = true
            try? await Task.sleep(for: .seconds(reduceMotion ? 0.05 : 0.6))
            if finishing == result.id { Feedback.play(.needle(result.safetyRating)) }
            try? await Task.sleep(for: .seconds(reduceMotion ? 0 : 0.2))
            reveal(result)
        }
    }

    /// The first report built takes longest. One is built unseen while the car is answering and nothing
    /// is moving, so the scan's own comes without holding up the needle.
    private func warmReport() {
        guard !hasWarmed, let last = store.scanHistory.first else { return }
        hasWarmed = true
        Task {
            try? await Task.sleep(for: .seconds(1.1))
            guard session.phase == .running, prepared == nil, model.shown == nil else { return }
            _ = ArrivalLog.isFirst(last.id)
            prepared = illustrated(last)
            try? await Task.sleep(for: .seconds(0.7))
            if prepared?.id == last.id, session.phase == .running { prepared = nil }
        }
    }

    /// Better still while Home is at rest, after the tabs have been built and before anything moves:
    /// then a scan has nothing left to build while its scale is searching.
    private func warmAtRest() async {
        try? await Task.sleep(for: .seconds(3.3))
        // Only where Home is what is being looked at: on another screen something may be moving, and
        // the scan's own warming is still there for a scan started from one.
        guard !Task.isCancelled, !hasWarmed, model.sight(.car).isFront, session.phase == .idle, prepared == nil, model.shown == nil,
              let last = store.scanHistory.first else { return }
        hasWarmed = true
        _ = ArrivalLog.isFirst(last.id)
        prepared = illustrated(last)
        try? await Task.sleep(for: .seconds(0.7))
        if prepared?.id == last.id, session.phase == .idle, model.shown == nil { prepared = nil }
    }

    private func reveal(_ result: ScanResult) {
        guard finishing == result.id else { return }
        finishing = nil
        playsFinish = true
        show(result)
        Task {
            // The scan ends under the report, where its going cannot be seen, once nothing there moves.
            try? await Task.sleep(for: .seconds(1.4))
            if session.result?.id == result.id { session.close() }
        }
    }

    private func skip() {
        opening.cut()
        if let finishing, let result = session.result, result.id == finishing { reveal(result) }
    }

    func open(_ result: ScanResult) {
        _ = ArrivalLog.isFirst(result.id)
        show(result)
    }

    private func show(_ result: ScanResult) {
        withAnimation(Motion.shot) { model.shown = illustrated(result) }
        prepared = nil
    }

    /// As the finger goes down, so that the report is there when it comes up.
    private func prepare(_ result: ScanResult) {
        guard model.shown == nil, session.phase == .idle, prepared?.id != result.id else { return }
        _ = ArrivalLog.isFirst(result.id)
        prepared = illustrated(result)
        let id = result.id
        Task {
            // A finger that went on to scroll opened nothing.
            try? await Task.sleep(for: .seconds(2))
            if prepared?.id == id, session.phase == .idle { prepared = nil }
        }
    }

    /// The report with its own car's picture, so it is the one already standing here.
    private func illustrated(_ result: ScanResult) -> ScanResult {
        CarSubject(result, garage: store.garage, photos: photos).illustrated(result)
    }

    func openHealth(_ car: CarSubject) {
        guard car.isMine, car.scan != nil else { return }
        withAnimation(Motion.shot) { showsHealth = true }
    }

    private func closeResult() {
        if session.phase == .finished { session.close() }
        withAnimation(Motion.shot) { model.shown = nil }
    }

    private func add(_ result: ScanResult) {
        let subject = CarSubject(result, garage: [], photos: photos)
        let saved = store.addToGarage(result)
        deck.update(store, photos)
        model.choose(saved.id)
        model.celebrate(subject, reduceMotion: reduceMotion)
    }

    private func addNamed(_ vehicle: VehicleInfo) {
        store.saveVehicle(vehicle, trimId: session.trimId)
        deck.update(store, photos)
        model.choose(store.garage.owner(of: vehicle)?.id)
        Feedback.play(.addedToGarage)
        session.close()
        model.rollsIn = store.garage.owner(of: vehicle)?.id
        model.addsFromGarage = false
        withAnimation(Motion.marker) { _ = model.tabs.select(.garage) }
    }

    private func photoSaved() {
        deck.update(store, photos)
        Feedback.play(.photoSaved)
    }
}

// MARK: - Layers that move on their own

/// The wall and the floor. The light on the one goes one way and the light on the other goes the
/// other, with the phone, with a finger and as cars go by: that is what sets them apart in depth.
private struct Studio: View {
    let tilt: TiltSource
    let pager: PagerPlace
    let count: Int
    /// The middle of the car's side, aside of the middle of the screen.
    var lean: CGFloat = 0
    /// Where the hero starts.
    let top: CGFloat
    let metrics: HeroMetrics
    let light: RoomLight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let unit = metrics.unit
        StudioWall(lightAt: top + 125 * unit, unit: unit, tire: metrics.isLettered ? nil : top + metrics.baseline,
                   exact: metrics.isLettered && light == .home ? .sign : light, middle: lean, tilt: reduceMotion ? nil : tilt,
                   turned: reduceMotion || count < 2 ? nil : { (pager.fraction - pager.fraction.rounded()) * -1.4 })
    }
}

/// Words under a report or the car's health leave as it comes, and come back as it goes.
private struct Covered: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        content
            .opacity(isOn ? 0 : 1)
            .animation(isOn ? Motion.giveWay : Motion.takePlace, value: isOn)
    }
}

/// A far layer that scrolls a little slower than the page, and comes closer when it is pulled down.
private struct Recedes: ViewModifier {
    let share: CGFloat
    /// Not where the car stays still.
    var isOn = true
    var anchor = UnitPoint(x: 0.5, y: 0.93)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.visualEffect { [share, isOn, anchor, reduceMotion] content, proxy in
            let scrolled = isOn ? proxy.scrolled : min(proxy.scrolled, 0)
            return content
                .scaleEffect(scrolled < 0 && !reduceMotion ? 1 + min(-scrolled, 200) / 1400 : 1, anchor: anchor)
                .offset(y: scrolled > 0 && !reduceMotion ? scrolled * share : 0)
        }
    }
}

/// A car's name, with the car it belongs to.
private struct TurnsAway: ViewModifier {
    let pager: PagerPlace
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let away = Double(index) - pager.fraction
        content
            .opacity(max(0, 1 - abs(away) * 2.2))
            .offset(x: reduceMotion ? 0 : away * 70)
    }
}

/// The one scale. It decides what to show from what is really so, and how to get there.
struct StageScaleHost: View {
    let model: AppModel
    let pager: PagerPlace
    let cars: [CarSubject]
    let unit: CGFloat
    let phase: ScanSession.Phase
    let showsLive: Bool
    var opening: Opening?
    @State private var look = ScaleLook.blank
    @State private var isPlaced = false
    @State private var stale = Date.now
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Mode: Equatable { case verdict, live, running, waiting, finished }

    private var mode: Mode {
        switch phase {
        case .idle: showsLive ? .live : .verdict
        case .running: .running
        case .finished: .finished
        case .choosing, .entering, .failed, .named: .waiting
        }
    }

    private struct Target: Equatable { let mode: Mode; let look: ScaleLook }

    private var target: Target {
        let mode = mode
        switch mode {
        case .verdict: return Target(mode: mode, look: turned)
        case .live: return Target(mode: mode, look: .engine(model.live?.engine.reading(at: max(stale, .now))))
        case .running: return Target(mode: mode, look: .scanning(model.session.progress.fraction, next: model.session.progress.nextFraction))
        case .waiting: return Target(mode: mode, look: .blank)
        case .finished: return Target(mode: mode, look: .verdict(model.session.result?.safetyRating))
        }
    }

    /// Between the two cars the finger is between.
    private var turned: ScaleLook {
        guard !cars.isEmpty else { return .blank }
        let at = min(max(pager.fraction, 0), Double(cars.count - 1))
        let left = Int(at.rounded(.down)), right = min(left + 1, cars.count - 1)
        let a = ScaleLook.verdict(cars[left].scan?.safetyRating), b = ScaleLook.verdict(cars[right].scan?.safetyRating)
        return left == right ? a : .between(a, b, at - Double(left))
    }

    var body: some View {
        StageScale(look: look, unit: unit)
            .onChange(of: target, initial: true) { old, new in move(old, new) }
            .onChange(of: opening?.isCut) { _, isCut in
                if isCut == true { withAnimation(Motion.skip) { look = target.look } }
            }
            .task(id: model.live?.engine.at) {
                // A reading too old stops being shown, without asking every frame.
                guard model.live?.engine.at != nil else { return }
                try? await Task.sleep(for: .seconds(EngineGauge.lifetime + 0.05))
                if !Task.isCancelled { stale = .now }
            }
    }

    private func move(_ old: Target, _ new: Target) {
        guard isPlaced else {
            isPlaced = true
            look = new.look
            if !reduceMotion, new.mode == .verdict { arrive(new.look) }
            return
        }
        guard !reduceMotion else {
            withAnimation(Motion.fade) { look = new.look }
            return
        }
        switch (old.mode, new.mode) {
        case (.verdict, .verdict): look = new.look
        case (_, .finished): sweep(to: new.look)
        case (.live, .live): withAnimation(Motion.reading) { look = new.look }
        case (.running, .running): withAnimation(Motion.fill) { look = new.look }
        default: withAnimation(Motion.shot) { look = new.look }
        }
    }

    /// The first time the screen is seen: the ticks draw on and the needle goes to its mark.
    private func arrive(_ final: ScaleLook) {
        var start = final
        start.drawn = 0
        start.needle = ScaleMeasure.rest
        start.ok = 0; start.caution = 0; start.stop = 0
        look = start
        // In the dark it draws first, and the needle comes up into the light.
        let opens = opening?.isPlaying == true
        Task {
            try? await Task.sleep(for: .milliseconds(opens ? 20 : 30))
            guard opening?.isCut != true else { return look = final }
            withAnimation(.easeOut(duration: opens ? 0.42 : 0.5)) { look.drawn = 1 }
            withAnimation(Motion.needle.delay(opens ? Opening.Clock.needle : 0.12)) { look.needle = final.needle }
            withAnimation(Motion.fade.delay(opens ? 0.62 : 0.5)) { look.ok = final.ok; look.caution = final.caution; look.stop = final.stop }
        }
    }

    /// The filled scale lets go, the needle comes up at rest, swings to the verdict and settles,
    /// and its zone lights.
    private func sweep(to final: ScaleLook) {
        withAnimation(.easeOut(duration: 0.3)) {
            look.fillShown = 0
            look.joined = 0
            look.filled = 1
        }
        withAnimation(.easeOut(duration: 0.35).delay(0.1)) { look.names = 1 }
        guard final.needleShown > 0 else { return }
        Task {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { look.needle = ScaleMeasure.rest }
            withAnimation(.easeOut(duration: 0.15)) { look.needleShown = 1 }
            try? await Task.sleep(for: .milliseconds(140))
            withAnimation(Motion.needle) { look.needle = final.needle }
            withAnimation(Motion.fade.delay(0.42)) { look.ok = final.ok; look.caution = final.caution; look.stop = final.stop }
        }
    }
}
