# SEAM: onboarding, sample car, History logic and compare

Kept at the worktree root on purpose: a `SEAM.md` inside `ClearDrive/` would be copied into the app,
and two packages' copies would collide ("Multiple commands produce"). Do not copy this file in.

Copy as they are: `ClearDrive/Features/{Onboarding,Sample,History}/`, `ClearDriveTests/{OnboardingTests,SampleCarTests,HistoryLogicTests}.swift`,
`ClearDriveUITests/OnboardingUITests.swift`. No project edit. Uses only `Palette, Motion, Measure, Prose, Ledger, Hairline, 
VerdictScale geometry, Feedback, ArrivalLog, CarPhotoStore, VehicleStore, APIClient, ResultsView`.
This worktree still has the base's old `Views/ResultsView.swift` (deleted in the real UI tree); builds here pass
`EXCLUDED_SOURCE_FILE_NAMES=*/Views/ResultsView.swift`. Not needed after the join.

## 1. Onboarding (`OnboardingView`)
In `ClearDriveApp.swift`, around the real root:

    @State private var onboards = OnboardingGate().shouldShow()
    ...
    if onboards {
        OnboardingView(permission: SystemBluetoothPermission()) { outcome in
            withAnimation(Motion.fade) { onboards = false }
            if outcome == .scan { /* app-screens: */ startsScan = true }   // open the Car tab and start a scan
        }
        .transition(.opacity)
    } else { AppRoot(world: ...) /* or ContentView() */ }

- BINDING: `OBDManager.init()` makes a `CBCentralManager`, which shows the system's Bluetooth question. `AppWorld()` (app-screens) or
  `ContentView` must not be created until `onboards` is false. Make `AppWorld` lazily.
- `SystemBluetoothPermission` must be held by the screen only (it is); once onboarding ends OBDManager makes its own.
- Skipped without asking: the question then appears when `OBDManager` is first made, with no explanation before it. To fix, make
  `OBDManager.centralManager` lazy, created on the first "Connect an adapter".
- app-screens' `FirstLaunch` (no car yet) stays: it is the Car tab's empty state after onboarding.
- Notifications: nothing here asks. Keep the request where a reminder is saved (app-forms); remove the one in the old
  `ServiceView.onChange(of: notificationsEnabled)` if that screen survives.
- `ClearCodes`/DEBUG fixtures: launch arguments other than `-featureDemo` should skip onboarding in UI tests (`-hasOnboarded YES` does it).

## 2. Sample car (`SampleCarView`)
Entry: `.fullScreenCover(isPresented:) { SampleCarView() }`. Onboarding already does. Also offer it on the no-adapter/empty Car state and in
Settings > Help ("See a sample car"), which is the App Review path.
Label in the two sheets the results screen presents (they inherit the environment). Until this is done the **Ask sheet** shows no label
before a question is asked:
- `FollowUpView.swift`, `MechanicSheet.swift`, inside `.toolbar`: `ToolbarItem(placement: .topBarLeading) { SampleTag() }.sharedBackgroundVisibility(.hidden)`
Guards, first line of each:
- `VehicleStore.addScanResult(_:)`, `updateVehicleScanResult`, `addToGarage`: `guard !result.isSampleCar else { return }`
- `VehicleStore.saveVehicle`: `guard !vehicle.isSampleCar else { return }`
- Backup/export: write `scanHistory.withoutSample`. Report PDF: if `result.isSampleCar` print "Sample, not a real car" on every page.
- Reminders/notifications: skip `vehicle.isSampleCar`.
- Garage offer: pass none (`isSynthetic` already stops `OwnershipOffer`).
- `SampleAPIClient` overrides `APIClient`'s methods by signature; if a join changes one, change it here too. `interpretOBDData` is not
  overridden (branches differ); the sample cannot reach it.
Review note (draft): "No OBD-II adapter is needed to review. On first launch choose See a sample car. Every screen there is labeled Sample and its
data is made up."

## 3. History logic (pure)
`HistorySearch.find(HistoryQuery(text:car:rating:), in: store.scanHistory)` -> `[HistoryMatch]` (scan + why it matched);
`HistorySearch.months(_:)` -> `[HistoryMonth]`; `HistoryCars.all(in:)` -> the per-car filter. In app-screens `HistoryScreen`:
replace `ScanTimeline.filter/months` in `HistoryList.update` with these, add `.searchable` or a field bound to `query.text`, and show
"Nothing matches" when empty. `HistoryCars` follows the same rule as `CarIdentity` (VIN, else four names), plus: an unnamed-VIN scan that
could be two cars stands alone.

## 4. Compare (`CompareScansView(a, b, history:, clears:)`)
- History: a second selection, or a "Compare with the scan before" row when `ScanPair.partner(of: scan, in: store.scanHistory) != nil`.
- Results `.lastScan` part and Health "Open this scan" can open it too. Pass `history: store.scanHistory` (so a code seen before is
  "Found again", not "First found") and `clears:` the dates of `CodeClear`.
- `ScanPair.couldLook` reads the scan's own words for "codes could not be read". When diagnosis-quality's explicit field for unread codes
  joins `ScanResult`, use it there instead.

## decisions.md entry to append at the join
Sample car ships in release (amends "Demo DEBUG only"): labeled on every screen, never stored, compared, backed up or sent; its file carries
source/verified_by/verified_at and states no recall, bulletin, price or known issue.

## Seen while building
- The launch screen is white in light appearance (generated `UILaunchScreen`): set its background to `Page` in the project.
- Freeing a main-actor class aborts in the iOS 26.2 runtime. `VehicleStore` and `APIClient` have no `nonisolated deinit`, so `SampleVisit` keeps one
  of each for the app's life, emptied on leaving.
- Delete `OnboardingDemo.swift`'s launch hook (`OnboardingDemoLaunch.m`) once these screens have a way in; the tests use `FakeBluetoothPermission` from it.
