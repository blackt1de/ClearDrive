//
//  AppleAsking.swift
//  ClearDrive
//
//  Asking Apple who this is. Apple's own button starts it and Apple's own sheet asks: ClearDrive
//  has no field for a password, a name or an email.
//

import AuthenticationServices
import SwiftUI
import UIKit

nonisolated struct AppleAnswer: Equatable, Sendable {
    /// Signed by Apple, for this one request.
    let token: String
    /// Apple's id for this person in this app.
    let user: String
}

@MainActor protocol AppleAsking: AnyObject {
    /// Throws `ASAuthorizationError.canceled` when the person closes the sheet.
    func ask(_ prepare: (ASAuthorizationAppleIDRequest) -> Void) async throws -> AppleAnswer
}

/// Apple's sheet.
final class AppleSheet: NSObject, AppleAsking, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var waiting: CheckedContinuation<AppleAnswer, any Error>?
    private var controller: ASAuthorizationController?

    nonisolated deinit {}

    func ask(_ prepare: (ASAuthorizationAppleIDRequest) -> Void) async throws -> AppleAnswer {
        guard waiting == nil else { throw ASAuthorizationError(.failed) }
        let request = ASAuthorizationAppleIDProvider().createRequest()
        prepare(request)
        return try await withCheckedThrowingContinuation { continuation in
            waiting = continuation
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = self
            controller.presentationContextProvider = self
            self.controller = controller
            controller.performRequests()
        }
    }

    private func finish(_ result: Result<AppleAnswer, any Error>) {
        controller = nil
        waiting?.resume(with: result)
        waiting = nil
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let token = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) }) else { return finish(.failure(ASAuthorizationError(.invalidResponse))) }
        finish(.success(AppleAnswer(token: token, user: credential.user)))
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: any Error) { finish(.failure(error)) }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.windows ?? []
        return windows.first(where: \.isKeyWindow) ?? windows.first ?? ASPresentationAnchor()
    }
}

/// Apple's own button, drawn by Apple: its mark, its words, its white on dark.
struct AppleButton: View {
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        AppleButtonShape(action: action)
            // Its own lettering grows with its height.
            .frame(height: typeSize.isAccessibilitySize ? 64 : 52)
            .frame(maxWidth: Measure.column)
    }
}

private struct AppleButtonShape: UIViewRepresentable {
    let action: () -> Void

    func makeCoordinator() -> Target { Target(action) }

    func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
        let button = ASAuthorizationAppleIDButton(type: .signIn, style: .white)
        button.cornerRadius = Measure.buttonRadius
        button.accessibilityIdentifier = "account.apple"
        button.addTarget(context.coordinator, action: #selector(Target.press), for: .touchUpInside)
        button.addTarget(context.coordinator, action: #selector(Target.down), for: .touchDown)
        return button
    }

    func updateUIView(_ button: ASAuthorizationAppleIDButton, context: Context) { context.coordinator.action = action }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ASAuthorizationAppleIDButton, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 280, height: proposal.height ?? 52)
    }

    final class Target: NSObject {
        var action: () -> Void
        init(_ action: @escaping () -> Void) { self.action = action }
        nonisolated deinit {}
        @objc func press() { action() }
        @objc func down() { Feedback.play(.press) }
    }
}
