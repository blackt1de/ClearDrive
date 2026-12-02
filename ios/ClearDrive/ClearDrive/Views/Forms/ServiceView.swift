//
//  ServiceView.swift
//  ClearDrive
//
//  Service: the mileage, what is due, the last few services, and the ways to log one. It sits
//  inside a NavigationStack.
//

import SwiftUI
import UserNotifications

struct ServiceView: View {
    /// The car whose service this is.
    let vehicleID: UUID?
    /// What the adapter reads now, when it is connected.
    var liveOdometer: Double?
    /// Set when the page is a sheet: it shows Done.
    var onDone: (() -> Void)?

    @EnvironmentObject private var vehicleStore: VehicleStore
    @AppStorage("useMetricUnits") private var useMetricUnits = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: Sheet?
    /// What the sheet gave, saved once it is gone so the change is seen arriving.
    @State private var pending: (() -> Void)?
    @Namespace private var zoom
    enum Sheet: String, Identifiable {
        case log, mileage, oil
        var id: String { rawValue }
    }

    private var car: SavedVehicle? { vehicleStore.savedVehicles.first { $0.id == vehicleID } }
    private var units: UnitConverter { UnitConverter(useMetric: useMetricUnits) }
    private var currentMiles: Double? { liveOdometer ?? car?.currentMileage }

    var body: some View {
        FormPage("Service", close: onDone.map { PageClose(action: $0) }) {
            if let car {
                content(for: car)
            } else {
                noCar
            }
        }
        .sheet(item: $sheet, onDismiss: commitPending) { sheet in
            if let car { form(sheet, car).navigationTransition(.zoom(sourceID: sheet, in: zoom)) }
        }
    }

    /// What the page will hold, and the one way to it from here.
    @ViewBuilder private var noCar: some View {
        EmptyStage(title: "Nothing to service yet", text: "Scan your car and add it to the garage, and its service record is kept here.", place: "No car")
        if onDone == nil {
            Button("Scan my car") {
                dismiss()
                ShortcutRouter.shared.request(.startScan)
            }
            .buttonStyle(MainButtonStyle())
            .accessibilityIdentifier("service.scan")
            .padding(.top, 18)
        }
        GroupLabel("What is kept for each car")
        Rules {
            FormRow("What is due", detail: "Only by intervals you set from its manual")
            FormRow("Every service", detail: "Its date, its mileage and what it cost")
            FormRow("Mileage", detail: "Read from the adapter when the car reports it, or entered by you")
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(for car: SavedVehicle) -> some View {
        let pressing = ServiceReminder.mostPressing(for: car, currentMileage: currentMiles)
        let zone = pressing?.zone(for: car)
        CarLine(car.vehicle.displayName)
        FormCar(car: car, look: .verdict(zone), zoneNames: ServiceReminder.zoneName)
            .padding(.horizontal, -Measure.margin)
            .padding(.top, 4)

        // The scale's answer in words, about the one service it points at.
        VStack(alignment: .leading, spacing: 4) {
            if let pressing {
                Prose("\(pressing.type.title): \(pressing.text(for: car, units: units).lowercasedFirst)", .name)
                    .foregroundStyle(Palette.ink)
            } else {
                let words = ServiceReminder.emptyWords(for: car, currentMileage: currentMiles)
                Prose(words?.title ?? "Nothing due", .name).foregroundStyle(Palette.ink)
                if let words { Prose(words.detail).foregroundStyle(Palette.subtext) }
            }
        }
        .accessibilityElement(children: .combine)
        .padding(.top, 10)

        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                                                  : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout {
            SettlingFigure(currentMiles.map { units.distance($0) } ?? Reading.unavailable)
            Prose(mileageSource, .label).foregroundStyle(Palette.subtext)
        }
        .padding(.top, 6)
        .accessibilityElement(children: .combine)

        Button("Log a service") { sheet = .log }
            .buttonStyle(MainButtonStyle())
            .matchedTransitionSource(id: Sheet.log, in: zoom)
            .padding(.top, Measure.section)

        GroupLabel("Due")
        ServiceDueList(vehicleID: car.id, currentMiles: currentMiles)

        GroupLabel("Log")
        Rules {
            RowButton("Log oil change", detail: "The date and mileage of the last one") { sheet = .oil }
                .opensFrom(Sheet.oil, zoom)
            RowButton("Set mileage", action: { sheet = .mileage }) {
                FormValue(currentMiles.map { units.distance($0) } ?? Reading.unavailable,
                          color: currentMiles == nil ? Palette.subtext : Palette.ink)
            }
            .opensFrom(Sheet.mileage, zoom)
            ReminderToggle()
        }

        GroupLabel("History")
        let recent = Array(car.serviceHistory.sorted { $0.date > $1.date }.prefix(3))
        if recent.isEmpty {
            Prose("No services logged yet.").foregroundStyle(Palette.subtext).padding(.bottom, 4)
        } else {
            Rules {
                ForEach(recent) { record in
                    ServiceHistoryRow(record: record, units: units)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -14)))
                }
            }
            .animation(reduceMotion ? Motion.fade : Motion.settle, value: recent.map(\.id))
        }
        Rules {
            RowLink("Service history", destination: { ServiceHistoryView(vehicleID: car.id) }) {
                FormValue("\(car.serviceHistory.count)", color: Palette.subtext)
            }
        }
    }

    private var mileageSource: String {
        if liveOdometer != nil { return "Read from the adapter" }
        if car?.currentMileage != nil { return "As last read or entered" }
        return "Not set. Connect an adapter, or set it yourself."
    }

    // MARK: Sheets

    @ViewBuilder
    private func form(_ sheet: Sheet, _ car: SavedVehicle) -> some View {
        let name = car.vehicle.displayName
        switch sheet {
        case .log:
            LogServiceForm(vehicleName: name, currentMiles: currentMiles, car: car) { record in
                pending = { ServiceSaving.log(record, for: car.id, in: vehicleStore) }
            }
        case .mileage:
            SetMileageForm(vehicleName: name, detectedMiles: liveOdometer, initialMiles: currentMiles, car: car) { miles in
                pending = { ServiceSaving.setMileage(miles, for: car.id, in: vehicleStore) }
            }
        case .oil:
            LogOilChangeForm(vehicleName: name, currentMiles: currentMiles, car: car) { date, miles in
                pending = { ServiceSaving.logOilChange(date: date, miles: miles, for: car.id, in: vehicleStore) }
            }
        }
    }

    private func commitPending() {
        guard let pending else { return }
        self.pending = nil
        Feedback.play(.value)
        withAnimation(reduceMotion ? Motion.fade : Motion.settle, pending)
    }
}

