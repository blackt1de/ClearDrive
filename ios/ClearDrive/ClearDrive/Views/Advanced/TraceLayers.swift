//
//  TraceLayers.swift
//  ClearDrive
//
//  The lines on the live page. Every small trace in the list is one path in one layer, and the
//  large chart is another, both moved by one display link. The link runs only while readings
//  arrive and the page is in front.
//

import SwiftUI
import UIKit

/// Colors as the dark look has them, whatever the system appearance.
enum TraceInk {
    private static func fixed(_ name: String) -> UIColor {
        UIColor(named: name)?.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)) ?? .white
    }
    static let line = fixed("AccentColor")
    static let ink = fixed("Ink")
    static let tick = fixed("Tick")
    static let quiet = fixed("Subtext").withAlphaComponent(0.55)
}

/// One display link for the page. It stops itself when there is nothing to follow.
@MainActor
final class TraceClock {
    private struct Weak { weak var view: (any TraceFollower)? }
    private var followers: [Weak] = []
    private var link: CADisplayLink?
    var isCalm = false { didSet { if isCalm != oldValue { setRate() } } }
    /// Set by the page: readings are arriving.
    var isRunning = false { didSet { if isRunning != oldValue { update() } } }

    #if DEBUG
    /// Time the main thread spent drawing, frame by frame.
    private(set) var frames = 0
    private(set) var total = 0.0
    private(set) var worst = 0.0
    private(set) var rebuilt = 0
    func resetMeasure() { frames = 0; total = 0; worst = 0; rebuilt = 0 }
    var measured: String {
        String(format: "trace frames %d, rebuilt %d, draw avg %.3f ms, draw worst %.3f ms", frames, rebuilt,
               frames == 0 ? 0 : total / Double(frames) * 1000, worst * 1000)
    }
    #endif

    nonisolated deinit {}

    func add(_ view: any TraceFollower) {
        followers.removeAll { $0.view == nil }
        if !followers.contains(where: { $0.view === view }) { followers.append(Weak(view: view)) }
        view.follow()
    }

    /// Draws once, for a change while nothing runs.
    func draw() { if link == nil { followers.forEach { $0.view?.follow() } } }

    private func update() {
        if isRunning, link == nil {
            let link = CADisplayLink(target: Proxy(self), selector: #selector(Proxy.tick))
            link.add(to: .main, forMode: .common)
            self.link = link
            setRate()
        } else if !isRunning {
            link?.invalidate()
            link = nil
            followers.forEach { $0.view?.follow() }
        }
    }

    private func setRate() {
        link?.preferredFrameRateRange = isCalm ? CAFrameRateRange(minimum: 2, maximum: 15, preferred: 10)
            : CAFrameRateRange(minimum: 30, maximum: 120, preferred: 60)
    }

    fileprivate func tick() {
        #if DEBUG
        let began = CACurrentMediaTime()
        #endif
        var changed = false
        for follower in followers { changed = (follower.view?.follow() ?? false) || changed }
        #if DEBUG
        let spent = CACurrentMediaTime() - began
        frames += 1; total += spent; worst = max(worst, spent)
        if changed { rebuilt += 1 }
        #endif
    }

    /// A display link keeps its target; this lets the clock go.
    private final class Proxy: NSObject {
        weak var clock: TraceClock?
        init(_ clock: TraceClock) { self.clock = clock }
        @objc func tick(_ link: CADisplayLink) {
            MainActor.assumeIsolated {
                if let clock { clock.tick() } else { link.invalidate() }
            }
        }
    }
}

@MainActor
protocol TraceFollower: AnyObject {
    /// True when something was drawn again.
    @discardableResult func follow() -> Bool
}

/// A trace's own vertical scale. It eases to new limits so the line never jumps.
struct TraceRange {
    private(set) var low = 0.0
    private(set) var high = 1.0
    private var isSet = false

    /// True while it is still moving.
    mutating func ease(to target: ClosedRange<Double>, least: Double, instantly: Bool) -> Bool {
        var lo = target.lowerBound, hi = target.upperBound
        if hi - lo < least { let mid = (lo + hi) / 2; lo = mid - least / 2; hi = mid + least / 2 }
        guard isSet, !instantly else { low = lo; high = hi; isSet = true; return true }
        let span = max(hi - lo, high - low, 1e-9)
        if abs(lo - low) < span * 0.002, abs(hi - high) < span * 0.002 { return false }
        low += (lo - low) * 0.14
        high += (hi - high) * 0.14
        return true
    }

