//
//  AccountView.swift
//  ClearDrive
//
//  The optional account: sign in with Apple, one locked backup, the recovery code, signing out
//  and deleting it all. Reached only while accounts are configured.
//

import SwiftUI

struct AccountView: View {
    let data: AppData
    @State private var cars: [LineupCar] = []
    @State private var withPhotos = true
    @State private var photos = 0
    @State private var isPreparing = false
    @State private var restore: RestoreSource?
    @State private var page: Page?
    @State private var isAskingToDelete = false
    @State private var isAskingToSignOut = false
    @State private var failure: String?
    @State private var rewind = 0
    @Environment(\.dataDemo) private var demo
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    @Namespace private var zoom
    enum Page: Hashable { case code, delete }

    private var account: AccountModel { data.account }
    private var isLarge: Bool { typeSize.isAccessibilitySize }
    /// At the largest text the words come sooner, under the mark.
    private var shownCars: [LineupCar] { isLarge ? [] : cars }

    var body: some View {
        AccountPage(account: account, title: "Account", cars: shownCars, rewind: rewind) {
            VStack(alignment: .leading, spacing: 0) {
                if account.isSignedIn { signedIn } else { signedOut }
            }
            .id(account.isSignedIn)
            .transition(.asymmetric(insertion: .opacity.animation(Motion.takePlace), removal: .opacity.animation(Motion.giveWay)))
            #if DEBUG
            if account.isTest {
                DataHeading("Testing")
                DataRules { TestServerRow(account: account) }
                DataNote("Sign-in is not set up yet, so nobody else sees this. What you back up here stays in this app's memory and is gone when the app closes.")
            }
            #endif
        }
        .animation(Motion.calm(Motion.unfold, reduceMotion), value: account.isSignedIn)
        .animation(Motion.calm(Motion.unfold, reduceMotion), value: account.notice)
        .animation(Motion.calm(Motion.unfold, reduceMotion), value: account.busy)
        .animation(Motion.calm(Motion.unfold, reduceMotion), value: account.saved)
        .accountTestQuestion(account)
        .onChange(of: account.isSignedIn) { _, isIn in
            toTop()
            if isIn { Feedback.play(.stageDone) }
        }
        .onChange(of: account.notice) { _, notice in
            guard let notice, let words = notice.words else { return }
            toTop()
            if !notice.isGood, !notice.isNote { Feedback.play(.scanFailed) }
            AccessibilityNotification.Announcement(words).post()
        }
        .navigationDestination(item: $page) { page in
            Group {
                switch page {
                case .code: RecoveryCodeView(account: account)
                case .delete: DeleteAccountView(account: account)
                }
            }
            .pushed()
            .navigationTransition(.zoom(sourceID: page, in: zoom))
        }
        .sheet(item: $restore, onDismiss: { Task { await load() } }) { RestoreView(data: data, source: $0, didRestore: account.didRestore) }
        .sheet(isPresented: Binding { account.waitingForCode != nil } set: { if !$0 { account.waitingForCode = nil } }) {
            EnterCodeView(account: account) { restore = .archive($0, from: "account") }
        }
        .alert("Replace the other backup?", isPresented: Binding { other != nil } set: { if !$0, other != nil { account.notice = nil } }, presenting: other) { info in
            Button("Cancel", role: .cancel) { account.notice = nil }
            Button("Replace it", role: .destructive) { Task { await backUp(replacing: info) } }
        } message: { info in
            Text("Your account has a backup from \(info.when) that this phone did not make. Restore it first to keep what is in it. After replacing it, look at your recovery code again: it may be a new one.")
        }
        .task {
            await load()
            #if DEBUG
            switch demo {
            case "backup": await backUp()
            case "open": await open()
            case "signout": isAskingToSignOut = true
            case "deletebackup": isAskingToDelete = true
            default: break
            }
            #endif
        }
    }

    private var other: AccountBackupInfo? { if case .anotherBackup(let info) = account.notice { info } else { nil } }

    private func toTop() { rewind += 1 }

    // MARK: Signed out

