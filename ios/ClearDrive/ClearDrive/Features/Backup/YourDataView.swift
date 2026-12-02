//
//  YourDataView.swift
//  ClearDrive
//
//  Settings > Your data. What this phone keeps, and the ways to save it, bring it back, read it
//  and delete it. No account is needed for any of them.
//

import SwiftUI
import UniformTypeIdentifiers

/// The entry: what Settings opens.
struct YourDataScreen: View {
    @EnvironmentObject private var vehicleStore: VehicleStore
    @Environment(\.carPhotos) private var photos

    var body: some View {
        YourDataView(data: AppData(store: vehicleStore, photos: photos, account: AccountFeature.shared, sections: AppSections.all(store: vehicleStore)),
                     setAside: vehicleStore.setAside.count + SetAsideFiles.all().count)
            .environment(\.lineupGarage, vehicleStore.savedVehicles)
    }
}

struct YourDataView: View {
    let data: AppData
    /// How much saved data could not be read and was set aside.
    var setAside = 0
    @State private var summary = DataSummary()
    @State private var cars: [LineupCar] = []
    @State private var isLoaded = false
    @State private var page: Page?
    @State private var isChoosing = false
    @State private var restore: RestoreSource?
    @State private var export: BackupDocument?
    @State private var outcome: Outcome?
    @State private var cloudDate: Date?
    @State private var isCloudBusy = false

    @Environment(\.lineupGarage) private var garage
    @Namespace private var zoom
    enum Page: Hashable { case save, erase, account, setAside }

    private struct Outcome: Equatable {
        let kind: DataOutcome.Kind
        let title: String
        var detail: String?
    }

