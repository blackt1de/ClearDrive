//
//  ServiceLogic.swift
//  ClearDrive
//
//  What the service screens decide, apart from how they look: when a service is due, whether
//  what was typed can be saved, and what is saved. A service is due only by the owner's interval.
//

import Foundation

extension ServiceType {
    /// "Oil Change" read as a sentence: "Oil change".
    var title: String { rawValue.prefix(1) + rawValue.dropFirst().lowercased() }
}

// MARK: - Due

/// Where a service stands against the interval the owner set for it. Without one nothing is due.
enum ServiceDue: Equatable {
    /// The owner has set no interval.
    case noInterval
    /// An interval, and no service logged to count from.
    case notLogged
    /// An interval in miles, and no mileage to set it against.
    case noMileage
    /// `miles` left, the day it is due, or both. Nil where it is not counted or not known.
    case ok(miles: Int?, date: Date?)
    case dueSoon(miles: Int?, date: Date?)
    /// Miles past, the day it was due, or both.
    case overdue(miles: Int?, since: Date?)

    /// A tenth of the interval is "due soon".
    static func status(interval: ServiceInterval?, lastMileage: Double?, lastDate: Date?, currentMileage: Double?,
                       now: Date = .now, calendar: Calendar = .current) -> ServiceDue {
        guard let interval, interval.isSet else { return .noInterval }
        let each = interval.miles.flatMap { $0 > 0 ? $0 : nil }, months = interval.months.flatMap { $0 > 0 ? $0 : nil }
        var left: Double?, dueOn: Date?
        if let each, let lastMileage, let currentMileage { left = each - (currentMileage - lastMileage) }
        if let months, let lastDate { dueOn = calendar.date(byAdding: .month, value: months, to: lastDate) }
        if left == nil, dueOn == nil { return lastMileage == nil && lastDate == nil ? .notLogged : .noMileage }

        let isMilesOver = left.map { $0 <= 0 } ?? false, isDateOver = dueOn.map { $0 < now } ?? false
        if isMilesOver || isDateOver {
            return .overdue(miles: isMilesOver ? Int(abs(left!)) : nil, since: isDateOver ? dueOn : nil)
        }
        let miles = left.map { Int($0) }
        let isMilesSoon = each.flatMap { each in left.map { $0 <= each * 0.1 } } ?? false
        let isDateSoon = dueOn.flatMap { due in lastDate.map { due.timeIntervalSince(now) <= due.timeIntervalSince($0) * 0.1 } } ?? false
        return isMilesSoon || isDateSoon ? .dueSoon(miles: miles, date: dueOn) : .ok(miles: miles, date: dueOn)
    }

    /// In words, so no state is told by color alone. A due figure always says whose interval it is.
    func text(units: UnitConverter) -> String {
        func distance(_ miles: Int) -> String { "\(units.distance(Double(miles), includeUnit: false)) \(units.distanceUnit())" }
        func day(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .omitted) }
        switch self {
        case .noInterval: return "No interval set"
        case .notLogged: return "Not logged yet"
        case .noMileage: return "Mileage unavailable"
        case .ok(let miles?, let date?): return "\(distance(miles)) left, or until \(day(date)), by your interval"
        case .ok(let miles?, nil): return "\(distance(miles)) left, by your interval"
        case .dueSoon(let miles?, let date?): return "Due in \(distance(miles)) or by \(day(date)), by your interval"
        case .dueSoon(let miles?, nil): return "Due in \(distance(miles)), by your interval"
        case .ok(nil, let date?), .dueSoon(nil, let date?): return "Due \(day(date)), by your interval"
        case .ok(nil, nil), .dueSoon(nil, nil): return Reading.unavailable
        case .overdue(let miles?, _): return "\(distance(miles)) past your interval"
        case .overdue(nil, let date?): return "Past your interval since \(day(date))"
        case .overdue(nil, nil): return "Past your interval"
        }
    }

    var isOverdue: Bool { if case .overdue = self { true } else { false } }
    /// There is a due figure to show.
    var isTracked: Bool {
        switch self {
        case .noInterval, .notLogged, .noMileage: false
        case .ok, .dueSoon, .overdue: true
        }
    }
}

/// One service and where it stands.
struct ServiceReminder: Identifiable, Equatable {
    let type: ServiceType
    let interval: ServiceInterval?
    var due: ServiceDue
    /// The share of the interval that is left, for putting the most pressing first.
    var share: Double?
    var id: ServiceType { type }

