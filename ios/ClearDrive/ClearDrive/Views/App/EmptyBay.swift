//
//  EmptyBay.swift
//  ClearDrive
//
//  A garage car with no photo: the light is on its place on the floor, its maker's sign is on the wall
//  over it, and the one thing to do stands where the car would. No car is drawn.
//

import SwiftUI

/// The light on the floor where the car would stand.
struct BayLight: View {
    let unit: CGFloat

    static let size = CGSize(width: 340, height: 96)

    var body: some View {
        EllipticalGradient(stops: (0...8).map { step in
            let at = Double(step) / 8
            return .init(color: .white.opacity(0.11 * pow(1 - at, 1.7)), location: at)
        }, center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
            .frame(width: Self.size.width * unit, height: Self.size.height * unit)
            .accessibilityHidden(true)
    }
}

/// What can be done about it, in the bay.
struct AddPhotoHere: View {
    let vehicle: VehicleInfo
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "camera.fill").font(.callout).accessibilityHidden(true)
                Text("Add a photo").font(.body.weight(.medium))
            }
            // It stands in the light, where a link's green cannot be read.
            .foregroundStyle(Palette.ink)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .fixedSize()
            .padding(.horizontal, 14)
            .frame(minHeight: Measure.target)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle(scale: 0.95))
        .accessibilityLabel("Add a photo of your \(vehicle.modelAndTrim)")
        .accessibilityIdentifier("garage.addPhoto")
    }
}

/// Stays with its bay as the cars are turned, and is only there when that bay is in front.
struct InItsBay: ViewModifier {
    let pager: PagerPlace
    let index: Int
    let width: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let away = Double(index) - (reduceMotion ? pager.fraction.rounded() : pager.fraction)
        if abs(away) < 0.34 {
            content
                .opacity(max(0, 1 - abs(away) * 3))
                .offset(x: away * width * 0.4)
        }
    }
}

nonisolated enum EmptyBay {
    /// How far the cars behind stand aside of a sign, in hero units: clear of it and of its bay.
    static let aside: CGFloat = 104

    /// How much of what is in front is a sign, while two are trading places. `isSign` by car.
    static func share(_ isSign: [Bool], at fraction: Double) -> Double {
        guard !isSign.isEmpty else { return 0 }
        let place = min(max(fraction, 0), Double(isSign.count - 1)), left = Int(place), right = min(left + 1, isSign.count - 1)
        let t = place - Double(left)
        return (isSign[left] ? 1 - t : 0) + (isSign[right] ? t : 0)
    }
}
