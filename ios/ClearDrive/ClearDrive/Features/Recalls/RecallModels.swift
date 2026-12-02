//
//  RecallModels.swift
//  ClearDrive
//
//  What the server's GET /recalls sends, and what the phone keeps. NHTSA recalls are issued
//  per make, model and model year. They say nothing about one car.
//

import Foundation

/// One recall record, text as NHTSA wrote it.
nonisolated struct RecallRecord: Codable, Equatable, Sendable, Identifiable {
    var id: String { campaign ?? "\(component ?? "")|\(summary ?? "")|\(reportDate ?? "")" }
    let campaign: String?
    let component: String?
    let summary: String?
    let consequence: String?
    let remedy: String?
    let reportDate: String?
    let manufacturer: String?

    /// NHTSA writes the day first: "25/09/2024". Anything else is shown as it was sent.
    var reportDateText: String? {
        guard let reportDate, !reportDate.isEmpty else { return nil }
        let parts = reportDate.split(separator: "/").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard parts.count == 3, (1...31).contains(parts[0]), (1...12).contains(parts[1]), parts[2] > 1900,
              let date = calendar.date(from: DateComponents(year: parts[2], month: parts[1], day: parts[0])),
              calendar.component(.day, from: date) == parts[0] else { return reportDate }
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = .gmt
        return date.formatted(style)
    }

    enum CodingKeys: String, CodingKey {
        case campaign = "NHTSACampaignNumber"
        case component = "Component"
        case summary = "Summary"
        case consequence = "Consequence"
        case remedy = "Remedy"
        case reportDate = "ReportReceivedDate"
        case manufacturer = "Manufacturer"
    }
}

/// An answer the server got from NHTSA, with when and from where.
nonisolated struct RecallsSnapshot: Codable, Equatable, Sendable {
    var make: String
    var model: String
    var year: String
    var source: String
    var retrievedAt: Date
    var records: [RecallRecord]
}

/// The wire shape. `results` is null when the server could not ask NHTSA.
nonisolated struct RecallsWire: Decodable, Sendable {
    let status: String
    let source: String?
    let retrievedAt: String?
    let count: Int?
    let results: [RecallRecord]?
    let reason: String?

    enum CodingKeys: String, CodingKey {
        case status, source, count, results, reason
        case retrievedAt = "retrieved_at"
    }
}

nonisolated enum RecallsOutcome: Equatable, Sendable {
    case answered(RecallsSnapshot)
    /// Any failure: no network, server without the endpoint, bad answer, NHTSA down.
    case unavailable
    /// NHTSA answered that it has nothing filed under this make, model and year.
    case noneUnderThisName
}

/// What the screen shows.
nonisolated enum RecallsState: Equatable, Sendable {
    case loading
    /// NHTSA lists none for this model and year.
    case none(RecallsSnapshot)
    case list(RecallsSnapshot)
    case couldNotCheck(Reason)
    /// The last saved answer, shown because a fresh one could not be had.
    case offline(RecallsSnapshot)

    enum Reason: Equatable, Sendable {
        case unreachable
        case missingDetails
        case noneUnderThisName
    }
}
