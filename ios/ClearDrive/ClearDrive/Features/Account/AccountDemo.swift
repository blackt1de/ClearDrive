//
//  AccountDemo.swift
//  ClearDrive
//
//  DEBUG only. `-accountDemo step` opens the first-run step on the test account, as the app does.
//  `-accountAnswer signin|cancel|fail` presses Apple's button and answers. `-accountServer offline|none`.
//

#if DEBUG
import SwiftUI
import UIKit

@objc(CDAccountDemo)
final class AccountDemo: NSObject {
    private static var window: UIWindow?

    /// Called by AccountDemoLaunch.m when the app's scene first becomes active.
    @objc static func show(in scene: UIWindowScene) {
        guard window == nil else { return }
        scene.windows.forEach { $0.rootViewController = UIViewController() }
        let demo = UIWindow(windowScene: scene)
        demo.rootViewController = UIHostingController(rootView: AccountDemoRoot())
        demo.windowLevel = .normal + 1
        demo.makeKeyAndVisible()
        window = demo
    }
}

private struct AccountDemoRoot: View {
    @State private var isDone = false
    private let test = TestAccount.shared

    var body: some View {
        Group {
            if isDone { Text("Finished").dataLook() } else { AccountStep(account: test.model) { isDone = true } }
        }
        .task {
            let defaults = UserDefaults.standard
            switch defaults.string(forKey: "accountServer") {
            case "offline": test.state = .offline
            case "none": test.state = .none
            default: break
            }
            guard let answer = defaults.string(forKey: "accountAnswer") else { return }
            try? await Task.sleep(for: .seconds(1))
            Task { await test.model.startSignIn() }
            while !test.apple.isAsking { try? await Task.sleep(for: .milliseconds(50)) }
            try? await Task.sleep(for: .seconds(1))
            switch answer {
            case "cancel": test.apple.cancel()
            case "fail": test.apple.fail()
            default: test.apple.signIn()
            }
        }
    }
}
#endif
