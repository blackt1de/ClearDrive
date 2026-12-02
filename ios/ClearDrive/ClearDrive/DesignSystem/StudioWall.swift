//
//  StudioWall.swift
//  ClearDrive
//
//  The room behind a screen, with its light where the screen needs it. The light drifts a little
//  as the phone turns and as cars go by.
//

import SwiftUI

struct StudioWall: View {
    /// Where the light's middle is, below the top of the screen.
    var lightAt: CGFloat = 250
    var unit: CGFloat = 1
    /// How far aside the light is, in points.
    var drift: CGFloat = 0
    /// 1 is Home's light. Less is a quiet room.
    var strength: Double = 1
    /// How far the light has been drawn in on the car, 0 to 1.
    var focus: Double = 0
    /// Where a car's tires stand. Without one nothing stands here.
    var tire: CGFloat?
    /// The light itself, where the screen knows it.
    var exact: RoomLight?
    /// How far the car's middle is aside of the middle of this.
    var middle: CGFloat = 0
    @Environment(\.isRoomLit) private var isLit
    @Environment(\.colorSchemeContrast) private var contrast

    /// What turns it.
    var tilt: TiltSource?
    var turned: (() -> Double)?

    /// How far in front of the tires the floor has become the page, in hero units.
    static let reach: CGFloat = 262

    var body: some View {
        let stands = tire ?? lightAt + 154 * unit
        GeometryReader { proxy in
            RoomPictures(plates: tire == nil ? .empty : .room, light: contrast == .increased ? (exact ?? light).times(0.35) : exact ?? light,
                         tire: stands, width: proxy.size.width, middle: middle + drift, unit: unit, isLit: isLit, tilt: tilt, turned: turned)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.page)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var light: RoomLight {
        let home = strength >= 1 ? RoomLight.home : RoomLight(ambient: 1.25, left: 0, center: min(1, strength), right: 0, wall: strength)
        return .between(home, .scanning, focus)
    }
}

/// The room behind a car whose tires are `tire` below the top of this. It comes up from dark: the wall
/// first, so the car is a shape against it, then the light over it.
struct RoomPictures: View {
    var plates = LuxPlates.room
    var light = RoomLight.home
    let tire: CGFloat
    let width: CGFloat
    var middle: CGFloat = 0
    var unit: CGFloat = 1
    var isLit = true
    var tilt: TiltSource?
    var turned: (() -> Double)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let above = (tire / 100).rounded(.up) * 100
        let view = LuxView(plates: plates, light: light, lean: 0, width: width.rounded(), middle: (middle * 2).rounded() / 2, above: above,
                           below: (StudioWall.reach * unit).rounded(), unit: unit)
        ZStack(alignment: .top) {
            if !isLit || comesUp { wallOnly(view).opacity(isLit ? 1 : 0).animation(isLit ? Motion.lightsUp : Motion.fade, value: isLit) }
            LuxPictureView(view: view, ground: Palette.page, tilt: tilt, turned: turned)
                .opacity(isLit ? 1 : 0)
                .animation(isLit && comesUp && !reduceMotion ? Motion.lightsUp.delay(0.16) : Motion.fade, value: isLit)
        }
        .offset(y: tire - above)
        .onChange(of: isLit, initial: true) { _, lit in
            if !lit { comesUp = true } else if comesUp {
                Task {
                    try? await Task.sleep(for: .seconds(1.2))
                    comesUp = false
                }
            }
        }
    }

    @State private var comesUp = false

    private func wallOnly(_ view: LuxView) -> some View {
        var first = view
        first.light = RoomLight(ambient: light.ambient * 0.5, left: 0, center: 0, right: 0, wall: light.wall)
        return LuxPictureView(view: first, ground: Palette.page)
    }
}
