//
//  BackupDemo.swift
//  ClearDrive
//
//  DEBUG only. `-backupDemo <state>` opens one state of Your data or Account on made-up cars, with
//  stores, server and Keychain in memory. `-backupA4 path` and `-backupLC path` are two cut-outs,
//  `-backupScroll YES` starts at the bottom. States are the cases below.
//

#if DEBUG
import AuthenticationServices
import SwiftUI
import UIKit

@objc(CDBackupDemo)
final class BackupDemo: NSObject {
    private static var window: UIWindow?

    /// Called by BackupDemoLaunch.m when the app's scene first becomes active.
    @objc static func show(in scene: UIWindowScene) {
        guard window == nil else { return }
        scene.windows.forEach { $0.rootViewController = UIViewController() }
        let demo = UIWindow(windowScene: scene)
        demo.rootViewController = UIHostingController(rootView: BackupDemoRoot(state: UserDefaults.standard.string(forKey: "backupDemo") ?? "data"))
        demo.windowLevel = .normal + 1
        demo.makeKeyAndVisible()
        window = demo
    }
}

/// Stands in for Settings underneath.
private struct BackupDemoRoot: View {
    let state: String
    @State private var world: DemoWorld?

    var body: some View {
        Group {
            if let world { world.view } else { Palette.page.ignoresSafeArea() }
        }
        .environment(\.dataDemoAnchor, UserDefaults.standard.bool(forKey: "backupScroll") ? .bottom : nil)
        .dataLook()
        .environment(\.scenePhase, .active)
        .task { world = await DemoWorld.make(state) }
    }
}

private final class DemoPictures: CarPictureStore, @unchecked Sendable {
    var held: [UUID: Data] = [:]
    var fails = false

    func data(for id: UUID) async throws -> Data? { held[id] }
    func write(_ data: Data, for id: UUID) async throws {
        if fails { throw CocoaError(.fileWriteOutOfSpace) }
        held[id] = data
    }
    func delete(for id: UUID) async throws { held[id] = nil }
    func removeAll() async throws { held = [:] }
}

private final class DemoRecords: GarageRecordStore {
    var held = GarageRecords()

    func read() throws -> GarageRecords { held }
    func check(_ records: GarageRecords) throws { _ = try normalized(records) }
    func normalized(_ records: GarageRecords) throws -> GarageRecords {
        let scratch = UserDefaults(suiteName: "BackupDemoCheck")!
        return try VehicleRecordStore(store: VehicleStore(defaults: scratch), defaults: scratch).normalized(records)
    }
    func replace(with records: GarageRecords) throws { held = records }
    func erase() { held = GarageRecords() }
    func readable() throws -> JSONValue { .object([:]) }
}

private final class DemoCloud: CloudBackup {
    let isConfigured = true
    func date() async throws -> Date? { Date(timeIntervalSince1970: 1_796_000_000) }
    func save(_ data: Data) async throws {}
    func load() async throws -> Data? { nil }
    func delete() async throws {}
}

private struct DemoWorld {
    let view: AnyView

