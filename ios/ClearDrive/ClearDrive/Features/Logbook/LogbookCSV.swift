//
//  LogbookCSV.swift
//  ClearDrive
//
//  The logbook as a spreadsheet file. Kilometers and liters, dates as year-month-day, money with
//  a point, each currency in its own column so nothing is converted. Text that a spreadsheet
//  would run as a formula gets a leading apostrophe so it stays text.
//

import Foundation

nonisolated enum LogbookCSV {
    static let header = ["date", "type", "category", "odometer_km", "fuel_liters", "tank_full", "amount", "currency", "note"]

    static func make(_ entries: [LogEntry], calendar: Calendar = .current) -> String {
        var lines = [header.joined(separator: ",")]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            let row: [String] = [
                formatter.string(from: entry.date),
                entry.kind == .fillUp ? "fill-up" : "expense",
                entry.category.title,
                entry.odometerKm.map { number($0) } ?? "",
                entry.fuelLiters.map { number($0) } ?? "",
                entry.kind == .fillUp ? (entry.isFullTank ? "yes" : "no") : "",
                entry.cost.map { Money.plain($0.amount) } ?? "",
                entry.cost?.currencyCode ?? "",
                entry.note,
            ]
            lines.append(row.map(field).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    private static func number(_ value: Double) -> String {
        var text = String(format: "%.3f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// One cell: quoted when it holds a comma, quote or line break, and kept from running as a formula.
    static func field(_ raw: String) -> String {
        var text = raw
        if let first = text.unicodeScalars.first, "=+-@\t\r".unicodeScalars.contains(first) { text = "'" + text }
        if text.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) {
            return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return text
    }

    /// A file to share, in the temporary folder. The name is made safe.
    static func write(_ entries: [LogEntry], carName: String) throws -> URL {
        let safe = String(carName.map { "/\\:*?\"<>|".contains($0) || $0.isNewline ? "-" : $0 }).trimmingCharacters(in: .whitespaces)
        let name = "ClearDrive logbook" + (safe.isEmpty ? "" : " - \(safe)") + ".csv"
        let url = FileManager.default.temporaryDirectory.appending(path: name)
        try make(entries).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
