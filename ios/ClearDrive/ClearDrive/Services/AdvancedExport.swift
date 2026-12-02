//
//  AdvancedExport.swift
//  ClearDrive
//
//  What can be shared from the Advanced pages: a plain text report and the readings as CSV.
//  The VIN is in neither unless the person turned it on.
//

import Foundation

struct AdvancedExport {
    let session: AdvancedSession
    let units: LiveUnits
    var includesVIN = false
    var date = Date()

    private var shield: VINShield {
        VINShield(vin: session.vin ?? session.scan?.vehicle.vin)
    }

    private func clean(_ text: String) -> String { includesVIN ? text : shield.scrub(text) }

    // MARK: Words the pages and the report share

    static func text(_ value: LiveCatalog.Value?, _ definition: LiveCatalog.Definition, units: LiveUnits) -> String {
        switch value {
        case .number(let number): units.text(number, definition)
        case .text(let text): text
        case .raw(let raw): raw
        case nil: Reading.unavailable
        }
    }

    static func detail(_ test: CarReport.Test, units: LiveUnits) -> String {
        let result = test.result
        guard let value = result.value else { return "Not run since codes were cleared" }
        func number(_ value: Double) -> String {
            let shown = units.shown(value, units: result.units, places: 0)
            return LiveUnits.short(shown.value)
        }
        let unit = result.units == "ratio" || result.units == "raw" ? "" : " \(result.units)"
        let measured = "Measured \(number(value))\(unit)"
        return switch (result.min_limit, result.max_limit) {
        case (nil, nil): "\(measured), the car gives no limit"
        case (nil, let high?): "\(measured), limit \(number(high))\(unit)"
        case (let low?, nil): "\(measured), limit at least \(number(low))\(unit)"
        case (let low?, let high?): "\(measured), limits \(number(low)) to \(number(high))\(unit)"
        }
    }

    static func word(_ outcome: CarReport.Test.Outcome) -> String {
        switch outcome {
        case .passed: "Passed"
        case .failed: "Failed"
        case .notRun: "Not run"
        case .noLimit: "No limit"
        }
    }

    static func age(_ seconds: Int) -> String {
        seconds < 60 ? "\(seconds) s ago" : seconds < 3600 ? "\(seconds / 60) min ago" : "\(seconds / 3600) h ago"
    }

    // MARK: Text

    func report() -> String {
        let report = session.report
        var lines: [String] = ["ClearDrive advanced report"]
        if session.isSynthetic { lines.append("SYNTHETIC DATA, NOT FROM A CAR") }
        if let vehicle = session.scan?.vehicle, session.source == .stored || !session.isOtherCar { lines.append(vehicle.displayName) }
        if includesVIN { lines.append("VIN: \(Reading.text(session.vin))") }
        lines.append("Made \(date.formatted(date: .abbreviated, time: .standard))")
        switch session.source {
        case .live: lines.append("Read from the connected car")
        case .stored: lines.append("From the scan on \((session.scan?.timestamp ?? date).formatted(date: .abbreviated, time: .shortened))")
        case .none: lines.append("No car connected")
        }
        lines.append("Adapter: \(Reading.text(report.adapter))")
        lines.append("Protocol: \(Reading.text(report.protocolName))")

        func codes(_ title: String, _ part: CarReport.Part<[String]>, _ command: String) {
            lines += ["", title]
            switch part {
            case .notAsked: lines.append("Not read")
            case .notSupported: lines.append("Not reported by this car")
            case .unreadable: lines.append("Could not be read")
            case .read(let list): lines += list.isEmpty ? ["None"] : list.map(codeLine)
            }
            if let reply = report.replies[command]?.text { lines.append("As sent: " + oneLine(shield.shown(command: command, reply: reply, reveals: includesVIN))) }
        }
        if let scanCodes = report.scanCodes {
            lines += ["", "Codes in this scan (stored and pending were not kept apart)"]
            lines += scanCodes.isEmpty ? ["None"] : scanCodes.map(codeLine)
        } else {
            codes("Stored codes", report.stored, "03")
            codes("Pending codes", report.pending, "07")
            codes("Permanent codes", report.permanent, "0A")
        }

        lines += ["", "Readiness since codes were cleared"]
        lines += readinessLines(report.readiness)
        if report.thisDrive.value != nil {
            lines += ["", "Readiness this drive"]
            lines += readinessLines(report.thisDrive)
        }

        lines += ["", "The car's own tests"]
        switch report.tests {
        case .notAsked: lines.append("Not read")
        case .notSupported: lines.append(report.testsUseOlderFormat ? "This car uses an older format that is not decoded" : "Not reported by this car")
        case .unreadable: lines.append("Could not be read")
        case .read(let tests):
            lines += tests.isEmpty ? ["None"] : tests.map {
                "\($0.title) [\($0.result.mid) \($0.result.tid)]: \(Self.word($0.outcome)). \(Self.detail($0, units: units)). Bytes \($0.raw)"
            }
        }
        if !report.missingTests.isEmpty { lines.append("Could not be read: monitors \(report.missingTests.joined(separator: ", "))") }

        lines += ["", "Freeze frame"]
        switch report.freeze {
        case .notAsked: lines.append("Not read")
        case .notSupported: lines.append("Not reported by this car")
        case .unreadable: lines.append("Could not be read")
        case .read(nil): lines.append("None stored")
        case .read(let frame?):
            lines.append("Recorded with \(frame.code)")
            lines += frame.items.map { "\($0.definition.name): \(Self.text($0.value, $0.definition, units: units))" }
        }

        lines += ["", "Readings"]
        lines += session.readings.isEmpty ? ["None"] : session.readings.map { reading in
            "\(reading.definition.name) (01\(reading.id)): \(Self.text(reading.value, reading.definition, units: units))\(remark(reading))"
        }

        let traffic = entries
        if !traffic.isEmpty {
            lines += ["", "Commands and replies, \(traffic.count)"]
            lines += traffic.map { entry in
                let reply = shield.shown(command: entry.command, reply: entry.reply, reveals: includesVIN)
                return "\(entry.time.formatted(.dateTime.hour().minute().second().secondFraction(.fractional(3)))) \(entry.command) -> \(oneLine(reply)) (\(entry.milliseconds) ms)"
            }
        }
        return clean(lines.joined(separator: "\n")) + "\n"
    }

