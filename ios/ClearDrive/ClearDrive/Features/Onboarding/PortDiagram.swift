//
//  PortDiagram.swift
//  ClearDrive
//
//  Where the port usually is, from the driver's seat: a dash in the app's graphite under the same
//  light as the wall. It is a general picture of a driver's side, not of any car, and says
//  "usually". The instrument behind the
//  wheel is the scale itself, which travels into it.
//

import SwiftUI

/// Where things stand, for a stage as wide and high as the scale's.
nonisolated enum PortMeasure {
    static let wheel = (center: CGPoint(x: 201, y: 152), outer: CGFloat(88), inner: CGFloat(75))
    /// The scale as the car's instrument: its center, and how small it is.
    static let dial = (hub: CGPoint(x: 201, y: 140), scale: CGFloat(0.25))
    static let dashTop: CGFloat = 92
    static let dashBottom: CGFloat = 200
    static let port = CGRect(x: 66, y: 208, width: 52, height: 21)
    static let label = CGPoint(x: 92, y: 257)
}

struct PortDiagram: View, Animatable {
    /// 0 before it is drawn, 1 when it is all there.
    var drawn: Double
    let unit: CGFloat

    nonisolated var animatableData: Double {
        get { drawn }
        set { drawn = newValue }
    }

    var body: some View {
        let room = Double(Motion.ramp(CGFloat(drawn), 0.2, 0.7)), wheel = Double(Motion.ramp(CGFloat(drawn), 0.35, 0.85))
        let port = Double(Motion.ramp(CGFloat(drawn), 0.72, 1))
        ZStack {
            footwell.opacity(room)
            dash.opacity(room)
            steering
                .scaleEffect(0.94 + 0.06 * wheel, anchor: UnitPoint(x: 0.5, y: PortMeasure.wheel.center.y / ScaleMeasure.height))
                .opacity(wheel)
            socket(port)
        }
        .frame(width: ScaleMeasure.width * unit, height: ScaleMeasure.height * unit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Diagram from the driver's seat. The port is usually under the dash, near the steering wheel.")
        .accessibilityAddTraits(.isImage)
    }

    private func gray(_ white: Double) -> Color { Color(red: white * 0.97, green: white, blue: white * 0.99) }

    // MARK: The dash

    /// The dash from the seat, lit from above. It goes on past both sides and into the dark.
    private var dash: some View {
        ZStack {
            DashFace(unit: unit)
                .fill(LinearGradient(colors: [gray(0.27), gray(0.185), gray(0.125)], startPoint: UnitPoint(x: 0.5, y: 0.15), endPoint: UnitPoint(x: 0.5, y: 0.7)))
            // The lit edge along the top of it.
            DashTop(unit: unit)
                .stroke(LinearGradient(colors: [.white.opacity(0.05), .white.opacity(0.42), .white.opacity(0.05)], startPoint: .leading, endPoint: .trailing),
                        style: StrokeStyle(lineWidth: 1.4 * unit, lineCap: .round))
            // The instrument's own shade, where the scale goes.
            Binnacle(unit: unit)
                .fill(LinearGradient(colors: [gray(0.04), gray(0.085)], startPoint: UnitPoint(x: 0.5, y: 0.15), endPoint: UnitPoint(x: 0.5, y: 0.5)))
            // A seam across it.
            Seam(unit: unit).stroke(.black.opacity(0.45), lineWidth: 1.6 * unit)
            Seam(unit: unit).stroke(.white.opacity(0.07), lineWidth: 1).offset(y: 1.4 * unit)
        }
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.16), .init(color: .black, location: 0.84), .init(color: .clear, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
                .padding(.horizontal, -40 * unit)
        }
    }

