//
//  LogbookUnits.swift
//  ClearDrive
//
//  Which units the app's own switch asks for and which money the region uses, for showing and for
//  reading what is typed.
//  The logbook itself keeps kilometers and liters, so changing region changes only what is shown.
//

import Foundation

nonisolated struct LogbookUnits: Sendable {
    enum Economy: Sendable { case litersPer100Km, milesPerUSGallon, milesPerImperialGallon }

    let locale: Locale
    /// The app's units switch. Nil follows the region.
    let useMetric: Bool?

    init(locale: Locale = .current, useMetric: Bool? = nil) {
        self.locale = locale
        self.useMetric = useMetric
    }

    private var system: Locale.MeasurementSystem {
        guard let useMetric else { return locale.measurementSystem }
        if useMetric { return .metric }
        return locale.measurementSystem == .uk ? .uk : .us
    }

    var distance: UnitLength { system == .metric ? .kilometers : .miles }
    var volume: UnitVolume {
        switch system {
        case .us: .gallons
        case .uk: .imperialGallons
        default: .liters
        }
    }
    var economy: Economy {
        switch system {
        case .us: .milesPerUSGallon
        case .uk: .milesPerImperialGallon
        default: .litersPer100Km
        }
    }

    /// The currency the region uses, or nil when it has none to offer.
    var currencyCode: String? { locale.currency?.identifier }

    // MARK: Into the logbook (kilometers, liters)

    func kilometers(fromShown value: Double) -> Double {
        Measurement(value: value, unit: distance).converted(to: .kilometers).value
    }

    func liters(fromShown value: Double) -> Double {
        Measurement(value: value, unit: volume).converted(to: .liters).value
    }

    // MARK: Out to the screen

    func shownDistance(km: Double) -> Double { Measurement(value: km, unit: UnitLength.kilometers).converted(to: distance).value }
    func shownVolume(liters: Double) -> Double { Measurement(value: liters, unit: UnitVolume.liters).converted(to: volume).value }

    func distanceText(km: Double) -> String {
        Measurement(value: shownDistance(km: km), unit: distance)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0...1))).locale(locale))
    }

    func volumeText(liters: Double) -> String {
        Measurement(value: shownVolume(liters: liters), unit: volume)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0...2))).locale(locale))
    }

    func economyText(litersPer100Km: Double) -> String {
        switch economy {
        case .litersPer100Km:
            return "\(litersPer100Km.formatted(.number.precision(.fractionLength(1)).locale(locale))) L/100 km"
        case .milesPerUSGallon:
            return "\((235.214583 / litersPer100Km).formatted(.number.precision(.fractionLength(1)).locale(locale))) mpg"
        case .milesPerImperialGallon:
            return "\((282.480936 / litersPer100Km).formatted(.number.precision(.fractionLength(1)).locale(locale))) mpg"
        }
    }

    func moneyText(_ amount: Decimal, code: String) -> String {
        amount.formatted(.currency(code: code).locale(locale))
    }

    func dateText(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale))
    }

    // MARK: From the keyboard

    /// A plain non-negative number as the region writes it ("12,5" or "12.5"). Nil when it is not one.
    func number(from text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.isLenient = false
        guard let value = formatter.number(from: trimmed)?.doubleValue, value.isFinite, value >= 0 else { return nil }
        return value
    }

    func decimal(from text: String) -> Decimal? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.isLenient = false
        formatter.generatesDecimalNumbers = true
        guard let value = formatter.number(from: trimmed) as? NSDecimalNumber, value != .notANumber, value.decimalValue >= 0 else { return nil }
        return value.decimalValue
    }
}
