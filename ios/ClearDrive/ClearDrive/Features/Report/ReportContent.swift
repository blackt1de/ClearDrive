//
//  ReportContent.swift
//  ClearDrive
//
//  What goes on the mechanic's report, as plain blocks. Server text goes in exactly as
//  stored: never rephrased, never shortened, never dropped. What is missing says
//  Unavailable. Nothing here claims anything was fixed or ruled out.
//

import Foundation

nonisolated struct ReportOptions: Equatable, Sendable {
    /// Off unless the owner turns it on.
    var includeVIN = false
    /// A bundled sample car. Scans marked synthetic are labeled without this.
    var isSample = false
    /// Decides the date format only; tests pass a fixed locale and zone.
    var locale: Locale = .current
    var timeZone: TimeZone = .current
}

nonisolated enum ReportBlock: Equatable, Sendable {
    case title(String)
    /// The large verdict words.
    case verdict(String)
    /// Bold label then value on one line: "Car: ...".
    case pair(label: String, value: String)
    case heading(String)
    /// Text as stored. Line breaks kept.
    case paragraph(String)
    case bullet(String)
    /// A boxed note, such as the sample label.
    case notice(String)
    case footnote(String)

    /// Every character the block puts on the page, as one string.
    var text: String {
        switch self {
        case .title(let s), .verdict(let s), .heading(let s), .paragraph(let s),
             .bullet(let s), .notice(let s), .footnote(let s): return s
        case .pair(let label, let value): return "\(label): \(value)"
        }
    }
}

enum MechanicReport {
    static let unavailable = "Unavailable"
    static let sampleLabel = "SAMPLE. Synthetic data, not a real vehicle scan."
    /// On every page of the sample car's report.
    static let sampleFooter = "Sample, not a real car"
    static let vinLeftOut = "not included in this report"
    static let closing = "Prepared by ClearDrive from one scan. It lists what the car reported and what the scan could not check. It is not a diagnosis or a repair order."

    /// The server's twelve sections, in the order the app shows them, with the title each has.
    static func sections(of result: ScanResult) -> [(title: String, text: String?)] {
        [
            ("What is happening", result.dontPanic),
            ("Likely causes", result.likelyCauses),
            ("What you might notice", result.symptoms),
            ("If this is ignored", result.ifIgnored),
            ("Quick checks", result.quickChecks),
            ("Do it yourself", result.diyFix),
            ("When to see a mechanic", result.urgency),
            ("Estimated repair cost", result.repairCost),
            ("Service notes", result.serviceRecommendations),
            ("Known issues", result.knownIssues),
            ("What other owners report", result.ownerReports),
            ("What the verdict means", result.safetyMeaning),
        ]
    }

