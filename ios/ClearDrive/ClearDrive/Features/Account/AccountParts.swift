//
//  AccountParts.swift
//  ClearDrive
//
//  The account's mark, its page, and the row Settings opens it from.
//

import SwiftUI

// MARK: - The mark

/// A person on racing green. A line goes round it as a sign-in goes through and stays while signed
/// in. Nothing in it moves on its own.
struct AccountMark: View {
    enum State: Equatable { case out, working, signedIn }
    let state: State
    var size: CGFloat = 48
    @SwiftUI.State private var lit: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ account: AccountModel, size: CGFloat = 48) {
        self.init(state: account.isSignedIn ? .signedIn : account.busy == .signingIn ? .working : .out, size: size)
    }

    init(state: State, size: CGFloat = 48) {
        self.state = state
        self.size = size
        _lit = SwiftUI.State(initialValue: Self.lit(state))
    }

    private static func lit(_ state: State) -> CGFloat {
        switch state {
        case .out: 0
        case .working: 0.7
        case .signedIn: 1
        }
    }

    var body: some View {
        let line = max(2, size * 0.028)
        ZStack {
            Circle().inset(by: line / 2).trim(from: 0, to: lit)
                .stroke(Palette.zoneOK, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .accessibilityHidden(true)
            Circle().fill(Palette.fill)
                .overlay {
                    Image(systemName: state == .signedIn ? "person.fill.checkmark" : "person.fill")
                        .font(.system(size: size * 0.32, weight: .medium))
                        .foregroundStyle(Palette.onFill)
                        .contentTransition(.symbolEffect(.replace))
                        .animation(Motion.calm(Motion.settle, reduceMotion), value: state)
                }
                .padding(line * 2.2)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .onChange(of: state) { _, new in
            let animation: Animation = switch new {
            case .working: .easeOut(duration: 1.8)
            case .signedIn: Motion.trace
            case .out: Motion.leave
            }
            withAnimation(Motion.calm(animation, reduceMotion)) { lit = Self.lit(new) }
        }
    }
}

// MARK: - The page

/// The studio wall, the person's cars or the mark on it, then a column of words.
struct AccountPage<Content: View>: View {
    let account: AccountModel
    let title: String
    let cars: [LineupCar]
    /// Changing it brings the page back to its top.
    var rewind: Int
    var markSize: CGFloat = 88
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        DataPage(title, cars: cars, rewind: rewind) {
            #if DEBUG
            if account.isTest { TestAccountLine().padding(.vertical, 8) }
            #endif
            if cars.isEmpty {
                AccountMark(account, size: typeSize.isAccessibilitySize ? min(markSize, 88) : markSize)
                    .frame(maxWidth: .infinity)
                    .padding(.top, typeSize.isAccessibilitySize ? 10 : 24)
                    .padding(.bottom, typeSize.isAccessibilitySize ? 18 : 28)
            }
            content
        }
    }
}

extension View {
    /// On the test account, the line that says so stays at the top.
    @ViewBuilder func accountTestLine(_ account: AccountModel, ground: Color = Palette.page) -> some View {
        #if DEBUG
        if account.isTest {
            safeAreaInset(edge: .top, spacing: 0) {
                TestAccountLine()
                    .padding(.horizontal, Measure.margin)
                    .padding(.top, 6)
                    .padding(.bottom, 20)
                    .frame(maxWidth: Measure.column, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .background { ground.ignoresSafeArea(edges: [.top, .horizontal]).allowsHitTesting(false) }
            }
        } else { self }
        #else
        self
        #endif
    }

    /// What Apple's button asks in the test account.
    @ViewBuilder func accountTestQuestion(_ account: AccountModel) -> some View {
        #if DEBUG
        if let apple = account.apple as? TestApple { modifier(TestAppleQuestion(apple: apple)) } else { self }
        #else
        self
        #endif
    }
}

/// What came of the last thing asked.
struct AccountNotice: View {
    let notice: AccountModel.Notice?

    var body: some View {
        if let notice, let words = notice.words {
            DataOutcome(kind: notice.isGood ? .good : notice.isNote ? .note : .bad, words: words)
                .id(words)
                .accessibilityIdentifier("account.notice")
                .transition(.opacity)
        }
    }
}

/// Apple's button, or what stands there while it cannot work.
struct AccountSignIn: View {
    let account: AccountModel

    var body: some View {
        Group {
            if account.busy == .signingIn {
                HStack(spacing: 12) {
                    ProgressView().tint(Palette.ink)
                    Prose("Signing in")
                }
                .frame(maxWidth: .infinity, minHeight: 52)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("account.signingIn")
            } else if account.challenge == nil, account.notice?.isConnection == true {
                // No button that could not work.
                Button("Try again") { Task { await account.prepare() } }
                    .buttonStyle(MainButtonStyle())
                    .accessibilityIdentifier("account.again")
            } else {
                AppleButton { Task { await account.startSignIn() } }
            }
        }
        .transition(.opacity)
    }
}

// MARK: - Settings

enum AccountColors {
    static let rowDetail = Palette.onWall
    static let test = Palette.zoneCaution.mix(with: .white, by: 0.15)
}

/// The first row in Settings. Shows nothing while accounts are off.
struct AccountRow: View {
    let account: AccountModel
    @Namespace private var zoom
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.capsuleZone) private var capsule

    init(account: AccountModel = AccountFeature.shared) { self.account = account }

    var body: some View {
        if account.isConfigured {
            let isLarge = typeSize.isAccessibilitySize
            let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 14))
            VStack(spacing: 0) {
            NavigationLink {
                AccountScreen(account: account).environment(\.isPushed, true).navigationTransition(.zoom(sourceID: "account", in: zoom))
            } label: {
                layout {
                    AccountMark(account, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Prose(account.rowTitle, .strong).foregroundStyle(Palette.ink)
                        // Lighter than supporting text elsewhere: Settings' light is behind it.
                        Prose(account.rowDetail, .label).foregroundStyle(AccountColors.rowDetail).contentTransition(.opacity)
                        #if DEBUG
                        if account.isTest { TestAccountLine().padding(.top, 1) }
                        #endif
                    }
                    .multilineTextAlignment(.leading)
                    .modifier(Indented(by: isLarge ? 0 : 58 + 24))
                    if !isLarge {
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Palette.subtext).accessibilityHidden(true)
                    }
                }
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
                .animation(Motion.fade, value: account.rowDetail)
            }
            .buttonStyle(RowPress(feedback: .row))
            .matchedTransitionSource(id: "account", in: zoom) { $0.clipShape(.rect(cornerRadius: 10, style: .continuous)) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("account.row")
            // No line of its own: the car stands under it on the same wall, and the list's first line closes both.
            }
            // As the rows under it: there once it is whole above the capsule, never cut by it.
            .clearOfCapsule(isOn: capsule > 0)
            .task { if account.isSignedIn, account.saved == .unknown { await account.refresh() } }
        }
    }
}

/// The account with the app's own data.
struct AccountScreen: View {
    let account: AccountModel
    @EnvironmentObject private var vehicleStore: VehicleStore
    @Environment(\.carPhotos) private var photos

    var body: some View {
        AccountView(data: AppData(store: vehicleStore, photos: photos, account: account, sections: AppSections.all(store: vehicleStore)))
    }
}
