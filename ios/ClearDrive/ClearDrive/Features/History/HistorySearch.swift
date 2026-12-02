//
//  HistorySearch.swift
//  ClearDrive
//
//  Finding stored scans by car, code, word and verdict. It reads what is stored and never
//  changes it: what comes back is the same scans, fewer of them.
//

import Foundation

struct HistoryQuery: Equatable {
    /// What was typed. Every word of it has to be found.
    var text = ""
    /// A car's id from `HistoryCars.all`.
    var car: String?
    var rating: SafetyRating?

    var isEmpty: Bool { HistorySearch.words(text).isEmpty && car == nil && rating == nil }
}

/// Why a scan was found, so a row can show it.
struct HistoryMatch: Identifiable {
    enum Reason: Equatable {
        case car
        case code(String)
        case verdict
        /// The text a word was found in, as stored.
        case text(String)
    }

    let scan: ScanResult
    let reasons: [Reason]
    var id: UUID { scan.id }
}

struct HistoryMonth: Identifiable {
    /// The first moment of the month.
    let start: Date
    /// Newest first.
    let matches: [HistoryMatch]
    var id: Date { start }

    /// The year is said when it is not this one.
    func title(now: Date = .now, calendar: Calendar = .current, locale: Locale = .current) -> String {
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.wide)
        if !calendar.isDate(start, equalTo: now, toGranularity: .year) { style = style.year() }
        return start.formatted(style)
    }
}

enum HistorySearch {
    /// Newest first.
    static func find(_ query: HistoryQuery, in scans: [ScanResult]) -> [HistoryMatch] {
        let wanted = words(query.text)
        let ofCar: Set<UUID>? = query.car.map { id in Set(HistoryCars.all(in: scans).first { $0.id == id }?.scans ?? []) }
        return HistoryCars.newestFirst(scans).compactMap { scan in
            if let ofCar, !ofCar.contains(scan.id) { return nil }
            if let rating = query.rating, scan.safetyRating != rating { return nil }
            guard let reasons = reasons(wanted, scan) else { return nil }
            return HistoryMatch(scan: scan, reasons: reasons)
        }
    }

    /// Newest month first.
    static func months(_ matches: [HistoryMatch], calendar: Calendar = .current) -> [HistoryMonth] {
        let groups = Dictionary(grouping: matches) { calendar.dateInterval(of: .month, for: $0.scan.timestamp)?.start ?? $0.scan.timestamp }
        return groups
            .map { HistoryMonth(start: $0.key, matches: $0.value) }
            .sorted { $0.start > $1.start }
    }

    // MARK: Words

    /// Lowercase, without accents, split at anything that is not a letter or a number.
    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
            .split { !($0.isLetter || $0.isNumber) }
            .map(String.init)
    }

    /// Every wanted word begins a word of the text, so "ok" is not found in "smoke".
    static func has(_ wanted: String, in text: String) -> Bool { words(text).contains { $0.hasPrefix(wanted) } }

    /// Nil when a wanted word is nowhere in the scan. Empty when nothing was wanted.
    private static func reasons(_ wanted: [String], _ scan: ScanResult) -> [HistoryMatch.Reason]? {
        guard !wanted.isEmpty else { return [] }
        var found: [HistoryMatch.Reason] = []
        func note(_ reason: HistoryMatch.Reason) { if !found.contains(reason) { found.append(reason) } }
        for word in wanted {
            var isFound = false
            if has(word, in: scan.vehicle.displayName) || (word.count >= 4 && HistoryCars.vin(scan.vehicle)?.lowercased().contains(word) == true) {
                note(.car)
                isFound = true
            }
            for code in scan.codes where code.code.lowercased().hasPrefix(word) {
                note(.code(code.code))
                isFound = true
            }
            if has(word, in: scan.safetyRating.title) {
                note(.verdict)
                isFound = true
            }
            if let text = texts(scan).first(where: { has(word, in: $0) }) {
                if !isFound { note(.text(text)) }
                isFound = true
            }
            guard isFound else { return nil }
        }
        return found
    }

    /// Everything the report says, as stored.
    static func texts(_ scan: ScanResult) -> [String] {
        var texts = [scan.safetyMeaning, scan.dontPanic, scan.likelyCauses, scan.symptoms, scan.ifIgnored, scan.quickChecks, scan.diyFix,
                     scan.urgency, scan.repairCost, scan.serviceRecommendations, scan.knownIssues, scan.ownerReports].compactMap { $0 }
        texts += scan.codes.map(\.description)
        texts += scan.codeDefinitions.flatMap { [$0.description, $0.caveat ?? ""] }
        texts += scan.differential.flatMap { [$0.conclusion] + $0.evidence.map(\.restatement) + $0.nextChecks }
        texts += scan.codeStatus.map(\.conclusion) + scan.recommendedChecks
        texts += scan.notAssessed.flatMap { [$0.reason] + $0.missing } + scan.capabilityLimitations
        texts += [scan.vehicle.engine, scan.engine].compactMap { $0 }
        return texts.filter { !$0.isEmpty }
    }
}