    func y(_ value: Double, in rect: CGRect) -> CGFloat {
        rect.maxY - CGFloat((value - low) / max(high - low, 1e-9)) * rect.height
    }
}

extension LiveCatalog.Definition {
    /// The least height of a scale, so a steady reading is a flat line and not noise.
    var leastSpan: Double { 8 * pow(10, -Double(places)) }
}

// MARK: - The small traces

/// Where each row's trace goes, told by the rows.
@MainActor
final class TraceSlots {
    var frames: [String: CGRect] = [:]
    nonisolated deinit {}
}

final class SparkBoard: UIView, TraceFollower {
    static let window = 30.0
    private let fresh = CAShapeLayer()
    private let quiet = CAShapeLayer()
    private var ranges: [String: TraceRange] = [:]
    private var drawn = 0
    weak var session: AdvancedSession?
    var slots = TraceSlots()
    var isCalm = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        for (layer, color) in [(fresh, TraceInk.line.withAlphaComponent(0.85)), (quiet, TraceInk.quiet)] {
            layer.fillColor = nil
            layer.strokeColor = color.cgColor
            layer.lineWidth = 1.4
            layer.lineJoin = .round
            layer.lineCap = .round
            layer.actions = ["path": NSNull()]
            self.layer.addSublayer(layer)
        }
    }

    required init?(coder: NSCoder) { nil }

    @discardableResult
    func follow() -> Bool {
        guard let session, window != nil else { return false }
        let now = session.now
        var hash = Hasher()
        let end = (now * 60).rounded(.down) / 60
        let lines = CGMutablePath(), old = CGMutablePath()
        // A frame in which no visible line would move by a third of a point is left alone.
        let streaming = session.isStreaming
        hash.combine(streaming ? Int(now * 12) : -1)
        for (pid, frame) in slots.frames {
            guard let reading = session.reading(pid) else { continue }
            hash.combine(reading.trace.version)
            hash.combine(reading.freshness == .fresh)
            hash.combine(frame.minY.rounded())
        }
        let key = hash.finalize()
        var moving = false
        if key == drawn, !isEasing { return false }
        drawn = key
        for (pid, frame) in slots.frames {
            guard let reading = session.reading(pid), let last = reading.trace.last else { continue }
            let lag = min(max(reading.trace.interval * 1.05, 0.15), 2.5)
            let to = streaming ? end - lag : last.time
            let from = to - Self.window
            let rect = frame.insetBy(dx: 1, dy: 2)
            let runs = reading.trace.runs(from: from, to: to, columns: Int(rect.width / 2))
            guard let limits = reading.trace.extremes(from: from, to: to) else { continue }
            var range = ranges[pid] ?? TraceRange()
            if range.ease(to: limits, least: reading.definition.leastSpan, instantly: isCalm || !streaming) { moving = true }
            ranges[pid] = range
            let path = reading.freshness == .fresh ? lines : old
            for run in runs {
                let points = run.map { CGPoint(x: rect.minX + CGFloat(($0.time - from) / Self.window) * rect.width, y: range.y($0.value, in: rect)) }
                path.addClipped(points, left: rect.minX)
            }
        }
        isEasing = moving
        fresh.path = lines
        quiet.path = old
        return true
    }

    private var isEasing = false
}

extension CGMutablePath {
    /// Joins points, cutting the first one off at the left edge.
    func addClipped(_ points: [CGPoint], left: CGFloat) {
        var previous: CGPoint?
        var isOpen = false
        for point in points {
            if point.x < left { previous = point; continue }
            if !isOpen {
                if let previous {
                    let t = (left - previous.x) / max(point.x - previous.x, 0.001)
                    move(to: CGPoint(x: left, y: previous.y + (point.y - previous.y) * t))
                    addLine(to: point)
                } else {
                    move(to: point)
                    if points.count == 1 { addLine(to: CGPoint(x: point.x + 0.5, y: point.y)) }
                }
                isOpen = true
            } else {
                addLine(to: point)
            }
        }
    }
}

struct SparkBoardView: UIViewRepresentable {
    let session: AdvancedSession
    let slots: TraceSlots
    let clock: TraceClock
    let isCalm: Bool

    func makeUIView(context: Context) -> SparkBoard {
        let view = SparkBoard()
        view.session = session
        view.slots = slots
        clock.add(view)
        return view
    }

    func updateUIView(_ view: SparkBoard, context: Context) {
        view.isCalm = isCalm
        view.follow()
    }
}

