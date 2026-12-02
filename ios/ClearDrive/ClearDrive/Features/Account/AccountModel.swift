//
//  AccountModel.swift
//  ClearDrive
//
//  Signing in, the one backup an account holds, and taking it all away again.
//

import AuthenticationServices
import Foundation

/// Asks Apple whether the person still lets ClearDrive use their Apple Account.
protocol CredentialChecking: Sendable {
    func state(for user: String) async throws -> ASAuthorizationAppleIDProvider.CredentialState
}

nonisolated struct AppleCredentialCheck: CredentialChecking {
    func state(for user: String) async throws -> ASAuthorizationAppleIDProvider.CredentialState {
        try await ASAuthorizationAppleIDProvider().credentialState(forUserID: user)
    }
}

@MainActor @Observable final class AccountModel {
    enum Busy: Equatable { case signingIn, backingUp, restoring, deleting }

    /// What the server has.
    enum Saved: Equatable { case unknown, nothing, backup(AccountBackupInfo), unavailable(AccountProblem) }

    /// Something to say, or to ask.
    enum Notice: Equatable {
        case problem(AccountProblem), cancelled, appleFailed, keychain
        /// Apple says this person no longer uses their Apple Account here.
        case revoked
        /// Another phone saved since this one last did.
        case anotherBackup(AccountBackupInfo)
        case tooLarge(bytes: Int, max: Int)
        case saved, backupDeleted, accountDeleted
        case damaged
    }

    let isConfigured: Bool
    /// The test account: nothing leaves this phone, and every screen says so.
    let isTest: Bool
    private(set) var isSignedIn = false
    private(set) var saved = Saved.unknown
    private(set) var busy: Busy?
    var notice: Notice?
    /// A backup came down and its key is not on this phone. Waits for a recovery code.
    var waitingForCode: Data?

    private let client: any AccountServing
    private let secrets: any AccountSecrets
    private let credentials: any CredentialChecking
    let apple: any AppleAsking
    private let defaults: UserDefaults
    private(set) var challenge: String?

    static let installedKey = "accountInstalled", revisionKey = "accountBackupRevision", keyIDKey = "accountBackupKey"

    init(isConfigured: Bool, client: any AccountServing, secrets: any AccountSecrets, credentials: any CredentialChecking = AppleCredentialCheck(),
         defaults: UserDefaults = .standard, apple: (any AppleAsking)? = nil, isTest: Bool = false) {
        self.isConfigured = isConfigured
        self.isTest = isTest
        self.apple = apple ?? AppleSheet()
        self.client = client
        self.secrets = secrets
        self.credentials = credentials
        self.defaults = defaults
        guard isConfigured else { return }
        // The Keychain outlives the app. A fresh install does not start signed in.
        if !defaults.bool(forKey: Self.installedKey) {
            forget()
            forgetBackup()
            defaults.set(true, forKey: Self.installedKey)
        }
        isSignedIn = session != nil
    }

    nonisolated deinit {}

    private var session: String? { (try? secrets.read(.session)).flatMap { String(data: $0, encoding: .utf8) } }

    // MARK: Signing in

    /// A challenge from the server, before the button is used.
    func prepare() async {
        guard isConfigured, !isSignedIn, challenge == nil else { return }
        do {
            challenge = try await client.challenge()
            if notice?.isConnection == true { notice = nil }
        } catch { notice = .problem(error as? AccountProblem ?? .unavailable) }
    }

    /// Neither a name nor an email is asked for.
    func configure(_ request: ASAuthorizationAppleIDRequest) {
        request.requestedScopes = []
        request.nonce = challenge.map(BackupSeal.hash)
    }

    /// Apple's button: a challenge if there is none yet, Apple's sheet, then the server.
    func startSignIn() async {
        guard isConfigured, !isSignedIn, busy == nil else { return }
        busy = .signingIn
        notice = nil
        if challenge == nil { await prepare() }
        guard challenge != nil else { busy = nil; return }
        do {
            let answer = try await apple.ask(configure)
            await open(token: answer.token, user: answer.user)
        } catch {
            notice = (error as? ASAuthorizationError)?.code == .canceled ? .cancelled : .appleFailed
        }
        busy = nil
    }

    func signIn(token: String, user: String) async {
        guard isConfigured, busy == nil, challenge != nil else { return }
        busy = .signingIn
        defer { busy = nil }
        await open(token: token, user: user)
    }

    private func open(token: String, user: String) async {
        guard let challenge else { return }
        // Used once, whatever comes of it.
        self.challenge = nil
        // A token made for anything but this request never leaves the phone.
        guard BackupSeal.nonce(inToken: token) == BackupSeal.hash(challenge) else {
            return await prepare(keeping: .problem(.refused))
        }
        do {
            let opened = try await client.signIn(identityToken: token, challenge: challenge)
            do {
                try secrets.write(Data(opened.session.utf8), .session)
                try secrets.write(Data(user.utf8), .appleUser)
            } catch {
                forget()
                try? await client.signOut(opened.session)
                notice = .keychain
                return
            }
            isSignedIn = true
            notice = nil
            await refresh()
        } catch {
            await prepare(keeping: .problem(error as? AccountProblem ?? .unavailable))
        }
    }

