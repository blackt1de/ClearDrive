//
//  GarageMark.swift
//  ClearDrive
//
//  The garage in the capsule: a roof and a sectional door, drawn in the weight and size of the
//  symbols beside it. Filled when it is the tab in front, as they are.
//

import SwiftUI

struct GarageMark: View {
    var isFilled = false
    /// How wide the symbols beside it are set, in points of type.
    var size: CGFloat = 20

    var body: some View {
        let line = size * 0.086
        ZStack {
            GarageLines().stroke(style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
                .opacity(isFilled ? 0 : 1)
            GarageSolid(line: line).fill()
                .opacity(isFilled ? 1 : 0)
        }
        .frame(width: size * 1.16, height: size * 0.97)
        .accessibilityHidden(true)
    }
}

nonisolated private enum GarageShape {
    /// The building, from the left eave round the roof to the ground.
    static func building(_ rect: CGRect) -> Path {
        let eave = rect.minY + rect.height * 0.36, wall = rect.width * 0.075
        return Path { path in
            path.move(to: CGPoint(x: rect.minX + wall, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + wall, y: eave))
            path.addQuadCurve(to: CGPoint(x: rect.minX + wall * 1.7, y: eave - rect.height * 0.085), control: CGPoint(x: rect.minX + wall, y: eave - rect.height * 0.055))
            path.addLine(to: CGPoint(x: rect.midX - rect.width * 0.045, y: rect.minY + rect.height * 0.018))
            path.addQuadCurve(to: CGPoint(x: rect.midX + rect.width * 0.045, y: rect.minY + rect.height * 0.018), control: CGPoint(x: rect.midX, y: rect.minY - rect.height * 0.018))
            path.addLine(to: CGPoint(x: rect.maxX - wall * 1.7, y: eave - rect.height * 0.085))
            path.addQuadCurve(to: CGPoint(x: rect.maxX - wall, y: eave), control: CGPoint(x: rect.maxX - wall, y: eave - rect.height * 0.055))
            path.addLine(to: CGPoint(x: rect.maxX - wall, y: rect.maxY))
        }
    }

    static func door(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX + rect.width * 0.225, y: rect.minY + rect.height * 0.49, width: rect.width * 0.55, height: rect.height * 0.51)
    }

    /// The door's frame, open at the ground, and the lines between its sections.
    static func doorLines(_ rect: CGRect) -> Path {
        let door = door(rect)
        return Path { path in
            path.move(to: CGPoint(x: door.minX, y: door.maxY))
            path.addLine(to: CGPoint(x: door.minX, y: door.minY))
            path.addLine(to: CGPoint(x: door.maxX, y: door.minY))
            path.addLine(to: CGPoint(x: door.maxX, y: door.maxY))
            for part in 1...2 {
                let y = door.minY + door.height * CGFloat(part) / 3
                path.move(to: CGPoint(x: door.minX, y: y))
                path.addLine(to: CGPoint(x: door.maxX, y: y))
            }
        }
    }
}

nonisolated private struct GarageLines: Shape {
    func path(in rect: CGRect) -> Path {
        var path = GarageShape.building(rect)
        path.addPath(GarageShape.doorLines(rect))
        return path
    }
}

nonisolated private struct GarageSolid: Shape {
    let line: CGFloat

    func path(in rect: CGRect) -> Path {
        var building = GarageShape.building(rect)
        building.closeSubpath()
        // As the outline, with its own weight around it.
        let solid = building.union(building.strokedPath(StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)))
        return solid.subtracting(GarageShape.doorLines(rect).strokedPath(StrokeStyle(lineWidth: line, lineCap: .butt, lineJoin: .miter)))
    }
}
