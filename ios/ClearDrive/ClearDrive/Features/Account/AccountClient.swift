//
//  AccountClient.swift
//  ClearDrive
//
//  The accounts server's few questions. https only, nothing cached, no cookies, and a redirect is
//  never followed, so the session only ever goes to the address in the app.
//

import Foundation

nonisolated struct AccountBackupInfo: Codable, Equatable, Sendable {
    let bytes: Int
    let revision: String
    let saved_at: Double

    var date: Date { Date(timeIntervalSince1970: saved_at) }
}

nonisolated struct AccountInfo: Codable, Equatable, Sendable {
    let backup: AccountBackupInfo?
    let max_bytes: Int
}

nonisolated struct AccountSession: Codable, Equatable, Sendable {
    let session: String
    let expires_at: Double
    let is_new: Bool
}

protocol AccountServing: Sendable {
    func challenge() async throws -> String
    func signIn(identityToken: String, challenge: String) async throws -> AccountSession
    func info(_ session: String) async throws -> AccountInfo
    func load(_ session: String) async throws -> Data
    /// `replacing` is the revision of the backup this one takes the place of, nil when there is none.
    func save(_ sealed: Data, replacing: String?, _ session: String) async throws -> AccountBackupInfo
    func deleteBackup(_ session: String) async throws
    func signOut(_ session: String) async throws
    func deleteAccount(_ session: String) async throws
}

nonisolated enum AccountProblem: Error, Equatable {
    /// No connection, or no answer.
    case offline
    /// The server is there but accounts are not working now.
    case unavailable
    case signedOut
    /// Apple's answer was not accepted.
    case refused
    case tooLarge(max: Int)
    case anotherBackup, noBackup, tooMany, full
}

nonisolated struct AccountClient: AccountServing {
    let server: URL
    let session: URLSession

    /// Larger than any backup the server takes.
    private static let largestAnswer = 64 * 1024 * 1024

    init(server: URL, configuration: URLSessionConfiguration = .ephemeral) {
        self.server = server
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    func challenge() async throws -> String {
        struct Answer: Decodable { let challenge: String }
        return try await decoded(Answer.self, ask("POST", "account/challenge")).challenge
    }

    func signIn(identityToken: String, challenge: String) async throws -> AccountSession {
        let body = try JSONEncoder().encode(["identity_token": identityToken, "challenge": challenge])
        return try await decoded(AccountSession.self, ask("POST", "account/sign-in", body: body, type: "application/json"))
    }

    func info(_ session: String) async throws -> AccountInfo { try await decoded(AccountInfo.self, ask("GET", "account", session)) }
    func load(_ session: String) async throws -> Data { try await ask("GET", "account/backup", session) }

    func save(_ sealed: Data, replacing: String?, _ session: String) async throws -> AccountBackupInfo {
        let match = replacing.map { ("If-Match", "\"\($0)\"") } ?? ("If-None-Match", "*")
        return try await decoded(AccountBackupInfo.self, ask("PUT", "account/backup", session, body: sealed, type: "application/octet-stream", header: match))
    }

    func deleteBackup(_ session: String) async throws { _ = try await ask("DELETE", "account/backup", session) }
    func signOut(_ session: String) async throws { _ = try await ask("POST", "account/sign-out", session) }
    func deleteAccount(_ session: String) async throws { _ = try await ask("DELETE", "account", session) }

    private func decoded<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw AccountProblem.unavailable }
    }

    private func ask(_ method: String, _ path: String, _ token: String? = nil, body: Data? = nil, type: String? = nil,
                     header: (String, String)? = nil) async throws -> Data {
        var request = URLRequest(url: server.appending(path: path))
        request.httpMethod = method
        request.httpBody = body
        if let type { request.setValue(type, forHTTPHeaderField: "Content-Type") }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let header { request.setValue(header.1, forHTTPHeaderField: header.0) }
        if let body, body.count > 1024 * 1024 { request.timeoutInterval = 180 }

        let data: Data, answer: URLResponse
        do { (data, answer) = try await session.data(for: request) } catch {
            if Task.isCancelled { throw CancellationError() }
            throw AccountProblem.offline
        }
        switch (answer as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300:
            guard data.count <= Self.largestAnswer else { throw AccountProblem.unavailable }
            return data
        case 400 where path == "account/sign-in": throw AccountProblem.refused
        case 401: throw path == "account/sign-in" ? AccountProblem.refused : .signedOut
        case 404 where path == "account/backup": throw AccountProblem.noBackup
        case 412: throw AccountProblem.anotherBackup
        case 413: throw AccountProblem.tooLarge(max: 0)
        case 429: throw AccountProblem.tooMany
        case 507: throw AccountProblem.full
        default: throw AccountProblem.unavailable
        }
    }
}

/// Stands where a server would be while accounts are off.
nonisolated struct NoAccountServer: AccountServing {
    func challenge() async throws -> String { throw AccountProblem.unavailable }
    func signIn(identityToken: String, challenge: String) async throws -> AccountSession { throw AccountProblem.unavailable }
    func info(_ session: String) async throws -> AccountInfo { throw AccountProblem.unavailable }
    func load(_ session: String) async throws -> Data { throw AccountProblem.unavailable }
    func save(_ sealed: Data, replacing: String?, _ session: String) async throws -> AccountBackupInfo { throw AccountProblem.unavailable }
    func deleteBackup(_ session: String) async throws { throw AccountProblem.unavailable }
    func signOut(_ session: String) async throws { throw AccountProblem.unavailable }
    func deleteAccount(_ session: String) async throws { throw AccountProblem.unavailable }
}
