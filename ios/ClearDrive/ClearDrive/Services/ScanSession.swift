//
//  ScanSession.swift
//  ClearDrive
//
//  One scan, from the button to the verdict. It makes the same adapter reads and server
//  requests as before, in the same order, and reports each as it returns. Cancelling stops
//  before the next one and keeps nothing.
//

import Foundation
import Observation

/// The car, through the adapter.
@MainActor
protocol ScanAdapter: AnyObject {
    var isReady: Bool { get }
    func readVIN() async -> String?
    /// Nil when the codes could not be read, which is not the same as none.
    func readDTCs() async -> [String]?
    func readPendingDTCs() async -> [String]?
    func readLiveData() async -> (rpm: Int?, speed: Int?, coolant: Int?, odometer: Double?, fuelLevel: Int?)
    func captureReadings(hasCodes: Bool, pendingCodes: [String]?, rpm: Int?, speed: Int?) async -> CarReadings?
}

/// ClearDrive's server.
@MainActor
protocol ScanServer: AnyObject {
    func decodeVIN(_ vin: String) async throws -> VehicleInfo
    func getTrims(year: String, make: String, model: String) async throws -> [TrimOption]
    func interpretOBDData(vehicle: VehicleInfo, trimId: String?, codes: [String], rpm: Int?, speed: Int?, coolantTemp: Int?,
                          readings: CarReadings?, color: String?, transmission: String?) async throws -> ScanResult
    func performFullScan(vehicle: VehicleInfo, trimId: String?, color: String?, transmission: String?) async throws -> ScanResult
}

extension OBDManager: ScanAdapter {}

extension APIClient: ScanServer {}

@Observable
final class ScanSession {
    enum Phase: Equatable {
        case idle
        /// Reading the car or waiting for the server.
        case running
        /// The person is choosing which car it is.
        case choosing(CarChoice)
        /// Year, make and model by hand.
        case entering
        case failed(Failure)
        /// The result is in; the needle is going to it.
        case finished
        /// The car to add to the garage is known. Nothing was scanned.
        case named(VehicleInfo)
    }

    enum Failure: Equatable {
        case noAdapter, adapterNotStarted, noVIN, codesUnread, notDecoded, noTrims(String), disconnected, offline, server(String)

        var title: String {
            switch self {
            case .noAdapter: "No adapter connected"
            case .adapterNotStarted: "The adapter is not set up"
            case .noVIN: "The car didn't answer"
            case .codesUnread: "The trouble codes couldn't be read"
            case .notDecoded: "We couldn't tell which car this is"
            case .noTrims: "No match for that car"
            case .disconnected: "The adapter disconnected"
            case .offline: "You're offline"
            case .server: "The diagnosis didn't come back"
            }
        }

        var advice: String {
            switch self {
            case .noAdapter: "Plug the adapter in under the dash, turn the ignition on, then connect."
            case .adapterNotStarted: "It is connected but has not been started yet."
            case .noVIN: "Check that the ignition is on and the adapter is plugged in all the way. You can also enter your car yourself."
            case .codesUnread: "That is not the same as having none, so nothing was diagnosed. Check that the ignition is on and the adapter is connected, then scan again."
            case .notDecoded: "Its VIN was read but could not be looked up. Enter your car yourself to go on."
            case .noTrims(let car): "Nothing was found for \(car). Check the year, make and model."
            case .disconnected: "Push the adapter in all the way and keep your phone near the car."
            case .offline: "Working out a diagnosis needs the internet. Connect, then try again."
            case .server(let detail): detail
            }
        }

        /// Entering the car by hand gets past this one.
        var offersEntry: Bool { self == .noVIN || self == .notDecoded }
        var offersAdapter: Bool { [.noAdapter, .adapterNotStarted, .noVIN, .codesUnread, .disconnected].contains(self) }
    }