// MARK: - The large chart

/// What the chart shows, apart from the readings themselves.
@Observable
final class ChartState {
    enum Window: Double, CaseIterable, Identifiable {
        case short = 30, medium = 120, long = 600
        var id: Double { rawValue }
        var title: String { self == .short ? "30 s" : self == .medium ? "2 min" : "10 min" }
        var spoken: String { self == .short ? "30 seconds" : self == .medium ? "2 minutes" : "10 minutes" }
    }

    var window: Window = .short
    /// The right edge, held still.
    var held: Double?
    /// The moment under the finger, 0 at the left edge and 1 at the right.
    var cursor: Double?
    /// Told by the chart as it draws, a few times a second.
    var limits: [String: ClosedRange<Double>] = [:]

    nonisolated deinit {}
}

final class ChartBoard: UIView, TraceFollower {
    private let lines = CAShapeLayer()
    private let old = CAShapeLayer()
    private let dots = CAShapeLayer()
    private let ruler = CAShapeLayer()
    private let needle = CAShapeLayer()
    private var ranges: [String: TraceRange] = [:]
    private var key = 0
    private var isEasing = false
    private var told = 0.0
    private var window30 = ChartState.Window.short

    weak var session: AdvancedSession?
    var state: ChartState?
    var isCalm = false
    var laneGap: CGFloat = 0
    /// Room for each lane's words, above its line.
    var laneHead: CGFloat = 0
    static let rulerHeight: CGFloat = 14

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = false
        for layer in [ruler, old, lines, needle, dots] {
            layer.fillColor = nil
            layer.lineJoin = .round
            layer.lineCap = .round
            layer.actions = ["path": NSNull(), "opacity": NSNull()]
            self.layer.addSublayer(layer)
        }
        lines.strokeColor = TraceInk.line.cgColor
        lines.lineWidth = 1.8
        old.strokeColor = TraceInk.quiet.cgColor
        old.lineWidth = 1.8
        dots.fillColor = TraceInk.ink.cgColor
        ruler.strokeColor = TraceInk.tick.cgColor
        ruler.lineWidth = 1
        ruler.lineCap = .butt
        needle.strokeColor = TraceInk.ink.cgColor
        needle.lineWidth = 1.5
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        let path = CGMutablePath()
        let count = 40
        for index in 0...count {
            let x = (bounds.width - 1) * CGFloat(index) / CGFloat(count) + 0.5
            path.move(to: CGPoint(x: x, y: bounds.maxY - Self.rulerHeight + 4))
            path.addLine(to: CGPoint(x: x, y: bounds.maxY - Self.rulerHeight + (index % 5 == 0 ? 12 : 8)))
        }
        ruler.path = path
        key = 0
        follow()
    }

    /// The window's right edge now: held, or a step behind the newest sample so the line runs on
    /// smoothly between one and the next.
    static func end(_ session: AdvancedSession, _ state: ChartState) -> Double {
        if let held = state.held { return held }
        let pinned = session.pinned
        let newest = pinned.compactMap { $0.trace.last?.time }.max() ?? session.now
        guard session.isStreaming else { return newest }
        let lag = min(max((pinned.map(\.trace.interval).max() ?? 0.2) * 1.05, 0.15), 2.5)
        return max(session.now - lag, 0)
    }

    static func time(_ session: AdvancedSession, _ state: ChartState, at cursor: Double) -> Double {
        end(session, state) - (1 - cursor) * state.window.rawValue
    }

    @discardableResult
    func follow() -> Bool {
        guard let session, let state, bounds.width > 20, window != nil else { return false }
        let pinned = session.pinned
        let end = Self.end(session, state)
        let span = state.window.rawValue
        let start = end - span
        var hash = Hasher()
        // Moves by a sixth of a point or more, or not at all.
        hash.combine(Int(end / span * bounds.width * 6))
        hash.combine(span)
        hash.combine(state.cursor)
        for reading in pinned { hash.combine(reading.id); hash.combine(reading.trace.version); hash.combine(reading.freshness == .fresh) }
        let new = hash.finalize()
        if new == key, !isEasing { return false }
        key = new
        let changedWindow = window30 != state.window
        window30 = state.window

        let live = CGMutablePath(), stale = CGMutablePath(), dots = CGMutablePath()
        var moving = false
        let area = bounds.height - Self.rulerHeight
        let lane = area / CGFloat(max(pinned.count, 1))
        for (index, reading) in pinned.enumerated() {
            let top = CGFloat(index) * lane + laneHead
            let rect = CGRect(x: 0, y: top + 6, width: bounds.width - 4, height: max(lane - laneHead - 12, 8))
            let runs = reading.trace.runs(from: start, to: end, columns: Int(rect.width))
            guard let limits = reading.trace.extremes(from: start, to: end) else { continue }
            var range = ranges[reading.id] ?? TraceRange()
            if range.ease(to: limits, least: reading.definition.leastSpan, instantly: isCalm || changedWindow) { moving = true }
            ranges[reading.id] = range
            let path = reading.freshness == .fresh || state.held != nil ? live : stale
            var tip: CGPoint?
            for run in runs {
                let points = run.map { CGPoint(x: rect.minX + CGFloat(($0.time - start) / span) * rect.width, y: range.y($0.value, in: rect)) }
                path.addClipped(points, left: 0)
                if let last = points.last { tip = last }
            }
            if let cursor = state.cursor {
                let at = start + cursor * span
                if let value = reading.trace.value(at: at) {
                    dots.addDot(CGPoint(x: rect.minX + CGFloat(cursor) * rect.width, y: range.y(value, in: rect)))
                }
            } else if let tip, tip.x >= 0 {
                dots.addDot(tip)
            }
        }
        isEasing = moving
        lines.path = live
        old.path = stale
        self.dots.path = dots
        if let cursor = state.cursor {
            let path = CGMutablePath(), x = CGFloat(cursor) * (bounds.width - 4)
            path.move(to: CGPoint(x: x, y: pinned.count > 1 ? 0 : 2))
            path.addLine(to: CGPoint(x: x, y: bounds.maxY - 2))
            needle.path = path
        } else {
            needle.path = nil
        }
        tell(pinned, start, end, state)
        return true
    }

    /// The window's lowest and highest, four times a second at most.
    private func tell(_ pinned: [LiveReading], _ start: Double, _ end: Double, _ state: ChartState) {
        let now = CACurrentMediaTime()
        guard now - told > 0.25 || state.limits.count != pinned.count || state.cursor != nil else { return }
        told = now
        var limits: [String: ClosedRange<Double>] = [:]
        for reading in pinned { limits[reading.id] = reading.trace.lowHigh(from: start, to: end) }
        guard limits != state.limits else { return }
        // Not while SwiftUI is laying this view out.
        Task { @MainActor in state.limits = limits }
    }
}

