//
//  AdvancedSession.swift
//  ClearDrive
//
//  The Advanced pages' one conversation with the car. One command at a time, only what the
//  page in front needs, and nothing at all when the pages are closed, the app is in the
//  background or a scan is running.
//

import Foundation
import Observation
import QuartzCore

/// One live reading and its recent past.
@Observable
final class LiveReading: Identifiable {
    enum Freshness: Equatable {
        /// Asked for, not answered yet.
        case waiting
        case fresh
        /// Seconds since the car last gave it.
        case stale(Int)
        /// The car lists it and does not answer.
        case noAnswer
        /// Kept with a scan.
        case recorded
    }

    let definition: LiveCatalog.Definition
    @ObservationIgnored let trace = TraceBuffer()
    fileprivate(set) var value: LiveCatalog.Value?
    fileprivate(set) var freshness: Freshness = .waiting
    @ObservationIgnored fileprivate(set) var last: Double?

    var id: String { definition.pid }

    init(_ definition: LiveCatalog.Definition, value: LiveCatalog.Value? = nil, freshness: Freshness = .waiting) {
        self.definition = definition
        self.value = value
        self.freshness = freshness
    }

    nonisolated deinit {}

    func receive(_ value: LiveCatalog.Value, at now: Double) {
        if self.value != value { self.value = value }
        if freshness != .fresh { freshness = .fresh }
        last = now
        if case .number(let number) = value { trace.append(number, at: now) }
    }
}