    /// The services most cars come in for, listed whether or not they have an interval.
    static let common: [ServiceType] = [.oilChange, .tireRotation, .brakeService, .airFilter]

    static func list(for vehicle: SavedVehicle?, currentMileage: Double?, now: Date = .now) -> [ServiceReminder] {
        ServiceType.withIntervals.filter { common.contains($0) || vehicle?.interval(for: $0) != nil }.map { type in
            let interval = vehicle?.interval(for: type), last = vehicle?.last(type)
            let due = ServiceDue.status(interval: interval, lastMileage: last?.miles, lastDate: last?.date, currentMileage: currentMileage, now: now)
            return ServiceReminder(type: type, interval: interval, due: due,
                                   share: due.isTracked ? share(interval, last, currentMileage, now) : nil)
        }
    }

    private static func share(_ interval: ServiceInterval?, _ last: (miles: Double?, date: Date?)?, _ current: Double?, _ now: Date) -> Double? {
        var shares: [Double] = []
        if let each = interval?.miles, each > 0, let miles = last?.miles, let current { shares.append(1 - (current - miles) / each) }
        if let months = interval?.months, months > 0, let date = last?.date, let due = Calendar.current.date(byAdding: .month, value: months, to: date), due > date {
            shares.append(due.timeIntervalSince(now) / due.timeIntervalSince(date))
        }
        return shares.min()
    }

    /// Where the due figures come from, under them.
    static let intervalNote = "Due only by the intervals you set for this car. ClearDrive does not know the car's own: they are in your owner's manual."
    /// Where a service is logged.
    static let loggingNote = "When the next one is due comes from the interval you set for this car under Service. Without one, nothing is due."

    /// The one the scale points at: the most pressing of those that are tracked.
    static func mostPressing(for vehicle: SavedVehicle?, currentMileage: Double?, now: Date = .now) -> ServiceReminder? {
        list(for: vehicle, currentMileage: currentMileage, now: now).filter { $0.share != nil }.min { $0.share! < $1.share! }
    }

    /// Why there is nothing to point at, and what to do about it. Nil when there is something.
    static func emptyWords(for vehicle: SavedVehicle?, currentMileage: Double?, now: Date = .now) -> (title: String, detail: String)? {
        let all = list(for: vehicle, currentMileage: currentMileage, now: now)
        if all.contains(where: \.due.isTracked) { return nil }
        let set = all.filter { $0.due != .noInterval }
        if set.isEmpty { return ("No intervals set", "Set how often each service is due from your owner's manual. Until then nothing is counted as due.") }
        if set.contains(where: { $0.due == .notLogged }) { return ("Nothing logged yet", "Log the last service and ClearDrive counts from it by your interval.") }
        return ("Mileage unavailable", "Set the mileage and ClearDrive counts from it by your interval.")
    }

    /// Where the needle stands. Not on OK while the miles of the interval cannot be counted.
    func zone(for vehicle: SavedVehicle?, now: Date = .now) -> SafetyRating? {
        switch due {
        case .noInterval, .notLogged, .noMileage: nil
        case .ok: isPartlyCounted ? nil : .safe
        case .dueSoon: .caution
        case .overdue: .critical
        }
    }

    func text(for vehicle: SavedVehicle?, units: UnitConverter, now: Date = .now) -> String {
        due.text(units: units) + (isPartlyCounted ? ". Mileage unavailable" : "")
    }

    /// Counted by date only, because the miles the interval also has cannot be counted.
    private var isPartlyCounted: Bool {
        guard (interval?.miles ?? 0) > 0 else { return false }
        switch due {
        case .ok(nil, _), .dueSoon(nil, _): return true
        default: return false
        }
    }

    nonisolated static func zoneName(_ zone: SafetyRating) -> String {
        switch zone {
        case .safe: "OK"
        case .caution: "Due soon"
        case .critical: "Overdue"
        case .insufficientData: ""
        }
    }
}

extension SavedVehicle {
    /// When a service was last done, as logged. Nil when it never was.
    func last(_ type: ServiceType) -> (miles: Double?, date: Date?)? {
        if type == .oilChange {
            return lastOilChangeMileage == nil && lastOilChangeDate == nil ? nil : (lastOilChangeMileage, lastOilChangeDate)
        }
        return serviceHistory.filter { $0.type == type }.max { $0.date < $1.date }.map { ($0.mileage, $0.date) }
    }