    var body: some View {
        DataPage("Your data", cars: cars, rewind: outcome?.title ?? "") {
            if isLoaded {
                Prose(summary.isEmpty ? "Nothing is saved on this phone yet" : "On this phone", .name)
                    .accessibilityAddTraits(.isHeader)
                Prose(summary.isEmpty ? "Scan a car, or bring back a backup." : summary.line)
                    .foregroundStyle(Palette.subtext)
                    .padding(.top, 4)
                    .padding(.bottom, 20)
            }
            if let outcome { DataOutcome(kind: outcome.kind, title: outcome.title, detail: outcome.detail) }

            DataRules {
                if setAside > 0 {
                    DataButton(title: "Saved data", detail: "Some could not be read. Set aside on this phone, not deleted", opens: true) { page = .setAside }.opensFrom(Page.setAside, zoom)
                }
                DataButton(title: "Save a backup file", detail: summary.isEmpty ? "There is nothing to save yet" : "To Files, iCloud Drive or anywhere you keep things", opens: !summary.isEmpty) { page = .save }
                    .disabled(summary.isEmpty)
                    .opensFrom(Page.save, zoom)
                DataButton(title: "Restore a backup", detail: "See what is in it before anything changes", opens: true) {
                    outcome = nil
                    isChoosing = true
                }
                cloudRows
                if data.account.isConfigured {
                    DataButton(title: "Account", detail: data.account.dataDetail, opens: true) { page = .account }
                        .opensFrom(Page.account, zoom)
                }
            }

            DataHeading("Read it yourself")
            DataRules {
                DataButton(title: "Export as JSON", detail: "Cars with their VINs, scans and services as text. Photos are not in it.", action: makeExport)
                    .disabled(summary.isEmpty)
            }

            DataHeading("Delete")
            DataRules {
                DataButton(title: "Delete everything", detail: "Cars, scans, photos, reminders and the rest", color: .dataDanger, opens: true) { page = .erase }
                    .opensFrom(Page.erase, zoom)
            }
        }
        .navigationDestination(item: $page) { page in
            Group {
                switch page {
                case .save: SaveBackupView(data: data, summary: summary, cars: cars)
                case .erase: DeleteEverythingView(data: data)
                case .account: AccountView(data: data)
                case .setAside: SetAsideView()
                }
            }
            .environment(\.lineupGarage, garage)
            .pushed()
            .navigationTransition(.zoom(sourceID: page, in: zoom))
        }
        .task(id: page) { await load() }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): restore = .file(url)
            case .failure: outcome = Outcome(kind: .bad, title: ArchiveProblem.unreadable.title, detail: ArchiveProblem.unreadable.message)
            }
        }
        .sheet(item: $restore, onDismiss: { Task { await load() } }) { RestoreView(data: data, source: $0) }
        .fileExporter(isPresented: Binding { export != nil } set: { if !$0 { export = nil } }, document: export,
                      contentType: .json, defaultFilename: export?.name) { result in
            switch result {
            case .success: finish(Outcome(kind: .good, title: "Export saved", detail: "It is not locked. Anyone who has the file can read it."))
            case .failure: outcome = Outcome(kind: .bad, title: "The export was not saved", detail: "Try another place to keep it.")
            }
        }
    }

    @ViewBuilder private var cloudRows: some View {
        if data.cloud.isConfigured {
            DataButton(title: "Back up to iCloud", detail: cloudDate.map { "Last saved \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "No backup there yet") {
                Task { await saveToCloud() }
            }
            .disabled(isCloudBusy || summary.isEmpty)
            if cloudDate != nil {
                DataButton(title: "Restore from iCloud", opens: true) { Task { await loadFromCloud() } }.disabled(isCloudBusy)
            }
        } else {
            // Said, not offered: there is nothing to press until it exists.
            DataRow(title: "iCloud", value: "Not set up").accessibilityElement(children: .combine)
        }
    }

    private func load() async {
        let fresh = await data.summary()
        let drawn = await LineupCar.make(fresh.cars)
        withAnimation(isLoaded ? Motion.unfold : nil) {
            summary = fresh
            cars = drawn
            isLoaded = true
        }
        if data.cloud.isConfigured { cloudDate = try? await data.cloud.date() }
    }

    private func makeExport() {
        outcome = nil
        do {
            let name = BackupArchive.fileName(.now).replacingOccurrences(of: "backup", with: "export").replacingOccurrences(of: ".\(BackupArchive.fileExtension)", with: ".json")
            export = BackupDocument(data: try data.export(), name: name)
        } catch { outcome = Outcome(kind: .bad, title: "The export could not be made", detail: "Nothing was changed.") }
    }

    private func saveToCloud() async {
        isCloudBusy = true
        defer { isCloudBusy = false }
        do {
            try await data.cloud.save(data.archive(includingPhotos: true).file())
            cloudDate = try await data.cloud.date()
            finish(Outcome(kind: .good, title: "Backed up to iCloud"))
        } catch { outcome = Outcome(kind: .bad, title: "iCloud did not save it", detail: "Check your connection and your iCloud storage. The last backup is still there.") }
    }

    private func loadFromCloud() async {
        isCloudBusy = true
        defer { isCloudBusy = false }
        do {
            guard let file = try await data.cloud.load() else { throw ArchiveProblem.unreadable }
            restore = .archive(try BackupArchive(file: file), from: "iCloud")
        } catch { outcome = Outcome(kind: .bad, title: "iCloud did not answer", detail: "Nothing on this phone was changed.") }
    }

    private func finish(_ outcome: Outcome) {
        Feedback.play(.value)
        withAnimation(Motion.settle) { self.outcome = outcome }
    }
}

// MARK: - The file

struct BackupDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    static let writableContentTypes: [UTType] = [.data, .json]
    let data: Data
    let name: String

    init(data: Data, name: String) {
        self.data = data
        self.name = name
    }

    init(configuration: ReadConfiguration) throws { throw CocoaError(.featureUnsupported) }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

// MARK: - Saving

struct SaveBackupView: View {
    let data: AppData
    let summary: DataSummary
    let cars: [LineupCar]
    @State private var withPhotos: Bool
    @State private var state: Phase
    @State private var document: BackupDocument?
    @State private var isLocked = true
    @State private var passphrase = ""
    @State private var again = ""
    @FocusState private var typing: Field?
    private enum Field { case first, again }

    enum Phase: Equatable { case ready, working, saved(String), failed }

    init(data: AppData, summary: DataSummary, cars: [LineupCar], state: Phase = .ready) {
        self.data = data
        self.summary = summary
        self.cars = cars
        _state = State(initialValue: state)
        _withPhotos = State(initialValue: summary.photos > 0)
    }

