# SEAM: VIN scan, Shortcuts, Logbook, Support, release kit

For the integrator (W0). Every file here is new; nothing existing was edited. Paths are under `ios/ClearDrive/`.

This file sits outside `ClearDrive/` on purpose: the app target is a synchronized group, so a `.md` inside it is copied into the app bundle by name, and four files called SEAM.md would collide. Move it if you like, but not into the target.

## New files

| Folder | Files |
|---|---|
| `ClearDrive/Features/VINScan/` | `VINRules`, `VINFinder`, `VINTextRecognizer`, `VINCamera`, `VINScanModel`, `VINScanView` |
| `ClearDrive/Features/Intents/` | `ShortcutRouter`, `ClearDriveShortcuts` |
| `ClearDrive/Features/Logbook/` | `LogbookModels`, `LogbookMath`, `LogbookUnits`, `LogbookDraft`, `LogbookStore`, `LogbookCSV`, `LogbookView`, `LogEntryForm` |
| `ClearDrive/Features/Support/` | `ToolsKit` (page, field, buttons, segments used by all three), `SupportContent`, `SupportView` |
| `ClearDrive/PrivacyInfo.xcprivacy` | privacy manifest (bundled at the app root by the synchronized group; confirm it lands in the built `.app`) |
| `AppStore/` | `metadata.md`, `review-notes.md`, `screenshots.md`, `permission-strings.md`, `privacy-answers.md` |
| `ToolsSeam/` | this file, `formatting-audit.md` |
| `ClearDriveTests/` | `VINScanTests`, `ToolsLogbookTests`, `ToolsIntentsSupportTests`, `ToolsCaptureTests` |

Needs from the app (all exist in the snapshot): `Palette`, `Prose`/`Face`, `Measure`, `Hairline`, `LedgerRow`, `SubHeading`, `LinkButton`, `MainButtonStyle`, `PressStyle`, `Motion`, `Feedback`, `Reading.unavailable`, `.graphite()`. `ToolsKit` has its own page and field, so nothing depends on `PageFrame`.

## 1. VIN scan

Entry: `VINScanView(onVIN:onCancel:)`. It returns `ScannedVIN { vin, checkDigit }`: `vin` is 17 characters the person confirmed. Decoding is not here.

The one place the app takes a VIN today is `Views/ScanView.swift:647` (`apiClient.decodeVIN(vin)` after `obdManager.readVIN()`). Wherever a manual VIN is wanted (add a car, garage), present it as a sheet and call the existing decode:

```swift
.sheet(isPresented: $showVIN) {
    VINScanView(onVIN: { scanned in
        showVIN = false
        Task { detectedVehicle = try? await apiClient.decodeVIN(scanned.vin) }
    }, onCancel: { showVIN = false })
    .presentationBackground(Palette.surface)
}
```

Show a plain note when `scanned.checkDigit == .notCheckedOutsideNorthAmerica` or `.mismatchAcceptedByPerson` (for example on the "Is this your car?" step: "The VIN's check digit could not be verified.").

Info.plist (build settings, both configurations): change `INFOPLIST_KEY_NSCameraUsageDescription` to the text in `AppStore/permission-strings.md`. The old one says only "take a picture of your car".

## 2. Shortcuts (App Intents, no new target)

Nothing to register: `ClearDriveShortcuts` is an `AppShortcutsProvider` in the app target. Two lines in `ContentView`:

```swift
// once, e.g. in .task on the root view:
ShortcutRouter.shared.connect(
    scanBlockedReason: { /* nil, or "Bluetooth is turned off" / "A scan is already running" */ },
    lastResultBlockedReason: { vehicleStore.scanHistory.isEmpty ? "You have not scanned a car yet" : nil })

// on the root view:
.shortcutRouting(onStartScan: { selectedTab = 1 /* the Scan entry */ },
                 onOpenLastResult: { /* open vehicleStore.scanHistory.first's results */ })
```

Reasons are short phrases without a full stop; the router builds the spoken sentence and shows a banner in the app. If a request arrives before `connect` runs (cold launch), it is checked at `connect` time. Both intents have `openAppWhenRun = true`.

## 3. Logbook

Entry: `LogbookView(carID: saved.id, carName: saved.vehicle.displayName)` (a page; push it from the car or present it in a `NavigationStack` sheet). `store` defaults to `LogbookStore.shared`; `units` defaults to the phone's region.

- File: `Application Support/ClearDrive/logbook.json`. Entries are keyed by `SavedVehicle.id.uuidString`.
- **When a car is removed:** call `LogbookStore.shared.removeAll(for: saved.id)` (in `VehicleStore.removeVehicle`).
- **Backup (W2):** the documented Codable type is `LogbookBackup { version, cars: [String: [LogEntry]] }`. Take `LogbookStore.shared.backup()`, encode it as part of `BackupArchive` (it is plain `Codable`; `encoded()` and `LogbookBackup.decode(_:)` exist for a standalone file), and on restore call `try LogbookStore.shared.restore(backup)`. A newer version throws `LogbookError.newerVersion`.
- **Delete everything:** `LogbookStore.shared.removeEverything()`.
- CSV: the Export button writes a file in the temporary folder and offers `ShareLink`. Kilometers and liters.
- Units: stored in km and liters; shown by region (`Locale.measurementSystem`). It does not follow the Settings "metric" toggle (`useMetricUnits`, default false), which is separate and not locale-based. If the toggle should win, build `LogbookUnits(locale:)` accordingly: there is no override today, and that is a decision for the owner.

## 4. Support

Entry: `SupportView()`. Offline summary text is in `SupportContent`. Put a row in Settings (for example "Help and privacy") that pushes it. The Termly links are copied from `SettingsView.swift:498, :515`; if Settings is the only place that should hold them, point `SupportContent` at the same constants.

## 5. Release kit: what the integrator changes

In `project.pbxproj` build settings (Debug and Release):
- `INFOPLIST_KEY_NSCameraUsageDescription` and `INFOPLIST_KEY_NSBluetoothAlwaysUsageDescription`: suggested text in `AppStore/permission-strings.md`.
- Consider `INFOPLIST_KEY_ITSAppUsesNonExemptEncryption = NO` (owner confirms).
- The Bluetooth prompt appears at launch because `ContentView.swift:14` creates `OBDManager()`, whose init creates the `CBCentralManager`. Decide before onboarding ships.

Everything else in `AppStore/` is text for the owner.

## Checks

- Tests added: see the report. Simulator tests ran through `simrun` against a build copy that leaves out `Views/ResultsView.swift`: this folder's snapshot contains both `Views/ResultsView.swift` and `Views/Results/ResultsView.swift`, which fail to build together ("Multiple commands produce ResultsView.stringsdata"). The real tree deleted the old one; nothing here depends on it.
- `grep -rn "URLSession\|URLRequest" ClearDrive/Features` finds nothing: no VIN picture or logbook entry leaves the phone.
