//
//  ReadinessChecklistView.swift
//  ClearDrive
//
//  Which of the car's own emissions checks had finished at its last scan that asked. Not ready,
//  not reported, not readable and not asked are four different things and say so. It is not a
//  forecast of any test.
//

import SwiftUI

/// What is known about one car's readiness.
struct ReadinessChecklist {
    enum Answer: Equatable {
        /// No scan of this car kept what the adapter sent.
        case noScan
        /// The scan did not ask.
        case notAsked
        case notReported
        case notReadable
        case read(Readiness)
    }

    let answer: Answer
    let date: Date?
    let isSynthetic: Bool

    /// The newest scan whose traffic was kept. A real one when there is any.
    static func newest(_ scans: [ScanResult], catalog: LiveCatalog?, load: (UUID) -> StoredTraffic?) -> ReadinessChecklist {
        let ordered = scans.sorted { $0.timestamp > $1.timestamp }
        for scan in ordered.filter({ !$0.isTestData }) + ordered.filter(\.isTestData) {
            guard let kept = load(scan.id), let catalog else { continue }
            let answer: Answer = switch CarReport(entries: kept.entries, catalog: catalog).readiness {
            case .notAsked: .notAsked
            case .notSupported: .notReported
            case .unreadable: .notReadable
            case .read(let readiness): .read(readiness)
            }
            return ReadinessChecklist(answer: answer, date: scan.timestamp, isSynthetic: scan.isTestData)
        }
        return ReadinessChecklist(answer: .noScan, date: nil, isSynthetic: false)
    }

    var title: String {
        switch answer {
        case .noScan: "Nothing recorded yet"
        case .notAsked: "Not read"
        case .notReported: "Not reported"
        case .notReadable: "Not readable"
        case .read(let now) where now.monitors.isEmpty: "None listed"
        case .read(let now): "\(now.ready) of \(now.monitors.count) ready"
        }
    }

    var detail: String {
        switch answer {
        case .noScan: "Scan this car with the adapter and the checks it reports are listed here."
        case .notAsked: "That scan did not ask which checks had finished."
        case .notReported: "This car does not report which of its checks have finished."
        case .notReadable: "The reply could not be read. That is not the same as not ready."
        case .read(let now) where now.monitors.isEmpty: "The car answered and lists no checks."
        case .read: "Ready means the check has finished since codes were last cleared. It does not mean it passed, or that the car would pass an emissions test."
        }
    }
}

struct ReadinessChecklistView: View {
    let carID: UUID
    var traffic: AdvancedStore = .shared
    @EnvironmentObject private var store: VehicleStore
    @State private var list: ReadinessChecklist?

    var body: some View {
        let car = store.garage.first { $0.id == carID }
        FormPage("Emissions readiness") {
            if let car {
                CarLine(car.vehicle.displayName)
                FormCar(car: car)
                    .padding(.horizontal, -Measure.margin)
                    .padding(.top, 4)
            }
            if let list {
                VStack(alignment: .leading, spacing: 4) {
                    Prose(list.title, .verdict).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                    if let date = list.date { Prose("At the scan of \(date.formatted(date: .abbreviated, time: .shortened))", .label).foregroundStyle(Palette.subtext) }
                    if list.isSynthetic { Prose("Test data, not a real scan", .label).foregroundStyle(Palette.zoneCaution) }
                    Prose(list.detail).foregroundStyle(Palette.subtext).padding(.top, 2)
                }
                .accessibilityElement(children: .combine)
                .padding(.top, 8)
                if let share = list.share { ReadyBar(share: share).padding(.top, 16) }
                if case .read(let now) = list.answer { rows(now) }
            }
        }
        .wideSheet()
        .graphite()
        .task(id: store.scanHistory.first?.id) {
            let scans = car.map { store.scans(of: $0) } ?? []
            list = ReadinessChecklist.newest(scans, catalog: .shared, load: traffic.load)
        }
    }

    @ViewBuilder private func rows(_ now: Readiness) -> some View {
        let waiting = now.monitors.filter { !$0.isReady }, ready = now.monitors.filter(\.isReady)
        if !waiting.isEmpty { group("Not ready", waiting, isReady: false) }
        if !ready.isEmpty { group("Ready", ready, isReady: true) }
        if let lamp = now.lamp {
            GroupLabel("Dashboard")
            Rules {
                FormRow("Warning light") { FormValue(lamp ? "On" : "Off", color: Palette.subtext) }.accessibilityElement(children: .combine)
            }
        }
    }

    /// The word says it; the mark only agrees.
    @ViewBuilder private func group(_ title: String, _ monitors: [Readiness.Monitor], isReady: Bool) -> some View {
        GroupLabel("\(title), \(monitors.count)")
        Rules {
            ForEach(monitors) { monitor in
                FormRow(monitor.name) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        FormValue(isReady ? "Ready" : "Not ready", color: isReady ? Palette.zoneOK : Palette.ink)
                        ZoneTick(rating: isReady ? .safe : nil)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

extension ReadinessChecklist {
    /// How much of what the car listed is ready. Nil where it listed nothing.
    var share: Double? {
        guard case .read(let now) = answer, !now.monitors.isEmpty else { return nil }
        return Double(now.ready) / Double(now.monitors.count)
    }
}

/// Lit as far as the checks are ready. It is a count, not a forecast.
private struct ReadyBar: View {
    let share: Double
    @State private var shown = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        LitBar(share: shown)
            .task(id: share) { withAnimation(Motion.calm(Motion.roll.delay(0.15), reduceMotion)) { shown = share } }
    }
}
