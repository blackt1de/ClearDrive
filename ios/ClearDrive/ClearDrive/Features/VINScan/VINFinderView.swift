//
//  VINFinderView.swift
//  ClearDrive
//
//  The viewfinder: the camera from edge to edge, dark outside one long opening the shape of a
//  VIN. While it looks, a bar goes along under it.
//

import SwiftUI

#if DEBUG
extension EnvironmentValues {
    /// A picture in place of the camera's, for a simulator. Fixtures only.
    @Entry var vinStandIn: UIImage?
}
#endif

nonisolated enum VINFinderMeasure {
    static let height: CGFloat = 322
    static let opening = CGSize(width: 0.9, height: 76)
    static let openingMiddle: CGFloat = 0.58

    static func opening(in size: CGSize) -> CGRect {
        let width = min(size.width * opening.width, 420)
        return CGRect(x: (size.width - width) / 2, y: size.height * openingMiddle - opening.height / 2, width: width, height: opening.height)
    }
}

struct VINFinderView<Picture: View>: View {
    /// The camera is giving a picture.
    let isLive: Bool
    let isLooking: Bool
    let isFound: Bool
    let isDoubtful: Bool
    @ViewBuilder let picture: Picture
    @State private var sweep = 0.0
    @State private var sweepShown = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let hole = VINFinderMeasure.opening(in: proxy.size)
            ZStack(alignment: .topLeading) {
                Group { if isLive { picture } else { lamp } }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                Shade(hole: hole)
                    .fill(Palette.surface.opacity(isLive ? 0.72 : 0), style: FillStyle(eoFill: true))
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isFound ? (isDoubtful ? Palette.zoneCaution : Palette.zoneOK) : .white.opacity(isLive ? 0.34 : 0.16), lineWidth: isFound ? 2.5 : 1)
                    .frame(width: hole.width, height: hole.height)
                    .scaleEffect(isFound && !reduceMotion ? 0.985 : 1)
                    .offset(x: hole.minX, y: hole.minY)
                PlaceBar(place: sweep, share: 0.24)
                    .frame(width: hole.width - 24)
                    .opacity(isFound ? 0 : sweepShown)
                    .offset(x: hole.minX + 12, y: hole.maxY + 10)
            }
        }
        .frame(height: VINFinderMeasure.height)
        .clipped()
        .animation(reduceMotion ? Motion.fade : Motion.settle, value: isFound)
        .animation(Motion.fade, value: isDoubtful)
        .task(id: isLooking) { await look() }
    }

    /// With no camera there is the light the car stands in everywhere else.
    private var lamp: some View {
        RadialGradient(stops: (0...8).map { step in
            let at = Double(step) / 8
            return .init(color: .white.opacity(0.12 * pow(1 - at, 1.6)), location: at)
        }, center: UnitPoint(x: 0.5, y: VINFinderMeasure.openingMiddle), startRadius: 0, endRadius: 240)
    }

    private func look() async {
        guard isLooking else {
            withAnimation(Motion.fade) { sweepShown = 0 }
            return
        }
        sweep = reduceMotion ? 0.5 : 0.04
        withAnimation(Motion.fade) { sweepShown = 1 }
        var isRight = true
        while !reduceMotion, !Task.isCancelled {
            withAnimation(.easeInOut(duration: 1.25)) { sweep = isRight ? 0.96 : 0.04 }
            isRight.toggle()
            try? await Task.sleep(for: .seconds(1.3))
        }
    }

    nonisolated private struct Shade: Shape {
        let hole: CGRect
        func path(in rect: CGRect) -> Path {
            Path {
                $0.addRect(rect)
                $0.addRoundedRect(in: hole, cornerSize: CGSize(width: 14, height: 14), style: .continuous)
            }
        }
    }

}