    @ViewBuilder private var signedOut: some View {
        // At the largest text it would be out of sight under the words.
        if isLarge { AccountNotice(notice: account.notice).padding(.bottom, 8) }
        head("The same garage on your next phone",
             "Sign in to keep one encrypted backup on ClearDrive's server and bring it back on another phone. That is all an account does.")
        if !isLarge { AccountNotice(notice: account.notice).padding(.top, 8) }
        AccountSignIn(account: account).padding(.top, 22)
        DataNote("Optional. ClearDrive works the same without an account.")
        DataHeading("What you can back up")
        DataRules {
            DataRow(title: "Cars, scans and service records", detail: "With each car's VIN, your logbook and reminders")
            DataRow(title: "Car photos you took", detail: "You choose each time")
        }
        DataHeading("What ClearDrive's server gets")
        DataRules {
            DataRow(title: "Your name", value: "Not asked for")
            DataRow(title: "Your email", value: "Not asked for")
            DataRow(title: "An id from Apple", detail: "Made for this app. The server keeps it only as a scrambled code, to find your backup.")
            DataRow(title: "The backup", detail: "Encrypted on this phone before it is sent. The server sees its size and when it was saved, not what is in it.")
            DataRow(title: "Your internet address", detail: "As any server does. It may be in the server's log.")
        }
        DataNote("The key stays in your iCloud Keychain. ClearDrive has no copy, so it cannot open your backup, and cannot help if the key and your recovery code are both lost.",
                 "This is apart from what a scan sends to write your report.")
    }

    private func head(_ title: String, _ line: String) -> some View {
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
        return VStack(alignment: .leading, spacing: 8) {
            layout {
                // Without a car the mark is above, large.
                if !shownCars.isEmpty { AccountMark(account, size: 60) }
                Prose(title, .name).accessibilityAddTraits(.isHeader).contentTransition(.opacity)
                    .modifier(Indented(by: isLarge || shownCars.isEmpty ? 0 : 76))
            }
            Prose(line).foregroundStyle(Palette.subtext).contentTransition(.opacity)
        }
    }

    // MARK: Signed in

    @ViewBuilder private var signedIn: some View {
        if isLarge { AccountNotice(notice: account.notice).padding(.bottom, 8) }
        head(headline, subline).accessibilityElement(children: .combine).accessibilityIdentifier("account.status")
        if let failure { DataOutcome(kind: .bad, title: "The backup was not made", detail: failure).padding(.top, 8) }
        if !isLarge { AccountNotice(notice: account.notice).padding(.top, 8) }
        Color.clear.frame(height: 16)

        if photos > 0 {
            DataRules { DataToggle(title: "Car photos", detail: "\(DataSummary.count(photos, "photo")) you took. They make the backup larger.", isOn: $withPhotos) }
                .disabled(account.busy != nil)
        }
        if isPreparing || account.busy == .backingUp {
            HStack(spacing: 12) {
                ProgressView().tint(Palette.ink)
                Prose("Encrypting and sending")
            }
            .frame(maxWidth: .infinity, minHeight: Measure.button)
            .padding(.top, 20)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("account.sending")
            .transition(.opacity)
        } else {
            DataMainButton(title: "Back up now") { Task { await backUp() } }
                .disabled(account.busy != nil || isEmpty)
                .accessibilityIdentifier("account.backup")
                .transition(.opacity)
        }
        if case .unavailable = account.saved {
            LinkButton("Check again") { Task { await account.lookAgain() } }.disabled(account.busy != nil)
        }

        DataRules {
            if case .backup = account.saved {
                DataButton(title: account.busy == .restoring ? "Opening the backup" : "Restore on this phone", detail: "See what is in it before anything changes", opens: true) { Task { await open() } }
            }
            DataButton(title: "Recovery code", detail: "The only other way to open your backup", opens: true) { page = .code }.opensFrom(Page.code, zoom)
            if case .backup = account.saved {
                DataButton(title: "Delete the backup", color: .dataDanger) { isAskingToDelete = true }
            }
            DataButton(title: "Sign out", detail: "Everything on this phone stays") { isAskingToSignOut = true }
            DataButton(title: "Delete account", detail: "And the backup in it", color: .dataDanger, opens: true) {
                // Whatever was said before is not about this.
                account.notice = nil
                page = .delete
            }.opensFrom(Page.delete, zoom)
        }
        .disabled(account.busy != nil)
        .padding(.top, 24)
        .alert("Delete the backup in your account?", isPresented: $isAskingToDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                Feedback.play(.delete)
                Task { await account.deleteBackup() }
            }
        } message: { Text("What is on this phone stays. The backup cannot be brought back.") }
        .alert("Sign out?", isPresented: $isAskingToSignOut) {
            Button("Cancel", role: .cancel) {}
            Button("Sign out") {
                Feedback.play(.press)
                Task { await account.signOut(); await account.prepare() }
            }
        } message: { Text("Your backup stays in your account, and everything on this phone stays here.") }

