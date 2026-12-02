//
//  HitchMeter.swift
//  ClearDrive
//
//  DEBUG only. `-resultsHitches YES` counts frames the main thread was late for, with a
//  display link. Pressing the corner mark reports them and starts again. In a simulator the
//  numbers are the simulator's.
//

#if DEBUG
import SwiftUI

@Observable
final class HitchMeter: NSObject {
    private(set) var report = "none"

    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var last: CFTimeInterval = 0
    @ObservationIgnored private var frames = 0
    @ObservationIgnored private var late = 0
    @ObservationIgnored private var lost = 0.0
    @ObservationIgnored private var worst = 0.0
    @ObservationIgnored private var time = 0.0
    /// When each late frame came, in seconds since the last mark, and how long it took.
    @ObservationIgnored private var lates: [String] = []

    func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        defer { last = link.timestamp }
        guard last > 0 else { return }
        let gap = link.timestamp - last, due = link.targetTimestamp - link.timestamp
        frames += 1
        time += gap
        worst = max(worst, gap)
        if gap > due * 1.5 {
            late += 1
            lost += gap - due
            if lates.count < 24 { lates.append(String(format: "%.2f:%.0f", time, gap * 1000)) }
        }
    }

    func mark() {
        report = String(format: "frames %d, seconds %.2f, late %d, lost %.1f ms, worst %.1f ms, ratio %.2f ms/s, at ",
                        frames, time, late, lost * 1000, worst * 1000, time > 0 ? lost * 1000 / time : 0) + lates.joined(separator: " ")
        lates = []
        frames = 0; late = 0; lost = 0; worst = 0; time = 0; last = 0
    }
}

/// `-hitchLog name` writes what the meter counted between two moments to Documents.
struct HitchLog: ViewModifier {
    let from: Double, length: Double
    @State private var meter = HitchMeter()

    func body(content: Content) -> some View {
        content.task {
            guard let name = UserDefaults.standard.string(forKey: "hitchLog") else { return }
            try? await Task.sleep(for: .seconds(from))
            meter.start()
            try? await Task.sleep(for: .seconds(length))
            meter.mark()
            try? "\(meter.report)\n".write(to: URL.documentsDirectory.appending(path: name), atomically: true, encoding: .utf8)
        }
    }
}

struct HitchMark: View {
    @State private var meter = HitchMeter()

    var body: some View {
        Button { meter.mark() } label: { Color.black.opacity(0.01).frame(width: 44, height: 44) }
            .accessibilityIdentifier("hitch.mark")
            .accessibilityLabel(meter.report)
            .onAppear { meter.start() }
    }
}
#endif
