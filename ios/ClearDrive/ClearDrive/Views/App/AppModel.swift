//
//  AppModel.swift
//  ClearDrive
//
//  What the screens share: which tab, which car, the scan under way, and what the car is saying.
//

import SwiftUI

// MARK: - Tabs

enum AppTab: Int, CaseIterable, Identifiable {
    case car, garage, history, settings

    var id: Int { rawValue }

    var name: String {
        switch self {
        case .car: "Car"
        case .garage: "Garage"
        case .history: "History"
        case .settings: "Settings"
        }
    }

    func symbol(isSelected: Bool) -> String {
        switch self {
        case .car: isSelected ? "car.fill" : "car"
        // The capsule draws its own (GarageMark); this is for where a symbol is asked for.
        case .garage: "door.garage.closed"
        case .history: isSelected ? "clock.fill" : "clock"
        case .settings: isSelected ? "gearshape.fill" : "gearshape"
        }
    }
}

/// Which tab is in front, which have been opened, and whether the capsule is away. Each tab's
/// screen is kept once opened, so it is as it was left.
nonisolated struct TabState: Equatable {
    enum Away: Hashable { case scrolledDown, scan, results, page, keyboard }

    private(set) var selected: AppTab = .car
    private(set) var opened: Set<AppTab> = [.car]
    private(set) var away: [AppTab: Set<Away>] = [:]
    /// Counts up when the tab in front is tapped again.
    private(set) var reselected = 0

    init(_ selected: AppTab = .car) {
        self.selected = selected
        opened = [selected]
    }

    var isCapsuleAway: Bool { !(away[selected] ?? []).isEmpty }

    /// True when the tab changed.
    @discardableResult
    mutating func select(_ tab: AppTab) -> Bool {
        guard tab != selected else {
            reselected += 1
            away[tab]?.remove(.scrolledDown)
            return false
        }
        selected = tab
        opened.insert(tab)
        away[tab]?.remove(.scrolledDown)
        return true
    }

    /// Makes a tab's screen ready behind the one in front, so going to it costs nothing.
    mutating func warm(_ tab: AppTab) { opened.insert(tab) }

    mutating func set(_ reason: Away, _ isOn: Bool, for tab: AppTab) {
        if isOn { away[tab, default: []].insert(reason) } else { away[tab]?.remove(reason) }
    }
}

/// Whether a scroll has hidden the capsule. A small wobble does neither.
nonisolated struct ScrollHide: Equatable {
    private var turned: CGFloat = 0
    private var last: CGFloat = 0
    private(set) var isHidden = false

    /// `offset` from the top, `longest` the furthest it can scroll.
    mutating func moved(to offset: CGFloat, longest: CGFloat) {
        defer { last = offset }
        // Bouncing at either end is not a direction.
        if offset <= 8 || longest < 60 { isHidden = false; turned = offset; return }
        if offset >= longest { turned = longest; return }
        if offset > last {
            if isHidden { turned = offset } else if offset - turned > 24 { isHidden = true; turned = offset }
            if !isHidden, offset < turned { turned = offset }
        } else {
            if !isHidden { turned = offset } else if turned - offset > 24 { isHidden = false; turned = offset }
        }
    }
}

// MARK: - The app

/// What one tab's screen needs of the tabs. Going from one tab to another wakes those two only.
@Observable
final class TabSight {
    /// Its screen is the one in front.
    fileprivate(set) var isFront = false
    /// Nothing keeps the capsule away over it.
    fileprivate(set) var isClear = true
    /// Counts up when it is tapped while in front.
    fileprivate(set) var reselected = 0
    nonisolated deinit {}
}