    private func prepare(keeping kept: Notice) async {
        notice = kept
        await prepare()
        notice = kept
    }

    /// Asks the server again for whatever this screen is about.
    func lookAgain() async {
        guard busy == nil else { return }
        if isSignedIn {
            saved = .unknown
            await refresh()
        } else {
            challenge = nil
            await prepare()
        }
    }

    /// At launch, and when Apple says something changed. Signs out when Apple no longer knows
    /// this person here. No answer changes nothing.
    func checkCredential() async {
        guard isConfigured, isSignedIn, let user = (try? secrets.read(.appleUser)).flatMap({ String(data: $0, encoding: .utf8) }),
              let state = try? await credentials.state(for: user), state != .authorized else { return }
        await signOut()
        notice = .revoked
    }

    func signOut() async {
        let old = session
        forget()
        forgetBackup()
        if let old { try? await client.signOut(old) }
    }

    /// Nothing of the sign-in left here. The backup keys stay: without them a backup is lost.
    private func forget() {
        try? secrets.remove(.session)
        try? secrets.remove(.appleUser)
        loaded = nil
        isSignedIn = false
        saved = .unknown
        challenge = nil
        waitingForCode = nil
        notice = nil
    }

    /// Which backup and key this phone last used.
    private func forgetBackup() {
        defaults.removeObject(forKey: Self.revisionKey)
        defaults.removeObject(forKey: Self.keyIDKey)
    }

    // MARK: The backup

    func refresh() async {
        guard isConfigured, let session else { return }
        do {
            let info = try await client.info(session)
            saved = info.backup.map(Saved.backup) ?? .nothing
            limit = info.max_bytes
        } catch {
            let problem = error as? AccountProblem ?? .unavailable
            if problem == .signedOut { endSession() } else { saved = .unavailable(problem) }
        }
    }

    private var limit = 25 * 1024 * 1024

    /// The server no longer knows this session.
    private func endSession() {
        forget()
        notice = .problem(.signedOut)
    }

    /// Locks the backup on this phone and sends it. `replacing` is the answer to `anotherBackup`.
    func backUp(_ file: Data, replacing: AccountBackupInfo? = nil) async {
        await work(.backingUp) { session in
            let sealed = try BackupSeal.seal(file, with: try key())
            let info = try await client.info(session)
            limit = info.max_bytes
            saved = info.backup.map(Saved.backup) ?? .nothing
            guard sealed.count <= info.max_bytes else { notice = .tooLarge(bytes: sealed.count, max: info.max_bytes); return }
            let own = defaults.string(forKey: Self.revisionKey)
            if let there = info.backup, there.revision != own, there.revision != replacing?.revision { notice = .anotherBackup(there); return }
            let stored = try await client.save(sealed, replacing: info.backup?.revision, session)
            defaults.set(stored.revision, forKey: Self.revisionKey)
            defaults.set(try BackupSeal.keyID(of: sealed), forKey: Self.keyIDKey)
            saved = .backup(stored)
            notice = .saved
        }
    }

    /// The backup that came down, until it has been restored.
    private var loaded: (revision: String, key: String)?

    /// The backup, unlocked. Nil when it could not be, or when a recovery code is needed first.
    func load() async -> BackupArchive? {
        var archive: BackupArchive?
        waitingForCode = nil
        await work(.restoring) { session in
            guard let info = try await client.info(session).backup else { throw AccountProblem.noBackup }
            saved = .backup(info)
            let sealed = try await client.load(session)
            loaded = (info.revision, try BackupSeal.keyID(of: sealed))
            do { archive = try BackupArchive(file: BackupSeal.open(sealed, with: try secrets.keys())) }
            catch BackupSeal.Problem.keyMissing { waitingForCode = sealed }
        }
        return archive
    }

    /// Unlocks the waiting backup with a recovery code, and keeps the key.
    func unlock(withCode code: String) throws -> BackupArchive {
        guard let sealed = waitingForCode else { throw BackupSeal.Problem.notSealed }
        let key = try BackupSeal.key(fromCode: code), id = BackupSeal.id(of: key)
        guard try BackupSeal.keyID(of: sealed) == id else { throw BackupSeal.Problem.codeForAnother }
        let archive = try BackupArchive(file: BackupSeal.open(sealed, with: [id: key]))
        try secrets.write(key, .key(id))
        waitingForCode = nil
        return archive
    }

    /// What came down is on this phone now, so the next backup may take its place, with its key.
    func didRestore() {
        guard let loaded else { return }
        defaults.set(loaded.revision, forKey: Self.revisionKey)
        defaults.set(loaded.key, forKey: Self.keyIDKey)
        self.loaded = nil
    }

    /// The key new backups are locked with: one this person already has, or a new one.
    private func key() throws -> Data {
        let keys = try secrets.keys().filter { $0.value.count == 32 }
        // The one used before, so a recovery code already written down still opens it.
        if let used = defaults.string(forKey: Self.keyIDKey), let key = keys[used] { return key }
        if let known = keys.min(by: { $0.key < $1.key }) { return known.value }
        let key = BackupSeal.newKey()
        try secrets.write(key, .key(BackupSeal.id(of: key)))
        return key
    }

