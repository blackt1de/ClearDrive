//
//  PermittedRequest.swift
//  ClearDrive
//
//  What the app may send. Standard reads and adapter settings only, checked for every command
//  before it reaches the adapter. Nothing here can change the car.
//

import Foundation

nonisolated enum PermittedRequest {
    /// Current data, freeze frame, stored codes, monitor results, pending codes, vehicle
    /// information, permanent codes. The number of hex digits each may have is exact.
    private static let lengths: [String: Set<Int>] = ["01": [4], "02": [6], "03": [2], "06": [4], "07": [2], "09": [4], "0A": [2]]

    /// What gets an adapter ready, word for word and in order: reset, echo off, line feeds off,
    /// spaces off, choose the protocol itself, headers off. They set the adapter, not the car.
    static let adapterSetup = ["ATZ", "ATE0", "ATL0", "ATS0", "ATSP0", "ATH0"]

    /// A read, or the question which protocol the adapter chose. What the Advanced pages may ask.
    static func allows(_ command: String) -> Bool {
        if command == "ATDPN" { return true }
        guard command.allSatisfy({ $0.isASCII && ($0.isNumber || ("A"..."F").contains($0)) }),
              let lengths = lengths[String(command.prefix(2))] else { return false }
        return lengths.contains(command.count)
    }

    /// Live polling is current data and nothing else.
    static func allowsWhilePolling(_ command: String) -> Bool { command.hasPrefix("01") && allows(command) }

    /// Exactly what is written to the adapter for a command, or nil when it may not be sent at all.
    /// Everything the app writes comes from here.
    static func bytes(for command: String) -> Data? {
        guard allows(command) || adapterSetup.contains(command) else { return nil }
        return Data("\(command)\r".utf8)
    }
}
