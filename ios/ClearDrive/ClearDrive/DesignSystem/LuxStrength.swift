//
//  LuxStrength.swift
//  ClearDrive
//
//  How much of the studio's light there is. The owner chose it from three pictures (Medium,
//  2026-12-01). Everything that is lit takes its share from here.
//

import Foundation

nonisolated enum LuxStrength {
    /// Between none and all of it.
    static let value = 0.62

    static func mix(_ none: Double, _ all: Double) -> Double { none + (all - none) * value }

    /// The light on the wall, calmer than the rest, and over the car, and what fills the room.
    static let wall = 0.54, key = mix(0.26, 1.1), fill = mix(1.2, 1)
    /// How far the photo goes to its relit self.
    static let car = mix(0.10, 1.05)
    static let reflection = mix(0.10, 0.92)
}