    private static func present(_ text: String?) -> String? {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    static func date(_ date: Date, _ options: ReportOptions) -> String {
        var style = Date.FormatStyle(date: .long, time: .shortened, locale: options.locale, timeZone: options.timeZone)
        style.locale = options.locale
        return date.formatted(style)
    }

    static func blocks(for result: ScanResult, options: ReportOptions = ReportOptions()) -> [ReportBlock] {
        var out: [ReportBlock] = []
        out.append(.title("ClearDrive report for your mechanic"))
        if result.isSynthetic || options.isSample { out.append(.notice(sampleLabel)) }

        // Who and when
        let vehicle = result.vehicle
        out.append(.pair(label: "Car", value: present(vehicle.displayName) ?? unavailable))
        out.append(.pair(label: "Scanned", value: date(result.timestamp, options)))
        if options.includeVIN {
            out.append(.pair(label: "VIN", value: present(vehicle.vin) ?? unavailable))
        } else {
            out.append(.pair(label: "VIN", value: vinLeftOut))
        }
        out.append(.pair(label: "Engine", value: present(vehicle.engine) ?? present(result.engine) ?? unavailable))
        out.append(.pair(label: "Mileage reported", value: result.mileage.map { $0.formatted(.number.locale(options.locale)) + " mi" } ?? unavailable))

        // Verdict
        out.append(.heading("Verdict"))
        out.append(.verdict(result.safetyRating.title))
        if result.safetyRating == .insufficientData {
            out.append(.paragraph(ScanResult.noVerdictNote + " " + ScanResult.notAllClearNote))
        }
        out.append(.pair(label: "Meaning", value: present(result.safetyMeaning) ?? unavailable))

        // Codes as the car reported them
        out.append(.heading("Codes as reported"))
        if result.codes.isEmpty {
            // Codes that could not be read must not read as "no codes".
            let note = !ScanPair.couldLook(result)
                ? "\(unavailable). This scan could not confirm whether the car has stored codes."
                : "No codes were reported in this scan."
            out.append(.paragraph(note))
        } else {
            for code in result.codes {
                var line = code.code
                if !code.description.isEmpty { line += " - " + code.description }
                if let severity = code.severity, !severity.isEmpty { line += " (" + severity + ")" }
                out.append(.bullet(line))
            }
        }
        for note in result.codeStatus {
            out.append(.bullet("\(note.rule): \(note.conclusion)"))
        }
        for definition in result.codeDefinitions where !definition.description.isEmpty {
            var line = "\(definition.code): \(definition.description) (source: \(definition.source))"
            if let caveat = definition.caveat, !caveat.isEmpty { line += " " + caveat }
            out.append(.bullet(line))
        }

        // Checks
        if !result.recommendedChecks.isEmpty {
            out.append(.heading("Checks the scan suggests"))
            result.recommendedChecks.forEach { out.append(.bullet($0)) }
        }

        // What was and was not checked
        out.append(.heading("What was checked"))
        out.append(.pair(label: "Engine speed (rpm)", value: result.rpm.map(String.init) ?? unavailable))
        out.append(.pair(label: "Vehicle speed", value: result.speed.map { "\($0) mph" } ?? unavailable))
        out.append(.pair(label: "Coolant temperature", value: result.coolantTemp.map { "\($0) \u{00B0}F" } ?? unavailable))
        out.append(.pair(label: "Read through", value: present(result.obdSource) ?? unavailable))
        out.append(.pair(label: "Sources", value: result.dataSources.isEmpty ? unavailable : result.dataSources.joined(separator: ", ")))

        out.append(.heading("What was not checked"))
        if result.notAssessed.isEmpty && result.capabilityLimitations.isEmpty {
            out.append(.paragraph("The scan listed no gaps."))
        } else {
            for item in result.notAssessed {
                var line = item.reason
                if !item.missing.isEmpty { line += " Missing: " + item.missing.joined(separator: ", ") + "." }
                out.append(.bullet(line))
            }
            result.capabilityLimitations.forEach { out.append(.bullet($0)) }
        }

        // The scan's own words, all twelve, as sent.
        out.append(.heading("The scan's own words"))
        out.append(.footnote("Text from the ClearDrive server, shown as it was received."))
        var missing: [String] = []
        for section in sections(of: result) {
            if let text = present(section.text) {
                out.append(.heading(section.title))
                out.append(.paragraph(text))
            } else {
                missing.append(section.title)
            }
        }
        if !missing.isEmpty {
            out.append(.pair(label: "Unavailable in this scan", value: missing.joined(separator: ", ")))
        }

        out.append(.footnote(closing))
        return out
    }

    /// File name that does not carry the VIN.
    static func fileName(for result: ScanResult, options: ReportOptions = ReportOptions()) -> String {
        let car = result.vehicle.displayName
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: "-")
        var day = Date.FormatStyle(date: .numeric, time: .omitted, locale: Locale(identifier: "en_US_POSIX"), timeZone: options.timeZone)
        day.locale = Locale(identifier: "en_US_POSIX")
        let stamp = Calendar(identifier: .gregorian).dateComponents(in: options.timeZone, from: result.timestamp)
        let date = String(format: "%04d-%02d-%02d", stamp.year ?? 0, stamp.month ?? 0, stamp.day ?? 0)
        let prefix = (result.isSynthetic || options.isSample) ? "Sample-" : ""
        return "\(prefix)ClearDrive-\(car.isEmpty ? "report" : car)-\(date).pdf"
    }
}
