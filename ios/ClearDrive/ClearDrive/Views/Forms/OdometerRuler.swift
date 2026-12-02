//
//  OdometerRuler.swift
//  ClearDrive
//
//  A mileage, large, over the hundreds it stands among: drag them and the number goes along, or tap
//  the number and type. The hundreds never say anything the number does not.
//

import SwiftUI

/// Where a run of distances is and where a finger takes it. Whole units, never below nothing.
nonisolated struct OdometerTravel: Equatable, Sendable {
    /// Points for each mile or kilometer.
    static let spacing = 0.8
    static let most = 999_999.0

    static func value(from start: Double, dragged: Double, spacing: Double = spacing) -> Double {
        min(max((start - dragged / spacing).rounded(), 0), most)
    }

    /// The hundreds on either side of a value, a hundred apart.
    static func marks(around value: Double, width: Double, spacing: Double = spacing) -> [Double] {
        let reach = width / 2 / spacing
        let first = ((value - reach) / 100).rounded(.down) * 100, last = ((value + reach) / 100).rounded(.up) * 100
        guard last >= first else { return [] }
        return stride(from: first, through: last, by: 100).filter { $0 >= 0 && $0 <= most }
    }
}

/// The hundreds going by under the number, brightest in the middle, with a mark where it stands.
private struct RulerStrip: View, Animatable {
    var value: Double
    let isKnown: Bool

    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let spacing = OdometerTravel.spacing, middle = size.width / 2
            for mark in OdometerTravel.marks(around: value, width: size.width) {
                let x = middle + (mark - value) * spacing, away = abs(x - middle) / middle
                let shown = max(0, 1 - pow(away, 1.8)) * (isKnown ? 1 : 0.5)
                context.draw(Text(Figures.whole(mark)).font(.system(size: 15, weight: .medium)).monospacedDigit().foregroundStyle(Palette.subtext.opacity(shown)),
                             at: CGPoint(x: x, y: 34))
            }
        }
        .overlay(alignment: .top) {
            Capsule().fill(isKnown ? Palette.zoneOK : Palette.tick).frame(width: 22, height: 3)
        }
        .frame(height: 54)
    }
}

/// The number, large, and the hundreds under it.
struct OdometerField: View {
    let title: String
    @Binding var field: MileageField
    let units: UnitConverter
    var message: String?
    var onEnd: () -> Void = {}

    @FocusState private var isFocused: Bool
    @State private var dragStart: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.readingWidth) private var readingWidth

    private var typed: Double? { field.miles == nil ? nil : FieldText.number(field.text) }

    var body: some View {
        VStack(spacing: 0) {
            Prose(title, .label).foregroundStyle(Palette.subtext).multilineTextAlignment(.center).accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                let font = Font.system(size: min(64 * size, readingWidth * 0.19), weight: .semibold)
                ZStack {
                    TextField("", text: $field.text, prompt: Text("0").foregroundStyle(Palette.subtext))
                        .focused($isFocused)
                        .keyboardType(.numberPad)
                        .tint(Palette.accent)
                        .multilineTextAlignment(.center)
                        .fixedSize()
                        .foregroundStyle(isPlain ? Color.clear : Palette.ink)
                        .spokenField("\(title) in \(units.shortDistanceUnit() == "km" ? "kilometers" : "miles")", value: field.text, empty: "Not set",
                                     hint: message ?? "A whole number, as the dashboard shows it")
                        .accessibilityIdentifier("mileage.field")
                    if isPlain, let typed {
                        Text(Figures.whole(typed))
                            .contentTransition(.numericText(value: typed))
                            .lineLimit(1)
                            .fixedSize()
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .font(font)
                .tracking(-1.6)
                .foregroundStyle(Palette.ink)
                .monospacedDigit()
                Prose(units.shortDistanceUnit(), .label).foregroundStyle(Palette.subtext).accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
            .onTapGesture { isFocused = true }
            RulerStrip(value: typed ?? 0, isKnown: typed != nil)
                .animation(dragStart != nil || reduceMotion ? nil : Motion.roll, value: typed)
                .padding(.top, 10)
                .contentShape(.rect)
                .gesture(drag)
                .accessibilityHidden(true)
            if let message { FieldMessage(message).multilineTextAlignment(.center).padding(.top, 8) }
        }
        .frame(maxWidth: .infinity)
        .onChange(of: isFocused) { _, focused in if !focused { onEnd() } }
    }

    /// Not being typed, so it can be set with its commas.
    private var isPlain: Bool { !isFocused && typed != nil }

    private var size: CGFloat { typeSize.isAccessibilitySize ? 1.25 : 1 }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { change in
                let start = dragStart ?? typed ?? 0
                if dragStart == nil {
                    dragStart = start
                    isFocused = false
                    Feedback.prepare()
                }
                set(OdometerTravel.value(from: start, dragged: change.translation.width))
            }
            .onEnded { change in
                let start = dragStart ?? 0
                dragStart = nil
                let end = OdometerTravel.value(from: start, dragged: change.predictedEndTranslation.width)
                withAnimation(reduceMotion ? nil : Motion.roll) { set(end) }
            }
    }

    private func set(_ value: Double) {
        guard value != typed else { return }
        if Int(value / 10) != Int((typed ?? 0) / 10) { Feedback.play(.detent) }
        field.text = String(Int(value))
    }
}