    /// Under it: dark, with a little light where the port is, and the pedals.
    private var footwell: some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(0.62), .black.opacity(0.3), .clear], startPoint: .top, endPoint: .bottom)
                .frame(width: 430 * unit, height: 104 * unit)
                .position(x: 201 * unit, y: 246 * unit)
            RadialGradient(colors: [.white.opacity(0.17), .white.opacity(0)], center: .center, startRadius: 0, endRadius: 74 * unit)
                .frame(width: 148 * unit, height: 148 * unit)
                .scaleEffect(x: 1.25, y: 0.72)
                .position(x: PortMeasure.port.midX * unit, y: (PortMeasure.port.midY + 10) * unit)
            pedal(CGRect(x: 226, y: 244, width: 42, height: 24))
            pedal(CGRect(x: 292, y: 232, width: 21, height: 40))
        }
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18), .init(color: .black, location: 0.82), .init(color: .clear, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
                .padding(.horizontal, -40 * unit)
        }
    }

    private func pedal(_ place: CGRect) -> some View {
        RoundedRectangle(cornerRadius: 5 * unit, style: .continuous)
            .fill(LinearGradient(colors: [gray(0.22), gray(0.11)], startPoint: .top, endPoint: .bottom))
            .overlay {
                VStack(spacing: 3.4 * unit) {
                    ForEach(0..<Int(place.height / 8), id: \.self) { _ in Capsule().fill(.black.opacity(0.42)).frame(height: 1.8 * unit) }
                }
                .padding(.horizontal, 4 * unit)
            }
            .frame(width: place.width * unit, height: place.height * unit)
            .position(x: place.midX * unit, y: place.midY * unit)
    }

    // MARK: The wheel

    private var steering: some View {
        let middle = CGPoint(x: PortMeasure.wheel.center.x * unit, y: PortMeasure.wheel.center.y * unit)
        let rim = (PortMeasure.wheel.outer - PortMeasure.wheel.inner) * unit
        let ring = (PortMeasure.wheel.outer + PortMeasure.wheel.inner) * unit
        return ZStack {
            Spokes(unit: unit)
                .fill(LinearGradient(colors: [gray(0.24), gray(0.1)], startPoint: UnitPoint(x: 0.5, y: 0.5), endPoint: UnitPoint(x: 0.5, y: 0.82)))
            Spokes(unit: unit).stroke(.white.opacity(0.1), lineWidth: 1)
            ZStack {
                Circle().stroke(LinearGradient(colors: [gray(0.36), gray(0.2), gray(0.14)], startPoint: .top, endPoint: .bottom), lineWidth: rim)
                // Light along the top of the rim.
                Circle().trim(from: 0.56, to: 0.94)
                    .stroke(AngularGradient(colors: [.white.opacity(0), .white.opacity(0.5), .white.opacity(0)], center: .center,
                                            startAngle: .degrees(201), endAngle: .degrees(339)),
                            style: StrokeStyle(lineWidth: 1.6 * unit, lineCap: .round))
                    .padding(-rim * 0.22)
                Circle().stroke(.black.opacity(0.5), lineWidth: 1).padding(rim / 2)
            }
            .frame(width: ring, height: ring)
            .position(middle)
        }
    }

    // MARK: The port

    private func socket(_ port: Double) -> some View {
        ZStack {
            // The panel it is set in.
            RoundedRectangle(cornerRadius: 7 * unit, style: .continuous)
                .fill(gray(0.05))
                .overlay { RoundedRectangle(cornerRadius: 7 * unit, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 1) }
                .frame(width: (PortMeasure.port.width + 18) * unit, height: (PortMeasure.port.height + 16) * unit)
            PortMouth()
                .fill(Palette.accent)
                .frame(width: PortMeasure.port.width * unit, height: PortMeasure.port.height * unit)
                .overlay { PortPins().fill(Palette.page) }
        }
        .scaleEffect(0.8 + 0.2 * port)
        .opacity(port)
        .position(x: PortMeasure.port.midX * unit, y: PortMeasure.port.midY * unit)
        .overlay {
            Text("Usually here")
                .font(.system(.footnote, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .fixedSize()
                .opacity(port)
                .frame(width: PortMeasure.label.x * 2 * unit - 2 * 24 * unit, alignment: unit < 0.7 ? .leading : .center)
                .position(x: PortMeasure.label.x * unit, y: PortMeasure.label.y * unit)
        }
    }
}

/// The dash's upper edge, rising into the hood over the instrument.
nonisolated private func dashTop(_ path: inout Path, _ unit: CGFloat) {
    func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * unit, y: y * unit) }
    path.move(to: at(-40, 118))
    path.addQuadCurve(to: at(106, 88), control: at(40, 94))
    path.addCurve(to: at(296, 88), control1: at(126, 34), control2: at(276, 34))
    path.addQuadCurve(to: at(442, 118), control: at(362, 94))
}

