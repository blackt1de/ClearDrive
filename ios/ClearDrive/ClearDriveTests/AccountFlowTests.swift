//
//  AccountFlowTests.swift
//  ClearDriveTests
//
//  Sign-in from Apple's button to deleting the account, every state of it, and what shows when it
//  is off. Server, Keychain and Apple in memory.
//

import AuthenticationServices
import SwiftUI
import UIKit
import XCTest
@testable import ClearDrive

@MainActor
final class AccountFlowTests: XCTestCase {
    private final class Apple: AppleAsking {
        var result: Result<String, any Error>?
        /// Answers with a token for another request.
        var nonce: String?
        var asked: [ASAuthorizationAppleIDRequest] = []
        var during: (() -> Void)?
        nonisolated deinit {}

        func ask(_ prepare: (ASAuthorizationAppleIDRequest) -> Void) async throws -> AppleAnswer {
            let request = ASAuthorizationAppleIDProvider().createRequest()
            prepare(request)
            asked.append(request)
            during?()
            let user = try result!.get()
            return AppleAnswer(token: FakeAccountServer.token(challenge: "", user: user, nonce: nonce ?? request.nonce ?? ""), user: user)
        }
    }

    private var suite: String!
    private var defaults: UserDefaults!
    private var server: FakeAccountServer!
    private var secrets: MemorySecrets!
    private var apple: Apple!

    override func setUp() async throws {
        suite = "AccountFlowTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        server = FakeAccountServer()
        secrets = MemorySecrets()
        apple = Apple()
        apple.result = .success("user-1")
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func model() -> AccountModel {
        AccountModel(isConfigured: true, client: server, secrets: secrets, credentials: FakeCredentials(), defaults: defaults, apple: apple)
    }

    // MARK: The switch

    func testOnlyTheSwitchWithAServerIsReal() {
        let server = URL(string: "https://accounts.test")!
        XCTAssertEqual(AccountFeature.mode(isSwitchedOn: true, server: server, hasTestAccount: false), .real(server))
        XCTAssertEqual(AccountFeature.mode(isSwitchedOn: true, server: server, hasTestAccount: true), .real(server))
        XCTAssertEqual(AccountFeature.mode(isSwitchedOn: true, server: nil, hasTestAccount: true), .test)
        XCTAssertEqual(AccountFeature.mode(isSwitchedOn: false, server: server, hasTestAccount: true), .test)
    }

    /// Release has no test account, so without the switch there is nothing.
    func testReleaseShowsNothing() {
        let server = URL(string: "https://accounts.test")!
        XCTAssertEqual(AccountFeature.mode(isSwitchedOn: false, server: nil, hasTestAccount: false), .off)
        XCTAssertEqual(AccountFeature.mode(isSwitchedOn: false, server: server, hasTestAccount: false), .off)
        XCTAssertEqual(AccountFeature.mode(isSwitchedOn: true, server: nil, hasTestAccount: false), .off)
        XCTAssertFalse(AccountFeature.isSwitchedOn)
        let off = AccountFeature.makeModel(.off)
        XCTAssertFalse(off.isConfigured)
        XCTAssertFalse(off.isTest)
        XCTAssertEqual(height(AccountRow(account: off)), 0)
        XCTAssertGreaterThan(height(AccountRow(account: AccountFeature.makeModel(.test))), 44)
    }

    private func height(_ view: some View) -> CGFloat {
        UIHostingController(rootView: VStack(spacing: 0) { view }.frame(width: 380)).sizeThatFits(in: CGSize(width: 380, height: 4000)).height
    }

    func testOffNothingIsAsked() async {
        let off = AccountModel(isConfigured: false, client: server, secrets: secrets, defaults: defaults, apple: apple)
        await off.startSignIn()
        await off.lookAgain()
        XCTAssertTrue(apple.asked.isEmpty)
        XCTAssertEqual(server.asked, [])
        XCTAssertFalse(off.isSignedIn)
    }

    func testTheServersAddressMustBeSecure() {
        XCTAssertNotNil(AccountFeature.address("https://api.example.com"))
        for text in [nil, "", "http://api.example.com", "api.example.com", "https://", "ftp://x.y"] { XCTAssertNil(AccountFeature.address(text), text ?? "nil") }
    }

    // MARK: Signing in

    func testSignedOut() async {
        let model = model()
        await model.prepare()
        XCTAssertFalse(model.isSignedIn)
        XCTAssertNil(model.busy)
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.rowTitle, "Sign in")
        XCTAssertTrue(model.rowDetail.hasPrefix("Optional."))
    }

