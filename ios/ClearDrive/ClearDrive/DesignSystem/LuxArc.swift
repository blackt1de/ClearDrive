//
//  LuxArc.swift
//  ClearDrive
//
//  The scale: one quiet track with fine ticks, solid in the verdict's color where the verdict is, and
//  a tapered needle with a soft shadow. One drawing, as sharp at any size. It stands exactly where the
//  ticks always stood.
//

import SwiftUI

struct LuxArc: View {
    let look: ScaleLook
    let unit: CGFloat
    @Environment(\.displayScale) private var displayScale

    /// All of it is above here, in units.
    static let height: CGFloat = 178

    var body: some View {
        Rectangle()
            .fill(.white)
            .frame(width: ScaleMeasure.width * unit, height: Self.height * unit)
            .colorEffect(shader)
            .frame(width: ScaleMeasure.width * unit, height: ScaleMeasure.height * unit, alignment: .top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var shader: Shader {
        let end = 212 + 116 * look.filled
        return ShaderLibrary.luxArc(
            .float4(ScaleMeasure.center.x * unit, ScaleMeasure.center.y * unit, ScaleMeasure.radius, unit),
            .float4(look.drawn, look.joined, 1 / max(unit * displayScale, 0.1), look.needle),
            .float4(look.needleShown * min(1, look.drawn * 2), look.ok, look.caution, look.stop),
            .float4(210, look.filled > 0.001 ? end : 205, look.filled > 0.001 ? look.fillShown : 0, look.fillInk),
            .float4(212 + 116 * look.band, look.bandWidth * 58, look.bandShown, 0),
            .color(Palette.zoneOK), .color(Palette.zoneCaution), .color(Palette.zoneStop), .color(Palette.ink))
    }
}

/// The same track laid straight: how far a value goes along it, and its limits.
struct StraightTrack: View {
    /// 0 to 1. Nil when there is nothing to show.
    var value: Double?
    var color: Color = Palette.zoneOK
    var limits: [Double] = []
    var divisions = 40
    var longEvery = 5

    static let thickness: CGFloat = 10
    static let height: CGFloat = 20

    var body: some View {
        Canvas { context, size in
            let top = (size.height - Self.thickness) / 2
            let rect = CGRect(x: 0, y: top, width: size.width, height: Self.thickness)
            let shape = Path(roundedRect: rect, cornerRadius: Self.thickness / 2)
            context.fill(shape, with: .color(Palette.track))
            let end = (value ?? 0) * size.width
            if value != nil {
                context.drawLayer { layer in
                    layer.clip(to: shape)
                    layer.fill(Path(CGRect(x: 0, y: top, width: max(end, 2), height: Self.thickness)), with: .color(color))
                }
            }
            // Fine ticks, cut into it, clear of its round ends.
            let inset = Self.thickness / 2
            for index in 0...divisions {
                let x = inset + (size.width - inset * 2) * CGFloat(index) / CGFloat(divisions)
                let isLong = index % longEvery == 0
                let tick = CGRect(x: x - 0.4, y: top + 1.5, width: 0.8, height: isLong ? 6 : 3.6)
                context.fill(Path(tick), with: .color(value != nil && x < end ? .black.opacity(isLong ? 0.5 : 0.35) : .white.opacity(isLong ? 0.42 : 0.24)))
            }
            for limit in limits {
                context.fill(Path(roundedRect: CGRect(x: limit * (size.width - 2), y: 0, width: 2, height: size.height), cornerRadius: 1), with: .color(Palette.ink))
            }
        }
        .frame(height: Self.height)
        .accessibilityHidden(true)
    }
}
