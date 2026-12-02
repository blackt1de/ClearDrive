//
//  TraceBuffer.swift
//  ClearDrive
//
//  One reading's samples over the last ten minutes, oldest dropped first.
//

import CoreGraphics
import Foundation

nonisolated final class TraceBuffer {
    struct Sample: Equatable { let time: Double; let value: Double }

    let capacity: Int
    let span: Double
    private var times: [Double] = []
    private var values: [Double] = []
    /// Nothing was missed between this sample and the one before it.
    private var joins: [Bool] = []
    private var head = 0
    private var count = 0
    /// Changes with every sample, so a drawing knows there is something new.
    private(set) var version = 0
    private(set) var low: Double?
    private(set) var high: Double?
    /// Typical time between samples.
    private(set) var interval = 0.5

    init(capacity: Int = 4096, span: Double = 620) {
        self.capacity = capacity
        self.span = span
    }

    var isEmpty: Bool { count == 0 }
    var samples: [Sample] { (0..<count).map { self[$0] } }
    var last: Sample? { count == 0 ? nil : self[count - 1] }

    /// How often this reading's turn comes, told as it changes.
    var pace = 0.0
    /// Two samples further apart than this are not joined: nothing was measured between them.
    var gap: Double { max(3, interval * 4, pace * 2.5) }

    private func slot(_ index: Int) -> Int { (head + index) % max(times.count, 1) }
    subscript(_ index: Int) -> Sample { let s = slot(index); return Sample(time: times[s], value: values[s]) }

    func append(_ value: Double, at time: Double) {
        guard value.isFinite else { return }
        if let last, time <= last.time { return }
        var isJoined = false
        if let last {
            let step = time - last.time
            // Decided now, so what counts as missed does not change later.
            isJoined = step <= gap
            if isJoined { interval += (step - interval) * 0.2 }
        }
        if times.count < capacity {
            times.append(time); values.append(value); joins.append(isJoined); count += 1
        } else if count < capacity {
            let s = (head + count) % capacity
            times[s] = time; values[s] = value; joins[s] = isJoined; count += 1
        } else {
            times[head] = time; values[head] = value; joins[head] = isJoined
            head = (head + 1) % capacity
        }
        while count > 1, self[0].time < time - span {
            // Only a full ring moves its head; until then the old samples are skipped when drawn.
            guard times.count == capacity else { break }
            head = (head + 1) % capacity
            count -= 1
        }
        low = min(low ?? value, value)
        high = max(high ?? value, value)
        version += 1
    }

    /// First index at or after `time`.
    func index(from time: Double) -> Int {
        var lo = 0, hi = count
        while lo < hi {
            let mid = (lo + hi) / 2
            if self[mid].time < time { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// The value at a moment, straight between two samples. Nil where nothing was measured.
    func value(at time: Double) -> Double? {
        let next = index(from: time)
        if next < count, self[next].time == time { return self[next].value }
        guard next > 0 else { return nil }
        let before = self[next - 1]
        guard next < count else { return time - before.time <= gap ? before.value : nil }
        let after = self[next]
        guard joins[slot(next)] else { return nil }
        return before.value + (after.value - before.value) * (time - before.time) / (after.time - before.time)
    }

    /// Lowest and highest measured between two moments, nothing outside them.
    func lowHigh(from start: Double, to end: Double) -> ClosedRange<Double>? {
        var lo = Double.infinity, hi = -Double.infinity
        var i = index(from: start)
        while i < count, self[i].time <= end { lo = min(lo, self[i].value); hi = max(hi, self[i].value); i += 1 }
        return lo <= hi ? lo...hi : nil
    }

    func extremes(from start: Double, to end: Double) -> ClosedRange<Double>? {
        var lo = Double.infinity, hi = -Double.infinity
        var i = max(index(from: start) - 1, 0)
        while i < count, self[i].time <= end { lo = min(lo, self[i].value); hi = max(hi, self[i].value); i += 1 }
        return lo <= hi ? lo...hi : nil
    }

    /// Runs of points to join, at most two a column, so ten minutes draws as fast as thirty
    /// seconds. Each column keeps its lowest and highest sample; a spike is never lost.
    func runs(from start: Double, to end: Double, columns: Int) -> [[Sample]] {
        guard count > 0, end > start, columns > 0 else { return [] }
        var out: [[Sample]] = [], run: [Sample] = []
        let width = (end - start) / Double(columns)
        var column = Int.min
        var lowest = Sample(time: 0, value: 0), highest = lowest
        var isOpen = false
        func flush() {
            guard isOpen else { return }
            if lowest.time == highest.time { run.append(lowest) }
            else if lowest.time < highest.time { run += [lowest, highest] } else { run += [highest, lowest] }
            isOpen = false
        }
        var i = max(index(from: start) - 1, 0)
        var previous: Double?
        while i < count {
            let sample = self[i]
            if sample.time > end { break }
            if previous != nil, !joins[slot(i)] {
                flush()
                if !run.isEmpty { out.append(run) }
                run = []
                column = .min
            }
            // Whole columns of time, so a column's points do not change as the window slides.
            let here = Int((sample.time / width).rounded(.down))
            if here != column { flush(); column = here; lowest = sample; highest = sample; isOpen = true }
            else {
                if sample.value < lowest.value { lowest = sample }
                if sample.value >= highest.value { highest = sample }
            }
            previous = sample.time
            i += 1
        }
        flush()
        // The line's end, partway to the next sample.
        if let last = run.last, i < count, let value = value(at: end), end > last.time {
            run.append(Sample(time: end, value: value))
        }
        if !run.isEmpty { out.append(run) }
        return out
    }
}
