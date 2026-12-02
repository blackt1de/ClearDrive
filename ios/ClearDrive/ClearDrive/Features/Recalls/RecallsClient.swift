//
//  RecallsClient.swift
//  ClearDrive
//
//  Asks the ClearDrive server for the recalls NHTSA issued for a model and year, and keeps
//  the last real answer per car. Only a well-formed answer from NHTSA counts. A failure is
//  never turned into "none issued".
//

import Foundation

nonisolated protocol RecallsFetching: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: RecallsFetching {}

nonisolated struct RecallsClient: Sendable {
    let baseURL: @Sendable () -> String
    let fetcher: any RecallsFetching
    var now: @Sendable () -> Date = { Date() }

    /// Same address the rest of the app uses.
    static let defaultBaseURL: @Sendable () -> String = {
        ServerAddress.current()
    }

    init(baseURL: @escaping @Sendable () -> String = RecallsClient.defaultBaseURL,
         fetcher: any RecallsFetching = RecallsClient.makeSession(),
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.baseURL = baseURL
        self.fetcher = fetcher
        self.now = now
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 20
        return URLSession(configuration: configuration)
    }

    func request(make: String, model: String, year: String) -> URLRequest? {
        guard var parts = URLComponents(string: baseURL() + "/recalls") else { return nil }
        parts.queryItems = [
            URLQueryItem(name: "make", value: make),
            URLQueryItem(name: "model", value: model),
            URLQueryItem(name: "year", value: year),
        ]
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }

    func fetch(make: String, model: String, year: String) async -> RecallsOutcome {
        guard let request = request(make: make, model: model, year: year) else { return .unavailable }
        do {
            let (data, response) = try await fetcher.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return .unavailable }
            return Self.interpret(data, make: make, model: model, year: year, fallbackDate: now())
        } catch {
            return .unavailable
        }
    }

    /// Only status "ok" with a results list that matches its count is an answer.
    static func interpret(_ data: Data, make: String, model: String, year: String, fallbackDate: Date) -> RecallsOutcome {
        guard let wire = try? JSONDecoder().decode(RecallsWire.self, from: data) else { return .unavailable }
        if wire.status == "unavailable", wire.reason == "none_under_this_name" { return .noneUnderThisName }
        guard wire.status == "ok",
              let results = wire.results,
              wire.count == results.count
        else { return .unavailable }
        return .answered(RecallsSnapshot(
            make: make, model: model, year: year,
            source: wire.source ?? "NHTSA",
            retrievedAt: wire.retrievedAt.flatMap(parseDate) ?? fallbackDate,
            records: results))
    }

    static func parseDate(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }
}

/// The last real answer for each car, in one file.
nonisolated struct RecallsCache: Sendable {
    let url: URL

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.url = base.appending(path: "recalls-cache.json")
    }

    func snapshot(carID: String, make: String, model: String, year: String) -> RecallsSnapshot? {
        guard let snapshot = all()[carID],
              snapshot.make.caseInsensitiveCompare(make) == .orderedSame,
              snapshot.model.caseInsensitiveCompare(model) == .orderedSame,
              snapshot.year == year
        else { return nil }
        return snapshot
    }

    func save(_ snapshot: RecallsSnapshot, carID: String) {
        var entries = all()
        entries[carID] = snapshot
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    func remove(carID: String) {
        var entries = all()
        guard entries.removeValue(forKey: carID) != nil, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func all() -> [String: RecallsSnapshot] {
        guard let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([String: RecallsSnapshot].self, from: data)
        else {
            if FileManager.default.fileExists(atPath: url.path) { _ = try? SetAsideFile.move(url) }
            return [:]
        }
        return entries
    }
}
