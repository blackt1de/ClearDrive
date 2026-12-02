//
//  AccountFeature.swift
//  ClearDrive
//
//  Optional sign-in. An account gives exactly one thing: an encrypted backup on ClearDrive's server
//  that can be restored on another phone. While this is off nothing of it shows and the app is
//  complete without it.
//

import AuthenticationServices
import SwiftUI

enum AccountFeature {
    /// THE SWITCH. The one place sign-in is turned on for real. Turn it on only when all of
    /// `.claude/overnight/r1/SIGNIN-SETUP.md` is done: the Sign in with Apple capability and its
    /// entitlement, the accounts server with its ACCOUNTS_* values, and `AccountsBaseURL` in
    /// ClearDrive-Info.plist. On without that address it stays off.
    static let isSwitchedOn = false

    enum Mode: Equatable {
        /// Nothing of it shows.
        case off
        /// DEBUG: the whole of it, against a server, Keychain and Apple in memory.
        case test
        case real(URL)
    }

    nonisolated static func mode(isSwitchedOn: Bool, server: URL?, hasTestAccount: Bool) -> Mode {
        if isSwitchedOn, let server { return .real(server) }
        return hasTestAccount ? .test : .off
    }

    static var mode: Mode { mode(isSwitchedOn: isSwitchedOn, server: server, hasTestAccount: hasTestAccount) }

    /// Real sign-in is on.
    static var isConfigured: Bool { if case .real = mode { true } else { false } }

    /// Something of it shows. Every way in asks this.
    static var isOffered: Bool { shared.isConfigured }

    /// Development builds have the test account. `-accountOff YES` shows what Release shows.
    private static var hasTestAccount: Bool {
        #if DEBUG
        !UserDefaults.standard.bool(forKey: "accountOff")
        #else
        false
        #endif
    }

    /// The accounts server. Not the diagnosis server's address, which a person can change.
    static var server: URL? { address(Bundle.main.object(forInfoDictionaryKey: "AccountsBaseURL") as? String) }

    nonisolated static func address(_ text: String?) -> URL? {
        text.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && $0.host() != nil ? $0 : nil }
    }

    /// The app's one account, for Settings and for the check at launch.
    static let shared = makeModel()

    static func makeModel(_ mode: Mode = AccountFeature.mode) -> AccountModel {
        switch mode {
        case .real(let server): return AccountModel(isConfigured: true, client: AccountClient(server: server), secrets: KeychainSecrets())
        case .test:
            #if DEBUG
            return TestAccount.shared.model
            #else
            break
            #endif
        case .off: break
        }
        return AccountModel(isConfigured: false, client: NoAccountServer(), secrets: KeychainSecrets())
    }
}

extension View {
    /// At the app's root: signs out when Apple says this person no longer uses their account
    /// here, at launch and while running. Does nothing while accounts are off.
    func accountUpkeep(_ account: AccountModel = AccountFeature.shared) -> some View {
        task { await account.checkCredential() }
            .onReceive(NotificationCenter.default.publisher(for: ASAuthorizationAppleIDProvider.credentialRevokedNotification)) { _ in
                Task { await account.checkCredential() }
            }
    }
}
