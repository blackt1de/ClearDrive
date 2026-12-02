//
//  VehicleScreen.swift
//  ClearDrive
//
//  One garage car: its mileage and service, its scans, what it is, its photo.
//

import SwiftUI

struct VehicleScreen: View {
    let model: AppModel
    let deck: CarDeck
    let subject: CarSubject
    let saved: SavedVehicle
    let close: () -> Void

    @EnvironmentObject private var store: VehicleStore
    @Environment(\.carPhotos) private var photos
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.foldGap) private var fold
    @AppStorage("useMetricUnits") private var useMetricUnits = false
    @State private var headerHeight: CGFloat = 56
    @State private var form: ServiceForm?
    @State private var showsSpecs = false
    @State private var showsHealth = false
    @State private var asksToRemove = false
    @State private var addsPhoto = false
    @State private var page: CarPage?
    @State private var isScrolled = false
    /// The mileage comes in once the car has gone by it.
    @State private var arrived = false
    /// How much of it has been made.
    @State private var built = 0
    @Namespace private var zoom

    private enum CarPage: String, Identifiable {
        case recalls, logbook, readings, readiness
        var id: String { rawValue }
    }

    /// What a page or a sheet grows out of.
    private enum Row: Hashable { case form(ServiceForm), page(CarPage), specs, photo }

    private var units: UnitConverter { UnitConverter(useMetric: useMetricUnits) }
    /// Only when the scan found this car at the other end of the adapter.
    private var live: LiveCar? { model.connectedCar.map { saved.vehicle.isSameVehicle(as: $0) } == true ? model.live : nil }
    private var mileage: Double? { saved.currentMileage ?? live?.odometer }
    private var scans: [ScanResult] { store.scans(of: saved) }
    private var phase: VehiclePhoto.Phase { model.pictures.phase(subject) }

    var body: some View {
        GeometryReader { proxy in
            let plan = WidePlan(proxy, isLargeText: typeSize.isAccessibilitySize, foldGap: fold)
            let unit = unit(plan)
            let block = headerHeight + pictureHeight(unit) + 120
            let top = plan.isWide ? max(0, (plan.primary.height - block) * 0.45) : 0
            ZStack(alignment: .topTrailing) {
                PanePage(plan: plan, insets: proxy.safeAreaInsets, top: top, lightAt: phase.isLettered ? top + headerHeight + 6 * unit : top + 64 + 120 * unit, unit: unit,
                         tire: phase.isLettered ? nil : top + headerHeight + 232 * unit) {
                    VStack(alignment: .leading, spacing: 0) {
                        header(plan)
                        picture(unit, plan.stage)
                        numbers.padding(.horizontal, Measure.margin).modifier(AfterTheCar(arrived: arrived))
                    }
                    .frame(width: plan.stage)
                    .frame(maxWidth: .infinity)
                } band: {
                    EmptyView()
                } answer: {
                    Group { if built > 1 { firstRows } else { Color.clear.frame(height: 1) } }.padding(.horizontal, Measure.margin)
                } rows: {
                    Group { if built > 2 { otherRows } else { Color.clear.frame(height: 1) } }.padding(.horizontal, Measure.margin)
                }
                .formsBar($isScrolled)
                .background { Palette.page.ignoresSafeArea() }
                .overlay(alignment: .top) {
                    PinnedBar(title: subject.vehicle.modelAndTrim, isFormed: isScrolled && !plan.isWide, done: "vehicle.done", close: close)
                        .frame(width: plan.isWide ? nil : plan.column)
                }
                .opacity(showsHealth ? 0 : 1)
                .animation(showsHealth ? Motion.giveWay : Motion.takePlace, value: showsHealth)
                .outOfSight(showsHealth)
                if showsHealth {
                    HealthScreen(model: model, subject: subject, carID: saved.id, close: closeHealth)
                        .transition(.givesWay)
                }
            }
        }
        .accessibilityAction(.escape, close)
        .task {
            // The car first, then its rows: a frame each, under the fade it comes in with.
            while built < 3, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(18))
                built += 1
            }
        }
        .onAppear {
            guard !arrived else { return }
            // Where no car comes there is nothing to wait for.
            let waits = model.flight != nil
            Task {
                if waits { try? await Task.sleep(for: .milliseconds(200)) }
                withAnimation(Motion.fade) { arrived = true }
            }
        }
        .sheet(item: $form) {
            ServiceFormSheet(form: $0, car: saved, odometer: live?.odometer)
                .navigationTransition(.zoom(sourceID: Row.form($0), in: zoom))
        }
        .sheet(item: $page) { page in
            NavigationStack {
                Group {
                    switch page {
                    case .recalls: RecallsView(car: saved)
                    case .logbook: LogbookView(car: saved)
                    case .readings: ReadingsOverTimeView(carID: saved.id)
                    case .readiness: ReadinessChecklistView(carID: saved.id)
                    }
                }
            }
            .environment(\.carPhotos, photos)
            .appDark()
            .presentationBackground(Palette.page)
            .presentationCornerRadius(28)
            .presentationDragIndicator(.visible)
            .navigationTransition(.zoom(sourceID: Row.page(page), in: zoom))
        }
        .sheet(isPresented: $showsSpecs) {
            SpecSheet(subject: subject, live: live).appSheet()
                .navigationTransition(.zoom(sourceID: Row.specs, in: zoom))
        }
        .fullScreenCover(isPresented: $addsPhoto) {
            CarPhotoFlow(model: CarPhotoModel(vehicleID: saved.id, store: photos), carName: saved.vehicle.displayName) { outcome in
                addsPhoto = false
                guard outcome == .saved else { return }
                deck.update(store, photos)
                Feedback.play(.photoSaved)
            }
            .appDark()
            .testContainer()
            .navigationTransition(.zoom(sourceID: Row.photo, in: zoom))
        }
        .confirmationDialog("Remove \(saved.vehicle.displayName)?", isPresented: $asksToRemove, titleVisibility: .visible) {
            Button("Remove from garage", role: .destructive, action: remove)
            Button("Keep it", role: .cancel) {}
        } message: {
            Text("Its photo, mileage, service history and logbook are deleted. Its scans stay in History.")
        }
    }

    private func unit(_ plan: WidePlan) -> CGFloat {
        let wide = min(plan.stage / 402, 1.35)
        // In its side the car leaves room for its name, its mileage and its oil.
        let held = plan.isWide ? max(0.42, min(plan.stage / 402, (plan.primary.height - headerHeight - 124) / 262, 1.6)) : wide
        return held * (typeSize.isAccessibilitySize ? 0.74 : 1)
    }

    private func pictureHeight(_ unit: CGFloat) -> CGFloat { (phase.isLettered ? 190 : 262) * unit }

    private func header(_ plan: WidePlan) -> some View {
        CarHeader(vehicle: subject.vehicle, showsMark: !phase.isLettered || typeSize.isAccessibilitySize, isEmpty: false, isPinned: plan.isWide)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
    }

    private func picture(_ unit: CGFloat, _ column: CGFloat) -> some View {
        let width = 372 * unit
        return ZStack(alignment: .bottom) {
            RoomCar(subject: subject, phase: phase, width: width, drawings: model.pictures.stage(subject), isHere: !model.isCarried(subject), lift: 0.14)
                .modifier(EmptyWhileCarried(model: model, subject: subject))
            Color.clear.frame(width: width, height: 2).carPlace(.detail, model.places)
        }
        .frame(width: column, height: phase.isLettered ? 176 * unit : 232 * unit, alignment: .bottom)
        .padding(.bottom, phase.isLettered ? 14 * unit : 30 * unit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(subject.vehicle.displayName)
        .accessibilityAddTraits(.isHeader)
        // With no photo, what to do about it is where the car would stand.
        .overlay(alignment: .bottom) {
            if phase.isLettered, !subject.vehicle.isSampleCar {
                AddPhotoHere(vehicle: subject.vehicle) { addsPhoto = true }
                    .padding(.bottom, 8 * unit)
                    .accessibilityIdentifier("vehicle.addPhoto")
            }
        }
        .task(id: subject.pictureKey) { await model.pictures.load(subject) }
        .modifier(LoadsStage(pictures: model.pictures, car: subject))
    }

    // MARK: Mileage and oil

    private var numbers: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        return VStack(alignment: .leading, spacing: 14) {
            layout {
                number("Mileage", mileage.map { units.distance($0) } ?? "Add it", isLink: mileage == nil) { form = .mileage }
                    .accessibilityIdentifier("vehicle.mileage")
                    .opensFrom(Row.form(.mileage), zoom)
                let oil = oil
                number(oil.name, oil.value, caption: oil.caption, isLink: oil.isAsking) { form = saved.oilForm }
                    .accessibilityIdentifier("vehicle.oil")
                    .opensFrom(Row.form(.oil), zoom)
            }
            if let share = saved.oilShare {
                LitBar(share: share, color: saved.isOilChangeOverdue ? Palette.zoneStop : Palette.zoneOK)
            }
        }
        .padding(.bottom, 20)
    }


    /// The oil figure, under a name that says what it counts.
    private var oil: (name: String, value: String, caption: String, isAsking: Bool) {
        let oil = saved.oilFigure(units)
        let byOwner = "By your interval"
        let due = ServiceReminder.list(for: saved, currentMileage: saved.currentMileage).first { $0.type == .oilChange }?.due
        return switch due {
        case .ok(_?, _), .dueSoon(_?, _): ("Oil change due in", oil.value, byOwner, oil.isAsking)
        case .ok(nil, _), .dueSoon(nil, _): ("Oil change due", oil.value, byOwner, oil.isAsking)
        case .overdue(_?, _): ("Oil change overdue by", oil.value, oil.caption, oil.isAsking)
        default: ("Oil change", oil.value, oil.caption, oil.isAsking)
        }
    }

    private func number(_ name: String, _ value: String, caption: String = "", isLink: Bool, _ action: @escaping () -> Void) -> some View {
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
                if !caption.isEmpty { Prose(caption, .label).foregroundStyle(Palette.subtext).multilineTextAlignment(.leading) }
            }
            .frame(maxWidth: .infinity, minHeight: Measure.target, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .combine)
    }

    // MARK: Rows

    private var firstRows: some View {
        VStack(spacing: 0) {
            AppRow(title: "Service", detail: saved.serviceHistory.first.map { "\($0.type.title), \($0.date.formatted(.dateTime.month(.abbreviated).day()))" } ?? "Nothing logged yet",
                   value: saved.serviceHistory.isEmpty ? nil : "\(saved.serviceHistory.count)", leads: true) { form = .service }
                .accessibilityIdentifier("vehicle.history")
                .opensFrom(Row.form(.service), zoom)
            AppRow(title: "Log a service", leads: true) { form = .log }
                .accessibilityIdentifier("vehicle.log")
                .opensFrom(Row.form(.log), zoom)
            row(.logbook, "Logbook", "Fuel and expenses")
            heading("Health")
            AppRow(title: "Scans", detail: scans.first.map { "\($0.safetyRating.title), \(Ago.text($0.timestamp))" } ?? "Not scanned yet",
                   value: scans.isEmpty ? nil : "\(scans.count)", leads: true, isStatic: scans.isEmpty) { openHealth() }
                .accessibilityIdentifier("vehicle.scans")
            row(.readings, "Readings over time", "What each scan recorded")
            row(.readiness, "Emissions readiness", "Which of the car's own checks have finished")
            row(.recalls, "Recalls", "Issued for this model and year")
        }
    }

    /// Closes the rows above it and names the ones under it, so the page is not one long list.
    private func heading(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            SubHeading(title)
                .padding(.top, Measure.section + 6)
                .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ opens: CarPage, _ title: String, _ detail: String) -> some View {
        AppRow(title: title, detail: detail, leads: true) { page = opens }
            .accessibilityIdentifier("vehicle.\(opens.rawValue)")
            .opensFrom(Row.page(opens), zoom)
    }

    private var otherRows: some View {
        VStack(spacing: 0) {
            heading("This car")
            AppRow(title: "Vehicle details", detail: specLine, leads: true) { showsSpecs = true }
                .accessibilityIdentifier("vehicle.specs")
                .opensFrom(Row.specs, zoom)
            AppRow(title: "Car photo", detail: subject.owner == nil ? "Use your own picture" : "Taken by you",
                   value: subject.owner == nil ? "Add" : "Change", isLink: true) { addsPhoto = true }
                .accessibilityIdentifier("vehicle.photo")
                .opensFrom(Row.photo, zoom)
            if deck.garage.count > 1 {
                let isHome = model.current(in: store.garage)?.id == saved.id
                AppRow(title: "Home", detail: isHome ? nil : "Another car is shown", value: isHome ? "Shown now" : "Show this car", isLink: !isHome, isStatic: isHome) {
                    model.choose(saved.id)
                }
                .accessibilityIdentifier("vehicle.home")
            }
            AdvancedRow(vehicle: subject.vehicle, scan: subject.scan)
            AppRow(title: "Remove from garage", tone: Palette.zoneStop) { asksToRemove = true }
                .accessibilityIdentifier("vehicle.remove")
            Hairline()
        }
    }

    private var specLine: String? {
        let engine = subject.scan?.engine ?? saved.vehicle.engine, drive = subject.scan?.drive ?? saved.vehicle.driveType
        let parts = [engine, drive].compactMap { $0 }.filter { !$0.isEmpty && $0 != "--" }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    func openHealth() {
        model.fly(subject, from: .detail, to: .health, reduceMotion: reduceMotion)
        withAnimation(Motion.calm(Motion.shot, reduceMotion)) { showsHealth = true }
    }

    private func closeHealth() {
        model.fly(subject, from: .health, to: .detail, reduceMotion: reduceMotion)
        withAnimation(Motion.calm(Motion.shot, reduceMotion)) { showsHealth = false }
    }

    private func remove() {
        Feedback.play(.delete)
        CarData.forget(saved.id)
        if model.currentCar == saved.id { model.choose(nil) }
        model.flight = nil
        withAnimation(Motion.calm(Motion.shot, reduceMotion)) {
            store.removeVehicle(saved)
            deck.update(store, photos)
        }
    }
}