        DataNote("Your backup is encrypted with a key in your iCloud Keychain. A phone signed in to the same Apple Account with iCloud Keychain on has it already.",
                 "Without that key or the recovery code, nobody can open the backup. Not you, and not ClearDrive.")
    }

    private var isEmpty: Bool { cars.isEmpty }

    private var headline: String {
        switch account.saved {
        case .unknown: "Looking for your backup"
        case .nothing: "No backup yet"
        case .backup(let info): "Last backup \(info.when)"
        case .unavailable: "Your backup could not be checked"
        }
    }

    private var subline: String {
        switch account.saved {
        case .unknown: "\(account.rowTitle)."
        case .nothing: isEmpty ? "\(account.rowTitle). There is nothing on this phone to back up." : "\(account.rowTitle). Nothing is sent until you back up."
        case .backup(let info): "\(account.rowTitle). \(info.bytes.asBytes), encrypted."
        case .unavailable(let problem): problem.words
        }
    }

    // MARK: Doing

    private func load() async {
        let summary = await data.summary()
        photos = summary.photos
        cars = await LineupCar.make(summary.cars)
        await account.prepare()
        await account.refresh()
        // A session that has just ended.
        await account.prepare()
    }

    private func backUp(replacing info: AccountBackupInfo? = nil) async {
        failure = nil
        isPreparing = true
        let file: Data
        do { file = try await data.archive(includingPhotos: withPhotos && photos > 0).writing() } catch {
            isPreparing = false
            failure = "A record or photo could not be read. Unlock the phone and try again."
            return
        }
        isPreparing = false
        await account.backUp(file, replacing: info)
        if account.notice == .saved { Feedback.play(.value) }
    }

    private func open() async {
        failure = nil
        if let archive = await account.load() { restore = .archive(archive, from: "account") }
    }
}

// MARK: - Recovery code

struct RecoveryCodeView: View {
    let account: AccountModel
    @State private var code: String?
    @State private var isFailed = false
    @State private var isShown = false
    @State private var isCopied = false
    @State private var rewind = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase

    init(account: AccountModel, isShown: Bool = false) {
        self.account = account
        _isShown = State(initialValue: isShown)
    }

    var body: some View {
        AccountPage(account: account, title: "Recovery code", cars: [], rewind: rewind) {
            Prose("Write this down", .name).accessibilityAddTraits(.isHeader)
            Prose("Keep it somewhere safe. It opens your backup on a phone that does not have your iCloud Keychain.").foregroundStyle(Palette.subtext).padding(.top, 6).padding(.bottom, 18)
            if isFailed {
                DataOutcome(kind: .bad, title: "The code could not be read", detail: "Unlock the phone and try again.")
            } else if let code {
                DataRules {
                    if isShown && scenePhase == .active { CodeGrid(code: code) } else {
                        DataButton(title: "Show the code", detail: "Make sure nobody else can see the screen") { withAnimation(Motion.unfold) { isShown = true } }
                    }
                }
                if isShown && scenePhase == .active {
                    LinkButton(isCopied ? "Copied for one minute" : "Copy") {
                        UIPasteboard.general.setItems([["public.utf8-plain-text": code]],
                                                      options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(60)])
                        Feedback.play(.value)
                        isCopied = true
                    }
                }
            }
            DataNote("Anyone with this code and your Apple Account can open your backup.",
                     "If you lose both this code and your iCloud Keychain, the backup cannot be opened by anyone. ClearDrive has no copy of the key.")
        }
        .task { do { code = try account.recoveryCode() } catch { isFailed = true } }
    }
}

/// The code in groups of four, read out group by group.
struct CodeGrid: View {
    let code: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let groups = code.split(separator: " ").map(String.init)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 130 : 72), alignment: .leading)], alignment: .leading, spacing: 12) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                Text(group)
                    .font(.system(typeSize.isAccessibilitySize ? .title3 : .body, design: .monospaced).weight(.medium))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .foregroundStyle(Palette.ink)
                    .accessibilityLabel(group.map(String.init).joined(separator: " "))
            }
        }
        .padding(.vertical, 16)
        .privacySensitive()
    }
}

/// Asked when a backup's key is not on this phone.
struct EnterCodeView: View {
    let account: AccountModel
    let onOpen: (BackupArchive) -> Void
    @State private var text: String
    @State private var problem: String?
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(account: AccountModel, text: String = "", problem: String? = nil, onOpen: @escaping (BackupArchive) -> Void) {
        self.account = account
        self.onOpen = onOpen
        _text = State(initialValue: text)
        _problem = State(initialValue: problem)
    }

