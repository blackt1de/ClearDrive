//
//  BluetoothAccess.swift
//  ClearDrive
//
//  Whether the phone lets ClearDrive use Bluetooth, and asking. Reading it never shows the
//  system's question; only `ask` does.
//

import CoreBluetooth
import Foundation

enum BluetoothAccess: Equatable, Sendable {
    case notAsked, allowed
    /// Allowed, and switched off for the whole phone.
    case off
    case denied
    /// Not the person's to change: a managed phone.
    case restricted
    /// No Bluetooth that can reach an adapter.
    case unavailable
}

protocol BluetoothPermitting: AnyObject {
    /// Never asks.
    var current: BluetoothAccess { get }
    /// Shows the system's question when it has not been answered. Returns when it has.
    func ask() async -> BluetoothAccess
}

final class SystemBluetoothPermission: NSObject, BluetoothPermitting {
    private var manager: CBCentralManager?
    private var waiting: [CheckedContinuation<BluetoothAccess, Never>] = []

    // An isolated deinit aborts in the iOS 26.2 runtime.
    nonisolated deinit {}

    var current: BluetoothAccess { Self.access(CBManager.authorization, manager?.state) }

    func ask() async -> BluetoothAccess {
        if let manager, manager.state != .unknown, CBManager.authorization != .notDetermined { return current }
        return await withCheckedContinuation { continuation in
            waiting.append(continuation)
            // Making the manager is what asks. The system's own "turn on Bluetooth" alert is off.
            if manager == nil {
                manager = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
            }
        }
    }

    static func access(_ authorization: CBManagerAuthorization, _ state: CBManagerState?) -> BluetoothAccess {
        switch authorization {
        case .notDetermined: state == .unsupported ? .unavailable : .notAsked
        case .denied: .denied
        case .restricted: .restricted
        case .allowedAlways:
            switch state {
            case .poweredOff: .off
            case .unsupported: .unavailable
            default: .allowed
            }
        @unknown default: .notAsked
        }
    }

    fileprivate func update(_ state: CBManagerState) {
        // Still being asked.
        guard CBManager.authorization != .notDetermined || state == .unsupported, state != .unknown, state != .resetting else { return }
        let answer = current
        waiting.forEach { $0.resume(returning: answer) }
        waiting = []
    }
}

extension SystemBluetoothPermission: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        // The manager's queue is the main one.
        MainActor.assumeIsolated { update(state) }
    }
}
