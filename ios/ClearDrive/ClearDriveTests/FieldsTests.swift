//
//  FieldsTests.swift
//  ClearDriveTests
//
//  Every field in the app says its name, what is in it and what it is for.
//

import XCTest
import SwiftUI
@testable import ClearDrive

@MainActor
final class FieldsTests: XCTestCase {
    nonisolated deinit {}

    /// What the forms hold is kept: letting main-actor objects go inside a test can abort in the
    /// Swift runtime, which is nothing to do with any of them.
    nonisolated(unsafe) private static var kept: [Any] = []

    /// What each form is, as it opens and filled in.
    private var forms: [(name: String, fields: Int, view: AnyView)] {
        let defaults = UserDefaults(suiteName: "FieldsTests")!
        defaults.removePersistentDomain(forName: "FieldsTests")
        let store = VehicleStore(defaults: defaults, photos: CarPhotoStore(directory: .temporaryDirectory.appending(path: "FieldsTests")))
        store.saveVehicle(VehicleInfo(year: "2025", make: "Audi", model: "A4"))
        let id = store.savedVehicles[0].id, car = store.savedVehicles[0]
        let logbook = LogbookStore(fileURL: .temporaryDirectory.appending(path: "FieldsTests.json"))
        let units = LogbookUnits(locale: Locale(identifier: "en_US"))
        let api = APIClient(), server = FakeAccountServer(), secrets = MemorySecrets(), credentials = FakeCredentials()
        func any(_ view: some View) -> AnyView { AnyView(view.environmentObject(store).environmentObject(api)) }
        let account = AccountModel(isConfigured: true, client: server, secrets: secrets, credentials: credentials, defaults: defaults)
        Self.kept += [store, logbook, api, server, secrets, credentials, account] as [Any]
        return [
            ("log a service", 3, any(LogServiceForm(vehicleName: "Car", currentMiles: 47_832, car: car) { _ in })),
            ("set mileage", 1, any(SetMileageForm(vehicleName: "Car", detectedMiles: nil, initialMiles: 47_832, car: car) { _ in })),
            ("log an oil change", 1, any(LogOilChangeForm(vehicleName: "Car", currentMiles: 47_832, car: car) { _, _ in })),
            ("interval", 2, any(IntervalForm(vehicleID: id, type: .oilChange))),
            ("fill-up", 4, any(LogEntryForm(carID: id, existing: nil, store: logbook, units: units, car: car, carName: "Car"))),
            ("expense", 3, any(LogEntryForm(carID: id, existing: nil, store: logbook, units: units, car: car, carName: "Car", startsAs: .expense))),
            ("passphrase", 1, any(PassphraseField(title: "Passphrase", text: .constant("secret words")))),
            ("recovery code", 1, any(EnterCodeView(account: account) { _ in })),
            ("VIN", 1, any(VINScanView(way: .typed, typed: "1M8", onVIN: { _ in }, onCancel: {})))
        ]
    }

    func testEveryFieldOfEveryFormIsSpoken() async throws {
        Spoken.turnOn()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for form in forms {
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 402, height: 1_800)
            window.rootViewController = UIHostingController(rootView: form.view)
            window.isHidden = false
            try await Task.sleep(for: .milliseconds(900))
            let fields = Spoken.fields(in: window)
            XCTAssertEqual(fields.count, form.fields, "\(form.name): \(fields.map(\.label))")
            for field in fields {
                XCTAssertFalse(field.label.isEmpty, form.name)
                XCTAssertFalse(field.value.isEmpty, "\(form.name): \(field.label) has no value")
                XCTAssertFalse(field.hint.isEmpty, "\(form.name): \(field.label) has no hint")
                XCTAssertFalse(field.value.contains("secret"), "a passphrase is never read out")
            }
            XCTAssertEqual(Set(fields.map(\.label)).count, fields.count, "\(form.name): two fields of one name")
            window.isHidden = true
            Self.kept.append(window)
        }
    }

    /// Nothing typed into can be added without saying all three.
    func testNoFieldIsMadeWithoutItsWords() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "ClearDrive")
        var count = 0
        for case let file as URL in try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        where file.pathExtension == "swift" {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for (index, line) in lines.enumerated() where line.contains("TextField(") || line.contains("SecureField(") || line.contains("TextEditor(") {
                let indent = line.prefix { $0 == " " }.count
                // Its own modifiers are the lines after it that are further in.
                let own = lines[(index + 1)...].prefix { $0.prefix { $0 == " " }.count > indent || $0.isEmpty }
                XCTAssertTrue(own.contains { $0.contains(".spokenField(") }, "\(file.lastPathComponent):\(index + 1)")
                count += 1
            }
        }
        XCTAssertGreaterThan(count, 7)
    }
}

/// What VoiceOver would be told of a window's fields.
@MainActor
private enum Spoken {
    struct Field { let label, value, hint: String }

    /// SwiftUI makes its accessibility elements only when something asks.
    static func turnOn() {
        let root = ProcessInfo.processInfo.environment["IPHONE_SIMULATOR_ROOT"] ?? ""
        guard let library = dlopen(root + "/usr/lib/libAccessibility.dylib", RTLD_NOW), let symbol = dlsym(library, "_AXSSetAutomationEnabled") else { return }
        typealias Set = @convention(c) (Int32) -> Void
        unsafeBitCast(symbol, to: Set.self)(1)
    }

    static func fields(in root: NSObject) -> [Field] {
        var seen: Set<ObjectIdentifier> = [], found: [Field] = []
        func walk(_ node: NSObject, _ depth: Int) {
            guard depth < 90, seen.insert(ObjectIdentifier(node)).inserted else { return }
            if isField(node) {
                found.append(Field(label: node.accessibilityLabel ?? "", value: node.accessibilityValue ?? "", hint: node.accessibilityHint ?? ""))
                return
            }
            var children: [NSObject] = (node.accessibilityElements ?? []).compactMap { $0 as? NSObject }
            if children.isEmpty {
                let count = node.accessibilityElementCount()
                if count != NSNotFound, count > 0, count < 500 { children = (0..<count).compactMap { node.accessibilityElement(at: $0) as? NSObject } }
            }
            if children.isEmpty, let view = node as? UIView { children = view.subviews }
            for child in children { walk(child, depth + 1) }
        }
        walk(root, 0)
        return found
    }

    /// The trait a place to type has.
    private static func isField(_ node: NSObject) -> Bool {
        node is UITextField || node is UITextView || node.accessibilityTraits.rawValue & (1 << 18) != 0
    }
}
