//
//  LogbookDraft.swift
//  ClearDrive
//
//  What is typed into the entry form, and the checks that turn it into an entry. Pure, so the
//  rules can be tested without a screen. Nothing is filled in for the person: a blank stays
//  missing and is shown as Unavailable.
//

import Foundation

nonisolated struct LogEntryDraft: Equatable, Sendable {
    var kind: LogKind = .fillUp
    var category: LogCategory = .maintenance
    var date = Date()
    var mileageText = ""
    var amountText = ""
    var currencyCode: String?
    var fuelText = ""
    var isFullTank = false
    var note = ""

    init() {}

    init(editing entry: LogEntry, units: LogbookUnits) {
        kind = entry.kind
        category = entry.category == .fuel ? .maintenance : entry.category
        date = entry.date
        mileageText = entry.odometerKm.map { Self.text(units.shownDistance(km: $0), units) } ?? ""
        amountText = entry.cost.map { Self.text(NSDecimalNumber(decimal: $0.amount).doubleValue, units, maxDigits: 2) } ?? ""
        currencyCode = entry.cost?.currencyCode
        fuelText = entry.fuelLiters.map { Self.text(units.shownVolume(liters: $0), units) } ?? ""
        isFullTank = entry.isFullTank
        note = entry.note
    }

    private static func text(_ value: Double, _ units: LogbookUnits, maxDigits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(maxDigits == 2 && value != value.rounded() ? 2...2 : 0...maxDigits)).grouping(.never).locale(units.locale))
    }

    enum Outcome: Equatable, Sendable {
        case entry(LogEntry)
        /// Plain sentences, one for each thing to fix.
        case problems([String])
    }

    func build(id: UUID = UUID(), units: LogbookUnits, now: Date = Date()) -> Outcome {
        var problems: [String] = []

        var odometer: Double?
        if !mileageText.trimmed.isEmpty {
            if let value = units.number(from: mileageText) { odometer = units.kilometers(fromShown: value) }
            else { problems.append("The mileage must be a number.") }
        }

        var cost: Money?
        if !amountText.trimmed.isEmpty {
            if let amount = units.decimal(from: amountText) {
                if let code = currencyCode { cost = Money(amount: amount, currencyCode: code) }
                else { problems.append("Choose the currency for the amount.") }
            } else {
                problems.append("The amount must be a number.")
            }
        }

        var liters: Double?
        if kind == .fillUp, !fuelText.trimmed.isEmpty {
            if let value = units.number(from: fuelText), value > 0 { liters = units.liters(fromShown: value) }
            else { problems.append("The fuel amount must be a number above zero.") }
        }

        if date > now.addingTimeInterval(60) { problems.append("The date is in the future.") }

        switch kind {
        case .expense:
            if amountText.trimmed.isEmpty { problems.append("Write the amount you spent.") }
        case .fillUp:
            if fuelText.trimmed.isEmpty, amountText.trimmed.isEmpty { problems.append("Write the fuel amount, the cost, or both.") }
        }

        guard problems.isEmpty else { return .problems(problems) }
        return .entry(LogEntry(id: id, kind: kind, category: kind == .fillUp ? .fuel : category, date: date,
                               odometerKm: odometer, cost: cost, fuelLiters: liters,
                               isFullTank: isFullTank, note: note.trimmed))
    }
}

private extension String {
    nonisolated var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
