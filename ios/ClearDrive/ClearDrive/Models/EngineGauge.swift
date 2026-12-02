//
//  EngineGauge.swift
//  ClearDrive
//
//  Engine speed for the scale. It shows the last reading that came from the car and nothing
//  else: the needle moves between readings and never past one, the digits are always a real
//  reading, and one too old is unavailable.
//

import Foundation

nonisolated struct EngineGauge: Equatable, Sendable {
    /// The end of the scale.
    static let full = 8_000.0
    /// How long a reading stands for. Readings come about twice a second.
    static let lifetime: TimeInterval = 3

    private(set) var rpm: Double?
    private(set) var at: Date?

    /// Nil changes nothing: one missed reading is not a stopped engine.
    mutating func receive(_ value: Double?, at date: Date) {
        guard let value, value.isFinite, value >= 0 else { return }
        rpm = value
        at = date
    }

    mutating func clear() { self = EngineGauge() }

    /// The reading, unless it is too old.
    func reading(at now: Date) -> Double? {
        guard let rpm, let at, now.timeIntervalSince(at) <= Self.lifetime else { return nil }
        return rpm
    }

    /// Where on the scale, 0 to 1. A reading past the end stands at the end.
    static func place(_ rpm: Double) -> Double { min(max(rpm / full, 0), 1) }

    /// On the scale's own circle.
    static func angle(_ rpm: Double) -> Double { 212 + 116 * place(rpm) }
}

/// Everything the car is saying now, with the rules above for each of its readings.
nonisolated struct LiveCar: Equatable, Sendable {
    var engine = EngineGauge()
    var speed: Double?
    var coolant: Double?
    var fuel: Int?
    var odometer: Double?
    var isDemo = false

    mutating func receive(_ data: LiveOBDData, at date: Date) {
        engine.receive(data.rpm, at: date)
        speed = data.speed
        coolant = data.coolantTemp
        fuel = data.fuelLevel
        odometer = data.odometer
    }
}