nonisolated private struct DashTop: Shape {
    let unit: CGFloat
    func path(in rect: CGRect) -> Path { Path { dashTop(&$0, unit) } }
}

nonisolated private struct DashFace: Shape {
    let unit: CGFloat

    func path(in rect: CGRect) -> Path {
        let bottom = PortMeasure.dashBottom
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * unit, y: y * unit) }
        return Path { path in
            dashTop(&path, unit)
            path.addLine(to: at(442, bottom - 12))
            path.addQuadCurve(to: at(278, bottom), control: at(362, bottom + 2))
            path.addQuadCurve(to: at(124, bottom), control: at(201, bottom + 6))
            path.addQuadCurve(to: at(-40, bottom - 12), control: at(40, bottom + 2))
            path.closeSubpath()
        }
    }
}

/// The dark behind the wheel, under the hood.
nonisolated private struct Binnacle: Shape {
    let unit: CGFloat

    func path(in rect: CGRect) -> Path {
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * unit, y: y * unit) }
        return Path { path in
            path.move(to: at(112, 146))
            path.addCurve(to: at(290, 146), control1: at(112, 40), control2: at(290, 40))
            path.closeSubpath()
        }
    }
}

/// Where the upper and lower parts of the dash meet.
nonisolated private struct Seam: Shape {
    let unit: CGFloat

    func path(in rect: CGRect) -> Path {
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * unit, y: y * unit) }
        return Path { path in
            path.move(to: at(-40, 152))
            path.addQuadCurve(to: at(442, 152), control: at(201, 146))
        }
    }
}

/// The wheel's hub and three arms, one solid.
nonisolated private struct Spokes: Shape {
    let unit: CGFloat

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: PortMeasure.wheel.center.x * unit, y: PortMeasure.wheel.center.y * unit)
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: c.x + x * unit, y: c.y + y * unit) }
        return Path { path in
            path.move(to: at(-76, 4))
            path.addQuadCurve(to: at(-26, 4), control: at(-48, 9))
            path.addQuadCurve(to: at(26, 4), control: at(0, -6))
            path.addQuadCurve(to: at(76, 4), control: at(48, 9))
            path.addLine(to: at(73, 24))
            path.addQuadCurve(to: at(24, 37), control: at(38, 24))
            path.addQuadCurve(to: at(14, 75), control: at(13, 48))
            path.addLine(to: at(-14, 75))
            path.addQuadCurve(to: at(-24, 37), control: at(-13, 48))
            path.addQuadCurve(to: at(-73, 24), control: at(-38, 24))
            path.closeSubpath()
        }
    }
}

/// The port's outline: wider at the top, with rounded corners.
nonisolated struct PortMouth: Shape {
    func path(in rect: CGRect) -> Path {
        let lean = rect.width * 0.09, r = rect.height * 0.24
        let a = CGPoint(x: rect.minX, y: rect.minY), b = CGPoint(x: rect.maxX, y: rect.minY)
        let c = CGPoint(x: rect.maxX - lean, y: rect.maxY), d = CGPoint(x: rect.minX + lean, y: rect.maxY)
        return Path { path in
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addArc(tangent1End: b, tangent2End: c, radius: r)
            path.addArc(tangent1End: c, tangent2End: d, radius: r)
            path.addArc(tangent1End: d, tangent2End: a, radius: r)
            path.addArc(tangent1End: a, tangent2End: b, radius: r)
            path.closeSubpath()
        }
    }
}

/// Two rows of eight.
nonisolated struct PortPins: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            for row in 0..<2 {
                let width = rect.width * (row == 0 ? 0.78 : 0.68)
                let pin = CGSize(width: width / 8 * 0.46, height: rect.height * 0.2)
                for column in 0..<8 {
                    let x = rect.midX - width / 2 + width / 8 * (CGFloat(column) + 0.5)
                    let y = rect.minY + rect.height * (row == 0 ? 0.32 : 0.68)
                    path.addRoundedRect(in: CGRect(x: x - pin.width / 2, y: y - pin.height / 2, width: pin.width, height: pin.height),
                                        cornerSize: CGSize(width: pin.width * 0.3, height: pin.width * 0.3))
                }
            }
        }
    }
}