    var body: some View {
        DataPage("Save a backup file", cars: cars, foot: AnyView(typingFoot), rewind: state == .ready || state == .working ? "" : "\(state)") {
            if case .saved(let name) = state {
                DataOutcome(kind: .good, title: "Backup saved", detail: name)
            } else if state == .failed {
                DataOutcome(kind: .bad, title: "The backup was not saved", detail: "Try another place to keep it. Nothing on this phone was changed.")
            }
            DataRules {
                DataRow(title: "Cars", value: summary.cars.count.formatted())
                DataRow(title: "Scans", detail: summary.span.map { Self.words($0) }, value: summary.scans.formatted())
                DataRow(title: "Services, mileage and oil changes", value: summary.services == 0 ? nil : summary.services.formatted())
                if summary.photos > 0 {
                    DataToggle(title: "Car photos", detail: "\(summary.photos.formatted()) you took, \(summary.photoBytes.asBytes)", isOn: $withPhotos)
                } else {
                    DataRow(title: "Car photos", value: "None yet")
                }
            }
            DataRules {
                DataToggle(title: "Lock it with a passphrase", detail: "The file holds your cars' VINs and scans", isOn: $isLocked.animation(Motion.unfold))
            }
            .padding(.top, 14)
            if isLocked {
                PassphraseField(title: "Passphrase", text: $passphrase, isNew: true, hint: "At least \(BackupLock.shortest) characters", next: true) { typing = .again }
                    .focused($typing, equals: .first)
                PassphraseField(title: "The same again", text: $again, isNew: true, hint: "The same passphrase, so a slip is noticed")
                    .focused($typing, equals: .again)
                if let problem { Prose(problem, .label).foregroundStyle(Palette.subtext).padding(.top, 8) }
            }
            DataMainButton(title: "Save backup file", working: state == .working ? "Putting it together" : nil, identifier: "backup.save") { Task { await prepare() } }
                .disabled(isLocked && !isReady)
            if isLocked {
                DataNote("Nobody can open it without the passphrase, and ClearDrive cannot look it up. Keep it somewhere safe.")
            } else {
                DataNote("The file is not locked. It has your cars' VINs and their scans in readable form, so keep it somewhere private.",
                         "ClearDrive never sees it, and it stays readable if you delete the app.")
            }
        }
        .fileExporter(isPresented: Binding { document != nil } set: { if !$0 { document = nil } }, document: document,
                      contentTypes: [.data], defaultFilename: document?.name) { result in
            switch result {
            case .success(let url):
                Feedback.play(.value)
                withAnimation(Motion.settle) { state = .saved(url.lastPathComponent) }
            case .failure: withAnimation(Motion.settle) { state = .failed }
            }
        } onCancellation: { state = .ready }
    }

    /// Over the keyboard, so the button is never under it.
    private var typingFoot: some View {
        SheetFoot(title: "Save backup file", isValid: !isLocked || isReady, missing: BackupLock.isLongEnough(passphrase) ? "Type it the same twice" : "At least \(BackupLock.shortest) characters",
                  ground: Palette.page, onlyTyping: true, identifier: "backup.save.typing") {
            Keyboard.close()
            Task { await prepare() }
        }
    }

    private var isReady: Bool { BackupLock.isLongEnough(passphrase) && passphrase == again }

    /// What still has to be typed. Nil when it is done.
    private var problem: String? {
        if !BackupLock.isLongEnough(passphrase) { return "Use at least \(BackupLock.shortest) characters. A few words are easiest to remember." }
        return passphrase == again ? nil : "Type the same passphrase twice."
    }

    private func prepare() async {
        state = .working
        do {
            let archive = try await data.archive(includingPhotos: withPhotos)
            var file = try await archive.writing()
            if isLocked { file = try await BackupLock.locking(file, passphrase: passphrase) }
            document = BackupDocument(data: file, name: BackupArchive.fileName(archive.created))
            state = .ready
        } catch { withAnimation(Motion.settle) { state = .failed } }
    }

    static func words(_ span: ClosedRange<Date>) -> String {
        let first = span.lowerBound.formatted(date: .abbreviated, time: .omitted), last = span.upperBound.formatted(date: .abbreviated, time: .omitted)
        return first == last ? first : "\(first) to \(last)"
    }
}