// MARK: - Pieces

/// One service: what, when, at what mileage, and what it cost on the right.
struct ServiceHistoryRow: View {
    let record: ServiceRecord
    let units: UnitConverter

    var body: some View {
        let line = "\(record.date.formatted(date: .abbreviated, time: .omitted)) at \(units.distance(record.mileage))"
        FormRow(record.type.title, detail: [line, record.notes].compactMap { $0 }.joined(separator: "\n")) {
            if let cost = record.cost { FormValue(Figures.dollars(cost), color: Palette.subtext) }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - History

/// Every service, newest first, by year. Swipe one to delete it.
struct ServiceHistoryView: View {
    let vehicleID: UUID?
    @EnvironmentObject private var vehicleStore: VehicleStore
    @AppStorage("useMetricUnits") private var useMetricUnits = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat = 0
    @State private var isScrolled = false
    @State private var hasPassed = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isPushed) private var isPushed
    @Environment(\.isPresented) private var isPresented
    @Environment(\.dismiss) private var dismiss

    private var car: SavedVehicle? { vehicleStore.savedVehicles.first { $0.id == vehicleID } }
    private var records: [ServiceRecord] { (car?.serviceHistory ?? []).sorted { $0.date > $1.date } }

    var body: some View {
        Group {
            if records.isEmpty {
                FormPage("Service history") {
                    if let car { CarLine(car.vehicle.displayName) }
                    EmptyStage(car: car, title: "Nothing logged yet",
                               text: "A service you log stands here with its date, its mileage and what it cost.")
                }
            } else if ColumnPlan(width: width, isLargeText: typeSize.isAccessibilitySize).first != nil {
                wide
            } else {
                list
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .animation(reduceMotion ? Motion.fade : Motion.settle, value: records.map(\.id))
    }

    /// The car beside its record.
    private var wide: some View {
        FormPage("Service history") {
            if let car {
                CarLine(car.vehicle.displayName)
                FormCar(car: car, share: 0.9).padding(.horizontal, -Measure.margin).padding(.vertical, 14)
            }
            ForEach(ServiceYear.all(records)) { year in
                VStack(alignment: .leading, spacing: 0) {
                    heading(year).padding(.top, Measure.section).padding(.bottom, 8)
                    Rules { ForEach(year.records) { row($0) } }
                }
            }
            Prose("Hold a service to delete it.", .label).foregroundStyle(Palette.subtext).padding(.top, 14)
        }
    }

    private func heading(_ year: ServiceYear) -> some View {
        HStack(alignment: .firstTextBaseline) {
            SubHeading(year.title)
            Spacer(minLength: 8)
            if let spent = year.spent { Prose(Figures.dollars(spent), .label).foregroundStyle(Palette.subtext).monospacedDigit() }
        }
        .accessibilityElement(children: .combine)
    }

    private func row(_ record: ServiceRecord) -> some View {
        ServiceHistoryRow(record: record, units: UnitConverter(useMetric: useMetricUnits))
            .contextMenu {
                Button(role: .destructive) { delete(record) } label: { Label("Delete", systemImage: "trash") }
            }
            .accessibilityAction(named: "Delete") { delete(record) }
    }

    private var top: PageTopPlan { PageTopPlan(isPushed: isPushed, isLargeText: typeSize.isAccessibilitySize) }

    private var list: some View {
        List {
            VStack(alignment: .leading, spacing: 0) {
                if !top.titleIsInBar {
                    Prose("Service history", .verdict)
                        .foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                        .frame(minHeight: 52, alignment: .leading)
                }
                if let car {
                    CarLine(car.vehicle.displayName)
                    FormCar(car: car, share: 0.8)
                        .padding(.horizontal, -Measure.margin)
                        .padding(.vertical, 10)
                }
            }
            .plainRow(top: 0, bottom: 4)
            ForEach(ServiceYear.all(records)) { year in
                heading(year)
                .plainRow(top: Measure.section, bottom: 8)
                ForEach(year.records) { record in
                    VStack(spacing: 0) {
                        Hairline()
                        row(record)
                        if record.id == year.records.last?.id { Hairline() }
                    }
                    .plainRow(top: 0, bottom: 0)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) { delete(record) } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            }
            Prose("Swipe a service to delete it.", .label)
                .foregroundStyle(Palette.subtext)
                .plainRow(top: 14, bottom: 14)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 0, for: .scrollContent)
        .scrollIndicators(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .environment(\.defaultMinListHeaderHeight, 0)
        .background(StudioWall(lightAt: 250).ignoresSafeArea())
        .environment(\.readingWidth, max(0, min(width, Measure.column) - Measure.margin * 2))
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 3 } action: { isScrolled = $1 }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 44 } action: { hasPassed = $1 }
        .pageTop("Service history", isRaised: top.titleIsInBar, isScrolled: isScrolled, hasPassed: hasPassed,
                 close: PageClose.standing(nil, isPushed: isPushed, isPresented: isPresented, dismiss: dismiss), width: width)
    }

    private func delete(_ record: ServiceRecord) {
        guard let vehicleID else { return }
        Feedback.play(.delete)
        withAnimation(reduceMotion ? Motion.fade : Motion.unfold) {
            vehicleStore.deleteServiceRecord(record.id, for: vehicleID)
        }
    }
}

/// The services of one year, and what was written down as their cost.
struct ServiceYear: Identifiable, Equatable {
    let year: Int
    let records: [ServiceRecord]
    var id: Int { year }
    var title: String { String(year) }
    /// Nil when none of them has a cost.
    var spent: Double? {
        let costs = records.compactMap(\.cost)
        return costs.isEmpty ? nil : costs.reduce(0, +)
    }

    /// Newest first.
    static func all(_ records: [ServiceRecord], calendar: Calendar = .current) -> [ServiceYear] {
        Dictionary(grouping: records) { calendar.component(.year, from: $0.date) }
            .map { ServiceYear(year: $0.key, records: $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.year > $1.year }
    }

    static func == (a: ServiceYear, b: ServiceYear) -> Bool { a.year == b.year && a.records.map(\.id) == b.records.map(\.id) }
}

// MARK: - Notifications

/// Reminders on or off. Turning them on asks the phone, in words, the first time.
struct ReminderToggle: View {
    @EnvironmentObject private var store: VehicleStore
    @AppStorage(ServiceNotifications.key) private var isWanted = false
    @State private var isAllowed = false
    @State private var isRefused = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        ToggleRow(title: "Reminders", detail: "A note before a service comes due by an interval you set", isOn: Binding {
            isWanted && isAllowed
        } set: { on in
            guard on else {
                isWanted = false
                ServiceNotifications.removeAll()
                return
            }
            Task {
                let allowed = await ServiceNotifications.ask()
                isAllowed = allowed
                isWanted = allowed
                isRefused = !allowed
                if allowed { ServiceNotifications.refresh(store.garage) }
            }
        })
        .task { isAllowed = await ServiceNotifications.isAuthorized() }
        .alert("Notifications are off for ClearDrive", isPresented: $isRefused) {
            Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("Turn them on in your phone's Settings to get reminders.")
        }
    }
}

/// A reminder of a service, worked out only from the interval its owner set.
enum ServiceNotifications {
    static let key = "enableNotifications"

    typealias Reminder = ServiceNotice

    static func isAuthorized() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .authorized
    }

    static func ask() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])) ?? false
    }

    static func removeAll() {
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    }

    /// What there is to remind of, only by the owner's intervals. Never a sample car.
    static func reminders(for vehicle: SavedVehicle, useMetric: Bool, now: Date = .now) -> [Reminder] {
        ServiceNotice.all(for: vehicle, useMetric: useMetric, now: now)
    }

    /// Replaces every reminder with what is true now.
    static func refresh(_ garage: [SavedVehicle]) {
        guard UserDefaults.standard.bool(forKey: key) else { return }
        Task {
            guard await isAuthorized() else { return }
            removeAll()
            for reminder in garage.flatMap({ reminders(for: $0, useMetric: UserDefaults.standard.bool(forKey: "useMetricUnits")) }) { add(reminder) }
        }
    }

    private static func add(_ reminder: Reminder) {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body
        content.sound = .default
        let when = reminder.date.map { Calendar.current.dateComponents([.year, .month, .day, .hour], from: $0) } ?? DateComponents(hour: 9, minute: 0)
        let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: reminder.identifier, content: content, trigger: trigger))
    }
}