    private var oil: ServiceReminder? { ServiceReminder.list(for: self, currentMileage: currentMileage).first { $0.type == .oilChange } }

    /// The oil change in a line, for a row of its own.
    func oilSentence(_ units: UnitConverter) -> String {
        guard let oil else { return "" }
        switch oil.due {
        case .noInterval: return last(.oilChange) == nil ? "Log it, and set how often from your manual" : "Set how often from your manual to see when it is due"
        case .notLogged: return "Log your last one to count from it"
        case .noMileage: return "Set the mileage to count by your interval"
        case .ok, .dueSoon, .overdue: return oil.due.text(units: units)
        }
    }

    /// The oil change as a figure and the words under it. `isAsking` is when it is something to do.
    func oilFigure(_ units: UnitConverter) -> (value: String, caption: String, isAsking: Bool) {
        guard let oil else { return (Reading.unavailable, "", false) }
        func day(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day()) }
        switch oil.due {
        case .noInterval: return last(.oilChange) == nil ? ("Log one", "", true) : ("Set interval", "From your manual", true)
        case .notLogged: return ("Log one", "", true)
        case .noMileage: return ("Add mileage", "To count by your interval", true)
        case .overdue(let miles?, _): return (units.distance(Double(miles)), "Past your interval", false)
        case .overdue(nil, let date): return (date.map(day) ?? "Overdue", "Was due, by your interval", false)
        case .ok(let miles?, _), .dueSoon(let miles?, _): return (units.distance(Double(miles)), "Left, by your interval", false)
        case .ok(nil, let date), .dueSoon(nil, let date): return (date.map(day) ?? Reading.unavailable, "Due, by your interval", false)
        }
    }
}

// MARK: - Notices

/// A note to the owner before a service comes due by the interval they set.
struct ServiceNotice: Equatable {
    let identifier: String
    let title: String
    let body: String
    /// Nil for the next morning.
    let date: Date?

    /// What there is to say: a service within 500 miles or two weeks by the owner's own interval.
    /// Nothing without an interval, and never about a sample car.
    static func all(for vehicle: SavedVehicle, useMetric: Bool, now: Date = .now) -> [ServiceNotice] {
        guard !vehicle.vehicle.isSampleCar else { return [] }
        let name = vehicle.vehicle.displayName, units = UnitConverter(useMetric: useMetric), calendar = Calendar.current
        return ServiceReminder.list(for: vehicle, currentMileage: vehicle.currentMileage, now: now).flatMap { reminder -> [ServiceNotice] in
            let left: Int?, due: Date?
            switch reminder.due {
            case .ok(let miles, let date), .dueSoon(let miles, let date): (left, due) = (miles, date)
            case .noInterval, .notLogged, .noMileage, .overdue: return []
            }
            let key = reminder.type.rawValue.lowercased().replacingOccurrences(of: " ", with: "-")
            let title = "\(reminder.type.title) coming up"
            var out: [ServiceNotice] = []
            if let left, left > 0, left <= 500 {
                out.append(ServiceNotice(identifier: "\(key)-\(vehicle.id)", title: title,
                                         body: "\(name): \(units.distance(Double(left))) to go by the interval you set.", date: nil))
            }
            if let due, let days = calendar.dateComponents([.day], from: now, to: due).day, days > 0, days <= 14 {
                let weekBefore = calendar.date(byAdding: .day, value: -7, to: due)
                out.append(ServiceNotice(identifier: "\(key)-date-\(vehicle.id)", title: title,
                                         body: "\(name): due \(due.formatted(date: .abbreviated, time: .omitted)) by the interval you set.",
                                         date: weekBefore.flatMap { $0 > now ? $0 : nil }))
            }
            return out
        }
    }
}

// MARK: - Typed values

enum FieldText {
    /// A number typed by a person: digits, commas and one point. Nil when it is not one.
    static func number(_ text: String) -> Double? {
        let cleaned = text.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "$", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty, cleaned.allSatisfy({ $0.isNumber || $0 == "." }),
              cleaned.filter({ $0 == "." }).count <= 1, let value = Double(cleaned), value.isFinite else { return nil }
        return value
    }
}