    static func make(_ state: String) async -> DemoWorld {
        let records = DemoRecords(), pictures = DemoPictures(), server = FakeAccountServer(), secrets = MemorySecrets()
        let suite = UserDefaults(suiteName: "BackupDemo")!
        suite.removePersistentDomain(forName: "BackupDemo")
        let isAccount = ["account", "code", "enter", "gone"].contains { state.hasPrefix($0) }
        let credentials = FakeCredentials()
        let account = AccountModel(isConfigured: isAccount || state == "data-account", client: server, secrets: secrets, credentials: credentials, defaults: suite)
        let unknown = UnknownFields(file: .temporaryDirectory.appending(path: "BackupDemo.json"))
        let erasers = [EraseStep("Reminders") {}, EraseStep("Downloaded and temporary files") {}]
        let data = AppData(records: records, pictures: pictures, sections: [], unknown: unknown, cloud: state == "data-icloud" ? DemoCloud() : NoCloudBackup(),
                           account: account, erasers: erasers, app: "1.0.0", now: { Date(timeIntervalSince1970: 1_796_000_000) })

        // The other phone's backup: three cars, one of them here already.
        let all = Demo.records(cars: [0, 1, 2])
        records.held = all
        pictures.held = Demo.photos()
        let archive = try! await data.archive(includingPhotos: true)
        let file = try! archive.file()
        switch state {
        case "data-empty", "restore-first", "account-empty": records.held = GarageRecords(); pictures.held = [:]
        case "data-one", "save-nophotos", "account-two": records.held = Demo.records(cars: [0])
        case _ where state.hasPrefix("restore"): records.held = Demo.records(cars: [0, 3], scansOfFirst: 2)
        default: break
        }
        if state == "save-nophotos" { pictures.held = [:] }
        if state.hasPrefix("restore") && state != "restore-nothing" { pictures.held = pictures.held.filter { $0.key == Demo.ids[0] } }
        if state == "restore-nothing" { records.held = all }

        func page(_ content: some View, _ step: String = "") -> DemoWorld {
            DemoWorld(view: AnyView(NavigationStack { content }.environment(\.dataDemo, step)))
        }
        func restore(_ file: Data, _ step: String = "") -> DemoWorld {
            let url = URL.temporaryDirectory.appending(path: "demo.cleardrive")
            try? file.write(to: url)
            return DemoWorld(view: AnyView(DemoSheet { RestoreView(data: data, source: .file(url)) }.environment(\.dataDemo, step)))
        }
        func header(_ version: String) -> Data { Data(#"{"format":"cleardrive-backup","version":\#(version)}"#.utf8) + Data([10]) }
        let summary = await data.summary(), cars = await LineupCar.make(summary.cars)
        func signIn() async {
            await account.prepare()
            await account.signIn(token: FakeAccountServer.token(challenge: account.challenge ?? ""), user: "user-1")
        }

        switch state {
        case "save": return page(SaveBackupView(data: data, summary: summary, cars: cars))
        case "save-nophotos": return page(SaveBackupView(data: data, summary: summary, cars: cars))
        case "save-working": return page(SaveBackupView(data: data, summary: summary, cars: cars, state: .working))
        case "save-saved": return page(SaveBackupView(data: data, summary: summary, cars: cars, state: .saved(BackupArchive.fileName(archive.created))))
        case "save-failed": return page(SaveBackupView(data: data, summary: summary, cars: cars, state: .failed))

        case "restore", "restore-first", "restore-nothing": return restore(file)
        case "restore-locked": return restore((try? BackupLock.lock(file, passphrase: "four plain words here")) ?? file)
        case "restore-replace": return restore(file, "replace")
        case "restore-replace-ask": return restore(file, "replace-ask")
        case "restore-done": return restore(file, "merge-run")
        case "restore-replaced": return restore(file, "replace-run")
        case "restore-failed":
            pictures.fails = true
            return restore(file, "merge-run")
        case "restore-empty": return restore(Data())
        case "restore-unreadable":
            return DemoWorld(view: AnyView(DemoSheet { RestoreView(data: data, source: .file(URL(filePath: "/nowhere/backup.cleardrive"))) }))
        case "restore-notabackup": return restore(Data("hello".utf8))
        case "restore-export": return restore(Data(#"{"format":"cleardrive-export"}"#.utf8))
        case "restore-sealed": return restore(try! BackupSeal.seal(file, with: BackupSeal.newKey()))
        case "restore-newer": return restore(header("2"))
        case "restore-older": return restore(header("0"))
        case "restore-damaged": return restore(file.dropLast(20))
        case "restore-unknown":
            var odd = archive
            odd.content["vehicles"] = .array([.object(["id": .string(UUID().uuidString), "vehicle": .object(["shape": .string("new")])])])
            return restore(try! odd.file())

        case "delete": return page(DeleteEverythingView(data: data))
        case "delete-ask": return page(DeleteEverythingView(data: data), "ask")
        case "delete-done": return page(DeleteEverythingView(data: data), "run")
        case "delete-partial", "account-delete-partial":
            return page(DeleteEverythingView(data: data, outcomes: [EraseOutcome(name: "Account and its backup", isDone: false), EraseOutcome(name: "Cars, scans, services and mileage", isDone: true), EraseOutcome(name: "Car photos", isDone: true), EraseOutcome(name: "Reminders", isDone: true)]))
        case "account-delete-everything":
            await signIn()
            return page(DeleteEverythingView(data: data))

        case "account-offline":
            server.fails = .offline
            return page(AccountView(data: data))
        case "account-off":
            server.fails = .unavailable
            return page(AccountView(data: data))
        case "account-signing":
            server.hangs = "signIn"
            await account.prepare()
            Task { await signIn() }
            return page(AccountView(data: data))
        case "account-refused":
            await account.prepare()
            await account.signIn(token: FakeAccountServer.token(challenge: "other"), user: "user-1")
            return page(AccountView(data: data))
        case "account-revoked":
            await signIn()
            credentials.state = .revoked
            await account.checkCredential()
            return page(AccountView(data: data))
        case "account-none", "account-empty":
            await signIn()
            return page(AccountView(data: data))
        case "account-backup", "account-signout", "account-delete-backup", "account-missing", "account-restore":
            await signIn()
            await account.backUp(file)
            account.notice = nil
            if state == "account-missing" { secrets.items = secrets.items.filter { !$0.key.syncs } }
            return page(AccountView(data: data), ["account-signout": "signout", "account-delete-backup": "deletebackup", "account-missing": "open", "account-restore": "open"][state] ?? "")
        case "account-saved":
            await signIn()
            return page(AccountView(data: data), "backup")
        case "account-sending":
            await signIn()
            server.hangs = "save"
            return page(AccountView(data: data), "backup")
        case "account-opening":
            await signIn()
            await account.backUp(file)
            account.notice = nil
            server.hangs = "load"
            return page(AccountView(data: data), "open")
        case "account-large":
            await signIn()
            server.maxBytes = 200_000
            return page(AccountView(data: data), "backup")
        case "account-other":
            await signIn()
            server.accounts["user-1"] = (Data([1]), AccountBackupInfo(bytes: 1, revision: "theirs", saved_at: 1_795_900_000))
            return page(AccountView(data: data), "backup")
        case "account-unchecked":
            await signIn()
            server.fails = .offline
            return page(AccountView(data: data))
        case "account-ended":
            await signIn()
            server.sessions = [:]
            return page(AccountView(data: data))
        case "account-delete1", "account-delete2":
            await signIn()
            return page(DeleteAccountView(account: account, isLastStep: state == "account-delete2"))
        case "account-deleting":
            await signIn()
            server.hangs = "deleteAccount"
            Task { await account.deleteAccount() }
            return page(DeleteAccountView(account: account, isLastStep: true))
        case "account-delete-failed":
            await signIn()
            server.fails = .offline
            await account.deleteAccount()
            return page(DeleteAccountView(account: account, isLastStep: true))
        case "account-deleted":
            await signIn()
            await account.deleteAccount()
            return page(AccountView(data: data))
        case "code", "code-shown":
            await signIn()
            return page(RecoveryCodeView(account: account, isShown: state == "code-shown"))
        case "code-failed":
            await signIn()
            secrets.fails = true
            return page(RecoveryCodeView(account: account))
        case "enter", "enter-wrong":
            return DemoWorld(view: AnyView(DemoSheet {
                EnterCodeView(account: account, text: state == "enter" ? "" : "7Q2M 9K4T", problem: state == "enter" ? nil : "That code is not right. Check each group and try again.") { _ in }
            }))
        case _ where state.hasPrefix("account"): return page(AccountView(data: data))
        default: return page(YourDataView(data: data))
        }
    }
}

private struct DemoSheet<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var isShown = true

    var body: some View { Palette.page.ignoresSafeArea().sheet(isPresented: $isShown) { content } }
}

/// Made-up cars. Every scan is marked synthetic.
private enum Demo {
    static let ids = (1...4).map { UUID(uuidString: "00000000-0000-0000-0000-00000000000\($0)")! }

    static func photos() -> [UUID: Data] {
        [("backupA4", ids[0]), ("backupLC", ids[1])].reduce(into: [:]) { out, photo in
            if let path = UserDefaults.standard.string(forKey: photo.0), let data = UIImage(contentsOfFile: path)?.pngData(), let clean = CarPhotoFiles.cleaned(data) { out[photo.1] = clean }
        }
    }

    static func records(cars: [Int], scansOfFirst: Int = 5) -> GarageRecords {
        let vehicles = [VehicleInfo(vin: "FIXTUREA4PRESTIGE", year: "2025", make: "Audi", model: "A4", trim: "Prestige"),
                        VehicleInfo(vin: "FIXTURELANDCRUISE", year: "2014", make: "Toyota", model: "Land Cruiser"),
                        VehicleInfo(year: "2004", make: "Volvo", model: "V70"),
                        VehicleInfo(year: "2016", make: "Buick", model: "Enclave")]
        var out = GarageRecords()
        for index in cars {
            var saved = SavedVehicle(id: ids[index], vehicle: vehicles[index], dateAdded: Date(timeIntervalSince1970: 1_750_000_000), lastScanned: Date(timeIntervalSince1970: 1_790_000_000), currentMileage: 47_832)
            if index < 2 {
                var service = ServiceRecord(type: .oilChange, date: Date(timeIntervalSince1970: 1_780_000_000), mileage: 44_072)
                service.id = ids[index]
                saved.serviceHistory = [service]
            }
            out.vehicles.append(json(saved))
            for number in 0..<(index == 0 ? scansOfFirst : 3) {
                var scan = ScanResult(vehicle: vehicles[index], codes: [], safetyRating: .safe, timestamp: Date(timeIntervalSince1970: 1_790_000_000 - Double(number * 30 + index) * 86_400))
                scan.id = UUID(uuidString: String(format: "00000000-0000-0000-000%d-%012d", index, number))!
                scan.isSynthetic = true
                out.scans.append(json(scan))
            }
        }
        out.scans.sort { ($0["timestamp"]?.number ?? 0) > ($1["timestamp"]?.number ?? 0) }
        return out
    }

    private static func json(_ value: some Encodable) -> JSONValue { try! JSONValue.parse(JSONEncoder().encode(value)) }
}
#endif
