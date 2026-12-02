//
//  QuietRoom.swift
//  ClearDrive
//
//  The room behind the pages that are read: its light low, and nothing standing in it but the car
//  a page is about. And a car standing in that light, at any size.
//

import SwiftUI

extension RoomLight {
    /// Where nothing stands and words are read: enough of the wall that the page has a top.
    static let reading = RoomLight(ambient: 1, left: 0.15, center: 0.4, right: 0.15, wall: 0.36)
}

/// The room behind a list. Nothing stands in it.
struct QuietRoom: View {
    var ground: Color = Palette.page

    var body: some View {
        LuxRoom(plates: .empty, light: .reading, tire: 300, ground: ground, reach: 200)
            .frame(height: 506)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(ground)
            .accessibilityHidden(true)
    }
}

/// Where the car a page is about stands on it, so that the page's room is lit for it.
@Observable
final class RoomStand {
    nonisolated struct Place: Equatable, Sendable { var x: CGFloat, tire: CGFloat, unit: CGFloat }
    var place: Place?
    nonisolated init() {}
    nonisolated deinit {}

    nonisolated static let space = "form.room"
}

extension EnvironmentValues {
    @Entry var roomStand: RoomStand?
}

extension View {
    /// The car whose tires are on this view's bottom edge is the one the page's room is lit for.
    func standsInRoom(_ unit: CGFloat, isOn: Bool = true) -> some View { modifier(StandsInRoom(unit: unit, isOn: isOn)) }
}

private struct StandsInRoom: ViewModifier {
    let unit: CGFloat
    let isOn: Bool
    @Environment(\.roomStand) private var stand

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: RoomStand.Place.self) { proxy in
                let frame = proxy.frame(in: .named(RoomStand.space))
                return .init(x: frame.midX, tire: frame.maxY, unit: unit)
            } action: { place in
                if isOn, stand?.place != place { stand?.place = place }
            }
            .onChange(of: isOn) { _, isOn in if !isOn { stand?.place = nil } }
            .onDisappear { stand?.place = nil }
    }
}

// MARK: - A car in it

/// One car standing on the floor, with its shadow and its reflection, or its maker's sign over the
/// light where it would stand.
struct RoomCar: View {
    let subject: CarSubject
    let phase: VehiclePhoto.Phase
    /// How wide the car is.
    let width: CGFloat
    var drawings: StageDrawings?
    /// 0 is in front; further back it is out of focus and shows nothing in the floor.
    var near = 0.0
    /// It is here and not on its way.
    var isHere = true
    /// How far over the floor a sign is, of the car's width.
    var lift: CGFloat = 0.16

    var body: some View {
        let slot = CGSize(width: width, height: width * HeroMetrics.slotHeight / HeroMetrics.slotWidth)
        ZStack(alignment: .bottom) {
            switch phase {
            case .photo(let photo):
                let frame = VehiclePhoto.frame(imageSize: photo.image.size, car: photo.car, slot: slot)
                let blur = Double(Motion.ramp(CGFloat(near), 0.4, 0.95))
                ZStack {
                    if let drawings {
                        PhotoLayer(image: drawings.reflection, frame: drawings.frame(in: frame), slot: slot)
                            .opacity(isHere ? LuxStrength.reflection * (photo.hasOwnShadow ? 0.55 : 1) * max(0, 1 - near * 1.5) : 0)
                            .animation(Motion.fade, value: isHere)
                    }
                    if let shadow = photo.shadow { PhotoLayer(image: shadow, frame: VehiclePhoto.padded(frame), slot: slot) }
                    PhotoLayer(image: photo.image, frame: frame, slot: slot).opacity(photo.soft == nil ? 1 : 1 - Double(Motion.ramp(CGFloat(blur), 0.75, 1)))
                    if blur > 0, let soft = photo.soft {
                        PhotoLayer(image: soft, frame: VehiclePhoto.padded(frame), slot: slot).opacity(blur)
                    }
                }
            case .lettered:
                MakerSign(make: subject.vehicle.make, model: subject.vehicle.model, size: width * 0.28)
                    .frame(width: width, height: slot.height * 0.7)
                    .offset(y: -width * lift)
            case .loading: Color.clear
            }
        }
        .frame(width: slot.width, height: slot.height, alignment: .bottom)
        .background(alignment: .bottom) {
            if phase.isLettered { BayLight(unit: width / 378).offset(y: width * 0.05).opacity(max(0, 1 - near * 2.4)) }
        }
        .accessibilityHidden(true)
    }
}

/// A car as small as a row needs it, in a little light of its own.
struct RowCar: View {
    let subject: CarSubject
    let phase: VehiclePhoto.Phase
    /// How wide the car is.
    let width: CGFloat

    var body: some View {
        let slot = CGSize(width: width, height: width * 0.56)
        ZStack(alignment: .bottom) {
            EllipticalGradient(stops: (0...6).map { step in
                let at = Double(step) / 6
                return .init(color: .white.opacity(0.06 * pow(1 - at, 1.6)), location: at)
            }, center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
                .frame(width: width * 1.34, height: width * 0.46)
                .offset(y: width * 0.17)
            switch phase {
            case .photo(let photo):
                let frame = VehiclePhoto.frame(imageSize: photo.image.size, car: photo.car, slot: slot)
                if let shadow = photo.shadow { PhotoLayer(image: shadow, frame: VehiclePhoto.padded(frame), slot: slot) }
                PhotoLayer(image: photo.image, frame: frame, slot: slot)
            case .lettered:
                if Brand.mark(for: subject.vehicle.make) != nil {
                    MakerSign(make: subject.vehicle.make, model: subject.vehicle.model, size: width * 0.36)
                        .frame(width: width * 0.9, height: slot.height)
                } else {
                    // The row beside it names the model: here its maker, quietly, as a sign would.
                    Text(subject.vehicle.make.uppercased())
                        .font(.system(size: max(11, width * 0.105), weight: .medium))
                        .tracking(width * 0.016)
                        .foregroundStyle(Palette.onWall)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(width: width * 0.9, height: slot.height)
                }
            case .loading: Color.clear
            }
        }
        .frame(width: slot.width, height: slot.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
