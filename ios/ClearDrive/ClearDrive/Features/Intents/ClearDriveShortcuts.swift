//
//  ClearDriveShortcuts.swift
//  ClearDrive
//
//  Siri and Shortcuts: "Start a scan" and "Open last result". Both open the app and hand the
//  request to the router; the intents carry no data and read nothing from the car.
//

import AppIntents

struct StartScanIntent: AppIntent {
    static let title: LocalizedStringResource = "Start a scan"
    static let description = IntentDescription("Opens ClearDrive ready to scan your car.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let words = ShortcutRouter.shared.request(.startScan)
        return .result(dialog: IntentDialog(stringLiteral: words))
    }
}

struct OpenLastResultIntent: AppIntent {
    static let title: LocalizedStringResource = "Open last result"
    static let description = IntentDescription("Opens the most recent scan result in ClearDrive.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let words = ShortcutRouter.shared.request(.lastResult)
        return .result(dialog: IntentDialog(stringLiteral: words))
    }
}

struct ClearDriveShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartScanIntent(),
            phrases: ["Start a scan in \(.applicationName)", "Scan my car with \(.applicationName)"],
            shortTitle: "Start a scan",
            systemImageName: "car.fill")
        AppShortcut(
            intent: OpenLastResultIntent(),
            phrases: ["Open my last result in \(.applicationName)", "Show my last scan in \(.applicationName)"],
            shortTitle: "Open last result",
            systemImageName: "doc.text.magnifyingglass")
    }
}
