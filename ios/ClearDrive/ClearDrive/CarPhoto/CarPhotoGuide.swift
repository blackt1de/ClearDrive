//
//  CarPhotoGuide.swift
//  ClearDrive
//
//  The marks over the viewfinder: corners for the whole car, a ground line, and where the two
//  nearest wheels go. Marks only, placed for a front three-quarter view with the nose to the left.
//

import SwiftUI

struct CarPhotoGuide: View {
    /// Width to height of the viewfinder, and of the part of the picture that is used.
    static let aspect: CGFloat = 4 / 3

    /// All in shares of the viewfinder, from the top left.
    enum Place {
        static let frame = CGRect(x: 0.06, y: 0.15, width: 0.88, height: 0.61)
        /// The near front wheel sits lowest. The rear wheel is farther away, so it stands higher.
        static let frontWheel = CGPoint(x: 0.34, y: 0.72)
        static let rearWheel = CGPoint(x: 0.8, y: 0.685)
    }

    private static let tick: CGFloat = 14
    /// Room for a label at its largest. Labels stop growing so they stay inside the viewfinder.
    private static let labelGap: CGFloat = 14

    var body: some View {
        GeometryReader { area in
            let size = area.size
            let front = point(Place.frontWheel, in: size)
            let rear = point(Place.rearWheel, in: size)
            ZStack {
                // What is under each mark is darkened, so it is seen on snow and on asphalt.
                marks(in: size)
                    .stroke(CarPhotoColors.panelInk, style: .init(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .shadow(color: .black.opacity(0.55), radius: 1.5)
                    .shadow(color: .black.opacity(0.35), radius: 6)
                label("Front wheel").position(x: front.x, y: front.y + Self.tick + Self.labelGap)
                label("Rear wheel").position(x: rear.x, y: front.y + Self.tick + Self.labelGap)
                label("Nose", symbol: "arrow.left")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, size.width * Place.frame.minX)
                    .padding(.top, max(0, size.height * Place.frame.minY - Self.labelGap * 2 - 4))
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Framing guide. Corner marks for the whole car, with its nose to the left, a ground line, and marks for the front and rear wheels.")
    }

    private func label(_ text: String, symbol: String? = nil) -> some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol) }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .foregroundStyle(CarPhotoColors.panelInk)
        .shadow(color: Palette.shadow.opacity(0.8), radius: 3)
        .fixedSize()
    }

    private func marks(in size: CGSize) -> Path {
        let frame = CGRect(x: Place.frame.minX * size.width, y: Place.frame.minY * size.height,
                           width: Place.frame.width * size.width, height: Place.frame.height * size.height)
        let arm = min(size.width, size.height) * 0.09
        return Path { path in
            for (corner, dx, dy) in [
                (CGPoint(x: frame.minX, y: frame.minY), 1.0, 1.0), (CGPoint(x: frame.maxX, y: frame.minY), -1.0, 1.0),
                (CGPoint(x: frame.minX, y: frame.maxY), 1.0, -1.0), (CGPoint(x: frame.maxX, y: frame.maxY), -1.0, -1.0)
            ] {
                let round = min(14, arm * 0.5)
                path.move(to: CGPoint(x: corner.x + arm * dx, y: corner.y))
                path.addLine(to: CGPoint(x: corner.x + round * dx, y: corner.y))
                path.addQuadCurve(to: CGPoint(x: corner.x, y: corner.y + round * dy), control: corner)
                path.addLine(to: CGPoint(x: corner.x, y: corner.y + arm * dy))
            }
            let front = point(Place.frontWheel, in: size), rear = point(Place.rearWheel, in: size)
            // The ground line runs on past both wheels, at the same slope.
            let slope = (rear.y - front.y) / (rear.x - front.x)
            let start = frame.minX + arm * 1.6, end = frame.maxX - arm * 0.4
            path.move(to: CGPoint(x: start, y: front.y + (start - front.x) * slope))
            path.addLine(to: CGPoint(x: end, y: front.y + (end - front.x) * slope))
            for wheel in [front, rear] {
                path.move(to: wheel)
                path.addLine(to: CGPoint(x: wheel.x, y: front.y + Self.tick))
            }
        }
    }

    private func point(_ share: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: share.x * size.width, y: share.y * size.height)
    }
}
