//
//  OutOfSight.swift
//  ClearDrive
//
//  A screen that is kept but not in front. It stays as it was left, and nothing of it can be
//  touched, read by VoiceOver or found by anything else that reads the screen. What a scroll view
//  holds is told inside it, because hiding the scroll view does not hide that. A navigation stack's
//  pages are UIKit's own and are found even when they are hidden, so a kept stack's view is taken
//  off the window. Nothing here says `accessibilityHidden(false)`: said of a whole screen, that shows
//  everything in it that hides itself.
//

import Observation
import SwiftUI

/// Whether a screen is behind something, or on a tab that is not in front. It is handed down once and
/// read only by what has to know, so that going from tab to tab goes through nothing else.
@Observable
final class Sight {
    fileprivate var isOut = false
    fileprivate var outer: Sight?
    var isGone: Bool { isOut || outer?.isGone == true }
    nonisolated deinit {}
}

extension EnvironmentValues {
    @Entry var sight: Sight?
}

extension View {
    /// Keeps this as it is while nothing of it can be seen, touched or read.
    func outOfSight(_ isOut: Bool) -> some View { modifier(OutOfSight(isOut: isOut)) }

    /// Goes on what a scroll view holds.
    func hearsOutOfSight() -> some View { modifier(HearsOutOfSight()) }
}

private struct OutOfSight: ViewModifier {
    let isOut: Bool
    @Environment(\.sight) private var outer
    @State private var sight = Sight()

    func body(content: Content) -> some View {
        content
            .environment(\.sight, sight)
            .allowsHitTesting(!isOut)
            .accessibilityHidden(true, isEnabled: isOut)
            .onChange(of: isOut, initial: true) {
                if sight.outer !== outer { sight.outer = outer }
                if sight.isOut != isOut { sight.isOut = isOut }
            }
    }
}

private struct HearsOutOfSight: ViewModifier {
    @Environment(\.sight) private var sight
    func body(content: Content) -> some View { content.accessibilityHidden(true, isEnabled: sight?.isGone == true) }
}

/// Tells when a screen is in front and something else is so too. Read here, so that the screen itself
/// is not made again each time it comes or goes.
struct WhileInFront: ViewModifier {
    let sight: TabSight
    var isOn = true
    let tell: (Bool) -> Void

    func body(content: Content) -> some View {
        content.onChange(of: isOn && sight.isFront, initial: true) { _, runs in tell(runs) }
    }
}

/// Holds a navigation stack in a view of its own, and takes that view off the window while it is out
/// of sight. The stack's pages are as they were left when it comes back.
struct StackHolder<Content: View>: UIViewControllerRepresentable {
    let isOut: Bool
    @ViewBuilder var content: Content

    func makeUIViewController(context: Context) -> Holder {
        Holder(rootView: AnyView(content.environment(\.self, context.environment)))
    }

    func updateUIViewController(_ holder: Holder, context: Context) {
        // Out of sight nothing of it needs to be worked out; it is brought up to date as it comes back.
        if !isOut { holder.hosted.rootView = AnyView(content.environment(\.self, context.environment)) }
        holder.keep(out: isOut)
    }

    final class Holder: UIViewController {
        let hosted: UIHostingController<AnyView>
        private var turn = 0

        init(rootView: AnyView) {
            hosted = UIHostingController(rootView: rootView)
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            hosted.view.backgroundColor = .clear
            addChild(hosted)
            hosted.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            put()
            hosted.didMove(toParent: self)
        }

        private func put() {
            guard hosted.view.superview == nil else { return }
            hosted.view.frame = view.bounds
            view.addSubview(hosted.view)
        }

        /// It comes back at once, and goes when its fade is done.
        func keep(out: Bool) {
            turn += 1
            guard out else { return put() }
            let turn = turn
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(0.4))
                guard let self, self.turn == turn else { return }
                hosted.view.removeFromSuperview()
            }
        }
    }
}
