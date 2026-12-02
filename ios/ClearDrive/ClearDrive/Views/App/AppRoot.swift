//
//  AppRoot.swift
//  ClearDrive
//
//  The four screens, the capsule over them and the car that travels between them. Each screen is
//  made when it is first opened and kept as it was left.
//

import Combine
import SwiftUI

extension EnvironmentValues {
    /// Low Power Mode is on.
    @Entry var savesPower = false
}

/// The app's one set of objects.
final class AppWorld: ObservableObject {
    let api: APIClient
    let store: VehicleStore
    let obd: OBDManager
    let photos: CarPhotoStore
    let model: AppModel
    let deck = CarDeck()
    let poller = LivePoller()
    /// Readings come from the adapter. Fixtures bring their own.
    let polls: Bool

    nonisolated deinit {}

    convenience init() {
        let api = APIClient(), obd = OBDManager()
        #if !DEBUG
        // Demo data is for development builds only.
        if api.isDemoMode { api.isDemoMode = false }
        #endif
        self.init(api: api, store: VehicleStore(), obd: obd, photos: .shared, session: ScanSession(adapter: obd, server: api), polls: true)
    }

    init(api: APIClient, store: VehicleStore, obd: OBDManager, photos: CarPhotoStore, session: ScanSession, polls: Bool) {
        self.api = api
        self.store = store
        self.obd = obd
        self.photos = photos
        self.polls = polls
        model = AppModel(session: session)
        deck.update(store, photos)
    }
}

struct AppRoot: View {
    let world: AppWorld
    @ObservedObject private var obd: OBDManager
    @ObservedObject private var store: VehicleStore
    @ObservedObject private var api: APIClient
    @State private var isSavingPower = false
    @State private var advanced = AdvancedDoor()
    @State private var opening = Opening()

    private var model: AppModel { world.model }
    private var deck: CarDeck { world.deck }

    init(world: AppWorld) {
        self.world = world
        _obd = ObservedObject(wrappedValue: world.obd)
        _store = ObservedObject(wrappedValue: world.store)
        _api = ObservedObject(wrappedValue: world.api)
    }

    var body: some View {
        @Bindable var model = world.model
        @Bindable var advanced = advanced
        Shell(model: world.model, deck: world.deck)
        .environment(\.savesPower, isSavingPower)
        .environment(\.opening, opening)
        .overlay { OpeningVeil(opening: opening) }
        .environment(\.openAdvanced, advanced.open)
        .environment(\.carPhotos, world.photos)
        .modifier(LowPower(isOn: $isSavingPower))
        .shortcutRouting(onStartScan: { ask { model.wantsScan = true } }, onOpenLastResult: { ask { model.wantsLastResult = true } })
        .sheet(isPresented: $model.connects) {
            AdapterScreen { model.connects = false }
                .environmentObject(obd)
                .appSheet()
        }
        .fullScreenCover(item: $advanced.subject) { open in
            AdvancedView(link: obd, scan: open.scan, isScanning: model.session.isBusy,
                         isScanFromThisSession: open.scan.map { model.savedThisSession.contains($0.id) } ?? false,
                         onCodesCleared: { date in if let car = open.vehicle { store.recordCodesCleared(car, at: date) } })
                .environmentObject(api).environmentObject(store).environmentObject(obd)
                .appDark()
                .testContainer()
        }
        .environmentObject(api)
        .environmentObject(store)
        .environmentObject(obd)
        .appDark()
        .setAsideNotice(store)
        .task {
            Feedback.prepare()
            ShortcutRouter.shared.connect(
                scanBlockedReason: { model.session.isActive ? "A scan is already running" : nil },
                lastResultBlockedReason: { store.scanHistory.isEmpty ? "You have not scanned a car yet" : nil })
            // While the first screen is being read, one at a time.
            if opening.isPlaying {
                try? await Task.sleep(for: .seconds(Opening.Clock.end + 0.6))
                // Whatever held it up, the room is lit.
                opening.cut()
            }
            for tab in AppTab.allCases {
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled else { return }
                if !model.session.isActive { model.tabs.warm(tab) }
            }
        }
        .task(id: deck.garage.map(\.pictureKey)) {
            // Cars that are about to come forward are already drawn.
            for car in deck.garage where !Task.isCancelled { await model.pictures.load(car) }
        }
        .onChange(of: CarDeck.Key(store)) {
            deck.update(store, world.photos)
            if world.polls { ServiceNotifications.refresh(store.garage) }
        }
        .onChange(of: obd.connectionState, initial: true) { _, state in connection(state) }
        #if DEBUG
        .onChange(of: api.isDemoMode, initial: true) { _, isDemo in demo(isDemo) }
        #endif
        .onDisappear { world.poller.stop() }
    }

    /// Something asked for from outside: the Car screen comes to the front and does it.
    private func ask(_ what: () -> Void) {
        model.tabs.select(.car)
        what()
    }

    // MARK: The adapter

    private func connection(_ state: OBDConnectionState) {
        guard world.polls else { return }
        guard state == .ready else {
            world.poller.stop()
            if model.live != nil, !(model.live?.isDemo ?? false) { withAnimation(Motion.shot) { model.live = nil } }
            if !state.isConnected { model.connectedCar = nil }
            return
        }
        withAnimation(Motion.shot) { model.live = LiveCar() }
        world.poller.start(obd) { data in
            var live = model.live ?? LiveCar()
            live.isDemo = false
            live.receive(data, at: .now)
            model.live = live
            keepMileage(data.odometer)
        }
    }

