//
//  AccountStep.swift
//  ClearDrive
//
//  After the first-run screens, once: an account, if the person wants one. Leaving it is as easy as
//  taking it, and nothing in the app waits for it.
//

import SwiftUI

struct AccountStep: View {
    let account: AccountModel
    let onFinish: () -> Void
    @State private var isHere = false
    @State private var width: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(account: AccountModel = AccountFeature.shared, onFinish: @escaping () -> Void) {
        self.account = account
        self.onFinish = onFinish
    }

    private var isLarge: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("ClearDrive").font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                Spacer()
                Button(account.isSignedIn ? "Done" : "Skip", action: onFinish)
                    .font(.body)
                    .foregroundStyle(Palette.ink)
                    .frame(minWidth: Measure.target, minHeight: Measure.target, alignment: .trailing)
                    .contentShape(.rect)
                    .buttonStyle(PressStyle())
                    .accessibilityIdentifier("account.step.skip")
                    .accessibilityHint("Goes to the app")
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(.horizontal, Measure.margin)
            .frame(minHeight: 52)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    AccountMark(account, size: isLarge ? 88 : 104)
                        .scaleEffect(isHere || reduceMotion ? 1 : 0.94)
                        .frame(maxWidth: .infinity)
                        .padding(.top, isLarge ? 12 : 34)
                        .padding(.bottom, isLarge ? 18 : 34)
                        .cascade(0, isHere)
                    if isLarge, !account.isSignedIn { AccountNotice(notice: account.notice).padding(.bottom, 8) }
                    words.cascade(1, isHere)
                }
                .padding(.horizontal, Measure.margin)
                .padding(.bottom, 20)
                .frame(maxWidth: Measure.column, alignment: .leading)
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .environment(\.readingWidth, max(0, min(width, Measure.column) - Measure.margin * 2))
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            bottom
        }
        .accountTestLine(account)
        .background { QuietRoom().ignoresSafeArea() }
        .featureDark()
        .accountTestQuestion(account)
        .animation(Motion.calm(Motion.unfold, reduceMotion), value: account.notice)
        .animation(Motion.calm(Motion.unfold, reduceMotion), value: account.busy)
        .animation(Motion.calm(Motion.unfold, reduceMotion), value: account.isSignedIn)
        .task {
            withAnimation(Motion.calm(Motion.settle, reduceMotion)) { isHere = true }
            await account.prepare()
        }
        .onChange(of: account.isSignedIn) { _, isIn in if isIn { Feedback.play(.stageDone) } }
    }

    @ViewBuilder private var words: some View {
        VStack(alignment: .leading, spacing: 8) {
            if account.isSignedIn {
                Prose("You're signed in", isLarge ? .name : .verdict).accessibilityAddTraits(.isHeader)
                Prose(signedInLine).foregroundStyle(Palette.subtext)
            } else {
                Prose("Keep your garage if you change phones", isLarge ? .name : .verdict).accessibilityAddTraits(.isHeader)
                Prose("Optional. An account does one thing: it keeps an encrypted backup of your cars and scan history on ClearDrive's server, to bring back on another phone. You make the backup yourself, in Settings.")
                    .foregroundStyle(Palette.subtext)
                Prose("Everything else works without it. Your name and email are not asked for.")
                    .foregroundStyle(Palette.subtext)
                if !isLarge { AccountNotice(notice: account.notice) }
            }
        }
        .foregroundStyle(Palette.ink)
    }

    private var signedInLine: String {
        switch account.saved {
        case .unknown: "Looking for a backup."
        case .nothing: "No backup yet. When you have a car or a scan, back it up in Settings, at the top."
        case .backup(let info): "Your account has a backup from \(info.when). Bring it back in Settings, at the top."
        case .unavailable(let problem): problem.words
        }
    }

    private var bottom: some View {
        VStack(spacing: 4) {
            if isLarge { Hairline().padding(.horizontal, -Measure.margin).padding(.bottom, 10) }
            if account.isSignedIn {
                Button("Continue", action: onFinish).buttonStyle(MainButtonStyle()).accessibilityIdentifier("account.step.done")
            } else {
                AccountSignIn(account: account)
            }
            Button(action: onFinish) {
                Text("Not now")
                    .font(.body)
                    .foregroundStyle(Palette.link)
                    .frame(maxWidth: .infinity, minHeight: Measure.target)
                    .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .opacity(account.isSignedIn ? 0 : 1)
            .disabled(account.isSignedIn)
            .accessibilityHidden(true, isEnabled: account.isSignedIn)
            .accessibilityIdentifier("account.step.later")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.horizontal, Measure.margin)
        .padding(.bottom, 6)
        .frame(maxWidth: Measure.column)
    }
}