@Observable
final class AdvancedSession {
    enum Page: Int, CaseIterable, Identifiable {
        case live, codes, tests, freeze, raw
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .live: "Live"
            case .codes: "Codes"
            case .tests: "Tests"
            case .freeze: "Freeze frame"
            case .raw: "Raw"
            }
        }
    }

    enum Source { case none, live, stored }

    enum Status: Equatable {
        case offline, preparing, ready, scanning, unsupported
        case lost(Date)
    }

    static let maxPins = 3
    /// Below this many readings a second the page says the car is slow.
    static let slowRate = 2.5

    // MARK: What it was given

    let link: (any AdvancedLink)?
    let scan: ScanResult?
    let kept: StoredTraffic?
    let catalog: LiveCatalog
    @ObservationIgnored private let clock: () -> Double
    @ObservationIgnored private let date: () -> Date

    // MARK: What the pages show

    /// What the connected car has said.
    private(set) var car = CarReport()
    private var carReadings: [LiveReading] = []
    /// What the scan kept.
    private(set) var storedReport = CarReport()
    private var storedReadings: [LiveReading] = []
    private(set) var source: Source = .none
    private(set) var status: Status = .offline
    /// Readings a second the car can keep up, from how long its answers take.
    private(set) var rate: Double?
    /// The page being read from the car right now.
    private(set) var busy: Page?
    /// Changes whenever something new is in the traffic log.
    private(set) var trafficVersion = 0
    var page: Page = .live { didSet { if page != oldValue { wake() } } }
    private(set) var pins: [String] = []

    // MARK: Told by the page

    var isInFront = true
    /// The app's own word that a scan is under way, before and after the adapter's.
    var isHostScanning = false
    /// The person chose which to look at.
    var chosen: Source? { didSet { settle() } }

    @ObservationIgnored private(set) var schedule = PollSchedule()
    @ObservationIgnored private var replies: [String: CarReport.Reply] = [:]
    @ObservationIgnored private var isIdentified = false
    @ObservationIgnored private var isLinkUp = false
    /// The adapter has been ready since these pages opened.
    private(set) var hasConnected = false
    @ObservationIgnored private var done: Set<Page> = []
    @ObservationIgnored private var took: (count: Int, average: Double) = (0, 0)
    @ObservationIgnored private var sleeping: Task<Void, Never>?

    /// The moment the session's clock reads zero.
    @ObservationIgnored private(set) var startedAt: Date

    init(link: (any AdvancedLink)?, scan: ScanResult? = nil, kept: StoredTraffic? = nil, catalog: LiveCatalog,
         clock: @escaping () -> Double = CACurrentMediaTime, date: @escaping () -> Date = Date.init) {
        self.link = link
        self.scan = scan
        self.kept = kept
        self.catalog = catalog
        self.clock = clock
        self.date = date
        startedAt = date().addingTimeInterval(-clock())
        readScan()
        follow()
    }

    nonisolated deinit {}

    var report: CarReport { source == .stored ? storedReport : car }
    var readings: [LiveReading] { source == .stored ? storedReadings : carReadings }
    /// The connected car answered with a VIN that is not the scan's.
    var isOtherCar: Bool { if let ours = car.vin, let theirs = scan?.vehicle.vin { ours.uppercased() != theirs.uppercased() } else { false } }

    var now: Double { clock() }
    func wall(_ time: Double) -> Date { startedAt.addingTimeInterval(time) }

    /// The live page is being fed right now.
    var isStreaming: Bool { source == .live && page == .live && status == .ready && isInFront && !readings.isEmpty }
    var isSlow: Bool { isStreaming && rate.map { $0 < Self.slowRate } ?? false }
    /// Both are there to choose from.
    var canChoose: Bool { scan != nil && hasConnected }
    var vin: String? { source == .stored ? scan?.vehicle.vin : car.vin }
    var shield: VINShield { VINShield(vin: vin) }
    var isSynthetic: Bool { source == .stored ? scan?.isSynthetic ?? false : link is any SyntheticLink }

    func reading(_ pid: String) -> LiveReading? { (source == .stored ? storedReadings : carReadings).first { $0.id == pid } }
    var pinned: [LiveReading] { pins.compactMap(reading) }

    // MARK: Pins

    enum PinChange { case added, removed, replaced, kept }

    @discardableResult
    func togglePin(_ pid: String) -> PinChange {
        defer { schedule.pins = pins }
        if let index = pins.firstIndex(of: pid) {
            // Something is always charted.
            guard pins.count > 1 else { return .kept }
            pins.remove(at: index)
            return .removed
        }
        if pins.count == Self.maxPins { pins.removeFirst(); pins.append(pid); return .replaced }
        pins.append(pid)
        return .added
    }

    /// Only this one.
    func pinOnly(_ pid: String) {
        pins = [pid]
        schedule.pins = pins
    }

    func setVisible(_ pid: String, _ isVisible: Bool) {
        if isVisible { schedule.visible.insert(pid) } else { schedule.visible.remove(pid) }
    }

    var isLowPower: Bool {
        get { schedule.isLowPower }
        set { schedule.isLowPower = newValue }
    }

    /// Read this page again. On the live page, ask the car again what it supports.
    func refresh(_ page: Page) {
        if page == .live { isIdentified = false } else { done.remove(page) }
        wake()
    }

    // MARK: Running

    /// Runs until cancelled, which is what leaving the pages does.
    func run() async {
        while !Task.isCancelled {
            let wait = await step()
            if wait > 0 {
                let task = Task { _ = try? await Task.sleep(for: .seconds(wait)) }
                sleeping = task
                await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
                sleeping = nil
            } else {
                await Task.yield()
            }
        }
        link?.isAdvancedReading = false
    }

    private func wake() { sleeping?.cancel() }

    /// Whether a command may be sent at this moment.
    var mayAsk: Bool {
        guard let link, link.isReady, isInFront, !link.isScanning, !isHostScanning, !Task.isCancelled else { return false }
        return chosen != .stored
    }

    /// Does one thing and says how long to wait before the next.
    func step() async -> Double {
        follow()
        guard mayAsk else {
            link?.isAdvancedReading = false
            age()
            return 0.25
        }
        link?.isAdvancedReading = true
        if !isIdentified {
            await identify()
            return 0
        }
        guard source == .live else {
            link?.isAdvancedReading = false
            return 0.5
        }
        if !done.contains(page), page != .live {
            let current = page
            busy = current
            let finished = await read(current)
            busy = nil
            if finished { done.insert(current) }
            rebuild()
            return finished ? 0 : 0.25
        }
        guard page == .live, !readings.isEmpty else { return 0.5 }
        age()
        let next = schedule.next(at: clock())
        guard let pid = next.pid else { return min(next.wait, 0.5) }
        return await poll(pid)
    }

    /// Keeps up with the connection and with scans.
    private func follow() {
        guard let link else { settle(); return }
        if link.isReady {
            if !isLinkUp { isLinkUp = true; hasConnected = true; isIdentified = false; done = []; rate = nil; took = (0, 0) }
            if link.isScanning || isHostScanning { set(.scanning) }
            else if !isIdentified { set(.preparing) }
            else { set(isUnsupported ? .unsupported : .ready) }
        } else {
            if isLinkUp { isLinkUp = false; rate = nil; set(.lost(date())) }
            else if !hasConnected { set(.offline) }
        }
        settle()
    }

    private var isUnsupported: Bool { car.supported.value?.isEmpty ?? true }

    private func set(_ new: Status) { if status != new { status = new } }

    /// Which of the two to show.
    private func settle() {
        let next: Source
        if let chosen, chosen == .live ? hasConnected : scan != nil { next = chosen }
        else if scan == nil { next = hasConnected ? .live : .none }
        else if !hasConnected { next = .stored }
        else if let theirs = scan?.vehicle.vin, let ours = car.vin { next = theirs.uppercased() == ours.uppercased() ? .live : .stored }
        else if let scan, date().timeIntervalSince(scan.timestamp) < 1800 { next = .live }
        else { next = .stored }
        if source != next { source = next }
    }

    // MARK: Asking

    private struct Stopped: Error {}

    /// Every command the pages send goes through here.
    private func ask(_ command: String, timeout: Double) async throws -> String? {
        guard mayAsk, PermittedRequest.allows(command), let link else { throw Stopped() }
        let reply = await link.advancedRequest(command, timeout: timeout)
        replies[command] = CarReport.Reply(text: reply, time: date())
        trafficVersion &+= 1
        // A reply that comes after its time is left to go by, so it is not taken for the next one.
        if reply == nil, mayAsk { try? await Task.sleep(for: .milliseconds(250)) }
        return reply
    }

    private func identify() async {
        do {
            replies = [:]
            _ = try await ask("ATDPN", timeout: 3)
            try await askBlocks(mode: 1, timeout: 6)
            if scan?.vehicle.vin != nil { _ = try await ask("0902", timeout: 5) }
        } catch { return }
        isIdentified = true
        rebuild()
        makeReadings()
        follow()
    }

    /// Asks which IDs a mode has, a block at a time while the car says there is another.
    private func askBlocks(mode: UInt8, timeout: Double) async throws {
        var known = Set<String>()
        for block in CarReport.blocks {
            if block != 0, !known.contains(String(format: "%02X", block)) { break }
            let reply = try await ask(CarReport.blockRequest(mode: mode, block: block), timeout: timeout)
            guard case .messages(let messages) = CarReport.ids(reply, mode: mode, block: block) else { break }
            known = CarReport.list(messages, mode: mode, block: block)
        }
    }

    /// False when it was stopped partway.
    private func read(_ page: Page) async -> Bool {
        do {
            switch page {
            case .live: break
            case .codes:
                // One retry, for a reply lost in transit.
                if try await ask("03", timeout: 10).flatMap({ DTCResponse.parse($0, mode: .stored) }) == nil {
                    _ = try await ask("03", timeout: 10)
                }
                rebuild()
                _ = try await ask("07", timeout: 10)
                _ = try await ask("0A", timeout: 10)
                rebuild()
                _ = try await ask("0101", timeout: 3)
                if car.supported.value?.contains("41") ?? false { _ = try await ask("0141", timeout: 3) }
            case .tests:
                guard car.isCAN == true else { break }
                try await askBlocks(mode: 6, timeout: 3)
                rebuild()
                for id in car.supportedIDs(mode: 6).value?.sorted() ?? [] { _ = try await ask("06" + id, timeout: 3) }
            case .freeze:
                _ = try await ask("020200", timeout: 3)
                rebuild()
                guard let frame = car.freeze.value, frame != nil else { break }
                try await askBlocks(mode: 2, timeout: 3)
                rebuild()
                for id in (car.supportedIDs(mode: 2).value ?? []).subtracting(["02"]).sorted() {
                    _ = try await ask("02\(id)00", timeout: 3)
                }
            case .raw:
                if replies["0902"] == nil { _ = try await ask("0902", timeout: 5) }
            }
            return true
        } catch {
            return false
        }
    }

    private func poll(_ pid: String) async -> Double {
        let command = "01" + pid
        guard PermittedRequest.allowsWhilePolling(command), car.supported.value?.contains(pid) ?? false else { return 0.5 }
        let began = clock()
        guard let reply = try? await ask(command, timeout: 1.5) else {
            if mayAsk { miss(pid) }
            return mayAsk ? 0 : 0.25
        }
        switch CarReport.liveData(reply, pid: pid) {
        case .messages(let all):
            guard let data = all.first, let value = catalog.decode(pid, data) else { miss(pid); return 0 }
            // Half the round trip is the best guess at when it was measured.
            let time = (began + clock()) / 2
            if let reading = reading(pid) {
                reading.trace.pace = turn(pid)
                reading.receive(value, at: time)
            }
            schedule.asked(pid, at: clock(), answered: true)
            measure(clock() - began)
            return 0
        case .notSupported:
            miss(pid)
            return 0
        case .unreadable:
            miss(pid)
            return 0.25
        }
    }

    private func miss(_ pid: String) {
        schedule.asked(pid, at: clock(), answered: false)
        if schedule.misses(pid) >= 3, let reading = reading(pid), reading.last == nil { reading.freshness = .noAnswer }
    }

    private func measure(_ seconds: Double) {
        took.count += 1
        took.average += (seconds - took.average) / Double(min(took.count, 12))
        guard took.count >= 6 else { return }
        let new = 1 / max(took.average, 0.01)
        if rate.map({ abs($0 - new) > 0.2 }) ?? true { rate = new }
    }

    /// How long until a reading is asked for again: its own pace, or the time a slow car needs
    /// to get through them all.
    private func turn(_ pid: String) -> Double {
        let round = Double(carReadings.count) / max(rate ?? 2, 0.2)
        return max(schedule.interval(pid), pins.contains(pid) ? min(round * 0.3, 2) : round * 0.6)
    }

    /// A reading gets old when the car has not given it for much longer than its turn takes.
    private func age() {
        let now = clock()
        for reading in carReadings {
            guard let last = reading.last else { continue }
            let old = now - last
            let allowed = isStreaming ? max(4, turn(reading.id) * 2.5) : 4
            let next: LiveReading.Freshness = old > allowed ? .stale(Int(old)) : .fresh
            // Whole seconds while it is new, then tens, so an old page is still.
            if case .stale(let shown) = reading.freshness, case .stale(let seconds) = next,
               seconds > 60, seconds - shown < 10 { continue }
            if reading.freshness != next { reading.freshness = next }
        }
    }

    // MARK: Building

    private func rebuild() {
        var new = CarReport()
        new.update(replies, catalog: catalog)
        new.adapter = link?.traffic.adapterVersion
        car = new
    }

    private func makeReadings() {
        let definitions = catalog.definitions(for: car.supported.value ?? [])
        guard definitions.map(\.pid) != carReadings.map(\.id) else { return }
        carReadings = definitions.map { LiveReading($0) }
        var new = PollSchedule(definitions.map { ($0.pid, $0.pace) })
        new.visible = schedule.visible
        new.isLowPower = schedule.isLowPower
        pins = pins.filter { pid in definitions.contains { $0.pid == pid } }
        if pins.isEmpty, let first = Self.firstPin(definitions) { pins = [first] }
        new.pins = pins
        schedule = new
        #if DEBUG
        onReadings()
        #endif
    }

    /// The trim when the car has it, as a mechanic would start; otherwise the first number.
    static func firstPin(_ definitions: [LiveCatalog.Definition]) -> String? {
        let pids = definitions.map(\.pid)
        return ["06", "0C"].first(where: pids.contains) ?? pids.first
    }

    /// The scan's own traffic when it was kept, and what its result says when it was not.
    private func readScan() {
        guard let scan else { return }
        var new = CarReport()
        var values: [String: LiveCatalog.Value] = [:]
        if let kept {
            new = CarReport(entries: kept.entries, catalog: catalog)
            new.adapter = kept.adapter
            for entry in kept.entries where entry.command.hasPrefix("01") && entry.command.count == 4 {
                let pid = String(entry.command.suffix(2))
                guard !LiveCatalog.elsewhere.contains(pid),
                      case .messages(let data) = CarReport.liveData(entry.reply, pid: pid),
                      let value = data.first.flatMap({ catalog.decode(pid, $0) }) else { continue }
                values[pid] = value
            }
        } else {
            new.scanCodes = scan.codes.map(\.code)
            if let rpm = scan.rpm { values["0C"] = .number(Double(rpm)) }
            if let speed = scan.speed { values["0D"] = .number(Double(speed) * 1.609344) }
            if let coolant = scan.coolantTemp { values["05"] = .number((Double(coolant) - 32) * 5 / 9) }
            if let mileage = scan.mileage { values["A6"] = .number(Double(mileage) * 1.609344) }
        }
        storedReport = new
        storedReadings = catalog.definitions(for: Set(values.keys)).map { LiveReading($0, value: values[$0.pid], freshness: .recorded) }
    }

    #if DEBUG
    @ObservationIgnored var onReadings: () -> Void = {}

    /// Fixtures only: samples from before the page opened.
    func prefill(_ pid: String, _ samples: [(time: Double, value: Double)]) {
        guard let reading = reading(pid) else { return }
        for sample in samples { reading.receive(.number(sample.value), at: sample.time) }
    }
    #endif
}

/// Marks a link that is not a car, so everything read from it is labelled.
protocol SyntheticLink: AdvancedLink {}