private extension CGMutablePath {
    func addDot(_ center: CGPoint) { addEllipse(in: CGRect(x: center.x - 3.2, y: center.y - 3.2, width: 6.4, height: 6.4)) }
}

struct ChartBoardView: UIViewRepresentable {
    let session: AdvancedSession
    let state: ChartState
    let clock: TraceClock
    let laneHead: CGFloat
    let isCalm: Bool
    /// The moment under the finger, then nil when it lifts.
    let onScrub: (Double?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ChartBoard {
        let view = ChartBoard()
        view.session = session
        view.state = state
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.move))
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.move))
        press.minimumPressDuration = 0.18
        for gesture in [pan, press] {
            gesture.delegate = context.coordinator
            view.addGestureRecognizer(gesture)
        }
        clock.add(view)
        return view
    }

    func updateUIView(_ view: ChartBoard, context: Context) {
        context.coordinator.onScrub = onScrub
        view.isCalm = isCalm
        if view.laneHead != laneHead { view.laneHead = laneHead; view.setNeedsLayout() }
        // Reads what it depends on, so a change here draws even when nothing is arriving.
        _ = (state.window, state.held, state.cursor, session.pins)
        view.follow()
    }

    /// A sideways drag on the chart belongs to the chart; up and down still scrolls the page.
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onScrub: (Double?) -> Void = { _ in }

        @objc func move(_ gesture: UIGestureRecognizer) {
            guard let view = gesture.view, view.bounds.width > 4 else { return }
            switch gesture.state {
            case .began, .changed: onScrub(min(max(gesture.location(in: view).x / (view.bounds.width - 4), 0), 1))
            case .ended, .cancelled, .failed: onScrub(nil)
            default: break
            }
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer, let view = pan.view else { return true }
            let speed = pan.velocity(in: view)
            return abs(speed.x) > abs(speed.y)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other.view === gesture.view
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            gesture is UIPanGestureRecognizer && other.view is UIScrollView && other is UIPanGestureRecognizer
        }
    }
}