/// A passphrase, hidden as it is typed.
struct PassphraseField: View {
    let title: String
    @Binding var text: String
    /// Being chosen, so the phone may offer to make and keep one.
    var isNew = false
    var hint = "Hidden as it is typed"
    /// Return goes on to another field.
    var next = false
    var submit: () -> Void = {}
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Prose(title, .label).foregroundStyle(Palette.subtext).accessibilityHidden(true)
            SecureField("", text: $text, prompt: Text("Type it here").foregroundStyle(Palette.subtext))
                .font(Face.body.font(size: Face.body.scaledSize(typeSize)))
                .foregroundStyle(Palette.ink)
                .tint(Palette.link)
                .textContentType(isNew ? .newPassword : .password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(next ? .next : .done)
                .onSubmit(submit)
                // Its characters are never said, only how many there are.
                .spokenField(title, value: text.isEmpty ? "" : "\(text.count) characters", hint: hint)
                .frame(minHeight: Measure.target)
            Hairline()
        }
        .padding(.top, 12)
    }
}

// MARK: - Deleting

struct DeleteEverythingView: View {
    let data: AppData
    @State private var isAsking = false
    @State private var isWorking = false
    @State private var outcomes: [EraseOutcome]
    @Environment(\.dataDemo) private var demo

    init(data: AppData, outcomes: [EraseOutcome] = []) {
        self.data = data
        _outcomes = State(initialValue: outcomes)
    }

    private var items: [(String, String?)] {
        var items: [(String, String?)] = []
        if data.account.isSignedIn { items.append(("Your account", "And the backup in it")) }
        if data.cloud.isConfigured { items.append(("The backup in iCloud", nil)) }
        items += [("Every car", "With its mileage, services and reminders"), ("Every scan", "And cars marked as not yours"), ("Car photos", "The ones you took")]
        items += data.sections.map { ($0.name, nil) }
        items.append(("Downloads and temporary files", nil))
        return items
    }

    var body: some View {
        DataPage("Delete everything", rewind: outcomes.map { "\($0.name) \($0.isDone)" }) {
            if outcomes.isEmpty || isWorking {
                Prose("This empties ClearDrive on this phone", .name).accessibilityAddTraits(.isHeader)
                Prose("It cannot be undone.").foregroundStyle(Palette.subtext).padding(.top, 4).padding(.bottom, 18)
                DataRules {
                    ForEach(items, id: \.0) { DataRow(title: $0.0, detail: $0.1) }
                }
                DataNote("Units and sound settings stay.",
                         "Backup files you saved are yours to delete. ClearDrive cannot reach them.",
                         "Scans you ran were sent to ClearDrive's server to be read. Deleting here does not remove what the server kept. To ask about that, write to support.")
                if data.account.isConfigured && !data.account.isSignedIn { DataNote("If you have an account, sign in first so it is deleted too.") }
                DataDangerButton(title: "Delete everything", working: isWorking ? "Deleting" : nil) { isAsking = true }.padding(.top, 8)
            } else {
                result
            }
        }
        .environment(\.pageIsHeld, isWorking)
        .navigationBarBackButtonHidden(isWorking)
        #if DEBUG
        .task {
            if demo == "ask" { isAsking = true }
            if demo == "run" { await erase() }
        }
        #endif
        .alert("Delete everything?", isPresented: $isAsking) {
            Button("Cancel", role: .cancel) {}
            Button("Delete everything", role: .destructive) { Task { await erase() } }
        } message: {
            Text(data.account.isSignedIn ? "Every car, scan, photo and reminder on this phone, and your account with its backup, will be gone."
                                         : "Every car, scan, photo and reminder on this phone will be gone. Without a backup file there is no way back.")
        }
    }

    @ViewBuilder private var result: some View {
        let left = outcomes.filter { !$0.isDone }
        if left.isEmpty {
            DataOutcome(kind: .good, title: "Everything is deleted", detail: "ClearDrive is empty on this phone.")
        } else {
            DataOutcome(kind: .bad, title: "Some of it could not be deleted", detail: "Try again. What is done stays done.")
        }
        DataRules {
            ForEach(outcomes) { DataRow(title: $0.name, value: $0.isDone ? "Deleted" : "Still here") }
        }
        .padding(.top, 8)
        if !left.isEmpty {
            DataMainButton(title: "Try again") { Task { await erase() } }
            if left.contains(where: { $0.name == "Account and its backup" }) {
                DataNote("Your account is still on the server and you are still signed in. Check your connection, then try again.")
            }
        }
    }

    private func erase() async {
        isWorking = true
        Feedback.play(.delete)
        let done = await data.eraseEverything()
        withAnimation(Motion.settle) {
            outcomes = done
            isWorking = false
        }
    }
}