    var entries: [TrafficEntry] {
        switch session.source {
        case .live: session.link?.traffic.entries ?? []
        case .stored: session.kept?.entries ?? []
        case .none: []
        }
    }

    private func oneLine(_ text: String) -> String { text.replacingOccurrences(of: "\n", with: " | ") }

    private func codeLine(_ code: String) -> String {
        guard let scan = session.scan, let definition = scan.codeDefinitions.first(where: { $0.code == code }) else {
            return "\(code): no definition available"
        }
        return "\(code): \(definition.description) (\(definition.tierLabel); source \(definition.source))" + (definition.caveat.map { ". \($0)" } ?? "")
    }

    private func readinessLines(_ part: CarReport.Part<Readiness>) -> [String] {
        switch part {
        case .notAsked: ["Not read"]
        case .notSupported: ["Not reported by this car"]
        case .unreadable: ["Could not be read"]
        case .read(let readiness):
            (readiness.lamp.map { ["Warning light: \($0 ? "on" : "off")"] } ?? [])
                + ["\(readiness.ready) of \(readiness.monitors.count) ready"]
                + readiness.monitors.map { "\($0.name): \($0.isReady ? "ready" : "not ready")" }
        }
    }

    private func remark(_ reading: LiveReading) -> String {
        switch reading.freshness {
        case .fresh, .recorded: ""
        case .waiting: " (not read yet)"
        case .stale(let age): " (\(Self.age(age)))"
        case .noAnswer: " (the car did not answer)"
        }
    }

    // MARK: CSV

    /// Every sample still held, oldest first, then readings that are not numbers.
    func csv() -> String {
        var rows: [(time: Double, line: String)] = []
        var kept: [String] = []
        let stamp = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        let recorded = session.kept?.date ?? session.scan?.timestamp ?? date
        func field(_ text: String) -> String {
            text.contains(where: { ",\"\n\r".contains($0) }) ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
        }
        func line(_ when: String, _ reading: LiveReading, _ value: String, _ unit: String) -> String {
            [when, "01" + reading.id, field(reading.definition.name), field(value), field(unit)].joined(separator: ",")
        }
        for reading in session.readings {
            let definition = reading.definition
            if reading.freshness == .recorded {
                let when = recorded.formatted(stamp)
                switch reading.value {
                case .number(let number):
                    let shown = units.shown(number, definition)
                    kept.append(line(when, reading, String(format: "%.\(max(shown.places, 1))f", shown.value), shown.unit))
                case .text(let text), .raw(let text): kept.append(line(when, reading, text, ""))
                case nil: break
                }
                continue
            }
            if reading.trace.isEmpty {
                if let value = reading.value, let last = reading.last {
                    kept.append(line(session.wall(last).formatted(stamp), reading, Self.text(value, definition, units: units), ""))
                }
                continue
            }
            for sample in reading.trace.samples {
                let shown = units.shown(sample.value, definition)
                rows.append((sample.time, line(session.wall(sample.time).formatted(stamp), reading,
                                               String(format: "%.\(max(shown.places, 1))f", shown.value), shown.unit)))
            }
        }
        rows.sort { $0.time < $1.time }
        var head = ["time,request,reading,value,unit"]
        if session.isSynthetic { head.insert("# SYNTHETIC DATA, NOT FROM A CAR", at: 0) }
        if includesVIN, let vin = session.vin { head.insert("# VIN \(vin)", at: 0) }
        return clean((head + rows.map(\.line) + kept).joined(separator: "\n")) + "\n"
    }

    /// Written where the share sheet can read it.
    func file(_ name: String, _ text: String) throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: "AdvancedShare", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try Data(text.utf8).write(to: url, options: .atomic)
        return url
    }
}