    private(set) var phase: Phase = .idle
    private(set) var progress = ScanProgress(stages: ScanProgress.throughAdapter)
    /// The car as far as it is known.
    private(set) var vehicle: VehicleInfo?
    private(set) var result: ScanResult?
    private(set) var trimId: String?
    /// The form's fields are kept while it is corrected.
    var entry = CarEntry()
    private(set) var isLookingUp = false
    /// Entering a car only to have it in the garage, without a scan.
    private(set) var isAdding = false
    /// The car was typed in, so it is not whichever car was on screen before.
    private(set) var isTyped = false

    @ObservationIgnored private let adapter: ScanAdapter
    @ObservationIgnored private let server: ScanServer
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The VIN read in this scan, and the decoded car when it is known well enough to keep.
    @ObservationIgnored private var detected: VehicleInfo?
    @ObservationIgnored private var keepsDetected = false
    @ObservationIgnored private var asked: Date?
    @ObservationIgnored private var bodyStyle: BodyStyleOption?
    @ObservationIgnored private var transmission: TransmissionOption?

    init(adapter: ScanAdapter, server: ScanServer) {
        self.adapter = adapter
        self.server = server
    }

    // Swift's isolated deinit aborts in the iOS 26.2 runtime (TaskLocal::StopLookupScope).
    nonisolated deinit {}

    var isActive: Bool { phase != .idle }
    var isBusy: Bool { phase == .running }

    // MARK: Starting and stopping

    /// Scans through the adapter.
    func start(isConnected: Bool) {
        reset()
        guard adapter.isReady else {
            phase = .failed(isConnected ? .adapterNotStarted : .noAdapter)
            return
        }
        progress = ScanProgress(stages: ScanProgress.throughAdapter)
        phase = .running
        progress.finish(.adapter, "Connected")
        run { [weak self] in await self?.readCar() }
    }

    func enterByHand(_ prefill: CarEntry? = nil, adding: Bool = false) {
        reset()
        isAdding = adding
        isTyped = true
        if let prefill { entry = prefill }
        phase = .entering
    }

    /// Stops before the next step. Nothing is saved.
    func cancel() {
        reset()
    }

    private func reset() {
        task?.cancel()
        task = nil
        phase = .idle
        vehicle = nil
        result = nil
        trimId = nil
        detected = nil
        keepsDetected = false
        bodyStyle = nil
        transmission = nil
        isLookingUp = false
        isAdding = false
        isTyped = false
        asked = nil
    }

    private func run(_ work: @escaping () async -> Void) {
        task?.cancel()
        task = Task { await work() }
    }

    private func fail(_ failure: Failure) {
        guard !Task.isCancelled else { return }
        isLookingUp = false
        phase = .failed(failure)
    }

