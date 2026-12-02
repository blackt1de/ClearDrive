//
//  LuxMaterial.swift
//  ClearDrive
//
//  The few marks the quieter screens have, all flat: a bar with a share of it lit, a verdict's mark
//  beside its name, the line under a field being typed in, and a row under a finger. All of
//  it is solid. The car, the room and the words carry the rest.
//

import SwiftUI

extension Palette {
    /// The scale's track where it is only a thin line. Solid.
    static let trackLine = Color(red: 0.165, green: 0.176, blue: 0.178)
    /// A row under a finger. Solid.
    static let pressed = Color(red: 0.110, green: 0.122, blue: 0.124)
}

// MARK: - Marks

/// A share of a bar, lit. With no share nothing is known, and the bar is empty.
struct LitBar: View {
    var share: Double?
    var color = Palette.zoneOK
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(Palette.trackLine)
            if let share {
                Capsule().fill(color).frame(width: max(height, proxy.size.width * min(max(share, 0), 1)))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A verdict's mark beside its name. Empty when there is no verdict.
struct VerdictMark: View {
    let rating: SafetyRating?
    @ScaledMetric(relativeTo: .body) private var tall = 14.0

    var body: some View {
        let tall = min(tall, 36)
        Capsule()
            .fill(rating.map { Palette.zone($0) } ?? Palette.tick)
            .frame(width: max(4, tall * 0.26), height: tall)
            .accessibilityHidden(true)
    }
}

/// The line under a field that is being typed in, running out from where its words start.
struct LitLine: View {
    let isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Capsule()
            .fill(Palette.zoneOK)
            .frame(height: 2)
            .scaleEffect(x: isOn || reduceMotion ? 1 : 0.02, anchor: .leading)
            .opacity(isOn ? 1 : 0)
            .animation(isOn ? Motion.calm(Motion.roll, reduceMotion) : Motion.fade, value: isOn)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A bar going along its track while something is worked out.
struct LookingBar: View {
    @State private var place = 0.08
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PlaceBar(place: place, share: 0.24)
            .task {
                guard !reduceMotion else {
                    place = 0.5
                    return
                }
                var isRight = true
                while !Task.isCancelled {
                    withAnimation(.easeInOut(duration: 1.1)) { place = isRight ? 0.92 : 0.08 }
                    isRight.toggle()
                    try? await Task.sleep(for: .seconds(1.15))
                }
            }
    }
}

// MARK: - Under a finger

/// A row under a finger: it goes down a little, and the ground under it is lighter from edge to edge.
struct RowPress: ButtonStyle {
    var feedback: Feedback.Moment? = .press
    var prepare: (() -> Void)?
    /// How far past the row that reaches.
    var bleed: CGFloat = Measure.margin
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .scaleEffect(pressed && !reduceMotion ? 0.985 : 1)
            .background {
                Palette.pressed
                    .padding(.horizontal, -bleed)
                    .opacity(pressed ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .animation(pressed ? Motion.press : Motion.settle, value: pressed)
            .onChange(of: pressed) { _, pressed in
                guard pressed else { return }
                if let feedback { Feedback.play(feedback) }
                prepare?()
            }
    }
}

// MARK: - A maker's sign

/// A maker's mark on the wall. A make with no mark is the model's name.
struct MakerSign: View {
    let make: String
    let model: String
    /// As `BrandMark` takes it.
    var size: CGFloat

    var body: some View {
        Group {
            if Brand.mark(for: make) != nil {
                BrandMark(make: make, size: size)
            } else {
                Text(model)
                    .font(.system(size: size * 0.48, weight: .semibold))
                    .tracking(-size * 0.008)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
        }
        .accessibilityHidden(true)
    }
}
