//
//  ShortcutRouter.swift
//  ClearDrive
//
//  The small hand-off between a Shortcut or Siri request and the app's own screens. An intent
//  records where it wants to go; the app, once it has connected its own checks, takes the request
//  and navigates. The router knows nothing about screens, scans or stores: the integrator tells it
//  when something is not possible and in what words.
//

import Foundation
import Observation
import SwiftUI

nonisolated enum ShortcutDestination: String, Equatable, Sendable {
    case startScan
    case lastResult
}

/// What is said back to the person, in plain words.
nonisolated enum ShortcutWords {
    static func opening(_ destination: ShortcutDestination) -> String {
        switch destination {
        case .startScan: "Opening ClearDrive to start a scan."
        case .lastResult: "Opening your last result."
        }
    }

    /// The reason is the app's own sentence, such as "Bluetooth is turned off".
    static func unavailable(_ destination: ShortcutDestination, reason: String) -> String {
        let lead = switch destination {
        case .startScan: "ClearDrive can't start a scan right now."
        case .lastResult: "There is no result to open."
        }
        let cleaned = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return lead }
        let sentence = cleaned.hasSuffix(".") || cleaned.hasSuffix("!") || cleaned.hasSuffix("?") ? cleaned : cleaned + "."
        return "\(lead) \(sentence)"
    }
}

@MainActor
@Observable
final class ShortcutRouter {
    // Swift's isolated deinit aborts in the iOS 26.2 runtime (TaskLocal::StopLookupScope).
    nonisolated deinit {}

    static let shared = ShortcutRouter()

    /// Where the person asked to go, until the app takes it.
    private(set) var pending: ShortcutDestination?
    /// Words for the screen when a request could not be carried out.
    private(set) var notice: String?
    private(set) var isConnected = false

    @ObservationIgnored private var scanBlocked: () -> String? = { nil }
    @ObservationIgnored private var lastResultBlocked: () -> String? = { nil }

    init() {}

    /// Called once by the app. Each closure returns nil when the thing can be done, or a short
    /// plain reason when it cannot (no scan to open, Bluetooth off, a scan already running).
    func connect(scanBlockedReason: @escaping () -> String?, lastResultBlockedReason: @escaping () -> String?) {
        scanBlocked = scanBlockedReason
        lastResultBlocked = lastResultBlockedReason
        isConnected = true
        // A request that arrived while the app was still starting.
        if let waiting = pending, let reason = blockedReason(for: waiting) {
            pending = nil
            notice = ShortcutWords.unavailable(waiting, reason: reason)
        }
    }

    /// The reason a destination cannot be reached right now, or nil.
    func blockedReason(for destination: ShortcutDestination) -> String? {
        guard isConnected else { return nil }
        switch destination {
        case .startScan: return scanBlocked()
        case .lastResult: return lastResultBlocked()
        }
    }

    /// What an intent says after asking to go somewhere.
    @discardableResult
    func request(_ destination: ShortcutDestination) -> String {
        if let reason = blockedReason(for: destination) {
            let words = ShortcutWords.unavailable(destination, reason: reason)
            pending = nil
            notice = words
            return words
        }
        notice = nil
        pending = destination
        return ShortcutWords.opening(destination)
    }

    /// The app takes the request, once.
    func consume() -> ShortcutDestination? {
        defer { pending = nil }
        return pending
    }

    func dismissNotice() { notice = nil }
}

// MARK: - For the app's root view

extension View {
    /// Carries out a Shortcut request: calls one of the two closures once, and shows a plain
    /// banner when a request could not be carried out.
    func shortcutRouting(onStartScan: @escaping () -> Void, onOpenLastResult: @escaping () -> Void) -> some View {
        modifier(ShortcutRouting(router: ShortcutRouter.shared, onStartScan: onStartScan, onOpenLastResult: onOpenLastResult))
    }
}

private struct ShortcutRouting: ViewModifier {
    let router: ShortcutRouter
    let onStartScan: () -> Void
    let onOpenLastResult: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onChange(of: router.pending, initial: true) { _, _ in
                switch router.consume() {
                case .startScan: onStartScan()
                case .lastResult: onOpenLastResult()
                case nil: break
                }
            }
            .overlay(alignment: .top) {
                if let notice = router.notice {
                    ShortcutNoticeBanner(text: notice) { router.dismissNotice() }
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -40)))
                }
            }
            .animation(reduceMotion ? Motion.fade : Motion.settle, value: router.notice)
            .onChange(of: router.notice) { _, text in
                guard let text else { return }
                Feedback.play(.scanFailed)
                AccessibilityNotification.Announcement(text).post()
            }
            // Read, then gone by itself, unless it is being read aloud.
            .task(id: router.notice) {
                guard router.notice != nil, !UIAccessibility.isVoiceOverRunning else { return }
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled { router.dismissNotice() }
            }
    }
}

/// What could not be done, on the bar's own ground at the top of the screen. It goes up with a
/// finger, or with its button.
struct ShortcutNoticeBanner: View {
    let text: String
    let dismiss: () -> Void
    @State private var drag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZoneTick(rating: .caution).padding(.top, 13)
            Prose(text)
                .foregroundStyle(Palette.ink)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.footnote.weight(.semibold)).dynamicTypeSize(...DynamicTypeSize.accessibility1).foregroundStyle(Palette.subtext)
                    .frame(width: Measure.target, height: Measure.target).contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Dismiss")
        }
        .modifier(Indented(by: 80))
        .padding(.leading, 20)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Palette.bar)
                .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
        }
        .frame(maxWidth: Measure.column)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .offset(y: drag)
        .gesture(DragGesture(minimumDistance: 8)
            .onChanged { drag = min(0, $0.translation.height) }
            .onEnded { value in
                if value.predictedEndTranslation.height < -40 { dismiss() }
                withAnimation(reduceMotion ? Motion.fade : Motion.settle) { drag = 0 }
            })
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shortcut.notice")
    }
}