    func testTheButtonSignsIn() async {
        let model = model()
        var busy: AccountModel.Busy?
        apple.during = { busy = model.busy }
        // Pressed before the challenge came.
        await model.startSignIn()
        XCTAssertEqual(busy, .signingIn)
        XCTAssertTrue(model.isSignedIn)
        XCTAssertNil(model.busy)
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.saved, .nothing)
        XCTAssertEqual(model.rowTitle, "Signed in with Apple")
        XCTAssertEqual(model.rowDetail, "No backup yet")
        XCTAssertEqual(apple.asked.count, 1)
        XCTAssertEqual(apple.asked[0].requestedScopes ?? [], [])
        XCTAssertEqual(apple.asked[0].nonce, BackupSeal.hash("challenge-1"))
        XCTAssertEqual(server.asked, ["challenge", "signIn", "info"])
        await model.startSignIn()
        XCTAssertEqual(apple.asked.count, 1, "already signed in")
    }

    func testPressingTwiceAsksOnce() async {
        server.delay = .milliseconds(60)
        let model = model()
        async let first: Void = model.startSignIn()
        async let second: Void = model.startSignIn()
        _ = await (first, second)
        XCTAssertEqual(apple.asked.count, 1)
        XCTAssertTrue(model.isSignedIn)
    }

    func testCancelling() async {
        apple.result = .failure(ASAuthorizationError(.canceled))
        let model = model()
        await model.startSignIn()
        XCTAssertFalse(model.isSignedIn)
        XCTAssertNil(model.busy)
        XCTAssertEqual(model.notice, .cancelled)
        XCTAssertTrue(model.notice!.isNote)
        XCTAssertFalse(model.notice!.isGood)
        XCTAssertFalse(server.asked.contains("signIn"))
        XCTAssertTrue(secrets.items.isEmpty)
        // And straight on.
        apple.result = .success("user-1")
        await model.startSignIn()
        XCTAssertTrue(model.isSignedIn)
        XCTAssertNil(model.notice)
    }

    func testFailing() async {
        for error in [ASAuthorizationError(.failed), ASAuthorizationError(.invalidResponse), ASAuthorizationError(.notHandled), ASAuthorizationError(.unknown)] {
            apple.result = .failure(error)
            let model = model()
            await model.startSignIn()
            XCTAssertEqual(model.notice, .appleFailed)
            XCTAssertFalse(model.notice!.isNote)
            XCTAssertNil(model.busy)
            XCTAssertFalse(model.isSignedIn)
        }
    }

    func testOffline() async {
        server.fails = .offline
        let model = model()
        await model.startSignIn()
        XCTAssertEqual(model.notice, .problem(.offline))
        XCTAssertNil(model.challenge, "Try again takes the button's place")
        XCTAssertNil(model.busy)
        XCTAssertTrue(apple.asked.isEmpty, "Apple is not asked for nothing")
        server.fails = nil
        await model.lookAgain()
        XCTAssertNil(model.notice)
        await model.startSignIn()
        XCTAssertTrue(model.isSignedIn)
    }

    func testLosingTheConnectionAfterApple() async {
        server.fails = .offline
        server.failing = ["signIn"]
        let model = model()
        await model.startSignIn()
        XCTAssertEqual(model.notice, .problem(.offline))
        XCTAssertFalse(model.isSignedIn)
        XCTAssertNil(model.busy)
    }

    func testAServerWithoutAccounts() async {
        server.fails = .unavailable
        let model = model()
        await model.startSignIn()
        XCTAssertEqual(model.notice, .problem(.unavailable))
        XCTAssertTrue(apple.asked.isEmpty)
        XCTAssertFalse(model.isSignedIn)
    }

    func testAnAnswerToAnotherRequestIsRefused() async {
        apple.nonce = BackupSeal.hash("somebody else's")
        let model = model()
        await model.startSignIn()
        XCTAssertEqual(model.notice, .problem(.refused))
        XCTAssertFalse(server.asked.contains("signIn"))
        XCTAssertNil(model.busy)
    }

    func testNoKeychain() async {
        let model = model()
        secrets.fails = true
        await model.startSignIn()
        XCTAssertEqual(model.notice, .keychain)
        XCTAssertFalse(model.isSignedIn)
        XCTAssertTrue(server.sessions.isEmpty)
    }

    // MARK: Signed in

    private func file() throws -> Data { try BackupArchive(created: .now, app: "1", content: ["vehicles": .array([]), "scans": .array([])]).file() }

    func testLastBackupIsSaid() async throws {
        let model = model()
        await model.startSignIn()
        await model.backUp(try file())
        XCTAssertEqual(model.notice, .saved)
        XCTAssertEqual(model.rowDetail, "Last backup \(AccountBackupInfo(bytes: 0, revision: "", saved_at: server.date.timeIntervalSince1970).when)")
        server.fails = .offline
        await model.lookAgain()
        XCTAssertEqual(model.rowDetail, "Your backup could not be checked")
        XCTAssertTrue(model.isSignedIn)
        server.fails = nil
        await model.lookAgain()
        XCTAssertTrue(model.rowDetail.hasPrefix("Last backup"))
    }

    func testTheWholeWay() async throws {
        let test = TestAccount(suite: suite + "-test", delay: .zero), model = test.model
        XCTAssertTrue(model.isTest)
        XCTAssertTrue(model.isConfigured)
        func answer(_ what: @escaping (TestApple) -> Void) async {
            let pressed = Task { await model.startSignIn() }
            for _ in 0..<200 where !test.apple.isAsking { try? await Task.sleep(for: .milliseconds(10)) }
            XCTAssertTrue(test.apple.isAsking)
            what(test.apple)
            await pressed.value
            XCTAssertFalse(test.apple.isAsking)
        }
        await answer { $0.cancel() }
        XCTAssertEqual(model.notice, .cancelled)
        await answer { $0.fail() }
        XCTAssertEqual(model.notice, .appleFailed)
        await answer { $0.signIn() }
        XCTAssertTrue(model.isSignedIn)
        XCTAssertEqual(model.rowTitle, "Signed in")
        XCTAssertTrue(model.dataDetail.hasSuffix("\(TestAccount.label)."))

        let file = try file()
        await model.backUp(file)
        XCTAssertEqual(model.notice, .saved)
        guard case .backup(let info) = model.saved else { return XCTFail("\(model.saved)") }
        XCTAssertLessThan(abs(info.date.timeIntervalSinceNow), 60)
        let sealed = try XCTUnwrap(test.server.accounts["test-user"] ?? nil).sealed
        XCTAssertNotEqual(sealed, file)
        let restored = await model.load()
        XCTAssertNotNil(restored)

        await model.signOut()
        XCTAssertFalse(model.isSignedIn)
        await answer { $0.signIn() }
        XCTAssertTrue(model.rowDetail.hasPrefix("Last backup"))

        test.state = .offline
        await model.backUp(file)
        XCTAssertEqual(model.notice, .problem(.offline))
        test.state = .none
        await model.deleteAccount()
        XCTAssertTrue(model.isSignedIn)
        test.state = .answers
        await model.deleteAccount()
        XCTAssertFalse(model.isSignedIn)
        XCTAssertEqual(model.notice, .accountDeleted)
        XCTAssertTrue(test.server.accounts.isEmpty)
        XCTAssertTrue(test.server.sessions.isEmpty)
    }

    /// No address, no URLSession: its server is the one in memory, its settings its own.
    func testTheTestAccountIsInMemory() {
        XCTAssertFalse(AccountFeature.isConfigured)
        XCTAssertTrue(AccountFeature.makeModel(.test) === TestAccount.shared.model)
        XCTAssertTrue(AccountFeature.makeModel(.test).apple is TestApple)
        XCTAssertTrue(AccountFeature.makeModel(.off).apple is AppleSheet)
        XCTAssertEqual(TestAccount.label, "Test account, nothing leaves this phone")
    }

    // MARK: Words

    /// Every notice says something, and nothing says a thing is private that the code does not make so.
    func testWords() {
        let problems: [AccountProblem] = [.offline, .unavailable, .signedOut, .refused, .tooLarge(max: 1), .anotherBackup, .noBackup, .tooMany, .full]
        let notices = problems.map(AccountModel.Notice.problem) + [.cancelled, .appleFailed, .keychain, .revoked, .tooLarge(bytes: 2, max: 1), .saved, .backupDeleted, .accountDeleted, .damaged]
        for notice in notices {
            let words = notice.words ?? ""
            XCTAssertFalse(words.isEmpty, "\(notice)")
            XCTAssertTrue(words.hasSuffix("."), words)
            XCTAssertFalse(notice.isGood && notice.isNote)
            for claim in ["anonymous", "military", "100%", "end-to-end", "unhackable"] { XCTAssertFalse(words.localizedCaseInsensitiveContains(claim), words) }
        }
    }

    /// On the brightest the wall gets in Settings: white 13% over it.
    func testTheRowsTextIsReadable() {
        func parts(_ color: UIColor) -> [CGFloat] {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).getRed(&r, green: &g, blue: &b, alpha: &a)
            return [r, g, b]
        }
        func light(_ rgb: [CGFloat]) -> CGFloat {
            let l = rgb.map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
        }
        let wall = parts(UIColor(Palette.wall)).map { $0 + (1 - $0) * 0.13 }
        for color in [Palette.ink, AccountColors.rowDetail, AccountColors.test] {
            XCTAssertGreaterThanOrEqual((light(parts(UIColor(color))) + 0.05) / (light(wall) + 0.05), 4.5)
        }
    }

    func testApplesButtonIsApples() {
        let host = UIHostingController(rootView: AppleButton {}.frame(width: 340))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
        window.rootViewController = host
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        func find(_ view: UIView) -> ASAuthorizationAppleIDButton? { view as? ASAuthorizationAppleIDButton ?? view.subviews.lazy.compactMap(find).first }
        guard let button = find(window) else { return XCTFail("no button") }
        XCTAssertGreaterThanOrEqual(button.bounds.height, 44)
        XCTAssertGreaterThanOrEqual(button.bounds.width, 140)
        XCTAssertEqual(button.bounds.width, 340, accuracy: 1)
        XCTAssertEqual(button.cornerRadius, Measure.buttonRadius)
    }
}
