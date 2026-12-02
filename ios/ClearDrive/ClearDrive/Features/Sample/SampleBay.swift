//
//  SampleBay.swift
//  ClearDrive
//
//  Where a car would stand in the sample: the lit floor of an empty bay, and whose car goes
//  there. The sample is no real car, so it has no picture and none is drawn.
//

import SwiftUI

struct SampleBay: View {
    static let words = "Your own car stands here"
    /// The hero's scale.
    let unit: CGFloat

    var body: some View {
        ZStack {
            // Its light, on the floor.
            EllipticalGradient(stops: [.init(color: .white.opacity(0.13), location: 0), .init(color: .white.opacity(0.05), location: 0.55),
                                       .init(color: .white.opacity(0), location: 1)], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
                .frame(width: 330 * unit, height: 84 * unit)
            Text(Self.words)
                .font(.system(size: 15 * unit))
                .foregroundStyle(Palette.ink.opacity(0.86))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 34 * unit)
        }
        .frame(width: 292 * unit, height: 64 * unit)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