    var body: some View {
        NavigationStack {
            DataPage("Recovery code", surface: Palette.surface, close: .cancel { dismiss() },
                     foot: AnyView(SheetFoot(title: "Open the backup", isValid: !text.isEmpty, missing: "Enter the recovery code", action: open))) {
                Prose("This phone does not have the key to your backup", .name).accessibilityAddTraits(.isHeader)
                Prose("If iCloud Keychain was just turned on, wait a few minutes and try again. Otherwise enter the recovery code from your other phone.")
                    .foregroundStyle(Palette.subtext)
                    .padding(.top, 6)
                    .padding(.bottom, 18)
                Hairline()
                TextField("", text: $text, prompt: Text("56 letters and numbers").foregroundStyle(Palette.subtext), axis: .vertical)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(Palette.ink)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .lineLimit(3...8)
                    .focused($isFocused)
                    .padding(.vertical, 14)
                    .spokenField("Recovery code", value: text, hint: "56 letters and numbers from your other phone")
                    .privacySensitive()
                Hairline()
                if let problem { DataOutcome(kind: .bad, title: problem) }
                DataNote("Without the key or this code the backup cannot be opened by anyone, including ClearDrive.")
            }
        }
        .sheetRoot()
        .appSheet()
    }

    private func open() {
        isFocused = false
        do {
            let archive = try account.unlock(withCode: text)
            dismiss()
            onOpen(archive)
        } catch BackupSeal.Problem.codeInvalid { problem = "That code is not right. Check each group and try again." }
        catch BackupSeal.Problem.codeForAnother { problem = "That code is for a different backup." }
        catch let refused as ArchiveProblem { problem = "\(refused.title). \(refused.message)" }
        catch is KeychainProblem { problem = "This phone's Keychain did not answer. Unlock the phone and try again." }
        catch { problem = "The backup in your account is damaged and could not be opened." }
    }
}

// MARK: - Deleting the account

/// Two steps: what goes, then the last word.
struct DeleteAccountView: View {
    let account: AccountModel
    @State private var isLastStep: Bool
    @State private var rewind = 0
    @Environment(\.dismiss) private var dismiss

    init(account: AccountModel, isLastStep: Bool = false) {
        self.account = account
        _isLastStep = State(initialValue: isLastStep)
    }

    var body: some View {
        AccountPage(account: account, title: "Delete account", cars: [], rewind: rewind, markSize: 88) {
            if let notice = account.notice, !notice.isGood, let words = notice.words { DataOutcome(kind: .bad, title: "Your account was not deleted", detail: words).padding(.bottom, 12) }
            if isLastStep { last } else { first }
        }
        .environment(\.pageIsHeld, account.busy == .deleting)
        .navigationBarBackButtonHidden(account.busy == .deleting)
        .onChange(of: account.isSignedIn) { _, isIn in if !isIn { dismiss() } }
    }

    @ViewBuilder private var first: some View {
        Prose("Step 1 of 2", .label).foregroundStyle(Palette.subtext)
        Prose("What goes", .name).accessibilityAddTraits(.isHeader).padding(.top, 2).padding(.bottom, 16)
        DataRules {
            DataRow(title: "Your account", detail: "On every phone you signed in on")
            DataRow(title: "The backup in it", detail: "From ClearDrive's server")
            DataRow(title: "The backup's key", detail: "From your iCloud Keychain")
        }
        DataHeading("What stays")
        DataRules {
            DataRow(title: "Everything on this phone", detail: "Cars, scans, services and photos")
            DataRow(title: "Backup files you saved")
        }
        DataNote("To also remove ClearDrive from your Apple Account: iPhone Settings, your name, Sign in with Apple.")
        LinkButton("Continue") { withAnimation(Motion.unfold) {
                isLastStep = true
                rewind += 1
            }
        }
    }

    @ViewBuilder private var last: some View {
        Prose("Step 2 of 2", .label).foregroundStyle(Palette.subtext)
        Prose("This cannot be undone", .name).accessibilityAddTraits(.isHeader).padding(.top, 2)
        Prose("The backup is deleted now and nobody can bring it back.").foregroundStyle(Palette.subtext).padding(.top, 6).padding(.bottom, 20)
        DataDangerButton(title: "Delete account and backup", working: account.busy == .deleting ? "Deleting" : nil) {
            Feedback.play(.delete)
            Task { await account.deleteAccount() }
        }
        LinkButton("Keep my account") { dismiss() }.disabled(account.busy != nil).opacity(account.busy == nil ? 1 : 0.4).padding(.top, 6)
    }
}
