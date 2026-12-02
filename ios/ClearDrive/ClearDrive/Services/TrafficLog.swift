//
//  TrafficLog.swift
//  ClearDrive
//
//  Every command sent and reply received this session, oldest dropped first. Writing to it is
//  one array store after the reply is in; nothing observes it, so it cannot slow a command.
//

import Foundation

nonisolated struct TrafficEntry: Codable, Identifiable, Equatable, Sendable {
    let id: Int
    let time: Date
    let command: String
    /// Nil when nothing came back.
    let reply: String?
    let milliseconds: Int
}

nonisolated final class TrafficLog {
    let capacity: Int
    private var store: [TrafficEntry] = []
    private var head = 0
    private(set) var total = 0

    init(capacity: Int = 1500) { self.capacity = capacity }

    func record(_ command: String, reply: String?, seconds: Double, at time: Date = Date()) {
        // A long reply is kept short enough that the log stays small.
        let entry = TrafficEntry(id: total, time: time, command: command, reply: reply.map { String($0.prefix(600)) },
                                 milliseconds: Int((seconds * 1000).rounded()))
        if store.count < capacity { store.append(entry) } else { store[head] = entry; head = (head + 1) % capacity }
        total += 1
    }

    /// Oldest first.
    var entries: [TrafficEntry] { Array(store[head...] + store[..<head]) }

    /// The adapter's own name for itself, from its reply to the reset every connection begins with.
    var adapterVersion: String? {
        entries.last { $0.command == "ATZ" }?.reply?
            .components(separatedBy: CharacterSet(charactersIn: "\r\n>"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.uppercased().hasPrefix("ELM") || $0.uppercased().hasPrefix("STN") }
    }
}

/// Keeps the VIN out of anything shown or shared.
nonisolated struct VINShield {
    static let mark = "VIN hidden"
    let vin: String?

    /// The reply carries the VIN, or could: any vehicle information reply, a reply that came
    /// late to another command, or any four characters of a VIN already known.
    func hides(command: String, reply: String) -> Bool {
        let text = reply.uppercased()
        let hex = text.components(separatedBy: CharacterSet(charactersIn: "\r\n"))
            .map { line in (line.firstIndex(of: ":").map { String(line[line.index(after: $0)...]) } ?? line).filter(\.isHexDigit) }
            .joined()
        if command.hasPrefix("09") || hex.contains("4902") { return true }
        guard let vin, vin.count >= 4 else { return false }
        if text.contains(vin.uppercased()) { return true }
        let bytes = vin.uppercased().utf8.map { String(format: "%02X", $0) }
        return (0...(bytes.count - 4)).contains { hex.contains(bytes[$0..<$0 + 4].joined()) }
    }

    /// One reply on one line, bytes spaced, as a reader shows it.
    func shown(command: String, reply: String?, reveals: Bool = false) -> String {
        guard let reply else { return "No reply" }
        if !reveals, hides(command: command, reply: reply) { return Self.mark }
        return Self.tidy(reply)
    }

    static func tidy(_ reply: String) -> String {
        reply.replacingOccurrences(of: ">", with: "")
            .components(separatedBy: CharacterSet(charactersIn: "\r\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map(spaced)
            .joined(separator: "\n")
    }

    private static func spaced(_ line: String) -> String {
        let frame = line.firstIndex(of: ":")
        let lead = frame.map { String(line[...$0]) + " " } ?? ""
        let body = frame.map { String(line[line.index(after: $0)...]) } ?? line
        guard body.count > 2, body.count % 2 == 0, body.allSatisfy(\.isHexDigit) else { return line }
        let digits = Array(body)
        return lead + stride(from: 0, to: digits.count, by: 2).map { String(digits[$0...$0 + 1]) }.joined(separator: " ")
    }

    /// Any text with the VIN, or its bytes, taken out.
    func scrub(_ text: String) -> String {
        guard let vin, !vin.isEmpty else { return text }
        return text.replacingOccurrences(of: vin, with: Self.mark, options: .caseInsensitive)
    }
}
