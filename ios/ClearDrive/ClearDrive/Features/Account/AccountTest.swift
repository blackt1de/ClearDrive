//
//  AccountTest.swift
//  ClearDrive
//
//  DEBUG only. The test account: the whole of sign-in with a server, a Keychain and an Apple in
//  memory, until the owner sets the real ones up. Nothing leaves this phone, nothing is typed and
//  Apple is never asked. It is forgotten when the app closes.
//

#if DEBUG
import AuthenticationServices
import SwiftUI

@Observable final class TestAccount {
    static let shared = TestAccount()
    static let label = "Test account, nothing leaves this phone"

    enum ServerState: String, CaseIterable, Identifiable {
        case answers = "Answers", offline = "Cannot be reached", none = "Has no accounts"
        var id: Self { self }
        var fails: AccountProblem? {
            switch self {
            case .answers: nil
            case .offline: .offline
            case .none: .unavailable
            }
        }
    }

    @ObservationIgnored let server: FakeAccountServer
    @ObservationIgnored let apple = TestApple()
    @ObservationIgnored let model: AccountModel

    var state: ServerState = .answers {
        didSet { server.fails = state.fails }
    }

    init(suite: String = "TestAccount", delay: Duration = .milliseconds(450)) {
        server = FakeAccountServer()
        server.delay = delay
        server.clock = { .now }
        // Its own, so the real account's are never touched.
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        model = AccountModel(isConfigured: true, client: server, secrets: MemorySecrets(), credentials: FakeCredentials(), defaults: defaults,
                             apple: apple, isTest: true)
    }

    nonisolated deinit {}
}

/// Stands where Apple's sheet would be. A person chooses what it answers.
@Observable final class TestApple: AppleAsking {
    var isAsking = false
    @ObservationIgnored private var waiting: CheckedContinuation<AppleAnswer, any Error>?
    @ObservationIgnored private var nonce: String?

    nonisolated deinit {}

    func ask(_ prepare: (ASAuthorizationAppleIDRequest) -> Void) async throws -> AppleAnswer {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        prepare(request)
        nonce = request.nonce
        return try await withCheckedThrowingContinuation {
            waiting?.resume(throwing: ASAuthorizationError(.canceled))
            waiting = $0
            isAsking = true
        }
    }

    func signIn() { finish(.success(AppleAnswer(token: FakeAccountServer.token(challenge: "", user: "test-user", nonce: nonce ?? ""), user: "test-user"))) }
    func cancel() { finish(.failure(ASAuthorizationError(.canceled))) }
    func fail() { finish(.failure(ASAuthorizationError(.failed))) }

    private func finish(_ result: Result<AppleAnswer, any Error>) {
        isAsking = false
        waiting?.resume(with: result)
        waiting = nil
    }
}

/// The question, over whichever screen has Apple's button.
struct TestAppleQuestion: ViewModifier {
    @Bindable var apple: TestApple

    func body(content: Content) -> some View {
        content.alert("Test account", isPresented: $apple.isAsking) {
            Button("Sign in") { apple.signIn() }
            Button("Let it fail") { apple.fail() }
            Button("Cancel", role: .cancel) { apple.cancel() }
        } message: {
            Text("Nothing leaves this phone and Apple is not asked. Apple's own sheet comes here once sign-in is set up. Choose what it answers.")
        }
    }
}

/// Said on every screen of it.
struct TestAccountLine: View {
    var body: some View {
        Text(TestAccount.label)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(AccountColors.test)
            .fixedSize(horizontal: false, vertical: true)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .accessibilityIdentifier("account.test")
    }
}

/// What the test server does, so every answer can be seen.
struct TestServerRow: View {
    let account: AccountModel
    @Bindable private var test = TestAccount.shared

    init(account: AccountModel) { self.account = account }

    var body: some View {
        Menu {
            Picker("Test server", selection: $test.state) {
                ForEach(TestAccount.ServerState.allCases) { Text($0.rawValue).tag($0) }
            }
        } label: {
            DataRow(title: "Test server", detail: "Development builds only", value: test.state.rawValue)
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier("account.test.server")
        .onChange(of: test.state) { Task { await account.lookAgain() } }
    }
}
#endif