/// The car goes over where this stands on its way up, so it comes in behind it.
private struct AfterTheCar: ViewModifier {
    let arrived: Bool
    func body(content: Content) -> some View { content.opacity(arrived ? 1 : 0.001) }
}

/// What the car is, only as recorded.
private struct SpecSheet: View {
    let subject: CarSubject
    let live: LiveCar?
    @Environment(\.dismiss) private var dismiss
    @AppStorage("useMetricUnits") private var useMetricUnits = false

    private var rows: [(label: String, value: String)] { CarSpecs.rows(subject, live: live, units: UnitConverter(useMetric: useMetricUnits)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ScreenTitle(title: "Vehicle details") { TextLink("Done", tone: Palette.ink) { dismiss() } }
                    .padding(.horizontal, -Measure.margin)
                    .padding(.top, 14)
                Hairline()
                Ledger(rows: rows).foregroundStyle(Palette.ink)
                Hairline()
            }
            .padding(.horizontal, Measure.margin)
            .padding(.bottom, 30)
        }
        .environment(\.readingWidth, 330)
    }
}

enum CarSpecs {
    static func rows(_ subject: CarSubject, live: LiveCar?, units: UnitConverter) -> [(label: String, value: String)] {
        let car = subject.vehicle, scan = subject.scan
        func known(_ values: String?...) -> String {
            values.compactMap { $0 }.first { !$0.isEmpty && $0 != "--" } ?? Reading.unavailable
        }
        let city = known(scan?.mpgCity, car.mpgCity), highway = known(scan?.mpgHighway, car.mpgHighway)
        let economy = city != Reading.unavailable && highway != Reading.unavailable
            ? "\(units.fuelEconomy(cityMpg: city, highwayMpg: highway)) \(units.fuelEconomyUnit())" : known(scan?.mpgCombined, car.mpgCombined)
        let tank = Double(known(scan?.tankCapacity, car.tankCapacity)).map { String(format: "%.1f %@", units.volume($0), units.volumeUnit()) }
        var rows: [(label: String, value: String)] = [
            ("Car", known(car.displayName)),
            ("Engine", known(scan?.engine, car.engine)),
            ("Power", known(scan?.horsepower, car.horsepower).appendingUnit("hp")),
            ("Transmission", known(scan?.transmission, car.transmission)),
            ("Drive", known(scan?.drive, car.driveType)),
            ("Fuel", known(scan?.fuelType, car.fuelType)),
            ("Body", known(car.bodyStyle)),
            ("City and highway", economy),
            ("Tank", tank ?? Reading.unavailable)
        ]
        if scan?.isTurbo == true { rows.append(("Turbocharged", "Yes")) }
        if scan?.isSupercharged == true { rows.append(("Supercharged", "Yes")) }
        if scan?.isHybrid == true || car.isPluginHybrid == true { rows.append(("Hybrid", "Yes")) }
        if scan?.isElectric == true || car.isElectric == true { rows.append(("Electric", "Yes")) }
        if let range = range(subject, fuel: live?.fuel) { rows.append(("Range at this fuel level", "About \(units.range(range))")) }
        if let full = range(subject, fuel: 100) { rows.append(("Range on a full tank", "About \(units.range(full))")) }
        rows.append(("VIN", known(car.vin)))
        if let added = subject.saved?.dateAdded { rows.append(("Added", added.formatted(date: .abbreviated, time: .omitted))) }
        return rows
    }

    /// Miles, only when the tank, the economy and the fuel level are all known.
    static func range(_ subject: CarSubject, fuel: Int?) -> Int? {
        let car = subject.vehicle, scan = subject.scan
        func number(_ a: String?, _ b: String?) -> Double? { Double(a ?? "") ?? Double(b ?? "") }
        guard let fuel, let tank = number(scan?.tankCapacity, car.tankCapacity) else { return nil }
        let city = number(scan?.mpgCity, car.mpgCity), highway = number(scan?.mpgHighway, car.mpgHighway)
        guard let mpg = number(scan?.mpgCombined, car.mpgCombined) ?? (city != nil && highway != nil ? (city! + highway!) / 2 : nil), mpg > 0, tank > 0 else { return nil }
        return Int(tank * Double(fuel) / 100 * mpg)
    }
}

private extension String {
    func appendingUnit(_ unit: String) -> String { Double(self) != nil ? "\(self) \(unit)" : self }
}
