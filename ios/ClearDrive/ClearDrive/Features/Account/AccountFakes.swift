//
//  AccountFakes.swift
//  ClearDrive
//
//  DEBUG only: a server, a Keychain and an Apple in memory, for tests and pictures.
//

#if DEBUG
import AuthenticationServices
import Foundation

final class FakeAccountServer: AccountServing, @unchecked Sendable {
    var accounts: [String: (sealed: Data, info: AccountBackupInfo)?] = [:]
    var sessions: [String: String] = [:]
    var usedChallenges: Set<String> = []
    var asked: [String] = []
    var maxBytes = 25 * 1024 * 1024
    var fails: AccountProblem?
    /// Only these questions fail. Nil fails all.
    var failing: Set<String>?
    /// Never answers this question.
    var hangs: String?
    var count = 0
    var date = Date(timeIntervalSince1970: 1_796_000_000)
    /// The time now, instead of `date`.
    var clock: (() -> Date)?
    /// How long an answer takes.
    var delay = Duration.zero
    nonisolated deinit {}

    private func ask(_ what: String) async throws {
        asked.append(what)
        if delay > .zero { try await Task.sleep(for: delay) }
        if hangs == what { try await Task.sleep(for: .seconds(3600)) }
        if let fails, failing?.contains(what) ?? true { throw fails }
    }

    private func user(_ session: String) throws -> String {
        guard let user = sessions[session] else { throw AccountProblem.signedOut }
        return user
    }

    func challenge() async throws -> String {
        try await ask("challenge")
        count += 1
        return "challenge-\(count)"
    }

    /// A fake token's user is the challenge's holder: "a.<claims>.sig" with a nonce and a sub.
    func signIn(identityToken: String, challenge: String) async throws -> AccountSession {
        try await ask("signIn")
        guard usedChallenges.insert(challenge).inserted, BackupSeal.nonce(inToken: identityToken) == BackupSeal.hash(challenge) else { throw AccountProblem.refused }
        let user = Self.claim("sub", identityToken) ?? ""
        let isNew = accounts[user] == nil
        if isNew { accounts.updateValue(nil, forKey: user) }
        count += 1
        sessions["session-\(count)"] = user
        return AccountSession(session: "session-\(count)", expires_at: 0, is_new: isNew)
    }

    func info(_ session: String) async throws -> AccountInfo {
        try await ask("info")
        return AccountInfo(backup: accounts[try user(session)]??.info, max_bytes: maxBytes)
    }

    func load(_ session: String) async throws -> Data {
        try await ask("load")
        guard let sealed = accounts[try user(session)]??.sealed else { throw AccountProblem.noBackup }
        return sealed
    }

    func save(_ sealed: Data, replacing: String?, _ session: String) async throws -> AccountBackupInfo {
        try await ask("save")
        let user = try user(session)
        guard sealed.count <= maxBytes else { throw AccountProblem.tooLarge(max: maxBytes) }
        guard accounts[user]??.info.revision == replacing else { throw AccountProblem.anotherBackup }
        count += 1
        let info = AccountBackupInfo(bytes: sealed.count, revision: "r\(count)", saved_at: (clock?() ?? date).timeIntervalSince1970)
        accounts.updateValue((sealed, info), forKey: user)
        return info
    }

    func deleteBackup(_ session: String) async throws {
        try await ask("deleteBackup")
        accounts.updateValue(nil, forKey: try user(session))
    }

    func signOut(_ session: String) async throws {
        try await ask("signOut")
        sessions[session] = nil
    }

    func deleteAccount(_ session: String) async throws {
        try await ask("deleteAccount")
        let user = try user(session)
        accounts.removeValue(forKey: user)
        sessions = sessions.filter { $0.value != user }
    }

    static func token(challenge: String, user: String = "user-1", nonce: String? = nil) -> String {
        let claims = JSONValue.object(["nonce": .string(nonce ?? BackupSeal.hash(challenge)), "sub": .string(user)])
        return "e30." + (try! claims.data()).base64EncodedString().replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_") + ".sig"
    }

    private static func claim(_ name: String, _ token: String) -> String? {
        var body = token.split(separator: ".")[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        body += String(repeating: "=", count: (4 - body.count % 4) % 4)
        return Data(base64Encoded: body).flatMap { try? JSONValue.parse($0) }?[name]?.string
    }
}

final class MemorySecrets: AccountSecrets {
    var items: [SecretItem: Data] = [:]
    nonisolated deinit {}
    var fails = false

    private func check() throws { if fails { throw KeychainProblem.status(errSecInteractionNotAllowed) } }

    func read(_ item: SecretItem) throws -> Data? { try check(); return items[item] }
    func write(_ data: Data, _ item: SecretItem) throws { try check(); items[item] = data }
    func remove(_ item: SecretItem) throws { try check(); items[item] = nil }
    func keys() throws -> [String: Data] {
        try check()
        return items.reduce(into: [:]) { out, item in if case .key(let id) = item.key { out[id] = item.value } }
    }
}

final class FakeCredentials: CredentialChecking, @unchecked Sendable {
    var state = ASAuthorizationAppleIDProvider.CredentialState.authorized
    var fails = false
    nonisolated deinit {}

    func state(for user: String) async throws -> ASAuthorizationAppleIDProvider.CredentialState {
        if fails { throw ASAuthorizationError(.failed) }
        return state
    }
}
#endif
