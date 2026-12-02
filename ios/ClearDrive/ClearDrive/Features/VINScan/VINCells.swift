//
//  VINCells.swift
//  ClearDrive
//
//  The 17 characters, each over its own line, in the groups a VIN is built of. A character settles
//  onto its line and lights it. One that cannot be right stands up, in caution.
//

import SwiftUI

/// Where each of the 17 stands.
nonisolated struct VINCellPlace: Equatable, Sendable {
    /// 3, 5, 1 and 8: maker, car, check digit, the one car.
    static let groups = [3, 5, 1, 8]
    static let starts: Set<Int> = [0, 3, 8, 9]

    let width: CGFloat
    /// Two lines at the largest sizes, broken where a group ends.
    let isSplit: Bool

    var gap: CGFloat { isSplit ? 10 : 9 }
    private var firstLine: Int { isSplit ? 9 : VINRules.length }
    var cell: CGFloat { (width - gap * CGFloat(isSplit ? 2 : 3)) / CGFloat(firstLine) }
    var line: CGFloat { cell * (isSplit ? 2.1 : 2.15) }
    var height: CGFloat { line * (isSplit ? 2 : 1) }
    var font: CGFloat { cell * (isSplit ? 1.05 : 1.12) }

    func center(_ index: Int) -> CGPoint {
        let row = index < firstLine ? 0 : 1
        let first = row == 0 ? 0 : firstLine
        var gaps = 0
        for start in [3, 8, 9] where index >= start && start > first { gaps += 1 }
        return CGPoint(x: cell * (CGFloat(index - first) + 0.5) + gap * CGFloat(gaps), y: line * CGFloat(row) + line * 0.42)
    }

    /// The character under a finger.
    func index(at point: CGPoint) -> Int {
        (0..<VINRules.length).min {
            let a = center($0), b = center($1)
            return hypot(a.x - point.x, a.y - point.y) < hypot(b.x - point.x, b.y - point.y)
        } ?? 0
    }
}

struct VINCells: View {
    let text: String
    let status: VINRules.Status
    /// Where the next character goes, while typing.
    var caret: Int?
    /// Characters arriving all at once come one after another.
    var settlesAll = false

    @Environment(\.readingWidth) private var readingWidth
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func place(width: CGFloat, typeSize: DynamicTypeSize) -> VINCellPlace {
        VINCellPlace(width: width, isSplit: typeSize.isAccessibilitySize)
    }

    /// The characters to look at again.
    static func doubtful(_ status: VINRules.Status) -> Set<Int> {
        switch status {
        case .badCharacters(let issues): Set(issues.map(\.index))
        case .checkDigitMismatch(_, _, let alternatives): alternatives.isEmpty ? [8] : Set(alternatives.map(\.index))
        default: []
        }
    }

    var body: some View {
        let place = Self.place(width: readingWidth, typeSize: typeSize)
        let characters = Array(text.prefix(VINRules.length)), doubtful = Self.doubtful(status)
        ZStack(alignment: .topLeading) {
            ForEach(0..<VINRules.length, id: \.self) { index in
                let character = index < characters.count ? characters[index] : nil
                Cell(character: character, isDoubtful: doubtful.contains(index), isCaret: caret == index,
                     isFirst: VINCellPlace.starts.contains(index), isDone: status.isAccepted, place: place,
                     delay: settlesAll ? 0.045 * Double(index) : 0)
                    .position(place.center(index))
            }
        }
        .frame(width: place.width, height: place.height, alignment: .topLeading)
        .contentShape(.rect)
    }

    private struct Cell: View {
        let character: Character?
        let isDoubtful: Bool
        let isCaret: Bool
        let isFirst: Bool
        let isDone: Bool
        let place: VINCellPlace
        let delay: Double
        @State private var shown: Character?
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            VStack(spacing: place.cell * 0.22) {
                ZStack {
                    if let shown {
                        Text(String(shown))
                            .font(.system(size: place.font, weight: .semibold))
                            .monospacedDigit()
                            .minimumScaleFactor(0.6)
                            .lineLimit(1)
                            .foregroundStyle(isDoubtful ? Palette.zoneCaution : Palette.ink)
                            .id(shown)
                            .transition(reduceMotion ? .opacity : .asymmetric(
                                insertion: .opacity.combined(with: .offset(y: -place.cell * 0.9)).combined(with: .scale(scale: 1.25)),
                                removal: .opacity.animation(Motion.leave)))
                    }
                }
                .frame(width: place.cell, height: place.cell * 1.25)
                .offset(y: isDoubtful ? -place.cell * 0.16 : 0)
                Capsule()
                    .fill(isDoubtful ? Palette.zoneCaution : isCaret ? Palette.ink : shown != nil ? Palette.zoneOK : Palette.tick)
                    .frame(width: place.cell * (isCaret ? 0.86 : 0.74), height: isCaret || isDoubtful ? 3 : 2)
                    .frame(height: place.cell * 0.62, alignment: .top)
                    .opacity(shown != nil && !isDoubtful && !isDone ? 0.7 : 1)
            }
            .animation(reduceMotion ? Motion.fade : Motion.settle, value: isDoubtful)
            .animation(Motion.press, value: isCaret)
            .animation(Motion.fade, value: isDone)
            .onChange(of: character, initial: true) { old, new in
                let isFirstLook = shown == nil && new != nil
                withAnimation(reduceMotion ? Motion.fade : Motion.settle.delay(isFirstLook ? delay : 0)) { shown = new }
            }
        }
    }
}