@Observable
final class AppModel {
    var tabs = TabState() { didSet { look(after: oldValue) } }
    @ObservationIgnored private let sights = Dictionary(uniqueKeysWithValues: AppTab.allCases.map { ($0, TabSight()) })
    func sight(_ tab: AppTab) -> TabSight { sights[tab]! }
    /// The garage car the Car screen shows.
    private(set) var currentCar: UUID?
    let session: ScanSession
    /// A result standing on the Car screen.
    var shown: ScanResult?
    let pictures = CarPictures()
    /// What the car is saying. Nil when no adapter is ready.
    var live: LiveCar?
    /// The car a scan found at the other end of this connection.
    @ObservationIgnored var connectedCar: VehicleInfo?
    var connects = false
    /// The scans saved since the app opened.
    private(set) var savedThisSession: Set<UUID> = []
    func saved(_ scan: ScanResult) { savedThisSession.insert(scan.id) }
    /// A scan asked for from outside the Car screen.
    var wantsScan = false
    /// The newest result, asked for from outside the Car screen.
    var wantsLastResult = false
    /// A car just put in the garage, to roll in when its bay is next seen.
    var rollsIn: UUID?
    /// The car being carried, if one is.
    var flight: CarFlight? {
        didSet {
            let now = flight.flatMap { $0.vanishes || $0.hasLanded ? nil : $0.subject.id }
            guard carried != now else { return }
            guard let now, carried == nil else { return carried = now }
            // Its place is empty once it is drawn over it, never before.
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(34))
                guard let self, let flight, flight.subject.id == now, !flight.vanishes, !flight.hasLanded else { return }
                carried = now
            }
        }
    }
    /// The car whose place on the screens is empty while it is carried.
    private(set) var carried: String?
    /// Where the car being carried is going.
    @ObservationIgnored var goal: CarPlaces.Place?
    /// Adding a car began in the garage, so leaving it goes back there.
    @ObservationIgnored var addsFromGarage = false
    /// Where the cars are on the screens, for carrying one.
    @ObservationIgnored let places = CarPlaces()

    nonisolated deinit {}

    init(session: ScanSession) {
        self.session = session
        look(after: nil)
        places.moved = { [weak self] place, frame in
            guard let self, goal == place, let flight, flight.isThere, flight.to != frame, frame.width > 1 else { return }
            withAnimation(Motion.travel) { self.flight?.to = frame }
        }
    }

    /// Tells only the screens it changes something for.
    private func look(after old: TabState?) {
        for (tab, sight) in sights {
            let isFront = tabs.selected == tab, isClear = (tabs.away[tab] ?? []).isEmpty
            if sight.isFront != isFront { sight.isFront = isFront }
            if sight.isClear != isClear { sight.isClear = isClear }
            if isFront, let old, old.selected == tab, old.reselected != tabs.reselected { sight.reselected += 1 }
        }
    }

    func choose(_ id: UUID?) {
        guard currentCar != id else { return }
        currentCar = id
    }

    /// Brings a tab to the front, taking the car with it between Home and its bay.
    func go(_ tab: AppTab, carrying subject: CarSubject? = nil, reduceMotion: Bool = true) {
        let from = tabs.selected
        guard tabs.select(tab) else { return }
        Feedback.play(.tab)
        guard let subject, !session.isActive, shown == nil else { return }
        switch (from, tab) {
        case (.car, .garage) where !(tabs.away[.garage] ?? []).contains(.page): fly(subject, from: .home, to: .garage, reduceMotion: reduceMotion)
        case (.garage, .car) where !(tabs.away[.garage] ?? []).contains(.page) && !(tabs.away[.car] ?? []).contains(.scan):
            fly(subject, from: .garage, to: .home, reduceMotion: reduceMotion)
        default: break
        }
    }

    /// A car just added goes down into the garage's place in the capsule, which comes up for it.
    func celebrate(_ subject: CarSubject, reduceMotion: Bool) {
        rollsIn = currentCar
        guard !reduceMotion else {
            Feedback.play(.addedToGarage)
            return
        }
        let away = tabs.away[tabs.selected] ?? []
        withAnimation(Motion.capsule) { away.forEach { tabs.set($0, false, for: tabs.selected) } }
        let tab = tabs.selected
        Task {
            try? await Task.sleep(for: .milliseconds(180))
            fly(subject, from: .home, to: .garageTab, vanishes: true, reduceMotion: reduceMotion)
            try? await Task.sleep(for: .milliseconds(430))
            Feedback.play(.addedToGarage)
            try? await Task.sleep(for: .milliseconds(650))
            // Whatever kept it away before still does.
            withAnimation(Motion.capsule) { away.forEach { tabs.set($0, true, for: tab) } }
        }
    }

    /// The car this screen is about, given what is in the garage.
    func current(in garage: [SavedVehicle]) -> SavedVehicle? {
        garage.first { $0.id == currentCar } ?? garage.first
    }
}

// MARK: - Advanced

/// What the advanced screens are opened about.
struct AdvancedSubject: Identifiable {
    let id = UUID()
    let vehicle: VehicleInfo?
    let scan: ScanResult?
}

extension EnvironmentValues {
    /// Opens the advanced screens. Nil where they cannot be.
    @Entry var openAdvanced: ((AdvancedSubject) -> Void)?
}

// MARK: - Live readings

/// Reads the car about twice a second while the adapter is ready: the same reads as before, in
/// the same order.
@Observable
final class LivePoller {
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var count = 0
    @ObservationIgnored private var data: LiveOBDData?

    nonisolated deinit {}

    func start(_ obd: OBDManager, _ receive: @escaping (LiveOBDData) -> Void) {
        guard timer == nil else { return }
        count = 0
        data = LiveOBDData(connected: true, rpm: nil, speed: nil, coolantTemp: nil)
        receive(data!)
        poll(obd, receive)
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self, weak obd] _ in
            MainActor.assumeIsolated {
                guard let self, let obd else { return }
                self.poll(obd, receive)
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        data = nil
    }

    private func poll(_ obd: OBDManager, _ receive: @escaping (LiveOBDData) -> Void) {
        guard obd.connectionState == .ready else { return }
        Task {
            let fast = await obd.readLiveDataFast()
            var fuel = data?.fuelLevel
            var odometer = data?.odometer
            count += 1
            // Fuel and mileage change slowly, so they are read every tenth time.
            if count <= 1 || count % 10 == 0 {
                if let read = await obd.readFuelLevel() { fuel = read }
                if let read = await obd.readOdometer() { odometer = read }
            }
            guard timer != nil else { return }
            let now = LiveOBDData(connected: true, rpm: fast.rpm.map(Double.init), speed: fast.speed.map(Double.init),
                                  coolantTemp: fast.coolant.map(Double.init), odometer: odometer, fuelLevel: fuel)
            data = now
            receive(now)
        }
    }
}
