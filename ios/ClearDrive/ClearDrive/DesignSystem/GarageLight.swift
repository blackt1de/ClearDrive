//
//  GarageLight.swift
//  ClearDrive
//
//  The garage's room: the same one as Home's, a little wider awake. As cars are turned its light
//  goes after the one that leaves, draws in, and comes back with the one that arrives.
//

import SwiftUI

nonisolated enum GarageLight {
    /// How far aside the light is, of its furthest, between two cars: after the one that goes, then
    /// with the one that comes. 0 on every car.
    static func follow(_ fraction: Double) -> Double { -sin(2 * .pi * fraction) }

    /// Home's light, this much of it.
    static func light(_ lit: Double) -> RoomLight {
        var light = RoomLight.home.times(lit)
        // The car first: a little less of the wall than Home has.
        light.wall *= 0.85
        return light
    }
}

/// As large as it is given.
struct GarageRoomBack: View {
    let pager: PagerPlace
    /// Which cars are signs. With none at all nothing stands here.
    let signs: [Bool]
    let tire: CGFloat
    var center: CGFloat?
    let unit: CGFloat
    /// How far the light is up, 0 to 1.
    let light: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let fraction = max(0, reduceMotion ? pager.fraction.rounded() : pager.fraction)
        let draw = reduceMotion ? 1 : BayPlace.draw(fraction), follow = reduceMotion ? 0 : GarageLight.follow(fraction)
        // Between two cars nothing stands in front, so nothing darkens the floor there.
        let between = reduceMotion ? 0 : min(1, (1 - BayPlace.dip(fraction)) / 0.6)
        let bare = signs.isEmpty ? 1 : max(EmptyBay.share(signs, at: fraction), between)
        ZStack(alignment: .top) {
            if bare < 1 { room(.room, draw, follow) }
            // Already there, unseen, so that nothing has to be made as a finger starts.
            if bare > 0 || signs.count > 1 { room(.empty, draw, follow).opacity(max(bare, 0.004)) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.garageDeep)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func room(_ plates: LuxPlates, _ draw: Double, _ follow: Double) -> some View {
        LuxRoom(plates: plates, light: GarageLight.light(draw), tire: tire, center: center, unit: unit, aside: CGFloat(follow) * 46 * unit, lean: follow * 0.5,
                lit: light, ground: Palette.garageDeep)
            // Past its reach it is the ground's own color, and nothing is drawn.
            .frame(height: tire + 268 * unit)
    }
}
