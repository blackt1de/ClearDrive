//
//  YearScale.swift
//  ClearDrive
//
//  The year, January on the left and December on the right. A month with something written down is
//  lit, and this one's letter is. It shows when, never how much.
//

import SwiftUI

nonisolated enum YearPlace {
    static let start = 212.0, end = 328.0

    /// The angle of a share of the year.
    static func angle(_ share: Double) -> Double { start + (end - start) * min(max(share, 0), 1) }

    /// How much of its year a day has behind it.
    static func share(of date: Date, calendar: Calendar = .current) -> Double {
        guard let year = calendar.dateInterval(of: .year, for: date), year.duration > 0 else { return 0 }
        return date.timeIntervalSince(year.start) / year.duration
    }

    /// Every tick: five to a month, the first of each long.
    static let ticks: [(angle: Double, month: Int, isFirst: Bool)] = (0..<60).map { (index: Int) -> (angle: Double, month: Int, isFirst: Bool) in
        let share = (Double(index) + 0.5) / 60
        return (angle(share), index / 5 + 1, index % 5 == 0)
    }
}

struct YearStrip: View {
    /// The months of this year that have an entry, from 1.
    let months: Set<Int>
    var today = Date()
    var calendar = Calendar.current

    @State private var lit = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let now = calendar.component(.month, from: today)
        HStack(spacing: 5) {
            ForEach(1...12, id: \.self) { month in
                let isLit = months.contains(month)
                VStack(spacing: 7) {
                    Capsule()
                        .fill(Palette.trackLine)
                        .overlay { if isLit { Capsule().fill(Palette.zoneOK).opacity(lit ? 1 : 0) } }
                        .frame(height: 4)
                        .animation(reduceMotion ? nil : Motion.fade.delay(0.035 * Double(month)), value: lit)
                    Text(calendar.veryShortMonthSymbols[month - 1])
                        .font(.system(.caption, weight: month == now ? .semibold : .regular))
                        .foregroundStyle(month == now ? Palette.ink : Palette.subtext)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
        .onAppear { lit = true }
        .animation(reduceMotion ? nil : Motion.fade, value: months)
    }
}
