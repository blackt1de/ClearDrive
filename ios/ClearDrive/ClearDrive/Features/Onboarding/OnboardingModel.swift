//
//  OnboardingModel.swift
//  ClearDrive
//
//  What the first-run screens are, what their buttons do, and who sees them. Bluetooth is the
//  only permission asked for here, and only from its own button. Notifications are asked for
//  when a reminder is set, never here.
//

import Foundation
import Observation

/// Remembers that the first-run screens are done.
struct OnboardingGate {
    static let key = "hasOnboarded"
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var isDone: Bool { defaults.bool(forKey: Self.key) }

    func finish() { defaults.set(true, forKey: Self.key) }

    /// New people only. Someone with a car or a scan already stored has used the app before:
    /// they never see it, now or after deleting those. Reads what is stored without opening it,
    /// so nothing that talks to Bluetooth has to exist yet.
    func shouldShow() -> Bool {
        guard !isDone else { return false }
        guard !hasStored("savedVehicles"), !hasStored("scanHistory") else {
            finish()
            return false
        }
        return true
    }

    private func hasStored(_ key: String) -> Bool {
        guard let data = defaults.data(forKey: key), !data.isEmpty else { return false }
        // Something that cannot be read is still something.
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return true }
        return !list.isEmpty
    }
}

@Observable
final class OnboardingModel {
    enum Page: Int, CaseIterable, Identifiable {
        case welcome, port, bluetooth, ready
        var id: Int { rawValue }
        var next: Page? { Page(rawValue: rawValue + 1) }
    }

    /// How it ended.
    enum Outcome: Equatable { case scan, done, skipped }

    /// What a button does.
    enum Act: Equatable { case next, askBluetooth, openSettings, scan, sample }

    var page: Page = .welcome
    private(set) var bluetooth: BluetoothAccess
    private(set) var isAsking = false
    /// The zone the welcome screen's needle is in.
    var example: SafetyRating = .safe
    var showsSample = false

    @ObservationIgnored private let permission: any BluetoothPermitting
    @ObservationIgnored private let gate: OnboardingGate
    @ObservationIgnored private let onFinish: (Outcome) -> Void
    @ObservationIgnored private var isFinished = false

    init(permission: any BluetoothPermitting, gate: OnboardingGate = OnboardingGate(), startingAt page: Page = .welcome,
         onFinish: @escaping (Outcome) -> Void) {
        self.permission = permission
        self.gate = gate
        self.onFinish = onFinish
        self.page = page
        bluetooth = permission.current
    }

    nonisolated deinit {}

    // MARK: Buttons

    func mainAct(_ page: Page) -> Act {
        switch page {
        case .welcome, .port: .next
        case .bluetooth:
            switch bluetooth {
            case .notAsked: .askBluetooth
            case .denied: .openSettings
            case .allowed, .off, .restricted, .unavailable: .next
            }
        case .ready: .scan
        }
    }

    func secondAct(_ page: Page) -> Act? {
        switch page {
        case .welcome, .port: nil
        case .bluetooth: mainAct(.bluetooth) == .next ? nil : .next
        case .ready: .sample
        }
    }

    func title(_ act: Act, isMain: Bool) -> String {
        switch act {
        case .next: isMain ? "Continue" : bluetooth == .denied ? "Continue without it" : "Not now"
        case .askBluetooth: isAsking ? "Waiting for your answer" : "Allow Bluetooth"
        case .openSettings: "Open Settings"
        case .scan: "Scan my car"
        case .sample: "See a sample car"
        }
    }

    // MARK: Words

    var bluetoothLine: String {
        switch bluetooth {
        case .notAsked: "Not asked yet"
        case .allowed: "Allowed"
        case .off: "Off"
        case .denied: "Not allowed"
        case .restricted: "Restricted"
        case .unavailable: "Unavailable"
        }
    }

    var bluetoothAdvice: String {
        switch bluetooth {
        case .notAsked: "Your phone asks next. ClearDrive uses Bluetooth only to find your adapter and read the car through it."
        case .allowed: "ClearDrive can find your adapter. It uses Bluetooth for nothing else."
        case .off: "ClearDrive is allowed, and Bluetooth is off on this phone. Turn it on in Control Center before you scan."
        case .denied: "Without Bluetooth, ClearDrive can't reach the adapter, so it can't scan. You can allow it in Settings."
        case .restricted: "This phone doesn't let apps use Bluetooth. Whoever manages the phone can change that."
        case .unavailable: "This device can't reach a Bluetooth adapter, so it can't scan."
        }
    }

    // MARK: Doing

    func advance() { if let next = page.next { page = next } }

    func askBluetooth() async {
        guard !isAsking, bluetooth == .notAsked else { return }
        isAsking = true
        let answer = await permission.ask()
        isAsking = false
        bluetooth = answer
    }

    /// After coming back from Settings.
    func refreshBluetooth() {
        guard !isAsking else { return }
        bluetooth = permission.current
    }

    /// The screens are done once the sample is opened, so leaving the app there does not start over.
    func openSample() {
        gate.finish()
        showsSample = true
    }

    func finish(_ outcome: Outcome) {
        guard !isFinished else { return }
        isFinished = true
        gate.finish()
        onFinish(outcome)
    }
}