    func recoveryCode() throws -> String { BackupSeal.recoveryCode(try key()) }

    func deleteBackup() async {
        await work(.deleting) { session in
            try await client.deleteBackup(session)
            defaults.removeObject(forKey: Self.revisionKey)
            saved = .nothing
            notice = .backupDeleted
        }
    }

    // MARK: Deleting the account

    /// Deletes the account and everything the server has. Throws, still signed in, when it could not.
    func deleteOnServer() async throws {
        guard let session else { throw AccountProblem.signedOut }
        try await client.deleteAccount(session)
        // With the backup gone its keys open nothing.
        for id in (try? secrets.keys().keys).map(Array.init) ?? [] { try? secrets.remove(.key(id)) }
        forget()
        forgetBackup()
    }

    func deleteAccount() async {
        await work(.deleting) { _ in
            try await deleteOnServer()
            notice = .accountDeleted
        }
    }

    private func work(_ what: Busy, _ body: (String) async throws -> Void) async {
        guard isConfigured, busy == nil else { return }
        guard let session else { return endSession() }
        busy = what
        notice = nil
        defer { busy = nil }
        do { try await body(session) } catch let problem as AccountProblem {
            switch problem {
            case .signedOut: endSession()
            case .anotherBackup:
                await refresh()
                if case .backup(let info) = saved { notice = .anotherBackup(info) } else { notice = .problem(.unavailable) }
            case .noBackup:
                saved = .nothing
                notice = .problem(.noBackup)
            default: notice = .problem(problem)
            }
        } catch is KeychainProblem { notice = .keychain } catch { notice = .damaged }
    }
}

// MARK: - Words

extension AccountModel.Notice {
    /// Nil for a question, which has its own screen.
    var words: String? {
        switch self {
        case .problem(let problem): problem.words
        case .cancelled: "Sign-in was cancelled. Nothing was changed, and you can sign in any time."
        case .appleFailed: "Sign in with Apple did not finish. Nothing was changed."
        case .keychain: "This phone's Keychain did not answer. Unlock the phone and try again."
        case .revoked: "You were signed out because ClearDrive is no longer allowed to use your Apple Account. Everything on this phone is still here."
        case .anotherBackup: nil
        case .tooLarge(let bytes, let max):
            "This backup is \(bytes.formatted(.byteCount(style: .file))). An account holds \(max.formatted(.byteCount(style: .file))). Leave the car photos out, or save a backup file instead."
        case .saved: "Backed up."
        case .backupDeleted: "The backup was deleted from your account."
        case .accountDeleted: "Your account and its backup are gone. Everything on this phone is still here."
        case .damaged: "The backup in your account is damaged and could not be opened. Nothing on this phone was changed."
        }
    }

    /// Getting through is what was wrong, so getting through ends it.
    var isConnection: Bool { [.problem(.offline), .problem(.unavailable), .problem(.tooMany)].contains(self) }

    /// Said plainly, not as something wrong.
    var isNote: Bool { [.cancelled, .revoked].contains(self) }

    var isGood: Bool { [.saved, .backupDeleted, .accountDeleted].contains(self) }
}

extension AccountProblem {
    var words: String {
        switch self {
        case .offline: "ClearDrive's account server could not be reached. Check your connection and try again."
        case .unavailable: "Accounts are not working right now. Try again later. Everything on this phone is unaffected."
        case .signedOut: "Your sign-in has ended. Sign in again."
        case .refused: "Apple's answer was not accepted. Try signing in again."
        case .tooLarge: "This backup is too large for an account. Leave the car photos out, or save a backup file instead."
        case .anotherBackup: "Another phone saved a backup in the meantime."
        case .noBackup: "There is no backup in your account."
        case .tooMany: "Too many tries. Wait a few minutes."
        case .full: "The account server is full. Save a backup file instead."
        }
    }
}

extension AccountModel {
    /// What Settings says.
    var rowTitle: String { isSignedIn ? isTest ? "Signed in" : "Signed in with Apple" : "Sign in" }

    var rowDetail: String {
        guard isSignedIn else { return "Optional. An encrypted backup you can bring back on another phone." }
        return switch saved {
        case .unknown: "Looking for your backup"
        case .nothing: "No backup yet"
        case .backup(let info): "Last backup \(info.when)"
        case .unavailable: "Your backup could not be checked"
        }
    }
}

extension AccountModel {
    /// What Your data says.
    var dataDetail: String {
        let line = isSignedIn ? rowTitle : "An encrypted backup for your next phone"
        #if DEBUG
        if isTest { return "\(line). \(TestAccount.label)." }
        #endif
        return line
    }
}

extension AccountBackupInfo {
    /// The year only when it is not this one.
    var when: String {
        let short = Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute()
        return date.formatted(Calendar.current.isDate(date, equalTo: .now, toGranularity: .year) ? short : short.year())
    }
}