    /// The car says its mileage: kept for that car only, and only when a scan has said which it is.
    private func keepMileage(_ odometer: Double?) {
        guard let odometer, let connected = model.connectedCar, let owned = store.garage.owner(of: connected),
              abs(odometer - (owned.currentMileage ?? 0)) >= 1 else { return }
        store.updateMileage(for: owned.id, mileage: odometer)
    }

    #if DEBUG
    /// Demo Mode: readings that say they are not from a car.
    private func demo(_ isDemo: Bool) {
        guard world.polls else { return }
        if isDemo, obd.connectionState != .ready {
            var live = LiveCar()
            live.isDemo = true
            live.receive(LiveOBDData(connected: true, rpm: 820, speed: 0, coolantTemp: 195, odometer: nil, fuelLevel: 72), at: .distantFuture.addingTimeInterval(-60))
            model.live = live
        } else if model.live?.isDemo == true {
            model.live = nil
        }
    }
    #endif
}

/// What opens the advanced screens: one closure for as long as the app runs, so handing it down
/// again changes nothing for the screens that hold it.
@Observable
private final class AdvancedDoor {
    var subject: AdvancedSubject?
    @ObservationIgnored private(set) var open: (AdvancedSubject) -> Void = { _ in }

    init() { open = { [weak self] in self?.subject = $0 } }
    nonisolated deinit {}
}

/// The four screens, the capsule over them and the car between them.
private struct Shell: View {
    let model: AppModel
    let deck: CarDeck
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.foldGap) private var fold
    @Environment(\.opening) private var opening

    var body: some View {
        GeometryReader { proxy in
            let plan = WidePlan(proxy, isLargeText: typeSize.isAccessibilitySize, foldGap: fold)
            // At the side it covers nothing, so it has no reason to go.
            let isAway = model.tabs.isCapsuleAway && !plan.hasSideBar
            ZStack(alignment: .bottom) {
                Palette.page.ignoresSafeArea()
                ForEach(AppTab.allCases) { tab in
                    if model.tabs.opened.contains(tab) {
                        KeptTab(tab: tab, model: model, deck: deck)
                            .safeAreaPadding(.trailing, plan.hasSideBar ? WidePlan.sideBar : 0)
                            .zIndex(model.tabs.selected == tab ? 1 : 0)
                    }
                }
                .environment(\.capsuleRoom, plan.hasSideBar ? 28 : TabCapsule.room)
                .environment(\.capsuleZone, plan.hasSideBar ? 0 : TabCapsule.zone)
                .environment(\.sideRoom, plan.hasSideBar ? WidePlan.sideBar : 0)
                CapsuleShade(color: model.tabs.selected == .garage ? Palette.garageDeep : Palette.page, foot: proxy.safeAreaInsets.bottom)
                    .opacity(isAway || plan.hasSideBar ? 0 : 1)
                    .ignoresSafeArea()
                    .zIndex(4)
                if !isAway {
                    TabCapsule(model: model, deck: deck, isAtSide: plan.hasSideBar)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: plan.hasSideBar ? .trailing : .bottom)
                        .modifier(ComesWithWords(opening: opening, rise: 24))
                        .ignoresSafeArea(.keyboard)
                        .transition(reduceMotion || plan.hasSideBar ? .opacity : .offset(y: 130).combined(with: .opacity))
                        .zIndex(5)
                }
                CarFlightLayer(model: model)
                    .zIndex(6)
            }
            .animation(Motion.calm(Motion.shot, reduceMotion), value: plan.kind)
            .onChange(of: plan.kind) { model.flight = nil }
            .gesture(TouchDown { opening?.cut() })
        }
    }
}

/// One tab's screen. Only its own coming and going is heard here.
private struct KeptTab: View {
    let tab: AppTab
    let model: AppModel
    let deck: CarDeck

    var body: some View {
        let isFront = model.sight(tab).isFront
        Group {
            switch tab {
            case .car: CarScreen(model: model, deck: deck)
            case .garage: GarageScreen(model: model, deck: deck)
            case .history: HistoryScreen(model: model, deck: deck)
            case .settings: SettingsTab(model: model)
            }
        }
        .opacity(isFront ? 1 : 0)
        .animation(isFront ? Motion.takePlace : Motion.giveWay, value: isFront)
        .outOfSight(!isFront)
    }
}

/// What scrolls goes out under the capsule instead of being cut by it.
private struct CapsuleShade: View {
    let color: Color
    /// The safe area under the capsule.
    let foot: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            // Most of it in the first half, so that a line of words is either read or gone.
            LinearGradient(stops: [.init(color: color.opacity(0), location: 0), .init(color: color.opacity(0.66), location: 0.28),
                                   .init(color: color.opacity(0.95), location: 0.52), .init(color: color, location: 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: CapsuleLine.fade)
            // Nothing is read behind the capsule.
            color.frame(height: TabCapsule.zone + min(foot, 60))
        }
            .frame(maxHeight: .infinity, alignment: .bottom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct SettingsTab: View {
    let model: AppModel
    @EnvironmentObject private var store: VehicleStore
    @Environment(\.capsuleRoom) private var capsuleRoom
    @Environment(\.sight) private var sight

    var body: some View {
        // Its pages are the stack's own, so it is the stack that ends above the capsule.
        StackHolder(isOut: sight?.isGone == true) {
            NavigationStack {
                SettingsView(car: model.current(in: store.garage), connect: { model.connects = true }) { FeedbackSettings() }
            }
            .endsAboveCapsule(true, leaving: capsuleRoom)
            .appDark()
            .tint(Palette.link)
        }
        .ignoresSafeArea()
        .appDark()
        .tint(Palette.link)
    }
}
