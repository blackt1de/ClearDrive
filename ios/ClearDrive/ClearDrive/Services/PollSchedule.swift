//
//  PollSchedule.swift
//  ClearDrive
//
//  Which reading to ask for next. Each has a pace; the one furthest past its pace goes first,
//  so on a slow adapter everything slows together and nothing is starved.
//

import Foundation

nonisolated struct PollSchedule {
    enum Pace: String, Codable { case fast, steady, slow }

    static let pinned = 0.18
    /// A reading the car stopped answering is tried this often.
    static let unanswered = 20.0

    private struct Item { var pace: Pace; var last: Double?; var misses = 0; var order: Int }
    private var items: [String: Item] = [:]
    /// First reads since a charted reading last had its turn.
    private var firsts = 0
    var pins: [String] = []
    /// On screen now.
    var visible: Set<String> = []
    var isLowPower = false

    init(_ readings: [(pid: String, pace: Pace)] = []) {
        for (order, reading) in readings.enumerated() { items[reading.pid] = Item(pace: reading.pace, order: order) }
    }

    func interval(_ pid: String) -> Double {
        guard let item = items[pid] else { return .infinity }
        if item.misses >= 3 { return Self.unanswered }
        var base: Double
        if pins.contains(pid) { base = Self.pinned } else {
            switch item.pace {
            case .fast: base = 1
            case .steady: base = 2
            case .slow: base = 5
            }
            if !visible.contains(pid) { base *= 3 }
        }
        if isLowPower { base = max(base * 2.5, 0.8) }
        return base
    }

    /// The next reading, or how long to wait. Never-read ones come first, in order, with a
    /// charted one after every third so the chart is not left standing.
    func next(at now: Double) -> (pid: String?, wait: Double) {
        var best: (pid: String, score: Double, order: Int)?
        var wait = 1.0
        if firsts >= 3 {
            let due = pins.compactMap { pid -> (pid: String, score: Double)? in
                guard let item = items[pid], let last = item.last else { return nil }
                return (pid, (now - last) / interval(pid))
            }.max { $0.score < $1.score }
            if let due, due.score >= 1 { return (due.pid, 0) }
        }
        for (pid, item) in items {
            let pace = interval(pid)
            guard let last = item.last else {
                let score = 1e6 + (pins.contains(pid) ? 2e6 : 0) + (visible.contains(pid) ? 1e6 : 0)
                if best.map({ score > $0.score || (score == $0.score && item.order < $0.order) }) ?? true { best = (pid, score, item.order) }
                continue
            }
            let score = (now - last) / pace
            if score < 1 { wait = min(wait, pace - (now - last)); continue }
            if best.map({ score > $0.score || (score == $0.score && item.order < $0.order) }) ?? true { best = (pid, score, item.order) }
        }
        return (best?.pid, best == nil ? max(wait, 0.01) : 0)
    }

    mutating func asked(_ pid: String, at now: Double, answered: Bool) {
        firsts = pins.contains(pid) ? 0 : items[pid]?.last == nil ? firsts + 1 : firsts
        items[pid]?.last = now
        if answered { items[pid]?.misses = 0 } else { items[pid]?.misses += 1 }
    }

    func misses(_ pid: String) -> Int { items[pid]?.misses ?? 0 }
}
