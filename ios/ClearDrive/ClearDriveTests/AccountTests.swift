//
//  AccountTests.swift
//  ClearDriveTests
//
//  The optional account, with a server, Keychain and Apple in memory.
//

import AuthenticationServices
import XCTest
@testable import ClearDrive

@MainActor
final class AccountTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!
    private var server: FakeAccountServer!
    private var secrets: MemorySecrets!
    private var credentials: FakeCredentials!

    override func setUp() async throws {
        suite = "AccountTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        server = FakeAccountServer()
        secrets = MemorySecrets()
        credentials = FakeCredentials()
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func model(_ secrets: MemorySecrets? = nil, defaults: UserDefaults? = nil) -> AccountModel {
        AccountModel(isConfigured: true, client: server, secrets: secrets ?? self.secrets, credentials: credentials, defaults: defaults ?? self.defaults)
    }

    private func signIn(_ model: AccountModel, user: String = "user-1") async {
        await model.prepare()
        await model.signIn(token: FakeAccountServer.token(challenge: model.challenge ?? "", user: user), user: user)
    }

    private func signedIn() async -> AccountModel {
        let model = model()
        await signIn(model)
        XCTAssertTrue(model.isSignedIn)
        return model
    }

    /// Another phone: its own settings and device items, the same synced keys unless told not.
    private func otherPhone(sharingKeys: Bool = true) async -> (AccountModel, MemorySecrets) {
        let secrets = MemorySecrets()
        if sharingKeys { secrets.items = self.secrets.items.filter { $0.key.syncs } }
        let other = UserDefaults(suiteName: suite + "-other")!
        other.removePersistentDomain(forName: suite + "-other")
        let model = model(secrets, defaults: other)
        await signIn(model)
        return (model, secrets)
    }

    private func file(_ model: String = "A4") throws -> Data {
        let car = try JSONValue.parse(JSONEncoder().encode(SavedVehicle(vehicle: VehicleInfo(vin: "SECRETVIN", year: "2025", make: "Audi", model: model))))
        return try BackupArchive(created: .now, app: "1", content: ["vehicles": .array([car]), "scans": .array([])]).file()
    }

    // MARK: Off

    func testAccountsAreOffUntilTheOwnerTurnsThemOn() async {
        XCTAssertFalse(AccountFeature.isSwitchedOn)
        XCTAssertFalse(AccountFeature.isConfigured)
        let model = AccountFeature.makeModel(.off)
        XCTAssertFalse(model.isConfigured)
        XCTAssertFalse(model.isSignedIn)
    }

    func testWhenOffNothingIsAskedOrKept() async {
        secrets.items[.session] = Data("old".utf8)
        let model = AccountModel(isConfigured: false, client: server, secrets: secrets, credentials: credentials, defaults: defaults)
        await model.prepare()
        await model.refresh()
        await model.checkCredential()
        await model.backUp(Data([1]))
        let loaded = await model.load()
        XCTAssertNil(loaded)
        XCTAssertFalse(model.isSignedIn)
        XCTAssertEqual(server.asked, [])
        XCTAssertNil(defaults.object(forKey: AccountModel.installedKey))
    }

    // MARK: Signing in

    func testNoNameOrEmailIsAskedForAndTheNonceIsHashed() async {
        let model = model(), request = ASAuthorizationAppleIDProvider().createRequest()
        await model.prepare()
        model.configure(request)
        XCTAssertEqual(request.requestedScopes ?? [], [])
        XCTAssertEqual(request.nonce, BackupSeal.hash(model.challenge!))
        XCTAssertNotEqual(request.nonce, model.challenge)
        XCTAssertEqual(BackupSeal.hash("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testSigningInKeepsTheSessionOnThisPhoneOnly() async {
        let model = await signedIn()
        XCTAssertEqual(secrets.items[.session], Data("session-2".utf8))
        XCTAssertEqual(secrets.items[.appleUser], Data("user-1".utf8))
        XCTAssertTrue(secrets.items.keys.allSatisfy { !$0.syncs })
        XCTAssertEqual(model.saved, .nothing)
        XCTAssertNil(model.notice)
        XCTAssertTrue(self.model().isSignedIn)
    }

    func testATokenForAnotherRequestNeverLeavesThePhone() async {
        let model = model()
        await model.prepare()
        for token in [FakeAccountServer.token(challenge: "other"), FakeAccountServer.token(challenge: "x", nonce: model.challenge), "a.b.c", "", "e30.e30.sig"] {
            await model.prepare()
            await model.signIn(token: token, user: "user-1")
            XCTAssertEqual(model.notice, .problem(.refused))
        }
        XCTAssertFalse(server.asked.contains("signIn"))
        XCTAssertFalse(model.isSignedIn)
        XCTAssertTrue(secrets.items.isEmpty)
    }

    func testAChallengeIsUsedOnce() async {
        let model = model()
        await model.prepare()
        let first = model.challenge!
        server.fails = .refused
        server.failing = ["signIn"]
        await model.signIn(token: FakeAccountServer.token(challenge: first), user: "user-1")
        XCTAssertNotNil(model.challenge)
        XCTAssertNotEqual(model.challenge, first)
        await model.signIn(token: FakeAccountServer.token(challenge: first), user: "user-1")
        XCTAssertEqual(server.asked.filter { $0 == "signIn" }.count, 1)
        XCTAssertEqual(model.notice, .problem(.refused))
    }

    func testNoServerNoChallenge() async {
        server.fails = .offline
        let model = model()
        await model.prepare()
        XCTAssertNil(model.challenge)
        XCTAssertEqual(model.notice, .problem(.offline))
        await model.signIn(token: FakeAccountServer.token(challenge: ""), user: "u")
        XCTAssertEqual(server.asked, ["challenge"])
        server.fails = nil
        await model.prepare()
        XCTAssertNil(model.notice)
    }

    func testWithNoKeychainThereIsNoSession() async {
        let model = model()
        await model.prepare()
        secrets.fails = true
        await model.signIn(token: FakeAccountServer.token(challenge: model.challenge!), user: "user-1")
        XCTAssertFalse(model.isSignedIn)
        XCTAssertEqual(model.notice, .keychain)
        XCTAssertTrue(server.sessions.isEmpty)
    }

    func testAFreshInstallIsSignedOutAndKeepsItsKeys() async {
        secrets.items = [.session: Data("old".utf8), .appleUser: Data("u".utf8), .key("k"): Data([1])]
        XCTAssertFalse(model().isSignedIn)
        XCTAssertEqual(secrets.items, [.key("k"): Data([1])])
        secrets.items[.session] = Data("new".utf8)
        XCTAssertTrue(model().isSignedIn)
    }

    // MARK: Apple's answer at launch

    func testEveryCredentialState() async {
        for (state, stays) in [(ASAuthorizationAppleIDProvider.CredentialState.authorized, true), (.revoked, false), (.notFound, false), (.transferred, false)] {
            secrets.items = [:]
            let model = await signedIn()
            credentials.state = state
            await model.checkCredential()
            XCTAssertEqual(model.isSignedIn, stays, "\(state.rawValue)")
            XCTAssertEqual(model.notice, stays ? nil : .revoked)
            XCTAssertEqual(secrets.items[.session] != nil, stays)
            if !stays { XCTAssertTrue(server.sessions.isEmpty) }
            server.sessions = [:]
        }
    }

    func testNoAnswerFromAppleChangesNothing() async {
        let model = await signedIn()
        credentials.fails = true
        await model.checkCredential()
        XCTAssertTrue(model.isSignedIn)
    }

    // MARK: Signing out

    func testSigningOutKeepsTheBackupAndItsKey() async throws {
        let model = await signedIn()
        await model.backUp(try file())
        let keys = try secrets.keys()
        await model.signOut()
        XCTAssertFalse(model.isSignedIn)
        XCTAssertEqual(try secrets.keys(), keys)
        XCTAssertNil(secrets.items[.session])
        XCTAssertTrue(server.sessions.isEmpty)
        XCTAssertNotNil(server.accounts["user-1"] ?? nil)
    }

    func testSigningOutOfflineStillSignsOutHere() async {
        let model = await signedIn()
        server.fails = .offline
        await model.signOut()
        XCTAssertFalse(model.isSignedIn)
        XCTAssertNil(secrets.items[.session])
    }

    func testAnEndedSessionSignsOut() async {
        let model = await signedIn()
        server.sessions = [:]
        await model.refresh()
        XCTAssertFalse(model.isSignedIn)
        XCTAssertEqual(model.notice, .problem(.signedOut))
        // And can sign in again, still knowing why.
        await model.prepare()
        XCTAssertNotNil(model.challenge)
        XCTAssertEqual(model.notice, .problem(.signedOut))
    }

    // MARK: Backing up

    func testTheServerGetsNothingItCanRead() async throws {
        let model = await signedIn()
        let file = try file()
        await model.backUp(file)
        XCTAssertEqual(model.notice, .saved)
        let sealed = try XCTUnwrap(server.accounts["user-1"] ?? nil).sealed
        XCTAssertNil(sealed.range(of: Data("SECRETVIN".utf8)))
        XCTAssertNil(sealed.range(of: Data("cleardrive-backup".utf8)))
        let key = try XCTUnwrap(secrets.keys().values.first)
        XCTAssertNil(sealed.range(of: key))
        XCTAssertEqual(try BackupSeal.open(sealed, with: secrets.keys()), file)
        guard case .backup(let info) = model.saved else { return XCTFail("\(model.saved)") }
        XCTAssertEqual(info.bytes, sealed.count)
    }

    func testBackingUpAgainReplacesItsOwn() async throws {
        let model = await signedIn()
        await model.backUp(try file())
        await model.backUp(try file("A5"))
        XCTAssertEqual(model.notice, .saved)
        XCTAssertEqual(try secrets.keys().count, 1)
        let archive = await model.load()
        XCTAssertEqual(archive?.vehicles.first?["vehicle"]?["model"], .string("A5"))
    }

    func testAnotherPhonesBackupIsNeverReplacedUnasked() async throws {
        let mine = await signedIn()
        await mine.backUp(try file())
        let (other, _) = await otherPhone()
        await other.backUp(try file("A5"))
        guard case .anotherBackup(let there) = other.notice else { return XCTFail("\(String(describing: other.notice))") }
        XCTAssertFalse(server.asked.filter { $0 == "save" }.count > 1)

        // Asked and answered.
        await other.backUp(try file("A5"), replacing: there)
        XCTAssertEqual(other.notice, .saved)
        // And now the first phone is asked.
        await mine.backUp(try file())
        guard case .anotherBackup = mine.notice else { return XCTFail("\(String(describing: mine.notice))") }
    }

    func testAnAnswerAboutAnOlderBackupIsAskedAgain() async throws {
        let mine = await signedIn()
        await mine.backUp(try file())
        let (other, _) = await otherPhone()
        await other.backUp(try file("A5"))
        guard case .anotherBackup(let there) = other.notice else { return XCTFail() }
        await mine.backUp(try file("A6"))
        await other.backUp(try file("A5"), replacing: there)
        guard case .anotherBackup(let newer) = other.notice else { return XCTFail() }
        XCTAssertNotEqual(newer.revision, there.revision)
    }

    func testOnceRestoredItMayBeReplaced() async throws {
        let mine = await signedIn()
        await mine.backUp(try file())
        let (other, _) = await otherPhone()
        let archive = await other.load()
        XCTAssertNotNil(archive)
        // Looked at but not restored: still asked.
        await other.backUp(try file("A5"))
        guard case .anotherBackup = other.notice else { return XCTFail() }
        _ = await other.load()
        other.didRestore()
        await other.backUp(try file("A5"))
        XCTAssertEqual(other.notice, .saved)
    }

    func testTooLargeIsSaidBeforeSending() async throws {
        let model = await signedIn()
        server.maxBytes = 100
        await model.backUp(try file())
        guard case .tooLarge(let bytes, 100) = model.notice else { return XCTFail() }
        XCTAssertGreaterThan(bytes, 100)
        XCTAssertFalse(server.asked.contains("save"))
    }

    func testEveryServerProblemIsSaid() async throws {
        for problem in [AccountProblem.offline, .unavailable, .tooMany, .full, .tooLarge(max: 1)] {
            let model = await signedIn()
            server.fails = problem
            await model.backUp(try file())
            XCTAssertEqual(model.notice, .problem(problem))
            XCTAssertFalse(problem.words.isEmpty)
            XCTAssertTrue(model.isSignedIn)
            server.fails = nil
        }
    }

    // MARK: Restoring and recovery

    func testRestoringOnAPhoneWithTheKey() async throws {
        let mine = await signedIn()
        await mine.backUp(try file())
        let (other, _) = await otherPhone()
        let archive = await other.load()
        XCTAssertEqual(archive, try BackupArchive(file: BackupSeal.open(server.accounts["user-1"]!!.sealed, with: secrets.keys())))
        XCTAssertNil(other.waitingForCode)
    }

    func testWithoutTheKeyOnlyTheRecoveryCodeOpensIt() async throws {
        let mine = await signedIn()
        await mine.backUp(try file())
        let code = try mine.recoveryCode()
        let (other, theirs) = await otherPhone(sharingKeys: false)
        let archive = await other.load()
        XCTAssertNil(archive)
        XCTAssertNotNil(other.waitingForCode)

        XCTAssertThrowsError(try other.unlock(withCode: "nonsense")) { XCTAssertEqual($0 as? BackupSeal.Problem, .codeInvalid) }
        XCTAssertThrowsError(try other.unlock(withCode: BackupSeal.recoveryCode(BackupSeal.newKey()))) { XCTAssertEqual($0 as? BackupSeal.Problem, .codeForAnother) }
        XCTAssertNotNil(other.waitingForCode)
        XCTAssertEqual(try other.unlock(withCode: code.lowercased()).vehicles.count, 1)
        XCTAssertNil(other.waitingForCode)
        // The key is kept, and goes on being the one used, so the code stays good.
        other.didRestore()
        XCTAssertEqual(try other.recoveryCode(), code)
        XCTAssertEqual(try theirs.keys(), try secrets.keys())
    }

    func testAKeyThatArrivesLaterDoesNotChangeTheCode() async throws {
        let model = await signedIn()
        await model.backUp(try file())
        let code = try model.recoveryCode()
        for _ in 0..<8 {
            let key = BackupSeal.newKey()
            secrets.items[.key(BackupSeal.id(of: key))] = key
        }
        XCTAssertEqual(try model.recoveryCode(), code)
        await model.backUp(try file())
        let archive = await model.load()
        XCTAssertNotNil(archive)
        XCTAssertEqual(try BackupSeal.keyID(of: server.accounts["user-1"]!!.sealed), try BackupSeal.id(of: BackupSeal.key(fromCode: code)))
    }

    func testADamagedBackupIsSaid() async throws {
        let model = await signedIn()
        await model.backUp(try file())
        var (sealed, info) = server.accounts["user-1"]!!
        sealed[sealed.count - 1] ^= 1
        server.accounts["user-1"] = (sealed, info)
        let archive = await model.load()
        XCTAssertNil(archive)
        XCTAssertEqual(model.notice, .damaged)
        info = AccountBackupInfo(bytes: 1, revision: "x", saved_at: 0)
        server.accounts["user-1"] = (Data("plain".utf8), info)
        _ = await model.load()
        XCTAssertEqual(model.notice, .damaged)
    }

    func testNoBackupIsSaid() async {
        let model = await signedIn()
        let archive = await model.load()
        XCTAssertNil(archive)
        XCTAssertEqual(model.notice, .problem(.noBackup))
    }

    // MARK: Deleting

    func testDeletingTheBackupKeepsTheAccount() async throws {
        let model = await signedIn()
        await model.backUp(try file())
        await model.deleteBackup()
        XCTAssertEqual(model.saved, .nothing)
        XCTAssertTrue(model.isSignedIn)
        XCTAssertNotNil(server.accounts.index(forKey: "user-1"))
        await model.backUp(try file())
        XCTAssertEqual(model.notice, .saved)
    }

    func testDeletingTheAccountTakesEverything() async throws {
        let model = await signedIn()
        await model.backUp(try file())
        await model.deleteAccount()
        XCTAssertEqual(model.notice, .accountDeleted)
        XCTAssertFalse(model.isSignedIn)
        XCTAssertTrue(server.accounts.isEmpty && server.sessions.isEmpty)
        XCTAssertTrue(secrets.items.isEmpty)
        XCTAssertNil(defaults.string(forKey: AccountModel.revisionKey))
    }

    func testAFailedDeletionIsSaidAndCanBeTriedAgain() async throws {
        let model = await signedIn()
        await model.backUp(try file())
        server.fails = .offline
        await model.deleteAccount()
        XCTAssertEqual(model.notice, .problem(.offline))
        XCTAssertTrue(model.isSignedIn)
        XCTAssertFalse(try secrets.keys().isEmpty)
        server.fails = nil
        await model.deleteAccount()
        XCTAssertTrue(server.accounts.isEmpty)
    }

    // MARK: The lock

    func testSealing() throws {
        let key = BackupSeal.newKey(), id = BackupSeal.id(of: key), text = Data("words".utf8)
        let sealed = try BackupSeal.seal(text, with: key)
        XCTAssertEqual(key.count, 32)
        XCTAssertEqual(try BackupSeal.keyID(of: sealed), id)
        XCTAssertEqual(try BackupSeal.open(sealed, with: ["any name": key]), text)
        XCTAssertNotEqual(try BackupSeal.seal(text, with: key), sealed)
        XCTAssertThrowsError(try BackupSeal.open(sealed, with: [id: BackupSeal.newKey()])) { XCTAssertEqual($0 as? BackupSeal.Problem, .keyMissing(id)) }
        XCTAssertThrowsError(try BackupSeal.open(sealed, with: [:]))
        XCTAssertThrowsError(try BackupSeal.open(sealed, with: [id: Data()]))
        // A slice that does not start at zero opens the same.
        XCTAssertEqual(try BackupSeal.open((Data([9, 9]) + sealed).dropFirst(2), with: [id: key]), text)
    }

    func testAChangeAnywhereIsRefused() throws {
        let key = BackupSeal.newKey(), id = BackupSeal.id(of: key)
        let sealed = try BackupSeal.seal(Data("words".utf8), with: key)
        for at in sealed.indices {
            var bad = sealed
            bad[at] ^= 1
            XCTAssertThrowsError(try BackupSeal.open(bad, with: [id: key]), "byte \(at)")
        }
        for length in 0..<sealed.count { XCTAssertThrowsError(try BackupSeal.open(sealed.prefix(length), with: [id: key])) }
    }

    func testRecoveryCodes() throws {
        for _ in 0..<200 {
            let key = BackupSeal.newKey(), code = BackupSeal.recoveryCode(key)
            XCTAssertEqual(code.split(separator: " ").map(\.count), Array(repeating: 4, count: 14))
            XCTAssertEqual(try BackupSeal.key(fromCode: code), key)
            let typed = code.lowercased().replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "0", with: "o").replacingOccurrences(of: "1", with: "l")
            XCTAssertEqual(try BackupSeal.key(fromCode: typed), key)
        }
    }

    func testMistypedCodesAreCaught() throws {
        let code = BackupSeal.recoveryCode(BackupSeal.newKey()).replacingOccurrences(of: " ", with: "")
        for at in code.indices {
            var typed = Array(code)
            let offset = code.distance(from: code.startIndex, to: at)
            typed[offset] = typed[offset] == "Z" ? "Y" : "Z"
            XCTAssertThrowsError(try BackupSeal.key(fromCode: String(typed)))
        }
        for text in ["", " ", String(code.dropLast()), code + "0", "UUUU", "\u{00E9}", code.replacingOccurrences(of: code.prefix(1), with: "!")] {
            XCTAssertThrowsError(try BackupSeal.key(fromCode: text))
        }
    }

    // MARK: The Keychain

    func testOnlyBackupKeysLeaveThePhone() {
        for item in [SecretItem.session, .appleUser] {
            XCTAssertEqual(KeychainQuery.find(item)[kSecAttrSynchronizable] as? Bool, false)
            XCTAssertEqual(KeychainQuery.contents(Data(), item)[kSecAttrAccessible] as! CFString, kSecAttrAccessibleWhenUnlockedThisDeviceOnly)
            XCTAssertEqual(KeychainQuery.find(item)[kSecAttrService] as? String, "ClearDrive account")
        }
        let key = SecretItem.key("id")
        XCTAssertEqual(KeychainQuery.find(key)[kSecAttrSynchronizable] as? Bool, true)
        XCTAssertEqual(KeychainQuery.contents(Data(), key)[kSecAttrAccessible] as! CFString, kSecAttrAccessibleAfterFirstUnlock)
        XCTAssertEqual(KeychainQuery.everyKey[kSecAttrService] as? String, "ClearDrive backup key")
    }

    // MARK: The client

    private final class Wire: URLProtocol {
        nonisolated(unsafe) static var status = 200, body = Data("{}".utf8), headers: [String: String] = [:]
        nonisolated(unsafe) static var seen: [URLRequest] = []

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            Self.seen.append(request)
            let answer = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: Self.headers)!
            if Self.status == 302, let next = Self.headers["Location"].flatMap(URL.init(string:)) {
                client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: next), redirectResponse: answer)
            }
            client?.urlProtocol(self, didReceive: answer, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Self.body)
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private func client(_ status: Int = 200, _ body: String = "{}") -> AccountClient {
        Wire.status = status
        Wire.body = Data(body.utf8)
        Wire.headers = [:]
        Wire.seen = []
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Wire.self]
        return AccountClient(server: URL(string: "https://accounts.test")!, configuration: configuration)
    }

    func testWhatTheClientSends() async throws {
        let info = #"{"bytes":3,"revision":"r1","saved_at":5}"#
        _ = try await client(200, #"{"challenge":"c","expires_in":600}"#).challenge()
        XCTAssertEqual(Wire.seen[0].url?.absoluteString, "https://accounts.test/account/challenge")
        XCTAssertEqual(Wire.seen[0].httpMethod, "POST")
        XCTAssertNil(Wire.seen[0].value(forHTTPHeaderField: "Authorization"))

        _ = try await client(200, info).save(Data("abc".utf8), replacing: nil, "tok")
        XCTAssertEqual(Wire.seen[0].httpMethod, "PUT")
        XCTAssertEqual(Wire.seen[0].value(forHTTPHeaderField: "If-None-Match"), "*")
        XCTAssertEqual(Wire.seen[0].value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        XCTAssertEqual(Wire.seen[0].url?.query(), nil)
        _ = try await client(200, info).save(Data("abc".utf8), replacing: "r0", "tok")
        XCTAssertEqual(Wire.seen[0].value(forHTTPHeaderField: "If-Match"), "\"r0\"")
        XCTAssertNil(Wire.seen[0].value(forHTTPHeaderField: "If-None-Match"))

        let held = try await client(200, "{\"backup\":\(info),\"max_bytes\":9}").info("tok")
        XCTAssertEqual(held.backup?.revision, "r1")
        let none = try await client(200, #"{"backup":null,"max_bytes":9}"#).info("tok")
        XCTAssertNil(none.backup)
        try await client(204, "").deleteAccount("tok")
        XCTAssertEqual(Wire.seen.map { "\($0.httpMethod!) \($0.url!.path)" }, ["DELETE /account"])
    }

    func testWhatTheClientMakesOfAnswers() async {
        func problem(_ status: Int, _ ask: (AccountClient) async throws -> Void) async -> AccountProblem? {
            do { try await ask(client(status)); return nil } catch { return error as? AccountProblem }
        }
        let cases: [(Int, AccountProblem)] = [(401, .signedOut), (404, .noBackup), (412, .anotherBackup), (429, .tooMany), (500, .unavailable), (503, .unavailable), (507, .full), (302, .unavailable)]
        for (status, expected) in cases {
            let found = await problem(status) { _ = try await $0.load("t") }
            XCTAssertEqual(found, expected, "\(status)")
        }
        for status in [400, 401] {
            let found = await problem(status) { _ = try await $0.signIn(identityToken: "t", challenge: "c") }
            XCTAssertEqual(found, .refused)
        }
        let large = await problem(413) { _ = try await $0.save(Data([1]), replacing: nil, "t") }
        XCTAssertEqual(large, .tooLarge(max: 0))
        let unreadable = await problem(200) { _ = try await $0.info("t") }
        XCTAssertEqual(unreadable, .unavailable)
    }

    func testARedirectIsNeverFollowed() async {
        let client = client(302)
        Wire.headers = ["Location": "https://elsewhere.test/account"]
        _ = try? await client.info("tok")
        XCTAssertEqual(Wire.seen.compactMap { $0.url?.host() }, ["accounts.test"])
    }

    func testNothingIsCachedOrRememberedByTheClient() {
        let configuration = client().session.configuration
        XCTAssertNil(configuration.urlCache)
        XCTAssertNil(configuration.httpCookieStorage)
        XCTAssertFalse(configuration.httpShouldSetCookies)
    }
}