/// The mileage typed in the car's own unit. Stored in miles.
struct MileageField: Equatable {
    var text = ""
    var useMetric = false
    static let kilometersPerMile = 1.60934
    /// No car has more; a typo does.
    static let mostMiles = 999_999.0

    /// Miles, or nil while the text is not a mileage.
    var miles: Double? {
        guard let typed = FieldText.number(text), typed == typed.rounded(), typed >= 0 else { return nil }
        let miles = useMetric ? typed / Self.kilometersPerMile : typed
        return miles <= Self.mostMiles ? miles : nil
    }

    var isEmpty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }

    /// What to tell the person, or nil when the field is fine or untouched.
    var error: String? {
        if isEmpty { return nil }
        if miles != nil { return nil }
        let unit = useMetric ? "kilometers" : "miles"
        if let typed = FieldText.number(text), typed >= 0, typed == typed.rounded() { return "That is more than any car has driven. Check the \(unit)." }
        return "Enter the \(unit) as a whole number, like 47,832."
    }

    /// Fills the field from miles, shown in the person's unit.
    static func text(forMiles miles: Double, useMetric: Bool) -> String {
        String(Int((useMetric ? miles * kilometersPerMile : miles).rounded()))
    }
}

/// Everything the log-a-service form asks for.
struct ServiceEntry: Equatable {
    var type: ServiceType = .oilChange
    var date = Date()
    var mileage = MileageField()
    var cost = ""
    var notes = ""
    static let longestNote = 500

    var costValue: Double? {
        let trimmed = cost.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return nil }
        guard let value = FieldText.number(trimmed), value >= 0, value < 1_000_000 else { return nil }
        return value
    }

    var costError: String? {
        let trimmed = cost.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || costValue != nil ? nil : "Enter the cost as a number, like 84.50, or leave it empty."
    }

    func dateError(now: Date = Date()) -> String? {
        date > now.addingTimeInterval(60) ? "A service cannot be in the future." : nil
    }

    var notesError: String? {
        notes.count > Self.longestNote ? "Keep notes under \(Self.longestNote) characters." : nil
    }

    func isValid(now: Date = Date()) -> Bool {
        mileage.miles != nil && costError == nil && dateError(now: now) == nil && notesError == nil
    }

    /// The record to keep, or nil while the entry is not valid.
    func record(now: Date = Date()) -> ServiceRecord? {
        guard isValid(now: now), let miles = mileage.miles else { return nil }
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return ServiceRecord(type: type, date: date, mileage: miles, notes: trimmed.isEmpty ? nil : trimmed, cost: costValue)
    }
}

// MARK: - Saving

/// Saving as the old screens did: the same store calls.
@MainActor
enum ServiceSaving {
    /// Log a service. An oil change also sets the oil-change dates the reminder reads.
    static func log(_ record: ServiceRecord, for vehicleID: UUID, in store: VehicleStore) {
        if record.type == .oilChange {
            store.updateServiceInfo(for: vehicleID, date: record.date, mileage: record.mileage)
        }
        store.addServiceRecord(for: vehicleID, record: record)
    }

    static func setMileage(_ miles: Double, for vehicleID: UUID, in store: VehicleStore) {
        store.updateMileage(for: vehicleID, mileage: miles)
    }

    static func logOilChange(date: Date, miles: Double, for vehicleID: UUID, in store: VehicleStore) {
        store.updateServiceInfo(for: vehicleID, date: date, mileage: miles)
    }

    /// Settings > Clear all data.
    static func clearAllData(in store: VehicleStore) {
        store.clearAllData()
    }
}

// MARK: - Version

/// The version and build in the bundle's Info.plist, as text.
struct AppVersion: Equatable {
    var version: String?
    var build: String?

    init(info: [String: Any]?) {
        func value(_ key: String) -> String? {
            (info?[key] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        }
        version = value("CFBundleShortVersionString")
        build = value("CFBundleVersion")
    }

    static var current: AppVersion { AppVersion(info: Bundle.main.infoDictionary) }

    /// "Version 1.0 (2)". Missing values read "unavailable", never a made-up number.
    var text: String {
        switch (version, build) {
        case let (version?, build?): "Version \(version) (\(build))"
        case let (version?, nil): "Version \(version)"
        case let (nil, build?): "Build \(build)"
        case (nil, nil): "Version unavailable"
        }
    }

    var versionText: String { version ?? Reading.unavailable }
    var buildText: String { build ?? Reading.unavailable }
}