    private func fail(_ error: Error) {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
        if case APIError.noAdapter = error { return fail(.noAdapter) }
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: fail(.offline)
        case .timedOut: fail(.server("The server took more than two minutes. Try again."))
        case .some: fail(.server("ClearDrive's server could not be reached. Try again in a moment."))
        case nil: fail(.server("The server's answer could not be read. Try again."))
        }
    }

    // MARK: Which car

    private func readCar() async {
        guard let vin = await adapter.readVIN() else {
            fail(adapter.isReady ? .noVIN : .disconnected)
            return
        }
        guard !Task.isCancelled else { return }
        do {
            let found = try await server.decodeVIN(vin)
            guard !Task.isCancelled else { return }
            detected = found
            let trims = try await server.getTrims(year: found.year, make: found.make, model: found.model)
            guard !Task.isCancelled else { return }
            entry = CarEntry(year: found.year, make: found.make, model: found.model)
            decide(found, trims)
        } catch {
            if (error as? URLError)?.code == .notConnectedToInternet { fail(error) } else if !Self.isCancel(error) { fail(.notDecoded) }
        }
    }

    private static func isCancel(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    /// What is still to be asked once the VIN is decoded.
    private func decide(_ found: VehicleInfo, _ trims: [TrimOption]) {
        if found.engine?.isEmpty == false {
            vehicle = found
            keepsDetected = true
            guard let trim = trims.first else { return scan(found, trimId: nil) }
            let colors = trim.colorsExterior
            if trim.transmissionOptions.count > 1 {
                choose(CarChoice(car: found, trims: [trim], asksTrim: false, asksBody: false, asksTransmission: true))
            } else if !colors.isEmpty {
                transmission = trim.transmissionOptions.first
                    ?? TransmissionOption(name: found.transmission ?? "", label: found.transmission ?? "")
                choose(CarChoice(car: found, trims: [trim], asksTrim: false, asksBody: false, asksTransmission: false))
            } else {
                transmission = trim.transmissionOptions.first
                scan(found, trimId: trim.id)
            }
        } else if trims.isEmpty {
            vehicle = found
            keepsDetected = true
            scan(found, trimId: nil)
        } else if trims.count == 1 {
            var car = found
            car.engine = trims[0].engine ?? found.engine
            vehicle = car
            detected = car
            keepsDetected = true
            if trims[0].colorsExterior.isEmpty {
                scan(car, trimId: trims[0].id)
            } else {
                choose(CarChoice(car: car, trims: trims, asksTrim: false, asksBody: false, asksTransmission: false))
            }
        } else {
            choose(CarChoice(car: found, trims: trims, asksTrim: true, asksBody: true, asksTransmission: true))
        }
    }

    private func choose(_ choice: CarChoice) {
        asked = .now
        phase = .choosing(choice)
    }

    /// Finds the car by a VIN the person confirmed, instead of one the adapter read.
    func useVIN(_ vin: String) {
        guard !isLookingUp else { return }
        isLookingUp = true
        run { [weak self] in
            guard let self else { return }
            do {
                let found = try await server.decodeVIN(vin)
                guard !Task.isCancelled else { return }
                detected = found
                let trims = try await server.getTrims(year: found.year, make: found.make, model: found.model)
                guard !Task.isCancelled else { return }
                isLookingUp = false
                entry = CarEntry(year: found.year, make: found.make, model: found.model)
                decide(found, trims)
            } catch {
                isLookingUp = false
                if (error as? URLError)?.code == .notConnectedToInternet { fail(error) } else if !Self.isCancel(error) { fail(.notDecoded) }
            }
        }
    }

    /// Looks up the car typed in.
    func lookUp() {
        let wanted = entry.cleaned
        guard wanted.isComplete, !isLookingUp else { return }
        entry = wanted
        isLookingUp = true
        run { [weak self] in
            guard let self else { return }
            do {
                var trims = try await server.getTrims(year: wanted.year, make: wanted.make, model: wanted.model)
                var model = wanted.model
                if trims.isEmpty {
                    for other in ModelNames.alternatives(make: wanted.make, model: wanted.model) {
                        guard !Task.isCancelled else { return }
                        let found = try await server.getTrims(year: wanted.year, make: wanted.make, model: other)
                        guard !found.isEmpty else { continue }
                        (trims, model) = (ModelNames.matching(wanted.model, in: found), other)
                        break
                    }
                }
                guard !Task.isCancelled else { return }
                isLookingUp = false
                if trims.isEmpty {
                    fail(.noTrims("\(wanted.year) \(wanted.make) \(wanted.model)"))
                } else {
                    entry.model = model
                    let car = VehicleInfo(year: wanted.year, make: wanted.make, model: model)
                    choose(CarChoice(car: car, trims: trims, asksTrim: true, asksBody: true, asksTransmission: true))
                }
            } catch {
                isLookingUp = false
                fail(error)
            }
        }
    }

    /// The person has said which car it is.
    func chose(_ picked: CarChoice.Picked) {
        guard case .choosing(let choice) = phase else { return }
        let trim = picked.trim
        bodyStyle = picked.body
        if choice.asksTransmission {
            transmission = picked.transmission ?? trim.transmissionOptions.first
                ?? trim.transmission.flatMap { $0.isEmpty ? nil : TransmissionOption(name: $0, label: $0) }
        }
        let name = transmission?.name ?? ""
        let car = keepsDetected && detected != nil ? known(detected!, trim, transmission: name) : typed(trim, transmission: name)
        vehicle = car
        if isAdding {
            trimId = trim.id
            phase = .named(car)
            return
        }
        scan(car, trimId: trim.id, color: picked.color?.name)
    }

    /// The VIN's car, with the trim's own facts where the VIN gave none.
    private func known(_ car: VehicleInfo, _ trim: TrimOption, transmission: String) -> VehicleInfo {
        VehicleInfo(
            vin: car.vin, year: car.year, make: car.make, model: car.model, trim: car.trim ?? trim.name,
            engine: car.engine ?? trim.engine, fuelType: car.fuelType ?? trim.fuelType, driveType: car.driveType ?? trim.driveType,
            transmission: transmission.isEmpty ? (car.transmission ?? "") : transmission,
            bodyStyle: car.bodyStyle ?? bodyStyle?.name ?? trim.bodyStyle,
            horsepower: car.horsepower ?? trim.horsepower, torque: car.torque ?? trim.torque,
            mpgCity: car.mpgCity ?? trim.mpgCity, mpgHighway: car.mpgHighway ?? trim.mpgHighway,
            mpgCombined: car.mpgCombined ?? trim.mpgCombined, tankCapacity: car.tankCapacity ?? trim.tankCapacity,
            colorsExterior: trim.colorsExterior.map { VehicleColor(name: $0.name, rgb: $0.rgb) },
            colorsInterior: trim.colorsInterior.map { VehicleColor(name: $0.name, rgb: $0.rgb) },
            isTruck: trim.isTruck, isElectric: trim.isElectric, isPluginHybrid: trim.isPluginHybrid)
    }

    private func typed(_ trim: TrimOption, transmission: String) -> VehicleInfo {
        VehicleInfo(
            vin: detected?.vin, year: entry.year, make: entry.make, model: entry.model, trim: trim.name,
            engine: trim.engine, fuelType: trim.fuelType, driveType: trim.driveType, transmission: transmission,
            bodyStyle: bodyStyle?.name ?? trim.bodyStyle, horsepower: trim.horsepower, torque: trim.torque,
            mpgCity: trim.mpgCity, mpgHighway: trim.mpgHighway, mpgCombined: trim.mpgCombined, tankCapacity: trim.tankCapacity,
            colorsExterior: trim.colorsExterior.map { VehicleColor(name: $0.name, rgb: $0.rgb) },
            colorsInterior: trim.colorsInterior.map { VehicleColor(name: $0.name, rgb: $0.rgb) },
            isTruck: trim.isTruck, isElectric: trim.isElectric, isPluginHybrid: trim.isPluginHybrid)
    }

    // MARK: The scan

    private func scan(_ car: VehicleInfo, trimId: String?, color: String? = nil) {
        self.trimId = trimId
        if isAdding {
            vehicle = car
            phase = .named(car)
            return
        }
        let throughAdapter = adapter.isReady
        let name = [car.year, car.make, car.model].joined(separator: " ")
        if throughAdapter {
            if progress.stages != ScanProgress.throughAdapter || progress.found(.adapter) == nil {
                progress = ScanProgress(stages: ScanProgress.throughAdapter)
                progress.finish(.adapter, "Connected")
                asked = nil
            }
        } else {
            progress = ScanProgress(stages: ScanProgress.throughServer)
            asked = nil
        }
        if let asked { progress.leaveOut(Date.now.timeIntervalSince(asked)) }
        asked = nil
        phase = .running
        progress.finish(.vehicle, name)
        Feedback.play(.stageDone)
        run { [weak self] in
            guard let self else { return }
            if throughAdapter { await readAndDiagnose(car, trimId: trimId, color: color) }
            else { await diagnose(car, trimId: trimId, color: color) }
        }
    }

    private func readAndDiagnose(_ car: VehicleInfo, trimId: String?, color: String?) async {
        let stored = await adapter.readDTCs()
        guard !Task.isCancelled else { return }
        // Codes that could not be read must not be diagnosed as "no codes".
        guard let stored else { return fail(adapter.isReady ? .codesUnread : .disconnected) }
        let pending = await adapter.readPendingDTCs()
        guard !Task.isCancelled else { return }
        guard adapter.isReady else { return fail(.disconnected) }
        let codes = Array(Set(stored + (pending ?? [])))
        finish(.codes, Self.found(codes: codes.count, pendingWereRead: pending != nil))

        let live = await adapter.readLiveData()
        guard !Task.isCancelled else { return }
        guard adapter.isReady else { return fail(.disconnected) }
        let read = [live.rpm != nil, live.speed != nil, live.coolant != nil, live.odometer != nil, live.fuelLevel != nil].filter(\.self).count
        let readings = await adapter.captureReadings(hasCodes: !codes.isEmpty, pendingCodes: pending, rpm: live.rpm, speed: live.speed)
        guard !Task.isCancelled else { return }
        guard adapter.isReady else { return fail(.disconnected) }
        finish(.readings, "\(read) of 5 read")

        do {
            let answer = try await server.interpretOBDData(
                vehicle: car, trimId: trimId, codes: codes, rpm: live.rpm, speed: live.speed, coolantTemp: live.coolant,
                readings: readings, color: color, transmission: transmission?.name)
            arrived(answer)
        } catch { fail(error) }
    }

    /// "None reported" only when both kinds were read.
    static func found(codes: Int, pendingWereRead: Bool) -> String {
        if codes > 0 { return "\(codes) found" }
        return pendingWereRead ? "None reported" : "None stored"
    }

    private func diagnose(_ car: VehicleInfo, trimId: String?, color: String?) async {
        do {
            arrived(try await server.performFullScan(vehicle: car, trimId: trimId, color: color, transmission: transmission?.name))
        } catch { fail(error) }
    }

    private func finish(_ stage: ScanProgress.Stage, _ found: String) {
        progress.finish(stage, found)
        Feedback.play(.stageDone)
    }

    private func arrived(_ answer: ScanResult) {
        guard !Task.isCancelled else { return }
        progress.finish(.diagnosis, "Done")
        vehicle = answer.vehicle
        result = answer
        phase = .finished
    }

    /// Back to the start, keeping nothing.
    func close() { reset() }
}

