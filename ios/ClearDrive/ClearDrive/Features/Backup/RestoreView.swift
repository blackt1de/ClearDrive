//
//  RestoreView.swift
//  ClearDrive
//
//  What is in a backup, before anything changes, and the choice between adding it to this phone
//  and putting it in place of what is here.
//

import SwiftUI

enum RestoreSource: Identifiable, Equatable {
    case file(URL)
    /// Already read, and where it came from.
    case archive(BackupArchive, from: String)

    var id: String {
        switch self {
        case .file(let url): url.absoluteString
        case .archive(let archive, let from): "\(from) \(archive.created.timeIntervalSince1970)"
        }
    }
}

struct RestoreView: View {
    let data: AppData
    let source: RestoreSource
    /// After it is done.
    var didRestore: () -> Void = {}
    @State private var phase = Phase.reading
    @State private var mode = RestoreMode.merge
    @State private var cars: [LineupCar] = []
    @State private var isAsking = false
    @State private var passphrase = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dataDemo) private var demo
    @Environment(\.dynamicTypeSize) private var typeSize

    enum Phase {
        case reading
        /// Waiting for its passphrase. `wrong` after one that did not open it.
        case locked(wrong: Bool)
        case opening
        case refused(title: String, message: String)
        case preview(merge: RestorePlan, replace: RestorePlan, failed: Bool)
        case restoring(RestorePlan)
        case done(RestorePlan)
    }

    var body: some View {
        NavigationStack {
            DataPage(title, cars: cars, surface: Palette.surface, close: close, foot: foot, rewind: title) { content }
                // Nothing to leave by while it is being written.
                .environment(\.pageIsHeld, isRestoring)
        }
        .sheetRoot()
        .appSheet()
        .interactiveDismissDisabled(isRestoring)
        .task {
            await read()
            #if DEBUG
            if demo.hasPrefix("replace") { mode = .replace }
            if demo.hasSuffix("ask") { isAsking = true }
            if demo.hasSuffix("run") { await restore() }
            #endif
        }
    }

    private var foot: AnyView? {
        guard case .locked = phase else { return nil }
        return AnyView(SheetFoot(title: "Open the backup", isValid: !passphrase.isEmpty, missing: "Type the passphrase", identifier: "restore.open") {
            Keyboard.close()
            Task { await unlock() }
        })
    }

    private var close: PageClose? {
        if case .done = phase { return PageClose { dismiss() } }
        return .cancel { dismiss() }
    }

    private var isRestoring: Bool { if case .restoring = phase { true } else { false } }

    private var title: String {
        switch phase {
        case .reading, .locked, .opening, .refused, .preview: "Restore a backup"
        case .restoring: "Restoring"
        case .done: "Restored"
        }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .reading:
            HStack(spacing: 12) {
                ProgressView().tint(Palette.ink)
                Prose("Reading the backup")
            }
            .padding(.top, 12)
        case .locked(let wrong):
            if wrong { DataOutcome(kind: .bad, title: "That did not open it", detail: "The passphrase is different, or the file was changed.") }
            Prose("This backup is locked", .name).accessibilityAddTraits(.isHeader)
            let why = Prose("Type the passphrase it was saved with. ClearDrive does not have it.").foregroundStyle(Palette.subtext)
            // At the largest text the field comes first, so it is there without scrolling.
            if !typeSize.isAccessibilitySize { why.padding(.top, 4) }
            PassphraseField(title: "Passphrase", text: $passphrase, hint: "The one it was saved with") { Task { await unlock() } }
            if typeSize.isAccessibilitySize { why.padding(.top, 14) }
        case .opening:
            HStack(spacing: 12) {
                ProgressView().tint(Palette.ink)
                Prose("Opening the backup")
            }
            .padding(.top, 12)
        case .refused(let title, let message):
            DataOutcome(kind: .bad, title: title, detail: message)
            Prose("Nothing on this phone was changed.", .label).foregroundStyle(Palette.subtext)
        case .preview(let merge, let replace, let failed):
            preview(merge, replace, failed: failed)
        case .restoring(let plan):
            preview(plan, plan, failed: false).disabled(true)
        case .done(let plan):
            DataOutcome(kind: .good, title: plan.mode == .merge ? "Added to this phone" : "This phone now matches the backup", detail: Self.gain(plan))
            if plan.addedCars.isEmpty == false || plan.mode == .replace { DataNote("Reminders come back if they were on and this phone lets ClearDrive send notifications.") }
        }
    }

    @ViewBuilder private func preview(_ merge: RestorePlan, _ replace: RestorePlan, failed: Bool) -> some View {
        let held = DataSummary(merge.archive)
        if failed { DataOutcome(kind: .bad, title: "It could not be restored", detail: "Everything on this phone was put back as it was. Check that there is free space, then try again.") }
        Prose("Saved \(merge.archive.created.formatted(date: .long, time: .shortened))", .name).accessibilityAddTraits(.isHeader)
        Prose(held.isEmpty ? "There are no cars or scans in it." : held.line).foregroundStyle(Palette.subtext).padding(.top, 4)
        if let span = held.span { Prose("Scans from \(SaveBackupView.words(span))", .label).foregroundStyle(Palette.subtext).padding(.top, 2) }

        if merge.before == GarageRecords() {
            Prose("This phone has no cars or scans yet, so all of it is added.").padding(.top, 18)
        } else { choices(merge, replace) }

        let nothing = mode == .merge && merge.changesNothing
        DataMainButton(title: nothing ? "Nothing to add" : mode == .merge ? "Add to this phone" : "Replace", working: isRestoring ? "Restoring" : nil, identifier: "restore.main") {
            if mode == .replace { isAsking = true } else { Task { await restore() } }
        }
        .disabled(nothing)
        // Asked where the button is.
        .confirmationDialog("Replace everything on this phone?", isPresented: $isAsking, titleVisibility: .visible) {
            Button("Replace everything", role: .destructive) { Task { await restore() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(Self.loss(replace))
        }
    }

    private func choices(_ merge: RestorePlan, _ replace: RestorePlan) -> some View {
        DataRules {
            DataChoice(title: "Add to this phone", detail: merge.changesNothing ? "Everything in it is already here." : "\(Self.gain(merge)) Nothing here is changed or removed.", isChosen: mode == .merge) { choose(.merge) }
            DataChoice(title: "Replace what is here", detail: Self.loss(replace), isChosen: mode == .replace) { choose(.replace) }
        }
        .padding(.top, 22)
    }

    /// "1 car, 4 scans and 2 car photos will be added."
    static func gain(_ plan: RestorePlan) -> String {
        var parts: [String] = []
        for (count, word) in [(plan.addedCars.count, "car"), (plan.addedScans, "scan"), (plan.addedServices, "service"), (plan.newPhotos.count, "car photo")] where count > 0 {
            parts.append(DataSummary.count(count, word))
        }
        guard !parts.isEmpty else { return "Missing details are filled in." }
        return "New: \(parts.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))."
    }

    /// What replacing takes away, in numbers.
    static func loss(_ plan: RestorePlan) -> String {
        var parts: [String] = []
        for (count, word) in [(plan.removedCars, "car"), (plan.removedScans, "scan"), (plan.removedPhotos.count, "car photo")] where count > 0 {
            parts.append(DataSummary.count(count, word))
        }
        let kept = plan.archive.photos == nil && !plan.before.vehicles.isEmpty ? " Photos of cars that stay are kept: the backup has none." : ""
        guard !parts.isEmpty else { return "Cars and scans here are set to what the backup says. Nothing is only on this phone.\(kept)" }
        return "Removes \(parts.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))) that \(parts.count == 1 && parts[0].hasPrefix("1 ") ? "is" : "are") only on this phone.\(kept)"
    }

    private func choose(_ new: RestoreMode) {
        guard new != mode else { return }
        Feedback.play(.detent)
        withAnimation(Motion.unfold) { mode = new }
    }

    private func read() async {
        guard case .reading = phase else { return }
        do {
            let archive: BackupArchive = switch source {
            case .file(let url): try await BackupArchive.read(url)
            case .archive(let archive, _): archive
            }
            try await show(archive)
        } catch ArchiveProblem.locked {
            withAnimation(Motion.unfold) { phase = .locked(wrong: false) }
        } catch { refuse(error) }
    }

    private func unlock() async {
        guard case .locked = phase, case .file(let url) = source, !passphrase.isEmpty else { return }
        phase = .opening
        do { try await show(BackupArchive.read(url, passphrase: passphrase)) }
        catch BackupLock.Problem.notOpened { withAnimation(Motion.unfold) { phase = .locked(wrong: true) } }
        catch is BackupLock.Problem { refuse(ArchiveProblem.damaged) }
        catch { refuse(error) }
    }

    private func refuse(_ error: Error) {
        withAnimation(Motion.unfold) {
            if let problem = error as? ArchiveProblem {
                phase = .refused(title: problem.title, message: problem.message)
            } else {
                phase = .refused(title: "This phone's own data could not be read", message: "Unlock the phone and try again.")
            }
        }
    }

    private func show(_ archive: BackupArchive) async throws {
        let merge = try await data.plan(archive, .merge), replace = try await data.plan(archive, .replace)
        let new = Set(merge.addedCars.compactMap(\.id))
        let drawn = await LineupCar.make(DataSummary(archive).cars, new: new)
        withAnimation(Motion.unfold) {
            cars = drawn
            phase = .preview(merge: merge, replace: replace, failed: false)
        }
    }

    private func restore() async {
        guard case .preview(let merge, let replace, _) = phase else { return }
        let plan = mode == .merge ? merge : replace
        phase = .restoring(plan)
        do {
            try await data.restore(plan)
            didRestore()
            Feedback.play(.park)
            withAnimation(Motion.settle) { phase = .done(plan) }
        } catch RestoreFailure.changedMeanwhile {
            // A scan finished while this was open. Look again and ask again.
            phase = .reading
            try? await show(merge.archive)
        } catch {
            withAnimation(Motion.settle) { phase = .preview(merge: merge, replace: replace, failed: true) }
        }
    }
}