// MARK: - Choosing

/// Year, make and model as typed.
struct CarEntry: Equatable {
    var year = ""
    var make = ""
    var model = ""

    var cleaned: CarEntry {
        func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        return CarEntry(year: clean(year), make: clean(make), model: clean(model))
    }

    var isComplete: Bool { let c = cleaned; return !c.year.isEmpty && !c.make.isEmpty && !c.model.isEmpty }

    var vehicle: VehicleInfo { VehicleInfo(year: year, make: make, model: model) }
}

/// What has to be asked to know which car it is. The questions are one page.
struct CarChoice: Equatable {
    let id = UUID()
    let car: VehicleInfo
    let trims: [TrimOption]
    let asksTrim: Bool
    let asksBody: Bool
    let asksTransmission: Bool

    static func == (a: CarChoice, b: CarChoice) -> Bool { a.id == b.id }

    struct Picked {
        var trim: TrimOption
        var body: BodyStyleOption?
        var transmission: TransmissionOption?
        var color: TrimColor?
    }

    func bodies(_ trim: TrimOption) -> [BodyStyleOption] { asksBody && trim.hasBodyStyleChoice ? trim.bodyStyleOptions : [] }

    func transmissions(_ trim: TrimOption) -> [TransmissionOption] {
        asksTransmission && trim.transmissionOptions.count > 1 ? trim.transmissionOptions : []
    }

    /// Everything but the color has an answer. The color can be left out.
    func isAnswered(trim: TrimOption?, body: BodyStyleOption?, transmission: TransmissionOption?) -> Bool {
        guard let trim else { return false }
        return (bodies(trim).isEmpty || body != nil) && (transmissions(trim).isEmpty || transmission != nil)
    }
}
